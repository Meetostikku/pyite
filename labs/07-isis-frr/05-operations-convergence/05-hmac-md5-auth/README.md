# Cryptographic authentication with HMAC-MD5 (RFC 5304)

## Scenario

Your Level 2 Intermediate System to Intermediate System (IS-IS) diamond now has overload protection, standardized `3600 s` Link State Protocol Data Unit (LSP) timers with Purge Originator Identification (POI), fast `50 ms` Shortest Path First (SPF) backoff, and sub-second Bidirectional Forwarding Detection (BFD) across the active south path (`r1–r3–r4`). One critical gap remains: every IS-IS Protocol Data Unit (PDU) is still unauthenticated. In this lab you lock down all four routers with Request for Comments (RFC) 5304 Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5) authentication.

| Node | Shared key | Hello scope (per interface) | LSP and sequence-number PDU scope (per instance) |
|------|------------|-----------------------------|----------------------------------|
| `r1`–`r4` | `PyiteISIS` (`md5`) | `isis password md5` on `eth1` and `eth2` | `domain-password md5 ... authenticate snp validate` |

## Concepts for this lab

In the first four labs (`isis-operations-convergence-bfd-for-isis-frr`, and reading lesson `isis-reading-operations-security`), you hardened IS-IS availability and convergence. This final lab closes the biggest remaining control-plane gap: **cryptographic PDU authentication**.

**RFC 5304 HMAC-MD5 (TLV 10 Type 54).** Without authentication, any rogue device on an Ethernet segment can inject forged Link State Protocol Data Units (LSPs) or purges and hijack the entire Interior Gateway Protocol (IGP) domain. Original IS-IS cleartext passwords (Type-Length-Value, TLV 10 Type `1`) sent the secret in plain sight in every packet capture. **Request for Comments (RFC) 5304** replaced cleartext with **Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5)** inside **TLV 10 (*Authentication*)** carrying Length `17`, Authentication Type **`54` (`0x36`)**, and a 16-byte cryptographic digest.

Step through a forged LSP arriving with and without authentication, in a what-if where an attacker's device is spliced into `r1–r2`:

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

Signing an IS-IS LSP has one clever wrinkle: an LSP's `Remaining Lifetime` counts down every second at every router, and its `Checksum` is computed over the finished PDU, digest included, so it can't also be an input to the digest. Hashing the raw bytes would break the signature one second after origination. **RFC 5304 §2** solves this by having both sender and receiver temporarily **zero** three mutable fields — `Remaining Lifetime`, `Checksum`, and the 16-byte digest slot inside TLV 10 — before computing HMAC-MD5 with the shared secret (`PyiteISIS`), so LSPs age cleanly across hops without breaking verification.

Step through why an LSP's signature survives the trip across the diamond:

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

**Two authentication scopes.** IS-IS separates authentication into two independent layers:
- **Per-link Hello authentication** (`isis password md5` per interface on FRR) protects Intermediate System Hellos (IIHs) so rogue neighbors cannot form adjacencies.
- **Domain-wide LSP and Sequence Numbers PDU (SNP) authentication** (`domain-password md5 ...` under `router isis` for Level 2; `area-password` is the Level 1 equivalent) protects LSPs, Complete Sequence Numbers PDUs (CSNPs), and Partial Sequence Numbers PDUs (PSNPs) across the entire Level 2 domain so forged updates or sequence-number checklists are rejected everywhere.

Watch one FRR operational trap: `domain-password md5 <key>` on its own signs and checks LSPs only. The CSNPs and PSNPs stay unsigned unless you add `authenticate snp send-only` (sign them, accept unsigned ones: useful during a rollout) or `authenticate snp validate` (sign them and reject any without a valid digest).

Step through the two scopes and FRR's SNP trap on `r1–r2`:

