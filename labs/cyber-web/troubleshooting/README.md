# Web security troubleshooting

## Introduction

**What this lab is about.** A web shop behind a web application firewall (WAF) and Transport Layer
Security (TLS) has more places where a request can go wrong than one without them. When a customer
gets the wrong answer, the work is to find which component gave it, and to fix it there without
weakening any control.

**The story so far.** `websec-primer` set out the three layers, secure code, a WAF and TLS, and what
each one can and can't judge. The `waf` series (`websec-waf-detect` to `websec-waf-limits`) and the
`tls` series (`websec-tls-terminate` to `websec-tls-headers`) built them in front of a shop.

**Why a method.** Each layer keeps its own record of a request, and none of them sees the others'.
So this lab teaches no new protocol: it teaches a way to follow one request through every component
that could change it, reading each record in turn. "Concepts for this lab" explains the method.

**Where this lab fits.** This is the last lab of the module. It takes the `waf` and `tls` labs as
done, and gives you four tickets from one week at the shop.

## Before you start

- `websec-waf-detect`, `websec-waf-block` and `websec-waf-tuning`: ModSecurity's audit log, the Core Rule Set's anomaly score and paranoia levels, and how a rule exclusion is written.
- `websec-tls-terminate`: Transport Layer Security (TLS) at the reverse proxy, the redirect from the Hypertext Transfer Protocol (HTTP) to HTTPS (HTTP over TLS), HTTP Strict Transport Security (HSTS), and what changes for the application behind the proxy.
- `hardening-crypto-tls-certificates`: what a certificate says, how a certificate authority (CA) signs it, and what a client checks.

## Scenario

The shop at shop.pyite.lab finished its security work a week ago. Its front door, `waf`, ends HTTPS and runs a web application firewall (WAF): ModSecurity with the OWASP Core Rule Set (CRS), blocking at paranoia level 2 after a month of tuning in detection only.

This week four tickets came in. The change log says only: "Monday: WEB-231, the search page's false positives fixed", "Tuesday: shop release 4.2, the new checkout", "Wednesday: shop.pyite.lab's yearly certificate renewal", "Thursday: the shop now requires HTTPS for logins and the account".

1. **Ticket 1, sales:** "Since Tuesday some customers can't finish their order: when they send their delivery address they get 'Forbidden'. The tuning last month fixed exactly this."
2. **Ticket 2, security:** "This week's scan says the WAF lets its test value through on the search page, and on no other page."
3. **Ticket 3, support:** "Since Wednesday customers' browsers say the shop's certificate isn't trusted. Our monitor says everything is fine."
4. **Ticket 4, support:** "Since Thursday nobody can log in: the browser says the page redirects too many times."

| Node | Address | Role |
|---|---|---|
| `client` | 203.0.113.10 | a customer's computer; its trust store holds the lab's root CA, as a browser holds the roots it ships with |
| `ca` | 203.0.113.5 | the lab's certificate authority (CA), ca.pyite.lab: a root CA and an intermediate CA that signs the servers' certificates |
| `sw1` | none | one local area network (LAN), a bridge standing in for the internet |
| `waf` | 203.0.113.80, 192.168.30.1 | shop.pyite.lab: nginx with TLS on port 443, a redirect on port 80, ModSecurity 3.0.18 and CRS 4.25.2 |
| `shop` | 192.168.30.10 | the application, on its own network behind `waf`; a stand-in that answers each request with what reached it |

You may change anything on `waf` and `shop`. `client` stands for every customer, and `ca` for a public CA: read them, but don't change them. You may not close a ticket by weakening a control:

- ModSecurity keeps blocking (`SecRuleEngine On`) at paranoia level 2, and every exclusion you write or change stays as narrow as it can be.
- The shop keeps requiring HTTPS for `/login` and `/account`, and trusts no other machine than `waf`.
- Port 80 keeps redirecting to HTTPS, and HTTPS keeps sending HSTS for two years.
- shop.pyite.lab keeps the certificate `ca` issued for it.

### What's real here, and what isn't

