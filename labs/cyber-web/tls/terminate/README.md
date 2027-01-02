# TLS at the reverse proxy

## Introduction

**What it is.** Transport Layer Security (TLS) gives two programs a private, tamper-evident channel
over a network anyone can watch, and lets the client check that it is talking to the right server.
Without it, a web shop's customers send their logins and orders in clear text, and anyone on the path
can read them or change a price on its way. HTTP Secure (HTTPS) is the Hypertext Transfer Protocol
(HTTP) inside a TLS session.

**Where it came from.** `websec-primer` tells how HTTP came first and encryption later, with
Netscape's encrypted layer under HTTP at the end of 1994. TLS began as the Secure Sockets Layer (SSL), a Netscape protocol. Version 3.0, by Alan Freier and Philip Karlton of Netscape and the independent consultant Paul Kocher, dates from November 1996 ([Request for Comments (RFC) 6101](https://www.rfc-editor.org/rfc/rfc6101.html)). The Internet Engineering Task Force (IETF) then took the protocol over, and Tim Dierks and Christopher Allen of Certicom edited TLS 1.0 in January 1999. It says of itself that the differences from SSL 3.0 "are not dramatic", though big enough that the two don't interoperate ([RFC 2246 §1](https://www.rfc-editor.org/rfc/rfc2246.html#section-1)).

**Where this lab fits.** This is the first lab of the `tls` series, in front of the Open Worldwide
Application Security Project (OWASP) Juice Shop. You give the shop's reverse proxy a certificate, turn
on HTTPS, send plain HTTP visitors to HTTPS for good, and decide what protects the leg behind the
proxy. `websec-tls-policy` then limits the protocol versions and cipher suites, `websec-tls-acme` lets
the certificate renew itself, and `websec-tls-headers` sends the browser's security headers.

## Before you start

- `hostnet-firewall-reverse-proxy`: nginx as a reverse proxy, how `proxy_pass` hands a request to the application, and what the `X-Forwarded-For` header is for. waf starts as that lab ended.
- `hardening-crypto-tls-certificates`: what a certificate says, the chain from root to intermediate to server, and the three checks a client makes. This lab recaps them in a few lines and builds on them.

## Scenario

The shop sells to customers on the internet side, and so far it does so over plain Hypertext Transfer Protocol (HTTP): anyone on the path can read a customer's login, or change a price on its way.

`waf` is the shop's front door, an nginx reverse proxy at `shop.pyite.lab`, and `shop` behind it runs the shop's application. In this lab you get waf a certificate from the lab's certificate authority (CA), turn on HTTP Secure (HTTPS) there, send plain HTTP visitors to HTTPS for good, and then decide what protects the leg from waf to the application, which only speaks plain HTTP.

| Node | Interface | Address | Role |
|---|---|---|---|
| `client` | eth1 | `192.168.1.10/24` | a customer's computer; curl and `openssl s_client` stand in for a browser |
| `auditor` | eth1 | `192.168.2.10/24` | an outside assessor with testssl.sh (used in the next lab) |
| `ca` | eth1 | `192.168.3.10/24` | the lab CA, `ca.pyite.lab`, run by step-ca |
| `fw1` | eth1–eth4 | `192.168.1.1`, `.2.1`, `.3.1`, `192.168.10.1` | the edge firewall: only ports 80 and 443 reach waf, and only 443 reaches ca |
| `waf` | eth1 / eth2 | `192.168.10.10/24` / `192.168.20.1/24` | the reverse proxy; `shop.pyite.lab` is its address |
| `shop` | eth1 | `192.168.20.10/24` | Juice Shop 20.5, the shop's application, plain HTTP on port 3000 |

**What's real here.** nginx 1.30.9, OpenSSL 3.5.10, step-ca 0.30.2 and curl are the real tools, so every handshake and error is genuine. Some things are set up for the lab:

- The lab has no Domain Name System (DNS) server. Every node finds `shop.pyite.lab` and `ca.pyite.lab` in its `/etc/hosts` (`cyber-dns-email` teaches DNS).
- `ca` makes a new root and intermediate at every lab start. A start-up script put the root's certificate into each node's trust store, as an administrator would after checking its fingerprint (Task 1 has you check it), or as a browser ships with public roots.
- `shop` runs Juice Shop, from the Open Worldwide Application Security Project (OWASP): an open-source web shop that is insecure on purpose, for training. These labs only put Transport Layer Security (TLS) in front of it; its own flaws are for you to study on your own, as the module's first reading says. `jim@juice-sh.op` is one of its built-in test customers, and `shop-login` on client logs in as him and prints the session token the shop returns.

## Concepts for this lab

### TLS in one paragraph

**The gist:** TLS gives two programs a private, tamper-evident channel over a network anyone can watch, and lets the client check it is talking to the right server. In TLS 1.3 (Request for Comments (RFC) 8446 §2) the client opens with a ClientHello: the versions and cipher suites it supports, a key share, and the server name it wants.

The server answers with a ServerHello, its own key share, and then, already encrypted, its certificate and a signature proving it holds the certificate's key. Both sides derive the same keys from the two key shares; nobody watching can.

The name the client wants travels in the Server Name Indication (SNI) extension of the ClientHello (RFC 6066 §3). It is not encrypted, so a firewall or a capture can read it. That is how one address can host many names, and how waf picks the certificate for `shop.pyite.lab`.

TLS grew out of an older Netscape protocol, the Secure Sockets Layer (SSL), a name you still meet in tools and settings. The Introduction tells that story.

**Why the name is visible.** Early TLS had no way for a client to say which server it wanted. With one certificate per address that was fine; with many sites behind one address, the server had to choose a certificate before it knew which site was meant. SNI was added to solve that ([RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3)).

It has to come first, before any keys exist, so it goes in the clear. TLS 1.3 encrypts everything after the ServerHello, certificate included ([RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2)), which leaves the name as perhaps the most sensitive thing still readable. Encrypted Client Hello, published in March 2026, is the answer to that ([RFC 9849 §1](https://www.rfc-editor.org/rfc/rfc9849.html#section-1)); this lab doesn't use it.

**A note on numbers.** RFC 9846 replaced RFC 8446 as the TLS 1.3 specification in July 2026. It is a minor, backward-compatible update of the same protocol version ([RFC 9846 §1.2](https://www.rfc-editor.org/rfc/rfc9846.html#section-1.2)), and this lab keeps the section numbers of RFC 8446.

### What the client checks (recap)

From `hardening-crypto-tls-certificates`: the client builds a chain from the server's certificate up to a root in its trust store, checks every signature and every date, and checks that the name it asked for is in the certificate's Subject Alternative Name. Here the chain is the lab's:

```mermaid
flowchart TD
  R["PYITE Lab Root CA (in every trust store)"] --> I["PYITE Lab Intermediate CA (on ca)"]
  I --> S["shop.pyite.lab (on waf)"]
```

### Terminating TLS at a reverse proxy

**Terminating** TLS means the proxy is the TLS server: it holds the certificate and key, decrypts the request, reads it as HTTP, and makes its own new connection to the backend. The customer's TLS session ends at waf. What happens on the second leg, plain HTTP or a new TLS session, is a separate choice (Part 3).

```mermaid
sequenceDiagram
  participant C as client
  participant W as waf
  participant S as shop
  C->>W: TLS: ClientHello (SNI shop.pyite.lab)
  W->>C: ServerHello, certificate, Finished
  C->>W: GET / (encrypted)
  W->>S: GET / (a new connection, plain HTTP to port 3000: Part 3)
  S->>W: 200 OK
  W->>C: 200 OK (encrypted)
```

A proxy that terminates TLS can do what a proxy is for: route by path, add headers, and in the waf series, inspect requests with a web application firewall. One that only passed the encrypted bytes through could do none of that.

The price is trust. The proxy sees every password and every page in clear text, and holds the key that proves the shop's identity. TLS protects the path between two programs, and terminating at waf makes waf one of the two. Everything behind it needs an answer of its own, which is what Part 3 is about.

## Part 1 — A certificate for the front door

### The idea

waf needs a certificate that names `shop.pyite.lab`, signed by a CA the customers trust. The lab CA, step-ca, decides who may ask for what through **provisioners**: each is one way of proving you may have a certificate. The `ops` provisioner is the simplest kind: whoever knows its password may get a certificate for any name (step-ca calls the type `JWK`). The server team's copy of that password is in `/etc/pyite/ops.pass` on waf, a lab test credential.

### How

`step ca certificate` does three things in one command (step-ca documentation, "Provisioners"):

1. It fetches the provisioner's key from the CA, decrypts it with the password, and signs a short-lived token saying "issue a certificate for `shop.pyite.lab`".
2. It makes a new key pair on waf. The private key never leaves waf.
3. It sends the token and a signing request carrying the public key to the CA, which checks the token and signs.

| Argument | Meaning |
|---|---|
| `shop.pyite.lab` | the name: the certificate's subject and its Subject Alternative Name |
| `/etc/nginx/tls/shop.crt`, `…/shop.key` | where to write the certificate (with the intermediate after it) and the private key |
| `--ca-url https://ca.pyite.lab` | the CA to ask |
| `--root /etc/pyite/root.crt` | the root to check the CA's own TLS certificate against |
| `--provisioner ops` and `--provisioner-password-file` | which provisioner, and its password |
| `--not-after 2160h` | the certificate's lifetime: 90 days, the most `ops` allows |

```show
title: waf asks the lab CA for a certificate
text: Step through one issuance by the ops provisioner.
simplifies: The CA's own TLS handshake and its log are left out; every message crosses fw1, which only forwards it.
simulate:
  - caption: step on waf asks ca for the ops provisioner's encrypted key, and decrypts it with the password in /etc/pyite/ops.pass.
    send:
      - {path: [waf, fw1, ca], label: "GET provisioner key", color: "#1c7ed6"}
  - caption: step makes a new key pair on waf, signs a one-time token with the provisioner's key, and sends the token with a signing request for shop.pyite.lab.
    send:
      - {path: [waf, fw1, ca], label: "POST /sign: token + request", color: "#e8590c"}
  - caption: ca checks the token's signature and the name in it, signs a certificate valid for 90 days, and sends it back with the intermediate.
    send:
      - {path: [ca, fw1, waf], label: "201: certificate + intermediate", color: "#2b8a3e"}
    ports: {waf:eth1: {text: "shop.crt", tone: ok}}
```

```show
title: The issuance in step-ca's log
text: "Task 1's step ca certificate, as step-ca logged it in our run: three reads, then one signing request."
simplifies: "Method, path and status from each log line; the CA's TLS, fw1 (which only forwards) and the long IDs are cut."
scene:
  type: ladder
  parties: [{step: step on waf}, {ca: step-ca on ca}]
  from: "throwaway run of websec-tls-terminate, Task 1: /var/log/step-ca.log, Smallstep 0.25.2"
simulate:
  - caption: "step asks which provisioners the CA has, and finds ops, of type JWK."
    send:
      - {from: step, to: ca, label: "GET /provisioners?limit=100"}
      - {from: ca, to: step, label: "200", at: 0.8}
  - caption: "It fetches the ops provisioner's encrypted key, and decrypts it on waf with the password in /etc/pyite/ops.pass."
    send:
      - {from: step, to: ca, label: "GET /provisioners/AI8s…/encrypted-key"}
      - {from: ca, to: step, label: "200", at: 0.8}
    mark: {step: key decrypted}
  - caption: "It fetches the root certificate, named in the path by its SHA-256 fingerprint."
    send:
      - {from: step, to: ca, label: "GET /root/895f8f8e…"}
      - {from: ca, to: step, label: "200", at: 0.8}
  - caption: "step makes a new key pair on waf and sends a one-time token with a signing request. 201: ca signed shop.pyite.lab, and the log names provisioner ops and the serial."
    send:
      - {from: step, to: ca, label: "POST /sign: token + request", pdu: {proto: step-ca /sign, provisioner: ops, status: "201", serial: "3193091547…"}}
      - {from: ca, to: step, label: "201: certificate + intermediate", at: 0.8}
    mark: {step: {text: shop.crt, tone: ok}, ca: {text: "provisioner=ops", tone: info}}
```

**Task 1.** First check the root you trust: run the same fingerprint on both nodes and compare.

```bash on:ca
step certificate fingerprint /root/.step/certs/root_ca.crt
```

```bash on:waf
step certificate fingerprint /etc/pyite/root.crt
```

The two lines are the same 64 hexadecimal digits, the SHA-256 hash of the root certificate (`a019699a…6614` in our run; yours differ, as the CA is new at every start). Now get the certificate:

```bash on:waf
step ca certificate shop.pyite.lab /etc/nginx/tls/shop.crt /etc/nginx/tls/shop.key \
  --ca-url https://ca.pyite.lab --root /etc/pyite/root.crt \
  --provisioner ops --provisioner-password-file /etc/pyite/ops.pass --not-after 2160h
step certificate inspect --bundle --short /etc/nginx/tls/shop.crt
```

```text
X.509v3 TLS Certificate (ECDSA P-256) [Serial: 2215...5988]
  Subject:     shop.pyite.lab
  Issuer:      PYITE Lab Intermediate CA
  Provisioner: ops [ID: rGu7...aun0]
  Valid from:  2026-12-18T13:19:14Z
          to:  2027-03-18T13:20:14Z
X.509v3 Intermediate CA Certificate (ECDSA P-256) [Serial: 1681...7609]
  Subject:     PYITE Lab Intermediate CA
  Issuer:      PYITE Lab Root CA
  Valid from:  2026-12-18T13:19:49Z
          to:  2036-12-15T13:19:49Z
```

### What happened

The file holds two certificates, the leaf and the intermediate that signed it, so nginx will send both and a client needs only the root. The key is an Elliptic Curve Digital Signature Algorithm (ECDSA) key on the curve P-256, step's default.

`Provisioner: ops` is step-ca's own extension, recording which provisioner approved the certificate: useful when you must find every certificate a leaked password could have issued.

The lifetime is 90 days and one minute: step-ca set `Valid from` one minute before it signed, so a client whose clock runs slightly behind doesn't reject a brand-new certificate.

Check the name: `step certificate verify /etc/nginx/tls/shop.crt --roots /etc/pyite/root.crt --host www.pyite.lab` fails with `certificate is valid for shop.pyite.lab, not www.pyite.lab`.

```quiz
question: "A colleague asks for a copy of shop.key \"to set up a test server\". What is the right answer?"
choices:
  - text: "No: get the test server its own certificate from the CA"
    correct: true
    why: "Whoever holds the key can be shop.pyite.lab to anyone who trusts the root. Certificates are cheap; a key should live on one machine."
  - text: "Yes, the key is useless without the certificate"
    why: "The certificate is public: waf sends it to every visitor. The key is the only secret."
  - text: "Yes, if the test server uses a different name"
    why: "The key and certificate together still prove shop.pyite.lab, whatever name the test server has."
```

## Part 2 — HTTPS, the redirect and HSTS

### The idea

Turning on HTTPS is half the job. Customers type `shop.pyite.lab`, and their browser tries plain HTTP first. So port 80 stays open, but only to say "go to HTTPS": a **301 Moved Permanently** with the HTTPS address in `Location`.

The redirect has a gap. The first plain request crosses the network unprotected, and an attacker on the path can answer it instead of waf and never send the customer to HTTPS.

HTTP Strict Transport Security (HSTS) closes that gap from the second visit on. It is one response header, sent over HTTPS only (RFC 6797 §7.2), that tells the browser: "for the next `max-age` seconds, use HTTPS for this name, never plain HTTP, and if the certificate is wrong, don't let the user click through" (§6.1.1, §8.4, §12.1). Mozilla's guidelines ask for at least two years, 63072000 seconds.

The attack is called SSL stripping ([RFC 7457 §2.1](https://www.rfc-editor.org/rfc/rfc7457.html#section-2.1)). It breaks no cryptography. The attacker keeps the customer on plain HTTP and lets them believe that is how the site works, and nothing in TLS can object, because TLS never starts.

HSTS lets a site declare that it must be reached securely, and treats any failure as final. An earlier proposal carried that declaration in a cookie. HSTS uses a header instead, because a cookie can be changed while the browser stores it ([RFC 6797 Appendix A](https://www.rfc-editor.org/rfc/rfc6797.html#appendix-A)).

Why take the "continue anyway" button away from the user? Because the site knows something the user doesn't: that its certificate is always meant to be valid. The RFC calls clicking through such a warning a recipe for a man-in-the-middle attack ([RFC 6797 §12.1](https://www.rfc-editor.org/rfc/rfc6797.html#section-12.1)). The cost lands on you. When your own certificate expires, your customers can't click past it either.

<details class="deeper"><summary>Going deeper: who named SSL stripping, and where HSTS came from</summary>

Moxie Marlinspike was the first to present the SSL stripping attack ([RFC 7457 §2.1](https://www.rfc-editor.org/rfc/rfc7457.html#section-2.1)).

HSTS, the answer to it, grew out of a proposal called ForceHTTPS, by Collin Jackson and Adam Barth: let a site declare that it must be reached securely, and treat any failure as final. The standard, by Jeff Hodges of PayPal with Jackson and Barth, was published in November 2012 and refines that idea ([RFC 6797 §1](https://www.rfc-editor.org/rfc/rfc6797.html#section-1)).

</details>

```show
title: The first visit and every visit after
text: "Two answers from waf after Task 2, from client: the plain-HTTP one and the HTTPS one."
simplifies: "Headers only (curl -I), trimmed to the ones that matter; the Date, the size and Juice Shop's own headers are cut."
scene: {type: terminal, host: "client", prompt: "#", from: "throwaway run of websec-tls-terminate after Task 2, curl 8.14.1"}
simulate:
  - caption: "The plain request gets only a 301 to the same path over HTTPS. No \"use only HTTPS\" header (HSTS) here: a browser ignores it over plain HTTP, since anyone on the path could add or remove it."
    run:
      cmd: curl -sS -I http://shop.pyite.lab/rest/products/search?q=apple
      out: |
        HTTP/1.1 301 Moved Permanently
        Server: nginx
        Location: https://shop.pyite.lab/rest/products/search?q=apple
      hl: {"301 Moved Permanently": warn, "Location: https://shop.pyite.lab/rest/products/search?q=apple": info}
  - caption: "Over HTTPS the answer carries the \"use only HTTPS\" header, Strict-Transport-Security. For the next 63072000 seconds, two years, the browser rewrites http:// for this name before it sends anything. The very first visit stays exposed, until the browser has seen this header once."
    run:
      cmd: curl -sS -I https://shop.pyite.lab/rest/products/search?q=apple
      out: |
        HTTP/1.1 200 OK
        Server: nginx
        Content-Type: application/json; charset=utf-8
        X-Content-Type-Options: nosniff
        Strict-Transport-Security: max-age=63072000
      hl: {"Strict-Transport-Security: max-age=63072000": ok}
```

### How

The site gets a second `server` block, listening on 443 with `ssl`. Each new line:

| Directive | Meaning |
|---|---|
| `return 301 https://shop.pyite.lab$request_uri;` | the whole port-80 site: the same path and query, over HTTPS |
| `listen 443 ssl;` | TLS on port 443 |
| `ssl_certificate`, `ssl_certificate_key` | the files from Task 1 |
| `include /etc/nginx/tls-policy.conf;` | the shop's shared TLS settings file (the next lab reviews it) |
| `add_header Strict-Transport-Security "max-age=63072000" always;` | HSTS; `always` adds it to error answers too |

**Predict.** After this task, which header will `curl -I http://shop.pyite.lab/` show, and will it include Strict-Transport-Security?

**Task 2.** Write the site again with HTTPS, the redirect and HSTS, then test and reload nginx:

```bash on:waf
cat > /etc/nginx/http.d/shop.conf <<'EOF'
server {
    listen 80;
    server_name shop.pyite.lab;
    return 301 https://shop.pyite.lab$request_uri;
}
server {
    listen 443 ssl;
    server_name shop.pyite.lab;
    ssl_certificate     /etc/nginx/tls/shop.crt;
    ssl_certificate_key /etc/nginx/tls/shop.key;
    include /etc/nginx/tls-policy.conf;
    add_header Strict-Transport-Security "max-age=63072000" always;
    location / {
        proxy_pass http://shop:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
EOF
nginx -t && nginx -s reload
```

```show
title: The ClientHello names the shop in clear text
text: Run "The TLS handshake from client, briefly" from Tests while this card is live. The first packet of the handshake carries the name; everything after the ServerHello is encrypted.
live:
  link: waf:eth1
  filter: HTTP
  match: Client Hello|Server Hello
```

Check from client:

```bash on:client
curl -sS -I http://shop.pyite.lab/rest/products/search?q=apple
timeout 5 openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -verify_return_error -brief </dev/null
```

`-servername` sets the SNI, `-verify_return_error` makes a failed check end the handshake instead of only printing a warning, and `-brief` prints a summary:

```text
HTTP/1.1 301 Moved Permanently
Location: https://shop.pyite.lab/rest/products/search?q=apple

CONNECTION ESTABLISHED
Protocol version: TLSv1.3
Ciphersuite: TLS_AES_256_GCM_SHA384
Peer certificate: CN=shop.pyite.lab
Verification: OK
Server Temp Key: X25519, 253 bits
```

### What happened

The redirect has no HSTS header, and it mustn't: a browser ignores HSTS received over plain HTTP (RFC 6797 §8.1), since anyone on the path could have added or removed it. Run **The shop over HTTPS, from client** and the header is there.

`Verification: OK` is the three checks of the recap passing. `Server Temp Key: X25519` is the key share both sides used for this session only, the ephemeral key exchange that the next lab explains. In the capture, the Client Hello shows `SNI=shop.pyite.lab` and the next packet is the Server Hello; after it, tshark sees only Application Data.

```quiz
question: "A customer's first ever visit is to http://shop.pyite.lab. Which attack does HSTS NOT stop on that visit?"
choices:
  - text: "An attacker on the path answering the plain request and keeping the customer on HTTP"
    correct: true
    why: "The browser has never seen the header, so it sends the first request in clear. HSTS starts protecting at the first HTTPS answer (preload lists aside)."
  - text: "An attacker presenting a self-signed certificate after the redirect"
    why: "That fails the certificate check on any HTTPS visit, HSTS or not; HSTS also removes the click-through."
  - text: "An attacker reading the basket after the redirect"
    why: "After the redirect the session is TLS; the attacker can't read it."
```

## Part 3 — The leg behind the proxy

### The idea

Since Task 2 the customer's session ends at waf, and waf fetches every page from Juice Shop over plain HTTP. Anyone who can capture on the waf–shop link (a compromised server on that network, a mirror port, a cloud neighbor) reads every login and every session token.

The usual answer is to re-encrypt: waf opens a second TLS session to the backend and checks its certificate. That needs a TLS server at the backend, and Juice Shop has none: it serves HTTP only, on port 3000 (`curl https://shop:3000/` from waf ends with `wrong version number`, because a plain HTTP answer came back).

Many applications are like that. They are then given TLS by something beside them: a small proxy on the same machine, or a service mesh's sidecar. Without one, what protects the leg is the network: a link that only the proxy uses, and a backend that refuses everyone else.

Two more things need the proxy's help. The application can't see that the customer used HTTPS, because its connection comes from waf; `X-Forwarded-Proto` tells it, and Juice Shop trusts that header from the proxy (`trust proxy` in its `server.ts`). And a cookie the application sets is sent over plain HTTP too unless it carries the `Secure` attribute (RFC 6265 §4.1.2.5). Juice Shop sets its `token` cookie without it.

Both are side effects of terminating TLS. A proxy replaces the customer's connection with its own, so the application loses the customer's address and scheme without anyone intending it. Proxies pass those facts along in unofficial headers whose names start with X-Forwarded; a standard header, Forwarded, exists to replace them ([RFC 7239 §1](https://www.rfc-editor.org/rfc/rfc7239.html#section-1)).

Any such header can be altered by every node on the way, the client included ([RFC 7239 §8.1](https://www.rfc-editor.org/rfc/rfc7239.html#section-8.1)), so it is worth believing only when it comes from a proxy you run and nobody else can connect.

<details class="deeper"><summary>Going deeper: the forwarded headers</summary>

Proxies used the unofficial X-Forwarded headers first. In 2014 Andreas Petersson and Martin Nilsson of Opera Software standardized one header, Forwarded, to replace them ([RFC 7239 §1](https://www.rfc-editor.org/rfc/rfc7239.html#section-1)).

</details>

The cookie needs its own mark because cookies don't belong to a scheme: a cookie set over HTTPS is by default sent over plain HTTP to the same host too. An attacker on the path only has to cause one plain request, even if the shop doesn't listen for plain HTTP at all, to collect it. RFC 6265 says that without Secure, the protection of the encrypted channel is "largely moot" ([RFC 6265 §8.3](https://www.rfc-editor.org/rfc/rfc6265.html#section-8.3)).

```show
title: Juice Shop's token crosses the inner leg in clear
text: Run shop-login on client while this card is live, then fetch something with the token. Each request on waf–shop is readable HTTP on port 3000.
live:
  link: waf:eth2
  filter: tcp port 3000
  match: GET|POST|HTTP/1
```

### How

On waf:

| Directive | Meaning |
|---|---|
| `proxy_set_header X-Forwarded-Proto $scheme;` | tell the shop the customer's scheme, here `https` |
| `proxy_cookie_flags token secure;` | add `Secure` to every `token` cookie in the shop's `Set-Cookie` answers (nginx 1.19.3 and later) |

The `proxy_` lines move to the `server` block, so every `location` inherits them. On shop, a firewall rule in nftables: connections to port 3000 that arrive on eth1 from any address but waf's inner one, `192.168.20.1`, get a Transmission Control Protocol (TCP) reset.

```show
title: What protects the inner leg after Task 3
text: Simulated. A request through waf, and one from another machine.
simplifies: The customer's TLS session to waf is one arrow; the other machine is shown as a request from waf's outer address, which is how the check tests it.
simulate:
  - caption: client's request reaches waf encrypted; waf decrypts it and passes it to Juice Shop as plain HTTP, now with X-Forwarded-Proto https.
    send:
      - {path: [client, fw1, waf], label: "TLS: POST /profile", color: "#2b8a3e"}
      - {path: [waf, shop], label: "HTTP :3000", color: "#e8590c", pdu: {proto: HTTP, X-Fwd-Proto: https}}
  - caption: Juice Shop answers with Set-Cookie token=…; Path=/. waf adds Secure on the way out.
    send:
      - {path: [shop, waf], label: "Set-Cookie token", color: "#e8590c"}
      - {path: [waf, fw1, client], label: "token…; Secure", color: "#2b8a3e"}
  - caption: A connection to port 3000 from any other address gets a TCP reset from the shop's own firewall.
    send:
      - {path: [waf, shop], label: "from 192.168.10.10", color: "#c92a2a", drop: "reset"}
    ports: {shop:eth1: {text: "3000: waf only", tone: ok}}
```

**Predict.** Before the task, Juice Shop sends a new token in `Set-Cookie` when you change your username. Will that line say `Secure`?

**Task 3.** On waf, send `X-Forwarded-Proto` and mark the token cookie `Secure`:

```bash on:waf
cat > /etc/nginx/http.d/shop.conf <<'EOF'
server {
    listen 80;
    server_name shop.pyite.lab;
    return 301 https://shop.pyite.lab$request_uri;
}
server {
    listen 443 ssl;
    server_name shop.pyite.lab;
    ssl_certificate     /etc/nginx/tls/shop.crt;
    ssl_certificate_key /etc/nginx/tls/shop.key;
    include /etc/nginx/tls-policy.conf;
    add_header Strict-Transport-Security "max-age=63072000" always;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_cookie_flags token secure;
    location / {
        proxy_pass http://shop:3000;
    }
}
EOF
nginx -t && nginx -s reload
```

On shop, let only waf reach port 3000. `nft -f -` reads the rules from the lines that follow; the first two lines empty the table if it already exists:

```bash on:shop
nft -f - <<'EOF'
table inet shop
delete table inet shop
table inet shop {
    chain input {
        type filter hook input priority filter; policy accept;
        iifname "eth1" tcp dport 3000 ip saddr != 192.168.20.1 reject with tcp reset
    }
}
EOF
```

Test from client. A login returns a token in its JavaScript Object Notation (JSON) answer, and changing the username on Juice Shop's profile page makes it send a new token in `Set-Cookie`. `sed` hides the 712-character token:

```bash on:client
T=$(shop-login)
curl -sS -o /dev/null -D - https://shop.pyite.lab/profile -H "Cookie: token=$T" --data-urlencode username=jim | grep -i set-cookie | sed 's/token=[^;]*/token=.../'
```

Before the task the line was `Set-Cookie: token=...; Path=/`; now it is `Set-Cookie: token=...; Path=/; Secure`. On waf, `curl --interface 192.168.10.10 http://shop:3000/` now fails at once (`Could not connect to server`), while `curl http://shop:3000/` still gets 200.

### What happened

The capture card showed what the inner leg carries: `POST /rest/user/login` with jim's password in its body, then `GET /rest/basket/2` with `Authorization: Bearer eyJ0eX…`, his token, all readable. Task 3 didn't change that; it narrowed who can be on that link to read or to connect. That is weaker than TLS, and the Security lens says what it rests on.

`proxy_cookie_flags` fixed the cookies the server sets, but Juice Shop also sets `token` from its own JavaScript in the browser (its `main.js` calls `.put('token', …, {expires})`, found in the image). A proxy never sees that cookie: only the application can mark it `Secure`. What protects it here is HSTS from Part 2. A browser that holds the shop's HSTS entry never sends a request for `shop.pyite.lab` over plain HTTP, so the cookie never travels in clear.

```quiz
question: "Why can't waf add Secure to the token cookie that Juice Shop's own page script sets?"
choices:
  - text: "The script sets it in the browser; no Set-Cookie header ever passes through waf"
    correct: true
    why: "proxy_cookie_flags edits Set-Cookie headers in the backend's answers. A cookie written by JavaScript never appears in one."
  - text: "nginx can only change cookies it set itself"
    why: "proxy_cookie_flags changes the backend's cookies, by name or by regular expression."
  - text: "Secure is ignored on cookies set by scripts"
    why: "A script can set Secure too (document.cookie accepts it); Juice Shop's just doesn't."
```

## Security lens

- **The key is the identity.** Anyone with `/etc/nginx/tls/shop.key` is `shop.pyite.lab`. Keep it mode `600`, out of backups that leave the machine, and replace it when someone who had root leaves. `ls -l /etc/nginx/tls` shows the mode.
- **A provisioner password is a CA's front door.** With `ops.pass` anyone could get a certificate for any name. step-ca's log on ca (`grep path=/sign /var/log/step-ca.log`) lists every certificate it signed, with subject, provisioner and the caller's address. Watch it; the lab on automatic certificates replaces the password with proof of control.
- **A plain inner leg rests on the network.** Juice Shop's logins and tokens cross waf–shop readable. That is only as safe as that link: one cable, only waf and shop on it, and shop's rule (`nft list table inet shop`). Anyone who gets onto it, or into waf, reads everything. Where the backend can't do TLS, give it a TLS proxy beside it with its own certificate, and have waf check that certificate (`proxy_ssl_verify on`, which nginx leaves off by default).
- **Trust forwarded headers from the proxy only.** Juice Shop believes `X-Forwarded-Proto` and `X-Forwarded-For` (`trust proxy`). If clients could reach port 3000 directly they could send those headers themselves; fw1 and shop's rule now stop that.
- **A proxy fixes only the cookies it sees.** `proxy_cookie_flags` reaches `Set-Cookie` headers. Cookies set by page scripts need the application's own fix, and HSTS in the meantime.

## Summary

- You got a certificate for the shop's name from the lab CA with a provisioner password, and put it on the reverse proxy. The private key never left the machine.
- Terminating TLS makes the proxy one of the two ends: it reads every request in clear text and holds the key that proves the shop's identity.
- The client names the site it wants in clear text in its first message. That is how one address can serve many names.
- Port 80 stays open only to redirect. HSTS closes the gap the redirect leaves, but only after the browser's first HTTPS answer.
- HSTS works only over HTTPS and removes the click-through, so an expired certificate locks out your own customers too.
- The leg behind the proxy is plain HTTP. What protects it here is the network: one link, and a firewall rule on the shop that admits only the proxy.
- The application learns the customer's scheme from a forwarded header, which is worth believing only from a proxy you run.
- You marked the session cookie Secure at the proxy. A proxy can change only the cookies that pass through it, not one set by a script in the page.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Terminating TLS | Ending the customer's TLS session at the proxy, which then opens its own connection to the application | Concepts for this lab |
| Server Name Indication | The extension in the client's first message that names the server it wants | Concepts for this lab |
| Provisioner | One way of proving to the lab CA that you may have a certificate | Part 1 — A certificate for the front door |
| Leaf certificate | The server's own certificate, signed by the intermediate | Part 1 — A certificate for the front door |
| SSL stripping | An attacker on the path keeps the customer on plain HTTP so that TLS never starts | Part 2 — HTTPS, the redirect and HSTS |
| HSTS | A response header that makes the browser use only HTTPS for a name, for a set time | Part 2 — HTTPS, the redirect and HSTS |
| Backend leg | The connection from the proxy to the application | Part 3 — The leg behind the proxy |
| Secure attribute | The mark that keeps a cookie from being sent over plain HTTP | Part 3 — The leg behind the proxy |
| Forwarded header | A header in which the proxy tells the application about the customer's connection | Part 3 — The leg behind the proxy |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check websec-tls-terminate
```

## Further consideration

1. To re-encrypt the inner leg you would run a TLS proxy beside Juice Shop on the shop node. Where would its certificate come from, who renews it, and what should waf check about it?
2. `max-age=63072000` without `includeSubDomains` protects `shop.pyite.lab` only. What could an attacker do with a plain-HTTP `www.pyite.lab`, and what must be true before you add `includeSubDomains`?

## Reference

- [RFC 8446 §2](https://www.rfc-editor.org/rfc/rfc8446.html#section-2): the TLS 1.3 handshake (Concepts)
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): Server Name Indication (Concepts, Part 2)
- [RFC 6797](https://www.rfc-editor.org/rfc/rfc6797.html): HSTS: §6.1.1 max-age, §7.2 the redirect and no header over HTTP, §8.1, §8.4 and §12.1 the browser's behavior, §14.6 the first-visit gap (Part 2)
- [RFC 6265 §4.1.2.5](https://www.rfc-editor.org/rfc/rfc6265.html#section-4.1.2.5): the cookie's Secure attribute (Part 3)
- [Mozilla, Server Side TLS](https://wiki.mozilla.org/Security/Server_Side_TLS) and [guidelines 6.0](https://ssl-config.mozilla.org/guidelines/latest.json): `hsts_min_age` 63072000 (Part 2)
- [nginx ngx_http_ssl_module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html): `listen … ssl`, `ssl_certificate` (Part 2)
- [nginx ngx_http_proxy_module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html): `proxy_cookie_flags` (since 1.19.3), `proxy_set_header`, `proxy_ssl_verify` (default off) (Part 3, Security lens)
- [OWASP Juice Shop v20.5.0 source](https://github.com/juice-shop/juice-shop/tree/v20.5.0): `server.ts` (`app.enable('trust proxy')`), `config/default.yml` (`server.port: 3000`), `routes/updateUserProfile.ts` and `lib/insecurity.ts` (`res.cookie('token', …)` without Secure), `data/static/users.yml` (the test customer jim) (Scenario, Part 3)
- [nftables wiki, Simple rule management](https://wiki.nftables.org/wiki-nftables/index.php/Simple_rule_management) and [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): tables, chains, `reject with tcp reset` (Part 3)
- [nginx ngx_http_headers_module](https://nginx.org/en/docs/http/ngx_http_headers_module.html): `add_header … always` (Part 2)
- [MDN, X-Forwarded-Proto](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Forwarded-Proto): the de facto header and its standard form, `Forwarded` ([RFC 7239](https://www.rfc-editor.org/rfc/rfc7239.html)) (Part 3)
- [step-ca provisioners](https://smallstep.com/docs/step-ca/provisioners/): the JWK provisioner and one-time tokens (Part 1)
- [step ca certificate](https://smallstep.com/docs/step-cli/reference/ca/certificate/): its arguments (Part 1)
- [MDN: Evolution of HTTP](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Evolution_of_HTTP): Netscape's encrypted layer under HTTP at the end of 1994 (Introduction)
- [RFC 6101](https://www.rfc-editor.org/rfc/rfc6101.html): A. Freier, P. Karlton, P. Kocher, "The Secure Sockets Layer (SSL) Protocol Version 3.0", the 1996 text published as a historical record in 2011 (Introduction)
- [RFC 2246 §1](https://www.rfc-editor.org/rfc/rfc2246.html#section-1): T. Dierks, C. Allen, "The TLS Protocol Version 1.0", 1999: based on SSL 3.0 (Introduction)
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): the problem SNI solves (Concepts)
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2): what TLS 1.3 changed, including encryption after the ServerHello (Concepts)
- [RFC 9849 §1](https://www.rfc-editor.org/rfc/rfc9849.html#section-1): Encrypted Client Hello, and the name as the most sensitive information left in clear (Concepts)
- [RFC 9846 §1.2](https://www.rfc-editor.org/rfc/rfc9846.html#section-1.2): the 2026 TLS 1.3 specification and its relation to RFC 8446 (Concepts)
- [RFC 7457 §2.1](https://www.rfc-editor.org/rfc/rfc7457.html#section-2.1): SSL stripping (Part 2, and its Going deeper fold)
- [RFC 6797 §1](https://www.rfc-editor.org/rfc/rfc6797.html#section-1), [§12.1](https://www.rfc-editor.org/rfc/rfc6797.html#section-12.1) and [Appendix A](https://www.rfc-editor.org/rfc/rfc6797.html#appendix-A): ForceHTTPS, no user recourse, why a header and not a cookie (Part 2, and its Going deeper fold)
- [RFC 7239 §1](https://www.rfc-editor.org/rfc/rfc7239.html#section-1) and [§8.1](https://www.rfc-editor.org/rfc/rfc7239.html#section-8.1): what a proxy hides, the X-Forwarded headers, and why they can't be relied on (Part 3, and its Going deeper fold)
- [RFC 6265 §8.3](https://www.rfc-editor.org/rfc/rfc6265.html#section-8.3): what happens to a session cookie without Secure (Part 3)
