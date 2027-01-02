<!-- only: srl -->
# Cryptographic authentication across SR Linux and FRR (RFC 5304)
<!-- /only -->
<!-- only: frr -->
# Cryptographic authentication with HMAC-MD5 (RFC 5304)
<!-- /only -->

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) routers build their whole map from the
Link State Protocol Data Units (LSPs) their neighbors flood (`isis-primer`), and
`isis-reading-operations-security` covers the tools for running such a network safely. The first
four labs of this series hardened its availability and convergence.

**The problem: IS-IS believes anyone.** Without authentication, any rogue device on an Ethernet segment can inject forged LSPs or purges. With them it can hijack the entire Interior Gateway Protocol (IGP) domain. The original IS-IS answer was a cleartext password (authentication type 1, [Request for Comments (RFC) 5304 §1](https://www.rfc-editor.org/rfc/rfc5304.html#section-1)), which puts the secret in plain sight in every packet capture.

**Where it came from.** Tony Li and Randall Atkinson first described Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5)
authentication for IS-IS in RFC 3567, in July 2003, and republished it as RFC 5304 in October 2008. By their account the
mechanism was already widely implemented in 1999, and by 2008 it was fairly widely deployed among
operators who wanted cryptographic authentication for IS-IS ([RFC 5304 §3.4](https://www.rfc-editor.org/rfc/rfc5304.html#section-3.4)).

**Where this lab fits.** This final lab of the operations series closes the biggest remaining
control-plane gap: **cryptographic Protocol Data Unit (PDU) authentication**. It follows `bfd-for-isis`, and the module's
last lab, `isis-troubleshooting`, comes next.

## Before you start

<!-- only: srl -->
- `isis-reading-operations-security`: Request for Comments (RFC) 5304 Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5), zeroing mutable Link State Protocol Data Unit (LSP) fields, and RFC 5310 keychains.
- `isis-operations-convergence-bfd-for-isis`: Bidirectional Forwarding Detection (BFD) for Intermediate System to Intermediate System (IS-IS), RFC 6213.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-operations-security`: Intermediate System to Intermediate System (IS-IS) authentication (Request for Comments (RFC) 5304 and RFC 5310).
- `isis-operations-convergence-bfd-for-isis-frr`: Bidirectional Forwarding Detection (BFD) for IS-IS, RFC 6213.
<!-- /only -->

## Scenario

Your Level 2 IS-IS diamond now has:
- overload protection,
<!-- only: srl -->
- standardized `3600 s` LSP timers with Purge Originator Identification (POI),
<!-- /only -->
<!-- only: frr -->
- standardized `3600 s` Link State Protocol Data Unit (LSP) timers with Purge Originator Identification (POI),
<!-- /only -->
- fast `50 ms` Shortest Path First (SPF) backoff,
<!-- only: srl -->
- BFD across the active south path (`r1–r3–r4`), detecting a silent failure in seconds instead of a 30 s hold time.
<!-- /only -->
<!-- only: frr -->
- sub-second BFD across the active south path (`r1–r3–r4`).
<!-- /only -->

<!-- only: srl -->
One critical gap remains: every IS-IS Protocol Data Unit (PDU) is still unauthenticated. In this lab you lock down all four routers with RFC 5304 HMAC-MD5 authentication.
<!-- /only -->
<!-- only: frr -->
One critical gap remains: every IS-IS Protocol Data Unit (PDU) is still unauthenticated. In this lab you lock down all four routers with RFC 5304 Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5) authentication.
<!-- /only -->

<!-- only: srl -->
| Node | Platform | Shared key | Scope |
|------|----------|------------|-------|
| `r1`, `r3` | Nokia Service Router Linux (SR Linux) | `PyiteISIS` (`hmac-md5`) | `generate true` on Hello, LSP, CSNP (Complete Sequence Numbers PDU) and PSNP (Partial Sequence Numbers PDU), with `check-received loose` first and `strict` once every router signs |
| `r2`, `r4` | FRRouting (FRR) | `PyiteISIS` (`md5`) | `isis password md5` per interface + `domain-password md5 ...`, with `authenticate snp send-only` first and `validate` once every router signs |
<!-- /only -->
<!-- only: frr -->
| Node | Shared key | Hello scope (per interface) | LSP and sequence-number PDU scope (per instance) |
|------|------------|-----------------------------|----------------------------------|
| `r1`–`r4` | `PyiteISIS` (`md5`) | `isis password md5` on `eth1` and `eth2` | `domain-password md5 ...`, with `authenticate snp send-only` first and `validate` once every router signs |
<!-- /only -->

## Concepts for this lab

**The fix: a signature only key holders can make.** Both routers know a shared secret. The sender mixes the secret with the packet's bytes and attaches the result, a short digest. The receiver repeats the calculation with its own copy of the key; a match proves the sender knew the key. The secret itself never crosses the wire. In this lab, to sign a packet means to attach this digest.

**Good enough, on purpose.** RFC 5304 says of its own mechanism that it "is not perfect and does not need to be perfect". Its aim is to make an attacker's work much harder without making IS-IS unduly complex to build, deploy or run. It also states the limits: it can't protect against a router that has been compromised, is faulty or is misconfigured ([RFC 5304 §3.1](https://www.rfc-editor.org/rfc/rfc5304.html#section-3.1)).

**On the wire.** Both kinds live in the **Authentication** Type-Length-Value (TLV) field, TLV 10. Cleartext is Authentication Type `1`. **RFC 5304** replaced it with **HMAC-MD5**: TLV 10 with Length `17`, Authentication Type **`54` (`0x36`)**, and a 16-byte cryptographic digest.

Step through a forged LSP arriving with and without authentication, in a what-if where an attacker's device is spliced into `r1–r2`:

<!-- only: srl -->
```show
title: A forged LSP, unsigned and signed
text: A what-if; the attacker is drawn on r1–r2 as frames inserted on that link.
simplifies: The attacker isn't a node in this lab, so its frames are drawn as coming in on r1's e1-1.
tables:
  "r1's decision":
    columns: [case, forged LSP for r4.00-00]
    rows:
      - [no authentication, "-"]
      - [HMAC-MD5, "-"]
simulate:
  - caption: With no authentication, a forged r4.00-00 with a higher sequence number looks newer than the real one. r1 installs it, floods it, and routes toward wherever the forgery says.
    send: [{from: r2, to: r1, label: "forged LSP r4.00-00", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: higher, Authentication: none}, tag: [LSP ID, Authentication]}]
    tables: {"r1's decision": {set: [[no authentication, "accepted and flooded"]]}}
  - caption: With cleartext passwords (TLV 10 type 1), the password is right there in any capture, so the attacker just copies it.
    ports: {r1:e1-1: {text: "cleartext: readable", tone: bad}}
  - caption: With HMAC-MD5, every LSP carries a 16-byte digest computed with the shared secret. The attacker can't compute a valid one, so r1 drops the forgery.
    send: [{from: r2, to: r1, label: "forged LSP, bad digest", color: "#c92a2a", drop: "HMAC-MD5 digest invalid", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Auth Type: 54 (HMAC-MD5), Digest: does not match}, tag: [Auth Type]}]
    ports: {r1:e1-1: {text: HMAC-MD5, tone: ok}}
    tables: {"r1's decision": {set: [[HMAC-MD5, dropped]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A forged LSP, unsigned and signed
text: A what-if; the attacker is drawn on r1–r2 as frames inserted on that link.
simplifies: The attacker isn't a node in this lab, so its frames are drawn as coming in on r1's eth1.
tables:
  "r1's decision":
    columns: [case, forged LSP for r4.00-00]
    rows:
      - [no authentication, "-"]
      - [HMAC-MD5, "-"]
simulate:
  - caption: With no authentication, a forged r4.00-00 with a higher sequence number looks newer than the real one. r1 installs it, floods it, and routes toward wherever the forgery says.
    send: [{from: r2, to: r1, label: "forged LSP r4.00-00", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: higher, Authentication: none}, tag: [LSP ID, Authentication]}]
    tables: {"r1's decision": {set: [[no authentication, "accepted and flooded"]]}}
  - caption: With cleartext passwords (TLV 10 type 1), the password is right there in any capture, so the attacker just copies it.
    ports: {r1:eth1: {text: "cleartext: readable", tone: bad}}
  - caption: With HMAC-MD5, every LSP carries a 16-byte digest computed with the shared secret. The attacker can't compute a valid one, so r1 drops the forgery.
    send: [{from: r2, to: r1, label: "forged LSP, bad digest", color: "#c92a2a", drop: "HMAC-MD5 digest invalid", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Auth Type: 54 (HMAC-MD5), Digest: does not match}, tag: [Auth Type]}]
    ports: {r1:eth1: {text: HMAC-MD5, tone: ok}}
    tables: {"r1's decision": {set: [[HMAC-MD5, dropped]]}}
```
<!-- /only -->

**The wrinkle: an LSP keeps changing.** An LSP's Remaining Lifetime counts down every second at every router. Hashing the raw bytes would break the signature one second after origination. **RFC 5304 §2** solves this: sender and receiver both temporarily **zero** the `Remaining Lifetime` and `Checksum` fields, and the digest slot itself, before computing HMAC-MD5 with the shared secret (`PyiteISIS`):
- `Remaining Lifetime`,
- `Checksum`,
- the 16-byte digest slot inside TLV 10.

So LSPs age cleanly across hops without breaking verification.

Step through why an LSP's signature survives the trip across the diamond:

<!-- only: srl -->
```show
title: Signing an LSP whose lifetime keeps changing
text: r4 signs r4.00-00 once; r3 and r1 check it later, when its Remaining Lifetime has dropped.
simplifies: Digest values are placeholders; times are examples.
tables:
  "Fields while hashing":
    columns: [field, on the wire, while hashing]
    rows:
      - [Remaining Lifetime, "3600", "0"]
      - [Checksum, "0x81bd", "0"]
      - [TLV 10 digest, "-", "16 zero bytes"]
simulate:
  - caption: r4 zeroes Remaining Lifetime, Checksum and the digest slot, computes HMAC-MD5 with PyiteISIS over the whole PDU, and writes the result into TLV 10.
    send: [{from: r4, to: r3, label: "LSP r4, signed", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 3600 s, Auth Type: 54 (HMAC-MD5), Digest: "3390...2ceb"}, tag: [Auth Type]}]
    tables: {"Fields while hashing": {set: [[TLV 10 digest, "3390...2ceb", "16 zero bytes"]]}}
  - caption: r3 checks it a moment later. It zeroes the same three fields, hashes with its own copy of the key, gets the same digest, and accepts the LSP.
    ports: {r3:e1-2: {text: digest ok, tone: ok}}
  - caption: By the time the LSP reaches r1 its lifetime has counted down. That field is zeroed before hashing, so the digest still matches. Hashing the raw bytes would have failed one second after r4 sent it.
    send: [{from: r3, to: r1, label: "LSP r4, signed", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 3598 s, Auth Type: 54 (HMAC-MD5), Digest: "3390...2ceb"}, new: [Lifetime], tag: [Auth Type]}]
    tables: {"Fields while hashing": {set: [[Remaining Lifetime, "3598", "0"]]}}
    ports: {r1:e1-2: {text: digest ok, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Signing an LSP whose lifetime keeps changing
text: r4 signs r4.00-00 once; r3 and r1 check it later, when its Remaining Lifetime has dropped.
simplifies: Digest values are placeholders; times are examples.
tables:
  "Fields while hashing":
    columns: [field, on the wire, while hashing]
    rows:
      - [Remaining Lifetime, "3600", "0"]
      - [Checksum, "0x81bd", "0"]
      - [TLV 10 digest, "-", "16 zero bytes"]
simulate:
  - caption: r4 zeroes Remaining Lifetime, Checksum and the digest slot, computes HMAC-MD5 with PyiteISIS over the whole PDU, and writes the result into TLV 10.
    send: [{from: r4, to: r3, label: "LSP r4, signed", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 3600 s, Auth Type: 54 (HMAC-MD5), Digest: "3390...2ceb"}, tag: [Auth Type]}]
    tables: {"Fields while hashing": {set: [[TLV 10 digest, "3390...2ceb", "16 zero bytes"]]}}
  - caption: r3 checks it a moment later. It zeroes the same three fields, hashes with its own copy of the key, gets the same digest, and accepts the LSP.
    ports: {r3:eth2: {text: digest ok, tone: ok}}
  - caption: By the time the LSP reaches r1 its lifetime has counted down. That field is zeroed before hashing, so the digest still matches. Hashing the raw bytes would have failed one second after r4 sent it.
    send: [{from: r3, to: r1, label: "LSP r4, signed", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 3598 s, Auth Type: 54 (HMAC-MD5), Digest: "3390...2ceb"}, new: [Lifetime], tag: [Auth Type]}]
    tables: {"Fields while hashing": {set: [[Remaining Lifetime, "3598", "0"]]}}
    ports: {r1:eth2: {text: digest ok, tone: ok}}
