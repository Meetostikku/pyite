# How a request carries an attack

## Introduction

**The problem.** Every web application spends its day answering requests from people it has never met. A request is a
few lines of text, and every one of those lines was written by whoever sent it: a customer's browser, a
script, or an attacker typing by hand. This lesson follows one request from the browser to the
application and back, shows where the text in it meets the application's code, and explains why that
meeting is where most web attacks happen.

Then it walks through the ten risks of the Open Worldwide
Application Security Project (OWASP) Top 10:2025, and the three layers this module builds against them:
secure code, a web application firewall (WAF) and Transport Layer Security (TLS).

This module teaches the defenses. It shows no working attacks: for those, it points you at practice
applications built for the purpose, at the end of this lesson.

```mermaid
flowchart LR
  B["browser: writes the request"] --> P["proxy / WAF: reads it"]
  P --> A["application: acts on it"]
  A --> D["database, files, other services"]
  A --> P
  P --> B
```

**Where it came from: HTTP first, encryption later.** TLS was a late addition. The Hypertext Transfer Protocol (HTTP) was designed by Tim Berners-Lee and his team between 1989 and 1991, to
exchange files in what Mozilla's history calls a semitrusted laboratory environment. The same history
dates Netscape's encrypted layer under HTTP, the Secure Sockets Layer (SSL), to the end of 1994, and
says that SSL 2.0 and 3.0 allowed e-commerce websites to be built ([Mozilla's web documentation,
Evolution of HTTP](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Evolution_of_HTTP)).

**OWASP and its first Top Ten.** Picture a team building a web shop in 2001. Which mistakes do attackers look for, and how would the
shop's buyer check that the team avoided them? There was no agreed answer: on a SecurityFocus mailing
list, someone suggested a project to define an industry-standard method for testing the security of
web applications.

Mark Curphey, asked to coordinate it, announced something wider on 24 September 2001: OWASP. It would
cover how web applications are designed, developed, deployed and tested, and define standard
categories of attack, so that security staff could use its recommendations, vendors could build
products on them and buyers could test the applications they use. **The work would be done by a
community and given away**: in his words, "open source and available to all".

Its Top Ten followed in January 2003: an awareness document of ten kinds of web application
weakness, starting with Unvalidated Parameters and Broken Access Control. Many of its
kinds of mistake are still on the 2025 list, under newer names, which is why the categories in this lesson are
worth learning as kinds of mistake rather than as a list of bugs. "The OWASP Top 10:2025", below,
steps through four of the 2003 items and where they sit today.

**Where it's used today.** OWASP's project page calls the Top 10 "a standard awareness document for
developers and web application security", and says companies should adopt it. Payment card rules ask
for the WAF layer as well: the Payment Card Industry Data Security Standard (PCI DSS) v4.0
requirement 6.4.2, in force since 31 March 2025, asks for an automated technical solution in front of
public-facing web applications that detects and prevents web-based attacks (`websec-reading-waf`
has the details).

**Where this lesson fits.** This is the first lesson of the module on web applications and the WAF,
and the one the others build on. `websec-reading-waf` explains how a WAF decides; the `waf` series
(`websec-waf-detect` to `websec-waf-limits`) builds one in front of a stand-in shop; the `tls` series
(`websec-tls-terminate` to `websec-tls-headers`) puts TLS in front of OWASP Juice Shop; and
`websec-troubleshooting` hides faults in both. "The map of this module", near the end, draws it.


## Before you start

- You need no security background. It helps to know what a web address is and that a web site runs on a server.
- The reverse proxy in front of the application is explained below in one line; the lab named there builds one.
- You don't need to read code: the few terms from databases and web pages are explained where they appear.

## Words this lesson uses

- **Hypertext Transfer Protocol (HTTP)**: the protocol a browser and a web server speak: one request, one
  response. **HTTPS** is HTTP inside a TLS session, so nobody on the path can read or change it.
- **Client** and **server**: the client sends the request (usually a browser), the server answers it.
- **Application**: the program on the server that decides what to answer: a shop, a bank, a mail
  client. It usually talks to a **database** behind it.
- **Input**: any part of a request the client chose. For the application, that is all of it.
- **Session**: the application's memory that a series of requests come from one logged-in person,
  usually kept by a **cookie**, a short value the browser sends back with every request to that site.
- **Origin**: a site's scheme, host and port together, such as `https://shop.pyite.lab:443`. Browsers
  keep sites with different origins apart (below).
- **Reverse proxy**: a server in front of the application that receives the requests first and passes
  them on (`hostnet-firewall-reverse-proxy`). A WAF usually sits in it.

## A request and its answer

When you search a shop for "desk lamp", your browser sends a request like this one (an example, in the
form RFC 9110 defines):

```text
GET /search?q=desk+lamp HTTP/1.1
Host: shop.pyite.lab
User-Agent: Mozilla/5.0
Cookie: session=7f3a9c
Accept: text/html
```

The first line holds the **method** (`GET`, to fetch something; `POST` sends a form), the **path**
(`/search`) and the **query string** (`?q=desk+lamp`), which carries one **argument**, `q`, with the
value `desk lamp`. The lines after it are **headers**: the site's name (`Host`), what the browser is
(`User-Agent`), the session cookie. A form sent with `POST` adds a **body** after a blank line, such as
`user=alice&pass=…`.

The server answers with a status, its own headers and the page:

```text
HTTP/1.1 200 OK
Content-Type: text/html
Set-Cookie: session=7f3a9c; Secure; HttpOnly; SameSite=Lax

<html>… 3 lamps found …</html>
```

