# Web security troubleshooting

## Before you start

- `websec-waf-detect`, `websec-waf-block` and `websec-waf-tuning`: ModSecurity's audit log, the Core Rule Set's anomaly score and paranoia levels, and rule exclusions that remove one rule from one field on one page.
- `websec-tls-terminate`: Transport Layer Security (TLS) at the reverse proxy, the redirect from the Hypertext Transfer Protocol (HTTP) to HTTPS (HTTP over TLS), HTTP Strict Transport Security (HSTS), and the plain-HTTP leg behind the proxy.
- `hardening-crypto-tls-certificates`: a private certificate authority, a server certificate and the chain between them.

## Scenario

The shop at shop.pyite.lab finished its security work a week ago. Its front door, `waf`, ends HTTPS and runs a web application firewall (WAF): ModSecurity with the OWASP Core Rule Set (CRS), blocking at paranoia level 2 after a month of tuning in detection only. This week four tickets came in. The change log says only: "Monday: WEB-231, the search page's false positives fixed", "Tuesday: shop release 4.2, the new checkout", "Wednesday: shop.pyite.lab's yearly certificate renewal", "Thursday: the shop now requires HTTPS for logins and the account".

1. **Ticket 1, sales:** "Since Tuesday some customers can't finish their order: when they send their delivery address they get 'Forbidden'. The tuning last month fixed exactly this."
2. **Ticket 2, security:** "This week's scan says the WAF lets its test value through on the search page, and on no other page."
3. **Ticket 3, support:** "Since Wednesday customers' browsers say the shop's certificate isn't trusted. Our monitor says everything is fine."
4. **Ticket 4, support:** "Since Thursday nobody can log in: the browser says the page redirects too many times."

| Node | Address | Role |
|---|---|---|
| `client` | 203.0.113.10 | a customer's computer; its trust store holds the lab's root CA only, as a browser holds the roots it ships with |
| `ca` | 203.0.113.5 | the lab's certificate authority (CA), ca.pyite.lab: a root CA and an intermediate CA that signs the servers' certificates |
| `sw1` | none | one local area network (LAN), a bridge standing in for the internet |
| `waf` | 203.0.113.80, 192.168.30.1 | shop.pyite.lab: nginx with TLS on port 443, a redirect on port 80, ModSecurity 3.0.18 and CRS 4.25.2 |
| `shop` | 192.168.30.10 | the application, on its own network behind `waf`; a stand-in that answers each request with what reached it |

You may change anything on `waf` and `shop`. `client` stands for every customer, and `ca` for a public CA: read them, but don't change them. You may not close a ticket by weakening a control:

- ModSecurity keeps blocking (`SecRuleEngine On`) at paranoia level 2, and an exclusion still removes one rule from one field on one page, never the WAF from a page.
- The shop keeps requiring HTTPS for `/login` and `/account`, and believes forwarded headers from `waf` only.
- Port 80 keeps redirecting to HTTPS, and HTTPS keeps sending HSTS for two years.
- shop.pyite.lab keeps the certificate `ca` issued for it.

### What's real here, and what isn't

- **The WAF, the TLS and the redirects are real.** nginx, ModSecurity and CRS decide every request as in the `waf` series, and the certificates are real X.509 certificates made with OpenSSL. The checks test from outside, from `client`.
- **The shop is a stand-in.** It has no pages and no flaws: it answers every request with one line saying what reached it, and logs it. Only its HTTPS setting (`/etc/shop/shop.conf`) does anything.
- **The tools carry the CA's full bundle.** `shop-visit`, `shop-search` and `waf-probe` on `client` trust the root and the intermediate, like the web team's monitor, so they test the WAF and the shop, not the certificate. A browser on `client` is `curl` without `--cacert`, or `openssl s_client`.
- **The scanner's test value is CRS's own.** `waf-probe` sends `/etc/passwd` in one field, the value CRS's installation guide uses to check that the WAF answers 403. It is a test value, not an attack.
- **The tickets and the change log are a story.** The people, the ticket numbers and the dates are invented.

## Concepts for this lab

This lab teaches no new protocol. It adds a way to work when a request to a protected web site gives the wrong answer: follow that one request through every component that could change it, and find the first one whose answer differs from what the plan says.

