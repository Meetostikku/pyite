# A private CA and a server certificate

## Introduction

**What a certificate is, and the problem it solves.** Transport Layer Security (TLS) encrypts a connection, such as the one between a browser and a web server. A certificate is what tells the client whose key is at the other end: a signed statement, in the X.509 format of Request for Comments (RFC) 5280, that a public key belongs to a name.

The problem it solves is older than the web. Encryption alone only promises that nobody else can read what you send. It doesn't say who is at the other end, so you could have a perfectly private conversation with an impostor. To rule that out you need the server's true public key, and you need it before you trust the network that would deliver it.

One answer is a phone book of keys that everybody asks each time. The certificate, an idea from 1978 (see below), takes another route. Because the statement carries a signature, the client can check it alone. That is what the design buys: certificates can travel over networks and sit on servers that nobody trusts ([RFC 5280 §3.1](https://www.rfc-editor.org/rfc/rfc5280.html#section-3.1)). The cost, in the lesson's own reasoning, is that a signed statement can't be taken back easily once it is out.

**Where it came from.** Loren Kohnfelder proposed the signed statement in his 1978 bachelor's thesis at the Massachusetts Institute of Technology (MIT), "Towards a Practical Public-Key Cryptosystem", which Wikipedia credits as the origin of the certificate idea ([Wikipedia, Loren Kohnfelder](https://en.wikipedia.org/wiki/Loren_Kohnfelder)).

**Where this lab fits.** This is lab 1 of the series `hardening-crypto`, after the Secure Shell (SSH) series that starts with `hardening-ssh-keys`. SSH checks a server's key against a fingerprint a person compared; here a certificate authority the office runs vouches for the key instead. The next lab, `hardening-crypto-gpg`, signs and encrypts files rather than connections.

## Before you start

- `hardening-ssh-keys` and `hardening-ssh-transfer-tunnels`: key pairs and signatures, key logins, `known_hosts` and `scp`.
- `users-permissions-modes`: why a private key is mode `600`.
- **systemd services**: starting a service from a unit file (Part 3).

## Scenario

The office wants its intranet page on `srv1` served over TLS. Then nobody on the local area network (LAN) can read or change the page on its way to a reader.

TLS needs a certificate that proves the server's name. A public certificate authority (CA) won't issue one for `srv1.office.test`, a name only the office uses. So the office runs its own CA. In this lab you:

1. make that CA on `ws1` (Part 1);
2. issue `srv1` a certificate (Part 2);
3. serve it, and prove that `ws1` trusts it (Part 3);
4. watch the check fail in three different ways (Part 4).

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server; its name is `srv1.office.test` | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | the administrator's workstation, which keeps the office CA | `eth1` `192.168.1.20/24` |

You are `root` on both nodes. To move files between them, you log in to `srv1` as `alice`, your everyday account there. Three things are ready for that:

- `root` on `ws1` already has an SSH key that `alice@srv1` trusts, made the way you made one in `hardening-ssh-keys`.
- `srv1` has a shared drop folder, `/srv/drop`. It is sticky like `/tmp`: everyone may add files, but only a file's owner may delete it.
- Both nodes find `srv1.office.test` in their `/etc/hosts` file.

**What's real here.** The tools are real: OpenSSL 3.5, `curl` and systemd, as Debian 13 ships them, so every certificate, handshake and error is the genuine article. Some things are set up for the lab:

- Each node is a container: a Debian 13 system sharing the kernel of PYITE's virtual machine rather than booting its own.
- The SSH key and `srv1`'s host key were exchanged by a script when the lab started. An administrator would hand them over and check the fingerprint, as in `hardening-ssh-keys`.
- The root CA's key lives on `ws1`, a machine on the network, so you can do every step in one place. A real root key is kept off the network (see Security lens).
- `openssl s_server`, OpenSSL's test server, stands in for a real web server (Part 3).
- Part 4 doesn't break `srv1` or wait 120 days. It asks OpenSSL to check one file on its own, and to pretend the date is later.

## Concepts for this lab

### What a certificate says

**The gist:** a certificate is like an identity card for a server. Someone everybody trusts has stamped it, saying "this key belongs to this name". The comparison stops at the photo: a card has a picture of your face, and a certificate has a public key that only the holder of the matching private key can use.

A **certificate** is a small signed document, in the X.509 format of RFC 5280. It says: "this public key belongs to this name, from this date to that date". It carries the **signature** of whoever vouches for that, the **issuer**.

Names inside a certificate are written as a list of parts, such as `O=Office, CN=srv1.office.test`. `O` is the organization and `CN` the common name (CN). The fields you will read:

| Field | Holds |
|---|---|
| Subject | who the certificate is about, as a distinguished name such as `O=Office, CN=srv1.office.test` |
| Subject Alternative Name | the names a client compares with the name it connected to, such as `DNS:srv1.office.test` |
| Issuer | the subject of the CA that signed it |
| Validity | `Not Before` and `Not After`: outside those dates nobody should accept it |
| Public key | the key the server proves it holds, during every connection, with its private key |
| Extensions | what the key may be used for: `basicConstraints` (is it a CA?), `keyUsage`, `extendedKeyUsage` |
| Serial number | a number the issuer never uses twice |

The private key is not in the certificate. The certificate is public, and you can send it to anyone. The key never leaves the machine it was made on.

<details class="deeper"><summary>Going deeper: why there are extensions at all</summary>

The first X.509 format, published in 1988 as part of a set of standards for directories, had no extensions. Then people tried to build secure electronic mail on it, Privacy-Enhanced Mail, and found that it couldn't say enough. The mail design had to make up for that with rules outside the certificate: one worldwide tree of authorities, and limits on which names each could sign for.

Version 3, finished in June 1996, added a general place for extra fields, so that such limits could be written into the certificate itself. RFC 5280 says that with version 3 most of what the Privacy-Enhanced Mail rules did, such as a fixed top-down hierarchy and limits on names, can be done with extensions ([RFC 5280 §3.1 and §3.2](https://www.rfc-editor.org/rfc/rfc5280.html#section-3.2)). One of those extensions says whether the subject is a CA. The RFC doesn't say why that field is an extension and not a main field; the likely reason is the lesson's own inference.

</details>

### A chain of trust

A client can't know every server. So it trusts a few CAs instead, and accepts what they sign. Real CAs split the job in two:

- The **root CA** signs its own certificate (issuer = subject). Clients trust it because someone put it in their **trust store**, the list of CA certificates they accept, not because of the signature. Its key signs almost nothing and is kept offline.
- An **intermediate CA**, signed by the root, does the daily signing. If its key is stolen, the root revokes it (cancels it early) and signs a new one, and no client has to change its trust store.

The root's key gets this care because its loss is the hardest to repair. A client drops a stolen server key when its certificate runs out. A stolen root key lets the thief make bogus certificates for any name, and RFC 5280 calls the effect potentially catastrophic and the rebuilding problematic ([RFC 5280 §8](https://www.rfc-editor.org/rfc/rfc5280.html#section-8)). Public CAs have no choice about the split: the industry's rules forbid using a root key to sign ordinary server certificates ([CA/Browser Forum Baseline Requirements, §6.1.7](https://cabforum.org/working-groups/server/baseline-requirements/requirements/)). The price is one more certificate to send, and one more thing to forget.

It has happened: in 2011 the Dutch CA DigiNotar was broken into, and a fraudulent certificate for Google was used against people located mainly in Iran (the fold below tells the story). The lesson for a small office is the same: every client believes everything a trusted CA signs, so one lost key is everybody's problem.

<details class="deeper"><summary>Going deeper: what happened to DigiNotar</summary>

In 2011 the Dutch CA DigiNotar was broken into, and a fraudulent certificate for Google was used against people located mainly in Iran. Google first planned to disable DigiNotar in Chrome, and days later decided to reject every CA the company ran ([Google security blog, 2011](https://security.googleblog.com/2011/08/update-on-attempted-man-in-middle.html)). DigiNotar's parent company announced that it was declared bankrupt on September 20 of that year ([VASCO press release, 2011](https://web.archive.org/web/20110923180445/http://www.vasco.com/company/press_room/news_archive/2011/news_vasco_announces_bankruptcy_filing_by_diginotar_bv.aspx)).

</details>

The server sends its own certificate, the **leaf**, plus the intermediate. The client builds a **path** from the leaf up to a certificate in its own trust store, checking each signature on the way (openssl-verification-options(1), "Certification Path Building"). The server need not send the root: the client must already have it.

There is a reason the root is left to the client. A root that arrived over the connection would prove nothing, because an impostor could send one too. Trust has to come by a separate road, and the TLS specification builds on that: since clients must get their trusted roots independently, the server may leave the root out ([RFC 8446 §4.4.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.2)). On a public website that road is the browser or the operating system. In this lab it is you, pointing at a file.

### What the client checks

In TLS 1.3 (RFC 8446), the server sends its certificates during the **handshake**, the messages that open a connection. The client accepts the server only if all three of these hold:

1. **The chain:** every signature is good, up to a trusted root, and every CA on the way has `CA:TRUE`.
2. **The dates:** now is between `Not Before` and `Not After` for every certificate in the chain.
3. **The name:** the name the client connected to is in the leaf's Subject Alternative Name (RFC 9525).

Each check closes a gap the other two leave open. Without the chain, anybody could write a certificate with the right name and good dates. Without the name, the owner of any properly signed certificate could pose as your server. Without the dates, a key that was stolen or thrown away years ago would still open the door.

One more step happens after these three, and it is easy to miss. A certificate is public, so showing one proves nothing about who is showing it. The server therefore also signs the handshake itself with its private key, as explicit proof that it holds the key belonging to the certificate ([RFC 8446 §4.4.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.3)). Part 3's card shows that message.

### What we chose, and why

- **Keys:** every key is an elliptic-curve key on the curve P-256. It is as strong as a much larger Rivest–Shamir–Adleman (RSA) key.
- **Signatures:** every signature uses SHA-256, from the Secure Hash Algorithm (SHA) family.
- **Lifetimes:** 10 years for the root, 5 for the intermediate, 90 days for the server. These are our choices for a private CA: a stolen server key is useful for weeks, not years.
- **Files:** every file is **PEM** (from Privacy-Enhanced Mail, where the format began). That is base64 text between `-----BEGIN …-----` and `-----END …-----` lines (RFC 7468), so you can `cat` it.

Why short lives for servers? Let's Encrypt, a public CA that chose 90 days, gave two reasons in 2015: a stolen key or a wrongly issued certificate does harm for less time, and a short life pushes people to automate renewal ([Let's Encrypt, 2015](https://letsencrypt.org/2015/11/09/why-90-days.html)). The cost is the renewal itself. A certificate that nobody remembers to renew stops a healthy server, on a date you could have read in advance.

Text files have a plain reason as well. A certificate is binary data inside, and binary data doesn't survive being pasted into an email or a text document. Text does, and you can join several certificates into a chain by copying one below another ([RFC 7468 §1](https://www.rfc-editor.org/rfc/rfc7468.html#section-1)).

<details class="deeper"><summary>Going deeper: why public certificates are getting shorter still</summary>

The CA/Browser Forum, where CAs and browser makers agree on the rules for public certificates, is cutting the longest allowed life in steps. It is 200 days for certificates issued from March 15, 2026, 100 days from March 15, 2027 and 47 days from March 15, 2029 ([Baseline Requirements, §6.3.2](https://cabforum.org/working-groups/server/baseline-requirements/requirements/)). A private CA like the office's doesn't have to follow these rules.

The proposal, by Clint Wilson of Apple, explains the thinking. A certificate records what was true on the day it was issued, and the longer ago that was, the less likely it still holds. Canceling certificates early, called revocation, was judged too unreliable to lean on, while clients enforce the end date dependably ([Ballot SC-081v3, 2025](https://cabforum.org/2025/04/11/ballot-sc081v3-introduce-schedule-of-reducing-validity-and-data-reuse-periods/)).

</details>

<details class="deeper"><summary>Going deeper: why P-256</summary>

The National Institute of Standards and Technology (NIST) rates P-256 at 128 bits of security, the same as a 3072-bit RSA key, with much smaller keys. That is in its Special Publication (SP) 800-57 Part 1 Rev. 5, Table 2. The CA/Browser Forum's Baseline Requirements accept P-256 for public certificates (§6.1.5), so the same choice would work on the Internet too.

</details>

## Part 1 — The office CA

### The idea

Everything rests on the root's private key. Whoever holds it can make a certificate for any name the office trusts. So you make it on `ws1`, not on the server it will vouch for, in a folder only `root` can read. You use it once, to sign the intermediate.

### How

The root takes two commands (openssl-req(1)):

- `openssl genpkey` makes a key.
- `openssl req -x509 -new` makes a self-signed certificate directly from that key. `-addext` adds extensions to it.

The two extensions say what the root may do:

- `basicConstraints=critical,CA:TRUE` says "this is a CA".
- `keyUsage=keyCertSign,cRLSign` says its key may sign certificates and revocation lists, and nothing else.
- `critical` tells a client that doesn't understand the extension to reject the certificate rather than ignore it (RFC 5280 §4.2).

These lines look like paperwork, but they are what keeps a server certificate from acting as a CA. A signature is only arithmetic, and the server's key could sign a certificate just as well as the root's can. What stops it is a rule: unless a certificate says it is a CA, clients must not use its key to check signatures on other certificates ([RFC 5280 §4.2.1.9](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2.1.9)).

The critical mark settles what a client should do with an extension it doesn't know. For a harmless hint, ignoring the unknown is fine. For a limit, it would be dangerous, because the client would accept something the CA meant to forbid. The mark lets the CA say which kind it is. The same section warns against using it freely, since a client that doesn't know the extension must refuse the whole certificate ([RFC 5280 §4.2](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2)).

The intermediate takes two steps. Every certificate below the root takes the same two:

1. A **certificate signing request**, made with `openssl req -new`. It carries the requester's public key and name, and is signed by the requester's own key to prove it holds that key.
2. `openssl x509 -req -CA … -CAkey …` signs the request as the CA (openssl-x509(1)).

The CA, not the requester, decides the extensions, from a small file, `ca.ext`. In its `[ issuing_ca ]` section, `pathlen:0` says the intermediate may sign servers but no further CAs.

With a request, the private key never has to move. The CA needs the public key and a name, and nothing else. Signing the request with the requester's own key stops people from asking for a certificate on somebody else's public key ([RFC 2986 §3](https://www.rfc-editor.org/rfc/rfc2986.html#section-3)). Note what it doesn't prove: that the requester has any right to the name. Checking that is the CA's real work, and here it is you, knowing which machine is which.

The zero in the path length is a fence around a possible accident. If the intermediate's key were stolen, the thief could still sign false server certificates, but couldn't set up further CAs below it that clients would accept ([RFC 5280 §4.2.1.9](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2.1.9)).

```show
title: "The office's chain of trust"
text: "Step through who signs whom, as openssl x509 printed each certificate's subject, issuer and Basic Constraints in Parts 1 and 2. A child is signed by its parent."
simplifies: "Output printed in this lab's README; revocation and other clients' trust stores are left out."
scene:
  type: tree
  from: "hardening-crypto-tls-certificates Parts 1–2: openssl x509 -noout on ws1 (printed in this README)"
  nodes:
    - {id: root, label: "Office Root CA"}
    - {id: inter, parent: root, label: "Office Issuing CA 1"}
    - {id: leaf, parent: inter, label: "srv1.office.test"}
    - {id: trust, label: "ws1 trusts: root.crt"}
simulate:
  - caption: "The root's subject and issuer are the same, O=Office, CN=Office Root CA: it signed itself. That proves nothing; ws1 trusts it only because root.crt is the file you told it to trust. CA:TRUE, valid 10 years."
    mark: {root: {text: "self-signed, CA:TRUE", tone: info}, trust: {text: "trust anchor", tone: ok}}
  - caption: "The intermediate's issuer is the root, and it says CA:TRUE, pathlen:0: it may sign servers, but no further CAs. openssl verify -CAfile root.crt printed inter.crt: OK."
    mark: {inter: {text: "CA:TRUE, pathlen:0", tone: info}}
  - caption: "srv1's certificate is issued by Office Issuing CA 1, for 90 days, and says CA:FALSE: it can't sign anything. Its name, DNS:srv1.office.test, came from the CA's [ server ] section."
    mark: {leaf: {text: "CA:FALSE, 90 days", tone: info}}
  - caption: "A chain of three: srv1, then the intermediate that signed it, then the root. ws1 needs to trust only the top, and root.key can go back in the drawer: the intermediate does the daily signing."
    mark: {root: {text: "signs once", tone: ok}, inter: {text: "signs servers", tone: ok}, leaf: {text: "proves srv1", tone: ok}}
```

**Predict.** `openssl verify -CAfile root.crt root.crt` checks the root against itself. Will a self-signed certificate pass?

**Task 1.** On `ws1`, make the root key and certificate, then the intermediate's key, request and certificate. `umask 077` makes every new file readable by `root` only:

```bash on:ws1
cd /root/ca
umask 077
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out root.key
openssl req -x509 -new -key root.key -sha256 -days 3650 -subj "/O=Office/CN=Office Root CA" -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -out root.crt
cat > ca.ext <<'EOF'
[ issuing_ca ]
basicConstraints = critical, CA:TRUE, pathlen:0
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always

[ server ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = DNS:srv1.office.test
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
EOF
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out inter.key
openssl req -new -key inter.key -subj "/O=Office/CN=Office Issuing CA 1" -out inter.csr
openssl x509 -req -in inter.csr -CA root.crt -CAkey root.key -days 1825 -sha256 -extfile ca.ext -extensions issuing_ca -out inter.crt
```

| Option | Meaning |
|---|---|
| `-algorithm EC -pkeyopt ec_paramgen_curve:P-256` | an elliptic-curve key on the curve P-256 |
| `-out FILE` | where to write the result |
| `-x509 -new -key root.key` | make a self-signed certificate from this key, not a request |
| `-sha256` | sign with SHA-256 |
| `-days 3650` / `1825` | valid for 10 years (root) or 5 years (intermediate) from now |
| `-subj "/O=Office/CN=…"` | the subject's name, organization and common name |
| `-addext "…"` | an extension to put in the certificate |
| `cat > ca.ext <<'EOF' … EOF` | writes the CA's extension file; `[ issuing_ca ]` for the intermediate, `[ server ]` for Part 2 |
| `req -new -key inter.key` | make a signing request from this key |
| `x509 -req -in inter.csr` | sign this request |
| `-CA root.crt -CAkey root.key` | as this CA, with its key |
| `-extfile ca.ext -extensions issuing_ca` | take the extensions from this section of `ca.ext` |

The two `KeyIdentifier` lines in `ca.ext` give each certificate a short label for its own key and for its issuer's key, which helps a client find the issuer (RFC 5280 §4.2).

Now read what you made, and check it:

```bash on:ws1
openssl x509 -in root.crt -noout -subject -issuer -dates -ext basicConstraints,keyUsage
openssl x509 -in inter.crt -noout -subject -issuer -ext basicConstraints
openssl verify -CAfile root.crt root.crt inter.crt
ls -l /root/ca
```

`openssl x509 -in FILE -noout` reads a certificate without printing it back. The other options pick the fields to print. `openssl verify -CAfile root.crt` checks each file named after it, trusting only `root.crt`.

### What happened

```text
subject=O=Office, CN=Office Root CA
issuer=O=Office, CN=Office Root CA
notBefore=Dec 16 04:26:15 2026 GMT
notAfter=Dec 13 04:26:15 2036 GMT
X509v3 Basic Constraints: critical
    CA:TRUE
X509v3 Key Usage: critical
    Certificate Sign, CRL Sign
subject=O=Office, CN=Office Issuing CA 1
issuer=O=Office, CN=Office Root CA
X509v3 Basic Constraints: critical
    CA:TRUE, pathlen:0
root.crt: OK
inter.crt: OK
total 24
-rw------- 1 root root 393 Dec 16 04:26 ca.ext
-rw------- 1 root root 672 Dec 16 04:26 inter.crt
-rw------- 1 root root 391 Dec 16 04:26 inter.csr
-rw------- 1 root root 241 Dec 16 04:26 inter.key
-rw------- 1 root root 660 Dec 16 04:26 root.crt
-rw------- 1 root root 241 Dec 16 04:26 root.key
```

Read it in three blocks:

- **The root.** Its `subject` and `issuer` are the same: it is self-signed. `notBefore` and `notAfter` are 3650 days apart. `CA:TRUE` and `Certificate Sign, CRL Sign` are the two extensions you asked for, both marked `critical`.
- **The intermediate.** Its issuer is the root, and it carries `CA:TRUE, pathlen:0` from `ca.ext`.
- **The check and the files.** `verify` printed `OK` for both. Every file is `-rw-------`, readable by `root` only, because of `umask 077`.

`verify` passed the root because `root.crt` is in the file you told it to trust. A self-signed certificate is accepted only as a trust anchor, never because its own signature checks out.

<details class="deeper"><summary>Going deeper: two more things on your screen</summary>

`x509 -req` printed `Certificate request self-signature ok`: it checked that the request was signed by the key inside it. And it picked a random serial number, the recommended practice when no serial file is given (openssl-x509(1)), so your dates and serials will differ from these.

The certificates need not be secret. `umask 077` made them `600` too, which does no harm here.

</details>

```quiz
question: "Why does the office keep a root CA and an intermediate, instead of signing srv1 with the root?"
choices:
  - text: "So the root key can stay offline; if the intermediate's key leaks, the root replaces it without every client changing its trust"
    correct: true
    why: "Clients trust only the root. A new intermediate signed by the same root is trusted at once."
  - text: "Because a root certificate can't sign server certificates"
    why: "It can; keyCertSign allows it. Splitting the job is about protecting the root key."
  - text: "Because TLS needs at least three certificates"
    why: "A chain of two works. The intermediate is for safety, not a protocol rule."
```

## Part 2 — A request and a certificate for srv1

### The idea

`srv1`'s private key is born on `srv1` and stays there. Only the request travels to the CA, and only the certificate comes back. Both are public, so `/srv/drop` is a fine place for them. A private key there would be a disaster.

### How

On `srv1`, you make the key and the request. The request's subject holds a common name, but that is kept for people to read. Clients match the `DNS:` name in the certificate's Subject Alternative Name instead. RFC 9525 (§2) says the common name must not be used to identify a service at all.

Why abandon a field that already holds the name? RFC 9525 doesn't give its reason; the older RFC 6125 explains the weakness. A common name is free text. It may be a server name, a company's name or "A Free Chat Service", and a client can't tell which it is looking at ([RFC 6125 §2.3](https://www.rfc-editor.org/rfc/rfc6125.html#section-2.3)). An alternative name carries its type with it: this is a name from the Domain Name System (DNS), this is an address.

The older rules, from 2011, preferred the typed name and still allowed the common name as a last resort. The 2023 revision removed that way out ([RFC 9525, Appendix A](https://www.rfc-editor.org/rfc/rfc9525.html#appendix-A)). Old guides that put the server's name only in the common name were written for those earlier rules.

```show
title: "Only public things travel"
text: "Step through the request going to the CA and the certificate coming back. Each line is a copy of a file between the machines and the drop folder."
simplifies: "The two scp copies through alice's login are drawn as single hops; the request's self-signature check is one step here."
stage:
  nodes:
    srv1: {at: [60, 120], kind: server, label: "srv1 (keeps srv1.key)"}
    drop: {at: [260, 120], icon: "📥", label: "/srv/drop"}
    ws1: {at: [460, 120], kind: host, label: "ws1 (CA)"}
  links:
    - srv1-drop
    - drop-ws1
simulate:
  - caption: "srv1 makes srv1.key (mode 600, root only) and a request that carries the public key and the name, signed with srv1.key."
    send: [{from: srv1, to: drop, label: "srv1.csr", color: "#1c7ed6"}]
    ports: {srv1:drop: {text: "key stays", tone: ok}}
  - caption: "ws1 fetches the request as alice over scp. x509 -req checks its self-signature, so the request really comes from whoever holds srv1.key."
    send: [{from: drop, to: ws1, label: "srv1.csr", color: "#1c7ed6"}]
  - caption: "The intermediate signs it with the [ server ] extensions: CA:FALSE, serverAuth, DNS:srv1.office.test, valid 90 days."
    ports: {ws1:drop: {text: "signed", tone: ok}}
  - caption: "The certificate and the intermediate go back to the drop folder. Only public files ever crossed: srv1.key never left srv1. Part 3 installs them."
    send: [{from: ws1, to: drop, label: "srv1.crt + inter.crt", color: "#2b8a3e"}]
```

**Predict.** `openssl req -in srv1.csr -noout -text` prints the request. Will it list a Subject Alternative Name?

**Task 2.** On `srv1`, make the key and the request, and put the request in the drop folder:

```bash on:srv1
cd /etc/ssl/office
(umask 077; openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out srv1.key)
openssl req -new -key srv1.key -subj "/O=Office/CN=srv1.office.test" -out srv1.csr
cp srv1.csr /srv/drop/
ls -l /etc/ssl/office /srv/drop
```

The brackets run `umask 077` in a subshell, so only the key is made private. The request, made on the next line, is an ordinary readable file.

Then on `ws1`, fetch the request, sign it with the intermediate, and send the certificate and the intermediate back. `scp` doesn't ask about `srv1`'s host key: `ws1`'s system-wide `/etc/ssh/ssh_known_hosts` already holds it, as an administrator would put it there after checking its fingerprint (`hardening-ssh-keys`):

```bash on:ws1
cd /root/ca
scp alice@192.168.1.10:/srv/drop/srv1.csr .
openssl req -in srv1.csr -noout -subject -verify
openssl x509 -req -in srv1.csr -CA inter.crt -CAkey inter.key -days 90 -sha256 -extfile ca.ext -extensions server -out srv1.crt
openssl x509 -in srv1.crt -noout -subject -issuer -dates -ext subjectAltName,basicConstraints,extendedKeyUsage
scp srv1.crt inter.crt alice@192.168.1.10:/srv/drop/
```

| Command | What it does |
|---|---|
| `scp alice@192.168.1.10:/srv/drop/srv1.csr .` | copies the request from `srv1` into the current folder (`.`) |
| `openssl req … -subject -verify` | prints the request's subject and checks its self-signature |
| `openssl x509 -req … -CA inter.crt -CAkey inter.key -days 90 … -extensions server` | signs it as the intermediate, for 90 days, with the `[ server ]` section |
| `openssl x509 -in srv1.crt -noout …` | prints the new certificate's subject, issuer, dates and three extensions |
| `scp srv1.crt inter.crt alice@…:/srv/drop/` | copies both certificates back to the drop folder |

### What happened

The request on `srv1` (`openssl req -in srv1.csr -noout -text`, shortened) names no extensions at all:

```text
Certificate Request:
    Data:
        Version: 1 (0x0)
        Subject: O=Office, CN=srv1.office.test
        Attributes:
            (none)
            Requested Extensions:
```

The certificate `ws1` issued from it:

```text
Certificate request self-signature verify OK
subject=O=Office, CN=srv1.office.test
Certificate request self-signature ok
subject=O=Office, CN=srv1.office.test
subject=O=Office, CN=srv1.office.test
issuer=O=Office, CN=Office Issuing CA 1
notBefore=Dec 16 04:26:22 2026 GMT
notAfter=Mar 16 04:26:22 2027 GMT
X509v3 Basic Constraints: critical
    CA:FALSE
X509v3 Extended Key Usage: 
    TLS Web Server Authentication
X509v3 Subject Alternative Name: 
    DNS:srv1.office.test
```

So the answer to the prediction is no. The request held only a subject and a public key: `Requested Extensions:` is empty.

On `ws1`, the first two lines come from `req -verify`: the request's own signature is good, so whoever sent it holds the matching private key. The next two come from `x509 -req`, which made the same check before signing. The rest is the new certificate:

- `issuer` is the intermediate, `Office Issuing CA 1`.
- `notAfter` is 90 days after `notBefore`.
- `CA:FALSE`: it can't sign other certificates.
- `TLS Web Server Authentication` is how OpenSSL prints `serverAuth`: the key may prove a server's identity.
- `DNS:srv1.office.test`, the name clients will check, came from the CA's `[ server ]` section, not from the request.

<details class="deeper"><summary>Going deeper: why the CA picks the extensions</summary>

A CA that copied whatever extensions a request asked for (`-copy_extensions copy`) would let a requester ask for `CA:TRUE`. So here the CA chooses them itself.

OpenSSL's own manual describes this accident: a request asks for CA rights, the option copies everything, nobody notices on the screen, and the requester walks away with a valid CA certificate ([openssl-ca(1)](https://docs.openssl.org/3.5/man1/openssl-ca/)). So the tool ignores requested extensions unless you ask for them, and the empty list you saw on the request costs nothing here.

Names deserve the same care. Clients treat every alternative name as firmly tied to the key, so the CA must verify each one before signing ([RFC 5280 §4.2.1.6](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2.1.6)).

</details>

```quiz
question: "Someone copies /srv/drop/srv1.crt. What can they do with it?"
choices:
  - text: "Nothing harmful: a certificate is public, and serving it needs srv1.key, which never left srv1"
    correct: true
    why: "Every client gets the certificate in every handshake anyway; the server proves it holds the private key."
  - text: "Pretend to be srv1, because the certificate is signed by the office CA"
    why: "Without the private key they can't complete the handshake."
  - text: "Sign other certificates with it"
    why: "It has CA:FALSE, and signing needs a private key, not a certificate."
```

## Part 3 — Serving it and checking it

### The idea

A certificate is useful only when a server presents it and a client checks it.

The server here is `openssl s_server`, OpenSSL's own small test server (openssl-s_server(1)). Its manual says it is meant for debugging, and that a typical server program would be much simpler. It stands in for a real web server, and you set it up the way a real one is set up: run by systemd, with the key, the certificate and the chain.

### How

On `srv1`, the server's options:

| Option | Meaning |
|---|---|
| `-cert`, `-key` | the leaf certificate and its private key |
| `-cert_chain` | the intermediate, sent along with the leaf |
| `-WWW` | serve files from the working directory, as a simple web server |
| `-accept 8443` | listen on port 8443 |
| `-quiet` | print no session details, and ignore end of input, so it keeps running with no terminal |

On `ws1`, `openssl s_client` connects and shows the handshake (openssl-s_client(1)):

| Option | Meaning |
|---|---|
| `-connect srv1.office.test:8443` | the server name and port to connect to |
| `-CAfile /root/ca/root.crt` | trust the office root |
| `-verify_return_error` | stop at the first verification error; by default, for debugging, `s_client` carries on |
| `-brief` | print a short summary |
| `< /dev/null` | send nothing, so `s_client` ends after the handshake |

`curl --cacert` makes the same checks the way a real client does, and refuses to fetch the page if they fail.

```show
title: "What ws1 checks in the handshake"
text: "Step through one TLS 1.3 handshake from ws1, which trusts root.crt, to srv1's service, as openssl s_client -msg printed each message, and the checks ws1 made on the way."
simplifies: "From a run of this lab after Task 3; record headers and the compatibility ChangeCipherSpec are left out. Message sizes are -msg's hex lengths in bytes. Everything after ServerHello is encrypted."
scene:
  type: ladder
  from: "hardening-crypto-tls-certificates after Task 3: openssl s_client -msg on ws1 (lab run)"
  parties: [{ws1: "ws1 (s_client)"}, {srv1: "srv1:8443"}]
simulate:
  - caption: "ws1 says hello: the TLS versions and ciphers it supports, a key share, and the name it wants, srv1.office.test (Server Name Indication)."
    send: [{from: ws1, to: srv1, label: "ClientHello, SNI", pdu: {proto: TLS ClientHello, length: "1553 bytes", server name: srv1.office.test}}]
  - caption: "srv1 picks TLS 1.3 and answers with its own key share. From here on both sides have the keys, and the rest of the handshake is encrypted."
    send: [{from: srv1, to: ws1, label: "ServerHello", pdu: {proto: TLS ServerHello, length: "1210 bytes", version: TLSv1.3}}]
  - caption: "srv1 sends its certificate list: srv1.office.test, issued by Office Issuing CA 1, then the intermediate, issued by Office Root CA. The root itself isn't sent: ws1 must already have it."
    send: [{from: srv1, to: ws1, label: "EncryptedExtensions"}, {from: srv1, to: ws1, label: "Certificate: srv1 + intermediate", pdu: {proto: TLS Certificate, length: "972 bytes", "0": srv1.office.test, "1": Office Issuing CA 1}}]
  - caption: "ws1 builds the path from the leaf to root.crt in its trust file and checks each step, printed root first: depth=2 Office Root CA, depth=1 the intermediate, depth=0 srv1, each verify return:1. The dates and the name srv1.office.test pass too."
    mark: {ws1: {text: "checks ok", tone: ok}}
  - caption: "srv1 signs the handshake with srv1.key (CertificateVerify, 79 bytes), proving it holds the certificate's key, and both sides send Finished. s_client prints Verification: OK, and only now would curl send its request."
    send: [{from: srv1, to: ws1, label: "CertificateVerify, Finished"}, {from: ws1, to: srv1, label: "Finished"}]
    mark: {ws1: {text: "Verification: OK", tone: ok}}
```

**Predict.** If `srv1` sent only `srv1.crt` and not `inter.crt`, could `ws1` still build the path to `root.crt`?

**Task 3.** On `srv1`, install the certificate and the chain next to the key, write a unit for the service, and start it (the unit's sections are explained in `systemd-units-unit-files`):

```bash on:srv1
cd /etc/ssl/office
install -m 644 /srv/drop/srv1.crt /srv/drop/inter.crt .
cat > /etc/systemd/system/office-tls.service <<'EOF'
[Unit]
Description=Office intranet over TLS (openssl s_server, lab only)
After=network.target

[Service]
WorkingDirectory=/srv/www
ExecStart=/usr/bin/openssl s_server -accept 8443 -cert /etc/ssl/office/srv1.crt -key /etc/ssl/office/srv1.key -cert_chain /etc/ssl/office/inter.crt -WWW -quiet
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now office-tls.service
systemctl status office-tls.service --no-pager
```

| Line | What it does |
|---|---|
| `install -m 644 … .` | copies both certificates here, readable by everyone (they are public) |
| `WorkingDirectory=/srv/www` | the folder `-WWW` serves pages from |
| `ExecStart=…` | the server command, with the options above |
| `Restart=on-failure` | systemd starts it again if it crashes |
| `systemctl daemon-reload` | makes systemd read the new unit file |
| `systemctl enable --now` | starts the service now and at every boot |

Then check it from `ws1`:

```bash on:ws1
openssl s_client -connect srv1.office.test:8443 -CAfile /root/ca/root.crt -verify_return_error -brief < /dev/null
curl --cacert /root/ca/root.crt https://srv1.office.test:8443/index.html
```

### What happened

`systemctl status` showed `Active: active (running)`. From `ws1`:

```text
Connecting to 192.168.1.10
CONNECTION ESTABLISHED
Protocol version: TLSv1.3
Ciphersuite: TLS_AES_256_GCM_SHA384
Peer certificate: O=Office, CN=srv1.office.test
Hash used: SHA256
Signature type: ecdsa_secp256r1_sha256
Verification: OK
Negotiated TLS1.3 group: X25519MLKEM768
DONE
Office intranet: served over TLS by srv1
```

Read the `s_client` summary line by line:

| Line | Meaning |
|---|---|
| `Connecting to 192.168.1.10` | `srv1.office.test`, looked up in `/etc/hosts` |
| `Protocol version: TLSv1.3` | the TLS version both sides agreed on |
| `Ciphersuite: TLS_AES_256_GCM_SHA384` | how the page itself is encrypted: Advanced Encryption Standard (AES) with a 256-bit key in Galois/Counter Mode (GCM), with SHA-384 for the handshake's key derivation (RFC 8446 §B.4) |
| `Peer certificate: …` | the leaf `srv1` sent |
| `Hash used`, `Signature type` | how `srv1.key` signed the handshake: the Elliptic Curve Digital Signature Algorithm (ECDSA) on secp256r1, another name for P-256, with SHA-256 |
| `Verification: OK` | the chain, the dates and the name all passed |
| `Negotiated TLS1.3 group: X25519MLKEM768` | the key exchange, separate from the certificate (see the fold below) |

The last line is `curl` printing the page, which it did only after the same checks passed.

<details class="deeper"><summary>Going deeper: the key exchange</summary>

The key exchange, `X25519MLKEM768`, is a hybrid of X25519 and a post-quantum method that OpenSSL 3.5 offers by default (OpenSSL 3.5 release notes). It is negotiated for each connection and has nothing to do with the certificate.

The separation is deliberate, and it protects the past. In older versions of TLS, the client could encrypt the session's secret with the server's certificate key. Anybody who recorded the traffic and got that key later could then read it all. TLS 1.3 removed this method, and every key exchange that uses public keys now gives forward secrecy: a key stolen tomorrow doesn't open what was recorded today ([RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2)). The certificate's key is left with one job, proving who the server is.

</details>

Without `-brief`, `s_client` prints each step of the path it built, from the root down to the leaf:

```text
depth=2 O=Office, CN=Office Root CA
verify return:1
depth=1 O=Office, CN=Office Issuing CA 1
verify return:1
depth=0 O=Office, CN=srv1.office.test
verify return:1
```

`depth` counts up from the leaf, and `verify return:1` means that certificate passed. `s_client` sent `srv1.office.test` as the server name: it uses the `-connect` name unless `-servername` says otherwise. It followed the chain to depth 2, the root, and checked the name.

Without `--cacert`, the same `curl` failed with `SSL certificate problem: unable to get local issuer certificate`. `root.crt` is what made `srv1` trusted. Keep your prediction about the missing intermediate in mind: Part 4 tests it.

Notice that nothing was wrong with the server in that failed run. The same certificate, sent the same way, was good for one client and useless for another. Trust is a decision stored on the client, not a property of the certificate, so "the certificate is valid" always leaves out half the sentence: valid to whom?

```quiz
question: "curl --cacert root.crt works, but plain curl https://srv1.office.test:8443/ fails. Why?"
choices:
  - text: "Plain curl trusts only the system's list of public CAs, which doesn't include the office root"
    correct: true
    why: "--cacert says which CA certificates to trust. To trust the office root system-wide on Debian you add it with update-ca-certificates."
  - text: "Plain curl doesn't send the server's name (Server Name Indication, SNI)"
    why: "curl sends the host name from the URL as SNI either way."
  - text: "Port 8443 needs a special option"
    why: "The port is in the URL; the difference is which CAs curl trusts."
```

## Part 4 — Three ways the check fails

### The idea

When a TLS connection fails, the error says which of the three checks broke. Each points to a different fix:

| Check that broke | Fix |
|---|---|
| the name | fix the certificate, or the name you use |
| the chain | fix the server's `-cert_chain` |
| the dates | issue a new certificate, or fix a clock |

`s_client` prints the reason and its number on its `Verify return code` line. The numbers are OpenSSL's verify error codes, listed in X509_STORE_CTX_get_error(3).

### How

You can cause each failure from `ws1` without breaking `srv1`:

- **A wrong name:** connect to `srv1`, which is in `/etc/hosts` but not in the certificate. `-verify_hostname srv1` asks `s_client` to check that name.
- **A missing intermediate:** check `srv1.crt` alone against the root, with `openssl verify`. That is all a client has when a server forgets `-cert_chain`.
- **An expired certificate:** `-attime` checks at a time you give, in seconds since 1970 (openssl-verification-options(1)). `date -d '+120 days' +%s` is a moment after the server certificate's 90 days.

**Predict.** In the missing-intermediate case, which certificate will the error point at: the leaf (depth 0), the intermediate (depth 1) or the root (depth 2)?

**Task 4.** Run the three cases on `ws1` and note the number on each `Verify return code` or `error N` line. The `curl` line shows how a real client words the first case. Then write the three numbers into `/root/answers/verify-errors`, in this order (wrong name, missing intermediate, expired) and separated by spaces:

```bash on:ws1
cd /root/ca
openssl s_client -connect srv1:8443 -verify_hostname srv1 -CAfile root.crt < /dev/null 2>&1 | grep -E "verify error|Verify return code"
openssl verify -CAfile root.crt srv1.crt
openssl s_client -connect srv1.office.test:8443 -attime "$(date -d '+120 days' +%s)" -CAfile root.crt < /dev/null 2>&1 | grep -E "verify error|Verify return code"
curl --cacert root.crt https://srv1:8443/index.html
echo "N N N" > /root/answers/verify-errors
```

| Part | Meaning |
|---|---|
| `2>&1 \| grep -E "verify error\|Verify return code"` | joins `s_client`'s error output to its normal output, and keeps only the two lines that matter |
| `openssl verify -CAfile root.crt srv1.crt` | checks the leaf with nothing but the root, as a client must when the server sends no intermediate |
| `-attime "$(date -d '+120 days' +%s)"` | checks as if the clock read 120 days from now |
| `echo "N N N"` | replace each `N` with a number you noted |

### What happened

```text
verify error:num=62:hostname mismatch
Verify return code: 62 (hostname mismatch)
O=Office, CN=srv1.office.test
error 20 at 0 depth lookup: unable to get local issuer certificate
error srv1.crt: verification failed
verify error:num=10:certificate has expired
Verify return code: 10 (certificate has expired)
curl: (60) SSL: no alternative certificate subject name matches target hostname 'srv1'
```

Match each block to its case:

- **Wrong name**, the first two lines: `num=62`, `hostname mismatch`. `curl`, on the last line, words the same failure as "no alternative certificate subject name matches", because it found `srv1` nowhere in the Subject Alternative Name.
- **Missing intermediate**, the next three lines: `openssl verify` first prints the subject of the certificate it couldn't check. Then `error 20 at 0 depth`: error 20, `unable to get local issuer certificate`, at depth 0, the leaf. It had no certificate that signed `srv1.crt`, so the path stopped before it began.
- **Expired**, the two lines after: `num=10`, `certificate has expired`. The chain and the name were fine; only the date failed.

An expired certificate isn't broken in any mathematical sense, and that puzzles people. Nothing about the key or the signature changed at that second. The dates mark the period for which the CA promises to keep track of the certificate's status ([RFC 5280 §4.1.2.5](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.1.2.5)). After it, nobody stands behind the statement any more.

The check also leans on the client's own clock, so a machine with a wrong date can refuse a good certificate. That is why the table in this Part lists a clock among the fixes.

So the depth says where in the chain the trouble is, and the answer to the prediction is the leaf. With `-untrusted inter.crt` added, the second command passes again. The intermediate is the missing link, and only the server can add it for every client.

Without `-verify_return_error`, `s_client` reported each error and carried on, which would be dangerous in a real client. `curl` refused outright.

The test client behaves this way on purpose: it continues after errors so that you can see all the problems with a chain ([openssl-s_client(1)](https://docs.openssl.org/3.5/man1/openssl-s_client/)). A tool for diagnosis and a tool for daily use want opposite things here. One should show you everything, and the other should stop before any data is sent.

The card puts the three cases side by side.

```show
title: "Three failures, three different fixes"
text: "Step through Task 4's three cases on ws1: the number OpenSSL gives each one, the check that failed and the fix."
simplifies: "Output printed in this lab's README; each case breaks one thing at a time, where a real failure can combine them and OpenSSL reports the first it finds."
scene: {type: table, from: "hardening-crypto-tls-certificates Task 4 on ws1: s_client, verify, curl (printed in this README)"}
tables:
  "ws1's three checks":
    columns: [case, OpenSSL says, check that failed, fix]
    rows:
      - [wrong name, "…", "…", "…"]
      - [missing intermediate, "…", "…", "…"]
      - [expired, "…", "…", "…"]
simulate:
  - caption: "Wrong name: ws1 connects as srv1. The chain and dates pass, but srv1 is nowhere in the certificate's Subject Alternative Name, only srv1.office.test. curl words it as 'no alternative certificate subject name matches'."
    tables: {"ws1's three checks": {set: [[wrong name, "62: hostname mismatch", the name, "use a name in the cert"]]}}
    mark: {"ws1's three checks": {wrong name: bad}}
  - caption: "Missing intermediate: openssl verify gets srv1.crt and the root only, all a client has when a server forgets -cert_chain. Error 20 at depth 0, the leaf: nothing links srv1.crt to the root."
    tables: {"ws1's three checks": {set: [[missing intermediate, "20: no local issuer cert", the chain, "send it (-cert_chain)"]]}}
    mark: {"ws1's three checks": {wrong name: null, missing intermediate: bad}}
  - caption: "Expired: srv1 sends its real chain, but ws1 checks as if it were 120 days from now (-attime). The 90-day certificate's notAfter has passed, though every signature is still good."
    tables: {"ws1's three checks": {set: [[expired, "10: certificate has expired", the dates, "reissue before notAfter"]]}}
    mark: {"ws1's three checks": {missing intermediate: null, expired: bad}}
  - caption: "Three numbers, 62, 20 and 10, for three different checks. The error says which check broke, so you know where to look before you change anything. With -untrusted inter.crt added, the second check passes again."
    mark: {"ws1's three checks": {expired: null}}
```

```quiz
question: "Users report 'unable to get local issuer certificate' from one server, but browsers that visited other sites signed by the same CA work. What is the likely fault?"
choices:
  - text: "The server doesn't send the intermediate certificate"
    correct: true
    why: "Clients that have never seen the intermediate can't build the path; error 20 at depth 0 is the usual sign."
  - text: "The certificate has expired"
    why: "That is error 10, certificate has expired."
  - text: "The users typed the wrong name"
    why: "That is a hostname mismatch, error 62."
```

## Summary

- A certificate is a signed statement that a public key belongs to a name, for a set period. It is public; the private key never leaves the machine it was made on.
- A client trusts a root because somebody put it in the trust store. It accepts a server when signatures lead from the leaf, through the intermediate, to that root.
- The root signs only the intermediate, so its key can stay offline and a stolen intermediate can be replaced.
- The client checks the chain, the dates and the name, and the server proves it holds the private key by signing the handshake.
- You made the root and the intermediate, and issued srv1 a certificate from a request, so srv1's private key never moved.
- The CA, not the requester, decides the extensions: what a key may do, and which names clients will match.
- The same server passed for a client that trusts the office root and failed for one that doesn't. Trust is a decision stored on the client.
- You caused three failures, and each error number named the check that broke: the name, the chain or the dates.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Certificate | A signed document that ties a public key to a name for a set period | What a certificate says |
| Issuer | The CA that signed the certificate | What a certificate says |
| Subject Alternative Name | The names a client compares with the name it connected to | What a certificate says |
| Root CA | A CA that signs its own certificate and is trusted because it is in the trust store | A chain of trust |
| Intermediate CA | A CA signed by the root that does the daily signing | A chain of trust |
| Trust store | The list of CA certificates a client accepts | A chain of trust |
| Leaf | The server's own certificate, at the bottom of the chain | A chain of trust |
| Certificate signing request | The requester's public key and name, signed with the requester's own key | Part 1 |
| Critical extension | An extension that a client must understand, or reject the certificate | Part 1 |
| Path length | How many further CAs may stand below a CA; zero means none | Part 1 |
| PEM | Certificates and keys written as base64 text | What we chose, and why |
| Depth | A certificate's place in the chain, counted up from the leaf | Part 3 |

## Verify

```console
labctl check hardening-crypto-tls-certificates
```

The **Checks** panel runs the same checks.

## Security lens

- The CA's private key is the crown jewel. Whoever reads `/root/ca/inter.key` can issue a certificate for any office name, and `ws1` would trust it. Keep it mode `600`, and the root's key off the network altogether.
- A key can leak without anybody touching its file.
  - In April 2014 a missing bounds check in OpenSSL, known as Heartbleed, let anyone who connected read up to 64 kilobytes of the server's memory per request ([OpenSSL advisory, 2014](https://openssl-library.org/news/secadv/20140407.txt)). Private keys were among the secrets at risk, so updating the software wasn't enough: owners also had to make new keys and get new certificates ([heartbleed.com](https://heartbleed.com/)).
  - Practice replacing a key before you need to.
- Notice it: `ls -l /root/ca /etc/ssl/office` for key modes. In a monitoring job, `openssl x509 -in srv1.crt -noout -enddate` (or `-checkend 1209600`, true if it is still valid in two weeks) warns before certificates run out.
- A client that skips verification (`curl -k`, `s_client` without `-verify_return_error`) is open to anyone on the path who presents their own certificate. Fix trust with `--cacert` or the system store, never by switching checks off.
- Trust only what you must: adding the office root to the system store (`update-ca-certificates`) makes every program trust everything that CA signs.

## Further consideration

1. The server certificate lives 90 days. What would you need, on `ws1` and on `srv1`, to renew it without anyone remembering to?
2. If `inter.key` leaked, how would `ws1` learn to stop trusting certificates it signed? Look up certificate revocation lists and what `cRLSign` in the CA's `keyUsage` allows.

## Reference

- [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280.html): X.509 certificate fields, `basicConstraints`, `pathLenConstraint`, `keyUsage`, key identifiers, critical extensions (§4.1, §4.2) (Concepts, Part 1)
- [RFC 9525](https://www.rfc-editor.org/rfc/rfc9525.html): checking the server's name against the `dNSName` in the Subject Alternative Name, never the common name (§1.3, §2) (Concepts, Part 2)
- [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446.html): the TLS 1.3 handshake, Certificate and CertificateVerify messages, SNI, and the cipher suites (§B.4) (Part 3)
- [RFC 7468](https://www.rfc-editor.org/rfc/rfc7468.html): the PEM text encoding (Concepts)
- [RFC 6761 §6.2](https://www.rfc-editor.org/rfc/rfc6761.html#section-6.2): `.test`, a name reserved for testing, used for `srv1.office.test` (Scenario)
- [NIST SP 800-57 Part 1 Rev. 5](https://csrc.nist.gov/pubs/sp/800/57/pt1/r5/final), Table 2: P-256 and RSA-3072 at 128 bits of security (Concepts)
- [CA/Browser Forum Baseline Requirements](https://cabforum.org/working-groups/server/baseline-requirements/documents/), §6.1.5: key sizes and curves accepted for public certificates (Concepts)
- [openssl-genpkey(1)](https://docs.openssl.org/3.5/man1/openssl-genpkey/), [openssl-req(1)](https://docs.openssl.org/3.5/man1/openssl-req/) and [x509v3_config(5)](https://docs.openssl.org/3.5/man5/x509v3_config/): keys, requests, `-x509`, `-addext` and the extension file (Parts 1–2)
- [openssl-x509(1)](https://docs.openssl.org/3.5/man1/openssl-x509/): `-req`, `-CA`, `-CAkey`, `-extfile`, `-extensions`, random serial numbers, `-copy_extensions` (Parts 1–2)
- [openssl-verify(1)](https://docs.openssl.org/3.5/man1/openssl-verify/) and [openssl-verification-options(1)](https://docs.openssl.org/3.5/man1/openssl-verification-options/): path building, `-CAfile`, `-untrusted`, `-partial_chain`, `-attime`, `-verify_hostname` (Parts 1, 4)
- [openssl-s_server(1)](https://docs.openssl.org/3.5/man1/openssl-s_server/): `-cert_chain`, `-WWW`, `-accept`, `-quiet` and its note that it is a debugging tool (Part 3)
- [openssl-s_client(1)](https://docs.openssl.org/3.5/man1/openssl-s_client/): `-connect`, `-servername`, `-verify_return_error`, `-brief`, `-showcerts` (Parts 3–4)
- [X509_STORE_CTX_get_error(3)](https://docs.openssl.org/3.5/man3/X509_STORE_CTX_get_error/): the verify error codes and messages (Part 4)
- [curl(1)](https://curl.se/docs/manpage.html): `--cacert` (Part 3)
- [OpenSSL 3.5 release notes](https://openssl-library.org/news/openssl-3.5-notes/): the default TLS key shares X25519MLKEM768 and X25519 (Part 3)
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): `ExecStart`, `WorkingDirectory`, `Restart` (Part 3)
- [Loren Kohnfelder](https://en.wikipedia.org/wiki/Loren_Kohnfelder), Wikipedia, which links the 1978 thesis [Towards a Practical Public-Key Cryptosystem](https://dspace.mit.edu/bitstream/handle/1721.1/15993/07113748-MIT.pdf) (Introduction; the thesis itself could not be checked, so the text claims only what the article says)
- RFC 5280, further sections: [§3.1](https://www.rfc-editor.org/rfc/rfc5280.html#section-3.1) and [§3.2](https://www.rfc-editor.org/rfc/rfc5280.html#section-3.2) the history of the format, [§4.1.2.5](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.1.2.5) what the dates promise, [§4.2](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2) critical extensions, [§4.2.1.6](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2.1.6) verifying alternative names, [§4.2.1.9](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2.1.9) CA rights and path length, [§8](https://www.rfc-editor.org/rfc/rfc5280.html#section-8) a stolen CA key (Introduction, Concepts, Parts 1, 2 and 4)
- RFC 8446, further sections: [§1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2) forward secrecy, [§4.4.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.2) leaving out the root, [§4.4.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.3) proof of the private key (Concepts, Part 3)
- [RFC 7468 §1](https://www.rfc-editor.org/rfc/rfc7468.html#section-1): why certificates are written as text (Concepts)
- [RFC 2986 §3](https://www.rfc-editor.org/rfc/rfc2986.html#section-3), Certification Request Syntax: why a request is signed (Part 1)
- [RFC 6125 §2.3](https://www.rfc-editor.org/rfc/rfc6125.html#section-2.3) and [RFC 9525, Appendix A](https://www.rfc-editor.org/rfc/rfc9525.html#appendix-A): why the common name was dropped, and when (Part 2)
- [CA/Browser Forum Baseline Requirements, web version](https://cabforum.org/working-groups/server/baseline-requirements/requirements/): §6.1.7 what a root key may sign, §6.3.2 the longest allowed lives (Concepts)
- [Ballot SC-081v3](https://cabforum.org/2025/04/11/ballot-sc081v3-introduce-schedule-of-reducing-validity-and-data-reuse-periods/), CA/Browser Forum, 2025: why public certificates get shorter lives (Concepts)
- [Why ninety-day lifetimes for certificates?](https://letsencrypt.org/2015/11/09/why-90-days.html), Let's Encrypt, 2015: the two reasons for 90 days (Concepts)
- [An update on attempted man-in-the-middle attacks](https://security.googleblog.com/2011/08/update-on-attempted-man-in-middle.html), Google Online Security Blog, 2011, and [VASCO's bankruptcy announcement](https://web.archive.org/web/20110923180445/http://www.vasco.com/company/press_room/news_archive/2011/news_vasco_announces_bankruptcy_filing_by_diginotar_bv.aspx), 2011: a broken CA and what followed (Concepts)
- [openssl-ca(1)](https://docs.openssl.org/3.5/man1/openssl-ca/): the warning about copying requested extensions (Part 2)
- [OpenSSL security advisory, April 7, 2014](https://openssl-library.org/news/secadv/20140407.txt) and [The Heartbleed Bug](https://heartbleed.com/): keys read from memory, and how to recover (Security lens)