The status code says how it went: 200 OK, 301 "it moved, ask over there", 403 Forbidden, 404 Not Found,
500 "the server failed" (RFC 9110 §15). `Set-Cookie` asks the browser to keep a cookie and send it
back; its attributes limit where it goes (RFC 6265 §4.1.2): `Secure` only over HTTPS, `HttpOnly` never
to page scripts, `SameSite` not with requests started by other sites.

Why does a shop need a cookie at all? Because HTTP is **stateless**: each request can be understood
on its own, and a server must not assume that two requests on one connection come from the same user
agent, unless the connection is secured and specific to that agent ([RFC 9110
§3.3](https://www.rfc-editor.org/rfc/rfc9110.html#section-3.3)). That is a useful property, since
requests can be spread across several servers. It also means the shop has forgotten you
by the time you click "checkout".

Netscape's original cookie specification answers exactly that: the
server hands the browser a piece of state, the browser hands it back with later requests, and the
first use the specification names is a shopping application that remembers the items you selected
([Netscape, Client Side
State](https://web.archive.org/web/2007/http://wp.netscape.com/newsref/std/cookie_spec.html)).

The cost is that the session now rests on a value the browser sends **automatically**. RFC 6265
calls this ambient authority: the browser attaches the cookie even when another party caused the
request, so the server sees a valid cookie on a request the customer never meant to make ([RFC 6265
§8.2](https://www.rfc-editor.org/rfc/rfc6265.html#section-8.2)). The attributes above are limits
added around that one habit.

Here is the point of this section: **nothing in that request is checked by HTTP**. The method, the
path, every argument, every header and the cookie are text the client chose. A browser fills them in
politely; a script can put anything at all in any of them. An application that believes a header, an
argument or a hidden form field because "our page always sends that" has already trusted its
attacker.

```show
title: "What the client chose"
text: "Two requests from a client to the shop's proxy, as curl -v prints them: > lines are what the client sent, < lines the answer."
simplifies: "curl's connection lines, the Date header and the page itself are left out, and the second command's -sS -o /dev/null is cut; the second request sets its fields by hand, as any script can."
scene: {type: terminal, host: "client: websec-waf-detect", from: "throwaway run of websec-waf-detect (after Task 1), curl 8.14.1 on pyite/host"}
simulate:
  - caption: "An ordinary search. The method, the path with its argument q, and every header are text the client wrote; curl even names itself in User-Agent."
    run:
      cmd: "curl -sS -v -o /dev/null 'http://waf/search?q=desk+lamp'"
      out: |
        > GET /search?q=desk+lamp HTTP/1.1
        > Host: waf
        > User-Agent: curl/8.14.1
        > Accept: */*
      hl: {"GET /search?q=desk+lamp": info, "User-Agent: curl/8.14.1": info}
  - caption: "The same page, asked by a script. It picks its own User-Agent, a cookie it was never given and an argument the page doesn't have. Nothing in HTTP stops it."
    run:
      cmd: "curl -v … -A 'any agent at all' -H 'Cookie: session=anything' 'http://waf/search?q=anything&debug=1'"
      out: |
        > GET /search?q=anything&debug=1 HTTP/1.1
        > Host: waf
        > User-Agent: any agent at all
        > Accept: */*
        > Cookie: session=anything
      hl: {"&debug=1": warn, "User-Agent: any agent at all": warn, "Cookie: session=anything": warn}
  - caption: "The answer is 200 OK, as for the ordinary search. What the application does with the text it was given decides whether that is safe."
    run:
      out: |
        < HTTP/1.1 200 OK
        < Server: nginx
        < Content-Type: text/plain
        < Content-Length: 100
      hl: {"HTTP/1.1 200 OK": ok}
```

## Where user input meets code

An application turns input into actions. The search box's `q` becomes part of a database query; a
file name in a download link becomes a path on disk; a review becomes part of a page other customers
read; an order number becomes "fetch order 2". Each of these is a place where text from outside is
handed to another program with its own language: Structured Query Language (SQL) for the database,
the file system's paths, HTML and JavaScript for the browser, a shell for commands.

The danger is the same at every one of these places. As long as the input stays **data**, a value
inside an instruction the application wrote, all is well. When the input can change the
**instruction** itself, because the application pasted text into a query or a page and the other
program read part of it as its own language, the client is now writing instructions.

That is what
injection means, and the fixes keep data and instructions apart: a parameterized query sends the SQL
and the values separately, and output encoding turns characters with a meaning in HTML into harmless
text (OWASP Cheat Sheet Series: SQL Injection Prevention, Cross Site Scripting Prevention).

The second danger needs no special characters at all. "Fetch order 2" is a perfectly ordinary request.
Whether the person asking may see order 2 is a question only the application can answer, from its own
data about who owns what. An application that forgets to ask gives away data to anyone who changes a
number. That is broken access control, the first risk on the Top 10.

```show
title: "Data, or instruction?"
text: "Simulated. The same search argument handed to the database two ways. The values are placeholders, not working input."
simplifies: "One argument and one database query; the same split applies to pages, paths and commands."
stage:
  nodes:
    req: {at: [40, 130], icon: "✉", label: "argument q"}
    code: {at: [320, 130], icon: "⚙", label: "application code"}
    db: {at: [620, 130], icon: "🗄", label: database}
  links:
    - req-code
    - code-db
tables:
  "what the database gets":
    columns: [part, "what it is"]
    rows: []
simulate:
  - caption: "The argument arrives as text. The code needs a query that finds products whose name matches it."
    send: [{from: req, to: code, label: "q = (text)", color: "#1c7ed6"}]
  - caption: "Safe: the code sends a fixed query with a placeholder, and the text separately as its value. Whatever the text says, the database treats it as a name to look for."
    send: [{from: code, to: db, label: "query + value", color: "#2b8a3e"}]
    tables: {"what the database gets": {set: [[query, "fixed by the code"], [value, "the text, as data"]]}}
  - caption: "Unsafe: the code pastes the text into the query string. If the text holds characters SQL gives a meaning to, the database reads them as part of the query: the client now writes instructions."
    send: [{from: code, to: db, label: "query with text in it", color: "#c92a2a"}]
    tables: {"what the database gets": {set: [[query, "partly written by the client"], [value, "none"]]}}
```

## The browser's same-origin policy

A browser runs pages from many sites at once, and it holds a cookie for each of them. If a page from
one site could read another site's pages, any site you visit could read your mail. So browsers enforce
the **same-origin policy**: a script loaded by one origin may not read responses from another (Mozilla's web documentation,
Same-origin policy). Two addresses share an origin when they have "the same scheme, host, and port"
(RFC 6454 §3.2): `https://shop.pyite.lab` and `http://shop.pyite.lab` are two origins, because the
scheme differs.

Why does the scheme count, when the host is the same? Suppose it didn't. Someone on the path can
change a page sent over plain HTTP, and that altered page could then read everything the shop sent
over HTTPS. All the protection of TLS would be undone by one unencrypted page ([RFC 6454
§3.2](https://www.rfc-editor.org/rfc/rfc6454.html#section-3.2)).

Why group whole sites, rather than ask for permission page by page? The same section says that
treating every address as its own island would be cumbersome for developers, because an application
is many resources working together. The price is a coarse line: everything on one origin trusts
everything else on it.

Two things follow, and both matter for this module.

- The policy limits **reading**, not
  **sending**: another site's page can still make your browser send a request to the shop, with the
  shop's cookie attached, even if it can't read the answer. That is cross-site request forgery, and
  `SameSite` cookies and per-form tokens are its fixes.
- The policy trusts everything that runs
  **inside** an origin. A script that gets into the shop's own page, through cross-site scripting (XSS),
  runs with all the shop's rights in that browser: it can read the page and act as the customer.

The Computer Emergency Response Team (CERT) Coordination Center published the
joint advisory on cross-site scripting in February 2000, and its diagnosis still holds: sites built pages from input they had not validated, and did
not encode what they put in the page, so the browser ran it ([CERT Advisory
CA-2000-02](https://web.archive.org/web/2005/http://www.cert.org/advisories/CA-2000-02.html)).

The
browser can't tell the shop's script from the attacker's, because both arrive in the shop's page.
Only the shop can keep them apart.

<details class="deeper"><summary>Going deeper: where the name and the policy came from</summary>

**Cross-site scripting gets a name.** The name "cross-site scripting" is from January 2000. A small group of Microsoft security engineers listed candidates on
the 16th, and agreed on "Cross Site Scripting" the next day ([Microsoft, "Happy 10th birthday
Cross-Site
Scripting!"](https://learn.microsoft.com/en-us/archive/blogs/dross/happy-10th-birthday-cross-site-scripting)). The CERT
Coordination Center's joint advisory, quoted above, followed on 2
February.

**The same-origin policy, written down late.** Adam Barth, who wrote the same-origin policy down in RFC 6454 at Google in 2011, says the
model "evolved largely organically" ([RFC 6454
§3](https://www.rfc-editor.org/rfc/rfc6454.html#section-3)). Browsers had it before any standard
described it.

</details>

```show
title: "Two sites, one browser"
text: "Simulated. What a page from another site can and can't do to the shop in your browser."
simplifies: "One browser, two sites; cross-origin resource sharing (CORS), which lets a site relax the policy on purpose, is left out."
stage:
  nodes:
    other: {at: [60, 60], kind: server, label: "other.example"}
    browser: {at: [340, 130], kind: host, label: "your browser"}
    shop: {at: [640, 130], kind: server, label: "shop.pyite.lab"}
  links:
    - other-browser
    - browser-shop
tables:
  "same-origin policy":
    columns: [action, verdict]
    rows: []
simulate:
  - caption: "You open a page from another site. Its script runs in your browser, in that site's origin."
    send: [{from: other, to: browser, label: "page + script", color: "#1c7ed6"}]
  - caption: "The script asks your browser to send a request to the shop. The browser may send it, with the shop's cookie, unless the cookie is SameSite."
    send: [{from: browser, to: shop, label: "request + cookie?", color: "#e8590c"}]
  - caption: "The shop's answer comes back, but the browser won't let the other site's script read it: different origin."
    send: [{from: shop, to: browser, label: "answer (unreadable)", color: "#2b8a3e"}]
    tables: {"same-origin policy": {set: [["send to the shop", "often allowed"], ["read the shop's answer", "refused"], ["script inside the shop's page", "full rights"]]}}
```

## Trust boundaries

A **trust boundary** is a line where data passes from something you don't control to something you
do: from a customer's browser to your proxy, from your proxy to your application, from your
application to its database or to another company's service. Data that crosses a boundary inwards has
to be checked there, because nothing on the other side promised anything.

Follow the request again and count the boundaries:

- **The internet to the proxy.** Anyone can send anything, so the proxy ends TLS and the WAF judges the request's form.
- **The proxy to the application.** The application should accept requests only from its proxy, and believe the proxy's headers (such as
  which address the customer came from) only because nobody else can reach it.
- **The application to the database.** The application decides what the database is asked, so the customer's text must stay a value.

Each layer of defense in this module sits on one of these lines, and none of them can check what
belongs to another.

```show
title: "Four places a request is trusted"
text: "Simulated. The boundaries one request crosses, and the question asked at each."
simplifies: "One path; real sites add content delivery networks, load balancers and many back-end services."
stage:
  nodes:
    customer: {at: [40, 130], kind: host, label: customer}
    proxy: {at: [240, 130], kind: server, label: "proxy + WAF"}
    app: {at: [460, 130], kind: server, label: application}
    db: {at: [680, 130], icon: "🗄", label: database}
  links:
    - customer-proxy
    - proxy-app
    - app-db
tables:
  "checked here":
    columns: [what, question]
    rows: []
simulate:
  - caption: "Internet → proxy: is the connection encrypted and the server who it claims (TLS)? Does the request's form look like an attack (WAF)?"
    send: [{from: customer, to: proxy, label: "HTTPS request", color: "#1c7ed6"}]
  - caption: "Proxy → application: did this really come through the proxy? Only then do its forwarded headers mean anything."
    send: [{from: proxy, to: app, label: "request + headers", color: "#1c7ed6"}]
  - caption: "Inside the application: who is this person, and may they do this to this object? Only the application knows."
    tables: {"checked here": {set: [[session, "who"], [authorization, "may they?"]]}}
  - caption: "Application → database: the customer's text goes in as values, never as part of the query."
    send: [{from: app, to: db, label: "query + values", color: "#2b8a3e"}]
```

## The OWASP Top 10:2025

The OWASP Top 10 is a list of the ten most important risk categories for web applications, drawn up
from data contributed by many organizations and a community survey, and revised every few years. The
2025 edition is published at top10.owasp.org. Each category groups many specific weaknesses; read them
as kinds of mistake, not as single bugs. OWASP began in 2001 with a proposal for a standard way to test web
applications; the Introduction tells that story. Where a category comes back in this module, the table says
where.

| Id | Category | What it means, plainly | In this module |
|---|---|---|---|
| A01 | Broken Access Control | Users can act outside what they are allowed: read someone else's order, open an admin page, make the server fetch an address it shouldn't (server-side request forgery is mapped here) | `websec-waf-limits`: why a WAF passes it |
| A02 | Security Misconfiguration | The software is set up insecurely: default accounts, features left on, detailed error pages, missing security headers | `websec-tls-terminate`, `websec-tls-policy`, `websec-tls-headers`, the troubleshooting lab |
| A03 | Software Supply Chain Failures | Something you build on is weak or malicious: a library with a known flaw, a compromised build tool, an update from the wrong place | reading only |
| A04 | Cryptographic Failures | Missing or weak cryptography, or keys handled badly: data sent unencrypted, old protocols, a leaked key | the `tls` series |
| A05 | Injection | Input reaches an interpreter and is run as part of a command: SQL, operating-system commands, and cross-site scripting, which the 2025 list includes here | `websec-reading-waf`, `websec-waf-detect` |
| A06 | Insecure Design | The design itself lacks a control, such as business logic that lets a one-off coupon be used five times; no implementation fixes a missing design | `websec-waf-limits` |
| A07 | Authentication Failures | The application accepts someone who isn't who they claim: guessable passwords, no limit on guessing, sessions that can be stolen or reused | `websec-tls-acme` (client certificates as a second gate) |
| A08 | Software or Data Integrity Failures | Code or data is used without checking it is genuine: unsigned updates, scripts from an untrusted host, objects rebuilt from untrusted data | reading only |
| A09 | Security Logging and Alerting Failures | Attacks aren't logged, or the logs alert no one, so nobody notices in time | `websec-waf-detect` (the audit log to a log server) |
| A10 | Mishandling of Exceptional Conditions | The application handles errors and unusual states badly: it crashes, leaks details, or "fails open" and lets the request through | reading only |

Two notes on the 2025 edition, from its own pages. Mishandling of Exceptional Conditions is a new
category for 2025. And the A03 category first appeared in 2013 as "Using Components with Known
Vulnerabilities", and now covers every failure in how software is built, distributed and updated.

The first Top Ten, from January 2003 (Introduction), named many of the same kinds of mistake under
older names. Here are four of its items, and where each sits in 2025:

```show
title: The first Top Ten, and the same mistakes in 2025
text: "Step through four of the 2003 Top Ten's items and where the same kinds of mistake sit in the 2025 edition (OWASP wiki, Updates OWASP Top Ten Project; OWASP Top 10:2025)."
simplifies: Four of the ten 2003 items; the 2004 update and the editions between are left out, and each match is by name and meaning, not an official mapping.
stage:
  nodes:
    owasp: {at: [60, 140], icon: "👥", label: OWASP community}
    t2003: {at: [330, 140], icon: "📄", label: "Top Ten, January 2003"}
    t2025: {at: [640, 140], icon: "📄", label: "Top 10:2025"}
  links:
    - owasp-t2003
    - t2003-t2025
tables:
  "OWASP Top Ten":
    columns: [January 2003, "2025"]
    rows:
      - [A2 Broken Access Control, "?"]
      - [A4 Cross Site Scripting Flaws, "?"]
      - [A6 Command Injection Flaws, "?"]
      - [A8 Insecure Use of Cryptography, "?"]
simulate:
  - caption: "The first Top Ten, January 2003: four of its ten items (OWASP wiki). Each names a kind of mistake, not one bug in one product."
    send: [{from: owasp, to: t2003, label: first Top Ten}]
    ports: {t2003:owasp: {text: 4 of 10 shown, tone: info}}
  - caption: Broken Access Control is still there by the same name, now first. Cryptography is still there as Cryptographic Failures (OWASP Top 10:2025).
    send:
      - {from: t2003, to: t2025, label: Broken Access Control}
      - {from: t2003, to: t2025, label: Insecure Use of Cryptography, at: 0.6}
    ports: {t2025:t2003: {text: "A01, A04", tone: warn}}
    tables: {"OWASP Top Ten": {set: [[A2 Broken Access Control, A01 Broken Access Control], [A8 Insecure Use of Cryptography, A04 Cryptographic Failures]]}}
  - caption: "Cross-site scripting and command injection now sit together in A05 Injection: input that reaches an interpreter (OWASP Top 10:2025). In the end, the kinds of mistake outlasted every edition's names."
    send:
      - {from: t2003, to: t2025, label: Cross Site Scripting Flaws}
      - {from: t2003, to: t2025, label: Command Injection Flaws, at: 0.6}
    ports: {t2025:t2003: {text: "A01, A04, A05", tone: warn}}
    tables: {"OWASP Top Ten": {set: [[A4 Cross Site Scripting Flaws, A05 Injection], [A6 Command Injection Flaws, A05 Injection]]}}
```

```quiz
question: "A customer changes the number in /orders/1 to /orders/2 and sees another customer's order. Which category is it, and which layer can stop it?"
choices:
  - text: "A01 Broken Access Control; only the application, which knows who owns order 2"
    correct: true
    why: "The request is ordinary in form. Whether this person may read order 2 depends on the application's data, so the check belongs in its code."
  - text: "A05 Injection; the WAF, since the path was changed by hand"
    why: "Nothing in /orders/2 is read as an instruction: it is a valid number. A WAF judges form, and the form is normal."
  - text: "A04 Cryptographic Failures; TLS would hide the number from the customer"
    why: "TLS protects the request on the path. The customer wrote the number; hiding it from them is neither possible nor the point."
```

```show
title: The ten categories, and where each is fixed
text: Step through the OWASP Top 10:2025 a few categories at a time, and the defense this module ties to each.
simplifies: "Category names are shortened to fit; each groups many weaknesses, and the table above says what each means."
scene:
  type: table
  from: "OWASP Top 10:2025 (top10.owasp.org/2025); this lesson's table"
tables:
  "OWASP Top 10:2025":
    columns: [id, category, the defense]
    rows: []
simulate:
  - caption: "A01 and A06 are mistakes in what the application allows. The requests look normal, so only the application's own checks and design can refuse them; websec-waf-limits shows a WAF passing them."
    tables: {"OWASP Top 10:2025": {set: [[A01, Broken Access Control, "owner check in the code"], [A06, Insecure Design, "add the missing control"]]}}
    mark: {"OWASP Top 10:2025": {A01: info, A06: info}}
  - caption: "A05 Injection, which now includes cross-site scripting: the code keeps input as data, with parameterized queries and output encoding. A WAF can block many attempts while the fix waits."
    tables: {"OWASP Top 10:2025": {set: [[A05, Injection, "input stays data; WAF meanwhile"]]}}
    mark: {"OWASP Top 10:2025": {A05: info}}
  - caption: "A02 and A04 are about setup and cryptography: no default accounts or detailed error pages, and modern TLS with keys handled well. The tls series and the troubleshooting lab cover them."
    tables: {"OWASP Top 10:2025": {set: [[A02, Security Misconfiguration, "secure setup (tls series)"], [A04, Cryptographic Failures, "TLS done right (tls series)"]]}}
    mark: {"OWASP Top 10:2025": {A02: info, A04: info}}
  - caption: "A07 Authentication Failures: accept only who the person claims to be. websec-tls-acme adds client certificates as a second gate."
    tables: {"OWASP Top 10:2025": {set: [[A07, Authentication Failures, "client certs, a second gate"]]}}
    mark: {"OWASP Top 10:2025": {A07: info}}
  - caption: "A09 Logging and Alerting Failures: log the attacks and alert someone. websec-waf-detect sends the WAF's audit log to a log server."
    tables: {"OWASP Top 10:2025": {set: [[A09, Logging and Alerting Failures, "audit log to a log server"]]}}
    mark: {"OWASP Top 10:2025": {A09: info}}
  - caption: "A03 covers everything you build on, from libraries to build tools and updates; A08, code or data used without checking it is genuine. This module covers both in reading only."
    tables: {"OWASP Top 10:2025": {set: [[A03, Supply Chain Failures, "reading only"], [A08, Software/Data Integrity Failures, "reading only"]]}}
    mark: {"OWASP Top 10:2025": {A03: muted, A08: muted}}
  - caption: "In the end, A10 is new for 2025: handle errors without leaking details or failing open. Every category is, in the end, fixed in the code."
    tables: {"OWASP Top 10:2025": {set: [[A10, Exceptional Conditions, "handle errors, never fail open"]]}}
    mark: {"OWASP Top 10:2025": {A10: warn}}
```

## Three layers, three different jobs

**Secure code** is the only layer that knows what a request means. It keeps input as data (parameterized
queries, output encoding), checks every action against who is asking, and handles errors without
leaking or failing open. Every risk on the list is, in the end, fixed here, and the OWASP Cheat Sheet
Series and the Application Security Verification Standard (ASVS) describe how.

A **WAF** reads each request at the proxy and blocks those whose form matches known attack patterns
(`websec-reading-waf`). It can stop many injection attempts on code that hasn't been fixed yet, and a
**virtual patch** can cover one known flaw while its fix waits. It can't see anything that looks
normal: access control, business logic, an attack sent around it straight to the application, or
traffic still encrypted when it reaches it.

**TLS** protects the request on the way: nobody on the path can read or change it, and the browser
knows it reached the real server (`websec-tls-terminate`). It says nothing about what the request asks
for: an attack sent over HTTPS arrives encrypted, intact and authenticated. A WAF that is to read it
must sit where TLS ends.

TLS sits **below** HTTP, so the application needs no change to use it. For the same reason it can't
help with what HTTP carries.

So the layers don't replace each other, and the order of blame matters. OWASP says access control is
only effective in trusted server-side code, where the attacker can't modify the check ([OWASP Top
10:2025, A01](https://top10.owasp.org/2025/A01_2025-Broken_Access_Control/)). A proxy can add a
guard in front of that code, but it can't supply a decision the code never makes.

```show
title: "Which layer sees what"
text: "Simulated. Three requests to the shop, and what each layer does with them."
simplifies: "One request of each kind; the layers' real checks are taught in the module's labs."
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    tls: {at: [240, 130], icon: "🔒", label: "TLS ends"}
    waf: {at: [420, 130], icon: "🛡", label: WAF}
    code: {at: [640, 130], kind: server, label: "application code"}
  links:
    - client-tls
    - tls-waf
    - waf-code
tables:
  "who stops what":
    columns: [threat, layer]
    rows: []
simulate:
  - caption: "A normal search: TLS decrypts it, the WAF scores it 0, the code runs a parameterized query. All three pass it."
    send: [{path: [client, tls, waf, code], label: "search", color: "#2b8a3e"}]
  - caption: "A request whose argument looks like an injection: TLS passes it (it is encrypted and genuine), the WAF blocks it with 403. The code is still the place to fix the flaw."
    send: [{path: [client, tls, waf], label: "injection-shaped", color: "#c92a2a", drop: "403 at the WAF"}]
  - caption: "A request for someone else's order: TLS and the WAF see nothing wrong. Only the code's owner check can refuse it."
    send: [{path: [client, tls, waf, code], label: "order 2", color: "#e8590c"}]
    tables: {"who stops what": {set: [["eavesdropping", TLS], ["known attack patterns", "WAF (and code)"], ["access control, logic", "code only"]]}}
```

## Practicing the attacks, safely

Understanding a defense is easier once you have seen the attack work, and that is what deliberately
vulnerable applications are for. They are built to be broken, they explain each flaw, and several
publish the fixed code next to the broken one. Run them only on your own computer or a lab network,
never exposed to the internet, and never test a site you don't own or aren't allowed to test: that is
illegal in most countries.

- **OWASP Juice Shop**: a modern web shop, insecure on purpose, with over a hundred challenges in
  categories such as injection and broken access control, and a free guide to solving them. This module's `tls` series puts TLS in front of it, as its
  back-end; its own challenges are for your self-study.
- **DVWA** (Damn Vulnerable Web Application): a small PHP application with each flaw in four security
  levels, the last one showing the safe code.
- **OWASP WebGoat**: lessons, each with a deliberately insecure page, for Java-based applications.

The `waf` series of this module uses a stand-in back-end instead: a program that answers every request
by saying what reached it, so you can see exactly what the WAF let through.

```show
title: Practicing on apps built to be broken
text: Step through the safe-setup rules first, then what each practice app teaches about the fix.
simplifies: "Three rules and four apps, as the section lists them; each app's own documentation covers its setup."
scene:
  type: table
  from: "this lesson; the OWASP Juice Shop, DVWA and OWASP WebGoat project pages"
tables:
  "safe practice":
    columns: [rule, why]
    rows: []
  "what each teaches":
    columns: [app, about the fix]
    rows: []
simulate:
  - caption: "Run a deliberately vulnerable app only on your own computer. It is built to be broken."
    tables: {"safe practice": {set: [["your own computer", "built to be broken"]]}}
    mark: {"safe practice": {"your own computer": ok}}
  - caption: "Or run it on a lab network, never exposed to the internet."
    tables: {"safe practice": {set: [["a lab network", "never exposed to the internet"]]}}
    mark: {"safe practice": {"a lab network": ok}}
  - caption: "Never test a site you don't own or aren't allowed to test: that is illegal in most countries."
    tables: {"safe practice": {set: [["only what you may test", "else illegal in most countries"]]}}
    mark: {"safe practice": {"only what you may test": warn}}
  - caption: "OWASP Juice Shop: a shop with over a hundred challenges and a free guide. This module's tls series puts TLS in front of it; its challenges are for self-study."
    tables: {"what each teaches": {set: [["OWASP Juice Shop", "TLS in front (tls series)"]]}}
  - caption: "DVWA shows each flaw at four security levels, and the last one shows the safe code."
    tables: {"what each teaches": {set: [[DVWA, "4 levels; the last is safe code"]]}}
    mark: {"what each teaches": {DVWA: ok}}
  - caption: "OWASP WebGoat teaches in lessons, each with a deliberately insecure page, for Java-based applications."
    tables: {"what each teaches": {set: [["OWASP WebGoat", "lessons for Java applications"]]}}
  - caption: "In the end the waf series uses none of them: its stand-in back-end says what reached it, so you see exactly what the WAF let through."
    tables: {"what each teaches": {set: [["stand-in back-end", "what the WAF let through"]]}}
    mark: {"what each teaches": {"stand-in back-end": info}}
```

## The map of this module

```mermaid
flowchart LR
  P["websec-primer"] --> RW["websec-reading-waf"]
  RW --> W1["waf: detect"] --> W2["block"] --> W3["tuning"] --> W4["limits"]
  P --> T1["tls: terminate"] --> T2["policy"] --> T3["acme"] --> T4["headers"]
  W4 --> TS["websec-troubleshooting"]
  T3 --> TS
```

Labs in this module can be taken in any order; each says what it builds on. The `waf` series puts
ModSecurity and the OWASP Core Rule Set in front of the stand-in shop. The `tls` series puts TLS in
front of Juice Shop. The troubleshooting lab hides configuration faults in both.

## Summary

- Every part of a request (the method, the path, the arguments, the headers and the cookie) is text the client chose. HTTP checks none of it.
- HTTP is stateless, so a session rests on a cookie. The browser sends that cookie automatically, even when another site caused the request.
- Input is safe while it stays data. Injection happens when the application lets input change an instruction, and the fix is to keep the two apart: parameterized queries and output encoding.
- Broken access control needs no special characters. Only the application, from its own data, can say whether this person may see this object.
- The same-origin policy stops one origin from reading another's answers. It doesn't stop a page from sending requests, and it trusts every script inside the origin, which is why cross-site scripting is so serious.
- Data that crosses a trust boundary inwards must be checked there, and each boundary has its own question.
- The OWASP Top 10:2025 lists ten kinds of mistake, not ten bugs. In the end each one is fixed in the code.
- Secure code, a WAF and TLS do different jobs. TLS protects the request on the way, a WAF judges its form, and only the code knows what it means.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Argument | A named value in the query string or the form body | A request and its answer |
| Stateless | Each request can be understood on its own; nothing in HTTP ties two requests to one visitor | A request and its answer |
| Ambient authority | A credential the browser sends by itself, whoever caused the request | A request and its answer |
| Injection | Input that the other program reads as part of an instruction | Where user input meets code |
| Parameterized query | A query sent separately from its values, so the values stay data | Where user input meets code |
| Output encoding | Turning characters with a meaning in a page into harmless text | Where user input meets code |
| Origin | A site's scheme, host and port together | The browser's same-origin policy |
| Cross-site scripting | A script that gets into a site's own page and runs with that site's rights | The browser's same-origin policy |
| Cross-site request forgery | Another site's page makes the browser send a request with the victim's cookie | The browser's same-origin policy |
| Trust boundary | A line where data passes from something you don't control to something you do | Trust boundaries |
| Virtual patch | A WAF rule that covers one known flaw while its fix waits | Three layers, three different jobs |

## Check your understanding

```quiz
question: "A page sends a hidden form field price=40 with every order. Can the application trust it?"
choices:
  - text: "No: the client chooses every field, hidden or not, so the price must come from the application's own data"
    correct: true
    why: "Hidden only means the browser doesn't show it. A script can send any value, so anything that matters is checked or looked up on the server."
  - text: "Yes, because the field is hidden from the customer"
    why: "Hidden fields are in the page's source and in the request; anyone can change them."
  - text: "Yes, if the site uses HTTPS"
    why: "HTTPS stops others on the path changing the request. The customer writes it, and can change it before it is encrypted."
```

```quiz
question: "Why is cross-site scripting worse than a page from another site simply sending requests to the shop?"
choices:
  - text: "A script inside the shop's own page runs in the shop's origin, so the same-origin policy lets it read the shop's pages and act as the customer"
    correct: true
    why: "The policy separates origins; it trusts everything inside one. A script injected into the shop's page is inside."
  - text: "Because the other site's requests are always blocked by the browser"
    why: "Sending is often allowed, which is why cross-site request forgery exists; reading the answer is what's refused."
  - text: "Because XSS breaks TLS"
    why: "The script arrives in the shop's own page over the shop's own TLS session; TLS is untouched."
```

```quiz
question: "The shop's WAF blocks every injection-shaped request at the proxy. Why must the code still be fixed?"
choices:
  - text: "The WAF matches the forms of attack it has rules for; a form nobody wrote a rule for, or a path around the proxy, still reaches the flaw"
    correct: true
    why: "A WAF is a second layer and a way to buy time (a virtual patch), not the fix. The flaw is in the code."
  - text: "Because the WAF slows the site down"
    why: "It adds some work per request, but that is not why the code needs fixing."
  - text: "It doesn't need to be: a WAF that blocks every attack makes the flaw harmless"
    why: "No rule set knows every form of an attack, and a WAF can be bypassed or misconfigured."
```

## Where you'll see this

- `websec-reading-waf`: how a WAF scores requests, false positives, and what it can't see.
- `websec-waf-detect`, `websec-waf-block`, `websec-waf-tuning`, `websec-waf-limits`: a WAF built,
  tuned and tested in front of the stand-in shop.
- `websec-tls-terminate`, `websec-tls-policy`, `websec-tls-acme`, `websec-tls-headers`: TLS in front of Juice Shop,
  then the browser's security headers from the proxy: HTTP Strict Transport Security and a Content Security Policy.
- `websec-troubleshooting`: four tickets in the WAF and TLS setups.
- `hostnet-firewall-reverse-proxy`: the reverse proxy everything here sits in.
- `security-reading-threat-model`: defense in layers, and zones.

## Reference

- OWASP wiki (archive), ["History of OWASP"](https://archive.owasp.org/index.php/History_of_OWASP): Mark Curphey's announcement of 24 September 2001, the suggestion of a standard testing methodology on a SecurityFocus list, the wider scope, attack categories, who would use it, "open source and available to all" (Introduction)
- OWASP wiki (archive), ["Updates OWASP Top Ten Project"](https://archive.owasp.org/index.php/Updates_OWASP_Top_Ten_Project): the January 2003 Top Ten and its items A1 to A10 (Introduction; The OWASP Top 10:2025)
- [OWASP Top Ten project page](https://owasp.org/www-project-top-ten/): "a standard awareness document for developers and web application security", and that companies should adopt it (Introduction)
- [OWASP Top 10:2025](https://top10.owasp.org/2025): the ten categories; [A01](https://top10.owasp.org/2025/A01_2025-Broken_Access_Control/) (CWE-918 SSRF mapped), [A02](https://top10.owasp.org/2025/A02_2025-Security_Misconfiguration/), [A03](https://top10.owasp.org/2025/A03_2025-Software_Supply_Chain_Failures/) (its history from 2013), [A04](https://top10.owasp.org/2025/A04_2025-Cryptographic_Failures/), [A05](https://top10.owasp.org/2025/A05_2025-Injection/) (includes cross-site scripting), [A06](https://top10.owasp.org/2025/A06_2025-Insecure_Design/), [A07](https://top10.owasp.org/2025/A07_2025-Authentication_Failures/), [A08](https://top10.owasp.org/2025/A08_2025-Software_or_Data_Integrity_Failures/), [A09](https://top10.owasp.org/2025/A09_2025-Security_Logging_and_Alerting_Failures/), [A10](https://top10.owasp.org/2025/A10_2025-Mishandling_of_Exceptional_Conditions/) (new for 2025)
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html): HTTP semantics; methods (§9), status codes (§15)
- [RFC 6265 §4.1.2](https://www.rfc-editor.org/rfc/rfc6265.html#section-4.1.2): `Set-Cookie` attributes `Secure` and `HttpOnly`
- [MDN: Set-Cookie](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Set-Cookie): the `SameSite` attribute
- [RFC 6454 §3.2](https://www.rfc-editor.org/rfc/rfc6454.html#section-3.2): the origin of a URI
- [MDN: Same-origin policy](https://developer.mozilla.org/en-US/docs/Web/Security/Same-origin_policy): what the policy restricts
- [OWASP Cheat Sheet Series](https://cheatsheetseries.owasp.org/): [SQL Injection Prevention](https://cheatsheetseries.owasp.org/cheatsheets/SQL_Injection_Prevention_Cheat_Sheet.html), [Cross Site Scripting Prevention](https://cheatsheetseries.owasp.org/cheatsheets/Cross_Site_Scripting_Prevention_Cheat_Sheet.html), [Cross-Site Request Forgery Prevention](https://cheatsheetseries.owasp.org/cheatsheets/Cross-Site_Request_Forgery_Prevention_Cheat_Sheet.html)
- [OWASP Application Security Verification Standard](https://owasp.org/www-project-application-security-verification-standard/)
- [OWASP Juice Shop](https://owasp.org/www-project-juice-shop/), [DVWA](https://github.com/digininja/DVWA), [OWASP WebGoat](https://owasp.org/www-project-webgoat/): practice applications
- [RFC 9110 §3.3](https://www.rfc-editor.org/rfc/rfc9110.html#section-3.3): HTTP is stateless; two requests on a connection may not be assumed to come from the same client
- Netscape, ["Client Side State - HTTP Cookies"](https://web.archive.org/web/2007/http://wp.netscape.com/newsref/std/cookie_spec.html), preliminary specification (archived copy): what a cookie is for, shopping applications as an example
- [RFC 6265 §8.2](https://www.rfc-editor.org/rfc/rfc6265.html#section-8.2): cookies as ambient authority, and cross-site request forgery
- [RFC 6454 §3](https://www.rfc-editor.org/rfc/rfc6454.html#section-3) and [§3.2](https://www.rfc-editor.org/rfc/rfc6454.html#section-3.2): Adam Barth, "The Web Origin Concept", 2011: how the policy evolved (Going deeper: where the name and the policy came from), why the scheme is part of the origin, why resources are grouped
- Microsoft, ["Happy 10th birthday Cross-Site Scripting!"](https://learn.microsoft.com/en-us/archive/blogs/dross/happy-10th-birthday-cross-site-scripting), 2009: how the name was chosen in January 2000 (Going deeper: where the name and the policy came from)
- CERT Coordination Center, [Advisory CA-2000-02](https://web.archive.org/web/2005/http://www.cert.org/advisories/CA-2000-02.html), 2 February 2000 (archived copy): "Malicious HTML Tags Embedded in Client Web Requests"
- [MDN: Evolution of HTTP](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Evolution_of_HTTP): Berners-Lee's team, 1989 to 1991, and Netscape's SSL at the end of 1994 (Introduction)
- [PCI SSC FAQ 1593](https://www.pcisecuritystandards.org/faqs/1593/): requirement 6.4.2 effective 31 March 2025; [PCI DSS v3.2.1 to v4.0 summary of changes](https://listings.pcisecuritystandards.org/documents/PCI-DSS-v3-2-1-to-v4-0-Summary-of-Changes-r1.pdf): the wording of 6.4.2 (Introduction)
