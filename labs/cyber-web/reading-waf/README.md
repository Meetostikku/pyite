# What a WAF can and can't do

A web application firewall (WAF) reads each Hypertext Transfer Protocol (HTTP) request before the
application does, and decides whether it looks like an attack. A network firewall asks "may this
address talk to that port?"; a WAF asks "is this request, with these parameters, something the
application should ever be given?". This lesson explains where a WAF sits, how ModSecurity and the
OWASP Core Rule Set (CRS) decide, why they sometimes block a real customer, and what no WAF can
catch. The `waf` labs build all of it in front of a stand-in for a web shop's application: it
answers every request with what reached it, so you see exactly what the WAF let through. The
shop's flaws in the examples below (a ping page that passes its argument to a shell, an order page
with no owner check) are the story's, found by its security review.

The Open Worldwide Application Security Project (OWASP) is the open community behind the Top 10
list of web risks, ModSecurity and CRS.

```mermaid
flowchart LR
  C["client"] --> W["WAF: rules score the request"]
  W -- "score below the threshold" --> A["application"]
  W -- "score at or above it" --> B["403 Forbidden"]
  A --> W
  W --> C
```

## Concepts for this lesson

- **Request.** What the browser sends: a method (`GET`, `POST`), a path (`/search`), a query string
  (`?q=lamp`), headers (`Cookie`, `User-Agent`) and, for a form, a body (`user=alice&pass=…`). A WAF
  inspects all of these.
- **Argument.** One named value from the query string or the body: in `?q=lamp`, the argument `q` has
  the value `lamp`. ModSecurity calls the set of them `ARGS`.
- **Rule.** One test: "if this part of the request matches this pattern, do this". A **rule set** is
  a few hundred of them, written by people who study attacks.
- **True positive, false positive.** A true positive is an attack the WAF flagged. A false positive is
  a normal request it flagged: a customer blocked for writing an apostrophe.
- **Blocking** answers the client with an error (here `403 Forbidden`) and never passes the request
  on. **Detection only** runs every rule and writes the log, but lets the request through.
- **Audit log.** ModSecurity's record of each flagged transaction: the request, the rules that
  matched and what was done. It is the WAF's main evidence.

## Where a WAF sits

A WAF has to see the request in clear text, so it sits where HTTP is decoded: in or next to the
reverse proxy that already terminates Transport Layer Security (TLS) and forwards requests to the
application (`hostnet-firewall-reverse-proxy` builds such a proxy with nginx). There are three
common shapes:

| Shape | Example | Gives | Costs |
|---|---|---|---|
| A module inside the proxy | ModSecurity in nginx (these labs) | no extra hop; the proxy's TLS and logs | the proxy's process does the WAF's work |
| A separate proxy in front | a WAF appliance or a second nginx | one place for many applications | another hop, another certificate to manage |
| A cloud service | a content delivery network's WAF | absorbs traffic before it reaches you | your TLS keys and traffic go through a provider |

Whatever the shape, it only protects what passes through it. If clients can reach the application
another way, the WAF sees nothing of that traffic. The last part of this lesson comes back to it.

```show
title: A request through the WAF
text: Step through one search request that the WAF lets through, and one it stops.
simplifies: One request each; TLS, the connection setup and the WAF's rule loop are left out.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    waf: {at: [300, 130], kind: server, label: "nginx + ModSecurity"}
    shop: {at: [560, 130], kind: server, label: shop}
  links: [client-waf, waf-shop]
tables:
  "waf: requests":
    columns: [request, rules matched, outcome]
    rows: []
simulate:
  - caption: The client searches the shop for a lamp. Nothing in the request matches an attack pattern, so nginx passes it on to the shop.
    send:
      - {path: [client, waf, shop], label: "GET /search?q=lamp", color: "#e8590c", pdu: {proto: HTTP GET, Path: /search, Arg q: lamp}}
    tables: {"waf: requests": {set: [["q=lamp", none, passed]]}}
  - caption: The shop's answer goes back through the same proxy. With response inspection on, the WAF could check it too.
    send:
      - {path: [shop, waf, client], label: "200 OK", color: "#c2255c"}
  - caption: "Now the search carries a script tag. A cross-site scripting rule matches the argument q, and the WAF answers 403 itself: the shop never sees the request."
    send:
      - {path: [client, waf], label: "GET /search?q=<script>", color: "#e8590c", drop: "403 Forbidden", pdu: {proto: HTTP GET, Path: /search, Arg q: "<script>alert(1)</script>"}}
    tables: {"waf: requests": {set: [["q=<script>…", "XSS rule", "blocked, 403"]]}}
```

### Two ways to decide: known bad or known good