- **The WAF, the TLS and the redirects are real.** nginx, ModSecurity and CRS decide every request as in the `waf` series, and the certificates are real X.509 certificates made with OpenSSL. The checks test from outside, from `client`.
- **The shop is a stand-in.** It has no pages and no flaws: it answers every request with one line saying what reached it, and logs it. Only its HTTPS setting (`/etc/shop/shop.conf`) does anything.
- **The tools don't test the certificate.** `shop-visit`, `shop-search` and `waf-probe` on `client` bring their own certificate settings, so they test the WAF and the shop only. A browser on `client` is `curl` without `--cacert`, or `openssl s_client`.
- **The scanner's test value is CRS's own.** `waf-probe` sends `/etc/passwd` in one field, the value CRS's installation guide uses to check that the WAF answers 403. It is a test value, not an attack.
- **The tickets and the change log are a story.** The people, the ticket numbers and the dates are invented.

## Concepts for this lab

This lab teaches no new protocol. It adds a way to work when a request to a protected web site gives the wrong answer: follow that one request through every component that could change it, and find the first one whose answer differs from what the plan says.

### Follow one request through three places

A customer's request to the shop passes three places that each decide something. `client` builds the request and checks the server's certificate. `waf` ends the TLS session, lets ModSecurity score the request and passes it on, or answers 403 itself. `shop` gets what `waf` passed on, with headers that tell it about the customer. Each place keeps its own record: `client` sees the status and the headers it got, `waf` writes the audit log and nginx's error log, `shop` writes its access log.

So the method is to send one request you can recognize and read all three records for it, in order. If the audit log has an entry with a 403, the WAF decided. If the shop's log has the request, it got through, and the answer came from the application. If nothing reached `waf`'s logs, the request failed before it, at TLS or in the network.

```show
title: "Three places, three records"
text: "Simulated. Where to look for one request, from the customer's side to the application. The arrows mean 'look here next'."
simplifies: "One request; real sites have more hops (a CDN, a load balancer), each with its own record."
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: "client: status, headers"}
    waf: {at: [360, 130], kind: server, label: "waf: audit, error log"}
    shop: {at: [680, 130], kind: server, label: "shop: access log"}
  links:
    - client-waf
    - waf-shop
simulate:
  - caption: "At client: which status did the request get, after how many redirects? Did the TLS handshake even finish (curl -v, openssl s_client)?"
    send: [{from: client, to: waf, label: "request", color: "#1c7ed6"}]
  - caption: "At waf: is there an audit log entry for it? Which rules matched, in which field, and which status did waf send? A failed handshake shows in nginx's error log instead."
    send: [{from: waf, to: shop, label: "passed on?", color: "#e8590c"}]
  - caption: "At shop: did the request arrive, with which path and which forwarded headers, and what did the application answer?"
    send: [{from: shop, to: waf, label: "answer", color: "#2b8a3e"}]
  - caption: "The first place whose record differs from the plan is where to look closer."
```

### Read the audit log before the rules

ModSecurity writes one audit log entry for each transaction in which a rule matched, here as one line of JavaScript Object Notation (JSON) in `/var/log/nginx/modsec_audit.log`.

Each entry has the request (`transaction.request.uri`), the answer (`transaction.response.http_code`) and one message per rule that matched (`transaction.messages[]`), each with the rule's id and the data it matched, including the field: `ARGS:address` is the form field `address`. Rule 949110 is CRS's blocking evaluation: it appears when the anomaly score reached the threshold, 5 here (CRS documentation, Anomaly scoring).

The audit log tells you what happened; the configuration only tells you what someone meant to happen. Reading the entry first gives you three facts to look for in the configuration: the rule id, the field and the page. A request that has no entry is a fact too.

### Where exclusions live, and how wide they are

A rule exclusion tells CRS to skip something, so that a request a customer really sends isn't blocked. CRS documents two kinds (False positives and tuning). A **runtime** exclusion is a rule of your own with a condition and a `ctl:` action, such as `ctl:ruleRemoveTargetById=931130;ARGS:url`: "for this request, rule 931130 doesn't look at the field url". It must be loaded *before* the CRS rules.

A **configure-time** exclusion, such as `SecRuleUpdateTargetById`, changes a rule for every request, and must be loaded *after* them. CRS ships `REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf.example` and `RESPONSE-999-EXCLUSION-RULES-AFTER-CRS.conf.example` for the two.

An exclusion has three widths: which **rules** it takes out (one id, a range, or the whole engine with `ctl:ruleEngine=Off`), which **fields** (one argument, or all of them), and which **pages** (`@streq` matches one path exactly, `@beginsWith` every path that starts with it). `REQUEST_FILENAME` is the path without the query string (ModSecurity reference manual).

