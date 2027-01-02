# Automatic certificates with ACME

## Introduction

**What it is.** A certificate authority (CA) must not sign a certificate for a name unless the
requester controls that name. The Automatic Certificate Management Environment (ACME) makes that
check a protocol a program can run, so a server can get and renew its own certificates with no person
involved.

**The problem it solves.** The checks themselves were not new. CAs already asked for a file on the web server, a record in the Domain Name System or a reply to an email. What was missing was a standard way for a program to do it. Each CA had its own web pages and instructions, a person copied a signing request into a form, and the authors' informal tests found that webmasters often needed one to three hours per certificate ([Request for Comments (RFC) 8555 §1](https://www.rfc-editor.org/rfc/rfc8555.html#section-1)).

**The story so far.** `websec-tls-terminate` gave the shop's proxy a certificate by hand, and
`websec-tls-policy` chose the Transport Layer Security (TLS) versions and cipher suites it accepts.

**Where it came from: Let's Encrypt and the standard.** The people behind ACME wanted the cost of getting a certificate gone for everyone. In November 2014 Mozilla, Cisco, Akamai, the Electronic Frontier Foundation, IdenTrust and researchers at the University of Michigan announced Let's Encrypt, a free CA whose issuing protocol would be an open standard. Their diagnosis was that encryption was already in every browser and server, and getting the certificate was the obstacle ([Let's Encrypt, 2014](https://letsencrypt.org/2014/11/18/announcing-lets-encrypt/)). The protocol became RFC 8555 in March 2019, by Richard Barnes, Jacob Hoffman-Andrews, Daniel McCarney and James Kasten.

**Where this lab fits.** This is the third lab of the `tls` series. The lab CA learns ACME, the proxy
gets and renews a 24-hour certificate on its own, and the admin data asks for a client certificate.
`websec-tls-headers` follows, with the browser's security headers.

## Before you start

- `websec-tls-terminate` and `websec-tls-policy`: waf serves `shop.pyite.lab` with a 90-day certificate it got from the lab's certificate authority (CA) with a password, under Mozilla's intermediate Transport Layer Security (TLS) policy, over Hypertext Transfer Protocol Secure (HTTPS). You should know what a private key, a signing request and a certificate are, and how a provisioner decides who gets one.

## Scenario

The shop's certificate was issued by hand, with a password anyone on the server team knows, and it expires in 90 days. Someone has to remember. Public certificates are going the same way: the CA/Browser Forum's ballot SC-081v3 (April 2025) cuts their maximum lifetime from 398 days to 47, in steps from March 2026 to March 2029.

In this lab the lab CA learns the Automatic Certificate Management Environment (ACME), waf proves it controls `shop.pyite.lab` and gets a 24-hour certificate without any password, renews it on its own, and finally the data behind the shop's admin page asks for something stronger than a password: alice's own certificate.

| Node | Interface | Address | Role |
|---|---|---|---|
| `client` | eth1 | `192.168.1.10/24` | alice's computer |
| `ca` | eth1 | `192.168.3.10/24` | step-ca 0.30.2 at `ca.pyite.lab`; its log is `/var/log/step-ca.log` |
| `fw1` | eth3 / eth4 | `192.168.3.1` / `192.168.10.1` | lets anyone reach waf on 80 and 443, and ca on 443 |
| `waf` | eth1 | `192.168.10.10/24` | nginx and lego 5.5.2, the ACME client |

## Concepts for this lab

### What ACME automates

**The gist:** a CA must not sign a certificate for a name unless the requester controls that name. A public CA used to check by email or by hand. ACME (Request for Comments (RFC) 8555) makes the check a protocol a program can run: the CA hands out a random token, and the requester proves control by publishing it where only the name's owner could.

The pieces, in the order they appear (RFC 8555 §7):

| Object | What it is | In this lab |
|---|---|---|
| Directory | a JSON (JavaScript Object Notation) list of the CA's addresses | `https://ca.pyite.lab/acme/acme/directory` |
| Account | a key pair the client makes once; every later request is signed with it (§6.2) | `/etc/lego/accounts/` on waf |
| Order | "I want a certificate for these names" | `shop.pyite.lab` |
| Authorization and challenge | for each name, the ways the client may prove control | `http-01`, `dns-01`, `tls-alpn-01` |
| Finalize | once every authorization is valid, the client sends its signing request | the CA signs |

**HTTP-01** is the challenge this lab uses (§8.3): the client puts a file at `http://shop.pyite.lab/.well-known/acme-challenge/<token>` holding the **key authorization**, the token, a dot and a hash of the account's public key (§8.1). The CA fetches it, on port 80, as anyone on the internet would. Only whoever runs the web server for that name can put the file there, and only the account holder can compute its content.

Port 80 is fixed on purpose. Let's Encrypt says that letting clients name any port would make the challenge less secure, so the standard doesn't allow it ([Let's Encrypt, Challenge types](https://letsencrypt.org/docs/challenge-types/)).

<details class="deeper"><summary>Going deeper: why the file holds more than the token</summary>

If the file held only the token, the check would prove that someone answered, but not who asked. Suppose an attacker sits between the shop and the CA, for example inside a proxy in front of the CA. The shop orders a certificate; the attacker holds that request back and sends the same order under an account of their own. The CA issues a challenge, the attacker passes it to the shop, and the shop dutifully publishes it. The CA sees a correct answer and credits the attacker's account.

Adding a hash of the account's public key breaks this: the shop publishes its own key's hash, which doesn't match the attacker's account ([RFC 8555 §10.2](https://www.rfc-editor.org/rfc/rfc8555.html#section-10.2)).

</details>

```mermaid
sequenceDiagram
  participant L as lego on waf
  participant C as step-ca on ca
  L->>C: new-account (signed with the account key)
  L->>C: new-order: shop.pyite.lab
  C->>L: authorization: challenges with a token
  L->>L: write token file under /var/www/acme
  L->>C: "ready for http-01"
  C->>L: GET http://shop.pyite.lab/.well-known/acme-challenge/token
  L->>C: finalize: signing request
  C->>L: certificate (24 h)
```

### Why short-lived

A certificate that leaks is valid until it expires, unless the CA revokes it and every client checks; in practice many clients don't. A 24-hour certificate limits the damage to a day without anyone revoking anything. It is only practical when no person is involved in renewing it.

Let's Encrypt gave two reasons for its 90 days in 2015: a stolen key or a wrongly issued certificate does harm for less time, and a short lifetime pushes people to automate ([Josh Aas, 2015](https://letsencrypt.org/2015/11/09/why-90-days/)). The second is the less obvious one. A task that comes round once a year tends to be done by hand; one that comes round every few weeks is worth a program.

Why not rely on revocation? The CA/Browser Forum ballot named in the Scenario answers that: revocation lists and status services don't adequately protect users at the Internet's scale, because of privacy, performance, timeliness and accuracy ([ballot SC-081v3](https://cabforum.org/2025/04/11/ballot-sc081v3-introduce-schedule-of-reducing-validity-and-data-reuse-periods/)). Privacy is a problem because an online check tells the CA which site a visitor is opening, and Let's Encrypt gave that as its main reason for ending its status service in 2025 ([Let's Encrypt, 2024](https://letsencrypt.org/2024/12/05/ending-ocsp/)). Expiry needs no lookup: the client only needs a clock.

The cost is a new dependency. With a 24-hour certificate, a CA that is down for a day, or a renewal job that stopped, takes the shop down with it. You exchange a rare, slow risk for a frequent, fast one, and so the job needs watching (Part 3).

## Part 1 — An ACME provisioner

### The idea

step-ca speaks ACME through a provisioner of type `ACME`. Unlike `ops`, it has no password: anyone may ask, and the challenge decides. You set its default and maximum lifetime to 24 hours.

```show
title: Two ways to be allowed a certificate for shop.pyite.lab
text: Simulated. The ops provisioner trusts a password; the ACME provisioner trusts proof.
simplifies: One request each; the CA's checks are shown as one step.
simulate:
  - caption: With ops, step on waf signs a token with the provisioner's password-protected key. Whoever knows the password may ask for any name.
    send:
      - {path: [waf, fw1, ca], label: "token (password)", color: "#e8590c"}
    ports: {ca:eth1: {text: "ops: password", tone: warn}}
  - caption: With ACME, waf asks with no secret but its own account key, and ca checks the name by fetching a token from it over HTTP.
    send:
      - {path: [waf, fw1, ca], label: "new-order", color: "#1c7ed6"}
      - {path: [ca, fw1, waf], label: "GET challenge", color: "#1c7ed6"}
    ports: {ca:eth1: {text: "acme: proof", tone: ok}}
```

**Task 1.** Add the provisioner, then tell the running step-ca to read its configuration again:

```bash on:ca
step ca provisioner add acme --type ACME --x509-default-dur 24h --x509-max-dur 24h
kill -HUP $(pidof step-ca)
tail -2 /var/log/step-ca.log
```

`--type ACME` makes an ACME provisioner named `acme`; `--x509-default-dur` and `--x509-max-dur` set the lifetime it gives and the most it allows. `step ca provisioner add` only edits `/root/.step/config/ca.json`; `SIGHUP` makes step-ca reload it (`reloading ...`, then `Serving HTTPS on :443 ...`).

```bash on:client
curl -sS https://ca.pyite.lab/acme/acme/directory | python3 -m json.tool
```

### What happened

Before the reload the same address answered `"provisioner acme not found"`. Now it lists `newNonce`, `newAccount`, `newOrder`, `revokeCert` and `keyChange`: everything a client needs, from one well-known address. The `acme` in the path twice is the provisioner's name after step-ca's `/acme/` prefix, so one CA can serve several ACME provisioners with different rules.

```quiz
question: "The ACME provisioner has no password. What stops someone on client from getting a certificate for shop.pyite.lab from it?"
choices:
  - text: "They can't make ca fetch the token from shop.pyite.lab, because that name points at waf"
    correct: true
    why: "The CA checks control of the name, not knowledge of a secret. Only waf's web server answers for shop.pyite.lab."
  - text: "fw1 blocks client from reaching ca"
    why: "fw1 lets anyone reach ca on 443, as anyone can reach a public CA."
  - text: "ACME only issues certificates to servers on the CA's own network"
    why: "ACME has no such rule; the challenge is the only check."
```

## Part 2 — HTTP-01 and the first certificate

### How

The port-80 site redirects everything to HTTPS since `websec-tls-terminate`. RFC 8555 §8.3 says the CA "SHOULD follow redirects", but serving the challenge directly is simpler and keeps working if HTTPS is broken. So the challenge path gets its own `location`, before the redirect:

| lego option | Meaning |
|---|---|
| `LEGO_CA_CERTIFICATES=/etc/pyite/root.crt` | trust the lab root when talking to ca (lego trusts only public roots by default) |
| `--server …/directory` | the CA's directory |
| `--email`, `--accept-tos` | the account's contact, and accepting the CA's terms |
| `--domains shop.pyite.lab` | the name to order |
| `--http --http.webroot /var/www/acme` | answer HTTP-01 by writing the file under nginx's webroot |
| `--path /etc/lego` | where to keep the account and the certificates |
| `run` | get a certificate (register if needed, order, prove, finalize, save), or renew it when it is due |
| `--renew-days 30` | renew when fewer than this many days are left; without it lego decides from the certificate's lifetime (Task 3) |
| `--deploy-hook "nginx -s reload"` | a command to run after a certificate is created or renewed (Task 3) |

```show
title: The CA fetches the token over plain HTTP
text: Live on fw1–waf. Run lego (Task 2) while this card is live; ca's GET for /.well-known/acme-challenge/ crosses this link on port 80.
live:
  link: waf:eth1
  filter: HTTP
  match: acme-challenge|HTTP/1
```

```show
title: One ACME order, message by message
text: The order from our run, as step-ca and waf's nginx logged it. Every request lego sends is signed with its account key.
simplifies: Request and status only; the nonces, the signed bodies and TLS are left out, and the long IDs are cut.
scene:
  type: ladder
  parties: [{lego: lego on waf}, {ca: step-ca on ca}, {nginx: nginx on waf}]
  from: "websec-tls-acme, step-ca.log and waf's access.log from our run (this README)"
simulate:
  - caption: lego reads the directory, then makes an account for ops@pyite.lab. 201 means a new object was created.
    send:
      - {from: lego, to: ca, label: "GET /acme/acme/directory → 200"}
      - {from: lego, to: ca, label: "POST new-account → 201", at: 0.8}
  - caption: lego orders a certificate for shop.pyite.lab. The order comes back with an authorization to complete.
    send:
      - {from: lego, to: ca, label: "POST new-order → 201", pdu: {proto: ACME new-order, Path: /acme/acme/new-order, Status: "201"}}
  - caption: "lego fetches the authorization (POST-as-GET, RFC 8555 §6.3), writes the token file under /var/www/acme, and tells ca the challenge is ready."
    send:
      - {from: lego, to: ca, label: "POST authz/r8APCMRo… → 200"}
      - {from: lego, to: ca, label: "POST challenge/r8APCMRo…/fLsl… → 200", at: 0.8}
    mark: {lego: token file written}
  - caption: "ca checks the name itself: it fetches the token from shop.pyite.lab over plain HTTP, port 80. nginx answers 76 bytes: the token, a dot and the key's hash."
    send:
      - {from: ca, to: nginx, label: "GET /.well-known/acme-challenge/9MrR…", pdu: {proto: HTTP GET, Path: "/.well-known/acme-challenge/9MrR3Qyp…", Client: 192.168.3.10}}
      - {from: nginx, to: ca, label: "200, 76 bytes", at: 0.8}
    mark: {ca: name proven}
  - caption: lego sends its signing request to finalize the order, then fetches the certificate. lego deletes the token file afterwards.
    send:
      - {from: lego, to: ca, label: "POST order/RloRj4we…/finalize → 200"}
      - {from: lego, to: ca, label: "POST certificate/hp1jGICE… → 200", at: 0.8}
    mark: {lego: {text: "certificate, 24 h", tone: ok}}
```

**Task 2.** Serve the challenge path, get the certificate, then switch nginx to it. First the site, with only the port-80 block changed:

```bash on:waf
install -d /var/www/acme
cat > /etc/nginx/http.d/shop.conf <<'EOF'
server {
    listen 80;
    server_name shop.pyite.lab;
    location /.well-known/acme-challenge/ {
        root /var/www/acme;
    }
    location / {
        return 301 https://shop.pyite.lab$request_uri;
    }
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

Then the certificate, and the switch:

```bash on:waf
LEGO_CA_CERTIFICATES=/etc/pyite/root.crt lego run --server https://ca.pyite.lab/acme/acme/directory \
  --email ops@pyite.lab --accept-tos --domains shop.pyite.lab \
  --http --http.webroot /var/www/acme --path /etc/lego
sed -i 's#/etc/nginx/tls/shop.crt#/etc/lego/certificates/shop.pyite.lab.crt#; s#/etc/nginx/tls/shop.key#/etc/lego/certificates/shop.pyite.lab.key#' /etc/nginx/http.d/shop.conf
nginx -t && nginx -s reload
```

```bash on:client
step certificate inspect https://shop.pyite.lab --short
```

```text
X.509v3 TLS Certificate (ECDSA P-256) [Serial: 4371...4259]
  Subject:     shop.pyite.lab
  Issuer:      PYITE Lab Intermediate CA
  Provisioner: acme
  Valid from:  2026-12-18T13:20:00Z
          to:  2026-12-19T13:21:00Z
```

### What happened

Read the order in the CA's log:

```bash on:ca
grep -E 'acme/acme/(new-account|new-order|authz|challenge|order|certificate)' /var/log/step-ca.log | sed -E 's/.*method=([A-Z]+).* path=([^ ]+).* status=([0-9]+).*/\1 \2 \3/'
```

```text
GET /acme/acme/directory 200
GET /acme/acme/directory 200
POST /acme/acme/new-account 201
POST /acme/acme/new-order 201
POST /acme/acme/authz/r8APCMRopCdRpTds411dLC6Mu3Foi258 200
POST /acme/acme/challenge/r8APCMRopCdRpTds411dLC6Mu3Foi258/fLslRpSVCz5WUj9h76hwZzM5zwOiw2n6 200
POST /acme/acme/order/RloRj4wePr4p7yhycSqsVO7nr4PoQMah/finalize 200
POST /acme/acme/certificate/hp1jGICEJUfkwuD5Nst6i18M2kcFN96m 200
```

After reading the directory (once by you, once by lego), every step is a `POST`, even fetching the authorization and the certificate: ACME signs reads too ("POST-as-GET", §6.3), so the CA knows which account asks.

Between the challenge and the finalize, waf's access log shows ca's own request, `GET /.well-known/acme-challenge/9MrR3Qyp… 200 76` from `192.168.3.10`: 76 bytes, the 32-character token, a dot and the 43-character hash. lego deletes the file afterwards.

The certificate is valid for 24 hours and one minute, as step-ca back-dates `Valid from` by a minute, and its issuer is the same intermediate as before: what changed is who was allowed to ask.

```quiz
question: "fw1 is changed to allow only port 443 to waf. What happens at the next issuance?"
choices:
  - text: "HTTP-01 fails: the CA must fetch the token on port 80"
    correct: true
    why: "RFC 8555 §8.3 fixes port 80. A site that closes 80 uses tls-alpn-01 (443) or dns-01 instead."
  - text: "Nothing: lego retries on 443 by itself"
    why: "http-01 never uses 443; lego would need to be told to use a different challenge."
  - text: "The CA follows the redirect to 443"
    why: "The redirect is served on port 80, which is now closed; there is nothing to follow."
```

## Part 3 — Renewal without a person

### The idea

`lego run` also renews: when a certificate already exists, it renews it if it is due. Without `--renew-days`, lego 5 renews a short-lived certificate only once about half its life has passed. So the lab passes `--renew-days 30`, "renew when fewer than 30 days are left", and with a 24-hour certificate every run renews. Renewal is a whole new order: new key, new challenge, new serial number. nginx must then load the new files, which `--deploy-hook` does, and only after a certificate was created or renewed. A daily job does the rest.

```show
title: A 24-hour certificate on a daily renewal
text: "Task 2's first certificate and Task 3's renewal nine seconds later, from one run, then the daily job that keeps it going."
simplifies: "Serial numbers cut in the middle, as step prints them; times in UTC, to the second. The slots are events, not to scale."
scene:
  type: lanes
  from: "throwaway run of websec-tls-acme (Tasks 2-3): lego, step-ca.log, step certificate inspect"
  lanes: [{a: certificate A}, {b: certificate B}, {lego: lego on waf}]
  slots: [{run: "19:25:14 lego run"}, {renew: "19:25:23 lego run again"}, {cron: daily at 03:17}, {end: "Dec 20: expires"}]
simulate:
  - caption: "lego run orders the first certificate from the acme provisioner. step-ca signs certificate A."
    pins: {now: run}
    mark: {lego.run: {text: new order, tone: info}, a.run: {text: serial 3326…4535, tone: ok}}
  - caption: "A is valid from 19:24:14 to 19:25:14 the next day: 24 hours, plus the minute step-ca back-dates."
    mark: {a.end: {text: "to 2026-12-20T19:25:14Z", tone: info}}
  - caption: "Task 3's second lego run: lego logs \"Trying renewal\" with about 24 hours left, under its --renew-days 30, so it orders again. New key, new challenge, new serial."
    pins: {now: renew}
    mark: {lego.renew: {text: about 24 hours left, tone: warn}, b.renew: {text: serial 3151…7885, tone: ok}, a.renew: {text: replaced, tone: muted}}
  - caption: "The deploy hook reloads nginx, and client now gets certificate B, valid until 19:25:23 the next day."
    mark: {b.end: {text: "to 2026-12-20T19:25:23Z", tone: ok}, a.end: {text: "to 2026-12-20T19:25:14Z", tone: muted}}
  - caption: "crond runs the same command every day at 03:17 (17 3 * * *). Each run renews; a run that fails leaves B in use until it expires (its NotAfter date), so a gap longer than that is an outage."
    pins: {now: cron}
    mark: {lego.cron: {text: 17 3 * * *, tone: info}}
```

**Predict.** After a renewal, will the served certificate have the same serial number as before?

**Task 3.** Renew now, with nginx reloaded by the hook, then schedule it every day:

```bash on:waf
LEGO_CA_CERTIFICATES=/etc/pyite/root.crt lego run --server https://ca.pyite.lab/acme/acme/directory \
  --email ops@pyite.lab --accept-tos --domains shop.pyite.lab \
  --http --http.webroot /var/www/acme --path /etc/lego \
  --renew-days 30 --no-random-sleep --deploy-hook "nginx -s reload"
cat > /etc/crontabs/root <<'EOF'
# renew shop.pyite.lab's certificate every day at 03:17 (--renew-days 30: lego renews when under 30 days are left)
17 3 * * * LEGO_CA_CERTIFICATES=/etc/pyite/root.crt lego run --server https://ca.pyite.lab/acme/acme/directory --email ops@pyite.lab --accept-tos --domains shop.pyite.lab --http --http.webroot /var/www/acme --path /etc/lego --renew-days 30 --deploy-hook "nginx -s reload"
EOF
pidof crond >/dev/null || crond
```

lego logs the renewal:

```text
INFO  Renewing certificate cert-name=shop.pyite.lab
INFO  Trying renewal. cert-name=shop.pyite.lab time-remaining=23h59m52s356260588ns
INFO  Obtaining bundled SAN certificate. domains=shop.pyite.lab
INFO  http01: Trying to solve HTTP-01. domain=shop.pyite.lab
INFO  The server validated our request. domain=shop.pyite.lab
INFO  Server responded with a certificate. domains=shop.pyite.lab
INFO  Writing file. filepath=/etc/lego/certificates/shop.pyite.lab.crt
```

lego also prints a `WARN` line that the server does not advertise a renewal info endpoint: lego 5 asks the CA first (ACME Renewal Information, RFC 9773), and the lab CA has none. `--no-random-sleep` skips the random wait lego adds before a renewal (over a minute in our run): useful by hand, but the cron line keeps it, so thousands of servers on the same schedule don't hit a CA at the same second.

### What happened

```bash on:ca
grep provisioner=acme /var/log/step-ca.log | grep -o 'serial=[0-9]*'
```

Two serial numbers now (`4371…4259`, then `4619…5838` in our run), and `step certificate inspect https://shop.pyite.lab --short` on client shows the second. Nobody touched a password, and nobody will in 24 hours. What still needs a person is watching that it keeps happening: lego's exit status and the certificate's end date are what a monitor should read.

```quiz
question: "Why does the cron line use --deploy-hook rather than a plain nginx -s reload after lego?"
choices:
  - text: "The hook runs only when a certificate was renewed, so nginx isn't reloaded for nothing"
    correct: true
    why: "lego's flags reference: the hook runs after a certificate is successfully created or renewed."
  - text: "nginx can't read lego's files without the hook"
    why: "nginx reads the files at every reload; the hook only decides when to reload."
  - text: "The hook makes lego renew earlier"
    why: "When to renew is --renew-days; the hook runs after."
```

## Part 4 — Mutual TLS for the admin data

### The idea

So far only the server proves who it is. In **mutual TLS** the server also asks the client for a certificate, and the client proves it holds the key (RFC 8446 §4.3.2, §4.4.2). That is a login nobody can phish: there is no password to type into a fake page.

What makes it different from a password is what crosses the network. A password is a secret you hand over, so whoever receives it can use it. With a certificate the client signs a hash of this one handshake with a key that never leaves the machine, and the signature is useless anywhere else ([RFC 8446 §4.4.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.3)).

The price is everything around the key: someone must issue certificates, renew them, and decide what happens when a laptop is lost. Doing that for a few staff is manageable; doing it for every customer of a shop is another matter.

Juice Shop's administration page is `https://shop.pyite.lab/#/administration`. Everything after `#` stays in the browser, so waf never sees that path. What it does see is the data the page fetches, such as the list of users from `/rest/user/authentication-details/`. Juice Shop only asks that the request carries a valid login token (`security.isAuthorized()` in its `server.ts`), so any customer can read it:

```bash on:client
T=$(shop-login)
curl -sS -H "Authorization: Bearer $T" https://shop.pyite.lab/rest/user/authentication-details/ | head -c 120; echo
```

```text
{"status":"success","data":[{"id":1,"username":"","email":"admin@juice-sh.op","password":"******************************
```

jim, a customer, gets every user's email address. Fixing the application's check is its developers' job; here waf puts a second gate in front of it, which only staff with a certificate from the lab CA pass.

### How

alice gets her certificate from the lab CA's `staff` provisioner (30 days; her enrollment password is in `/etc/pyite/staff.pass` on client, a lab test credential). On waf:

| Directive | Meaning |
|---|---|
| `ssl_client_certificate /etc/pyite/root.crt;` | the CA to check client certificates against; its name is sent to clients as "acceptable" |
| `ssl_verify_client optional;` | ask every client for a certificate, but let the handshake go on without one |
| `ssl_verify_depth 2;` | allow an intermediate between the client's certificate and the root |
| `$ssl_client_verify` | `SUCCESS`, `FAILED:reason` or `NONE` |
| `$ssl_client_s_dn` | the certificate's subject, such as `CN=alice@pyite.lab` |
| `location ~* ^/rest/user/authentication-details` | a regular expression, `~*` without regard to case |

`optional` keeps the shop open to customers without certificates; the user list then refuses anything but `SUCCESS`. A certificate from the right CA isn't enough on its own: waf's server certificate is signed by the same intermediate and, as Part 1 of `websec-tls-terminate` showed, allows Client Authentication. So a `map` lists the subjects allowed in.

Why `~*`? Juice Shop runs on Express, whose routing ignores case unless the application turns "case sensitive routing" on (Express documentation); Juice Shop doesn't. nginx's prefix locations do care about case. With `location /rest/user/authentication-details`, a request for `/REST/User/Authentication-Details/` skips the gate and Juice Shop still answers it (measured below).

```show
title: The handshake asks alice for her certificate
text: Simulated. In TLS 1.3 these messages are encrypted, so a capture shows only Application Data.
simplifies: TLS 1.3, one handshake; the key exchange and finished messages are left out; jim's token is shown in the request.
simulate:
  - caption: alice's client says hello; waf answers with its certificate and a CertificateRequest naming the lab root as acceptable.
    send:
      - {path: [client, fw1, waf], label: ClientHello, color: "#1c7ed6"}
      - {path: [waf, fw1, client], label: "Certificate + CertificateRequest", color: "#1c7ed6"}
  - caption: client sends alice's certificate and a CertificateVerify, a signature made with her private key over the handshake so far.
    send:
      - {path: [client, fw1, waf], label: "Certificate + CertificateVerify", color: "#e8590c"}
    ports: {waf:eth1: {text: "verify: SUCCESS", tone: ok}}
  - caption: waf checks the chain to the root and the subject, then passes the request to Juice Shop, which still checks the login token.
    send:
      - {path: [waf, shop], label: "GET /rest/user/authentication-details", color: "#2b8a3e"}
```

```show
title: alice's handshake, as openssl s_client -msg printed it
text: "One TLS 1.3 handshake from client with alice's certificate, after Task 4. -msg shows the handshake messages from inside the endpoint, before they are encrypted."
simplifies: "Record headers and ChangeCipherSpec left out; the request goes on to Juice Shop, which is not drawn."
scene:
  type: ladder
  parties: [{client: openssl on client}, {waf: nginx on waf}]
  from: "throwaway run of websec-tls-acme after Task 4: openssl s_client -msg, waf's access.log"
simulate:
  - caption: "client says hello with what it supports (ClientHello); waf answers with its choice (ServerHello). Everything after that is encrypted on the wire."
    send:
      - {from: client, to: waf, label: "hello, what I support (ClientHello)"}
      - {from: waf, to: client, label: "hello, my choice (ServerHello)", at: 0.8}
  - caption: "waf sends its remaining settings (EncryptedExtensions), then asks for a certificate (CertificateRequest): send me one from a CA I accept."
    send:
      - {from: waf, to: client, label: "settings (EncryptedExtensions)"}
      - {from: waf, to: client, label: "send yours (CertificateRequest)", at: 0.8, pdu: {proto: TLS 1.3 CertificateRequest, length: "0x6d"}}
  - caption: "Then waf proves itself: its certificate chain for shop.pyite.lab (the name in the certificate's subject alternative name: lego 5 leaves the subject empty unless told `--enable-cn`), a signature with its key over the handshake (CertificateVerify), and its end of the handshake (Finished)."
    send:
      - {from: waf, to: client, label: "its cert, for shop.pyite.lab"}
      - {from: waf, to: client, label: "signature, done (Verify, Finished)", at: 0.8}
  - caption: "client answers with alice's certificate (CN=alice@pyite.lab, 30 days from the staff provisioner) and a signature with her private key over the handshake so far (CertificateVerify)."
    send:
      - {from: client, to: waf, label: "alice's cert, alice@pyite.lab"}
      - {from: client, to: waf, label: "signature, done (Verify, Finished)", at: 0.8}
    mark: {waf: {text: "verify: SUCCESS", tone: ok}}
  - caption: "With jim's token and alice's certificate, the user list comes back: 200, 8941 bytes in waf's log. Without the certificate, waf itself answered 403."
    send:
      - {from: client, to: waf, label: "GET /rest/user/authentication-details/"}
      - {from: waf, to: client, label: "200, 8941 bytes", at: 0.8}
```

**Predict.** After the task, which answer will jim's token get without a certificate, and which with alice's?

**Task 4.** Get alice's certificate:

```bash on:client
step ca certificate alice@pyite.lab /root/alice/alice.crt /root/alice/alice.key \
  --ca-url https://ca.pyite.lab --root /etc/pyite/root.crt \
  --provisioner staff --provisioner-password-file /etc/pyite/staff.pass
```

Then require it for the user list:

```bash on:waf
cat > /etc/nginx/http.d/shop.conf <<'EOF'
map $ssl_client_s_dn $admin_allowed {
    "CN=alice@pyite.lab"  1;
    default               0;
}
server {
    listen 80;
    server_name shop.pyite.lab;
    location /.well-known/acme-challenge/ {
        root /var/www/acme;
    }
    location / {
        return 301 https://shop.pyite.lab$request_uri;
    }
}
server {
    listen 443 ssl;
    server_name shop.pyite.lab;
    ssl_certificate     /etc/lego/certificates/shop.pyite.lab.crt;
    ssl_certificate_key /etc/lego/certificates/shop.pyite.lab.key;
    include /etc/nginx/tls-policy.conf;
    add_header Strict-Transport-Security "max-age=63072000" always;
    ssl_client_certificate /etc/pyite/root.crt;
    ssl_verify_client optional;
    ssl_verify_depth 2;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_cookie_flags token secure;
    location / {
        proxy_pass http://shop:3000;
    }
    location ~* ^/rest/user/authentication-details {
        if ($ssl_client_verify != SUCCESS) {
            return 403 "a client certificate from the lab CA is required\n";
        }
        if ($admin_allowed = 0) {
            return 403 "this certificate may not read the user list\n";
        }
        proxy_pass http://shop:3000;
    }
}
EOF
nginx -t && nginx -s reload
```

Try it, with jim's token each time:

```bash on:client
T=$(shop-login)
curl -sS -H "Authorization: Bearer $T" https://shop.pyite.lab/rest/user/authentication-details/
curl -sS -H "Authorization: Bearer $T" https://shop.pyite.lab/REST/User/Authentication-Details/
curl -sS --cert /root/alice/alice.crt --key /root/alice/alice.key -H "Authorization: Bearer $T" https://shop.pyite.lab/rest/user/authentication-details/ | head -c 60; echo
```

```bash on:waf
curl -sS --cert /etc/lego/certificates/shop.pyite.lab.crt --key /etc/lego/certificates/shop.pyite.lab.key https://shop.pyite.lab/rest/user/authentication-details/
```

### What happened

Without a certificate, in either spelling: `a client certificate from the lab CA is required`. With alice's certificate: `{"status":"success","data":[…` from Juice Shop. With the server's own certificate, valid and from the same CA: `this certificate may not read the user list`. The shop's front page still answers 200 to anyone. With alice's certificate but no token, Juice Shop itself answers `UnauthorizedError: No Authorization header was found`: the certificate opens waf's gate, and the application still wants its login.

**What if** the location were a plain prefix? On waf, `sed -i 's#location ~\* ^/rest/user/authentication-details#location /rest/user/authentication-details#' /etc/nginx/http.d/shop.conf`, reload, and fetch `/REST/User/Authentication-Details/` with jim's token from client: the list comes back with no certificate. Run Task 4's waf command again to put it right.

`openssl s_client` on client shows the CertificateRequest's contents under `Acceptable client certificate CA names`: `O=PYITE Lab, CN=PYITE Lab Root CA`. Authentication at waf is now something alice has, not something she knows; what she may do is waf's `map` and the application's own checks.

```quiz
question: "alice's laptop is stolen with alice.key on it. What limits the damage?"
choices:
  - text: "The certificate's 30-day lifetime, and removing her subject from the map at once"
    correct: true
    why: "The key works until her certificate expires or waf stops accepting her subject; the map is the fast lever, short lifetimes the backstop."
  - text: "Nothing: the attacker can also get new certificates"
    why: "New ones need the staff password, which isn't on the laptop in a real deployment."
  - text: "HSTS"
    why: "HSTS forces HTTPS; it says nothing about who the client is."
```

## Security lens

- **ACME trusts the network path to the name.** Whoever can answer for `shop.pyite.lab` on port 80, through a Domain Name System (DNS) change or a hijacked route, can get a certificate. On ca, `grep provisioner=acme /var/log/step-ca.log` lists every certificate it issued; public CAs publish theirs in Certificate Transparency logs for the same reason.
- **The account key is a credential.** `/etc/lego/accounts/` can order and revoke certificates for the shop's names. Keep it mode `700`, like the certificate keys.
- **Renewal that fails silently becomes an outage.** Alert on lego's exit status and on the served `notAfter` (`step certificate inspect https://shop.pyite.lab --short`).
- **A gate at the proxy must read paths as the application does.** Juice Shop ignores case in paths, so a case-sensitive nginx location left a way round. Percent-encoding, trailing slashes and doubled slashes are the same kind of gap; test the spellings, as the Task 4 checks do.
- **Client certificates need an exit.** Short lifetimes, a subject list on the server, and a CA that issues client certificates only through its own provisioner (`staff`) keep a lost key from staying useful.

## Summary

- ACME turns the check a CA must make into a protocol: the CA hands out a token, and the requester proves control of the name by publishing it.
- HTTP-01 is always answered on port 80. The file holds the token and a hash of the account's key, so only the account holder can compute it.
- You gave the lab CA an ACME provisioner without a password, and waf got a 24-hour certificate by proving it controls the name.
- A short lifetime limits the harm of a stolen key without relying on revocation, and it is practical only when no person is involved.
- Every renewal is a new order with a new key and a new serial number. A daily job runs it, and a hook reloads nginx only when something changed.
- Automation is a new dependency: a renewal that fails silently becomes an outage, so watch the job's result and the served end date.
- In mutual TLS the client also proves that it holds a key, by a signature over this one handshake that is useless anywhere else.
- You put a second gate before the user list: a certificate from the lab CA and a subject on the allowed list. The gate must read paths the way the application does.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ACME | The protocol by which a program proves control of a name and gets a certificate | Concepts for this lab |
| Order | The request for a certificate for one or more names | Concepts for this lab |
| Challenge | One way the client may prove control of a name | Concepts for this lab |
| Key authorization | The token, a dot and a hash of the account's public key | Concepts for this lab |
| Account key | The key pair that signs every request the ACME client makes | Concepts for this lab |
| Deploy hook | A command that runs only after a certificate was created or renewed | Part 3 — Renewal without a person |
| Mutual TLS | TLS in which the server also asks the client for a certificate | Part 4 — Mutual TLS for the admin data |
| Subject | The name in a certificate, here checked against a list of who may enter | Part 4 — Mutual TLS for the admin data |
| Case-insensitive location | An nginx path rule that ignores upper and lower case, as the application does | Part 4 — Mutual TLS for the admin data |

## Verify

```console
labctl check websec-tls-acme
```

## Further consideration

1. The shop adds `api.pyite.lab` behind a load balancer of three nginx servers. How does HTTP-01 work when the CA's request may land on any of them, and when would you choose `dns-01` instead?
2. Mutual TLS moves the login from a password to a key on alice's laptop. What would you add so that losing the laptop costs an hour, not 30 days?

## Reference

- [RFC 8555](https://www.rfc-editor.org/rfc/rfc8555.html): ACME: §6.2 signed requests, §6.3 POST-as-GET, §7.1 directory, §7.3 accounts, §7.4 orders and finalize, §7.5 authorizations, §8.1 key authorization, §8.3 HTTP-01 on port 80 (Parts 1–3)
- [CA/Browser Forum ballot SC-081v3](https://cabforum.org/2025/04/11/ballot-sc081v3-introduce-schedule-of-reducing-validity-and-data-reuse-periods/): from 398 to 47 days, March 2026 to March 2029 (Scenario)
- [RFC 8446 §4.3.2, §4.4.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.3.2): CertificateRequest, the client's Certificate and CertificateVerify (Part 4)
- [step-ca ACME basics](https://smallstep.com/docs/step-ca/acme-basics/) and [provisioners](https://smallstep.com/docs/step-ca/provisioners/): the ACME provisioner and its claims (Part 1)
- [step ca provisioner add](https://smallstep.com/docs/step-cli/reference/ca/provisioner/add/): `--type ACME`, `--x509-default-dur`, `--x509-max-dur`, and the reload by SIGHUP (Part 1)
- [lego CLI documentation](https://go-acme.github.io/lego/usage/cli/): `run`, `--renew-days`, `--http.webroot`, `--deploy-hook`, `LEGO_CA_CERTIFICATES` (Parts 2, 3)
- [lego CLI migration guide](https://go-acme.github.io/lego/migration/cli/): lego 5 moves the options after the command, removes `renew` (`run` renews), renames `--days` to `--renew-days` and `--renew-hook` to `--deploy-hook` (Parts 2, 3)
- [lego flags reference](https://go-acme.github.io/lego/references/ref-flags/index.html): `--renew-days` and its default, `--deploy-hook`, `--no-random-sleep` (Part 3)
- [nginx ngx_http_ssl_module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html): `ssl_verify_client`, `ssl_client_certificate`, `ssl_verify_depth`, `$ssl_client_verify`, `$ssl_client_s_dn` (Part 4)
- [nginx ngx_http_map_module](https://nginx.org/en/docs/http/ngx_http_map_module.html): `map` (Part 4)
- [nginx `location`](https://nginx.org/en/docs/http/ngx_http_core_module.html#location): prefix and `~*` (case-insensitive) regular-expression locations (Part 4)
- [Express 4.x application settings](https://expressjs.com/en/4x/api/application): "case sensitive routing", off unless set (Part 4)
- [OWASP Juice Shop v20.5.0 `server.ts`](https://github.com/juice-shop/juice-shop/blob/v20.5.0/server.ts): `/rest/user/authentication-details` behind `security.isAuthorized()` only (Part 4)
- [RFC 8555 §1](https://www.rfc-editor.org/rfc/rfc8555.html#section-1) and [§10.2](https://www.rfc-editor.org/rfc/rfc8555.html#section-10.2): how certificates were issued before ACME (Introduction), and why the key authorization is tied to the account (Concepts)
- [RFC 8446 §4.4.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.3): the client's signature covers a hash of the handshake, so it is useless in another connection (Concepts)
- Let's Encrypt, ["Let's Encrypt: Delivering SSL/TLS Everywhere"](https://letsencrypt.org/2014/11/18/announcing-lets-encrypt/), Josh Aas, 18 November 2014: the founding organizations and the problem (Introduction)
- Let's Encrypt, [Challenge types](https://letsencrypt.org/docs/challenge-types/): why HTTP-01 is fixed to port 80 (Concepts)
- Let's Encrypt, ["Why ninety-day lifetimes for certificates?"](https://letsencrypt.org/2015/11/09/why-90-days/), Josh Aas, 9 November 2015 (Concepts)
- Let's Encrypt, ["Ending OCSP Support in 2025"](https://letsencrypt.org/2024/12/05/ending-ocsp/), Josh Aas, 5 December 2024: the privacy problem of online status checks (Concepts)
- [CA/Browser Forum ballot SC-081v3](https://cabforum.org/2025/04/11/ballot-sc081v3-introduce-schedule-of-reducing-validity-and-data-reuse-periods/), the ballot's stated benefits: why shorter lifetimes, and the limits of revocation (Concepts)