### Follow one request through three places

A customer's request to the shop passes three places that each decide something. `client` builds the request and checks the server's certificate. `waf` ends the TLS session, lets ModSecurity score the request and passes it on, or answers 403 itself. `shop` gets what `waf` passed on, with headers that tell it about the customer. Each place keeps its own record: `client` sees the status and the headers it got, `waf` writes the audit log and nginx's error log, `shop` writes its access log.

So the method is to send one request you can recognise and read all three records for it, in order. If the audit log has an entry with a 403, the WAF decided. If the shop's log has the request, it got through, and the answer came from the application. If nothing reached `waf`'s logs, the request failed before it, at TLS or in the network.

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

ModSecurity writes one audit log entry for each transaction in which a rule matched, here as one line of JavaScript Object Notation (JSON) in `/var/log/nginx/modsec_audit.log`. Each entry has the request (`transaction.request.uri`), the answer (`transaction.response.http_code`) and one message per rule that matched (`transaction.messages[]`), each with the rule's id and the data it matched, including the field: `ARGS:address` is the form field `address`. Rule 949110 is CRS's blocking evaluation: it appears when the anomaly score reached the threshold, 5 here (CRS documentation, Anomaly scoring).

The audit log tells you what happened; the configuration only tells you what someone meant to happen. Reading the entry first gives you three facts to look for in the configuration: the rule id, the field and the page. An entry that should be there and isn't is a fact too: a request that matched nothing, or a rule that never ran.

### Where exclusions live, and how wide they are

A rule exclusion tells CRS to skip something, so that a request a customer really sends isn't blocked. CRS documents two kinds (False positives and tuning). A **runtime** exclusion is a rule of your own with a condition and a `ctl:` action, such as `ctl:ruleRemoveTargetById=931130;ARGS:url`: "for this request, rule 931130 doesn't look at the field url". It must be loaded *before* the CRS rules. A **configure-time** exclusion, such as `SecRuleUpdateTargetById`, changes a rule for every request, and must be loaded *after* them. CRS ships `REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf.example` and `RESPONSE-999-EXCLUSION-RULES-AFTER-CRS.conf.example` for the two.

An exclusion has three widths, and each can be too wide: which **rules** it takes out (one id, a range, or the whole engine with `ctl:ruleEngine=Off`), which **fields** (one argument, or all of them), and which **pages** (`@streq` matches one path exactly, `@beginsWith` every path that starts with it). `REQUEST_FILENAME` is the path without the query string (ModSecurity reference manual).

```show
title: "How wide is an exclusion?"
text: "Simulated. The three questions to ask of every exclusion, and what each answer lets through."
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
  - caption: "Pages: does the condition match this request's path? @streq /search is one page; @beginsWith /search is every path that starts so."
    send: [{from: req, to: page, label: "path", color: "#1c7ed6"}]
  - caption: "Fields: does the exclusion name one argument (ARGS:q) or none, so every field of the request?"
    send: [{from: req, to: field, label: "field", color: "#1c7ed6"}]
  - caption: "Rules: one rule id, a range of ids, or ruleEngine=Off, which stops every rule for the whole request."
    send: [{from: page, to: rules, label: "ids", color: "#e8590c"}, {from: field, to: rules, label: "ids", color: "#e8590c", at: 0.3}]
  - caption: "What is left is scored as usual. The narrower each answer, the less an attacker gains from the exclusion."
    send: [{from: rules, to: out, label: "score", color: "#2b8a3e"}]
```

### What a browser checks in a certificate

A server proves its name with a certificate signed by a CA. A browser trusts a few root CAs, and roots rarely sign servers' certificates themselves: they sign an intermediate CA, which signs the servers'. So the browser must build a chain, server certificate → intermediate → a root it trusts. It can do that only if it has the intermediate, and the server is meant to send it: TLS 1.3 puts the server's own certificate first in its Certificate message, and each one after it "SHOULD directly certify the one immediately preceding it" (Request for Comments (RFC) 8446 §4.4.2). nginx sends whatever is in the `ssl_certificate` file, server certificate first (nginx documentation, certificate chains).