```show
title: "How wide is an exclusion?"
text: "Simulated. The three questions to ask of every exclusion."
simplifies: "One exclusion and one request; real files have dozens of each."
stage:
  nodes:
    req: {at: [40, 130], icon: "✉", label: request}
    page: {at: [260, 40], icon: "📄", label: "which pages?"}
    field: {at: [260, 220], icon: "🏷", label: "which fields?"}
    rules: {at: [500, 130], icon: "📜", label: "which rules?"}
    out: {at: [720, 130], kind: server, label: "scored or not"}
  links:
    - req-page
    - req-field
    - page-rules
    - field-rules
    - rules-out
simulate:
  - caption: "Pages: does the condition match this request's path? Read the operator and the path it is compared with."
    send: [{from: req, to: page, label: "path", color: "#1c7ed6"}]
  - caption: "Fields: which fields of the request does the exclusion name?"
    send: [{from: req, to: field, label: "field", color: "#1c7ed6"}]
  - caption: "Rules: which rules does it take out for this request?"
    send: [{from: page, to: rules, label: "ids", color: "#e8590c"}, {from: field, to: rules, label: "ids", color: "#e8590c", at: 0.3}]
  - caption: "What is left is scored as usual. The narrower each answer, the less an attacker gains from the exclusion."
    send: [{from: rules, to: out, label: "score", color: "#2b8a3e"}]
```

### What a browser checks in a certificate

A server proves its name with a certificate signed by a CA. A browser trusts a few root CAs, and roots rarely sign servers' certificates themselves: they sign an intermediate CA, which signs the servers'.

So the browser must build a chain, server certificate → intermediate → a root it trusts. TLS 1.3 puts the server's own certificate first in its Certificate message, and each one after it "SHOULD directly certify the one immediately preceding it" (Request for Comments (RFC) 8446 §4.4.2). nginx sends whatever is in the `ssl_certificate` file, server certificate first (nginx documentation, certificate chains).

A client also checks each certificate's dates and that the name it asked for is in the server's own. `openssl s_client -showcerts` prints each certificate the server sent, numbered from 0, with its subject (`s:`) and issuer (`i:`).

### What a proxy tells the application, and how a redirect works

Behind a proxy that ends TLS, the application's connection comes from the proxy, over plain HTTP. What the application should know about the customer, the proxy tells it in headers: the customer's address, the name that was asked for and the protocol. The last is `X-Forwarded-Proto: https`, "a de-facto standard header" for the protocol the client used to reach the proxy (Mozilla's web documentation; RFC 7239's `Forwarded: proto=` is the standard form). The application should believe such headers only from its own proxies, or any client could send them.

A redirect answer is a status such as 301 and a `Location` header naming the address to ask instead. A browser follows it, and gives up when one request has been redirected 20 times (Fetch standard, HTTP-redirect fetch): the "too many redirects" page. `curl -sI` without `-L` shows one answer at a time, so you can read where each `Location` points.

### Your tools

| Question | Tool | Where | What it prints |
|---|---|---|---|
| what does a customer get? | **client: a customer's visit** (`shop-visit`) | `client` | each request's final status and the redirects followed |
| does the WAF still block? | `waf-probe <path> <field>`, **client: the weekly scanner** | `client` | 403 if the WAF refused CRS's test value in that field |
| which searches are blocked? | `shop-search` | `client` | the searches that didn't get 200, and a count |
| what does a browser see? | `curl -v https://shop.pyite.lab/`, `openssl s_client -showcerts -CAfile /etc/pyite/root.crt` | `client` | the handshake, the certificates sent, the verdict |
| where does a redirect go? | `curl -sI <url>` | `client` | one answer: status and `Location` |
| what did the WAF decide? | **waf: the audit log** (`jq` on `modsec_audit.log`) | `waf` | path, status, rule ids and matched data |
| what does the WAF load? | **waf: what the WAF loads** | `waf` | the include list in order, and the exclusion files |
| how is the site set up? | **waf: the site in nginx**, `nginx -T` | `waf` | the server blocks, certificates and proxy headers |
| which certificates are on waf? | **waf: the files in /etc/nginx/tls** | `waf` | each file, how many certificates, subject and issuer |
| what reached the application? | **shop: what reached the application** | `shop` | peer, X-Forwarded-For, the forwarded protocol, path, answer |
| apply a change | `nginx -t && systemctl reload nginx` | `waf` | nginx checks the files, then reloads ModSecurity's rules too |

## Part 1 — Ticket 1: the checkout that says Forbidden

