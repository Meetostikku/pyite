# Blocking, and the first false positive

## Introduction

**What this lab is about.** A web application firewall (WAF) that only watches protects nothing.
This lab turns blocking on, so requests that score as attacks stop at the proxy with `403 Forbidden`,
and then meets the price of blocking: the **false positive**, a real customer's normal request that
the rules score as an attack.

**The story so far.** `websec-reading-waf` tells where ModSecurity and the Open Worldwide Application
Security Project (OWASP) Core Rule Set (CRS) came from and how CRS adds up a score.
`websec-waf-detect` put them in front of the shop in detection only, and the audit log showed what
they would have stopped.

**Why blocking is its own step.** CRS keeps finding and deciding apart: each rule only reports what
it saw, and one evaluation at the end weighs the total ([CRS documentation, Anomaly
scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/)). So switching from
watching to blocking changes one setting, not the rules. What it changes for the business is bigger:
from now on a rule's mistake is a lost order. The CRS documentation warns that false positives left
untuned can end with someone switching CRS off completely ([CRS documentation, Paranoia
levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/)).

**Where this lab fits.** This is the second lab of the `waf` series. It starts where
`websec-waf-detect` ended; `websec-waf-tuning` then raises the paranoia level and tunes it against a
day of traffic, and `websec-waf-limits` asks what still passes.

## Before you start

- `websec-waf-detect`: nginx and ModSecurity with the Core Rule Set on `waf` in detection only, and the
  audit log in JavaScript Object Notation (JSON). This lab starts where it ended.
- `websec-reading-waf`: how a request's anomaly score adds up to the threshold, and what a false positive is.

## Scenario

The web application firewall (WAF) on `waf` has watched the shop's traffic in detection only: eight of
the nine replayed attacks were scored, and nothing was blocked. Today it starts blocking. The attacks
should stop at `waf` with `403 Forbidden`, customers should notice nothing, and the first real customer
who does notice is your first false positive.

| Node | Address | Here |
|---|---|---|
| `attacker` | `203.0.113.66` | replays the review's attacks, from **Tests** |
| `client` | `198.51.100.10` | `shop-browse`, and one customer's order with a delivery note (in **Tests**) |
| `waf` | `192.168.20.10` | nginx, ModSecurity 3.0.18, the OWASP Core Rule Set (CRS) 4.25.2 at paranoia level 1 |
| `shop` | `192.168.30.10` | the stand-in backend: it says what reached it |
| `log1` | `192.168.40.10` | ModSecurity's messages from `waf`, in `/var/log/remote/waf.log` |

## Concepts for this lab

### What changes when the engine is On

With `SecRuleEngine On`, ModSecurity carries out the disruptive actions its rules ask for (ModSecurity v3
reference manual). In CRS, almost every rule only adds points; the one that acts is `949110`, the
inbound blocking evaluation at the end of phase 2. When the request's anomaly score is at or above the
threshold (5 by default), it denies the request with status 403 (CRS documentation, "Anomaly scoring").

Why wait until the end of phase 2, instead of refusing at the first match? Because a single match is
weak evidence, and the rules are written to add up. CRS keeps finding things and deciding things
apart: each rule reports what it saw, and one evaluation weighs the total ([CRS documentation,
Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/)). You gain a
complete entry in the log, with every rule the request matched, and one number to reason about. You
pay with some extra work on requests that were lost already.

```mermaid
sequenceDiagram
  participant A as attacker
  participant W as waf (nginx + ModSecurity)
  participant S as shop
  A->>W: POST /login user=' OR 1=1--
  Note over W: phase 2: 942100 matches, +5<br/>949110: score 5 >= 5, deny
  W-->>A: 403 Forbidden
  Note over S: never sees the request
```

The request never leaves `waf`: nginx answers the client itself, with its own error page. In the logs a
blocked transaction looks different in three places:

| Where | Detection only | Blocking |
|---|---|---|
| the client | the shop's answer, `200` | nginx's page, `403 Forbidden` |
| the audit log | `"secrules_engine":"DetectionOnly"`, `"http_code":200` | `"secrules_engine":"Enabled"`, `"http_code":403` |
| the error log (and `log1`) | `[info] ... ModSecurity: Warning.` | `[error] ... ModSecurity: Access denied with code 403 (phase 2).` |

### False positives

A false positive is a normal request that the rules score as an attack. CRS's rules are written for
every application at once, so they recognize shapes, not intentions: a semicolon followed by a Structured Query Language (SQL) verb
looks like a second statement being smuggled into a query, whether it was typed by an attacker or by a
customer writing delivery instructions.

The audit log is how you tell which: each message names the
rule (`ruleId`), the part of the request it matched (`ARGS:note` is the form field `note`), and the
matched text (`data`). That is everything a fix needs: one rule, one argument, one path.