A client that already holds the intermediate builds the chain without the server's help. nginx's documentation notes that browsers usually store intermediates they have met before, so a missing one may show for some customers and not others. `openssl s_client -showcerts` prints each certificate the server sent, numbered from 0, with its subject (`s:`) and issuer (`i:`).

### How the application learns the customer used HTTPS

Behind a proxy that ends TLS, the application's connection comes from the proxy, over plain HTTP. If the application must know how the customer connected, for instance to send plain-HTTP visitors to HTTPS, the proxy tells it in a header: `X-Forwarded-Proto: https`, "a de-facto standard header" for the protocol the client used to reach the proxy (Mozilla's web documentation; RFC 7239's `Forwarded: proto=` is the standard form). The application should believe it only from its own proxies, or any client could send it.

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

"Some customers" is worth reading: a WAF decides on the content of each request, so what differs between customers who can and can't order is probably what they typed.

1. Reproduce it with **client: a customer's visit**. Which request gets 403?
2. Find that request in **waf: the audit log**. Write down the three facts: the page (`uri`), the rule ids and the field each one matched.
3. Read **waf: what the WAF loads**. Which exclusion was written for this field? Does it apply to the request in that entry?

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

A scanner that finds a gap on one page only points at something that applies to that page only. On the WAF, that is an exclusion.

1. Reproduce it: **client: the weekly scanner, on the search page**, then the same on the checkout's address. Compare the two statuses, and what **waf: the audit log** has for each.
2. Read every exclusion in **waf: what the WAF loads** whose condition could match `/search`. For each, answer the three questions of the Concepts card: which pages, which fields, which rules.
3. The exclusion was written for a reason: the change log says customers' searches were blocked. Run **client: the 20 most common searches** now, and remember that whatever you change must still let them pass. The audit log shows what a blocked search matched, once there is an entry for it.

```show
title: "Two pages, one test value"
text: "Simulated. The same test value sent to two pages, and the question to ask where the answers differ."
simplifies: "Two pages and one exclusion file; the CRS rules between them are left out."
stage:
  nodes:
    probe: {at: [40, 130], kind: host, label: "client: waf-probe"}
    waf: {at: [320, 130], kind: server, label: waf}
    excl: {at: [320, 260], icon: "📜", label: "exclusions"}
    shop: {at: [620, 130], kind: server, label: shop}
  links:
    - probe-waf
    - waf-excl
    - waf-shop
simulate:
  - caption: "The test value in the checkout's address: CRS's rules score it, the audit log has an entry, and client gets 403."
    send: [{from: probe, to: waf, label: "checkout: /etc/passwd", color: "#1c7ed6"}]
  - caption: "The same value in a search. If it reaches shop, ask which exclusion matched this path, and what it took out."
    send: [{from: probe, to: waf, label: "search: /etc/passwd", color: "#e8590c"}, {from: waf, to: excl, label: "matches?", color: "#e8590c", at: 0.4}]
  - caption: "Is the answer 'one rule, one field', or more than the search needed? The narrowest exclusion that lets customers' searches pass is the right one."
```

**Predict.** The scanner's request to the search page got through. Before you read the audit log: what would an entry for it tell you, and what would its absence tell you?

**Task 2.** Make the WAF refuse the scanner's test value on the search page, with customers' 20 most common searches still passing.

When it's done, `waf-probe /search q` prints `403 /search q=/etc/passwd`, and `shop-search` ends with `20 searches: 20 passed, 0 blocked (403)`.

## Part 3 — Ticket 3: the certificate the monitor likes

### Where to look

When two clients disagree about the same certificate, compare what each one has, not just what each one says.

1. Reproduce it as a browser: **client: open the shop as a browser would**. Read the verdict, and the subject and issuer of the certificate.
2. **client: the certificates shop.pyite.lab sends**: how many does the server send, and does each issuer appear as the subject of the next one, up to a certificate `client` trusts?
3. **waf: the web team's monitor** says OK. Which CA bundle does it use (`cat /usr/local/bin/shop-monitor`), and which certificates are in it? Compare with **waf: the files in /etc/nginx/tls** and with what nginx is told to send (**waf: the site in nginx**).

