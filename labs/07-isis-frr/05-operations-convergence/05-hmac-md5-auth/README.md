# Cryptographic authentication with HMAC-MD5 (RFC 5304)

## Scenario

Your Level 2 Intermediate System to Intermediate System (IS-IS) diamond now has overload protection, standardized `3600 s` Link State Protocol Data Unit (LSP) timers with Purge Originator Identification (POI), fast `50 ms` Shortest Path First (SPF) backoff, and sub-second Bidirectional Forwarding Detection (BFD) across the active south path (`r1–r3–r4`). One critical gap remains: every IS-IS Protocol Data Unit (PDU) is still unauthenticated. In this lab you lock down all four routers with Request for Comments (RFC) 5304 Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5) authentication.

| Node | Shared key | Hello scope (per interface) | LSP and sequence-number PDU scope (per instance) |
|------|------------|-----------------------------|----------------------------------|
| `r1`–`r4` | `PyiteISIS` (`md5`) | `isis password md5` on `eth1` and `eth2` | `domain-password md5 ... authenticate snp validate` |

## Concepts for this lab

In the first four labs (`isis-operations-convergence-bfd-for-isis-frr`, and reading lesson `isis-reading-operations-security`), you hardened IS-IS availability and convergence. This final lab closes the biggest remaining control-plane gap: **cryptographic PDU authentication**.

**RFC 5304 HMAC-MD5 (TLV 10 Type 54).** Without authentication, any rogue device on an Ethernet segment can inject forged Link State Protocol Data Units (LSPs) or purges and hijack the entire Interior Gateway Protocol (IGP) domain. Original IS-IS cleartext passwords (Type-Length-Value, TLV 10 Type `1`) sent the secret in plain sight in every packet capture. **Request for Comments (RFC) 5304** replaced cleartext with **Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5)** inside **TLV 10 (*Authentication*)** carrying Length `17`, Authentication Type **`54` (`0x36`)**, and a 16-byte cryptographic digest.

Signing an IS-IS LSP has one clever wrinkle: an LSP's `Remaining Lifetime` counts down every second at every router, and its `Checksum` covers the whole PDU. Hashing the raw bytes would break the signature one second after origination. **RFC 5304 §2** solves this by having both sender and receiver temporarily **zero** three mutable fields — `Remaining Lifetime`, `Checksum`, and the 16-byte digest slot inside TLV 10 — before computing HMAC-MD5 with the shared secret (`PyiteISIS`), so LSPs age cleanly across hops without breaking verification.

```figure
type: header
title: "TLV 10 Authentication, HMAC-MD5 (RFC 5304 §2)"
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

**What happens on mismatch and what you see in `show` output.** If either key or mode mismatches on `r1–r2`, the receiver silently drops incoming Hellos or LSPs while the adjacency times out to `Down`. When all four routers match (`PyiteISIS`, `validate`), `show isis neighbor` on `r1` and `r4` stays `Up`, BFD stays `up`, and **Capture** on `r1–r2` shows `Authentication TLV #10, length: 17` with the 16-byte HMAC-MD5 digest on every Hello, LSP, CSNP, and PSNP.

## Before you start

- `isis-reading-operations-security`: IS-IS authentication (RFC 5304, RFC 5310).
- `isis-operations-convergence-bfd-for-isis-frr`: BFD for IS-IS (RFC 6213).

## Enabling strict HMAC-MD5 on every router

```show
title: RFC 5304 HMAC-MD5 (TLV 10 type 54) on every IS-IS PDU
text: After Task 1, Live mode animates authenticated P2P Hellos on r1–r2. Open Capture to inspect TLV 10 (HMAC-MD5 digest).
live: {link: "r1:eth1", filter: "isis", match: "HELLO", label: "P2P IIH (TLV 10 MD5)", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "P2P IIH + TLV 10 (HMAC-MD5)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "P2P IIH + TLV 10 (HMAC-MD5)", at: 0.9, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "L2 LSP + TLV 10 (HMAC-MD5)", at: 1.8, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "L2 PSNP + TLV 10 (HMAC-MD5)", at: 2.7, color: "#2b8a3e"}
```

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

### What happened

Once all four routers had the key, every adjacency came back `Up` and `h1` reached both `h2` and `r2`'s loopback. While only one end of a link had the key, that adjacency went down: a router configured for authentication discards a Hello without TLV 10 or with the wrong digest, so it stops hearing its neighbor until both ends match. A capture of an IIH on `r1–r2` now carries the digest:

```text
	    Authentication TLV #10, length: 17
	      HMAC-MD5 password: 3390334b8fd8cdab97c3b3b4bcdf2ceb (unchecked)
```

tcpdump says `unchecked` because it doesn't know the key; the routers do, and they check every Hello, LSP and sequence-number PDU. The secret itself never crosses the wire, only the digest of the PDU computed with it.

> **Think about it:** RFC 5304 HMAC-MD5 has no Key ID field, making live secret rotation disruptive unless checking is temporarily relaxed. How does **RFC 5310** (HMAC-SHA-256 + 2-byte Key ID + keychains) enable hitless key rollover?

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