### Where to look

A WAF decides on each request by itself. Find one request that fails, and read what was decided about it before you read any configuration.

1. Reproduce it with **client: a customer's visit**. Which request gets 403?
2. Find that request in **waf: the audit log**. Write down the three facts: the page (`uri`), the rule ids and the field each one matched.
3. Read **waf: what the WAF loads**. Hold it against your three facts: what was meant to happen to this request, and what did?

```show
title: "One request, three records"
text: "Run 'client: a customer's visit' from Tests and watch what crosses the link to shop. A request the WAF refused never appears here."
live:
  link: shop:eth1
  filter: HTTP
  match: "GET|POST"
```

**Predict.** If the WAF had refused the request, which of the three records would have it: the customer's status, waf's audit log, the shop's access log?

**Task 1.** Let customers send their delivery address at checkout again, with ModSecurity still blocking at paranoia level 2 and CRS's test value still refused in every field of the checkout.

When it's done, **client: a customer's visit** shows `200 after 0 redirects  POST /checkout/delivery`, and `waf-probe /checkout/delivery address` still prints 403.

## Part 2 — Ticket 2: the page the scanner gets through

### Where to look

The same value gets two different answers. Compare the two requests before you look for a cause.

1. Reproduce it: **client: the weekly scanner, on the search page**, then the same on the checkout's address. Compare the two statuses, and what **waf: the audit log** has for each.
2. Read **waf: what the WAF loads**, and work out what applies to the request for `/search` and what applies to the other one.
3. Run **client: the 20 most common searches** now. Whatever you change must still let them pass; the audit log shows what a blocked request matched.

```show
title: "Two pages, one test value"
text: "Simulated. The same test value sent to two pages, and the records to compare."
simplifies: "Two pages; what waf does with each request is left for you to find."
stage:
  nodes:
    probe: {at: [40, 130], kind: host, label: "client: waf-probe"}
    waf: {at: [320, 130], kind: server, label: waf}
    shop: {at: [620, 130], kind: server, label: shop}
  links:
    - probe-waf
    - waf-shop
simulate:
  - caption: "Send the test value in the checkout's address. Note the status client gets, and what the audit log has."
    send: [{from: probe, to: waf, label: "checkout: /etc/passwd", color: "#1c7ed6"}]
  - caption: "Send the same value in a search. Note the same two things, and whether the request reached shop."
    send: [{from: probe, to: waf, label: "search: /etc/passwd", color: "#e8590c"}]
  - caption: "Put the two side by side. The first record that differs is where to look closer."
```

**Predict.** The scanner's request to the search page got through. Before you read the audit log: what do you expect it to say about that request, and about the same value sent to the checkout?

**Task 2.** Make the WAF refuse the scanner's test value on the search page, with customers' 20 most common searches still passing.

When it's done, `waf-probe /search q` prints `403 /search q=/etc/passwd`, and `shop-search` ends with `20 searches: 20 passed, 0 blocked (403)`.

## Part 3 — Ticket 3: the certificate the monitor likes

### Where to look

Two clients disagree about the same server. Find out how each one reached its verdict.

1. Reproduce it as a browser: **client: open the shop as a browser would**. Read the verdict, and the subject and issuer of the certificate.
2. **client: the certificates shop.pyite.lab sends**: write down each certificate's number, subject and issuer, and openssl's verdict. Which certificates does `client` trust?
3. **waf: the web team's monitor** says OK. Read how it decides (`cat /usr/local/bin/shop-monitor`). Then read **waf: the files in /etc/nginx/tls** and **waf: the site in nginx**.

```show
title: "Building the chain"
text: "Simulated. The chain a client builds from the server's certificate to a root it trusts."
simplifies: "One intermediate; some public CAs use two."
stage:
  nodes:
    leaf: {at: [40, 130], icon: "📄", label: "shop.pyite.lab"}
    inter: {at: [320, 130], icon: "📄", label: "Intermediate CA"}
    root: {at: [600, 130], icon: "⚓", label: "Root CA (trusted)"}
  links:
    - leaf-inter
    - inter-root
simulate:
  - caption: "Certificate 0 is the server's own. The client checks its name and its dates, and reads which CA signed it (its issuer)."
    send: [{from: leaf, to: inter, label: "issuer?", color: "#1c7ed6"}]
  - caption: "The client repeats the step for the issuer: its dates, its signature, and who signed it in turn."
    send: [{from: inter, to: root, label: "issuer?", color: "#e8590c"}]
  - caption: "The chain ends at a root the client trusts already. If any step fails, the client refuses, and its message says which step it was."
```

