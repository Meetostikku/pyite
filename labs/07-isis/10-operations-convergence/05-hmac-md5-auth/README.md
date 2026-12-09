# Cryptographic authentication across SR Linux and FRR (RFC 5304)

## Scenario

Your Level 2 Intermediate System to Intermediate System (IS-IS) diamond now has overload protection, standardized `3600 s` Link State Protocol Data Unit (LSP) timers with Purge Originator Identification (POI), fast `50 ms` Shortest Path First (SPF) backoff, and Bidirectional Forwarding Detection (BFD), seconds instead of a 30 s hold time, across the active south path (`r1–r3–r4`). One critical gap remains: every IS-IS Protocol Data Unit (PDU) is still unauthenticated. In this lab you lock down all four routers with Request for Comments (RFC) 5304 Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5) authentication.

| Node | Platform | Shared key | Scope |
|------|----------|------------|-------|
| `r1`, `r3` | Nokia Service Router Linux (SR Linux) | `PyiteISIS` (`hmac-md5`) | `generate true` + `check-received strict` on Hello, LSP, CSNP (Complete Sequence Numbers PDU), PSNP (Partial Sequence Numbers PDU) |
| `r2`, `r4` | FRRouting (FRR) | `PyiteISIS` (`md5`) | `isis password md5` per interface + `domain-password md5 ... authenticate snp validate` |

## Concepts for this lab

In the first four labs (`isis-operations-convergence-bfd-for-isis`, and reading lesson `isis-reading-operations-security`), you hardened IS-IS availability and convergence. This final lab closes the biggest remaining control-plane gap: **cryptographic PDU authentication**.

**RFC 5304 HMAC-MD5 (TLV 10 Type 54).** Without authentication, any rogue device on an Ethernet segment can inject forged LSPs or purges and hijack the entire Interior Gateway Protocol (IGP) domain. Original IS-IS cleartext passwords (TLV 10 Type `1`) sent the secret in plain sight in every packet capture. **RFC 5304** replaced cleartext with **HMAC-MD5** inside **Type-Length-Value (TLV) 10 (*Authentication*)** carrying Length `17`, Authentication Type **`54` (`0x36`)**, and a 16-byte cryptographic digest.

Step through a forged LSP arriving with and without authentication, in a what-if where an attacker's device is spliced into `r1–r2`:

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
    ports: {r3:e1-2: {text: digest ok, tone: ok}}
  - caption: By the time the LSP reaches r1 its lifetime has counted down. That field is zeroed before hashing, so the digest still matches. Hashing the raw bytes would have failed one second after r4 sent it.
    send: [{from: r3, to: r1, label: "LSP r4, signed", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 3598 s, Auth Type: 54 (HMAC-MD5), Digest: "3390...2ceb"}, new: [Lifetime], tag: [Auth Type]}]
    tables: {"Fields while hashing": {set: [[Remaining Lifetime, "3598", "0"]]}}
    ports: {r1:e1-2: {text: digest ok, tone: ok}}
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

**Two authentication scopes and vendor toggles.** IS-IS separates authentication into two independent layers:
- **Per-link Hello authentication** (`isis password md5` per interface on FRR; `hello-authentication` on SR Linux) protects Intermediate System Hellos (IIHs) so rogue neighbors cannot form adjacencies.
- **Domain-wide LSP/SNP authentication** (`domain-password md5 ... authenticate snp validate` on FRR; `lsp`, `csnp`, and `psnp-authentication` on SR Linux) protects LSPs, CSNPs, and PSNPs across the entire Level 2 domain so forged updates or sequence-number checklists are rejected everywhere.

Watch one SR Linux 25.10 operational trap: configuring `authentication key` alone leaves `generate false` and `check-received disable` on all four PDU types. You must explicitly enable `generate true` and `check-received strict` (or `loose` temporarily during hitless live rollouts so unauthenticated neighbors stay `Up` while you migrate the domain) for `hello`, `lsp`, `csnp`, and `psnp`.

Step through that trap on `r1`, one setting at a time:

