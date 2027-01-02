# Security headers at the front door

## Introduction

**What they are.** Transport Layer Security (TLS) protects a web page on its way to the browser. What
the browser then does with the page is a second question: may another site show it inside a frame,
may the browser guess that a file is a script, which scripts may run on it? A server answers with
**security headers**, instructions in the response that the browser carries out. They protect nothing
on the server, so nothing fails there when one is missing, and nobody notices.

**The story so far.** `websec-primer` showed why a script inside a site's own page runs with all that
site's rights. The `tls` series then put HTTP Secure (HTTPS) and HTTP Strict Transport Security
(HSTS) on the shop's proxy (`websec-tls-terminate`), chose its TLS policy (`websec-tls-policy`) and
automated its certificate (`websec-tls-acme`).

**Where they came from.** Several of these headers began as one browser's answer to one attack, and
were written into a standard later. X-Frame-Options came from Internet Explorer 8 as a defense against
clickjacking, and Request for Comments (RFC) 7034 wrote down in 2013 what browsers did ([RFC 7034
§1](https://www.rfc-editor.org/rfc/rfc7034.html#section-1)). The Content Security Policy (CSP) was
a Mozilla prototype that shipped in Firefox before any specification existed ([Mozilla Security Blog,
2013](https://blog.mozilla.org/security/2013/06/11/content-security-policy-1-0-lands-in-firefox/)).
The folds in "Concepts for this lab" and Part 4 tell both stories.

**Where this lab fits.** This is the last lab of the `tls` series, after `websec-tls-acme`. You move
the shop's security headers to one file on the proxy, meet the ways nginx drops them, and roll out a
CSP report-only first. `websec-troubleshooting` then hides faults in the web application firewall (WAF) and TLS setups.

## Before you start

- `websec-tls-terminate`, `websec-tls-policy` and `websec-tls-acme`: waf serves `shop.pyite.lab` over Hypertext Transfer Protocol Secure (HTTPS) with a 24-hour certificate from the Automatic Certificate Management Environment (ACME), redirects plain HTTP, sends HTTP Strict Transport Security (HSTS) for two years, and guards the admin page's user list with alice's client certificate. This lab starts there. You should know what a redirect and a response header are, and how one nginx file includes another.

## Scenario

Transport Layer Security (TLS) protects the shop's answers on their way to alice's browser. What the browser then *does* with an answer is a second question: may another site show the shop inside a frame, may the browser guess that a file is a script, which address does it tell other sites alice came from, which scripts may run on the shop's pages?

A server answers these with response headers, instructions the browser follows for that page. Juice Shop sends a few of them itself, and only on the answers it produces. waf answers some requests on its own, such as the user list's 403, and those carry nothing but HSTS.

In this lab you move the shop's security headers to one file on waf, so every answer carries them once, whoever produced it. On the way you meet the two ways nginx's `add_header` quietly drops headers. Last, you roll out a Content Security Policy (CSP) the way it is meant to be rolled out: first as a policy the browser only reports on, then enforcing only what the shop can take.

| Node | Interface | Address | Role |
|---|---|---|---|
| `client` | eth1 | `192.168.1.10/24` | alice's computer; curl stands in for her browser and prints the headers it gets |
| `fw1` | eth4 | `192.168.10.1` | lets anyone reach waf on 80 and 443 |
| `waf` | eth1 / eth2 | `192.168.10.10/24` / `192.168.20.1/24` | nginx 1.30.9 at `shop.pyite.lab`; every security header in this lab is set here |
| `shop` | eth1 | `192.168.20.10/24` | Juice Shop 20.5.0 on port 3000, behind waf |

The others (`auditor`, `ca`) are as in `websec-tls-acme` and take no part.

## Concepts for this lab

### A response header is an instruction the browser carries out

**The gist:** a security header protects nothing on the server. It tells the browser what not to do with this answer. That makes headers cheap to send and easy to lose: nothing fails on the server when one is missing, so nobody notices.

Why leave the job to the browser? No standard states a reason, but the effect is plain: only the browser sees the whole situation. The server answers one request at a time; it can't see that its page sits in another site's frame, or what address the browser is about to send elsewhere. So the server states its wishes and the browser, which works for alice, carries them out. A site that says nothing gets the browser's own defaults.

Each is defined in a Request for Comments (RFC), a World Wide Web Consortium (W3C) document or the Fetch Standard, and the Open Worldwide Application Security Project (OWASP) recommends values for them in its HTTP Headers Cheat Sheet. The ones this lab sets, and what each stops:

| Header | What it tells the browser | What it stops | Defined in |
|---|---|---|---|
| `Strict-Transport-Security` | use only HTTPS for this name for `max-age` seconds | a plain-HTTP request someone on the path can read or answer | RFC 6797 |
| `X-Content-Type-Options: nosniff` | don't run a script or apply a stylesheet unless its `Content-Type` says it is one | a file served as text being run as a script | Fetch Standard §3.6 |
| `X-Frame-Options` | whether other sites may show this page in a frame | **clickjacking**: the shop's page shown invisibly over another site's, so alice's clicks land on the shop | RFC 7034 |
| `Content-Security-Policy` | where the page may load scripts, styles, images and frames from, and who may frame it | scripts and content from places the shop never chose; framing (`frame-ancestors`) | W3C CSP Level 3 |
| `Referrer-Policy` | how much of the current address to send in `Referer` when alice follows a link or the page loads something | the shop's paths and query strings leaking to other sites | W3C Referrer Policy |
| `Cache-Control: no-store` | don't keep a copy of this answer | a user list left in a shared cache or on disk | OWASP HTTP Headers Cheat Sheet |

`nosniff` is about Multipurpose Internet Mail Extensions (MIME) sniffing: a browser guessing a file's type from its content instead of trusting its `Content-Type`.

**Clickjacking** shows why a header was needed. Sites first defended themselves with scripts that refused to run inside a frame, and those scripts could be defeated ([Microsoft, IE8 Security Part VII](https://learn.microsoft.com/en-us/archive/blogs/ie/ie8-security-part-vii-clickjacking-defenses)). With X-Frame-Options, a page says that it may not be framed, and the browser enforces that before the page is shown, so there is no script to defeat.

<details class="deeper"><summary>Going deeper: clickjacking and X-Frame-Options</summary>

The security researchers Robert Hansen and Jeremiah Grossman gave a talk on clickjacking while Internet Explorer 8 was being developed. Sites defended themselves with scripts that refused to run inside a frame, and those scripts could be defeated. So Microsoft added a header to that browser, X-Frame-Options, that a page uses to say it may not be framed ([Microsoft, IE8 Security Part VII](https://learn.microsoft.com/en-us/archive/blogs/ie/ie8-security-part-vii-clickjacking-defenses)). Many browser vendors introduced it in 2009 and 2010, not all in exactly the same way, and RFC 7034 wrote down what they did in 2013 ([RFC 7034 §1](https://www.rfc-editor.org/rfc/rfc7034.html#section-1)).

</details>

<details class="deeper"><summary>Going deeper: why browsers sniff, and what nosniff changes</summary>

Many servers send a `Content-Type` that doesn't match the file, so browsers have long looked at the content too. A browser that decides a file is a type the server never meant can run it with more privileges than intended (MIME Sniffing Standard §1). With `nosniff`, a request for a script is blocked unless its type is a JavaScript type, and a request for a stylesheet unless it is `text/css` (Fetch §3.6.1). That is also why the OWASP cheat sheet pairs it with setting `Content-Type` correctly everywhere.

The worst case is a site that lets people upload files. The server believes a file is a picture, the browser decides it is a web page, and the script inside it runs as the site. The standard's algorithm comes from research by Adam Barth, Juan Caballero and Dawn Song, and it tries to balance the two needs: old sites must keep working, and the guess must not give a file more power ([MIME Sniffing Standard, Introduction](https://mimesniff.spec.whatwg.org/#introduction)). The header is for sites that don't need the guess at all.

</details>

```show
title: What each header stops
text: "One row per header this lab sends from waf, with the browser behavior it changes."
simplifies: "One line per header; the values are the ones this lab chooses, the reasons are in the Parts."
scene:
  type: table
  from: "RFC 6797, RFC 7034, Fetch §3.6, CSP Level 3, Referrer Policy, OWASP HTTP Headers Cheat Sheet"
tables:
  "headers from waf":
    columns: [header, tells the browser, stops]
    rows: []
simulate:
  - caption: "HSTS is the one header waf already sends: after one HTTPS answer, the browser never uses plain HTTP for the name again until max-age runs out."
    tables: {"headers from waf": {set: [["Strict-Transport-Security", "HTTPS only, for max-age", "plain HTTP on the path"]]}}
  - caption: "nosniff: a script must be served as JavaScript, a stylesheet as text/css, or the browser refuses it."
    tables: {"headers from waf": {set: [["X-Content-Type-Options", "trust Content-Type", "text run as a script"]]}}
  - caption: "The frame rule, old and new: X-Frame-Options and CSP's frame-ancestors both say who may show the shop in a frame."
    tables: {"headers from waf": {set: [["X-Frame-Options", "who may frame this page", "clickjacking"], ["CSP frame-ancestors", "who may frame this page", "clickjacking (newer)"]]}}
  - caption: "Referrer-Policy decides how much of the shop's address goes to other sites in the Referer header."
    tables: {"headers from waf": {set: [["Referrer-Policy", "how much Referer to send", "paths leaking to others"]]}}
  - caption: "The rest of the CSP: object-src and base-uri now, and later, once the shop can take it, where scripts may come from."
    tables: {"headers from waf": {set: [["CSP object-src, base-uri", "no plugins, own base", "injected object, base"]]}}
    mark: {"headers from waf": {"CSP object-src, base-uri": info}}
```

### HSTS, from the first visit on

`websec-tls-terminate` set HSTS; here is the part of it this lab changes. A browser keeps a list of **known HSTS hosts**. It adds a name when an HTTPS answer for that name carries `Strict-Transport-Security`, and only then: a browser ignores the header over plain HTTP (RFC 6797 §8.1), since anyone on the path could have added it. For a known host, the browser rewrites `http://` to `https://` before sending anything (§8.3), and on a certificate error it lets no one click through (§8.4, §12.1).

Two directives decide how far the promise reaches:

- `max-age` is the number of seconds the browser keeps the name on its list (§6.1.1). Each answer with the header starts the count again. `max-age=0` takes the name off.
- `includeSubDomains` makes the promise for every name under this one too (§6.1.2): with it on `shop.pyite.lab`, `api.shop.pyite.lab` is HTTPS-only as well. It never reaches up or sideways: `www.pyite.lab` is not under `shop.pyite.lab`.

There is a reason to want the second one. A cookie can be set for a whole domain, and then every name below it receives that cookie. A subdomain the policy doesn't cover can be used to expose it, so the promise has to be able to cover the whole tree ([RFC 6797 §14.4](https://www.rfc-editor.org/rfc/rfc6797.html#section-14.4)).

Each answer restarts the count for a reason too. The authors expected sites to send a wrong value one day, such as a multi-year max-age by mistake. If the browser kept the first value it saw, every visitor would have to repair it by hand. So the newest one wins, and a site can correct itself ([RFC 6797 Appendix A](https://www.rfc-editor.org/rfc/rfc6797.html#appendix-A)).

```show
title: The first visit, the HSTS answer, every visit after
text: "Simulated. alice's browser and waf, as the site stands after this lab's Task 1."
simplifies: "One browser, no other sites; TLS handshakes and the shop's page are left out."
scene:
  type: ladder
  parties: [{browser: alice's browser}, {waf: nginx on waf}]
  from: "RFC 6797 §7.2, §8.1, §8.3; waf's site after Task 1 of websec-tls-headers"
simulate:
  - caption: "alice types shop.pyite.lab for the first time. Her browser has no HSTS entry, so it tries plain HTTP. waf answers only with a redirect; this one request is the gap HSTS can't close."
    send:
      - {from: browser, to: waf, label: "GET http://shop.pyite.lab/"}
      - {from: waf, to: browser, label: "301, Location: https://…", at: 0.8}
    mark: {browser: {text: no HSTS entry, tone: warn}}
  - caption: "The browser follows the redirect over HTTPS. The answer carries Strict-Transport-Security, and the browser adds shop.pyite.lab, and the names under it, to its list for two years."
    send:
      - {from: browser, to: waf, label: "GET https://shop.pyite.lab/"}
      - {from: waf, to: browser, label: "200, HSTS max-age=63072000", at: 0.8}
    mark: {browser: {text: "HSTS: 2 years + subs", tone: ok}}
  - caption: "Next week alice clicks an old http:// link. The browser rewrites it to https:// itself before sending a byte, so no plain request ever leaves her computer."
    send:
      - {from: browser, to: waf, label: "GET https://shop.pyite.lab/ (rewritten)"}
      - {from: waf, to: browser, label: "200, HSTS again: count restarts", at: 0.8}
    mark: {browser: {text: "rewrote http://", tone: ok}}
```

### How nginx adds headers: three rules

nginx's `add_header` (ngx_http_headers_module) has three rules that this lab turns into tasks:

1. **Only on good answers, unless `always`.** Without it, the header goes only on 200, 201, 204, 206, 301, 302, 303, 304, 307 and 308. A 403, a 404 or a 502 gets none of it. `always` (nginx 1.7.5 and later) adds it whatever the status.
2. **A level with its own `add_header` inherits none.** Headers are inherited from the level above "if and only if there are no `add_header` directives defined on the current level". One `add_header` in a `location` drops every header the `server` block set, HSTS included. nginx 1.29.3 added `add_header_inherit merge` to keep them; waf runs 1.30.9, which has the directive, but its default is `add_header_inherit on`, the rule just described, and this lab doesn't change it (`nginx -v` shows the version).
3. **It adds; it doesn't replace.** If the application already sends a header, the proxy's `add_header` sends a second one. `proxy_hide_header` drops the application's copy first.

## Part 1 — HSTS is a commitment

### The idea

HSTS is the one security header that outlives the answer it came in. The site can't take it back early: only another HTTPS answer with `max-age=0` cancels it, and the browser sees that only if alice comes back. Until then every name the header covers must answer over HTTPS with a valid certificate, or its visitors are locked out with no click-through (RFC 6797 §14.5; §11.4.1's example is a revocation service offered only over plain HTTP).

So each directive is a decision:

| Directive | Safe to send when | Why it matters |
|---|---|---|
| `max-age=63072000` (two years) | the site will be on HTTPS for good | shorter means a longer exposed gap between visits; Mozilla, the OWASP cheat sheet and the OWASP Secure Headers Project all use two years |
| `includeSubDomains` | every name under this one is HTTPS, now and later | protects the names under this one, and domain cookies, which a plain-HTTP subdomain could otherwise read or set (§14.4) |
| `preload` | you have asked browsers to ship your name in their built-in list, and every subdomain of your registrable domain is HTTPS | it closes the first-visit gap (§12.3, §14.6), but the list is built into browsers |

**Preload** is the biggest step: browsers ship the name in their built-in list, so even the first visit is HTTPS. hstspreload.org asks for at least a one-year `max-age` with `includeSubDomains` and `preload` on the base domain, and warns that inclusion "cannot easily be undone". Where subdomains exist, it suggests getting there by a ramp of short `max-age` values first.

The site itself now plays the list down. It notes that Chrome and Safari upgrade every HTTP navigation to HTTPS, so the list only helps when that upgrade fails because an attacker interferes. It calls the extra benefit minimal, and says plainly that HSTS is recommended and preloading is not ([hstspreload.org](https://hstspreload.org/)).

<details class="deeper"><summary>Going deeper: the preload list's requirements</summary>

hstspreload.org is the form for the list built into Chrome, which other major browsers base their own lists on. It accepts a domain only if it serves a valid certificate, redirects HTTP to HTTPS on the same host, serves all subdomains over HTTPS, and sends on the base domain an HSTS header with `max-age` of at least 31536000 (one year), `includeSubDomains` and `preload`. It warns that inclusion "cannot easily be undone": removal takes months to reach users with a browser update. Its advice for getting there is a ramp: `max-age=300; includeSubDomains` for five minutes, then a week (604800), then a month (2592000), watching for broken pages at each step before the long value.

</details>

```show
title: The ramp to a long HSTS promise
text: "hstspreload.org's suggested steps for adding includeSubDomains to a site that has subdomains. Each step waits out its own max-age before the next."
simplifies: "The waiting and checking are one cell per step; the times are max-age values, not a schedule."
scene:
  type: lanes
  from: "hstspreload.org, deployment recommendations"
  lanes: [{hdr: header sent}, {risk: if a sub breaks}]
  slots: [{m5: "300 s"}, {w1: "604800 s"}, {mo1: "2592000 s"}, {y2: "63072000 s"}]
simulate:
  - caption: "Five minutes, with includeSubDomains. A forgotten plain-HTTP subdomain breaks for at most five minutes per visitor, and the logs show it."
    pins: {now: m5}
    mark: {hdr.m5: {text: "5 min + subs", tone: info}, risk.m5: {text: locked out 5 min, tone: ok}}
  - caption: "A week, then a month: each step only after the last one ran its full max-age with nothing broken."
    pins: {now: mo1}
    mark: {hdr.w1: {text: "1 week + subs", tone: info}, risk.w1: {text: locked out 1 week, tone: warn}, hdr.mo1: {text: "1 month + subs", tone: info}, risk.mo1: {text: locked out 1 month, tone: warn}}
  - caption: "Then the long value. From here a broken subdomain stays unreachable for up to two years for everyone who visited: the promise is the commitment."
    pins: {now: y2}
    mark: {hdr.y2: {text: "2 years + subs", tone: ok}, risk.y2: {text: locked out 2 years, tone: bad}}
```

### The decision for the shop

`shop.pyite.lab` has sent `max-age=63072000` since `websec-tls-terminate`. Nothing is named under it (no `*.shop.pyite.lab` exists), so `includeSubDomains` can break nothing today, and it binds every future name under the shop to HTTPS, which the shop wants anyway. The ramp exists to find broken subdomains; with none, the shop adds it at the full `max-age`.

`preload` is not for this lab: hstspreload.org wants the header on the base domain, `pyite.lab`, which has no web server here, and `pyite.lab` exists only inside this lab.

<details class="deeper"><summary>Going deeper: why not preload, and the cheat sheet's value</summary>

hstspreload.org's form says that preloading a domain covers "all subdomains and nested subdomains", so preloading `pyite.lab` would bind `ca.pyite.lab` and every future lab name too. And no service outside the lab can reach `pyite.lab` to check it. The OWASP cheat sheet's recommended value includes `preload`; it also tells you to check the preload requirements first, and the shop doesn't meet them.

</details>

While you are here, the shop's headers move to one file of their own, `/etc/nginx/security-headers.conf`, which the HTTPS `server` block includes in place of its `add_header` line. Parts 2 to 4 add to that file.

| Line | Meaning |
|---|---|
| `add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;` | two years, for the name and every name under it; `always` puts it on error answers too |
| `include /etc/nginx/security-headers.conf;` | read that file here, as if its lines were written in this block |

**Predict.** waf's 403 for the user list has never passed through Juice Shop. Will it carry the new HSTS value?

**Task 1.** Write the headers file, then the site with the `include` in place of the old `add_header` (everything else as `websec-tls-acme` left it):

```bash on:waf
cat > /etc/nginx/security-headers.conf <<'EOF'
# Security headers for shop.pyite.lab's HTTPS site. Included at the server level, and again in any location
# that adds a header of its own: add_header is inherited only by a level that has none of its own.
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;
EOF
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
    include /etc/nginx/security-headers.conf;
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

`nginx -t` reads the whole configuration, includes and all, and says `syntax is ok` and `test is successful` before `nginx -s reload` makes the running nginx use it.

```bash on:client
curl -sS -o /dev/null -D - https://shop.pyite.lab/ | grep -i strict-transport
curl -sS -o /dev/null -D - https://shop.pyite.lab/rest/user/authentication-details/ | grep -iE '^HTTP|strict-transport'
```

`-o /dev/null` throws the page away, `-D -` prints the headers, and `grep -i` keeps the lines you want, ignoring case. The second request has no client certificate, so waf answers 403 itself.

### What happened

Both answers say `Strict-Transport-Security: max-age=63072000; includeSubDomains`: the front page from Juice Shop through waf, and the 403 waf wrote itself. `always` is why the 403 has it: 403 isn't on `add_header`'s list of good answers. Browsers holding the old promise get the new one at their next visit.

> **Think about it:** next year the shop adds `cdn.pyite.lab`, served by a company that only does plain HTTP. Is the shop's `includeSubDomains` a problem for it? What would be?

```quiz
question: "The shop sends HSTS with includeSubDomains for two years, then finds that legacy.shop.pyite.lab has no HTTPS. What is the fastest way to give visitors back that name?"
choices:
  - text: "There isn't a fast one: send max-age=0 and wait for each visitor to come back to shop.pyite.lab over HTTPS, or give legacy.shop.pyite.lab HTTPS"
    correct: true
    why: "A browser only forgets the promise when it sees a new HSTS answer for the name (RFC 6797 §6.1.1). Visitors who never return keep it for up to two years. That is why hstspreload.org suggests the short-max-age ramp first."
  - text: "Stop sending the header; browsers forget it at once"
    why: "Silence changes nothing: the browser keeps the entry until max-age runs out."
  - text: "Send HSTS without includeSubDomains from legacy.shop.pyite.lab"
    why: "The browser can't fetch anything from legacy.shop.pyite.lab without HTTPS, so it never sees that header."
```

## Part 2 — One set of headers, on every answer

### The idea

Today each answer carries what its author put on it. Juice Shop sends two security headers itself: `X-Content-Type-Options: nosniff` and `X-Frame-Options` (its `server.ts` calls `helmet.noSniff()` and `helmet.frameguard()`, whose default in helmet 4 is `SAMEORIGIN`). waf's own answers, the user list's 403 and any 502 if the shop is down, never pass through Juice Shop, so they don't have them. And the shop sends no `Referrer-Policy` at all.

The fix is the proxy's job: one file on waf, sent on every answer with `always`, and the application's own copies hidden so each header arrives once, with the value waf chose. One copy, set in one place, leaves nothing to reconcile when the application and the proxy disagree.

The least familiar of the three deserves a word. A web address can say a lot: whose profile you were reading, or, on some sites, a session identifier or a link that itself grants access. The browser's Referer header passes that address on when you follow a link. The policy's authors give both privacy and security as reasons to let a site limit it ([W3C Referrer Policy, §1](https://w3c.github.io/webappsec-referrer-policy/#intro)). The value here keeps the useful part, which site sent the visitor, and drops the rest.

The values, each with its reason:

| Header | Value | Why this value |
|---|---|---|
| `X-Content-Type-Options` | `nosniff` | the only value there is (Fetch §3.6); Juice Shop already chose it |
| `X-Frame-Options` | `SAMEORIGIN` | only the shop's own pages may frame the shop (RFC 7034 §2.1); it is what Juice Shop itself sends, so nothing changes for its pages. The OWASP cheat sheet prefers `DENY` where nothing frames the page; the shop keeps its own choice. `ALLOW-FROM` is left out: RFC 7034 notes not every browser supports it |
| `Referrer-Policy` | `strict-origin-when-cross-origin` | the full address within the shop, only `https://shop.pyite.lab` to other sites, nothing when going from HTTPS to plain HTTP (W3C Referrer Policy); it is the default of current browsers, and the OWASP cheat sheet says to set it anyway rather than rely on that. The OWASP Secure Headers Project's stricter `no-referrer` sends nothing at all |

| Directive | Meaning |
|---|---|
| `proxy_hide_header X-Content-Type-Options;` | drop this header from Juice Shop's answer before waf sends it on |
| `add_header X-Frame-Options "SAMEORIGIN" always;` | waf's own copy, on every answer |

```show
title: Who adds which header, before and after Task 2
text: "Simulated. A request the shop answers, and one waf answers by itself."
simplifies: "Only the security headers are shown on each answer; TLS between client and waf is not drawn."
simulate:
  - caption: "Before: alice's request for the front page goes through waf to Juice Shop, which answers with nosniff and SAMEORIGIN. waf adds HSTS and passes the rest on."
    send:
      - {path: [client, fw1, waf, shop], label: "GET /", color: "#1c7ed6"}
      - {path: [shop, waf], label: "nosniff, SAMEORIGIN", color: "#2b8a3e"}
      - {path: [waf, fw1, client], label: "+ HSTS", color: "#2b8a3e"}
    ports: {waf:eth1: {text: "no Referrer-Policy", tone: warn}}
  - caption: "Before: the user list without a certificate. waf answers 403 itself; Juice Shop never sees the request, so its headers aren't there."
    send:
      - {path: [client, fw1, waf], label: "GET user list", color: "#1c7ed6"}
      - {path: [waf, fw1, client], label: "403, HSTS only", color: "#e8590c"}
    ports: {waf:eth1: {text: "403: HSTS only", tone: bad}}
  - caption: "After: waf hides Juice Shop's two headers and adds its own set, with always, so the front page and the 403 carry the same headers, once each."
    send:
      - {path: [shop, waf], label: "nosniff, SAMEORIGIN (hidden)", color: "#868e96"}
      - {path: [waf, fw1, client], label: "waf's set, once each", color: "#2b8a3e"}
    ports: {waf:eth1: {text: "every answer: full set", tone: ok}}
```

**Predict.** If you added waf's `X-Frame-Options` without the `proxy_hide_header`, how many `X-Frame-Options` lines would the front page have?

**Task 2.** Look at what the front page and the 403 carry now, then add waf's set:

```bash on:client
curl -sS -o /dev/null -D - https://shop.pyite.lab/ | grep -iE '^(x-content-type|x-frame|referrer|permissions)'
curl -sS -o /dev/null -D - https://shop.pyite.lab/rest/user/authentication-details/ | grep -iE '^(HTTP|x-content-type|x-frame|referrer)'
```

```bash on:waf
cat > /etc/nginx/security-headers.conf <<'EOF'
# Security headers for shop.pyite.lab's HTTPS site. Included at the server level, and again in any location
# that adds a header of its own: add_header is inherited only by a level that has none of its own.
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;
# hide the shop's own copies, so each header is sent once, with waf's value, on every answer
proxy_hide_header X-Content-Type-Options;
proxy_hide_header X-Frame-Options;
add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
EOF
nginx -t && nginx -s reload
```

Run the two client commands again, or the two header tests in **Tests**.

### What happened

Before, the front page had Juice Shop's `X-Content-Type-Options: nosniff` and `X-Frame-Options: SAMEORIGIN` (and its `Permissions-Policy: payment=(self)`, which waf leaves alone), and the 403 had neither. After, both answers carry nosniff, `SAMEORIGIN` and `Referrer-Policy: strict-origin-when-cross-origin`, once each. The front page's two now come from waf. Nothing in Juice Shop changed: the proxy is where you make headers consistent for an application you don't build.

```quiz
question: "Why did waf's 403 have no nosniff header before Task 2, even though the shop sends nosniff on every answer?"
choices:
  - text: "waf wrote the 403 itself; the request never reached Juice Shop, and waf added nothing but HSTS"
    correct: true
    why: "The location returns 403 before proxy_pass. Only headers waf adds can be on that answer, and only with always, since 403 isn't on add_header's default list."
  - text: "nginx removes nosniff from error answers"
    why: "nginx doesn't remove it; there was simply no one to add it."
  - text: "Browsers ignore nosniff on a 403, so the shop leaves it off"
    why: "Juice Shop never saw this request, so it had no chance to add anything."
```

## Part 3 — The add_header inheritance trap

### The idea

The user list is the most sensitive answer the shop gives: every customer's email address. No cache, the browser's or one in between, should keep it. `Cache-Control: no-store` says so; the OWASP cheat sheet recommends it for sensitive answers and warns that `no-cache` does not prevent storing, it only asks for a check before reuse.

The natural place is the user list's own `location`, and that is where rule 2 of the Concepts bites: with one `add_header` of its own, the `location` inherits none from the `server` block, HSTS and nosniff included. The OWASP cheat sheet uses exactly this example: it "silently drops" the `server` block's security headers.

```show
title: Which headers the user list's answer gets
text: "The server block and the user list's location, as nginx merges them: three versions of the site."
simplifies: "Four of the headers stand for the whole set; the values are the ones in this lab's files."
scene:
  type: table
  from: "nginx ngx_http_headers_module, add_header; waf's files in Tasks 2 and 3 of websec-tls-headers"
tables:
  "user list answer":
    columns: [header, server block, user list answer]
    rows:
      - [Strict-Transport-Security, from the include, inherited]
      - [X-Content-Type-Options, from the include, inherited]
      - [Referrer-Policy, from the include, inherited]
      - [Cache-Control, "-", "-"]
simulate:
  - caption: "After Task 2: the location has no add_header of its own, so it inherits all of the server block's headers."
    mark: {"user list answer": {Strict-Transport-Security: ok, X-Content-Type-Options: ok, Referrer-Policy: ok}}
  - caption: "Add only add_header Cache-Control to the location. Now it has a header of its own, so it inherits none: HSTS, nosniff and Referrer-Policy are gone from the user list."
    tables: {"user list answer": {set: [[Strict-Transport-Security, from the include, lost], [X-Content-Type-Options, from the include, lost], [Referrer-Policy, from the include, lost], [Cache-Control, "-", "no-store (location)"]]}}
    mark: {"user list answer": {Strict-Transport-Security: bad, X-Content-Type-Options: bad, Referrer-Policy: bad, Cache-Control: ok}}
  - caption: "Include the same file in the location too. The location's headers are now the file's plus its own Cache-Control: the full set."
    tables: {"user list answer": {set: [[Strict-Transport-Security, from the include, "include (location)"], [X-Content-Type-Options, from the include, "include (location)"], [Referrer-Policy, from the include, "include (location)"]]}}
    mark: {"user list answer": {Strict-Transport-Security: ok, X-Content-Type-Options: ok, Referrer-Policy: ok}}
```

This is why Task 1 put the headers in a file, one of the fixes the cheat sheet names: a `location` that needs one header more includes the file again and adds its own line. The file carries the `proxy_hide_header` lines too, so the location gets those with it.

**Predict.** With only the `Cache-Control` line in the location, which headers will the user list's 403 carry?

**Task 3.** First the trap: only the new line in the location. On waf:

```bash on:waf
sed -i 's#^    location ~\* ^/rest/user/authentication-details {#&\n        add_header Cache-Control "no-store" always;#' /etc/nginx/http.d/shop.conf
nginx -t && nginx -s reload
```

`sed -i` edits the file in place; `s#…#&\n…#` finds the location's opening line and puts the new line after it (`&` is the line it found, `\n` a new line). Look from client:

```bash on:client
curl -sS -o /dev/null -D - https://shop.pyite.lab/rest/user/authentication-details/ | grep -iE '^(HTTP|cache-control|strict-transport|x-content-type|referrer)'
```

Then the fix: the whole site again, with the include in the location as well as in the server block:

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
    include /etc/nginx/security-headers.conf;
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
        include /etc/nginx/security-headers.conf;
        add_header Cache-Control "no-store" always;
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

Run the client command again.

### What happened

With the single line, the 403 carried `Cache-Control: no-store` and none of the others: no HSTS, no nosniff, no `Referrer-Policy`. `nginx -t` didn't warn, and the front page still had everything, so a check of the front page alone would have missed it. With the include in the location, the 403 has the full set plus `Cache-Control`. alice's 200 with her certificate gets the same: the headers belong to the location, not to who answers.

```quiz
question: "A colleague adds `add_header X-Robots-Tag noindex;` to `location /` on waf. What happens to the front page's headers?"
choices:
  - text: "It loses every header from the server block's include, HSTS included, and gets only X-Robots-Tag"
    correct: true
    why: "location / now has an add_header of its own, so it inherits none. The fix is the same include in that location."
  - text: "It keeps the server block's headers and gains X-Robots-Tag"
    why: "That is what add_header_inherit merge does (nginx 1.29.3 and later). waf's 1.30.9 has it, but the default, add_header_inherit on, is the rule that drops them."
  - text: "nginx -t fails, since a header is defined at two levels"
    why: "The configuration is valid; nginx never warns about dropped inheritance."
```

## Part 4 — A Content Security Policy, report-only first

### The idea

A Content Security Policy is a list of rules: "this page may load scripts only from here, styles only from there, may be framed only by these". The browser checks every script, stylesheet, image, frame and connection the page makes against it (W3C CSP Level 3). Its strongest use is against cross-site scripting (XSS): if an attacker gets a script tag into a page, a policy that only allows the shop's own script files keeps it from running.

CSP starts from an uncomfortable fact: a browser can't tell the shop's script from one an attacker got into the page. So the shop says, outside the page, what belongs in it.

That also sets its limits. The specification calls CSP defense in depth and not a first line of defense: it reduces the harm of an injection, and doesn't replace validating input and encoding output ([CSP Level 3, §1](https://www.w3.org/TR/CSP3/#intro)).

And a policy can look strict and do little. A 2016 study of policies across the web found that 94.68% of the policies that tried to limit scripts were ineffective, often because they allowed whole hosts that also served something an attacker could use ([Weichselbaum and others, 2016](https://research.google/pubs/csp-is-dead-long-live-csp-on-the-insecurity-of-whitelists-and-the-future-of-content-security-policy/)). They proposed nonces, a fresh random value per page, in place of lists of hosts.

<details class="deeper"><summary>Going deeper: where CSP came from</summary>

The idea of a content policy goes back to at least 2007, when Gervase Markham of Mozilla and the security researcher Robert Hansen were discussing it. Brandon Sterne and Sid Stamm built a prototype before any specification existed, and it shipped in Firefox 4.0 in March 2011. A World Wide Web Consortium working draft followed that November ([Mozilla Security Blog, 2013](https://blog.mozilla.org/security/2013/06/11/content-security-policy-1-0-lands-in-firefox/)).

</details>

A policy strict enough to help is strict enough to break the page, and on a page you didn't write you can't easily know what it needs. So CSP has a rehearsal mode: **`Content-Security-Policy-Report-Only`** applies the same rules, but only reports what it would have blocked, and blocks nothing (CSP Level 3 §3.2).

A real rollout sends the candidate policy report-only, collects the browsers' violation reports for a while (the `report-to` directive names where to send them, §6.5.2; the older `report-uri` is deprecated, §6.5.1), fixes or allows what turns up, and only then enforces.

The directives this Part uses:

| Directive | What it governs | Falls back to `default-src`? |
|---|---|---|
| `default-src 'self'` | every fetch directive left unset: scripts, styles, images, fonts, connections, frames, media (§6.1.3); `'self'` means the page's own origin, `https://shop.pyite.lab` | it is the fallback |
| `object-src 'none'` | plugin content in `object` and `embed` elements (§6.1.9) | yes |
| `base-uri 'self'` | which address a page's `base` element may set, the one relative links resolve against (§6.3.1) | no |
| `frame-ancestors 'self'` | who may show this page in a `frame`, `iframe`, `object` or `embed` (§6.4.2); when enforced it overrides `X-Frame-Options` | no |

### What would a strict policy block in Juice Shop?

client has no browser, so there are no violation reports to read. Instead, read what the page loads (Task 4's second command lists it) and hold it against the policy:

- its script files come from the shop itself. Allowed by `'self'`.
- it has **two inline scripts**, `script` elements with the code in the page; one starts the cookie banner (`window.cookieconsent.initialise`, in the application's `index.html`). Under `default-src 'self'`, an inline script runs only if the policy allows `'unsafe-inline'`, a nonce or a hash that matches it (§6.1.10). Blocked.
- it has **two inline `style` elements**, and Juice Shop is an Angular application, which adds more `style` elements as it draws components. Angular's own security guide says a policy needs a per-request nonce in `style-src` (or `'unsafe-inline'`) for that. Blocked.
- it connects to `https://fonts.googleapis.com` for fonts: another origin, outside `'self'`.

<details class="deeper"><summary>Going deeper: the shop's own policy on /profile</summary>

Juice Shop's `/profile` page already sends a policy of its own, `img-src 'self'` plus the user's profile image address, and `script-src 'self' 'unsafe-eval'` (`routes/userProfile.ts`). Its developers expect profile images from other sites, which `default-src 'self'` would block. Once waf enforces a policy too, that page carries both, and both are enforced: a request must pass each, and adding a policy can only restrict further (CSP Level 3 §8.1). Neither loosens the other.

</details>

That is the report-only lesson in one page: `default-src 'self'` is the right goal, and enforcing it today would break the cookie banner, the font and Angular's styling. Fixing that is the application's job, a nonce or hashes in its build. The proxy can enforce now only directives that ask nothing of the page's own content: who may frame it, no plugin content, no foreign `base`.

```show
title: The candidate policy against what the shop's page loads
text: "default-src 'self'; object-src 'none'; base-uri 'self', held against Juice Shop 20.5.0's page."
simplifies: "Four kinds of thing the lab's page loads; a browser running the app adds more as it draws, which is what violation reports would show."
scene:
  type: table
  from: "the shop's page in this lab (Juice Shop 20.5.0); angular.dev security guide"
tables:
  "default-src 'self'":
    columns: [the page loads, from, under the candidate]
    rows: []
simulate:
  - caption: "The application's own script files come from the shop: allowed by 'self'."
    tables: {"default-src 'self'": {set: [["script files", "shop.pyite.lab", allowed]]}}
    mark: {"default-src 'self'": {"script files": ok}}
  - caption: "Two scripts are written into the page itself, one of them the cookie banner's start-up code. An inline script needs 'unsafe-inline', a nonce or a hash."
    tables: {"default-src 'self'": {set: [["2 inline scripts", "the page itself", "blocked"]]}}
    mark: {"default-src 'self'": {"2 inline scripts": bad}}
  - caption: "The page connects to Google Fonts for its fonts: another origin."
    tables: {"default-src 'self'": {set: [["fonts", "fonts.googleapis.com", "blocked"]]}}
    mark: {"default-src 'self'": {"fonts": bad}}
  - caption: "The page has two inline style elements, and Angular adds more as it draws; its guide asks for a nonce in style-src for them. So enforcing waits for the application, and waf enforces only the safe directives."
    tables: {"default-src 'self'": {set: [["Angular style elements", "added by the app", "blocked"]]}}
    mark: {"default-src 'self'": {"Angular style elements": bad}}
```

### How

| Line | Meaning |
|---|---|
| `add_header Content-Security-Policy-Report-Only "default-src 'self'; object-src 'none'; base-uri 'self'" always;` | the candidate: a browser reports what it would block and blocks nothing |
| `add_header Content-Security-Policy "frame-ancestors 'self'; object-src 'none'; base-uri 'self'" always;` | enforced: no framing by other sites, no plugin content, no `base` pointing elsewhere |

Both headers go on every answer, and that is the point: the enforced policy protects now, the report-only one keeps watching the goal. `X-Frame-Options` stays as well: browsers that know `frame-ancestors` ignore it once an enforced policy has that directive, and older ones still read it (CSP Level 3 §6.4.2; the OWASP cheat sheet).

<details class="deeper"><summary>Going deeper: the quotes in a policy</summary>

Directives are separated by `;`, and source keywords such as `'self'` and `'none'` keep their single quotes: that is how a policy tells the keyword `'self'` from a host called `self`. Inside nginx's double quotes, the single quotes pass through as they are.

</details>

**Task 4.** Send the candidate policy report-only, then read the page the way the browser would:

```bash on:waf
cat > /etc/nginx/security-headers.conf <<'EOF'
# Security headers for shop.pyite.lab's HTTPS site. Included at the server level, and again in any location
# that adds a header of its own: add_header is inherited only by a level that has none of its own.
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;
# hide the shop's own copies, so each header is sent once, with waf's value, on every answer
proxy_hide_header X-Content-Type-Options;
proxy_hide_header X-Frame-Options;
add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
# the stricter policy, only watched: browsers report what it would block, and block nothing
add_header Content-Security-Policy-Report-Only "default-src 'self'; object-src 'none'; base-uri 'self'" always;
EOF
nginx -t && nginx -s reload
```

```bash on:client
curl -sS -o /dev/null -D - https://shop.pyite.lab/ | grep -i '^content-security'
curl -sS https://shop.pyite.lab/ | grep -oE '<script[^>]*>|<link[^>]*>|<style[^>]*>' | sort | uniq -c
```

The second command fetches the page itself, and `grep -o` prints each `script`, `link` and `style` tag on its own line (`-E` for the `|` alternatives); `sort | uniq -c` counts the repeats. A `<script>` with no `src=` is an inline script; a `link` or `src=` with `https://` and another name is a different origin. In this lab (chunk lines left out):

```text
      1 <link rel="preconnect" href="https://fonts.googleapis.com">
      1 <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
      1 <link rel="stylesheet" href="styles.css">
      1 <script src="main.js" type="module">
      1 <script src="polyfills.js" type="module">
      1 <script src="scripts.js" defer>
      2 <script>
      2 <style>
```

The bare `<script>` and `<style>` lines are inline code the candidate would block.

**Task 5.** Enforce the directives the shop can take, and keep the candidate report-only:

```bash on:waf
cat > /etc/nginx/security-headers.conf <<'EOF'
# Security headers for shop.pyite.lab's HTTPS site. Included at the server level, and again in any location
# that adds a header of its own: add_header is inherited only by a level that has none of its own.
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;
# hide the shop's own copies, so each header is sent once, with waf's value, on every answer
proxy_hide_header X-Content-Type-Options;
proxy_hide_header X-Frame-Options;
add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
# enforced: no framing by other sites, no plugin content, no <base> pointing elsewhere
add_header Content-Security-Policy "frame-ancestors 'self'; object-src 'none'; base-uri 'self'" always;
# the stricter policy, only watched: browsers report what it would block, and block nothing
add_header Content-Security-Policy-Report-Only "default-src 'self'; object-src 'none'; base-uri 'self'" always;
EOF
nginx -t && nginx -s reload
```

Run **The shop's security headers, from client** and **waf's own 403, its headers, from client** in **Tests**.

### What happened

The page's tags are the evidence a report would have given you: what is inline and what comes from elsewhere. The front page and the 403 now carry both policies. The enforced one asks nothing of Juice Shop's own content, so the shop works as before, and other sites can no longer frame it. The user list got both through its include from Part 3, with no line added there.

```quiz
question: "Why send default-src 'self' as Content-Security-Policy-Report-Only instead of enforcing it at once?"
choices:
  - text: "It would block the shop's inline script, its font stylesheet and Angular's styles; report-only shows that and breaks nothing"
    correct: true
    why: "Report-only applies the rules without enforcing them (CSP Level 3 §3.2). You fix or allow what it reports, then enforce."
  - text: "Browsers don't enforce default-src"
    why: "They do; default-src is the fallback for every fetch directive left unset."
  - text: "Report-only is the stronger of the two"
    why: "Report-only blocks nothing. Only Content-Security-Policy enforces."
```

```quiz
question: "The shop now sends both X-Frame-Options: SAMEORIGIN and CSP frame-ancestors 'self'. Which one does a current browser use?"
choices:
  - text: "frame-ancestors: an enforced policy with it overrides X-Frame-Options"
    correct: true
    why: "CSP Level 3 §6.4.2. X-Frame-Options stays for browsers that don't know frame-ancestors."
  - text: "X-Frame-Options, because it is older"
    why: "Age doesn't decide; CSP3 says frame-ancestors overrides it."
  - text: "Whichever comes first in the answer"
    why: "The order of headers doesn't decide which applies."
```

## Security lens

- **Headers are instructions, not walls.** They protect alice's browser from misuse of the shop's pages; they don't stop anyone sending requests to the shop, and curl obeys none of them.
- **Check the answers the application never sees.** waf's 403s and 502s are where headers go missing; a test of the front page alone misses them.
- **HSTS can't be withdrawn quickly.** Promise only what every covered name can keep, and ramp where subdomains exist.
- **Don't add headers that make things worse.** The OWASP cheat sheet says not to set `X-XSS-Protection` (or set it to `0`) and to rely on CSP instead; in its words, the header "can create XSS vulnerabilities in otherwise safe websites".

## Summary

- A security header is an instruction that the browser carries out. Nothing fails on the server when one is missing, so nobody notices.
- HSTS outlives the answer it came in. Promise only what every covered name can keep, and work up from short times where subdomains exist.
- The proxy is the place to make headers consistent: you hid the application's copies and sent one set on every answer, including those the proxy writes itself.
- nginx adds a header only to good answers unless told to add it always, and it adds rather than replaces.
- A location with one added header of its own inherits none from the level above. You saw HSTS vanish without a warning, and fixed it by including the shared file again.
- A Content Security Policy says where a page may load things from. It reduces the harm of an injected script and doesn't replace safe code.
- Roll a policy out in report-only mode first. You enforced only the directives that ask nothing of the shop's own content, and kept the strict policy watching.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Known HSTS host | A name on the browser's list of sites to reach only over HTTPS | Concepts for this lab |
| MIME sniffing | A browser guessing a file's type from its content | Concepts for this lab |
| Clickjacking | A page shown invisibly over another site's, so that clicks land on it | Concepts for this lab |
| Preload list | Names built into browsers as HTTPS-only from the first visit | Part 1 — HSTS is a commitment |
| Referrer policy | How much of the current address the browser passes to the next site | Part 2 — One set of headers, on every answer |
| Header inheritance | nginx passes added headers down only to a level that adds none itself | Part 3 — The add_header inheritance trap |
| Content Security Policy | Rules for where a page may load things from and who may frame it | Part 4 — A Content Security Policy, report-only first |
| Report-only | The browser reports what a policy would block, and blocks nothing | Part 4 — A Content Security Policy, report-only first |
| Inline script | Code written in the page itself, which a strict policy blocks unless it is allowed by a nonce or a hash | Part 4 — A Content Security Policy, report-only first |
| Nonce | A fresh random value per page that marks the scripts the site meant to send | Part 4 — A Content Security Policy, report-only first |

## Verify

```console
labctl check websec-tls-headers
```

## Further consideration

1. Juice Shop answers every origin with `Access-Control-Allow-Origin: *` (`cors()` in its `server.ts`). The OWASP cheat sheet asks for specific origins instead. Should waf rewrite that header, or is it the application's decision, and what would break either way?
2. To enforce `script-src 'self'`, the cookie banner's inline script needs a nonce or a hash. Angular's `autoCsp` hashes inline scripts at build time; a per-request nonce needs the server to write it into each page. Which fits a shop behind a cache, and who owns that change?
3. Where would the shop collect report-only violations? A reporting endpoint receives every browser's reports, including from people who send fake ones. What would you store, and how would you tell a real problem from noise?
4. The OWASP Secure Headers Project also lists `Cross-Origin-Opener-Policy`, `Cross-Origin-Resource-Policy` and a long `Permissions-Policy`. Which could waf send without knowing the application?

## Reference

- [RFC 6797](https://www.rfc-editor.org/rfc/rfc6797.html): HSTS: §6.1.1 max-age (and max-age=0), §6.1.2 includeSubDomains, §8.1 ignored over HTTP, §8.3 the rewrite to https, §8.4 and §12.1 no click-through, §11.4.1 and §14.5 subdomains without HTTPS, §12.3 and §14.6 the first visit and preloaded lists, §14.4 domain cookies (Concepts, Part 1)
- [hstspreload.org](https://hstspreload.org/): submission requirements (max-age at least 31536000, includeSubDomains, preload, all subdomains on HTTPS), removal takes months, the 300 / 604800 / 2592000 ramp (Part 1)
- [OWASP HTTP Headers Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Headers_Cheat_Sheet.html): recommended values (HSTS, X-Frame-Options DENY or frame-ancestors, nosniff, strict-origin-when-cross-origin, Cache-Control no-store, X-XSS-Protection), the nginx inheritance example, proxy_hide_header, add_header_inherit (Parts 1–4, Security lens)
- [OWASP Secure Headers Project](https://owasp.org/www-project-secure-headers/) and its [headers_add.json](https://github.com/OWASP/secure-headers-project/blob/master/ci/headers_add.json): its list of headers and values, including HSTS max-age=63072000; includeSubDomains and Referrer-Policy no-referrer (Parts 1, 2, Further consideration)
- [nginx ngx_http_headers_module](https://nginx.org/en/docs/http/ngx_http_headers_module.html): add_header, its list of status codes, `always` (1.7.5), the inheritance rule, `add_header_inherit` (1.29.3) (Concepts, Parts 1–3)
- [nginx CHANGES-1.30](https://nginx.org/en/CHANGES-1.30): the 1.30 stable branch's changes, with `add_header_inherit` in 1.29.3 (Concepts)
- [nginx proxy_hide_header](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header): dropping the application's header (Part 2)
- [RFC 7034](https://www.rfc-editor.org/rfc/rfc7034.html): X-Frame-Options: §2.1 DENY, SAMEORIGIN, ALLOW-FROM and its uneven support; clickjacking (Concepts, Part 2)
- [Fetch Standard §3.6](https://fetch.spec.whatwg.org/#x-content-type-options-header): X-Content-Type-Options: nosniff; §3.6.1 which requests it blocks (Concepts, Part 2)
- [MIME Sniffing Standard §1](https://mimesniff.spec.whatwg.org/#introduction): why browsers sniff, and the risk (Concepts)
- [W3C Referrer Policy (Editor's Draft)](https://w3c.github.io/webappsec-referrer-policy/): strict-origin-when-cross-origin, no-referrer, the default (§3) (Part 2)
- [W3C Content Security Policy Level 3](https://www.w3.org/TR/CSP3/): §3.2 Report-Only, §6.1.3 default-src, §6.1.9 object-src, §6.1.10 inline script, §6.3.1 base-uri, §6.4.2 frame-ancestors and X-Frame-Options, §6.5.1 report-uri deprecated, §6.5.2 report-to, §8.1 several policies (Part 4)
- [Angular security guide, Content security policy](https://angular.dev/best-practices/security): nonces for Angular's style elements, autoCsp (Part 4, Further consideration)
- [OWASP Juice Shop v20.5.0 `server.ts`](https://github.com/juice-shop/juice-shop/blob/v20.5.0/server.ts): helmet.noSniff(), helmet.frameguard(), Permissions-Policy, cors() (Part 2, Further consideration)
- [helmet 4.6.0 X-Frame-Options middleware](https://github.com/helmetjs/helmet/blob/v4.6.0/middlewares/x-frame-options/index.ts): default SAMEORIGIN (Part 2)
- [Juice Shop v20.5.0 `frontend/src/index.html`](https://github.com/juice-shop/juice-shop/blob/v20.5.0/frontend/src/index.html) and [`routes/userProfile.ts`](https://github.com/juice-shop/juice-shop/blob/v20.5.0/routes/userProfile.ts): the inline script and Google Fonts stylesheet; the /profile page's own policy (Part 4)
- Microsoft, ["IE8 Security Part VII: ClickJacking Defenses"](https://learn.microsoft.com/en-us/archive/blogs/ie/ie8-security-part-vii-clickjacking-defenses), Eric Lawrence, 27 January 2009: the talk by Hansen and Grossman, why script defenses failed, the header (Introduction; Concepts, and its Going deeper fold)
- [RFC 7034 §1](https://www.rfc-editor.org/rfc/rfc7034.html#section-1): D. Ross, T. Gondrom, 2013: how browsers introduced X-Frame-Options (Introduction; Going deeper: clickjacking and X-Frame-Options)
- [MIME Sniffing Standard, Introduction](https://mimesniff.spec.whatwg.org/#introduction): uploaded files, and the research behind the algorithm (Concepts)
- [RFC 6797 §14.4](https://www.rfc-editor.org/rfc/rfc6797.html#section-14.4) and [Appendix A](https://www.rfc-editor.org/rfc/rfc6797.html#appendix-A): domain cookies, and why the newest policy wins (Concepts)
- [hstspreload.org](https://hstspreload.org/), "Preloading HSTS": the list's benefit today, and that preloading is not recommended (Part 1)
- [W3C Referrer Policy, §1](https://w3c.github.io/webappsec-referrer-policy/#intro): the privacy and security reasons (Part 2)
- Mozilla Security Blog, ["Content Security Policy 1.0 Lands In Firefox"](https://blog.mozilla.org/security/2013/06/11/content-security-policy-1-0-lands-in-firefox/), 11 June 2013: the history of CSP (Introduction; Part 4, Going deeper: where CSP came from)
- [W3C Content Security Policy Level 3, §1](https://www.w3.org/TR/CSP3/#intro): defense in depth, not a first line of defense (Part 4)
- L. Weichselbaum, M. Spagnuolo, S. Lekies, A. Janc, ["CSP Is Dead, Long Live CSP! On the Insecurity of Whitelists and the Future of Content Security Policy"](https://research.google/pubs/csp-is-dead-long-live-csp-on-the-insecurity-of-whitelists-and-the-future-of-content-security-policy/), ACM CCS, 2016 (abstract) (Part 4)
