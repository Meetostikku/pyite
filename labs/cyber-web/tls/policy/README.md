# A TLS policy you can defend

## Introduction

**What it is.** Every Transport Layer Security (TLS) server accepts a range of protocol versions and
cipher suites, and whatever it still accepts at the bottom of that range is what an attacker, or a
forgotten old client, will get. A **TLS policy** is the decision about where that bottom is. This lab
finds what the shop's proxy really accepts, brings it in line with published guidance, and proves the
result from outside.

**The story so far.** `websec-tls-terminate` tells how TLS grew out of Netscape's Secure Sockets
Layer (SSL), and gave the shop its certificate and Hypertext Transfer Protocol Secure (HTTPS).

**Where it came from.** The range exists because the two ends of a connection are never upgraded on
the same day, and old versions leave it slowly: the Internet Engineering Task Force (IETF) deprecated
TLS 1.0 and 1.1 only in 2021 ([Request for Comments (RFC) 8996](https://www.rfc-editor.org/rfc/rfc8996.html)),
more than twenty years after TLS 1.0. Part 1 tells why, and why SSL 3.0 was banned rather than
repaired.

**Where this lab fits.** This is the second lab of the `tls` series, after `websec-tls-terminate`.
`websec-tls-acme` then lets the certificate renew itself, and `websec-tls-headers` sends the browser's
security headers.

## Before you start

- `websec-tls-terminate`: waf serves `shop.pyite.lab` over Hypertext Transfer Protocol Secure (HTTPS) with a certificate from the lab's certificate authority (CA). You should know what happens when a client and a server open such a session, and what the certificate is for.
- Editing an nginx configuration file, testing it and reloading nginx, as in that lab.

## Scenario

waf's HTTPS works, but nobody has decided *which* Transport Layer Security (TLS) it speaks. The site includes `/etc/nginx/tls-policy.conf`, a file inherited from an earlier team. Its protocol versions and its cipher order were copied from Alpine's packaged `nginx.conf` of the time. An audit is coming. In this lab you find out what waf really accepts, bring it in line with Mozilla's "intermediate" profile, compare that with what the National Institute of Standards and Technology (NIST) asks of United States government servers, and prove the result from outside.

| Node | Interface | Address | Role |
|---|---|---|---|
| `client` | eth1 | `192.168.1.10/24` | OpenSSL 3.5.10 client: tries one version or suite at a time |
| `auditor` | eth1 | `192.168.2.10/24` | Debian 13 with testssl.sh 3.2.1 (the command is `testssl`) |
| `waf` | eth1 | `192.168.10.10/24` | nginx 1.30.9 with OpenSSL 3.5.10, `shop.pyite.lab` |

The others (`ca`, `fw1`, `shop`) are as in `websec-tls-terminate`.

## Concepts for this lab

### What a policy is made of

**The gist:** a TLS connection starts with the client listing what it can do and the server picking one of each. A server's TLS policy is the list it picks from. Three things matter:

| Part | Question it answers | Set in nginx by |
|---|---|---|
| Protocol version | which TLS: 1.0, 1.1, 1.2 or 1.3? | `ssl_protocols` |
| Cipher suite | which algorithms protect the data (and, in TLS 1.2, which key exchange)? | `ssl_ciphers` (TLS 1.2 and older) |
| Key exchange group | which curve or group makes the session's keys? | `ssl_ecdh_curve` |

`nginx -T` prints every configuration file nginx loaded, in order, so you see each place a directive is set. A directive in a `server` block (or a file it includes) overrides the same one in the `http` block.

Why is any of this negotiable? Because the two ends are never upgraded on the same day. A shop can't choose its customers' browsers, and a browser can't choose the servers it meets, so each side offers a range and they meet somewhere in it. That is what lets TLS improve without a day when everything breaks.

The cost is that the range has a bottom end. Whatever you still accept is what an attacker, or a forgotten old client, will get. A policy is the decision about where that bottom is.

### OpenSSL's security level

OpenSSL refuses some things whatever the application asks, by its **security level** (`SSL_CTX_set_security_level(3)`). From level 1 up, OpenSSL 3 disables TLS 1.0 and 1.1 and refuses signatures made with the old hashes Message Digest 5 (MD5) and SHA-1; unless it was built otherwise, the default is level 2. A cipher string can change the level: `@SECLEVEL=0` at its end means "everything is permitted". That is exactly what someone may add to let an old client in.

The level exists because the safe way used to be tedious: an application had to set its ciphers, curves, key sizes and signature algorithms one by one, and some couldn't be checked at all. One number now covers them all, and it holds whatever the application asks for: with a cipher string of ALL, only the suites that meet the level are allowed ([OpenSSL, SSL_CTX_set_security_level](https://docs.openssl.org/3.5/man3/SSL_CTX_set_security_level/)).

Lowering it is just as sweeping. It relaxes every one of those limits, not just the one the old client tripped over.

### Where the rules come from

| Source | What it is |
|---|---|
| Mozilla's Server Side TLS guidelines 6.0 | three ready profiles: "modern" (TLS 1.3 only), "intermediate" (the general-purpose one) and "old" |
| NIST Special Publication (SP) 800-52 Rev. 2 (August 2019) | what United States federal servers shall and should support |
| Request for Comments (RFC) 9325 (Best Current Practice (BCP) 195, 2022) | the Internet Engineering Task Force (IETF)'s recommendations for TLS |

NIST's page for SP 800-52 Rev. 2 says, in a planning note of 19 November 2026, that the publication will be revised and that a Rev. 3 draft will be posted for comment. Rev. 2 is the current final version.

## Part 1 — Protocol versions

### The idea

TLS 1.0 (1999) and 1.1 (2006) have known weaknesses in their handshakes and in the Cipher Block Chaining (CBC) mode their ciphers use (RFC 7457 §2). RFC 8996 (2021) deprecated both, and RFC 9325 §3.1.1 says implementations "MUST NOT negotiate" them.

The reasons for retiring them are concrete. Their handshakes depend on the old hash SHA-1, they require cipher suites nobody wants any more, and they can't use the authenticated ciphers that arrived with TLS 1.2. RFC 8996, by Kathleen Moriarty and Stephen Farrell, adds a reason about people: supporting four protocol versions makes misconfiguration more likely ([RFC 8996 §1](https://www.rfc-editor.org/rfc/rfc8996.html#section-1)). The 2026 edition of the TLS 1.3 specification now forbids negotiating them as well ([RFC 9846 §1.2](https://www.rfc-editor.org/rfc/rfc9846.html#section-1.2)).

The Secure Sockets Layer (SSL) 3.0, the protocol TLS grew out of, shows why patching wasn't an option. Its padding in CBC mode let an attacker recover plain text, and the known repair is delivered as a TLS extension, a mechanism SSL 3.0 doesn't have. It "cannot be updated to correct this flaw" in the same way, so in 2015 it was banned instead ([RFC 7568 §4.1](https://www.rfc-editor.org/rfc/rfc7568.html#section-4.1)).

### How

In TLS 1.3 the client lists the versions it supports in the `supported_versions` extension, and the server picks one (RFC 8446 §4.2.1). If the server could do 1.3 but the client asked for less, the server writes a fixed marker into the last 8 bytes of its random value. A 1.3-capable client that sees the marker aborts, so an attacker can't quietly push both sides down to an older version (RFC 8446 §4.1.3).

Why a new list, when the ClientHello already had a version field? Some servers had implemented the old negotiation incorrectly. Putting the versions in an extension made TLS 1.3 more compatible with them ([RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2)). The marker sits in the server's random value, and with ephemeral key exchange the signature in the key exchange covers that value, so an attacker can't change it without being noticed ([RFC 8446 §4.1.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.1.3)).

<details class="deeper"><summary>Going deeper: why TLS 1.3 dresses up as TLS 1.2</summary>

Field measurements found that a significant number of middleboxes, the firewalls and proxies between client and server, misbehaved when they saw a TLS 1.3 handshake. So the specification describes a compatibility mode: the client sends a session ID it doesn't need, and both sides send a dummy change_cipher_spec record that means nothing. Together these make the handshake look like a TLS 1.2 session being resumed, and more connections get through ([RFC 8446 Appendix D.4](https://www.rfc-editor.org/rfc/rfc8446.html#appendix-D.4)). If you see those records in a capture of a TLS 1.3 session, that is what they are for.

</details>

```show
title: Who picks the version
text: "Handshakes from client, each allowing one version, before and after Task 1. The client offers; waf decides."
simplifies: "-servername and </dev/null are cut from each command (…), and the error line in the middle."
scene: {type: terminal, host: "client", prompt: "#", from: "throwaway run of websec-tls-policy, OpenSSL 3.3.7 on client"}
simulate:
  - caption: "Before Task 1, an old client that can only do TLS 1.1, with its own security level lowered. waf accepts, and signs with SHA-1."
    run:
      cmd: "openssl s_client -connect shop.pyite.lab:443 … -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0' -brief"
      out: |
        CONNECTION ESTABLISHED
        Protocol version: TLSv1.1
        Ciphersuite: ECDHE-ECDSA-AES256-SHA
        Hash used: SHA1
      hl: {"Protocol version: TLSv1.1": bad, "Hash used: SHA1": bad}
  - caption: "A client that offers TLS 1.3 gets TLS 1.3."
    run:
      cmd: "openssl s_client -connect shop.pyite.lab:443 … -tls1_3 -brief"
      out: |
        CONNECTION ESTABLISHED
        Protocol version: TLSv1.3
        Ciphersuite: TLS_AES_256_GCM_SHA384
      hl: {"Protocol version: TLSv1.3": ok}
  - caption: "After Task 1, the same TLS 1.1 client is refused: alert \"protocol version\", number 70. The policy file decided, not the client."
    run:
      cmd: "openssl s_client -connect shop.pyite.lab:443 … -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0' -brief"
      out: "203D31E0D7EF0000:error:0A00042E:…:tlsv1 alert protocol version:…:SSL alert number 70"
      hl: {"tlsv1 alert protocol version": ok, "SSL alert number 70": ok}
```

**Predict.** The inherited policy file says `ssl_protocols TLSv1.1 TLSv1.2 TLSv1.3;`. Will waf accept TLS 1.1 from a client that allows it?

Look at what is loaded, then try:

```bash on:waf
nginx -T 2>/dev/null | grep -E 'ssl_protocols|ssl_ciphers|ssl_prefer_server_ciphers'
```

```text
	#ssl_protocols TLSv1.2 TLSv1.3;
	#ssl_ciphers HIGH:!aNULL:!MD5;
ssl_protocols TLSv1.1 TLSv1.2 TLSv1.3;
ssl_prefer_server_ciphers on;
ssl_ciphers HIGH:!aNULL:!MD5:@SECLEVEL=0;
```

The first two lines are from Alpine's `nginx.conf`, and they are commented out (`#`). The other three are from `/etc/nginx/tls-policy.conf`, and those are the ones nginx uses.

```bash on:client
timeout 5 openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0' -brief </dev/null
```

`-tls1_1` offers TLS 1.1 only, and `-cipher 'DEFAULT:@SECLEVEL=0'` lowers the client's own security level, as an old client would have none:

```text
Protocol version: TLSv1.1
Ciphersuite: ECDHE-ECDSA-AES256-SHA
Hash used: SHA1
Verification: OK
```

Without `-cipher`, the client itself refuses (`no protocols available`): today's OpenSSL protects its own users. The server is the one with the hole.

**Task 1.** Replace the inherited versions in the policy file with the two the shop means to accept:

```bash on:waf
cat > /etc/nginx/tls-policy.conf <<'EOF'
# TLS settings for every site on waf.
ssl_protocols TLSv1.2 TLSv1.3;
ssl_prefer_server_ciphers on;
# 2025-03: the warehouse's old handheld scanners could not connect. Lowered OpenSSL's
# security level so they can.
ssl_ciphers HIGH:!aNULL:!MD5:@SECLEVEL=0;
EOF
nginx -t && nginx -s reload
```

Run **Which TLS versions waf accepts** from Tests:

```text
tls1: refused
tls1_1: refused
tls1_2: accepted
tls1_3: accepted
```

### What happened

The answer to the Predict was yes, and not because of `ssl_protocols` alone. The line copied from Alpine enabled TLS 1.1, and at OpenSSL's default security level it would still have been refused; the `@SECLEVEL=0` added for the scanners removed that second guard. Two settings added at different times, each harmless on its own.

Alpine's own package used to set exactly the two lines the earlier team copied: in Alpine 3.20, `nginx.conf` has `ssl_protocols TLSv1.1 TLSv1.2 TLSv1.3;` and `ssl_prefer_server_ciphers on;` ([aports, 3.20-stable](https://gitlab.alpinelinux.org/alpine/aports/-/blob/3.20-stable/main/nginx/nginx.conf)). Alpine 3.25's no longer does: it comments `ssl_protocols` out and relies on nginx's default, and has no `ssl_prefer_server_ciphers` line ([aports, 3.25-stable](https://gitlab.alpinelinux.org/alpine/aports/-/blob/3.25-stable/main/nginx/nginx.conf)). The package moved on and the copy didn't. A copied default outlives the package that set it, so the copy needs an owner and a review like any other setting.

Now `ssl_protocols` in the site's own policy says what the shop chose, not what it once copied, and a TLS 1.1 client gets the alert `protocol version` (alert number 70, RFC 8446 §6.2). The scanners need a separate answer: a separate name and policy for them, or new scanners.

```quiz
question: "After Task 1, someone sets ssl_protocols back to the inherited line (TLSv1.1 TLSv1.2 TLSv1.3) but keeps @SECLEVEL=0 removed. Does TLS 1.1 come back?"
choices:
  - text: "No: OpenSSL's default security level still refuses TLS 1.1, but now only the library protects you"
    correct: true
    why: "That is the state the file was in before OPS-112. It holds until someone lowers the level again; an explicit ssl_protocols doesn't depend on it."
  - text: "Yes: ssl_protocols decides alone"
    why: "nginx asks OpenSSL for TLS 1.1, and OpenSSL at its default level still won't negotiate it."
  - text: "Only for clients that send SNI"
    why: "SNI picks the certificate and server block; it has nothing to do with the version."
```

## Part 2 — Cipher suites

### The idea

In TLS 1.2 a cipher suite names four choices. Read `ECDHE-ECDSA-AES128-GCM-SHA256` from the left:

| Part | Here | Question |
|---|---|---|
| Key exchange | Elliptic-Curve Diffie-Hellman Ephemeral (ECDHE) | how do both sides agree on keys? A new key pair per session, so a stolen server key later can't decrypt old sessions (forward secrecy) |
| Authentication | `ECDSA`, the Elliptic Curve Digital Signature Algorithm (ECDSA) | which kind of key is in the certificate? waf's is ECDSA (Part 1 of `websec-tls-terminate`) |
| Cipher and mode | `AES128-GCM` | the Advanced Encryption Standard with a 128-bit key, in Galois/Counter Mode (GCM), an authenticated mode |
| Hash | `SHA256` | the hash for the handshake's key derivation |

The older CBC suites, such as `ECDHE-ECDSA-AES128-SHA`, protect integrity separately with a Message Authentication Code (MAC), computed before encrypting. That order has led to a series of padding-oracle attacks, which learn plain text from how the receiver reacts to altered padding (explained below), and CBC in TLS 1.0 to one more (RFC 7457 §2.3, §2.4). Authenticated Encryption with Associated Data (AEAD) modes do both in one step. TLS 1.3 kept only AEAD suites, and its suite names are shorter (`TLS_AES_128_GCM_SHA256`) because the key exchange and certificate type are negotiated separately.

The row marked "Key exchange" matters most over time. Imagine someone who records the shop's traffic today and steals its private key next year, from a machine sold or retired without being wiped. If the session keys were protected only by that long-term key, every recorded session opens at once. With an ephemeral exchange the keys that made each session are gone, and the recording stays closed ([RFC 9325 §7.3](https://www.rfc-editor.org/rfc/rfc9325.html#section-7.3)). TLS 1.3 removed the exchanges that lack this property altogether ([RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2)).

The CBC problem is one of order. The receiver has to decrypt and remove the padding before it can check the MAC, so it handles data an attacker may have altered before it knows that. Any visible difference between "bad padding" and "bad MAC", even a small difference in time, is a hint, and enough hints give away the plain text. Lucky Thirteen used exactly such timing ([RFC 7457 §2.4](https://www.rfc-editor.org/rfc/rfc7457.html#section-2.4)). An authenticated mode gives one answer, valid or not, and leaves nothing to compare.

### Who chooses

The client lists suites in its order of preference; the server picks one. With `ssl_prefer_server_ciphers on` (the inherited policy file's setting) the server walks its own list instead. Mozilla's intermediate profile sets it off: every suite on its list is strong, so the client may choose, for example ChaCha20-Poly1305 on a phone without AES hardware.

### The three rulebooks

| | Mozilla intermediate (6.0) | NIST SP 800-52 Rev. 2 | RFC 9325 |
|---|---|---|---|
| Versions | TLS 1.2 and 1.3 | 1.2 shall, 1.3 shall since 1 January 2024; 1.0 and 1.1 only where citizens need them (§3.1) | 1.0 and 1.1 MUST NOT; 1.2 MUST; 1.3 SHOULD (§3.1.1) |
| TLS 1.2 suites | ECDHE with AES-GCM or ChaCha20-Poly1305, six suites | NIST-approved algorithms only; prefer ephemeral keys, and authenticated modes over CBC (§3.3.1) | four ECDHE AES-GCM suites recommended (§4.2) |
| CBC | none | allowed, not preferred | SHOULD NOT, unless encrypt-then-MAC is negotiated (§4.2) |
| ChaCha20-Poly1305 | yes | not listed (not a NIST-approved algorithm) | not in its list |
| Server order | `server_preferred_order: false` | the server may choose (§3.3.1) | servers MUST prefer `TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256` over weaker suites when offered (§4.2.1) |
| Key exchange groups | `X25519MLKEM768`, `X25519`, `prime256v1`, `secp384r1` | at least one of P-256 and P-384 (§3.4.2.2) | |

They agree on the core (TLS 1.2 and 1.3, ECDHE, AEAD) and differ at the edges. A government server following NIST would drop the ChaCha20 suites; Mozilla drops CBC, which NIST still allows.

Mozilla's first group, `X25519MLKEM768`, is a hybrid. It runs two key exchanges at once, X25519 and ML-KEM-768, and joins their two shared secrets into one, so the session's keys stay safe as long as either of the two holds ([RFC 10024 §3, §4](https://www.rfc-editor.org/rfc/rfc10024.html)). ML-KEM, the Module-Lattice-Based Key-Encapsulation Mechanism, is the one NIST standardized in Federal Information Processing Standard (FIPS) 203 (August 2024); its security is believed to hold even against a quantum computer, and ML-KEM-768 is the middle of its three sizes ([FIPS 203](https://csrc.nist.gov/pubs/fips/203/final)). A list of groups is ordered most preferred first ([RFC 8446 §4.2.7](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.2.7)), so the hybrid at the head of the list is the one used when both sides have it, as Task 2 shows. A client without it still offers X25519 or P-256, and gets one of those. waf's OpenSSL 3.5.10 has it (`openssl list -tls-groups` lists `X25519MLKEM768`).

```show
title: A client offers ChaCha20 first; who decides?
text: "TLS 1.2 handshakes from client, before and after Task 2. The -cipher list is what the client offers, in its order."
simplifies: "-connect, -servername, -brief and </dev/null are cut from the commands (…); the output is trimmed to the suite and the error lines in the middle."
scene: {type: terminal, host: "client", prompt: "#", from: "throwaway run of websec-tls-policy, OpenSSL 3.3.7 on client"}
simulate:
  - caption: "Before Task 2: client offers ChaCha20-Poly1305 first. ssl_prefer_server_ciphers is on in the inherited policy file, and waf's HIGH list puts AES256-GCM first, so waf picks that."
    run:
      cmd: "openssl s_client … -tls1_2 -cipher 'ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-ECDSA-AES256-GCM-SHA384'"
      out: |
        Protocol version: TLSv1.2
        Ciphersuite: ECDHE-ECDSA-AES256-GCM-SHA384
      hl: {"ECDHE-ECDSA-AES256-GCM-SHA384": warn}
  - caption: "A client that offers only an older suite, one that encrypts and checks integrity in separate steps (CBC), gets in too: HIGH allows it."
    run:
      cmd: "openssl s_client -connect shop.pyite.lab:443 … -tls1_2 -cipher 'ECDHE-ECDSA-AES128-SHA:@SECLEVEL=0'"
      out: |
        Protocol version: TLSv1.2
        Ciphersuite: ECDHE-ECDSA-AES128-SHA
      hl: {"Ciphersuite: ECDHE-ECDSA-AES128-SHA": bad}
  - caption: "After Task 2 the CBC-only client finds no suite in common and is refused: alert \"handshake failure\", number 40."
    run:
      cmd: "openssl s_client -connect shop.pyite.lab:443 … -tls1_2 -cipher 'ECDHE-ECDSA-AES128-SHA:@SECLEVEL=0'"
      out: "204D6CF303F20000:error:0A000410:…:ssl/tls alert handshake failure:…:SSL alert number 40"
      hl: {"alert handshake failure": ok}
  - caption: "And the ChaCha20-first client gets its first choice: server order is off, and both suites are on Mozilla's list."
    run:
      cmd: "openssl s_client … -tls1_2 -cipher 'ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-ECDSA-AES256-GCM-SHA384'"
      out: |
        Protocol version: TLSv1.2
        Ciphersuite: ECDHE-ECDSA-CHACHA20-POLY1305
      hl: {"ECDHE-ECDSA-CHACHA20-POLY1305": ok}
```

**Predict.** `HIGH:!aNULL:!MD5:@SECLEVEL=0` sounds strong. Will a client that offers only the CBC suite `ECDHE-ECDSA-AES128-SHA` get in?

`openssl ciphers -s -tls1_2 'HIGH:!aNULL:!MD5:@SECLEVEL=0'` on waf lists what the string allows: 65 suites in our run, 13 of them usable with an ECDSA certificate, CBC suites among them (in `openssl ciphers -v`, a `Mac=` column other than `AEAD`). Try it:

```bash on:client
timeout 5 openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -tls1_2 -cipher 'ECDHE-ECDSA-AES128-SHA:@SECLEVEL=0' -brief </dev/null
```

**Task 2.** Replace the policy with Mozilla's intermediate profile:

```bash on:waf
cat > /etc/nginx/tls-policy.conf <<'EOF'
# TLS settings for every site on waf: Mozilla's "intermediate" profile, guidelines 6.0.
ssl_protocols TLSv1.2 TLSv1.3;
ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1:secp384r1;
ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305;
ssl_prefer_server_ciphers off;
EOF
nginx -t && nginx -s reload
```

The `ECDHE-RSA-` suites do nothing for waf's ECDSA certificate; they are in Mozilla's list for servers with an RSA (Rivest–Shamir–Adleman) certificate, and keeping the list whole makes it easy to compare. `ssl_ciphers` doesn't touch TLS 1.3, whose three suites OpenSSL enables by default and Mozilla lists unchanged.

Run the CBC-only command again (`ssl/tls alert handshake failure`, alert number 40, now), then the card's case:

```bash on:client
timeout 5 openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -tls1_2 -cipher 'ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-ECDSA-AES256-GCM-SHA384' -brief </dev/null
```

Then the key exchange group in TLS 1.3, first with client's own groups, then with only X25519, as a client without the hybrid would offer:

```bash on:client
timeout 5 openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -brief </dev/null 2>&1 | grep -E 'Protocol|group|Temp Key'
timeout 5 openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -groups X25519 -brief </dev/null 2>&1 | grep -E 'Protocol|group|Temp Key'
```

```text
Protocol version: TLSv1.3
Negotiated TLS1.3 group: X25519MLKEM768
Protocol version: TLSv1.3
Peer Temp Key: X25519, 253 bits
```

Both connect: client's OpenSSL 3.5.10 offers the hybrid and gets it, and the X25519-only client falls back to X25519.

### What happened

The CBC-only client found no suite in common, and waf ended the handshake. The ChaCha20-first client now gets `Ciphersuite: ECDHE-ECDSA-CHACHA20-POLY1305`; before Task 2 it got `ECDHE-ECDSA-AES256-GCM-SHA384`, waf's preference. Every suite left uses ECDHE, so every session has its own keys, and an AEAD mode, so there is no separate MAC to get wrong. The policy file is now short enough to review in a minute, and each line has a source.

```quiz
question: "Why does Mozilla's intermediate profile let the client choose the suite?"
choices:
  - text: "Every suite on its list is strong, so the client may pick the one that's fastest for it"
    correct: true
    why: "A phone without AES instructions picks ChaCha20-Poly1305; a laptop picks AES-GCM. Server order matters only when the list has weak entries."
  - text: "Server order is deprecated in TLS 1.2"
    why: "It isn't; it's an nginx and OpenSSL option, and RFC 9325 even asks servers to prefer one suite."
  - text: "Clients always know better than servers"
    why: "Not in general: that is why lists with weak suites need server order."
```

## Part 3 — Checking from outside

### The idea

A configuration file says what someone meant; a scan says what a visitor gets. Assessors run their tool from outside, against the public name, and attach the report. testssl.sh is a widely used open-source one (GNU General Public License v2): it opens many handshakes, each offering one version or a set of suites, and rates what the server accepts.

The outside view also catches what no single file shows. What a visitor gets is the sum of the library's defaults, the distribution's settings, the site's own file and any device in between. Each of those can change without the others noticing, and only a real handshake goes through all of them.

### How

| Option | Meaning |
|---|---|
| `-p` | test each protocol, SSLv2 to TLS 1.3 |
| `-s` | test standard cipher categories (no encryption, export, CBC, authenticated encryption with and without forward secrecy) |
| `-f` | list the forward-secrecy suites, curves and signature algorithms |
| `--add-ca /etc/pyite/root.crt` | trust the lab root too (testssl.sh brings its own CA lists) |
| `--jsonfile shop.json` | write every finding as JavaScript Object Notation (JSON), with a `severity` per finding |
| `--quiet --color 0 --overwrite` | no banner, no color codes, replace an old report |

```show
title: testssl.sh's handshakes reaching waf
text: Run Task 3 while this card is live. Each dot is one probe; most end at the ServerHello or an alert.
live:
  link: waf:eth1
  filter: HTTP
  match: Client Hello|Server Hello|Alert
```

```show
title: What testssl.sh reported
text: "Task 3's scan from auditor after Tasks 1 and 2, and the findings that need attention."
simplifies: "The scan's other sections (signature algorithms, the banner lines) are cut; the command's options are shortened (…)."
scene: {type: terminal, host: "auditor: /root/reports", prompt: "#", from: "throwaway run of websec-tls-policy, 2026-12-29: testssl.sh 3.2.1, OpenSSL 3.5.10"}
simulate:
  - caption: "The protocols: TLS 1.0 and 1.1 are no longer offered; 1.2 and 1.3 are."
    run:
      cmd: "testssl --quiet --color 0 --overwrite --add-ca /etc/pyite/root.crt -p -s -f … shop.pyite.lab"
      out: |
        SSLv2      not offered (OK)
        SSLv3      not offered (OK)
        TLS 1      not offered
        TLS 1.1    not offered
        TLS 1.2    offered (OK)
        TLS 1.3    offered (OK): final
      hl: {"TLS 1.1    not offered": ok}
  - caption: "The cipher categories: no older CBC suites, and nothing whose old traffic one stolen key would unlock (no forward secrecy)."
    run:
      out: |
        Obsoleted CBC ciphers (AES, ARIA etc.)            not offered
        Strong encryption (AEAD ciphers) with no FS       not offered
        Forward Secrecy strong encryption (AEAD ciphers)  offered (OK)
      hl: {"Obsoleted CBC ciphers (AES, ARIA etc.)            not offered": ok}
  - caption: "The groups are exactly the four in the policy file: testssl.sh lists the hybrid under KEMs (key encapsulation mechanisms), the other three under curves."
    run:
      out: |
        KEMs offered                 X25519MLKEM768
        Elliptic curves offered:     prime256v1 secp384r1 X25519
        Done 2026-12-29 17:32:09 [  28s] -->> 192.168.10.10:443 (shop.pyite.lab) <<--
      hl: {"X25519MLKEM768": ok, "prime256v1 secp384r1 X25519": ok}
  - caption: "One finding is left that isn't OK or INFO: engine_problem, about auditor's own OpenSSL, not about waf."
    run:
      cmd: "python3 -c \"import json; [print(x['severity'], x['id'], x['finding']) for x in json.load(…)…]\""
      out: "WARN engine_problem No engine or GOST support via engine with your /usr/bin/openssl"
      hl: {"WARN engine_problem": warn}
```

**Task 3.** Run the assessment from auditor and keep the report:

```bash on:auditor
cd /root/reports && testssl --quiet --color 0 --overwrite --add-ca /etc/pyite/root.crt -p -s -f --jsonfile shop.json shop.pyite.lab
```

It took 9 seconds in our run. The protocol section:

```text
 SSLv2      not offered (OK)
 SSLv3      not offered (OK)
 TLS 1      not offered
 TLS 1.1    not offered
 TLS 1.2    offered (OK)
 TLS 1.3    offered (OK): final
```

Read the findings that need attention:

```bash on:auditor
python3 -c "import json; [print(x['severity'], x['id'], x['finding']) for x in json.load(open('/root/reports/shop.json')) if x['severity'] not in ('OK','INFO')]"
```

### What happened

We ran the same scan before Tasks 1 and 2 (12 seconds). It rated three findings `LOW`: `TLS1_1 offered (deprecated)`, `cipherlist_OBSOLETED offered` (the CBC suites), and `FS_TLS12_sig_algs`, because waf would sign TLS 1.2 handshakes with SHA-1 (`ECDSA+SHA1`) under `@SECLEVEL=0`.

Now none is left. The one `WARN`, `engine_problem`, is about auditor's own OpenSSL lacking an old cryptographic engine, not about waf. The groups offered went from `X25519MLKEM768`, the curves `prime256v1 secp384r1 secp521r1 X25519 X448` and the finite-field groups `ffdhe2048 ffdhe3072` to the four in the policy. testssl.sh shows protocol 1.1 as `offered (deprecated)`, not `NOT ok`: read its severity, not only its words.

```quiz
question: "testssl.sh from auditor finds no issues on shop.pyite.lab, but a scan of the shop's staff portal, another nginx server on another address, finds TLS 1.1. How can both be true?"
choices:
  - text: "They tested different servers, and each has its own TLS settings"
    correct: true
    why: "A policy applies per listener. waf's file covers waf; the portal's server has its own, which nobody changed."
  - text: "testssl.sh can't test TLS 1.1"
    why: "It tested it: the -p section lists every version from SSLv2 to TLS 1.3."
  - text: "fw1 blocks TLS 1.1 from outside"
    why: "fw1 filters by address and port; it doesn't read TLS versions."
```

## Implementation notes

- The inherited `/etc/nginx/tls-policy.conf` sets `ssl_protocols TLSv1.1 TLSv1.2 TLSv1.3;` and `ssl_prefer_server_ciphers on;`, copied from Alpine 3.20's `nginx.conf`. Alpine 3.25's `nginx.conf` sets neither, so without the file nginx's own default applies: `TLSv1.2 TLSv1.3` (since 1.23.4) with server order off.
- The hybrid group is for TLS 1.3 only ([RFC 10024](https://www.rfc-editor.org/rfc/rfc10024.html) defines it for TLS 1.3). A TLS 1.2 handshake from client with its default groups got `X25519` in our run.
- Mozilla's profile also asks for Online Certificate Status Protocol stapling (`ocsp_staple: true`); the lab CA runs no status responder, so it isn't set here.

## Security lens

- **Exceptions outlive their reason.** One `@SECLEVEL=0` for old scanners reopened TLS 1.1 for everyone. Give a legacy client its own name and policy, and an end date.
- **Downgrades are an attacker's tool.** A server that still accepts an old version invites an attacker on the path to steer clients there; TLS 1.3's downgrade marker only works if both sides would have done 1.3. `nginx -T | grep ssl_` shows what you really serve.
- **Scan from outside, and again after every change.** A scheduled testssl.sh run with `--jsonfile` turns "we have a policy" into evidence, and catches a package update that changes a default.
- **The policy is per listener.** Every TLS server needs its own settings checked. A TLS proxy added beside Juice Shop later, for the inner leg, would need the same file and the same scan.

## Summary

- In TLS the client offers and the server picks. A server's policy is the list it picks from: versions, cipher suites and key exchange groups.
- Whatever you still accept is what an attacker or a forgotten old client will get, so a policy is the decision about where the bottom is.
- TLS 1.0 and 1.1 are deprecated and must not be negotiated. You found waf accepting 1.1 because two settings, added at different times, combined, and closed it by naming the versions in the shop's own policy.
- OpenSSL's security level is a second guard. Lowering it for one old client relaxes every limit it sets, for everyone.
- A TLS 1.2 suite name lists the key exchange, the certificate's key type, the cipher and mode, and the hash.
- An ephemeral key exchange gives forward secrecy: a key stolen later can't open recorded sessions. An authenticated mode leaves no separate integrity check to attack.
- You applied Mozilla's intermediate profile and compared it with NIST's rules and RFC 9325. They agree on the core and differ at the edges.
- A configuration file says what someone meant, and a scan from outside says what a visitor gets. Scan again after every change.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Cipher suite | The named set of algorithms that protects a session | Concepts for this lab |
| Security level | OpenSSL's one number for the weakest algorithms and versions it will allow | Concepts for this lab |
| Downgrade marker | A fixed value that tells a TLS 1.3 client that the server could have done better | Part 1 — Protocol versions |
| Forward secrecy | A server key stolen later can't decrypt sessions recorded earlier | Part 2 — Cipher suites |
| AEAD | A mode that encrypts and protects integrity in one step | Part 2 — Cipher suites |
| Padding oracle | A receiver whose reaction to bad padding gives away plain text, bit by bit | Part 2 — Cipher suites |
| Server preference | The server walks its own list instead of the client's order | Part 2 — Cipher suites |
| Intermediate profile | Mozilla's general-purpose TLS settings: versions 1.2 and 1.3, and strong suites only | Concepts for this lab |
| Severity | testssl.sh's rating of each finding, to read before its words | Part 3 — Checking from outside |

## Verify

```console
labctl check websec-tls-policy
```

## Further consideration

1. NIST's planned Rev. 3 would let servers "may", not "should", support TLS 1.2. What would a TLS 1.3-only shop lose, and how would you find out who still connects with TLS 1.2 before turning it off?
2. Mozilla says intermediate's oldest clients include Firefox 31.3 and Android 4.4.2. Who decides which clients a shop must support, and what evidence would you want first?

## Reference

- [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446.html): §4.1.3 downgrade protection, §4.2.1 supported_versions, §6.2 alerts (Part 1)
- [RFC 8996](https://www.rfc-editor.org/rfc/rfc8996.html): TLS 1.0 and 1.1 deprecated (Part 1)
- [RFC 7457 §2](https://www.rfc-editor.org/rfc/rfc7457.html#section-2): known attacks, including on CBC (Lucky Thirteen, POODLE) (Parts 1, 2)
- [RFC 9325](https://www.rfc-editor.org/rfc/rfc9325.html): BCP 195, §3.1.1 versions, §4.1 forward secrecy, §4.2 and §4.2.1 suites and CBC (Parts 1, 2)
- [NIST SP 800-52 Rev. 2](https://csrc.nist.gov/pubs/sp/800/52/r2/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-52r2.pdf)): §3.1 versions, §3.3.1 suites and preferences, §3.3.1.2 TLS 1.3 suites, §3.4.2.2 supported groups; the page's planning note of 2026-11-19 on Rev. 3 (Concepts, Part 2)
- [Mozilla, Server Side TLS](https://wiki.mozilla.org/Security/Server_Side_TLS) and [guidelines 6.0](https://ssl-config.mozilla.org/guidelines/latest.json): the intermediate profile's versions, suites, groups, server order, oldest clients (Part 2)
- [Alpine aports, nginx.conf in 3.20-stable](https://gitlab.alpinelinux.org/alpine/aports/-/blob/3.20-stable/main/nginx/nginx.conf) and [in 3.25-stable](https://gitlab.alpinelinux.org/alpine/aports/-/blob/3.25-stable/main/nginx/nginx.conf): the two lines the inherited file copied, and the newer package that no longer sets them (Part 1)
- [nginx ngx_http_ssl_module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html): `ssl_protocols`, `ssl_ciphers`, `ssl_prefer_server_ciphers`, `ssl_ecdh_curve` and their defaults (Parts 1, 2)
- [RFC 10024](https://www.rfc-editor.org/rfc/rfc10024.html) (August 2026, formerly draft-ietf-tls-ecdhe-mlkem): `X25519MLKEM768`, §3 what a hybrid is, §4 how its two shares and secrets are joined (Part 2)
- [NIST FIPS 203](https://csrc.nist.gov/pubs/fips/203/final) (August 2024): ML-KEM and its three parameter sets (Part 2)
- [RFC 8446 §4.2.7](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.2.7): supported groups, most preferred first (Part 2)
- [OpenSSL SSL_CTX_set_security_level](https://docs.openssl.org/3.5/man3/SSL_CTX_set_security_level/): security levels (Concepts)
- [OpenSSL ciphers(1)](https://docs.openssl.org/3.5/man1/openssl-ciphers/): cipher strings and `-v` columns (Part 2)
- [testssl.sh documentation](https://github.com/testssl/testssl.sh/blob/3.2/doc/testssl.1.md): options and severities (Part 3)
- [OpenSSL SSL_CTX_set_security_level](https://docs.openssl.org/3.5/man3/SSL_CTX_set_security_level/), Notes: why the levels exist, and that they apply whatever else is set (Concepts)
- [RFC 8996 §1](https://www.rfc-editor.org/rfc/rfc8996.html#section-1): K. Moriarty, S. Farrell, 2021: the reasons for deprecating TLS 1.0 and 1.1 (Part 1)
- [RFC 9846 §1.2](https://www.rfc-editor.org/rfc/rfc9846.html#section-1.2): the 2026 TLS 1.3 specification forbids negotiating TLS 1.0 and 1.1 (Part 1)
- [RFC 7568 §4.1](https://www.rfc-editor.org/rfc/rfc7568.html#section-4.1): why SSL 3.0 could not be repaired (Part 1)
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2), [§4.1.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.1.3) and [Appendix D.4](https://www.rfc-editor.org/rfc/rfc8446.html#appendix-D.4): the version list, forward secrecy, the marker's protection, middlebox compatibility (Parts 1, 2)
- [RFC 9325 §7.3](https://www.rfc-editor.org/rfc/rfc9325.html#section-7.3): what forward secrecy protects against (Part 2)
- [RFC 7457 §2.4](https://www.rfc-editor.org/rfc/rfc7457.html#section-2.4): padding oracles and Lucky Thirteen (Part 2)