```show
title: A key alone signs nothing
text: r1 (SR Linux) during Task 1, with r2 (FRR) already signing and checking.
simplifies: One Hello per step; LSPs, CSNPs and PSNPs follow the same settings with their own toggles.
tables:
  "r1 Hello authentication":
    columns: [setting, value, effect]
    rows:
      - [authentication key, "-", "-"]
      - [generate, "false", "-"]
      - [check-received, disable, "-"]
simulate:
  - caption: With only the key set, generate is still false, so r1's Hellos carry no TLV 10. r2 checks strictly and drops them.
    send: [{from: r1, to: r2, label: "IIH, no TLV 10", color: "#c92a2a", drop: "r2: no valid digest", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Auth Type: none}, tag: [Auth Type]}]
    tables: {"r1 Hello authentication": {set: [[authentication key, PyiteISIS, nothing signed yet]]}}
  - caption: generate true makes r1 sign its Hellos with HMAC-MD5. r2 accepts them now.
    send: [{from: r1, to: r2, label: "IIH + TLV 10", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Auth Type: 54 (HMAC-MD5)}, new: [Auth Type], tag: [Auth Type]}]
    tables: {"r1 Hello authentication": {set: [[generate, "true", "r1 signs"]]}}
  - caption: check-received strict makes r1 reject any Hello without a valid digest too. loose would accept unsigned Hellos but still reject wrong digests, useful while the rest of the domain is migrated.
    send: [{from: r2, to: r1, label: "IIH + TLV 10", color: "#2b8a3e", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0002, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}]
    tables: {"r1 Hello authentication": {set: [[check-received, strict, "r1 checks"]]}}
```

**What happens on mismatch and what you see in `show` output.** If either key or mode mismatches on `r1–r2`, the receiver silently drops incoming Hellos or LSPs and increments its authentication-failure counter while the adjacency times out to `Down`. When both vendors match (`PyiteISIS`, strict mode), `show network-instance default protocols isis adjacency` on `r1` and `show isis neighbor` on `r4` remain `Up`, BFD stays `up`, and **Capture** on `r1–r2` shows `Authentication TLV #10, length: 17` starting with `0x36` (`54`) followed by the 16-byte HMAC-MD5 digest on every Hello, LSP, CSNP, and PSNP.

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

- `isis-reading-operations-security`: RFC 5304 HMAC-MD5, zeroing mutable LSP fields, and RFC 5310 keychains.
- `isis-operations-convergence-bfd-for-isis`: BFD for IS-IS (RFC 6213).

## Enabling strict HMAC-MD5 across SR Linux and FRR

<details class="deeper"><summary>Going deeper: how RFC 5304 signs LSPs whose Remaining Lifetime changes every hop</summary>

Because an LSP's `Remaining Lifetime` counts down at every router and its `Checksum` is computed over the finished PDU (digest included), hashing the raw bytes would break the signature one second after origination. RFC 5304 §2 solves this by zeroing three mutable fields — `Remaining Lifetime`, `Checksum`, and the 16-byte digest slot inside TLV 10 — before computing HMAC-MD5. Every receiver performs the exact same zeroing before verifying the digest, so LSPs age cleanly across hops without invalidating the signature.

</details>

**Predict.** Before applying Task 1, predict what would happen on `r1–r2` if you set `authentication key` on `r1` without `hello-authentication generate true`, and what type byte (`0x36` = `54`) will appear in TLV 10 in **Capture**.

**Task 1.** Configure **RFC 5304 HMAC-MD5** authentication with shared secret `PyiteISIS` for **all** IS-IS PDUs (IIH, LSP, CSNP, PSNP) on all four routers:

```on:r1
enter candidate
set / network-instance default protocols isis instance core authentication key crypto-algorithm hmac-md5
set / network-instance default protocols isis instance core authentication key auth-password PyiteISIS
set / network-instance default protocols isis instance core authentication hello-authentication generate true
set / network-instance default protocols isis instance core authentication hello-authentication check-received strict
set / network-instance default protocols isis instance core authentication lsp-authentication generate true
set / network-instance default protocols isis instance core authentication lsp-authentication check-received strict
set / network-instance default protocols isis instance core authentication csnp-authentication generate true
set / network-instance default protocols isis instance core authentication csnp-authentication check-received strict
set / network-instance default protocols isis instance core authentication psnp-authentication generate true
set / network-instance default protocols isis instance core authentication psnp-authentication check-received strict
commit now
```

```on:r3
enter candidate
set / network-instance default protocols isis instance core authentication key crypto-algorithm hmac-md5
set / network-instance default protocols isis instance core authentication key auth-password PyiteISIS
set / network-instance default protocols isis instance core authentication hello-authentication generate true
set / network-instance default protocols isis instance core authentication hello-authentication check-received strict
set / network-instance default protocols isis instance core authentication lsp-authentication generate true
set / network-instance default protocols isis instance core authentication lsp-authentication check-received strict
set / network-instance default protocols isis instance core authentication csnp-authentication generate true
set / network-instance default protocols isis instance core authentication csnp-authentication check-received strict
set / network-instance default protocols isis instance core authentication psnp-authentication generate true
set / network-instance default protocols isis instance core authentication psnp-authentication check-received strict
commit now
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
show network-instance default protocols isis adjacency
```