```
<!-- /only -->

```figure
type: header
title: "TLV 10 Authentication, HMAC-MD5"
note: "Layout from RFC 5304 §2."
fields:
  - {name: "Type", bits: 8, value: "10"}
  - {name: "Length", bits: 8, value: "17", about: "Bytes that follow: 1 for the type plus 16 for the digest"}
  - {name: "Authentication Type", bits: 8, value: 54, about: "54 (0x36) means HMAC-MD5"}
  - {name: "Authentication Value", short: "HMAC-MD5 Digest", bits: 128, highlight: true, about: "Keyed hash of the PDU; computed with this field, the lifetime and the checksum zeroed"}
```

<!-- only: srl -->
**Two authentication scopes and vendor toggles.** IS-IS separates authentication into two independent layers:
- **Per-link Hello authentication** (`isis password md5` per interface on FRR; `hello-authentication` on SR Linux) protects Intermediate System Hellos (IIHs) so rogue neighbors cannot form adjacencies.
- **Domain-wide LSP and Sequence Numbers PDU (SNP) authentication** (`domain-password md5 ... authenticate snp validate` on FRR; `lsp`, `csnp`, and `psnp-authentication` on SR Linux) protects LSPs, CSNPs, and PSNPs across the entire Level 2 domain. Forged updates or sequence-number checklists are rejected everywhere.
<!-- /only -->
<!-- only: frr -->
**Two authentication scopes.** IS-IS separates authentication into two independent layers:
- **Per-link Hello authentication** (`isis password md5` per interface on FRR) protects Intermediate System Hellos (IIHs) so rogue neighbors cannot form adjacencies.
- **Domain-wide LSP and Sequence Numbers PDU (SNP) authentication** protects LSPs, Complete Sequence Numbers PDUs (CSNPs), and Partial Sequence Numbers PDUs (PSNPs) across the entire Level 2 domain. You configure it with `domain-password md5 ...` under `router isis` for Level 2; `area-password` is the Level 1 equivalent. Forged updates or sequence-number checklists are rejected everywhere.
<!-- /only -->

<!-- only: srl -->
Watch one SR Linux 25.10 operational trap: configuring `authentication key` alone leaves `generate false` and `check-received disable` on all four PDU types. You must explicitly enable `generate true` and `check-received strict` for `hello`, `lsp`, `csnp`, and `psnp`. (`loose` instead of `strict` is for a hitless live rollout: unauthenticated neighbors stay `Up` while you migrate the domain.)
<!-- /only -->
<!-- only: frr -->
Watch one FRR operational trap: `domain-password md5 <key>` on its own signs and checks LSPs only. The CSNPs and PSNPs stay unsigned unless you add one of two options:
- `authenticate snp send-only`: sign them, but accept unsigned ones. Useful during a rollout.
- `authenticate snp validate`: sign them, and reject any without a valid digest.
<!-- /only -->

<!-- only: srl -->
Step through that trap on `r1`, one setting at a time:
<!-- /only -->
<!-- only: frr -->
Step through one real run of Tasks 1 and 2 on `r1–r2`, with `send-only` first and `validate` second:
<!-- /only -->

<!-- only: srl -->
```show
title: A key alone signs nothing
text: r1 (SR Linux) with one setting committed at a time, from a capture on r1's link to r2.
simplifies: Only r1's Hellos toward r2; LSPs, CSNPs and PSNPs follow the same settings with their own toggles. Times are counted from the first commit.
scene:
  type: ladder
  from: "isis-operations-convergence-hmac-md5-auth, capture on r2 eth1, SR Linux 25.10.1"
  parties: [{r1: "r1 (SR Linux)"}, {r2: "r2 (FRR)"}]