A **negative security model** lists what is bad and lets everything else through: "block anything
that looks like Structured Query Language (SQL) injection". It works for any application without knowing it, which is why a
generic rule set such as CRS is negative. Its weakness is the attack nobody wrote a rule for.

A **positive security model** lists what is good and blocks everything else: "`/search` takes one
argument, `q`, of at most 100 letters, digits and spaces". It stops attacks nobody has imagined yet,
but someone must write and keep up that list for every page, and each new feature breaks it until
the list is updated. Real deployments mix both: a negative rule set for everyone, and a few positive
rules where a page is simple and valuable (a login form, a payment callback).

```quiz
question: "A shop adds a new page, `/gift-cards`, on Monday. Which WAF model blocks its normal requests until someone updates the rules?"
choices:
  - text: "The negative model, because the page is unknown to it"
    why: "A negative model only blocks what looks like an attack; a page it has never heard of passes like any other."
  - text: "The positive model, because the new page isn't on its list of allowed requests"
    correct: true
    why: "A positive model allows only what is described. A new page, or a new argument, is blocked until the list is updated."
  - text: "Neither: WAFs learn new pages by themselves"
    why: "Some products offer a learning mode, but a rule set like CRS has no idea what your pages are; a positive list has to be written."
```

## ModSecurity: the engine

ModSecurity is an open-source WAF engine, licensed under Apache-2.0. Version 2 was a module for the
Apache web server. Version 3 split it in two: **libmodsecurity**, a library that holds the rule
engine, and **connectors** that plug it into a web server; the nginx connector is the one these labs
load. In January 2024 Trustwave, its custodian until then, handed ModSecurity over to OWASP (OWASP
blog, 9 January 2024), so it now lives at `github.com/owasp-modsecurity`.

The engine does nothing by itself. It reads **rules** written in its own language, SecLang. The
nginx connector adds two directives: `modsecurity on;` turns the engine on for a server or location,
and `modsecurity_rules_file` names the file of rules to load.

### A rule, read part by part

Here is a real rule from CRS 4.25.2, `REQUEST-942-APPLICATION-ATTACK-SQLI.conf`, shortened (the
tags and the logged text are cut):

```text
SecRule REQUEST_COOKIES|REQUEST_COOKIES_NAMES|REQUEST_HEADERS:User-Agent|ARGS_NAMES|ARGS "@detectSQLi" \
    "id:942100,\
    phase:2,\
    block,\
    t:none,t:utf8toUnicode,t:urlDecodeUni,t:removeNulls,\
    msg:'SQL Injection Attack Detected via libinjection',\
    tag:'paranoia-level/1',\
    severity:'CRITICAL',\
    setvar:'tx.inbound_anomaly_score_pl1=+%{tx.critical_anomaly_score}'"
```

| Part | Here | Means |
|---|---|---|
| variables | `REQUEST_COOKIES\|…\|ARGS` | which parts of the request to test: cookie values and names, the `User-Agent` header, argument names and values |
| operator | `@detectSQLi` | how to test them: libinjection, a library that tokenises the text the way an SQL parser would and recognises injection shapes |
| `id` | `942100` | the rule's number; the audit log names rules by it |
| `phase` | `2` | when it runs (below) |
| `t:` | `urlDecodeUni`, `removeNulls`, … | transformations applied first, so `%27` is tested as `'` |
| `block` | | do what the rule set's default action says; with CRS that means "add to the score" |
| `severity`, `setvar` | `CRITICAL`, `+%{tx.critical_anomaly_score}` | how bad a match is, and the score it adds |

### Five phases

ModSecurity sees a transaction in five phases (ModSecurity v3 reference manual). A rule names the
earliest phase where its variables exist: the arguments in a form body exist only once the body has
been read, so `942100` runs in phase 2.

| Phase | ModSecurity has | Typical rules |
|---|---|---|
| 1 Request headers | method, path, query string, headers | bad methods, scanners' user agents, early exclusions |
| 2 Request body | the body too (form fields, JSON) | injection and XSS in arguments; the blocking decision |
| 3 Response headers | the application's status and headers | |
| 4 Response body | the page itself (if response body access is on) | data leaks: stack traces, SQL error text |
| 5 Logging | everything | the audit log entry; nothing can be blocked any more |