```show
title: Which PDUs get signed
text: r1 and r2 after Task 1, step by step through the settings.
simplifies: One PDU of each type on r1–r2; the table is what carries TLV 10.
tables:
  "Signed on r1–r2":
    columns: [PDU, setting, signed]
    rows:
      - [IIH, isis password md5, "-"]
      - [LSP, domain-password md5, "-"]
      - [CSNP and PSNP, authenticate snp, "-"]
simulate:
  - caption: isis password md5 on eth1 signs the Hellos on that one link, so only a router with the key becomes r1's neighbor there.
    send: [{from: r1, to: r2, label: "IIH + TLV 10", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}]
    tables: {"Signed on r1–r2": {set: [[IIH, isis password md5, "yes, per link"]]}}
  - caption: domain-password md5 under router isis signs every Level 2 LSP the router sends, on every link.
    send: [{from: r1, to: r2, label: "LSP + TLV 10", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}]
    tables: {"Signed on r1–r2": {set: [[LSP, domain-password md5, "yes, domain-wide"]]}}
  - caption: On its own, domain-password leaves CSNPs and PSNPs unsigned, so a forged CSNP could still make routers request or re-flood LSPs.
    send: [{from: r2, to: r1, label: "CSNP, unsigned", color: "#c92a2a", pdu: {proto: IS-IS L2 CSNP, Auth Type: none}, tag: [Auth Type]}]
    tables: {"Signed on r1–r2": {set: [[CSNP and PSNP, "domain-password alone", "no"]]}}
  - caption: Adding authenticate snp validate signs them too and rejects any without a valid digest. send-only would sign them but still accept unsigned ones, which is useful during a rollout.
    send: [{from: r2, to: r1, label: "CSNP + TLV 10", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Auth Type: 54 (HMAC-MD5)}, new: [Auth Type], tag: [Auth Type]}]
    tables: {"Signed on r1–r2": {set: [[CSNP and PSNP, authenticate snp validate, "yes, and checked"]]}}
```

**What happens on mismatch and what you see in `show` output.** If either key or mode mismatches on `r1–r2`, the receiver silently drops incoming Hellos or LSPs while the adjacency times out to `Down`. When all four routers match (`PyiteISIS`, `validate`), `show isis neighbor` on `r1` and `r4` stays `Up`, BFD stays `up`, and **Capture** on `r1–r2` shows `Authentication TLV #10, length: 17` with the 16-byte HMAC-MD5 digest on every Hello, LSP, CSNP, and PSNP.

<details class="deeper"><summary>Going deeper: the authentication rules that are easy to get wrong</summary>

**Three key scopes, not two.** The International Organization for Standardization (ISO) standard ISO/IEC 10589 and RFC 5304 let a router authenticate three things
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

## Before you start

- `isis-reading-operations-security`: IS-IS authentication (RFC 5304, RFC 5310).
- `isis-operations-convergence-bfd-for-isis-frr`: BFD for IS-IS (RFC 6213).

## Enabling strict HMAC-MD5 on every router

**Predict.** You configure the routers one at a time. Predict what happens to the `r1–r2` adjacency in the moment after `r1` has `isis password md5` on `eth1` but `r2` does not yet, and what type byte (`0x36` = `54`) will appear in TLV 10 in **Capture**.

**Task 1.** Configure **RFC 5304 HMAC-MD5** authentication with shared secret `PyiteISIS` for **all** IS-IS PDUs (IIH, LSP, CSNP, PSNP) on all four routers:

```on:r1
configure terminal
interface eth1
 isis password md5 PyiteISIS
exit
interface eth2
 isis password md5 PyiteISIS
exit
router isis core
 domain-password md5 PyiteISIS authenticate snp validate
exit
end
```

```on:r3
configure terminal
interface eth1
 isis password md5 PyiteISIS
exit
interface eth2
 isis password md5 PyiteISIS
exit
router isis core
 domain-password md5 PyiteISIS authenticate snp validate
exit
end
```

```on:r2
configure terminal
interface eth1
 isis password md5 PyiteISIS
exit
interface eth2
 isis password md5 PyiteISIS
exit
router isis core
 domain-password md5 PyiteISIS authenticate snp validate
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/configuration/xe-16/isis-xe-16-book.html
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

```on:r1
show isis neighbor
```

```on:r4
show isis neighbor
show bfd peers
```

```bash on:h1
ping -c 2 192.168.2.10 && ping -c 2 10.255.0.2
```

Open **Capture** on `r1–r2` with the **IS-IS** preset and inspect any point-to-point (P2P) `HELLO` or `L2 CSNP`: every PDU now includes `Authentication TLV #10, length: 17` starting with `0x36` (`54` = HMAC-MD5) and the 16-byte digest.

Step through the kinds of PDU that now carry a digest on `r1–r2`:

```show
title: RFC 5304 HMAC-MD5 (TLV 10 type 54) on every IS-IS PDU
text: After Task 1, Live mode animates authenticated P2P Hellos on r1–r2. Open Capture to inspect TLV 10 (HMAC-MD5 digest).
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
  - caption: The sequence-number PDUs that acknowledge LSPs and keep the databases in sync carry the digest as well, because Task 1 added authenticate snp validate. Nothing an IS-IS router accepts on this link is unsigned.
    send:
      - {from: r2, to: r1, label: "L2 PSNP + TLV 10 (HMAC-MD5)", color: "#2b8a3e", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0002, Acks: r1.00-00, TLV 10 type: 54 (HMAC-MD5)}, tag: [Acks, TLV 10 type]}
```