start: {mark: {r1: {text: "no key", tone: muted}}}
simulate:
  - caption: "r1 commits only the key: crypto-algorithm hmac-md5 and the password. Its state then reads generate false and check-received disable for all four PDU types (hello, lsp, csnp, psnp). Its next Hello, 2 s later, carries no Authentication TLV."
    send: [{from: r1, to: r2, label: "Hello, unsigned (no TLV 10)", time: "+2 s", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Auth TLV: none}, tag: [Auth TLV]}]
    mark: {r1: {text: "key set, signs nothing", tone: warn}}
  - caption: r1 commits hello-authentication generate true. Its next Hello, 8 s later, carries TLV 10 with an HMAC-MD5 digest of the Hello, and so does every Hello after it, 9 s apart.
    send:
      - {from: r1, to: r2, label: "Hello, signed (TLV 10, HMAC-MD5)", time: "+31.6 s", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Auth TLV: "10, length 17", Type: HMAC-MD5, Digest: "6b4b7f04…c653"}, new: [Auth TLV, Type, Digest], tag: [Auth TLV]}
      - {from: r1, to: r2, label: "Hello, signed (TLV 10, HMAC-MD5)", time: "+40.6 s"}
    mark: {r1: {text: "signs its Hellos", tone: ok}}
  - caption: r1 commits hello-authentication check-received strict. Nothing changes in what r1 sends; strict changes what r1 accepts, so from now on it drops any Hello from r2 without a valid digest. LSPs, CSNPs and PSNPs each need the same two settings.
    send: [{from: r1, to: r2, label: "Hello, signed (TLV 10, HMAC-MD5)", time: "+49.6 s"}]
    mark: {r1: {text: "signs and checks", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Which PDUs get signed
text: One run of Tasks 1 and 2, captured on r1 eth1 and read with tcpdump -vv. Each router's chip says what it signs.
simplifies: One PDU of each type per step, out of about 90 in the minute; digests are shortened to their first and last 4 bytes.
scene:
  type: ladder
  from: "isis-operations-convergence-hmac-md5-auth-frr, capture on r1 eth1, pyite/frr image"
  parties: [{r1: "r1 (FRR)"}, {r2: "r2 (FRR)"}]
start: {mark: {r1: {text: signs nothing, tone: muted}, r2: {text: signs nothing, tone: muted}}}
simulate:
  - caption: Before Task 1 nothing carries TLV 10. r2's Hellos are 52 bytes and the CSNPs that list the database 99 bytes.
    send:
      - {from: r1, to: r2, label: "CSNP, unsigned (99 B)", time: "14:04:18.073", pdu: {proto: IS-IS L2 CSNP, Length: 99 bytes, Auth TLV: none}, tag: [Auth TLV]}
      - {from: r2, to: r1, label: "Hello, unsigned (52 B)", time: "14:04:24.885", pdu: {proto: IS-IS P2P IIH, Length: 52 bytes, Auth TLV: none}, tag: [Auth TLV]}
  - caption: Task 1 lands on all four routers within 2 s. domain-password makes each one rebuild its LSP and sign it. r1's r1.00-00 seq 7 crosses first, 139 bytes with TLV 10, HMAC-MD5; r2's own LSP follows 39 ms later.
    send:
      - {from: r1, to: r2, label: "LSP r1 seq 7, signed", time: "14:04:27.016", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Sequence: "0x00000007", Auth TLV: "TLV 10, HMAC-MD5", Digest: "61e8f452…e3584327"}, new: [Auth TLV, Digest], tag: [Auth TLV]}
      - {from: r2, to: r1, label: "LSP r2 seq 6, signed", time: "14:04:27.055"}
    mark: {r1: {text: signs LSPs, tone: info}, r2: {text: signs LSPs, tone: info}}
  - caption: authenticate snp send-only signs the sequence-number PDUs too. The CSNP is now 118 bytes, 19 more than before (TLV 10 is 2 + 17 bytes), and the PSNPs carry a digest as well.
    send:
      - {from: r1, to: r2, label: "CSNP, signed (118 B)", time: "14:04:27.073", pdu: {proto: IS-IS L2 CSNP, Length: 118 bytes, Auth TLV: "TLV 10, HMAC-MD5"}, new: [Length, Auth TLV], tag: [Auth TLV]}
      - {from: r1, to: r2, label: "PSNP, signed (70 B)", time: "14:04:27.325"}
    mark: {r1: {text: "signs LSP + SNP", tone: info}, r2: {text: "signs LSP + SNP", tone: info}}
  - caption: isis password md5 signs the Hellos on each link. r2's first signed Hello is 71 bytes, 19 more than before. Every Hello r2 sends after it carries the same digest, f07db183…fd7289a4, because its contents don't change. The adjacency never dropped; r1's Holdtime for r2 read 30.
    send:
      - {from: r2, to: r1, label: "Hello, signed (71 B)", time: "14:04:27.711", pdu: {proto: IS-IS P2P IIH, Length: 71 bytes, Auth TLV: "TLV 10, HMAC-MD5", Digest: "f07db183…fd7289a4"}, new: [Length, Auth TLV], tag: [Auth TLV]}
      - {from: r1, to: r2, label: "Hello, signed (71 B)", time: "14:04:29.657"}
    mark: {r1: {text: signs everything, tone: ok}, r2: {text: signs everything, tone: ok}}
  - caption: Task 2 changes send-only to validate. On the wire nothing new appears; re-entering domain-password just makes every router rebuild its LSP once more (r1 seq 8), still signed. Afterwards every adjacency is Up and r1's database holds all four LSPs.
    send:
      - {from: r1, to: r2, label: "LSP r1 seq 8, signed", time: "14:04:55.700", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Sequence: "0x00000008", Auth TLV: "TLV 10, HMAC-MD5"}, new: [Sequence]}
      - {from: r2, to: r1, label: "PSNP ack, signed", time: "14:04:56.495"}
    mark: {r1: {text: "signs + checks", tone: ok}, r2: {text: "signs + checks", tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
**What happens on a mismatch.** If either the key or the mode mismatches on `r1–r2`, the receiver silently drops incoming Hellos or LSPs and increments its authentication-failure counter. Meanwhile the adjacency times out to `Down`.
<!-- /only -->
<!-- only: frr -->
**What happens on a mismatch.** If either the key or the mode mismatches on `r1–r2`, the receiver silently drops incoming Hellos or LSPs. Meanwhile the adjacency times out to `Down`.
<!-- /only -->

<details class="deeper"><summary>Going deeper: the authentication rules that are easy to get wrong</summary>

**Three key scopes, not two.** The International Organization for Standardization (ISO) standard ISO/IEC 10589 and RFC 5304 §2 let a router authenticate three things
separately, and each scope has its own key:

| Scope | Covers | FRR command |
|---|---|---|
| Circuit | Hellos on one interface | `isis password` |
| Area (Level 1) | Level 1 LSPs, CSNPs, PSNPs | `area-password` |
| Domain (Level 2) | Level 2 LSPs, CSNPs, PSNPs | `domain-password` |

FRR only signs CSNPs and PSNPs when asked (`authenticate snp send-only`), and only checks them with `authenticate snp validate`. A router set to `validate` drops the unsigned sequence-number PDUs of a neighbor that doesn't sign them, so LSP flooding still works but the database repair mechanism quietly doesn't; signed ones arriving at a router that doesn't validate are accepted.

**Purges.** RFC 5304 §2 says a router using HMAC-MD5 MUST NOT accept an unauthenticated purge,
and a router that purges MUST strip the LSP body and add the authentication TLV. Without that rule,
anyone on a link could delete any router's LSP from the whole domain with one forged header.

**What is hashed.** For an LSP, Remaining Lifetime and Checksum are set to 0 first, and the 16-byte
digest slot is zeroed (RFC 5304 §2). The TLV's length is 17: one byte of type (54) and 16 of digest.

**What it doesn't do.** Authentication proves a PDU came from someone with the key; it doesn't
encrypt anything, and it doesn't stop a router that *has* the key from lying. A replayed old LSP is
rejected only because its sequence number is lower than the current one.

**Rolling the key.** Type 54 has no key number, so a receiver holding several keys has to try each in turn (RFC 5304 §2 allows checking a set of passwords). RFC 5310
adds a 2-byte Key ID and the Secure Hash Algorithm (SHA) family, SHA-1 to SHA-512, as the hash, so
routers can hold two keys during a change and roll over without a gap.

</details>

<!-- only: srl -->
## Enabling strict HMAC-MD5 across SR Linux and FRR
<!-- /only -->
<!-- only: frr -->
## Enabling strict HMAC-MD5 on every router
<!-- /only -->

<!-- only: srl -->
**Why two passes.** A router that checks signatures throws away every PDU that arrives without one. Turn checking on at `r2` while `r4` still sends unsigned PDUs, and `r2` drops `r4`'s. On a live network that's an outage. So you roll authentication out in two passes. RFC 5304 §2 allows a transition mode that includes the digest but does not verify it, as an aid for networks deploying authentication ([RFC 5304 §2](https://www.rfc-editor.org/rfc/rfc5304.html#section-2)):
<!-- /only -->
<!-- only: frr -->
**Why two passes.** A router that checks signatures throws away every PDU that arrives without one. Turn on `validate` at `r1` while `r2` still sends unsigned CSNPs and PSNPs, and `r1` drops them. Its database repair then quietly stops working on that link. So you roll authentication out in two passes. RFC 5304 §2 allows a transition mode that includes the digest but does not verify it, as an aid for networks deploying authentication ([RFC 5304 §2](https://www.rfc-editor.org/rfc/rfc5304.html#section-2)):
<!-- /only -->

<!-- only: srl -->
1. **Sign everywhere, don't reject yet (Task 1).** Every router gets the key and signs everything it sends, but nobody rejects unsigned sequence-number PDUs yet. SR Linux uses `check-received loose`, which accepts a PDU that has no digest. FRR uses `authenticate snp send-only`, which signs its CSNPs and PSNPs but doesn't check the ones it receives.
2. **Turn checking on (Task 2).** Only when all four routers sign do you switch SR Linux to `check-received strict` and FRR to `authenticate snp validate`. Every PDU that arrives is already signed, so nothing gets dropped.
<!-- /only -->
<!-- only: frr -->
1. **Sign everywhere (Task 1).** Every router gets the key and signs everything it sends. For CSNPs and PSNPs you use `authenticate snp send-only`: sign them, but don't reject unsigned ones yet.
2. **Turn SNP checking on (Task 2).** Only when all four routers sign do you change `send-only` to `validate`. Every SNP that arrives is already signed, so nothing gets dropped.
<!-- /only -->

<!-- only: srl -->
FRR has no send-only mode for Hellos and LSPs. Once an interface has `isis password md5`, FRR checks every Hello on that link, and once `domain-password` is set, it checks every LSP (see FRR's `isis_pdu.c` in the references). That's why Task 1 configures the SR Linux routers first, so they already sign when `r2` and `r4` start checking. Then configure `r2` and `r4` right after each other: `r2–r4` Hellos are dropped only for the few seconds between the two, well inside the hold time.
<!-- /only -->
<!-- only: frr -->
FRR has no send-only mode for Hellos and LSPs. Once an interface has `isis password md5`, FRR checks every Hello on that link, and once `domain-password` is set, it checks every LSP (see FRR's `isis_pdu.c` in the references). So in Task 1, configure the four routers right after each other. A link whose other end isn't configured yet loses its Hellos only for those few seconds, well inside the hold time.
<!-- /only -->

> **Note:** On FRR 10.4.1, the version in this lab, turning on `validate` first is worse than an outage. An FRR router with `authenticate snp validate` that receives an unsigned CSNP or PSNP can crash its IS-IS daemon (`isisd`) on an internal assertion. FRR's watchdog restarts it within seconds, but the restarted daemon reads only the startup configuration, so the lines you typed in this lab and in the earlier labs are gone. The two-pass order never sends an unsigned SNP to a validating router, so it doesn't hit the crash.

<!-- only: srl -->
**Predict.** In Task 1, `r1` signs before `r2` has the key, but `r1` checks with `loose`. Predict what happens to the `r1–r2` adjacency in that gap. What would happen if `r1` used `strict` instead?
<!-- /only -->
<!-- only: frr -->
**Predict.** You configure the routers one at a time. Predict what happens to the `r1–r2` adjacency in the gap after `r1` has `isis password md5` on `eth1` but `r2` does not yet. What decides whether it goes down, and what brings it back?
<!-- /only -->

<!-- only: srl -->
**Task 1.** Configure **RFC 5304 HMAC-MD5** authentication with shared secret `PyiteISIS` so that all four routers **sign** every IS-IS PDU (IIH, LSP, CSNP, PSNP), without yet rejecting unsigned ones. Go in this order: `r1`, `r3`, then `r2` and `r4` straight after each other.
<!-- /only -->
<!-- only: frr -->
**Task 1.** Configure **RFC 5304 HMAC-MD5** authentication with shared secret `PyiteISIS` so that all four routers **sign** every IS-IS PDU (IIH, LSP, CSNP, PSNP), with sequence-number PDUs in `send-only` mode. Configure the four routers right after each other:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core authentication key crypto-algorithm hmac-md5
set / network-instance default protocols isis instance core authentication key auth-password PyiteISIS
set / network-instance default protocols isis instance core authentication hello-authentication generate true
set / network-instance default protocols isis instance core authentication hello-authentication check-received loose
set / network-instance default protocols isis instance core authentication lsp-authentication generate true
set / network-instance default protocols isis instance core authentication lsp-authentication check-received loose
set / network-instance default protocols isis instance core authentication csnp-authentication generate true
set / network-instance default protocols isis instance core authentication csnp-authentication check-received loose
set / network-instance default protocols isis instance core authentication psnp-authentication generate true
set / network-instance default protocols isis instance core authentication psnp-authentication check-received loose
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth1
 isis password md5 PyiteISIS
exit
interface eth2
 isis password md5 PyiteISIS
exit
router isis core
 domain-password md5 PyiteISIS authenticate snp send-only
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols isis instance core authentication key crypto-algorithm hmac-md5
set / network-instance default protocols isis instance core authentication key auth-password PyiteISIS
set / network-instance default protocols isis instance core authentication hello-authentication generate true
set / network-instance default protocols isis instance core authentication hello-authentication check-received loose
set / network-instance default protocols isis instance core authentication lsp-authentication generate true
set / network-instance default protocols isis instance core authentication lsp-authentication check-received loose
set / network-instance default protocols isis instance core authentication csnp-authentication generate true
set / network-instance default protocols isis instance core authentication csnp-authentication check-received loose
set / network-instance default protocols isis instance core authentication psnp-authentication generate true
set / network-instance default protocols isis instance core authentication psnp-authentication check-received loose
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
interface eth1
 isis password md5 PyiteISIS
exit
interface eth2
 isis password md5 PyiteISIS
exit
router isis core
 domain-password md5 PyiteISIS authenticate snp send-only
exit
end
```
<!-- /only -->

```on:r2
configure terminal
interface eth1
 isis password md5 PyiteISIS
exit
interface eth2
 isis password md5 PyiteISIS
exit
router isis core
 domain-password md5 PyiteISIS authenticate snp send-only
exit
end
```

```on:r4
configure terminal
interface eth1
 isis password md5 PyiteISIS
exit
interface eth2
 isis password md5 PyiteISIS
exit
router isis core
 domain-password md5 PyiteISIS authenticate snp send-only
exit
end
```

<!-- only: srl -->
Check that every router now signs and that nothing went down: on `r1` the adjacency list still shows two neighbors `Up`, and on `r2` the running config shows `authenticate snp send-only`.
<!-- /only -->
<!-- only: frr -->
Check that nothing went down and that `r1` is in `send-only` mode:
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default protocols isis adjacency
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis neighbor
show running-config isisd
```
<!-- /only -->

<!-- only: srl -->
```on:r2
show isis neighbor
show running-config isisd
```
<!-- /only -->
<!-- only: frr -->
**Task 2.** Now that every router signs, turn SNP checking on everywhere. Typing the `domain-password` line again with `validate` replaces `send-only`:
<!-- /only -->

<!-- only: srl -->
**Task 2.** Now that every router signs, turn checking on everywhere. On SR Linux, `strict` replaces `loose`; on FRR, typing the `domain-password` line again with `validate` replaces `send-only`:
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router isis core
 domain-password md5 PyiteISIS authenticate snp validate
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core authentication hello-authentication check-received strict
set / network-instance default protocols isis instance core authentication lsp-authentication check-received strict
set / network-instance default protocols isis instance core authentication csnp-authentication check-received strict
set / network-instance default protocols isis instance core authentication psnp-authentication check-received strict
commit now
```

```on:r3
enter candidate
set / network-instance default protocols isis instance core authentication hello-authentication check-received strict
set / network-instance default protocols isis instance core authentication lsp-authentication check-received strict
set / network-instance default protocols isis instance core authentication csnp-authentication check-received strict
set / network-instance default protocols isis instance core authentication psnp-authentication check-received strict
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router isis core
 domain-password md5 PyiteISIS authenticate snp validate
exit
end
```
<!-- /only -->

```on:r2
configure terminal
router isis core
 domain-password md5 PyiteISIS authenticate snp validate
exit
end
```

```on:r4
configure terminal
router isis core
 domain-password md5 PyiteISIS authenticate snp validate
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     authentication mode md5 level-2
     authentication key-chain ISIS-KEYS level-2
    interface GigabitEthernet1
     isis authentication mode md5 level-2
     isis authentication key-chain ISIS-KEYS level-2
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irs-scty-0.html
eos:
  cmd: |
    router isis core
     authentication mode md5 level-2
     authentication key 0 PyiteISIS level-2
    interface Ethernet1
     isis authentication mode md5 level-2
     isis authentication key 0 PyiteISIS level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify all four adjacencies are `Up`, BFD stays `Up`, and `h1` reaches both `h2` (via `r3`) and overloaded `r2`'s loopback:

<!-- only: srl -->
```on:r1
show network-instance default protocols isis adjacency
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis neighbor
```
<!-- /only -->

```on:r4
show isis neighbor
show bfd peers
```

```bash on:h1
ping -c 2 192.168.2.10 && ping -c 2 10.255.0.2
```

<!-- only: srl -->
With every router signing and checking (`PyiteISIS`, `strict` on SR Linux, `validate` on FRR), the adjacency lists on `r1` and `r4` stay `Up`, and BFD stays `up`. Open **Capture** on `r1–r2` with the **IS-IS** preset and inspect any point-to-point (P2P) `HELLO` or `L2 CSNP`. Both vendors now include `Authentication TLV #10, length: 17`, starting with `0x36` (`54` = HMAC-MD5) and followed by the 16-byte digest.
<!-- /only -->
<!-- only: frr -->
When all four routers match (`PyiteISIS`, `validate`), `show isis neighbor` on `r1` and `r4` stays `Up`, and BFD stays `up`. Open **Capture** on `r1–r2` with the **IS-IS** preset and inspect any point-to-point (P2P) `HELLO` or `L2 CSNP`. Every PDU now includes `Authentication TLV #10, length: 17` starting with `0x36` (`54` = HMAC-MD5) and the 16-byte digest.

Step through the kinds of PDU that now carry a digest on `r1–r2`:

```show
title: RFC 5304 HMAC-MD5 (TLV 10 type 54) on every IS-IS PDU
text: After Task 2, Live mode animates authenticated P2P Hellos on r1–r2. Open Capture to inspect TLV 10 (HMAC-MD5 digest).
live: {link: "r1:eth1", filter: "isis", match: "HELLO", label: "P2P IIH (TLV 10 MD5)", color: "#1c7ed6"}
simplifies: One PDU of each kind; the digests are shortened and stand for any value.
simulate:
  - caption: r1's Hello out eth1 carries TLV 10, type 54 (HMAC-MD5), with a 16-byte digest of the whole PDU computed with the key PyiteISIS. r2 computes the same digest with its own copy of the key and accepts the Hello.
    send:
      - {from: r1, to: r2, label: "P2P IIH + TLV 10 (HMAC-MD5)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, TLV 10 type: 54 (HMAC-MD5), Digest: 3390334b…2ceb}, tag: [TLV 10 type]}
  - caption: r2's Hello is signed the same way, so r1 accepts it and the adjacency stays Up. The key itself never crosses the wire, only the digest.
    send:
      - {from: r2, to: r1, label: "P2P IIH + TLV 10 (HMAC-MD5)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0002, TLV 10 type: 54 (HMAC-MD5), Digest: 16 bytes}, tag: [TLV 10 type]}
  - caption: LSPs are signed too, by the domain-password under router isis. Every router checks the digest before installing the LSP, so a forged LSP without the key is dropped.
    send:
      - {from: r1, to: r2, label: "L2 LSP + TLV 10 (HMAC-MD5)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, TLV 10 type: 54 (HMAC-MD5), Digest: 16 bytes}, tag: [LSP ID, TLV 10 type]}
  - caption: The sequence-number PDUs that acknowledge LSPs and keep the databases in sync carry the digest as well, because Task 1 added authenticate snp send-only and Task 2 made it validate. Nothing an IS-IS router accepts on this link is unsigned.
    send:
      - {from: r2, to: r1, label: "L2 PSNP + TLV 10 (HMAC-MD5)", color: "#2b8a3e", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0002, Acks: r1.00-00, TLV 10 type: 54 (HMAC-MD5)}, tag: [Acks, TLV 10 type]}
```
<!-- /only -->

### What happened

<!-- only: srl -->
Task 1 made every router sign: `generate true` on SR Linux, and `isis password md5` with `domain-password md5 ... authenticate snp send-only` on FRR. SR Linux accepted unsigned PDUs (`loose`) and FRR didn't check SNPs yet, so the only PDUs dropped were `r2–r4` Hellos in the seconds between configuring `r2` and `r4`, far too short to bring that adjacency down.
<!-- /only -->
<!-- only: frr -->
Once all four routers had the key, every adjacency was `Up`, and `h1` reached both `h2` and `r2`'s loopback.
<!-- /only -->

<!-- only: srl -->
Task 2 then turned on `check-received strict` and `authenticate snp validate`, when every PDU arriving was already signed. All four adjacencies stayed `Up` under strict RFC 5304 verification. Sign first, check second is one way to roll authentication out across a live backbone without dropping adjacencies.
<!-- /only -->
<!-- only: frr -->
While only one end of a link had the key, that end discarded the other's Hellos, because a router configured for authentication drops a Hello without TLV 10 or with the wrong digest. With the routers configured right after each other, that gap was shorter than the hold time, so no adjacency went down. Task 2 turned on `validate` only when every router already signed its CSNPs and PSNPs, so it dropped nothing either. A capture of an IIH on `r1–r2` now carries the digest:
<!-- /only -->

<!-- only: srl -->
Step through the signed PDUs now crossing `r1`–`r2`, one type at a time:
<!-- /only -->
<!-- only: frr -->
```text
	    Authentication TLV #10, length: 17
	      HMAC-MD5 password: 3390334b8fd8cdab97c3b3b4bcdf2ceb (unchecked)
```
<!-- /only -->

<!-- only: srl -->
```show
title: RFC 5304 HMAC-MD5 (TLV 10 type 54) on every IS-IS PDU
text: After Task 2, Live mode animates authenticated P2P Hellos on r1–r2; open Capture to inspect TLV 10 (HMAC-MD5 digest). Simulate steps through a Hello, an LSP and a PSNP, each signed.
live: {link: "r1:e1-1", filter: "isis", match: "HELLO", label: "P2P IIH (TLV 10 MD5)", color: "#1c7ed6"}
simulate:
  - caption: "Each Hello now carries TLV 10 with authentication type 54 (0x36, HMAC-MD5) and a 16-byte digest computed over the PDU with the shared secret. r1 and r2 recompute it on receipt; the digests match, so the adjacency stays Up."
    send:
      - {from: r1, to: r2, label: "P2P IIH + TLV 10 (HMAC-MD5)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s", "Auth Type": "54 (HMAC-MD5)"}, tag: ["Auth Type"]}
      - {from: r2, to: r1, label: "P2P IIH + TLV 10 (HMAC-MD5)", color: "#1c7ed6", at: 0.6, pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s", "Auth Type": "54 (HMAC-MD5)"}, tag: ["Auth Type"]}
  - caption: "LSPs are signed too. Before computing or checking the digest, both ends zero Remaining Lifetime, Checksum and the digest slot, so r1.00-00 still verifies after it has aged on its way across the network."
    send:
      - {from: r1, to: r2, label: "L2 LSP + TLV 10 (HMAC-MD5)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00", TLVs: "TLV 10 (HMAC-MD5)", "Auth Type": "54 (HMAC-MD5)"}, tag: ["LSP ID", "Auth Type"]}
  - caption: "Even the acknowledgment is signed: r2's PSNP for r1.00-00 carries TLV 10 as well, like every CSNP. With strict checking, any IS-IS PDU without a valid digest is dropped, so a device that doesn't know the secret can't join or inject an LSP."
    send:
      - {from: r2, to: r1, label: "L2 PSNP + TLV 10 (HMAC-MD5)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0002.00", "Auth Type": "54 (HMAC-MD5)"}, tag: ["Auth Type"]}
```
<!-- /only -->
<!-- only: frr -->
tcpdump says `unchecked` because it doesn't know the key. The routers do, and they check every Hello, LSP and sequence-number PDU.
<!-- /only -->

> **Think about it:** RFC 5304 HMAC-MD5 has no Key ID field, so a receiver can only try each candidate key in turn (§2). How does **RFC 5310** (the HMAC-SHA family and a 2-byte Key ID) make key rollover simpler?

<!-- only: srl -->
Step through the gap in Task 1 between configuring `r1` and configuring `r2`, and what `strict` would have done there:
<!-- /only -->
<!-- only: frr -->
Step through the moment between configuring `r1` and configuring `r2`:
<!-- /only -->

<!-- only: srl -->
```show
title: One end has the key, the other doesn't yet
text: r1 e1-1 after Task 1's r1 block (signing, checking loose); r2 isn't configured yet.
simplifies: Times squeezed into steps; the north path's traffic is drawn once.
simulate:
  - caption: r1 now signs its Hellos. r2's Hellos carry no TLV 10, but with check-received loose r1 accepts them, and r2, with no key yet, accepts r1's signed ones. The adjacency stays Up.
    send:
      - {from: r2, to: r1, label: "IIH, no TLV 10", color: "#e8590c", pdu: {proto: IS-IS P2P IIH, Auth Type: none}, tag: [Auth Type]}
      - {from: r1, to: r2, label: "IIH + TLV 10", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}
    ports: {r1:e1-1: {text: "adj Up, loose", tone: ok}}
  - caption: "What if r1 had gone straight to strict? It would discard r2's unsigned Hellos, hear nothing valid until its hold timer expired, then drop the adjacency and flood an LSP without r2. Traffic that used r1–r2 would move to the other paths."
    send:
      - {from: r2, to: r1, label: "IIH, no TLV 10", color: "#c92a2a", drop: "r1 strict: authentication required", pdu: {proto: IS-IS P2P IIH, Auth Type: none}, tag: [Auth Type]}
    ports: {r1:e1-1: {text: "strict: adj Down", tone: bad}, r2:eth1: {text: adj Down, tone: bad}}
    links: {r1:e1-1: blocked}
  - caption: Back to the real order. Once r2 has the key, both ends sign, so when Task 2 turns on strict and validate there is no unsigned PDU left to drop, and the adjacency never goes down.
    ports: {r1:e1-1: {text: "adj Up, HMAC-MD5", tone: ok}, r2:eth1: {text: "adj Up, HMAC-MD5", tone: ok}}
    links: {r1:e1-1: up}
    send:
      - {from: r2, to: r1, label: "IIH + TLV 10", color: "#2b8a3e", pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: One end has the key, the other doesn't yet
text: r1 eth1 has isis password md5; r2 isn't configured yet.
simplifies: Times squeezed into steps; the north path's traffic is drawn once.
simulate:
  - caption: r1 now signs its Hellos and requires a valid digest on r2's. r2's Hellos carry no TLV 10, so r1 discards them.
    send:
      - {from: r2, to: r1, label: "IIH, no TLV 10", color: "#c92a2a", drop: "r1: authentication required", pdu: {proto: IS-IS P2P IIH, Auth Type: none}, tag: [Auth Type]}
      - {from: r1, to: r2, label: "IIH + TLV 10", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}
  - caption: If r2 is still unconfigured when r1's hold timer expires, r1 drops the adjacency and floods an LSP without r2. Traffic that used r1–r2 moves to the other paths.
    ports: {r1:eth1: {text: adj Down, tone: bad}, r2:eth1: {text: adj Down, tone: bad}}
    links: {r1:eth1: blocked}
  - caption: Once r2 has the same key and mode, both sides accept each other's Hellos and the adjacency comes back Up.
    ports: {r1:eth1: {text: "adj Up, HMAC-MD5", tone: ok}, r2:eth1: {text: "adj Up, HMAC-MD5", tone: ok}}
    links: {r1:eth1: up}
    send:
      - {from: r2, to: r1, label: "IIH + TLV 10", color: "#2b8a3e", pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}
```
<!-- /only -->

```quiz
question: "What actually crosses the wire in TLV 10 with HMAC-MD5?"
choices:
  - text: "Type 54 and a 16-byte digest of the PDU computed with the secret; the secret itself never appears"
    correct: true
    why: "The receiver recomputes the digest with its own copy of the key. A capture shows only the digest, which is why tcpdump prints it as unchecked."
  - text: "The secret PyiteISIS, encrypted"
    why: "Nothing is encrypted and the secret isn't sent in any form. That's the difference from cleartext type 1."
  - text: "The secret in plain text, as with type 1"
    why: "That was the old cleartext mode RFC 5304 replaced, precisely because captures exposed the password."
```

```quiz
question: "Why does RFC 5304 zero Remaining Lifetime and Checksum before hashing an LSP?"
choices:
  - text: "Remaining Lifetime counts down as the LSP ages, so hashing its live value would break the digest after one second"
    correct: true
    why: "The originator and every router that checks the digest set both fields to zero first (RFC 5304 §2), so they all hash the same bytes."
  - text: "To hide the lifetime from attackers"
    why: "The fields are still sent normally; they're only zeroed in the copy that gets hashed."
  - text: "Because MD5 can't hash numbers"
    why: "MD5 hashes any bytes. The point is that the lifetime keeps changing after the LSP is signed."
```

<!-- only: srl -->
```quiz
question: "On SR Linux you set the authentication key but leave the other settings at their defaults. What happens on r1–r2?"
choices:
  - text: "r1 signs nothing and checks nothing, so strict r2 drops r1's Hellos and the adjacency goes down"
    correct: true
    why: "With generate false and check-received disable, the key is unused. Each PDU type needs generate true and check-received strict (or loose)."
  - text: "Everything is signed and checked, because the key implies it"
    why: "That's the trap: the key alone turns nothing on."
  - text: "Only Hellos are signed"
    why: "Hellos, LSPs, CSNPs and PSNPs each have their own toggles, and all start off."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "On FRR, you set domain-password md5 but forget authenticate snp. What is still unprotected?"
choices:
  - text: "CSNPs and PSNPs, which are sent and accepted without a digest"
    correct: true
    why: "domain-password alone signs and checks LSPs only. authenticate snp validate extends it to the sequence-number PDUs."
  - text: "LSPs"
    why: "domain-password signs and checks LSPs; that part works."
  - text: "Nothing: domain-password covers every PDU type"
    why: "That's the trap. Hellos need isis password per interface, and SNPs need authenticate snp."
```
<!-- /only -->

## Summary

- Without authentication, any device on a link can inject forged LSPs and purges. A cleartext password is visible in every capture.
- HMAC-MD5 attaches a 16-byte digest computed from the packet and a shared secret. The secret itself never crosses the wire.
- Remaining Lifetime, Checksum and the digest slot are set to zero before hashing, so an LSP still verifies after it has aged.
- Hellos are authenticated per link. LSPs, CSNPs and PSNPs are authenticated per level, with the domain password at Level 2.
<!-- only: srl -->
- On SR Linux, configuring the key alone neither signs nor checks anything. Generation and checking must be turned on for each PDU type.
<!-- /only -->
<!-- only: frr -->
- On FRR, the domain password alone signs and checks LSPs only. CSNPs and PSNPs need the authenticate snp option as well.
<!-- /only -->
- Roll authentication out in two passes: every router signs first, and only then do routers reject unsigned packets.
- Authentication proves that the sender holds the key. It does not encrypt, stop replays, or protect against a router that has been compromised.
<!-- only: srl -->
- You took SR Linux and FRR routers through both passes, and all four adjacencies stayed Up with every IS-IS packet signed and checked.
<!-- /only -->
<!-- only: frr -->
- You took four FRR routers through both passes, and all four adjacencies stayed Up with every IS-IS packet signed and checked.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| HMAC-MD5 | A keyed hash that turns a packet and a shared secret into a 16-byte digest | Concepts for this lab |
| Authentication (TLV 10) | The field that carries the password or digest; type 1 is cleartext and type 54 is HMAC-MD5 | Concepts for this lab |
| Digest | The result of the keyed hash, which the receiver recomputes and compares | Concepts for this lab |
| Hello authentication | Per-link authentication that keeps rogue neighbors from forming adjacencies | Concepts for this lab |
| Domain password | The key for Level 2 LSPs, CSNPs and PSNPs | Concepts for this lab |
| Area password | The key for Level 1 LSPs, CSNPs and PSNPs | Concepts for this lab |
| Key ID | The 2-byte number RFC 5310 adds, so that routers can hold two keys during a change | Concepts for this lab |
<!-- only: srl -->
| Loose checking | The SR Linux setting that accepts a packet with no digest, for use during a rollout | Enabling strict HMAC-MD5 across SR Linux and FRR |
| Strict checking | The SR Linux setting used once every router signs, which drops packets without a valid digest | Enabling strict HMAC-MD5 across SR Linux and FRR |
<!-- /only -->
<!-- only: frr -->
| Send-only | The FRR option that signs CSNPs and PSNPs but accepts unsigned ones, for use during a rollout | Concepts for this lab |
| Validate | The FRR option that signs CSNPs and PSNPs and rejects any without a valid digest | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-operations-convergence-hmac-md5-auth
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-operations-convergence-hmac-md5-auth-frr
```
<!-- /only -->

## Security lens

- RFC 5304 HMAC-MD5 makes forgery much harder, but it is not perfect. It does not prevent replay attacks ([RFC 5304 §3.1](https://www.rfc-editor.org/rfc/rfc5304.html#section-3.1)), it has no Key ID, and the RFC notes research concerns about MD5, with no published attack on HMAC-MD5 when it was written ([RFC 5304 §3.2](https://www.rfc-editor.org/rfc/rfc5304.html#section-3.2)).
<!-- only: srl -->
- Leaving `check-received loose` enabled after a migration silently accepts unauthenticated PDUs, defeating authentication completely.
- Notice it: `info from state network-instance default protocols isis instance core authentication` on SR Linux or `show isis summary` on FRR shows `loose` mode or rising authentication-failure drop counters.
- Stop it: enforce `check-received strict` everywhere once migrated, and move to RFC 5310 (HMAC-SHA-256 with keychains) on platforms that support it.
<!-- /only -->
<!-- only: frr -->
- Leaving `authenticate snp send-only` in place after a migration means unauthenticated CSNPs and PSNPs are still accepted.
- Notice it: `show isis summary` shows rising `Auth Failures` counters, or `show running-config isisd` shows `authenticate snp send-only` left over after a migration.
- Stop it: use `authenticate snp validate` everywhere once migrated, and move to RFC 5310 (HMAC-SHA-256 with keychains) on platforms that support it.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Design a zero-loss phased rollout sequence to enable IS-IS authentication across a live 150-router multi-vendor backbone using `loose` / `send-only` modes without bouncing a single adjacency.
<!-- /only -->
<!-- only: frr -->
1. Design a zero-loss phased rollout sequence to enable IS-IS authentication across a live 150-router multi-vendor backbone using `send-only` modes without bouncing a single adjacency.
<!-- /only -->
2. Why authenticate CSNPs and PSNPs (`authenticate snp validate`) in addition to LSPs and Hellos? RFC 5304 §2 says which key each of those PDU types uses.

## Reference

- [RFC 5304 §1–§3](https://www.rfc-editor.org/rfc/rfc5304.html#section-2): IS-IS Cryptographic Authentication (HMAC-MD5, TLV 10 Auth Type 54, cleartext is type 1) and zeroing mutable LSP fields, the purge rules, the transition mode and the set of passwords (§2); the aim and the limits of the mechanism, including replay (§3.1) and the MD5 discussion (§3.2); October 2008, replacing RFC 3567 of July 2003 (header); widely implemented by 1999 and fairly widely deployed by 2008 (§3.4; Introduction)
- [RFC 5310 §2–§3](https://www.rfc-editor.org/rfc/rfc5310.html#section-2): IS-IS Generic Cryptographic Authentication (HMAC-SHA-1 to SHA-512, 2-byte Key IDs, TLV 10 Auth Type 3)
<!-- only: srl -->
- [Nokia SR Linux 25.7 IS-IS guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): PDU authentication options (`authentication key`, `generate`, `check-received`) and their defaults
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis password md5` and `domain-password md5`
- [FRR isisd source, isis_pdu.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_pdu.c): sequence-number PDUs are checked only with `authenticate snp validate`