```show
title: "Building the chain"
text: "Simulated. The chain a client must build from the server's certificate to a root it trusts, and where each link can come from."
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
  - caption: "Certificate 0 is the server's own. Its issuer names the CA that signed it: the client needs that CA's certificate next."
    send: [{from: leaf, to: inter, label: "issuer?", color: "#1c7ed6"}]
  - caption: "The next certificate can come from the server's list, or from the client's own store. Which of the two has it, for a browser and for the monitor?"
    send: [{from: inter, to: root, label: "issuer?", color: "#e8590c"}]
  - caption: "The chain ends at a certificate the client trusts already. If a link is missing, openssl says 'unable to get local issuer certificate' and a browser warns."
```

**Predict.** The monitor and a browser trust the same root. What could make them give different verdicts on the same server, at the same moment?

**Task 3.** Make a browser that trusts only the lab's root CA accept shop.pyite.lab's certificate, without changing `client` and with the certificate `ca` issued for the shop.

When it's done, `openssl s_client -connect shop.pyite.lab:443 -servername shop.pyite.lab -verify_return_error -CAfile /etc/pyite/root.crt` on `client` ends with `Verify return code: 0 (ok)`, and `curl https://shop.pyite.lab/` gets 200.

## Part 4 — Ticket 4: the login that never loads

### Where to look

A redirect loop is two answers that each send the client to the other, or one that sends it back to itself. Read each answer on its own.

1. Reproduce it with **client: a customer's visit**: which pages end at 301 after 5 redirects?
2. **client: the login page, one redirect at a time**: over HTTP, then over HTTPS, without following. Where does each `Location` point? Who sent each answer, `waf` or `shop`? **shop: what reached the application** logs every answer the shop gave.
3. Read the shop's log line for the HTTPS request: what does it believe about the customer's connection (`proto`), and where does it get that belief? Compare with `/etc/shop/shop.conf` and with the headers `waf` adds (**waf: the site in nginx**).

```show
title: "Who sends the client back?"
text: "Simulated. A request for a page that needs HTTPS, through a proxy that ends TLS, and the answers to read one by one."
simplifies: "One page and one proxy; the cookie and the HSTS header are left out."
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    waf: {at: [360, 130], kind: server, label: "waf: TLS ends here"}
    shop: {at: [680, 130], kind: server, label: "shop: requires HTTPS"}
  links:
    - client-waf
    - waf-shop
simulate:
  - caption: "client asks for https://shop.pyite.lab/login. waf ends the TLS session and passes the request on, over plain HTTP, with the headers it is told to add."
    send: [{from: client, to: waf, label: "GET /login (TLS)", color: "#1c7ed6"}, {from: waf, to: shop, label: "GET /login (HTTP) + headers", color: "#1c7ed6", at: 0.4}]
  - caption: "shop decides from what it was told: did this customer come over HTTPS? Its log line says what it believed (proto)."
    send: [{from: shop, to: waf, label: "200 or 301?", color: "#e8590c"}]
  - caption: "A 301 to the very address the client just asked for starts the loop again; a browser stops after 20."
    send: [{from: waf, to: client, label: "answer + Location", color: "#e8590c"}]
```

**Predict.** The customer asked over HTTPS, and the shop redirects requests that didn't come over HTTPS. Which of the two could be wrong about how the customer connected?

**Task 4.** Let customers open the login page and their account again, with the shop still requiring HTTPS for both, believing only `waf`, and with port 80 still redirecting and HSTS still sent.

When it's done, **client: a customer's visit** shows `200 after 0 redirects` for `GET /login`, `POST /login` and `GET /account`, and the shop's log shows `proto=https` for them.

## Implementation notes