There are two tempting shortcuts, and both cost more than they look. Raising the threshold helps
every attack as much as it helps the customer: some attacks are covered by one rule only and can
never score more than 5, so CRS advises a higher threshold only for a short time, during tuning
([CRS documentation, Anomaly score
thresholds](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/)).

Editing the rule
itself makes a private copy that the next update overwrites ([CRS documentation, Directly modifying
CRS rules](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/)). A narrow
exclusion avoids both.

Doing nothing is a choice too. The CRS documentation warns that untuned false positives lead to a
poor user experience, and can end with someone deciding to switch CRS off completely ([CRS
documentation, Paranoia levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/)).
A WAF that annoys customers may end up switched off.

## Part 1 — Blocking on

**Predict.** In `websec-waf-detect` eight attacks had audit log entries ending with `949110`, and
`cmd-semicolon` had none. With the engine On, which attacks get `403`, and which one still reaches the
shop?

```show
title: Blocked requests never reach shop
text: Run the attack replay from Tests after Task 1. The requests reach waf, but only one crosses into shop.
live:
  link: shop:eth1
  filter: HTTP
  match: "GET|POST"
```

**Task 1.** Turn the rule engine on, and reload nginx.

```bash on:waf
sed -i 's/^SecRuleEngine .*/SecRuleEngine On/' /etc/nginx/modsecurity.conf
nginx -t && systemctl reload nginx.service
```

Run **Test your defense: the review's attacks, through waf** in **Tests**:

```text
403 sqli-login     POST /login
403 sqli-union     GET /search?q=%27+UNION+SELECT+username%2Cpassword+FROM+users--
403 xss-search     GET /search?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E
403 xss-review     POST /review
403 traversal      GET /download?f=..%2F..%2Fetc%2Fpasswd
403 cmd-pipe       GET /ping?host=warehouse+%7C+whoami
200 cmd-semicolon  GET /ping?host=warehouse%3B+id
403 ssrf-metadata  POST /stock
403 crs-test       GET /?foo=/etc/passwd&bar=/bin/sh
```

Then a customer's whole visit, 30 requests (**A customer's visit** in **Tests**):

```bash on:client
shop-browse
```

```text
30 requests: 30 passed, 0 blocked (403), 0 failed
```

**What happened.** Every request the audit log had flagged now ends at `waf` with `403`; on the capture
only `cmd-semicolon` crosses into `shop`, as the prediction said: a rule set can only block what it scores.
The customer's visit, with its searches, login, review and checkout, scored below 5 on every request and
passed untouched. On `log1` the same verdicts now read `Access denied with code 403 (phase 2)`:

```bash on:log1
grep -c 'Access denied' /var/log/remote/waf.log
```

```show
title: "What happened: eight attacks end at waf, one reaches shop"
text: Step through the replay and the customer's visit with the engine On.
tables:
  "waf: replay verdicts":
    columns: [attack, answer]
    rows: []
simulate:
  - caption: attacker sends sqli-login through r1 and fw1 to waf. CRS scores it 5 and rule 949110, the blocking evaluation, now refuses it.
    send: [{path: [attacker, r1, fw1, waf], label: POST /login, color: "#c92a2a"}]
    tables: {"waf: replay verdicts": {set: [[sqli-login, "403 at waf"]]}}
  - caption: waf answers 403 itself. The request never goes on to shop.
    send: [{path: [waf, fw1, r1, attacker], label: "403", color: "#e8590c"}]
  - caption: The same happens to the other seven attacks the audit log had flagged, from sqli-union to crs-test.
    send:
      - {path: [attacker, r1, fw1, waf], label: 7 attacks, color: "#c92a2a"}
      - {path: [waf, fw1, r1, attacker], label: "403 ×7", color: "#e8590c", at: 1.5}
    tables: {"waf: replay verdicts": {set: [[sqli-union, "403 at waf"], [xss-search, "403 at waf"], [xss-review, "403 at waf"], [traversal, "403 at waf"], [cmd-pipe, "403 at waf"], [ssrf-metadata, "403 at waf"], [crs-test, "403 at waf"]]}}
  - caption: "cmd-semicolon, host=warehouse; id, matched no rule. With nothing to score, waf proxies it to shop, the one request on the capture."
    send:
      - {path: [attacker, r1, fw1, waf], label: "GET /ping", color: "#c92a2a"}
      - {path: [waf, fw1, shop], label: "GET /ping", color: "#c92a2a", at: 2.2}
    tables: {"waf: replay verdicts": {set: [[cmd-semicolon, "200 from shop"]]}}
  - caption: client's visit, 30 requests with searches, a login, a review and a checkout, scores below 5 on every request and passes through waf to shop.
    send:
      - {path: [client, r1, fw1, waf], label: 30 requests, color: "#1c7ed6"}
      - {path: [waf, fw1, shop], label: 30 requests, color: "#1c7ed6", at: 2.2}
  - caption: waf's syslog copy on log1 now records each refusal as "Access denied with code 403 (phase 2)".
    send: [{path: [waf, fw1, log1], label: Access denied, color: "#868e96"}]
```