```show
title: One request through ModSecurity's phases
text: A login form posted with an injection in the user field.
simplifies: Only the rules this example needs; the engine tests every rule of each phase in order.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: attacker}
    waf: {at: [300, 130], kind: server, label: ModSecurity}
    shop: {at: [560, 130], kind: server, label: shop}
    log: {at: [300, 260], kind: server, label: audit log}
  links: [client-waf, waf-shop, waf-log]
tables:
  "waf: transaction":
    columns: [phase, what happened]
    rows: []
simulate:
  - caption: "Phase 1: the headers arrive (POST /login, Content-Type of a form). No header rule matches."
    send:
      - {path: [client, waf], label: "POST /login", color: "#e8590c", pdu: {proto: HTTP POST, Path: /login, Body: "user=' OR 1=1--&pass=x"}, tag: [Path]}
    tables: {"waf: transaction": {set: [["1 headers", "no match"]]}}
  - caption: "Phase 2: ModSecurity reads the body and splits it into arguments. Rule 942100's libinjection test recognises SQL in the argument user."
    tables: {"waf: transaction": {set: [["2 body", "942100 matched in ARGS:user"]]}}
  - caption: "Still in phase 2, the blocking evaluation adds up the score and finds it at the threshold. The engine answers 403 and the shop never sees the request."
    send:
      - {path: [waf, client], label: "403 Forbidden", color: "#c92a2a"}
    tables: {"waf: transaction": {set: [["2 body", "942100 matched, blocked"]]}}
  - caption: "Phase 5: the transaction is written to the audit log with the rule ids, the matched data and the outcome."
    send:
      - {path: [waf, log], label: "audit entry", color: "#1c7ed6"}
    tables: {"waf: transaction": {set: [["5 logging", "audit log entry written"]]}}
```

`SecRuleEngine` says what the engine does with its rules: `Off`, `On` (rules may block), or
`DetectionOnly`, which runs every rule and logs, but never blocks. `SecAuditEngine RelevantOnly`
writes the audit log only for transactions that matched a rule or got an error status, and
`SecAuditLogFormat JSON` writes each entry as one JSON object, which `jq` can count.

```quiz
question: "A rule tests the fields of a JSON body. In which phase can it run first?"
choices:
  - text: "Phase 1, because rules should run as early as possible"
    why: "In phase 1 only the headers have arrived; the body and its fields don't exist yet."
  - text: "Phase 2, once the body has been read and parsed"
    correct: true
    why: "Body arguments exist from phase 2. That's why most injection rules, and CRS's blocking decision, sit in phase 2."
  - text: "Phase 5, when everything is known"
    why: "Phase 5 is logging: the response has already been sent, so it can record the attack but not stop it."
```

## The Core Rule Set: scores, not single matches

ModSecurity ships no rules for attacks. The **OWASP Core Rule Set** is the generic, negative rule set
almost everyone loads: a few hundred rules in files numbered by family. The file number is also the
first three digits of every rule id inside it:

| File | Family | In the `waf` labs |
|---|---|---|
| 920 | protocol enforcement: malformed or odd requests | |
| 930 | local file inclusion, path traversal (`../`) | the download page |
| 932 | remote command execution: shell commands in arguments | the warehouse ping page |
| 934 | generic attacks, including some server-side request forgery (SSRF) | the stock-check fetcher |
| 941 | cross-site scripting (XSS) | comments and search |
| 942 | SQL injection (SQLi) | the login |
| 949 | the inbound blocking evaluation | every blocked request |

The 934 file says itself that CRS gives "only partial protection" against SSRF; a fix in
the code is the real defence.

### Anomaly scoring

