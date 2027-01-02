# Protecting the directory: TLS and access rules

## Introduction

**What this lab is about.** `ldap-primer` told the story of the Lightweight Directory Access Protocol
(LDAP), and `ldap-directory-tree` built Harbor's directory with it. As built, a simple bind carries its
password across the network as it is, and anyone may read the directory. This lab closes both holes,
with Transport Layer Security (TLS) and access rules, before any server is pointed at the directory.

**Where StartTLS came from.** The operation that switches an LDAP connection to TLS was first defined in
May 2000, in Request for Comments (RFC) 2830, as an LDAP extended request
([RFC 2830](https://www.rfc-editor.org/rfc/rfc2830.html)). RFC 4513, published in June 2006, replaced it
and is the text in use today ([RFC 4513](https://www.rfc-editor.org/rfc/rfc4513.html)). `ldap-reading-design`, Decision 5's fold
"Going deeper: StartTLS or a separate port", tells how the choice between an upgrade and a
separate port was argued.

**Where this lab fits.** This is the second of the six labs on Harbor's directory in the `id-ldap`
module. It follows `ldap-directory-tree` and comes before `ldap-directory-sssd`, where the servers start
signing people in against the directory, with the service account this lab creates.

## Before you start

- `ldap-directory-tree`: the tree you loaded, the tools and their options. This lab starts with that tree in
  place.
- `ldap-reading-design`, Decision 4 and Decision 5: why passwords and the directory's contents need
  protecting, and how slapd's access rules are read.

## Scenario

The directory works, and anyone on Harbor's local area network (LAN) can read all of it, without signing
in. Worse, every bind so far, the administrator's included, has sent its password across the LAN as it
is, in the Lightweight Directory Access Protocol (LDAP).

Before any server is pointed at the directory with the System Security Services Daemon (SSSD) in `ldap-directory-sssd`, you close both holes: you
turn on Transport Layer Security (TLS), refuse a password that isn't encrypted, and write access rules
that let in only people and services who have signed in.

The nodes are the same as in `ldap-directory-tree`. The lab has its own certificate authority (CA),
"Harbor lab CA", made on `ldap1` when the lab starts. It has already issued certificates for
`ldap1.harbor.test` and `ldap2.harbor.test`, and its own certificate, which is public, is on a small web
server on `ldap1`, over the Hypertext Transfer Protocol (HTTP), at `http://ldap1.harbor.test/ca.crt`.

**Lab credentials** (lab-local test values): the administrator `cn=admin,dc=harbor,dc=test` /
`Admin-2026`, each person `<Name>-2026`, and in Task 4 a new service account `cn=sssd,ou=services,dc=harbor,dc=test`
with the password `Sssd-2026`.

> **What's real here.** slapd, the LDAP tools and OpenSSL, the TLS library Debian builds them with, are
> Debian's own packages. The CA is real too, but it is made fresh for each lab, lives for 30 days, and signs only
> this lab's two servers. A real office gets its directory servers' certificates from its own CA, which
> every computer already trusts.

## Concepts for this lab

### StartTLS and LDAPS

There are two ways to put LDAP inside TLS, and slapd offers both. With StartTLS, the mechanism the RFCs define, the connection starts in the clear and upgrades
(RFC 4513 §3). LDAP over TLS (LDAPS) wraps TLS around the connection from the first byte. The table
compares them; `ldap-reading-design`, "Going deeper: StartTLS or a separate port", covers how the mail protocols argued the same choice:

| | StartTLS | LDAP over TLS (LDAPS) |
|---|---|---|
| Port | 389, the normal LDAP port | 636 |
| How it starts | in the clear: the client's first LDAP message asks to switch, and the TLS handshake follows on the same connection (RFC 4511 §4.14, RFC 4513 §3) | TLS from the first byte; LDAP starts inside it |
| Uniform Resource Locator (URL) | `ldap://`, with `-ZZ` on the tools | `ldaps://` |
| Standard | yes, the one the RFCs define | never written up as an RFC, but registered as port 636 at IANA and supported nearly everywhere |

With StartTLS the client decides whether to ask. `-Z` asks and carries on in the clear if it fails; `-ZZ`
asks and **stops** if it fails (ldapsearch(1)). Only `-ZZ` protects you.

### What the client checks

Encryption alone does not tell you *who* you are talking to: without checking the server's certificate,
TLS only encrypts your password to whoever intercepted the connection. TLS therefore protects you only
if the client checks who is on the other end.

`/etc/ldap/ldap.conf` can tell the LDAP tools which CAs to trust, `TLS_CACERT`, and how strict to be,
`TLS_REQCERT` (ldap.conf(5)). Debian's
file sets neither. With no `TLS_CACERT`, the library uses OpenSSL's default list of trusted CAs (OpenLDAP's
`tls_o.c` calls `SSL_CTX_set_default_verify_paths`), which on Debian is the system's store,
`/etc/ssl/certs/ca-certificates.crt`.

The default strictness is `demand`: a certificate that no trusted CA signed, or whose names don't
include the name in the URL, ends the connection. `allow` and `never` switch those checks off, and then
anyone who can sit between the client and the server can pretend to be the server.

### Security strength factors

A connection to slapd might be protected by TLS or by a Simple Authentication and Security Layer (SASL)
security layer. slapd describes both with one number that rules can compare, the **security
strength factor** (SSF), a measure of how well the session is protected: 0 in the clear, 1 for integrity
only, and above that roughly the length of the encryption key, such as 256 for AES-256 (OpenLDAP 2.6
Administrator's Guide, "Security considerations"; slapd-config(5), `olcSecurity`).

`olcSecurity` sets
the strength an operation needs. `simple_bind=128` means a simple bind needs a connection of at least
128; a weaker one is refused with `confidentialityRequired` (13).

### Access rules

OpenLDAP evaluates access rules in order and stops at the first match, much like a firewall table, so a
more specific rule must come before a broader one (OpenLDAP 2.6 Administrator's Guide §8.2.4). Each `olcAccess` value is one rule, `to WHAT by WHO LEVEL by WHO LEVEL …`
(slapd.access(5)), and each part does one job:

| Part | Examples | Means |
|---|---|---|
| `to` | `*`, `attrs=userPassword`, `dn.subtree="ou=people,dc=harbor,dc=test"` | which entries or attributes the rule is about |
| `by` | `self`, `users`, `anonymous`, `*`, `dn.exact="cn=sssd,…"` | who: the entry's owner, anyone signed in, nobody signed in, everyone, one distinguished name (DN) |
| level | `none`, `auth`, `read`, `write`, `manage` | what they may do; `auth` is only "use it to bind", `read` includes searching |

For each attribute of each entry, slapd tries the rules **in order**, and the first whose `to` matches
decides. Inside it, the first `by` that matches the user decides. A user who matches no `by` gets
nothing: every rule ends with an unwritten `by * none`, and the list with an unwritten
`to * by * none`.

The levels
also include disclose, which the guide describes as "needed for information disclosure on error": a
level below it, none, withholds even that, which is why the anonymous search later in this lab
gets noSuchObject (32) instead of a permission error (slapd.access(5)).

## Part 1 — A password on the wire, and the server's certificate

### The idea

A simple bind sends the DN and the password exactly as typed ([RFC 4513 §5.1.3](https://www.rfc-editor.org/rfc/rfc4513.html#section-5.1.3)). On a LAN without TLS,
anyone who can capture traffic reads every password that crosses it. Seeing it once is the best reason to
fix it.

### See it

Capture port 389 on `ws1` while alice binds:

```bash on:ws1
tcpdump -i eth1 -A -nn -l 'tcp port 389' > /tmp/bind.txt 2>/dev/null &
sleep 1
ldapwhoami -x -H ldap://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026
sleep 1; kill %1
grep -a -o -E 'uid=alice,ou=people,dc=harbor,dc=test|Alice-2026' /tmp/bind.txt
```

- `tcpdump -A` prints each packet's bytes as text, `-l` writes each line at once, and `&` keeps it
  running in the background while `ldapwhoami` binds; `kill %1` stops it.
- `grep -a -o -E` reads the capture as text and prints only the parts that match: alice's DN, or her
  password.

```text
dn:uid=alice,ou=people,dc=harbor,dc=test
uid=alice,ou=people,dc=harbor,dc=test
Alice-2026
uid=alice,ou=people,dc=harbor,dc=test
```

The first line is `ldapwhoami`'s answer; the other three are from the capture: the DN and the password in
alice's bind request, then the DN again in ldap1's answer to `ldapwhoami`, which crossed the wire in the
clear too.

alice's DN and her password, `Alice-2026`, read off the wire by a tool any administrator has. The card
below shows the same bind as the lab recorded it. The ladder never shows a password: PYITE doesn't read
that field. The pill on the connection says why the password was readable.

```show
title: "LDAP on ws1's link, live"
text: "Run ldapwhoami with and without -ZZ, and compare the connections: one bind in the clear, one after StartTLS."
live:
  link: ws1:eth1
  filter: tcp port 389 or tcp port 636
```

The viewer draws the same connections as an **LDAP** ladder, one message at a time: on the lab page,
click **⛶ Open the viewer** and pick its **Experiments** tab.

**Predict.** slapd reads its certificate, its key and the CA's certificate from three attributes of
`cn=config`. After you set them, which port will answer TLS from the first byte: 389, 636, or both?

**Task 1.** On `ldap1`, give slapd its certificate and key, and turn on the `ldaps:///` listener. The
files are in `/etc/pyite/ca`, made when the lab started:

```bash on:ldap1
ls -l /etc/pyite/ca
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=config
changetype: modify
add: olcTLSCACertificateFile
olcTLSCACertificateFile: /etc/pyite/ca/ca.crt
-
add: olcTLSCertificateFile
olcTLSCertificateFile: /etc/pyite/ca/ldap1.harbor.test.crt
-
add: olcTLSCertificateKeyFile
olcTLSCertificateKeyFile: /etc/pyite/ca/ldap1.harbor.test.key
LDIF
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd
systemctl restart slapd
ss -ltn | grep -E ':(389|636) '
```

- The key is readable by root and the `openldap` group only (mode 640): slapd runs as the user
  `openldap`, and nobody else needs it.
- The three changes go in one modify, separated by `-`, so slapd checks the key against the certificate
  once, with all three in place.
- `SLAPD_SERVICES` in `/etc/default/slapd` lists the URLs slapd listens on (Debian's slapd service
  reads it at start). `ldaps:///` adds port 636.

### What happened

```text
total 28
-rw-r--r-- 1 root root     1200 Dec 23 22:28 ca.crt
-rw------- 1 root root     1704 Dec 23 22:28 ca.key
-rw-r--r-- 1 root root       41 Dec 23 22:28 ca.srl
-rw-r--r-- 1 root root     1257 Dec 23 22:28 ldap1.harbor.test.crt
-rw-r----- 1 root openldap 1704 Dec 23 22:28 ldap1.harbor.test.key
-rw-r--r-- 1 root root     1257 Dec 23 22:28 ldap2.harbor.test.crt
-rw-r----- 1 root root     1704 Dec 23 22:28 ldap2.harbor.test.key
modifying entry "cn=config"

LISTEN 0      2048         0.0.0.0:636        0.0.0.0:*
LISTEN 0      2048         0.0.0.0:389        0.0.0.0:*
LISTEN 0      2048            [::]:636           [::]:*
LISTEN 0      2048            [::]:389           [::]:*
```

StartTLS on 389 was possible as soon as the certificate was in `cn=config`, with no restart. Port 636 is
there because of the new listener. Look at the certificate that port 636 sends:

```bash on:ws1
echo | openssl s_client -connect ldap1.harbor.test:636 2>/dev/null | grep -E '^(subject|issuer)='
```

```text
subject=O=PYITE lab, CN=ldap1.harbor.test
issuer=O=PYITE lab, CN=Harbor lab CA
```

The subject is the server; the issuer is the CA that signed it. Nothing on `ws1` trusts that CA yet.

```quiz
question: "slapd now listens on 389 and 636. Which statement about them is right?"
choices:
  - text: "389 is always in the clear and 636 is always encrypted"
    why: "389 can switch to TLS with StartTLS. Whether it does is the client's choice."
  - text: "636 starts with TLS; 389 starts in the clear and switches to TLS when the client asks with StartTLS"
    correct: true
    why: "LDAPS wraps the whole connection; StartTLS is an LDAP extended operation, then the TLS handshake."
  - text: "636 needs a certificate and 389 doesn't"
    why: "StartTLS on 389 uses the same certificate. Without one, slapd refuses StartTLS."
```

## Part 2 — Trusting the right server

### The idea

A certificate means something only to a client that trusts the CA which signed it and checks that the
certificate's names include the server it meant to reach. Debian's LDAP library trusts the CAs in the
system's store, `/etc/ssl/certs/ca-certificates.crt`, which `update-ca-certificates` builds from the
files in `/usr/local/share/ca-certificates` and the distribution's own list ([update-ca-certificates(8)](https://manpages.debian.org/trixie/ca-certificates/update-ca-certificates.8.en.html)).
`openssl version -d` shows where OpenSSL looks, `/usr/lib/ssl`, and its `cert.pem` there is a link to that
store.

```show
title: "StartTLS, then the certificate check"
text: "Step through ldapwhoami -ZZ from ws1: the StartTLS request, the handshake, and the two checks the client makes before it sends anything else."
simplifies: "The TLS handshake is several messages; it is drawn as two."
scene:
  type: ladder
  from: "ldap-directory-protect, OpenLDAP 2.6.10 with OpenSSL 3: ldapwhoami -ZZ on ws1"
  parties: [{ws1: "ws1 (ldap-utils)"}, {ldap1: "ldap1 (slapd)"}]
simulate:
  - caption: "On port 389, in the clear, ws1's first LDAP message is an extended request with StartTLS's identifier."
    send: [{from: ws1, to: ldap1, label: "extendedReq StartTLS",
            pdu: {proto: LDAP extendedReq, requestName: "1.3.6.1.4.1.1466.20037"}, tag: [requestName]}]
  - caption: "ldap1 has a certificate, so it says yes. From the next byte on, this connection is TLS."
    send: [{from: ldap1, to: ws1, label: "extendedResp success (0)"}]
  - caption: "The TLS handshake: ldap1 sends its certificate, subject CN=ldap1.harbor.test, issued by Harbor lab CA."
    send: [{from: ws1, to: ldap1, label: "TLS ClientHello"}, {from: ldap1, to: ws1, label: "TLS ServerHello, certificate"}]
  - caption: "Check 1: is the issuer a CA ws1 trusts? Only if Harbor lab CA is in ws1's store. Check 2: does a name in the certificate match ldap1.harbor.test, the name in the URL?"
    mark: {ws1: "CA trusted? name?"}
  - caption: "Both pass: the bind and everything after it travel encrypted. If either fails, -ZZ ends the connection before any password is sent."
    send: [{from: ws1, to: ldap1, label: "TLS: encrypted LDAP"}]
    mark: {ws1: "checked"}
```

**Predict.** Before you trust the CA, what will `ldapwhoami -ZZ` to `ldap1.harbor.test` say? And once ws1
trusts it, what will the same command say to `10.20.0.11`, the same server by its address?

**Task 2.** On `ws1`, try StartTLS, then fetch the CA's certificate, add it to the store, and try again,
by name and by address:

```bash on:ws1
ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test
grep -v '^#' /etc/ldap/ldap.conf | grep .
curl -s -o /usr/local/share/ca-certificates/harbor-lab-ca.crt http://ldap1.harbor.test/ca.crt
update-ca-certificates
ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test
ldapwhoami -ZZ -x -H ldap://10.20.0.11
```

- `ldapwhoami` without `-D` binds anonymously, which is enough to test TLS.
- `update-ca-certificates` wants files ending in `.crt` in `/usr/local/share/ca-certificates`.

### What happened

```text
ldap_start_tls: Connect error (-11)
	additional info: error:0A000086:SSL routines::certificate verify failed (self-signed certificate in certificate chain)
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.
anonymous
ldap_start_tls: Connect error (-11)
	additional info: TLS: hostname does not match name in peer certificate
```

Before: the handshake failed, "self-signed certificate in certificate chain": the chain ends at the lab
CA, which signed itself, and nothing on `ws1` vouched for it. `grep` printed nothing for `ldap.conf`:
every line of Debian's file is a comment. The `rehash` warning is harmless; the bundle file holds many
certificates, so it isn't linked as one.

After: `anonymous`,
the identity of an anonymous bind, so TLS worked. By address it failed again, with the CA trusted: the
certificate names `ldap1.harbor.test` and `ldap1`, not `10.20.0.11`, so the client can't tell it reached
the server it meant to.

That is the second check doing its job, which is why servers are always given by
name.

The tempting fix for the first error is `TLS_REQCERT never` in `ldap.conf`. It makes the error go away
and the protection with it: an impostor's certificate would pass as well. The check for this Task looks
for it.

```quiz
question: "ldapwhoami -ZZ to ldap://10.20.0.11 fails, while the same server by name works. Why?"
choices:
  - text: "slapd only accepts StartTLS from clients that use its name"
    why: "slapd doesn't see the name the client typed. The client makes this check, not the server."
  - text: "The certificate's names don't include 10.20.0.11, so the client can't confirm it reached that server"
    correct: true
    why: "The client compares the name or address in the URL with the certificate's subjectAltName entries."
  - text: "Port 389 is closed for addresses"
    why: "The TCP connection and StartTLS request succeed; it fails in the certificate check."
```

## Part 3 — Refusing a password in the clear

### The idea

TLS on the client is a habit; TLS on the server is a rule. Today any client may still bind without it, and
its password crosses the LAN. `olcSecurity: simple_bind=128` makes slapd refuse a simple bind on a
connection weaker than 128 bits.

There is a catch, and it is why the client side matters too: by the time slapd refuses the bind, the
password has already crossed the LAN, inside the refused bind request. The refusal teaches the client to
use TLS next time; only the client's `-ZZ` (or SSSD's `ldap_id_use_start_tls`) keeps the password from
ever being sent in the clear.

```show
title: "The same bind at strength 0 and at strength 256"
text: "Step through alice's simple bind without TLS and with StartTLS, once olcSecurity: simple_bind=128 is set."
simplifies: "slapd reports the strength in its log; the table shows the values for these two connections."
scene:
  type: table
  from: "ldap-directory-protect, OpenLDAP 2.6.10: ldapwhoami -D uid=alice with and without -ZZ"
tables:
  "alice binds":
    columns: [connection, "strength (SSF)", needs, result]
    rows: []
simulate:
  - caption: "olcSecurity: simple_bind=128 is set in cn=config. alice binds on port 389 without StartTLS: the connection's strength is 0."
    tables: {"alice binds": {set: [[plain 389, "0", "128", "confidentialityRequired (13)"]]}}
    mark: {"alice binds": {plain 389: bad}}
  - caption: "The same bind after StartTLS: the strength is the TLS cipher's key size, 256 for AES-256. It passes."
    tables: {"alice binds": {set: [[StartTLS 389, "256", "128", success]]}}
    mark: {"alice binds": {StartTLS 389: ok}}
  - caption: "Over LDAPS on 636 the strength is the same: TLS from the first byte."
    tables: {"alice binds": {set: [[LDAPS 636, "256", "128", success]]}}
    mark: {"alice binds": {LDAPS 636: ok}}
```

**Predict.** Once `simple_bind=128` is set, will an **anonymous** bind without TLS still work?

**Task 3.** On `ldap1`, set the rule. Then on `ws1`, bind as alice without TLS, with StartTLS, over
LDAPS, and anonymously without TLS:

```bash on:ldap1
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=config
changetype: modify
replace: olcSecurity
olcSecurity: simple_bind=128
LDIF
```

```bash on:ws1
ldapwhoami -x -H ldap://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026
ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026
ldapwhoami -x -H ldaps://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026
ldapwhoami -x -H ldap://ldap1.harbor.test
```

### What happened

```text
ldap_bind: Confidentiality required (13)
	additional info: confidentiality required
dn:uid=alice,ou=people,dc=harbor,dc=test
dn:uid=alice,ou=people,dc=harbor,dc=test
anonymous
```

slapd's own log (`journalctl -u slapd` on `ldap1`) shows each connection's strength, for example:

```text
conn=1059 fd=17 TLS established tls_ssf=256 ssf=256 tls_proto=TLSv1.3 tls_cipher=TLS_AES_256_GCM_SHA384
```

The bind without TLS was refused with `Confidentiality required (13)`; with StartTLS or LDAPS it
succeeded. The anonymous bind without TLS still worked: `simple_bind` is about binds that carry a
password, and an anonymous bind carries none. What an anonymous user may **read** is the access rules'
job, in Part 4.

```quiz
question: "slapd refused alice's bind without TLS with Confidentiality required (13). Was her password protected?"
choices:
  - text: "Yes: slapd refused the bind, so the password was never used"
    why: "Refusing it doesn't unsend it. The password was in the bind request that crossed the LAN."
  - text: "No: it crossed the LAN in the bind request before slapd refused it; only the client using TLS keeps it off the wire"
    correct: true
    why: "That is why the client side needs -ZZ or SSSD's start_tls, as well as the server's rule."
  - text: "Yes, because slapd hashes it on arrival"
    why: "slapd hashes it to compare, on ldap1. On the wire it was as typed."
```

## Part 4 — Who may read what

### The idea

Debian's last access rule, `to * by * read`, lets anyone read every entry, signed in or not. The servers
need to read accounts and groups; nobody needs to read them anonymously. And the servers should not sign
in as the administrator to do it: a service account that can only read is the least privilege the job
needs (`ldap-reading-design`, Decision 5).

```show
title: "Which rule decides?"
text: "Step through three requests against the new rules: an anonymous search, the sssd account reading bob, and the sssd account reading bob's userPassword."
simplifies: "slapd checks each attribute of each entry; the table shows one attribute per request."
scene:
  type: table
  from: "ldap-directory-protect, OpenLDAP 2.6.10: olcAccess on olcDatabase={1}mdb after Task 4"
tables:
  "rules, in order":
    columns: [rule, to, by]
    rows:
      - ["{0}", attrs=userPassword, "self write, anon auth, * none"]
      - ["{1}", attrs=shadowLastChange, "self write, users read"]
      - ["{2}", "*", "users read, * none"]
simulate:
  - caption: "An anonymous search for (uid=bob). For bob's uid attribute, {0} and {1} don't match; {2} does. Anonymous isn't a user, so the last by gives none: no entry comes back."
    mark: {"rules, in order": {"{2}": bad}}
  - caption: "cn=sssd, signed in, reads bob's uidNumber. {2} matches, and users gives read: 10002 comes back."
    mark: {"rules, in order": {"{2}": ok}}
  - caption: "cn=sssd asks for bob's userPassword. {0} matches first and decides: sssd is not self and not anonymous, so * none. The attribute is left out."
    mark: {"rules, in order": {"{0}": bad, "{2}": null}}
  - caption: "Outcome: the first matching rule decides, so the narrow rules go first and the catch-all last."
```

**Predict.** After Task 4, what will an anonymous search for `(uid=bob)` answer: bob's entry, an
empty list, or an error? If an error, which one gives the least away?

**Task 4.** On `ldap1`, replace the rules. Then on `ws1`, create the service account under a new branch,
`ou=services`, and give it its password:

```bash on:ldap1
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
replace: olcAccess
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by users read by * none
olcAccess: {2}to * by users read by * none
LDIF
```

```bash on:ws1
ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: ou=services,dc=harbor,dc=test
objectClass: organizationalUnit
ou: services

dn: cn=sssd,ou=services,dc=harbor,dc=test
objectClass: applicationProcess
objectClass: simpleSecurityObject
cn: sssd
description: SSSD on the servers: reads accounts, groups and sudo rules, writes nothing
userPassword: unset
LDIF
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -s Sssd-2026 cn=sssd,ou=services,dc=harbor,dc=test
```

- `replace: olcAccess` swaps all the rules at once; the `{n}` numbers fix their order.
- `applicationProcess` is a structural class for a program (RFC 4519); `simpleSecurityObject` is an
  auxiliary class that adds a `userPassword` (RFC 4524). Together they make an account that is not a
  person and has no Unix attributes, so no server will ever take it for a user who can log in.
- `userPassword: unset` is a placeholder, since `simpleSecurityObject` requires the attribute.
  `ldappasswd` replaces it with a hash right after.

Now try it as anonymous, as the service account, and as the service account trying to write:

```bash on:ws1
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -b dc=harbor,dc=test '(uid=bob)' dn
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
  -b dc=harbor,dc=test '(uid=bob)' uidNumber userPassword
printf 'dn: uid=bob,ou=people,dc=harbor,dc=test\nchangetype: modify\nreplace: loginShell\nloginShell: /bin/sh\n' | \
  ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026
```

### What happened

```text
No such object (32)
dn: uid=bob,ou=people,dc=harbor,dc=test
uidNumber: 10002

modifying entry "uid=bob,ou=people,dc=harbor,dc=test"
ldap_modify: Insufficient access (50)
```

Anonymous got `No such object (32)`. Its level is `none`, even on the base `dc=harbor,dc=test`, and only
the `disclose` level "allows disclosure of information on error" (slapd.access(5)). So slapd answers as if
the directory weren't there, not "you may not look", and a stranger can't even learn that bob exists. The service
account read bob's `uidNumber`, and his `userPassword` was left out. Its write was refused with
`Insufficient access (50)`.

```quiz
question: "Rule {2} is to * by users read by * none. Why must the userPassword rule come before it?"
choices:
  - text: "slapd reads the rules from the bottom up"
    why: "It reads them from the top, and the first match decides."
  - text: "The first rule whose to matches decides; if {2} came first it would match userPassword too and let every signed-in user read the hashes"
    correct: true
    why: "Narrow rules first, the catch-all last."
  - text: "It doesn't matter: slapd combines all matching rules"
    why: "slapd uses only the first rule whose to matches (slapd.access(5))."
```

## Part 5 — Narrower rules, and the helpdesk's one right

### The idea

Task 4's rules have a weakness that is easy to miss: `{2}to * by users read` gives **every** signed-in
account the same read as `cn=sssd`. alice's password, or any employee's, reads the whole staff list, and
rule `{1}` lets each of them read everyone's `shadowLastChange`.

So the service account isn't yet the least
privilege the job needs; it is one of many accounts that can read everything. And a real office has a job
no rule allows yet: the helpdesk sets a new password for someone who forgot theirs.

Three tools of `olcAccess` solve this without over-granting rights (slapd.access(5); OpenLDAP 2.6
Administrator's Guide §8).

Notice the third one in particular: access levels are cumulative, since each
level implies all the lower ones (slapd.access(5)), so the plain level write also includes read.
An exact privilege set, written with an equals sign, grants only the privileges listed, so you can grant
write alone:

| Tool | Example | Means |
|---|---|---|
| a branch in `to` | `to dn.subtree="ou=people,dc=harbor,dc=test"` | the rule is about that entry and everything under it, and nothing else |
| a group in `by` | `by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid"` | whoever is bound, if their `uid` is one of the group's `memberUid` values |
| an exact privilege | `=w` | write and nothing else: no read, no search. Plain `write` also includes `read`, `search` and the lower levels |

The usual `by group=` clause only works for groups whose members are DNs (`member`); Harbor's groups list
user names in `memberUid`, so the rule uses a **set**, which compares values: the group's `memberUid`
values with the bound user's own `uid` (Administrator's Guide §8.5.2; the guide calls sets experimental).

The new rules, in order:

| Rule | to | by |
|---|---|---|
| `{0}` | `userPassword` in `ou=people` | the person `write`; the helpdesk `=w`; anonymous `auth`; everyone else `none` |
| `{1}` | `userPassword` anywhere else (the service accounts) | the account itself `write`; anonymous `auth`; everyone else `none` |
| `{2}` | `shadowLastChange` | the person `write`; `cn=sssd` `read`; everyone else `none` |
| `{3}` | everything in `ou=people` | the person `read`; `cn=sssd` `read`; the helpdesk `read`; everyone else `none` |
| `{4}` | everything in `ou=sudoers` | `cn=sssd` `read`; everyone else `none` |
| `{5}` | everything else: the top entry, the branches, `ou=groups`, `ou=services` | signed-in accounts `read`; anonymous `none` |

`{0}` must come before `{1}`: both match a person's `userPassword`, and the first one whose `to` matches
decides. `ou=sudoers` doesn't exist yet (`ldap-directory-sudo` adds it); a rule for a branch that isn't
there yet is fine. The top entry and the branches stay readable by every signed-in account in `{5}`,
because a search needs `search` access to its base entry (slapd.access(5)), and SSSD searches from
`dc=harbor,dc=test`.

```show
title: "Who reads bob, who resets dave"
text: "Step through four requests against the narrower rules: alice reading bob, cn=sssd reading bob, carol resetting dave's password, and carol reading dave's password."
simplifies: "slapd checks each attribute of each entry; the table shows the rule that decides one request at a time."
scene:
  type: table
  from: "ldap-directory-protect, OpenLDAP 2.6.10: olcAccess on olcDatabase={1}mdb after Task 5"
tables:
  "rules, in order":
    columns: [rule, to, by]
    rows:
      - ["{0}", "userPassword in ou=people", "self w, helpdesk =w, anon auth"]
      - ["{1}", "userPassword (other)", "self write, anon auth"]
      - ["{2}", shadowLastChange, "self write, sssd read"]
      - ["{3}", "ou=people", "self, sssd, helpdesk read"]
      - ["{4}", "ou=sudoers", "sssd read"]
      - ["{5}", "*", "users read"]
simulate:
  - caption: "alice searches for (uid=bob). bob's entry is in ou=people: {3} matches. alice is not bob, not cn=sssd, not in the helpdesk: none. bob isn't returned."
    mark: {"rules, in order": {"{3}": bad}}
  - caption: "cn=sssd reads bob's uidNumber. {3} matches and names cn=sssd: read. SSSD works as before."
    mark: {"rules, in order": {"{3}": ok}}
  - caption: "carol, in the helpdesk group, sets dave's password with ldappasswd. dave's userPassword is in ou=people: {0} matches first, and the set finds carol's uid in cn=helpdesk's memberUid: =w, write only."
    mark: {"rules, in order": {"{0}": ok, "{3}": null}}
  - caption: "carol asks for dave's userPassword. {0} again: =w has no read in it, so the hash is left out. She can set a password and never see one."
    mark: {"rules, in order": {"{0}": bad}}
```

**Predict.** After Task 5, can carol reset the password of `cn=sssd,ou=services,dc=harbor,dc=test`? Which
rule decides?

**Task 5.** dave, the contractor, has forgotten his password. On `ldap1`, replace the rules with the
narrower set. Then on `ws1`, as carol, give dave a new temporary password, `Dave-Temp-2026`, and test the
edges: carol reading his hash, carol resetting a service account, alice reading bob:

```bash on:ldap1
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
replace: olcAccess
olcAccess: {0}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=userPassword by self write by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" =w by anonymous auth by * none
olcAccess: {1}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {2}to attrs=shadowLastChange by self write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {3}to dn.subtree="ou=people,dc=harbor,dc=test" by self read by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" read by * none
olcAccess: {4}to dn.subtree="ou=sudoers,dc=harbor,dc=test" by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {5}to * by users read by * none
LDIF
```

```bash on:ws1
C="-x -ZZ -H ldap://ldap1.harbor.test -D uid=carol,ou=people,dc=harbor,dc=test -w Carol-2026"
ldappasswd $C -s Dave-Temp-2026 uid=dave,ou=people,dc=harbor,dc=test; echo "exit $?"
ldapsearch -LLL $C -b uid=dave,ou=people,dc=harbor,dc=test -s base uid userPassword; echo "exit $?"
ldappasswd $C -s Sssd-2026 cn=sssd,ou=services,dc=harbor,dc=test; echo "exit $?"
```

```bash on:ws1
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026 \
  -b dc=harbor,dc=test '(uid=bob)' dn; echo "exit $?"
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
  -b dc=harbor,dc=test '(uid=bob)' uidNumber; echo "exit $?"
ldapwhoami -x -ZZ -H ldap://ldap1.harbor.test -D uid=dave,ou=people,dc=harbor,dc=test -w Dave-Temp-2026
```

- `C=…` keeps carol's connection options in a shell variable, so each line stays short; `$C` puts them
  back. `echo "exit $?"` prints the exit status of the command before it: 0 for success.
- The `ldappasswd` for `cn=sssd` gives the same password it already has, `Sssd-2026`, so nothing would
  break even if it were allowed.

### What happened

On `ldap1`:

```text
modifying entry "olcDatabase={1}mdb,cn=config"
```

On `ws1`, carol's reset, her read of dave's entry, and her try at `cn=sssd`, then alice's and SSSD's
searches for bob (with `echo "exit $?"` after each, to show the exit status):

```text
exit 0
dn: uid=dave,ou=people,dc=harbor,dc=test
uid: dave

exit 0
Result: Insufficient access (50)
exit 1
```

```text
exit 0
dn: uid=bob,ou=people,dc=harbor,dc=test
uidNumber: 10002

exit 0
```

- carol's `ldappasswd` for dave succeeds and prints nothing: rule `{0}` matched dave's `userPassword` and
  gave her `=w`.
- Her search for dave's entry returns `uid` but no `userPassword`: `=w` has no read in it, so slapd
  leaves the attribute out, without an error. Asking for an attribute you can't read isn't refused,
  it just isn't returned.
- Her reset of `cn=sssd` is refused with `Insufficient access (50)`: `cn=sssd` is in `ou=services`, so
  `{0}` doesn't match, and `{1}` gives her nothing.
- alice's search for bob returns nothing at all, with exit 0. She isn't refused: rule `{3}` hides bob's
  entry from her, and a search that finds nothing it may show is a successful search with no results.
- `cn=sssd` still reads bob's `uidNumber`, so SSSD on both servers works as before.

And dave signs in with his temporary password:

```text
dn:uid=dave,ou=people,dc=harbor,dc=test
```

```quiz
question: "Rule {0} gives the helpdesk =w on userPassword in ou=people. Why =w and not write?"
choices:
  - text: "=w is faster for slapd to check"
    why: "Speed has nothing to do with it: the two grant different things."
  - text: "write includes read, so the helpdesk could read every person's password hash; =w is write and nothing else"
    correct: true
    why: "Levels are cumulative (slapd.access(5)); =w sets exactly the write privilege, so a reset never shows a hash."
  - text: "write would also let the helpdesk delete people"
    why: "Deleting an entry needs rights on the entry and its parent, not on one attribute."
```

<details class="deeper"><summary>Going deeper: the certificate's 30 days, and renewing it</summary>

The lab's certificate authority (CA) signs `ldap1`'s certificate for 30 days, so a lab left running for a
month would stop working: every client that checks the certificate (`TLS_REQCERT demand`, and SSSD)
would refuse `ldap1` from the day after `notAfter`. In an office that is the classic outage nobody saw
coming, so watch the date. `openssl x509` reads a certificate: `-enddate` prints its last day, and
`-checkend N` says whether it expires within the next N seconds, exiting 1 if it does and 0 if not
([openssl-x509(1)](https://docs.openssl.org/3.5/man1/openssl-x509/)).

On `ldap1` the file is local; from `ws1`, `openssl s_client` fetches the certificate
the server actually sends on port 636, which is what clients see:

```bash on:ldap1
openssl x509 -in /etc/pyite/ca/ldap1.harbor.test.crt -noout -subject -startdate -enddate
```

```bash on:ws1
echo | openssl s_client -connect ldap1.harbor.test:636 2>/dev/null | openssl x509 -noout -enddate
echo | openssl s_client -connect ldap1.harbor.test:636 2>/dev/null | openssl x509 -noout -checkend 2592000; echo "exit $?"
echo | openssl s_client -connect ldap1.harbor.test:636 2>/dev/null | openssl x509 -noout -checkend 864000; echo "exit $?"
```

```text
subject=O=PYITE lab, CN=ldap1.harbor.test
notBefore=Dec 25 22:24:49 2026 GMT
notAfter=Jan 24 22:24:49 2027 GMT
```

```text
notAfter=Jan 24 22:24:49 2027 GMT
Certificate will expire
exit 1
Certificate will not expire
exit 0
```

2592000 seconds is 30 days, and the certificate has a little less than that left, so `-checkend`
says it will expire; within the next 10 days (864000 seconds) it won't. A monitoring job runs the same
`-checkend` every day with the warning time it wants, and alerts on exit 1.

Renewing is issuing a new certificate for the same name and making slapd use it. In this lab,
`pyite-lab-ca issue ldap1.harbor.test ldap1` would write a new key and certificate over the same two
files that `olcTLSCertificateFile` and `olcTLSCertificateKeyFile` name; restarting slapd
(`systemctl restart slapd`) makes it read them. Clients need nothing new, because they trust the CA, not
the server's certificate itself.

The lab CA's own certificate also lasts 30 days, and when a CA
expires, every certificate it signed stops being trusted with it, because a client checks the dates of
every certificate in the chain ([RFC 5280 §6.1.3](https://www.rfc-editor.org/rfc/rfc5280.html#section-6.1.3)).

</details>

## Summary

- You captured a simple bind and read alice's DN and password straight off the wire: without TLS, anyone who can capture traffic can do the same.
- StartTLS upgrades a connection on port 389 and LDAPS starts with TLS on port 636; the same certificate and key in slapd's configuration serve both.
- TLS protects a password only if the client checks the certificate: a CA it trusts must have signed it, and it must name the server the client meant to reach.
- The server's minimum strength refuses a weak simple bind with result code 13, but by then the password has crossed the LAN, so the client has to insist on TLS itself.
- slapd reads its access rules in order and the first match decides, so a specific rule must come before a broader one, and whatever no rule allows is denied.
- You closed the directory to anonymous readers, who now get "No such object" as if nothing were there, and gave SSSD a service account that can only read.
- You then narrowed the rules to one branch each and gave the helpdesk write without read on people's passwords, so carol can reset a password and never see a hash.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| StartTLS | the request that switches a plain LDAP connection on port 389 to TLS | StartTLS and LDAPS |
| LDAP over TLS (LDAPS) | LDAP inside TLS from the first byte, on port 636 | StartTLS and LDAPS |
| Certificate check | the client's test that a trusted CA signed the certificate and that it names the right server | What the client checks |
| Security strength factor (SSF) | one number for how well a session is protected, roughly the length of the encryption key; 0 in the clear | Security strength factors |
| Access rule | one line that says who may do what to which entries or attributes | Access rules |
| Disclose | the access level that lets a client learn an entry exists when a request fails; below it, slapd answers as if nothing were there | Access rules |
| Service account | an account for a program, with only the rights the job needs | Part 4 — Who may read what |
| Exact privilege | a right written with an equals sign that grants only what is listed, such as write without read | Part 5 — Narrower rules, and the helpdesk's one right |
| Set | an access-rule clause that compares values, used here to match groups that list user names | Part 5 — Narrower rules, and the helpdesk's one right |

## Verify

```console
labctl check ldap-directory-protect
```

## Security lens

- **Encrypt, and check.** TLS without the certificate check (`TLS_REQCERT never`) is encryption to
  whoever answers. Trust one CA, use the server's name, and leave `demand` alone.
- **Refuse on the server, protect on the client.** `olcSecurity` stops clients that forget TLS from
  working, so they get fixed; the client's `-ZZ` is what keeps their password off the wire the first
  time.
- **Close anonymous reads.** A directory readable without signing in gives a stranger the list of every
  account and group, which is where any attack on accounts starts.
- **One account per service, read-only.** After Task 5, only `cn=sssd` (and each person, for their own
  entry) reads `ou=people`. If its password leaks, it reads what the servers already know and changes
  nothing; an employee's leaked password reads only that employee. Its password lives in `sssd.conf` on
  each server (next lab), readable only by root.
- **Delegate the one right, not the role.** The helpdesk sets passwords in `ou=people` and reads none;
  it can't touch the service accounts. Write each delegated right as narrowly as the job.

## Further consideration

1. The lab's CA certificate is fetched over plain HTTP. What could someone between `ws1` and `ldap1` do
   at that moment, and how does a real office get its CA onto every computer instead?
2. `simple_bind=128` refuses weak binds. `olcSecurity: tls=128` would refuse every operation on a weak
   connection, anonymous searches included. What would that break, and is anything left that needs
   anonymous access now that Task 4 is done?
3. The helpdesk may set any person's password, the administrators' included if they had entries in
   `ou=people`. How would you keep the helpdesk away from the people who administer the directory?

## Reference

- [RFC 4511 §4.14: StartTLS](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.14)
- [OpenLDAP 2.6 Administrator's Guide, "Security considerations"](https://www.openldap.org/doc/admin26/security.html):
  StartTLS and ldaps://, security strength factors
- [RFC 4513: LDAP authentication methods and security mechanisms](https://www.rfc-editor.org/rfc/rfc4513.html); June 2006, obsoletes RFC 2830 (Introduction)
- [RFC 2830](https://www.rfc-editor.org/rfc/rfc2830.html): the first StartTLS specification, May 2000, an LDAP extended request (Introduction)
- [OpenLDAP 2.6 Administrator's Guide, §8: access control; §8.5.2: sets for memberUid groups](https://www.openldap.org/doc/admin26/access-control.html)
- [slapd.access(5): access rules](https://www.openldap.org/software/man.cgi?query=slapd.access&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [openssl-x509(1)](https://docs.openssl.org/3.5/man1/openssl-x509/): `-enddate`, `-checkend`
- [RFC 5280 §6.1.3](https://www.rfc-editor.org/rfc/rfc5280.html#section-6.1.3): each certificate's dates are checked in path validation
- [slapd-config(5): olcSecurity, olcTLSCertificateFile](https://www.openldap.org/software/man.cgi?query=slapd-config&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [OpenLDAP 2.6.10 `libraries/libldap/tls_o.c`: default verify paths when no CA is set](https://github.com/openldap/openldap/blob/OPENLDAP_REL_ENG_2_6_10/libraries/libldap/tls_o.c)
- [Debian openldap 2.6.10+dfsg-1 configure options: `--with-tls=openssl`](https://sources.debian.org/src/openldap/2.6.10%2Bdfsg-1/debian/configure.options/)
- [ldap.conf(5): TLS_CACERT, TLS_REQCERT](https://www.openldap.org/software/man.cgi?query=ldap.conf&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [OpenLDAP 2.6 Administrator's Guide, §16: Using TLS](https://www.openldap.org/doc/admin26/tls.html)
- [IANA service names and port numbers: ldap (389), ldaps (636)](https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.xhtml?search=ldap)
- [update-ca-certificates(8)](https://manpages.debian.org/trixie/ca-certificates/update-ca-certificates.8.en.html)