```on:r4
show isis neighbor
show bfd peers
```

```bash on:h1
ping -c 2 192.168.2.10 && ping -c 2 10.255.0.2
```

Open **Capture** on `r1–r2` with the **IS-IS** preset and inspect any point-to-point (P2P) `HELLO` or `L2 CSNP`: both vendors now include `Authentication TLV #10, length: 17` starting with `0x36` (`54` = HMAC-MD5) and the 16-byte digest.

### What happened

Enabling `generate true` and `check-received strict` on SR Linux matched FRR's `isis password md5` and `domain-password md5 ... authenticate snp validate`, bringing all four links up under strict RFC 5304 verification. Because SR Linux also supports `check-received loose`, operators can roll out authentication across a live backbone without dropping adjacencies.

Step through the signed PDUs now crossing `r1`–`r2`, one type at a time:

```show
title: RFC 5304 HMAC-MD5 (TLV 10 type 54) on every IS-IS PDU
text: After Task 1, Live mode animates authenticated P2P Hellos on r1–r2; open Capture to inspect TLV 10 (HMAC-MD5 digest). Simulate steps through a Hello, an LSP and a PSNP, each signed.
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

> **Think about it:** RFC 5304 HMAC-MD5 has no Key ID field, making live secret rotation disruptive unless checking is temporarily relaxed. How does **RFC 5310** (HMAC-SHA-256 + 2-byte Key ID + keychains) enable hitless key rollover?

Step through the moment between configuring `r1` and configuring `r2`:

```show
title: One end has the key, the other doesn't yet
text: r1 e1-1 signs and checks strictly; r2 isn't configured yet.
simplifies: Times squeezed into steps; the north path's traffic is drawn once.
simulate:
  - caption: r1 now signs its Hellos and, with check-received strict, requires a valid digest on r2's. r2's Hellos carry no TLV 10, so r1 discards them.
    send:
      - {from: r2, to: r1, label: "IIH, no TLV 10", color: "#c92a2a", drop: "r1: authentication required", pdu: {proto: IS-IS P2P IIH, Auth Type: none}, tag: [Auth Type]}
      - {from: r1, to: r2, label: "IIH + TLV 10", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, Auth Type: 54 (HMAC-MD5)}, tag: [Auth Type]}
  - caption: r1 hears nothing valid from r2 until its hold timer expires, then drops the adjacency and floods an LSP without r2. Traffic that used r1–r2 moves to the other paths.
    ports: {r1:e1-1: {text: adj Down, tone: bad}, r2:eth1: {text: adj Down, tone: bad}}
    links: {r1:e1-1: blocked}
  - caption: Once r2 has the same key and mode, both sides accept each other's Hellos and the adjacency comes back Up.
    ports: {r1:e1-1: {text: "adj Up, HMAC-MD5", tone: ok}, r2:eth1: {text: "adj Up, HMAC-MD5", tone: ok}}
    links: {r1:e1-1: up}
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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-hmac-md5-auth
```

## Security lens

- RFC 5304 HMAC-MD5 stops off-path and on-link forgery, but MD5 is cryptographically aged and RFC 5304 lacks replay protection across router restarts and lacks a Key ID for hitless rotation.
- Leaving `check-received loose` enabled after a migration silently accepts unauthenticated PDUs, defeating authentication completely.
- Notice it: `info from state network-instance default protocols isis instance core authentication` on SR Linux or `show isis summary` on FRR shows `loose` mode or rising authentication-failure drop counters.
- Stop it: enforce `check-received strict` everywhere once migrated, and move to RFC 5310 (HMAC-SHA-256 with keychains) on platforms that support it.

## Further consideration

1. Design a zero-loss phased rollout sequence to enable IS-IS authentication across a live 150-router multi-vendor backbone using `loose` / `send-only` modes without bouncing a single adjacency.
2. Why does RFC 5304 require authenticating CSNPs and PSNPs (`authenticate snp validate`) in addition to LSPs and Hellos?

## Reference

- [RFC 5304 §2](https://www.rfc-editor.org/rfc/rfc5304#section-2): IS-IS Cryptographic Authentication (HMAC-MD5, TLV 10 Auth Type 54) and zeroing mutable LSP fields
- [RFC 5310 §3](https://www.rfc-editor.org/rfc/rfc5310#section-3): IS-IS Generic Cryptographic Authentication (HMAC-SHA, Key IDs, TLV 10 Auth Type 3)
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `authentication key`, `generate`, and `check-received`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis password md5` and `domain-password md5`
- [FRR isisd source, isis_pdu.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_pdu.c): sequence-number PDUs are checked only with `authenticate snp validate`