### What happened

Once all four routers had the key, every adjacency came back `Up` and `h1` reached both `h2` and `r2`'s loopback. While only one end of a link had the key, that adjacency went down: a router configured for authentication discards a Hello without TLV 10 or with the wrong digest, so it stops hearing its neighbor until both ends match. A capture of an IIH on `r1–r2` now carries the digest:

```text
	    Authentication TLV #10, length: 17
	      HMAC-MD5 password: 3390334b8fd8cdab97c3b3b4bcdf2ceb (unchecked)
```

tcpdump says `unchecked` because it doesn't know the key; the routers do, and they check every Hello, LSP and sequence-number PDU. The secret itself never crosses the wire, only the digest of the PDU computed with it.

> **Think about it:** RFC 5304 HMAC-MD5 has no Key ID field, making live secret rotation disruptive unless checking is temporarily relaxed. How does **RFC 5310** (HMAC-SHA-256 + 2-byte Key ID + keychains) enable hitless key rollover?

Step through the moment between configuring `r1` and configuring `r2`:

```show
title: One end has the key, the other doesn't yet
text: r1 eth1 has isis password md5; r2 isn't configured yet.
simplifies: Times squeezed into steps; the north path's traffic is drawn once.
simulate:
  - caption: r1 now signs its Hellos and requires a valid digest on r2's. r2's Hellos carry no TLV 10, so r1 discards them.
    send:
      - {from: r2, to: r1, label: "IIH, no TLV 10", color: "#c92a2a", drop: "r1: authentication required", pdu: {proto: IS-IS P2P IIH, Auth Type: none}, tag: [Auth Type]}
      - {from: r1, to: r2, label: "IIH + TLV 10", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}
  - caption: r1 hears nothing valid from r2 until its hold timer expires, then drops the adjacency and floods an LSP without r2. Traffic that used r1–r2 moves to the other paths.
    ports: {r1:eth1: {text: adj Down, tone: bad}, r2:eth1: {text: adj Down, tone: bad}}
    links: {r1:eth1: blocked}
  - caption: Once r2 has the same key and mode, both sides accept each other's Hellos and the adjacency comes back Up.
    ports: {r1:eth1: {text: "adj Up, HMAC-MD5", tone: ok}, r2:eth1: {text: "adj Up, HMAC-MD5", tone: ok}}
    links: {r1:eth1: up}
    send:
      - {from: r2, to: r1, label: "IIH + TLV 10", color: "#2b8a3e", pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}
```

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
  - text: "Both change as the LSP ages and is flooded, so hashing them would break the digest after one second"
    correct: true
    why: "Zeroing the changing fields lets every router along the way check the same digest the originator wrote."
  - text: "To hide the lifetime from attackers"
    why: "The fields are still sent normally; they're only zeroed in the copy that gets hashed."
  - text: "Because MD5 can't hash numbers"
    why: "MD5 hashes any bytes. The point is that these particular bytes keep changing."
```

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-hmac-md5-auth-frr
```

## Security lens

- RFC 5304 HMAC-MD5 stops off-path and on-link forgery, but MD5 is cryptographically aged and RFC 5304 lacks replay protection across router restarts and lacks a Key ID for hitless rotation.
- Leaving `authenticate snp send-only` in place after a migration means unauthenticated CSNPs and PSNPs are still accepted.
- Notice it: `show isis summary` shows rising `Auth Failures` counters, or `show running-config isisd` shows `authenticate snp send-only` left over after a migration.
- Stop it: use `authenticate snp validate` everywhere once migrated, and move to RFC 5310 (HMAC-SHA-256 with keychains) on platforms that support it.

## Further consideration

1. Design a zero-loss phased rollout sequence to enable IS-IS authentication across a live 150-router multi-vendor backbone using `send-only` modes without bouncing a single adjacency.
2. Why does RFC 5304 require authenticating CSNPs and PSNPs (`authenticate snp validate`) in addition to LSPs and Hellos?

## Reference

- [RFC 5304 §2](https://www.rfc-editor.org/rfc/rfc5304#section-2): IS-IS Cryptographic Authentication (HMAC-MD5, TLV 10 Auth Type 54) and zeroing mutable LSP fields
- [RFC 5310 §3](https://www.rfc-editor.org/rfc/rfc5310#section-3): IS-IS Generic Cryptographic Authentication (HMAC-SHA, Key IDs, TLV 10 Auth Type 3)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis password md5` and `domain-password md5`
- [FRR isisd source, isis_pdu.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_pdu.c): sequence-number PDUs are checked only with `authenticate snp validate`