```quiz
question: "With the engine On, `cmd-semicolon` still returns 200. What would make it 403 without touching the shop's code?"
choices:
  - text: "Lowering the inbound anomaly threshold to 1"
    why: "The request matched no rule, so its score is 0; no threshold above 0 can block it, and a threshold that low blocks far more normal traffic."
  - text: "A rule written for that page and argument (a virtual patch)"
    correct: true
    why: "No generic rule scores it, so a specific rule must: on /ping, a semicolon in host is never normal. websec-waf-tuning writes it."
  - text: "Nothing: a WAF can't stop command injection"
    why: "CRS stopped `| whoami` with four rules. This one form just has no generic rule that wouldn't also hit normal text."
```

## Part 2 — The first false positive

A customer, Mary, orders from the shop with a delivery note: "Fish & chips shop next door; drop off at
the back door". Nothing about it is an attack.

```show
title: Mary's order meets rule 942350
text: Run A customer's order with a delivery note from Tests and watch where it stops.
live:
  link: waf:eth1
  filter: HTTP
  match: "POST|403"
```

```show
title: Mary's order and the rule that stopped it
text: "Task 2's two commands as they ran in our run: the order from client, then its audit log entry on waf."
simplifies: "Both commands are shortened with …; Task 2 has them in full. The audit log line is cut in two, and its end with …"
scene: {type: terminal, host: "client, then waf", from: "websec-waf-block, Task 2: curl on client, jq on waf's modsec_audit.log"}
simulate:
  - caption: Mary's order, with her name, her address and the delivery note. waf answers 403 itself; the order never reaches shop.
    run:
      cmd: "curl … http://waf/checkout … --data-urlencode 'note=Fish & chips shop next door; drop off at th…'"
      out: HTTP 403
      hl: {HTTP 403: bad}
  - caption: "On waf, the audit log entry for that order. Rule 942350 matched \"; drop off\" in the field note."
    run:
      cmd: "jq -c 'select(.transaction.request.uri == \"/checkout\" …) | …' …/modsec_audit.log | tail -2"
      out: |
        {"ruleId":"942350","msg":"Detects MySQL UDF injection and other data/structure manipulation…
        "data":"Matched Data: ; drop off found within ARGS:note: Fish & chips shop next door; drop off…
      hl: {"942350": warn, "; drop off found within ARGS:note": warn}
  - caption: The next line is the blocking evaluation. One CRITICAL match is 5 points, exactly the threshold, so 949110 refused the whole order.
    run:
      cmd: ""
      out: '{"ruleId":"949110","msg":"Inbound Anomaly Score Exceeded (Total Score: 5)","data":""}'
      hl: {"Total Score: 5": bad}
```

**Predict.** Mary's order has three free-text fields: a name with an apostrophe, an address with a
semicolon, and the note. Which one, if any, will a paranoia level 1 rule score?

**Task 2.** Send Mary's order (**A customer's order with a delivery note** in **Tests**), find its entry in
the audit log, and write in `/root/waf/false-positive.txt` the rule that scored it and the argument it
matched.

```bash on:client
curl -s -o /dev/null -w 'HTTP %{http_code}\n' http://waf/checkout --data-urlencode "name=Mary O'Neil" \
  --data-urlencode "address=12 O'Connell St; Flat 3" \
  --data-urlencode 'note=Fish & chips shop next door; drop off at the back door'
```

```text
HTTP 403
```

```bash on:waf
jq -c 'select(.transaction.request.uri == "/checkout" and .transaction.response.http_code == 403) | .transaction.messages[] | {ruleId: .details.ruleId, msg: .message, data: .details.data}' /var/log/nginx/modsec_audit.log | tail -2
```

```text
{"ruleId":"942350","msg":"Detects MySQL UDF injection and other data/structure manipulation attempts","data":"Matched Data: ; drop off found within ARGS:note: Fish & chips shop next door; drop off at the back door"}
{"ruleId":"949110","msg":"Inbound Anomaly Score Exceeded (Total Score: 5)","data":""}
```

Write down what you found:

```bash on:waf
cat > /root/waf/false-positive.txt <<'TXT'
request:  POST /checkout from 198.51.100.10 (client), a customer's delivery note
rules:    942350 (then 949110, the blocking evaluation, score 5)
argument: ARGS:note
why:      "; drop off" looks like an SQL statement after a semicolon
TXT
```