- **Where exclusions go, in ModSecurity v3.** CRS documents that runtime exclusions must come before the CRS rules and configure-time ones after them, or "they may not work". With libmodsecurity 3.0.18 and CRS 4.25.2 in this lab, a runtime exclusion without a phase placed after the rules, and a `SecRuleUpdateTargetById` placed before them, both still took effect (measured when this lab was built). Keep to the documented order anyway: other engines and other versions may not be as forgiving.
- **A rule exclusion is read once, at reload.** nginx reads ModSecurity's rules when it starts or reloads; `nginx -t` checks them first, and a syntax error stops the reload, leaving the old rules running.
- **The paranoia level is set in crs-setup.conf.** Rule 900000 sets `tx.blocking_paranoia_level=2`, after CRS's commented example. At paranoia level 2, ordinary text that customers type, such as a search with `--` in it or an address with `#` or a comma, can match the Structured Query Language (SQL) injection rules of the 942 family; the audit log names the rule and the field for each (measured).
- **The lab's certificates.** `ca` makes a new root (10 years) and intermediate (5 years) at every start; `waf` makes its key on start, sends a certificate request to `ca` and gets back a 90-day certificate for shop.pyite.lab, alone, as many public CAs return it with the chain in a separate file. The intermediate is published at http://ca.pyite.lab/intermediate.crt.
- **Every check runs from client.** It uses the tools' CA bundle where the ticket is not about the certificate, so each ticket can be closed in any order.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check websec-troubleshooting
```

## Further consideration

1. A WAF's tuning depends on the application's pages and fields. How would you make every application release run the WAF's own tests (normal traffic and CRS's test value) before it goes live?
2. How would you review a WAF's exclusion file so that every entry is as narrow as the false positive it was written for, and stays so?
3. A monitor said OK while customers saw warnings. What should a certificate monitor trust, so that it sees what the least helpful client sees?
4. What would change if a second proxy were added in front of `waf`: which one should set `X-Forwarded-Proto` and `X-Forwarded-For`, and which should the shop believe?

## Reference

- [CRS documentation: Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/): rule 949110, the inbound threshold (Concepts)
- [CRS documentation: Paranoia levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/): blocking paranoia level (Scenario, Implementation notes)
- [CRS documentation: False positives and tuning](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/): runtime and configure-time exclusions, their placement, the two example files, `ctl:ruleRemoveTargetById` (Concepts, Implementation notes)
- [CRS documentation: Installation](https://coreruleset.org/docs/1-getting-started/1-1-crs-installation/): "Verifying that the CRS is active", the `/etc/passwd` test value and the expected 403 (Scenario, Part 2)
- [CRS 4.25.2 `crs-setup.conf.example`](https://raw.githubusercontent.com/coreruleset/coreruleset/v4.25.2/crs-setup.conf.example): `tx.blocking_paranoia_level` (Implementation notes)
- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)): `REQUEST_FILENAME`, `SecRuleEngine`, `SecAuditLogFormat`, `ctl` (Concepts)
- [nginx: Configuring HTTPS servers, SSL certificate chains](https://nginx.org/en/docs/http/configuring_https_servers.html#chains): the server certificate before the intermediates in one file; browsers that store intermediates; `openssl s_client -showcerts` (Concepts, Part 3)
- [nginx: ngx_http_ssl_module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html): `ssl_certificate` (Part 3)
- [nginx: ngx_http_proxy_module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html): `proxy_set_header` (Part 4)
- [RFC 8446 §4.4.2](https://www.rfc-editor.org/rfc/rfc8446#section-4.4.2): the order of the certificate list, the trust anchor that may be left out (Concepts); RFC 8446 is now obsoleted by RFC 9846
- [RFC 5280 §6](https://www.rfc-editor.org/rfc/rfc5280#section-6): certification path validation (Concepts)
- [MDN: X-Forwarded-Proto](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Forwarded-Proto): the de-facto header and its standard form (Concepts)
- [RFC 7239](https://www.rfc-editor.org/rfc/rfc7239): the `Forwarded` header and its `proto` parameter (Concepts)
- [Fetch standard: HTTP-redirect fetch](https://fetch.spec.whatwg.org/#http-redirect-fetch): a network error after 20 redirects (Concepts)
- [RFC 9110 §15.4](https://www.rfc-editor.org/rfc/rfc9110#section-15.4): redirection status codes and `Location` (Concepts)
- [RFC 6797](https://www.rfc-editor.org/rfc/rfc6797): HTTP Strict Transport Security (Scenario)
- [OpenSSL: openssl-s_client](https://docs.openssl.org/3.3/man1/openssl-s_client/): `-showcerts`, `-CAfile`, `-verify_return_error`, `-servername` (Concepts, Part 3)