**Predict.** The monitor and a browser give different verdicts on the same server, at the same moment. Name three things a client checks in a certificate. Which of them could come out differently for two clients?

**Task 3.** Make a browser that trusts only the lab's root CA accept shop.pyite.lab's certificate, without changing `client` and with the certificate `ca` issued for the shop.

When it's done, `openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -verify_return_error -CAfile /etc/pyite/root.crt` on `client` ends with `Verify return code: 0 (ok)`, and `curl https://shop.pyite.lab/` gets 200.

## Part 4 — Ticket 4: the login that never loads

### Where to look

A redirect loop is two answers that each send the client to the other, or one that sends it back to itself. Read each answer on its own.

1. Reproduce it with **client: a customer's visit**: which pages end at 301 after 5 redirects?
2. **client: the login page, one redirect at a time**: over HTTP, then over HTTPS, without following. Where does each `Location` point? Who sent each answer, `waf` or `shop`? **shop: what reached the application** logs every answer the shop gave.
3. Read the shop's log line for the HTTPS request: peer, forwarded address, `proto`, path and answer. Is each field what you expect for this request? Then read `/etc/shop/shop.conf`, and how `waf` passes requests on (**waf: the site in nginx**).

```show
title: "Who sends the client back?"
text: "Simulated. One request for the login page through the proxy, and the answers to read one by one."
simplifies: "One page and one proxy; the cookie and the HSTS header are left out."
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    waf: {at: [360, 130], kind: server, label: "waf: TLS ends here"}
    shop: {at: [680, 130], kind: server, label: "shop: the application"}
  links:
    - client-waf
    - waf-shop
simulate:
  - caption: "client asks for https://shop.pyite.lab/login. waf ends the TLS session and passes the request on, over plain HTTP."
    send: [{from: client, to: waf, label: "GET /login (TLS)", color: "#1c7ed6"}, {from: waf, to: shop, label: "GET /login (HTTP)", color: "#1c7ed6", at: 0.4}]
  - caption: "shop answers, and its access log keeps one line about what it received and what it answered."
    send: [{from: shop, to: waf, label: "200 or 301?", color: "#e8590c"}]
  - caption: "Read the status and the Location before you follow anything. A browser follows by itself, and stops after 20 redirects."
    send: [{from: waf, to: client, label: "answer + Location", color: "#e8590c"}]
```

**Predict.** The browser is redirected again and again. Which machine do you think sends the redirect, the proxy or the application, and to which address does it point?

**Task 4.** Let customers open the login page and their account again, with the shop still requiring HTTPS for both, believing only `waf`, and with port 80 still redirecting and HSTS still sent.

When it's done, **client: a customer's visit** shows `200 after 0 redirects` for `GET /login`, `POST /login` and `GET /account`, and the shop's log shows `proto=https` for them.

## Implementation notes

- **Where exclusions go, in ModSecurity v3.** CRS documents that runtime exclusions must come before the CRS rules and configure-time ones after them, or "they may not work". With libmodsecurity 3.0.18 and CRS 4.25.2 in this lab, a runtime exclusion without a phase placed after the rules, and a `SecRuleUpdateTargetById` placed before them, both still took effect (measured when this lab was built). Keep to the documented order anyway: other engines and other versions may not be as forgiving.
- **A rule exclusion is read once, at reload.** nginx reads ModSecurity's rules when it starts or reloads; `nginx -t` checks them first, and a syntax error stops the reload, leaving the old rules running.
- **The paranoia level is set in crs-setup.conf.** Rule 900000 sets `tx.blocking_paranoia_level=2`, after CRS's commented example. At paranoia level 2, ordinary text that customers type, with `--` or `#` in it for example, can match the Structured Query Language (SQL) injection rules of the 942 family; the audit log names the rule and the field for each (measured).
- **The lab's certificates.** `ca` makes a new root (10 years) and intermediate (5 years) at every start; `waf` makes its key on start, sends a certificate request to `ca` and gets back a 90-day certificate for shop.pyite.lab. Like a public CA, the lab's CA publishes its own certificates on its web site.
- **Every ticket's check runs from client.** Each one tests its own ticket only, so you can close them in any order.

## Summary