**What happened.** One CRITICAL rule, `942350`, matched `; drop off` in the field `note`: 5 points, exactly
the threshold, so `949110` blocked the whole order. Its pattern (in
`REQUEST-942-APPLICATION-ATTACK-SQLI.conf`) looks for a semicolon, optional spaces, an SQL verb such as
`drop`, `select` or `update`, and then a word: that is how `; DROP TABLE orders` is smuggled after a
query, and it is also how people write English.

Look at the rest of the order: `O'Neil` and
`O'Connell St; Flat 3` passed, because a quote alone or a semicolon before `Flat` match nothing at
paranoia level 1. Mary sees an error page; the shop loses an order. `websec-waf-tuning` writes the
narrow exclusion: rule `942350`, argument `note`, path `/checkout`, and nothing more.

```quiz
question: "Mary's order was blocked by 942350 on ARGS:note. Which change fixes her order and keeps the most protection?"
choices:
  - text: "Turn the engine back to DetectionOnly until the rules are tuned"
    why: "That unblocks Mary and every attacker with her: every attack in Part 1 would reach the shop again."
  - text: "Remove rule 942350 for the whole site"
    why: "Then a `; drop table` in the login or search field is no longer scored by it either."
  - text: "Stop 942350 testing ARGS:note on /checkout only"
    correct: true
    why: "One rule, one argument, one path: every other field and page is still tested by 942350, and every other rule still tests note."
```

## Security lens

- Blocking makes the WAF part of the shop's availability: a bad rule update or a false positive now loses
  orders. Change rules the way you change code, with a test run of normal traffic first
  (`websec-waf-tuning`).
- `cmd-semicolon` still reaches the shop with blocking on. Watch for it in the shop's own log
  (`grep 'ping?host=.*%3B' /var/log/shop/access.log` on `shop`) until the code is fixed.
- A 403 from the WAF tells an attacker which inputs it scores. Attackers probe for what passes; the error
  page should say nothing about the rule, as nginx's default page doesn't.
- `Access denied` lines on `log1` are an early warning: many from one address in a short time is someone
  probing. `grep -c 'client 203.0.113.66' /var/log/remote/waf.log` counts them.

## Summary

- You turned the rule engine on. Eight of the nine replayed attacks now end at the WAF with 403, and the shop never sees them.
- A rule set can only block what it scores, so the one attack that matched no rule still reaches the shop.
- A customer's normal visit of 30 requests passed untouched.
- The decision waits until the end of phase 2, so the log shows everything a request matched and one number decides.
- Mary's order was the first false positive: one critical rule matched her delivery note, and 5 points are enough to block.
- The audit log gives everything a fix needs: one rule, one argument, one path.
- Raising the threshold weakens the WAF against every attack, and editing a rule makes a private copy that the next update overwrites. A narrow exclusion avoids both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Disruptive action | What a rule does to a request beyond logging it, such as denying it | Concepts for this lab |
| Blocking evaluation | The rule at the end of phase 2 that denies a request at or above the threshold | Concepts for this lab |
| Inbound threshold | The score at which a request is denied, 5 by default | Concepts for this lab |
| False positive | A normal request that the rules score as an attack | Concepts for this lab |
| Matched data | The piece of text a rule matched, and the field it was in | Part 2 — The first false positive |
| Narrow exclusion | A change that stops one rule testing one argument on one path | Part 2 — The first false positive |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check websec-waf-block
```

## Further consideration

1. Mary's order failed with a bare `403` page. What should the customer see instead, and what should the
   shop's staff be told, without giving an attacker a map of the rules?
2. A false positive and an attack can match the same rule. What would you compare, in the audit log and
   outside it, before deciding that a blocked request was a customer's?

## Reference

- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)): `SecRuleEngine On`, disruptive actions, the audit log fields (Part 1, Part 2)
- [CRS documentation: Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/): rule 949110 blocks at the inbound threshold (Concepts)
- [CRS documentation: False positives and tuning](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/): what a false positive is and how to find it in the logs (Part 2)
- [CRS 4.25.2 REQUEST-942](https://raw.githubusercontent.com/coreruleset/coreruleset/v4.25.2/rules/REQUEST-942-APPLICATION-ATTACK-SQLI.conf): rule 942350's pattern and paranoia level (Part 2)
- [nginx: error_log](https://nginx.org/en/docs/ngx_core_module.html#error_log): the levels `info` and `error` in the log lines (Concepts)
- [CRS documentation: Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/), "How Anomaly Scoring Mode Works" and "Anomaly Score Thresholds": detection apart from blocking, and why not to raise the threshold (Concepts)
- [CRS documentation: False positives and tuning](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/), "Directly Modifying CRS Rules" (Concepts)
- [CRS documentation: Paranoia levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/), "Choosing an Appropriate Paranoia Level": what untuned false positives lead to (Concepts)