CRS doesn't block on the first match. Each matching rule adds points by its severity, and one rule at
the end of phase 2, `949110`, compares the total with a threshold (CRS documentation, "Anomaly
scoring"; `crs-setup.conf`):

| Severity | Points |
|---|---|
| CRITICAL | 5 |
| ERROR | 4 |
| WARNING | 3 |
| NOTICE | 2 |

The inbound threshold is `tx.inbound_anomaly_score_threshold`, **5** by default, so one CRITICAL match
is enough to block, and two WARNING matches (6) are too. Responses have their own threshold, 4, checked
by `959100`. Why add up instead of blocking on one match? Because it lets a weak signal count without
deciding alone: one odd character may be a customer's typo, but an odd character, an SQL keyword and a
comment sequence in the same field are an attack.

```show
title: A score adds up to the threshold
text: Three requests, scored as CRS does at the default threshold of 5.
simplifies: The rules are named by severity, not id; the point is the arithmetic, which is CRS's own.
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    waf: {at: [320, 130], kind: server, label: "CRS, threshold 5"}
    shop: {at: [600, 130], kind: server, label: shop}
  links: [client-waf, waf-shop]
tables:
  "waf: anomaly score":
    columns: [request, matched, score, outcome]
    rows: []
simulate:
  - caption: "A request matches one NOTICE rule: 2 points. 2 is below 5, so 949110 lets it through and the shop answers."
    send: [{path: [client, waf, shop], label: "request A", color: "#e8590c"}]
    tables: {"waf: anomaly score": {set: [[A, "1 NOTICE", 2, passed]]}}
  - caption: "A second request matches two WARNING rules: 3 + 3 = 6, at or above 5. 949110 blocks it, although neither rule would have alone."
    send: [{path: [client, waf], label: "request B", color: "#e8590c", drop: "403, score 6"}]
    tables: {"waf: anomaly score": {set: [[B, "2 WARNING", 6, blocked]]}}
  - caption: "A third request matches one CRITICAL rule: 5 points, exactly the threshold. One CRITICAL match is always enough at the default."
    send: [{path: [client, waf], label: "request C", color: "#e8590c", drop: "403, score 5"}]
    tables: {"waf: anomaly score": {set: [[C, "1 CRITICAL", 5, blocked]]}}
```

### Paranoia levels

Every CRS rule belongs to one of four **paranoia levels** (PL), from PL1 to PL4, written in the rule's
tag (`paranoia-level/1` in rule 942100 above). The CRS documentation describes them in a line each:
PL1 is baseline security that rarely needs tuning, PL2 is for when real user data is involved, PL3 is
"online banking level security with lots of false positives", and PL4 protects the crown jewels.
"Each successive paranoia level is a superset of the previous one": PL2 runs every PL1 rule plus more.

Higher levels catch more evasions because their rules are more suspicious of ordinary text: PL2 has a
rule for SQL comment sequences (`942440`) and one that counts special characters in an argument
(`942430`). Text that a person writes, such as an apostrophe in a name or two dashes in a sentence,
looks a little like both. So each level up buys detection with false positives, and the level is a
choice you make per site, then tune for.

`crs-setup.conf` holds two levels. `tx.blocking_paranoia_level` (default 1) is the level whose rules
count towards blocking. `tx.detection_paranoia_level` may be set higher: its extra rules run and are
logged, but never count. That lets you see what PL2 would block while PL1 still decides, which is the
safe way to move up a level.

```quiz
question: "A site runs blocking paranoia level 1 and detection paranoia level 2. A request matches one PL2 rule of severity CRITICAL and nothing else. What happens?"
choices:
  - text: "It is blocked: CRITICAL is 5 points, the threshold"
    why: "Only rules at or below the blocking paranoia level add to the score that 949110 compares. The PL2 match is logged but doesn't count."
  - text: "It passes, and the PL2 match is logged"
    correct: true
    why: "Detection level 2 runs and logs the PL2 rules, but blocking level 1 means only PL1 points decide. This is how you preview a higher level."
  - text: "It passes and nothing is logged, because PL2 is off"
    why: "With the detection level at 2 the PL2 rules do run; their matches are reported."
```

## False positives, and how to tune them away

### Why they come

A generic rule set knows attacks, not your application. A recipe site's comments contain `<b>`, a
support form contains `SELECT` and `FROM` in a sentence, an Irish customer is called O'Brien. Each can
look like a piece of an attack to a rule that has never seen the page. A false positive costs a real
customer a failed order, and a team that gets too many turns the WAF back to detection only, which
protects no one. So every deployment starts the same way (CRS documentation, "False positives and
tuning"):

1. Run in `DetectionOnly` with real traffic, and read the audit log.
2. For each rule that fires on normal traffic, decide: a real problem, or a false positive?
3. Write an **exclusion** for each false positive, as narrow as possible.
4. Turn blocking on, and keep reading the log.

```show
title: A customer review meets the rule set
text: A normal review, written by a person, scored by rules that don't know the review page.
simplifies: Measured on CRS 4.25.2 at paranoia level 2 (at level 1 this review passes); the other rules' scores and the connection are left out.
stage:
  nodes:
    customer: {at: [40, 130], kind: host, label: customer}
    waf: {at: [320, 130], kind: server, label: "nginx + CRS"}
    shop: {at: [600, 130], kind: server, label: shop}
    log: {at: [320, 260], kind: server, label: audit log}
  links: [customer-waf, waf-shop, waf-log]
tables:
  "waf: the review":
    columns: [field, value, verdict]
    rows: []
simulate:
  - caption: "A customer posts a review: an apostrophe in a name and two dashes in a sentence. Nothing about it is an attack."
    send:
      - {path: [customer, waf], label: "POST /review", color: "#e8590c", pdu: {proto: HTTP POST, Path: /review, Arg text: "O'Brien's roast -- 1 OR 2 servings"}}
    tables: {"waf: the review": {set: [[text, "O'Brien's roast -- 1 OR 2…", scoring…]]}}
  - caption: "At paranoia level 2, three CRITICAL rules match: 932240 (a quote inside a word, as in shell evasion), 942390 (OR between values) and 942440 (the SQL comment sequence --). 15 points, three times the threshold."
    tables: {"waf: the review": {set: [[text, "O'Brien's roast -- 1 OR 2…", "932240, 942390, 942440"]]}}
  - caption: "The WAF blocks the review with 403 and logs it. The shop never gets the review, and the customer sees an error."
    send:
      - {path: [waf, customer], label: "403 Forbidden", color: "#c92a2a"}
      - {path: [waf, log], label: "audit entry", color: "#1c7ed6"}
    tables: {"waf: the review": {set: [[text, "O'Brien's roast -- 1 OR 2…", "false positive"]]}}
```

### Exclusions: one rule, one argument, one path

An exclusion tells the engine to stop applying a rule somewhere. The CRS documentation describes two
kinds:

| Kind | Example | Applies | Goes in |
|---|---|---|---|
| configure-time | `SecRuleRemoveById 942440` | to every request, from the moment the rules are loaded | after the CRS rules (`RESPONSE-999-EXCLUSION-RULES-AFTER-CRS.conf`) |
| runtime | a `SecRule` with a `ctl:` action | only to the transactions that match the exclusion rule | before the CRS rules (`REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf`) |

The first kind is a sledgehammer: `SecRuleRemoveById 942440` turns the SQL comment-sequence rule off
for the whole site, login form included. The narrow way is a runtime exclusion that removes **one
argument** from **one rule** on **one path**:

```text
SecRule REQUEST_FILENAME "@streq /review" \
    "id:1001,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942440;ARGS:text"
```

| Part | Means |
|---|---|
| `REQUEST_FILENAME "@streq /review"` | only when the path is exactly `/review` |
| `id:1001` | your own rule's id; ids up to 99,999 are reserved for local use, CRS uses 900,000 and up |
| `phase:1` | runs before the CRS rules of phase 2 that it changes |
| `pass,nolog` | it decides nothing and logs nothing itself |
| `ctl:ruleRemoveTargetById=942440;ARGS:text` | for this transaction only, rule 942440 skips the argument `text` |

```show
title: One exclusion, two requests
text: The narrow exclusion on /review, and the same text sent to /login.
simplifies: Only rule 942440 is shown; the review's other two matches get exclusions of their own, the same way.
stage:
  nodes:
    customer: {at: [40, 60], kind: host, label: customer}
    attacker: {at: [40, 220], kind: host, label: attacker}
    waf: {at: [320, 140], kind: server, label: "nginx + CRS"}
    shop: {at: [600, 140], kind: server, label: shop}
  links: [customer-waf, attacker-waf, waf-shop]
tables:
  "waf: rule 942440 for this request":
    columns: [request, tests ARGS:text, outcome]
    rows: []
simulate:
  - caption: "The review arrives at /review. Exclusion rule 1001 matches the path in phase 1 and tells 942440 to skip ARGS:text for this one transaction."
    send:
      - {path: [customer, waf], label: "POST /review", color: "#e8590c", pdu: {proto: HTTP POST, Path: /review, Arg text: "O'Brien's roast -- 1 OR 2"}}
    tables: {"waf: rule 942440 for this request": {set: [["/review", "no (excluded)", "…"]]}}
  - caption: "In phase 2, 942440 tests every other argument, cookie and header, finds nothing; the review's other two matches have exclusions of their own, so it reaches the shop."
    send:
      - {path: [waf, shop], label: "POST /review", color: "#e8590c"}
    tables: {"waf: rule 942440 for this request": {set: [["/review", "no (excluded)", passed]]}}
  - caption: "An attacker sends an injection in a field called text to /login. Rule 1001 doesn't match this path, so 942440 tests ARGS:text as always and the request is blocked."
    send:
      - {path: [attacker, waf], label: "POST /login text=' OR 1=1--", color: "#c92a2a", drop: "403 Forbidden"}
    tables: {"waf: rule 942440 for this request": {set: [["/login", "yes", blocked]]}}
```

On `/review`, 942440 still tests every other argument, cookie and header; on `/login` it tests `text`
too. The protection is gone exactly where the false positive was and nowhere else. In
`websec-waf-tuning` you count the false positives in a day of normal traffic, write one exclusion like
this per finding, and check with `grep` that none of them is a bare `SecRuleRemoveById`.

```quiz
question: "The review page's `text` field trips rule 942440. Which exclusion leaves the most protection in place?"
choices:
  - text: "`SecRuleRemoveById 942440`"
    why: "That removes the rule from every page and every argument, including the login form it exists to protect."
  - text: "Setting the blocking paranoia level to 0 on /review"
    why: "That stops every CRS rule from blocking on the page, not just the one that misfires."
  - text: "A rule on path /review with `ctl:ruleRemoveTargetById=942440;ARGS:text`"
    correct: true
    why: "Only that one argument is skipped, only by that one rule, only on that one path; everything else is still tested."
  - text: "Raising the inbound threshold to 10 for the whole site"
    why: "Every attack that scores less than 10 now passes everywhere, so it weakens far more than the review page."
```

### Virtual patching

Sometimes the attack is known and the fix isn't in yet: the code needs a release, or the product is a
vendor's. A **virtual patch** is a WAF rule written for that one flaw, so the attack is stopped at the
proxy while the code waits. In December 2021, for the Log4Shell flaw in the Java library Log4j
(CVE-2021-44228), the CRS team first extended an existing command-injection rule (`932130`) to request
headers such as `User-Agent`, then published a dedicated rule for the `${jndi` lookups the attack uses
(CRS blog, 13 December 2021). A virtual patch for the shop's ping page could be as small as:

```text
SecRule REQUEST_FILENAME "@streq /ping" \
    "id:1101,phase:2,deny,status:403,log,msg:'virtual patch: shell characters in host',chain"
    SecRule ARGS:host "@rx [;&|`$]" "t:none"
```

```show
title: A virtual patch while the code waits
text: The weak ping page passes its host argument to a shell; the patch stops shell characters at the WAF.
simplifies: The shop's code is unchanged in every step; only the WAF's rules differ.
stage:
  nodes:
    attacker: {at: [40, 130], kind: host, label: attacker}
    waf: {at: [320, 130], kind: server, label: "nginx + CRS"}
    shop: {at: [600, 130], kind: server, label: "shop (weak build)"}
  links: [attacker-waf, waf-shop]
tables:
  "waf: /ping requests":
    columns: [host argument, rule 1101, outcome]
    rows: []
simulate:
  - caption: "A normal check: host=warehouse.pyite.lab has no shell characters. Rule 1101's chain doesn't match, and the shop pings the warehouse."
    send:
      - {path: [attacker, waf, shop], label: "GET /ping?host=warehouse", color: "#e8590c"}
    tables: {"waf: /ping requests": {set: [["warehouse.pyite.lab", "no match", passed]]}}
  - caption: "host=warehouse;id would make the weak code run a second command. The path is /ping and the argument holds a semicolon, so both halves of the chain match and the WAF answers 403."
    send:
      - {path: [attacker, waf], label: "GET /ping?host=x;id", color: "#c92a2a", drop: "403, rule 1101"}
    tables: {"waf: /ping requests": {set: [["warehouse;id", "match", "blocked, 403"]]}}
  - caption: "The flaw is still in the code. Once the fix that runs ping with an argument list ships, rule 1101 can go."
```

Why would the ping page need one when CRS has a whole family of command-injection rules? Because a
generic rule has to guess. Measured on CRS 4.25.2, `host=warehouse | whoami` matched four 932 rules at
paranoia level 1, but `host=warehouse; id` matched none, at level 1 or 2: `id` is a two-letter word that
appears in ordinary text far too often to flag. The patch knows something CRS can't: on this page,
a semicolon is never legitimate.

It is a positive-model idea in a negative-model tool: a host name never needs a semicolon. It buys
time; it doesn't fix the code, and it is one more rule to remove once the fix ships.

## What a WAF can't see

A WAF judges each request by its shape. Attacks whose requests look exactly like normal ones pass it
untouched:

| Attack | The request | Why the WAF passes it |
|---|---|---|
| broken access control: alice reads bob's order (`/orders/2` instead of `/orders/1`) | a valid `GET` with a valid cookie | only the application knows that order 2 isn't alice's |
| a business logic flaw: one coupon applied five times | five valid `POST`s | each one is normal; the flaw is in what the code allows |
| a stolen but valid session | a valid cookie | nothing in the request is wrong |
| traffic that goes around the WAF | sent straight to the application's address | the WAF never sees it |
| traffic still inside TLS | encrypted bytes | a WAF that doesn't terminate TLS can't read the request |

That is why each flaw must be fixed in the code, and the WAF is a second layer, not the fix.
Broken access control is A01, the first category of the OWASP Top 10:2025, and no WAF rule knows who
owns order 2.

```show
title: What passes the WAF
text: Two requests that score nothing, and one that never reaches the WAF at all.
simplifies: Scores are those of a request with no attack pattern in it; the shop's code is the weak build.
stage:
  nodes:
    alice: {at: [40, 60], kind: host, label: alice}
    attacker: {at: [40, 220], kind: host, label: attacker}
    fw: {at: [240, 140], kind: router, label: fw1}
    waf: {at: [440, 60], kind: server, label: "nginx + CRS"}
    shop: {at: [640, 140], kind: server, label: shop}
  links: [alice-fw, attacker-fw, fw-waf, waf-shop, fw-shop]
tables:
  "waf: what it saw":
    columns: [request, score, outcome]
    rows: []
simulate:
  - caption: "alice asks for order 2, which is bob's. The request is a normal GET with alice's valid cookie: no rule matches, the score is 0."
    send:
      - {path: [alice, fw, waf, shop], label: "GET /orders/2", color: "#e8590c", pdu: {proto: HTTP GET, Path: /orders/2, Cookie: alice's session}}
    tables: {"waf: what it saw": {set: [["alice: /orders/2", 0, passed]]}}
  - caption: "The weak shop doesn't check the owner and returns bob's order. The WAF passed a valid-looking request; only the code could have refused it."
    send:
      - {path: [shop, waf, fw, alice], label: "200: bob's order", color: "#c2255c"}
  - caption: "The attacker skips the WAF and connects to the shop's own address, because fw1 still allows it. The WAF logs nothing, because it sees nothing."
    send:
      - {path: [attacker, fw, shop], label: "POST /login (SQLi)", color: "#c92a2a"}
    tables: {"waf: what it saw": {set: [["attacker: direct to shop", "not seen", "not inspected"]]}}
```

In `websec-waf-limits` you run both of these, decide where each fix belongs, and make `fw1` send web
traffic only to the WAF.

```quiz
question: "After the WAF is in place, the shop's access log shows requests from client addresses, but the WAF's audit log shows none of them. What's the likeliest reason?"
choices:
  - text: "The requests were normal, so the WAF had nothing to log"
    why: "With `RelevantOnly` normal requests aren't audited, but they would still appear in nginx's access log on the WAF. The shop seeing client addresses directly means they didn't come through the proxy."
  - text: "The clients reach the shop directly, around the WAF"
    correct: true
    why: "Through the proxy, the shop would see the WAF's address as the source. Client addresses at the shop mean a path that skips the WAF, often a firewall rule."
  - text: "The paranoia level is too low"
    why: "The paranoia level changes which rules run on requests the WAF sees; it can't explain requests that never reached it."
```

## A WAF and an IDS

`security-detection` ran Suricata, a network intrusion detection system (IDS), on a mirror port. Both
look for attacks with rules, but they stand in different places:

| | Suricata IDS on a mirror | WAF in the reverse proxy |
|---|---|---|
| sees | copies of packets on a link, every protocol | HTTP requests and responses for the sites it fronts |
| HTTPS | only the handshake, unless it is given the keys | the decoded request, because the proxy terminates TLS |
| acts | alerts; inline as an Intrusion Prevention System (IPS), drops packets | answers the client with 403 before the application sees it |
| knows | flows, addresses, protocol fields | paths, arguments, cookies, the application's own pages |
| tuned by | suppressing or thresholding rules | rule exclusions per path and argument |

They complement each other: the IDS sees the whole network, including traffic around the WAF, and the
WAF sees inside the web requests the IDS can't read.

## Other engines

**Coraza** is an OWASP WAF engine written in Go, licensed under Apache-2.0. It reads the same SecLang
rules, and its README says it is "100% compatible with the OWASP Core Rule Set v4". It runs as a Go
library or in proxies such as Caddy; PYITE's images don't include it, so the labs use ModSecurity.
Commercial and cloud WAFs have their own rule languages, but the ideas in this lesson carry over:
where it sits, what it scores, how to tune it narrowly, and what it can't see.

Standards ask for this layer too. The Payment Card Industry Data Security Standard (PCI DSS) v4.0
requirement 6.4.2, in force since 31 March 2025, asks for an automated technical solution in front of
public-facing web applications that detects and prevents web-based attacks. NIST SP 800-44 Version 2
(2007) lists application-layer firewalls among the protections for public web servers.

## Check your understanding

1. A request matches one ERROR rule and one NOTICE rule at the blocking paranoia level. Is it blocked
   at the default threshold, and why?

   <details class="deeper"><summary>Answer</summary>

   Yes: 4 + 2 = 6, at or above the threshold of 5, so rule 949110 blocks it.

   </details>

2. Your WAF has just gone into blocking mode and the checkout page fails for some customers. How do
   you find out which rule and which field, without guessing?

   <details class="deeper"><summary>Answer</summary>

   Read the audit log entries for the checkout path: each lists the rule ids that matched, the
   variable (`ARGS:address`, say) and the matched data. Count them per rule and argument, then decide
   for each whether it's an attack or a false positive.

   </details>

3. Why is a runtime exclusion with `ctl:ruleRemoveTargetById` safer than `SecRuleRemoveById`?

   <details class="deeper"><summary>Answer</summary>

   It removes one argument from one rule, only for the requests it matches (one path), so the rule
   still protects everything else. `SecRuleRemoveById` removes the rule everywhere.

   </details>

4. Name an attack on the shop that the best-tuned WAF still passes, and the fix.

   <details class="deeper"><summary>Answer</summary>

   Reading someone else's order (`/orders/2`): a valid request, so only an owner check in the code
   stops it. Or traffic sent straight to the shop: a firewall rule that allows web traffic only to the
   WAF.

   </details>

5. What does `DetectionOnly` let you learn before you turn blocking on?

   <details class="deeper"><summary>Answer</summary>

   Which rules fire on your real traffic, and how often: the false positives you must tune before any
   customer is blocked.

   </details>

## Where you'll see this

- `websec-waf-detect`: nginx and ModSecurity in front of the shop in `DetectionOnly`; the audit log.
- `websec-waf-block`: blocking on, and the first false positive.
- `websec-waf-tuning`: PL2, a day of normal traffic, narrow exclusions and a virtual patch.
- `websec-waf-limits`: what passes the WAF, and the fixes in the code and the firewall.
- `security-detection-rules`: an IDS's rules, for comparison.
- `hostnet-firewall-reverse-proxy`: the nginx reverse proxy the WAF is built on.

## Reference

- [CRS documentation: Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/): severity points, inbound threshold 5 and outbound threshold 4, rules 949110 and 959100
- [CRS documentation: Paranoia levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/): PL1 to PL4, each a superset of the last, blocking and executing levels
- [CRS documentation: False positives and tuning](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/): configure-time and runtime exclusions, where each goes, `ctl:ruleRemoveTargetById`
- [CRS documentation: Rule ids](https://coreruleset.org/docs/3-about-rules/ruleid/): ids reserved for local use and for CRS, ids by file
- [CRS 4.25.2 `crs-setup.conf.example`](https://raw.githubusercontent.com/coreruleset/coreruleset/v4.25.2/crs-setup.conf.example): `tx.blocking_paranoia_level`, `tx.detection_paranoia_level`, `tx.inbound_anomaly_score_threshold`
- [CRS 4.25.2 REQUEST-942](https://raw.githubusercontent.com/coreruleset/coreruleset/v4.25.2/rules/REQUEST-942-APPLICATION-ATTACK-SQLI.conf): rule 942100 (quoted, shortened), 942430 and 942440 at PL2
- [CRS 4.25.2 REQUEST-934](https://raw.githubusercontent.com/coreruleset/coreruleset/v4.25.2/rules/REQUEST-934-APPLICATION-ATTACK-GENERIC.conf): the SSRF rules and "only partial protection"
- [CRS rules folder](https://github.com/coreruleset/coreruleset/tree/main/rules): the rule files and their numbers
- [CRS blog: CRS and Log4Shell](https://coreruleset.org/20211213/crs-and-log4j-log4shell-cve-2021-44228/): the virtual patch for CVE-2021-44228
- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)): `SecRuleEngine`, `SecAuditEngine`, `SecAuditLogFormat`, the five phases, `ctl`
- [ModSecurity README](https://github.com/owasp-modsecurity/ModSecurity): libmodsecurity and connectors, Apache-2.0
- [ModSecurity-nginx README](https://github.com/owasp-modsecurity/ModSecurity-nginx): `modsecurity`, `modsecurity_rules_file`
- [OWASP blog, 9 January 2024: Trustwave transfers ModSecurity custodianship to OWASP](https://owasp.github.io/blog/2024/01/09/ModSecurity.html)
- [Coraza README](https://github.com/corazawaf/coraza): Go, Apache-2.0, CRS v4 compatibility
- [OWASP Top 10:2025](https://top10.owasp.org/2025): A01 Broken Access Control
- [PCI SSC FAQ 1593](https://www.pcisecuritystandards.org/faqs/1593/): requirement 6.4.2 effective 31 March 2025; [PCI DSS v3.2.1 to v4.0 summary of changes](https://listings.pcisecuritystandards.org/documents/PCI-DSS-v3-2-1-to-v4-0-Summary-of-Changes-r1.pdf): the wording of 6.4.2
- [NIST SP 800-44 Version 2](https://csrc.nist.gov/pubs/sp/800/44/ver2/final), §8.2.1: application layer firewalls in front of public web servers