- You worked four tickets from the symptom to the cause and closed each one without weakening a control.
- Follow one recognizable request through every place that decides something, and stop at the first record that differs from the plan.
- The customer's status, the WAF's audit log and the shop's access log each keep their own record of the same request.
- The audit log says what happened, and the configuration says only what someone meant to happen. Read the log first: the rule, the field and the page.
- Ask three questions of every exclusion: which pages, which fields, which rules?
- A client checks a certificate by building a chain from the server's own certificate to a root it trusts.
- Behind a proxy that ends TLS, the application knows about the customer's connection only what the proxy tells it.
- Read redirects one answer at a time, without following them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Audit log entry | ModSecurity's record of one transaction: the request, the answer, and each rule that matched with its data | Concepts for this lab |
| Runtime exclusion | A rule of the site's own that changes CRS's rules for the requests it matches | Concepts for this lab |
| Configure-time exclusion | A change to a rule for every request, made when the rules are loaded | Concepts for this lab |
| Certificate chain | The server's certificate, the CA that signed it, and so on up to a trusted root | Concepts for this lab |
| Trust store | The root certificates a client trusts already | Scenario |
| Forwarded header | A header in which a proxy tells the application about the customer's connection | Concepts for this lab |
| Redirect | An answer that names another address to ask instead | Concepts for this lab |
| Test value | A harmless string that CRS's own guide uses to check that the WAF answers 403 | What's real here, and what isn't |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check websec-troubleshooting
```

## Further consideration

1. All four tickets reached the shop's customers or its security team first. Which tests would you run after every change to a site like this, and from where?
2. Who should review a change to a WAF or to a certificate before it goes live, and what should they be shown?
3. The change log had one line per change. What would each line need so that the next person can match a symptom with a change in minutes?
4. What would change if a second proxy were added in front of `waf`? Think about the logs, the certificates and the headers `X-Forwarded-Proto` and `X-Forwarded-For`.

## Reference

- [CRS documentation: Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/): rule 949110, the inbound threshold (Concepts)
- [CRS documentation: Paranoia levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/): blocking paranoia level (Scenario, Implementation notes)
- [CRS documentation: False positives and tuning](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/): runtime and configure-time exclusions, their placement, the two example files, `ctl:ruleRemoveTargetById` (Concepts, Implementation notes)
- [CRS documentation: Installation](https://coreruleset.org/docs/1-getting-started/1-1-crs-installation/): "Verifying that the CRS is active", the `/etc/passwd` test value and the expected 403 (Scenario, Part 2)
- [CRS 4.25.2 `crs-setup.conf.example`](https://raw.githubusercontent.com/coreruleset/coreruleset/v4.25.2/crs-setup.conf.example): `tx.blocking_paranoia_level` (Implementation notes)
- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)): `REQUEST_FILENAME`, `SecRuleEngine`, `SecAuditLogFormat`, `ctl` (Concepts)
- [nginx: Configuring HTTPS servers, SSL certificate chains](https://nginx.org/en/docs/http/configuring_https_servers.html#chains): certificate order in the file; `openssl s_client -showcerts` (Concepts, Part 3)
- [nginx: ngx_http_ssl_module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html): `ssl_certificate` (Part 3)
- [nginx: ngx_http_proxy_module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html): `proxy_set_header` (Part 4)
- [RFC 8446 §4.4.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.4.2): the order of the certificate list, the trust anchor that may be left out (Concepts); RFC 8446 is now obsoleted by RFC 9846
- [RFC 5280 §6](https://www.rfc-editor.org/rfc/rfc5280.html#section-6): certification path validation (Concepts)
- [MDN: X-Forwarded-Proto](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Forwarded-Proto): the de-facto header and its standard form (Concepts)
- [RFC 7239](https://www.rfc-editor.org/rfc/rfc7239.html): the `Forwarded` header and its `proto` parameter (Concepts)
- [Fetch standard: HTTP-redirect fetch](https://fetch.spec.whatwg.org/#http-redirect-fetch): a network error after 20 redirects (Concepts)
- [RFC 9110 §15.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4): redirection status codes and `Location` (Concepts)
- [RFC 6797](https://www.rfc-editor.org/rfc/rfc6797.html): HTTP Strict Transport Security (Scenario)
- [OpenSSL: openssl-s_client](https://docs.openssl.org/3.5/man1/openssl-s_client/): `-showcerts`, `-CAfile`, `-verify_return_error`, `-servername` (Concepts, Part 3)
