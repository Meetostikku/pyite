# ModSecurity in detection only

## Introduction

**What it is.** A web application firewall (WAF) reads each Hypertext Transfer Protocol (HTTP)
request before the application does, and judges whether its form looks like an attack. It answers a
problem no network firewall can: an attack on a web shop arrives on the same port, from the same kind
of address, as a customer's order, and only the text inside the request tells them apart. This lab
builds one with ModSecurity, the engine, and the Core Rule Set (CRS) of the Open Worldwide Application
Security Project (OWASP), its rules.

**Where it came from.** `websec-primer` tells how OWASP began, and `websec-reading-waf` tells
ModSecurity's story, from an Apache module in 2002 to an OWASP project in 2024. This lab's own topic is
the first step of every new WAF: watch before you block. Blocking from the start means customers find
the rule set's mistakes, one failed order at a time; detection only moves that discovery into a log.

**Where it's used today.** The same rule set sits inside cloud WAFs. Microsoft's Azure WAF default
rule set 2.2 is based on OWASP CRS 3.3.4 and scores requests by anomaly scoring by default, and the
preconfigured WAF rules of Google Cloud Armor are based on CRS as well. What you read in this lab's
audit log is how those services decide too.

**Where this lab fits.** This is the first lab of the `waf` series and the first hands-on lab of the
module. You put nginx in front of the shop, load the rules in detection only and read what they see.
`websec-waf-block` then turns blocking on, `websec-waf-tuning` raises the paranoia level and tunes it,
and `websec-waf-limits` finds what the WAF can't stop.

## Before you start

- `hostnet-firewall-reverse-proxy`: nginx as a reverse proxy, how `proxy_pass` hands a request to the application, and what the X-Forwarded-For header is for. Part 1
  here is a short recap of it.
- `websec-reading-waf`: what a web application firewall is, ModSecurity's phases, the Core Rule Set's
  anomaly score and paranoia levels, and the difference between blocking and detection only. This lab builds what that lesson describes.

## Scenario

The shop's customers reach the application server, `shop`, straight through the firewall `fw1`. You are
putting a web application firewall (WAF) in front of it on `waf`, a Debian host in the demilitarized
zone (DMZ): nginx as a reverse proxy, with ModSecurity and the OWASP Core Rule Set (CRS) loaded.

The first rule of a new WAF is to watch before it blocks, so in this lab it only detects. `shop` runs a
stand-in backend that answers every request with what reached it, so you always see what got through.

| Node | Role | Address | Port |
|---|---|---|---|
| `attacker` | an attacker on the internet | `203.0.113.66/24` | eth1 → `r1` |
| `client` | a customer on the internet | `198.51.100.10/24` | eth1 → `r1` |
| `r1` | internet router (FRR) | `203.0.113.1`, `198.51.100.1`, `10.0.1.0/31` | eth1, eth2, eth3 → `fw1` |
| `fw1` | the shop's firewall (nftables) | `10.0.1.1/31`, `.1` on each inside network | eth1 outside, eth2 DMZ, eth3 servers, eth4 mgmt |
| `waf` | reverse proxy and WAF (Debian, nginx, ModSecurity 3.0.18, CRS 4.25.2) | `192.168.20.10/24` (DMZ) | eth1 → `fw1` |
| `shop` | the application (a stand-in backend on port 80) | `192.168.30.10/24` (servers) | eth1 → `fw1` |
| `log1` | log server (rsyslog, syslog on port 514) | `192.168.40.10/24` (mgmt, management) | eth1 → `fw1` |

`fw1` lets the internet reach `waf` on Transmission Control Protocol (TCP) ports 80 and 443, and still
`shop` itself on port 80, as it was before the WAF; `waf` may reach `shop` on 80 and `log1` on User
Datagram Protocol (UDP) port 514. `attacker` replays the attacks the shop's last security review found, from **Test your defense: the review's attacks, through waf** in **Tests**;
`client` has `shop-browse` and `shop-replay`, normal customer traffic.

## Concepts for this lab

### The reverse proxy, in one paragraph

A reverse proxy accepts the customer's Transmission Control Protocol (TCP) connection itself, reads the
Hypertext Transfer Protocol (HTTP) request, and opens a second connection of its own to the application
(`hostnet-firewall-reverse-proxy`). So the application sees the proxy's address as its peer, and learns
the customer's from the `X-Forwarded-For` header the proxy adds. That second connection is the point: a
proxy holds the whole request before the application gets any of it, so it can inspect it and refuse it.

The lost address is a side effect, not a goal. The specification that standardizes such headers says
that hiding the client is, most of the time, neither the purpose of a proxy nor a desired effect,
and that a way to pass the information on is therefore needed ([Request for Comments (RFC) 7239
§1](https://www.rfc-editor.org/rfc/rfc7239.html#section-1)). It matters here because everything the
shop does by address, from its access log to spotting abuse, would otherwise see one very busy
customer: the proxy.

### ModSecurity, CRS and the two files that load them

ModSecurity is a library with an nginx module. On `waf` the module is already loaded
(`/etc/nginx/modules-enabled/50-mod-http-modsecurity.conf`), and nothing uses it yet. Three files decide
what it does:

| File | Holds | Here |
|---|---|---|
| `/etc/nginx/modsecurity.conf` | the engine's own settings: `SecRuleEngine`, the request body, the audit log | `SecRuleEngine DetectionOnly` already |
| `/etc/nginx/crs-setup.conf` | CRS's settings: paranoia level, thresholds | you copy it from `crs-setup.conf.example` |
| `/etc/nginx/modsecurity_includes.conf` | the list of rule files to load, in order | `modsecurity.conf`, then (commented out) `crs-setup.conf` and CRS's rules |

The order matters: CRS's settings must be read before its rules use them. In nginx, two directives
connect a site to all of this: `modsecurity on;` and `modsecurity_rules_file`, which names the list.

### DetectionOnly

`SecRuleEngine` has three values (ModSecurity v3 reference manual): `Off`; `On`, where a rule may block;
and `DetectionOnly`, where every rule runs and every match is logged, but no request is ever refused.
CRS still adds up each request's anomaly score, and its blocking rule `949110` still fires when the score
reaches the threshold of 5; it just can't act. That is what makes it safe to load a rule set in front of
an application nobody has tested it with.

The other thing you might try is to block from the start, and fix complaints as they come. The
trouble is who finds the mistakes: customers do, one failed order at a time. Watching first moves
that discovery into a log. ModSecurity takes "only watch" seriously. Its request size limit normally
refuses a body that is too long, but in this mode it inspects the part that fits and lets the rest
through ([ModSecurity v3 reference manual,
SecRequestBodyLimitAction](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x))).

The cost is time without protection. While you watch, attacks get through as well, and that is why
the phase needs an end date.

### The audit log

`SecAuditEngine RelevantOnly` writes one audit log entry for each transaction that matched a rule (or got
an error status), to `/var/log/nginx/modsec_audit.log`. `SecAuditLogFormat JSON` makes each entry one
JavaScript Object Notation (JSON) object on one line, and `SecAuditLogParts` picks the sections it holds: `A` the entry's header,
`B` the request headers, `C` the request body, `F` the response headers, `H` the rule messages, `Z` the
end. This is what one entry looks like, trimmed to the fields you'll read:

```json
{"transaction": {
   "client_ip": "203.0.113.66", "host_ip": "192.168.20.10", "host_port": 80,
   "request": {"method": "POST", "uri": "/login"},
   "response": {"http_code": 200},
   "producer": {"secrules_engine": "DetectionOnly", "components": ["OWASP_CRS/4.25.2\""]},
   "messages": [
     {"message": "SQL Injection Attack Detected via libinjection",
      "details": {"ruleId": "942100", "severity": "2",
                  "data": "Matched Data: s&1c found within ARGS:user: ' OR 1=1--"}},
     {"message": "Inbound Anomaly Score Exceeded (Total Score: 5)",
      "details": {"ruleId": "949110", "severity": "0"}}]}}
```

| Field | Means |
|---|---|
| `client_ip` | who connected to the WAF: here `attacker` |
| `request.uri` | the path and query string |
| `response.http_code` | what the client got: 200, because detection only never blocks |
| `secrules_engine` | the engine's mode for this transaction |
| `messages[].details.ruleId` | each rule that matched; the first three digits are the CRS family |
| `details.data` | what matched, in which variable: `ARGS:user` is the form field `user` |
| `details.severity` | a number, as in syslog: 2 is CRITICAL (5 points), 3 ERROR, 4 WARNING, 5 NOTICE |
| `949110`'s message | the total anomaly score, compared with the threshold |

An entry holds so much because its reader comes later and wasn't there. Seeing what an application
is really sent was ModSecurity's first purpose: its author, Ivan Ristić, was responsible for several
web products whose servers kept only access and error logs, and those "didn't say much"
([ModSecurity Handbook, chapter
1](https://www.feistyduck.com/library/modsecurity-handbook-2ed-free/online/ch01-introduction.html)).
To tell an attack from a customer you need the field, the text and the rule together.

The same completeness is a risk. A login form's body contains a password. The Open Worldwide
Application Security Project (OWASP) advises against capturing query strings, headers, cookies and
bodies indiscriminately, and says to leave out or mask sensitive fields before they are logged
([OWASP Virtual Patching Cheat
Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Virtual_Patching_Cheat_Sheet.html)).

## Part 1 — nginx in front of the shop

Today a customer's request goes from `client` through `fw1` straight to `shop`. Watch the link into
`shop` while you build the proxy: before Task 1 the requests arrive from the customer's own address,
after it from `waf`'s.

```show
title: Who connects to shop
text: Run "A customer's visit" from Tests, before and after Task 1, and watch the requests arrive at shop.
live:
  link: shop:eth1
  filter: HTTP
  match: "GET|POST"
```

**Predict.** Once the proxy is in place, which address will `shop` report as the one that connected to it, and where will the customer's address go?

**Task 1.** On `waf`, write an nginx site that proxies to `shop` and passes the customer's address on,
enable it, and start nginx.

```bash on:waf
cat > /etc/nginx/sites-available/shop <<'CONF'
upstream shop_app {
    server 192.168.30.10:80;
}
server {
    listen 192.168.20.10:80;
    server_name waf;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
CONF
ln -sf ../sites-available/shop /etc/nginx/sites-enabled/shop
nginx -t && systemctl enable nginx.service && systemctl restart nginx.service
```

The `upstream` block names the application, `proxy_pass` sends every request to it, and the two
`proxy_set_header` lines keep the name the customer asked for and add the customer's address to
`X-Forwarded-For`. Then, from the customer:

```bash on:client
curl -s http://waf/
```

```text
shop: GET / reached the application, from 192.168.20.10, for 198.51.100.10
```

**What happened.** `shop`'s peer is now `192.168.20.10`, `waf`, and the customer's address arrives only
as a header. That header is a claim, not a fact: anyone who reaches `shop` directly can send their own.
In the capture the requests into `shop` now come from `waf`. Nothing is inspected yet.

```show
title: "What happened: two connections instead of one"
text: Step through the customer's request before and after the proxy.
tables:
  "shop: who sent GET /":
    columns: [when, connected from, X-Forwarded-For]
    rows: []
simulate:
  - caption: Before Task 1, client's request goes through r1 and fw1 straight to shop. shop's peer is the customer itself.
    send: [{path: [client, r1, fw1, shop], label: GET /, color: "#1c7ed6"}]
    tables: {"shop: who sent GET /": {set: [[before the proxy, 198.51.100.10, none]]}}
  - caption: After Task 1, client asks for http://waf/. Its TCP connection ends at waf, which reads the whole request.
    send: [{path: [client, r1, fw1, waf], label: GET /, color: "#1c7ed6"}]
    ports: {waf:eth1: {text: nginx proxy, tone: info}}
  - caption: waf opens a second connection of its own to shop, keeps the Host header and adds X-Forwarded-For with the customer's address.
    send: [{path: [waf, fw1, shop], label: GET / + XFF, color: "#2b8a3e"}]
    tables: {"shop: who sent GET /": {set: [[through waf, 192.168.20.10, 198.51.100.10]]}}
  - caption: shop's answer goes back to waf, and waf sends it on to client over the first connection.
    send:
      - {path: [shop, fw1, waf], label: "from .20.10, for …", color: "#868e96"}
      - {path: [waf, fw1, r1, client], label: answer, color: "#868e96", at: 1.5}
```

```quiz
question: "Through the proxy, shop reports `from 192.168.20.10, for 198.51.100.10`. Which of the two addresses can shop trust, and why?"
choices:
  - text: "198.51.100.10, because it is the customer's real address"
    why: "It is only a header. The proxy wrote it here, but a client that reaches shop directly can write any value it likes."
  - text: "192.168.20.10, because it is the address of the TCP connection"
    correct: true
    why: "The peer address comes from the connection itself. The forwarded address is trustworthy only when the peer is the proxy you know."
  - text: "Neither, because the proxy rewrites both"
    why: "The proxy doesn't change the peer address shop sees: it is the proxy's own, from its own connection."
```

## Part 2 — The rule set, watching only

A rule set nobody has tested against your application will block some real customers. So you load it in
detection only: every rule runs, every match is written down, and every request still reaches the shop.
Afterwards the audit log tells you what CRS thinks of your traffic, attacks and customers alike.

```show
title: Detection only - the attacks still reach shop
text: Run the attack replay from Tests after Task 2. Every attack crosses into shop, and each one is logged.
live:
  link: shop:eth1
  filter: HTTP
  match: "GET|POST"
```

**Predict.** The replay sends nine requests: two Structured Query Language (SQL) injections, two
cross-site scripting (XSS) payloads, a path traversal, two command injections, a server-side request
forgery (SSRF) to the cloud metadata address and CRS's own install test. In detection only, how many
reach the shop? Will CRS flag all nine?

**Task 2.** Copy CRS's settings into place, include CRS in the list of rules, switch the audit log to
JSON, and turn ModSecurity on for the site. Then replay the attacks, and write in `/root/waf/missed.txt`
the name of any attack the audit log has no entry for.

```bash on:waf
cp /usr/share/modsecurity-crs4/crs-setup.conf.example /etc/nginx/crs-setup.conf
sed -i -e 's|^#include crs-setup.conf$|include crs-setup.conf|' \
       -e 's|^#include /usr/share/modsecurity-crs4/rules/\*.conf$|include /usr/share/modsecurity-crs4/rules/*.conf|' \
       /etc/nginx/modsecurity_includes.conf
sed -i 's/^SecAuditLogParts .*/SecAuditLogParts ABCFHZ/' /etc/nginx/modsecurity.conf
echo 'SecAuditLogFormat JSON' >> /etc/nginx/modsecurity.conf
sed -i 's|^    server_name waf;$|    server_name waf;\n\n    modsecurity on;\n    modsecurity_rules_file /etc/nginx/modsecurity_includes.conf;|' \
    /etc/nginx/sites-available/shop
nginx -t && systemctl reload nginx.service
```

`nginx -t` now prints `ModSecurity-nginx v1.0.5 (rules loaded inline/local/remote: 0/849/0)`: 849 rules
from local files. Run **Test your defense: the review's attacks, through waf** in **Tests**. Every line starts `200`. Now read the audit log, one line per transaction:

```bash on:waf
jq -c '{uri: .transaction.request.uri, rules: [.transaction.messages[].details.ruleId]}' /var/log/nginx/modsec_audit.log
```

```text
{"uri":"/login","rules":["942100","949110"]}
{"uri":"/search?q=%27+UNION+SELECT+username%2Cpassword+FROM+users--","rules":["942100","942190","942270","942360","949110"]}
{"uri":"/search?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E","rules":["941100","941110","941160","941390","949110"]}
{"uri":"/review","rules":["941100","941110","941160","941180","949110"]}
{"uri":"/download?f=..%2F..%2Fetc%2Fpasswd","rules":["930100","930110","930110","930120","932160","949110"]}
{"uri":"/ping?host=warehouse+%7C+whoami","rules":["932235","932260","932340","932380","949110"]}
{"uri":"/stock","rules":["931100","934110","949110"]}
{"uri":"/?foo=/etc/passwd&bar=/bin/sh","rules":["930120","932160","949110"]}
```

Eight entries for nine attacks. Compare the paths with the replay's list: `/ping?host=warehouse%3B+id`
(`warehouse; id`) has none, so it matched no rule at all.

```bash on:waf
echo cmd-semicolon > /root/waf/missed.txt
```

**What happened.** Every attack reached the shop, as detection only promises, and eight were scored: SQL
injection by the 942 rules, XSS by 941, traversal by 930, command injection by 932, the metadata fetch by
934 (and 931, remote file inclusion, because the value is a full Uniform Resource Locator, URL). Each entry ends with `949110`, the
blocking evaluation, which would have refused the request with blocking on.

The one miss is instructive:
`| whoami` matched four rules, `; id` none. A generic rule set can't flag every two-letter word after a
semicolon without flagging ordinary text too; `websec-waf-tuning` closes that gap with a rule that knows
this one page.

```show
title: "What happened: nine attacks reach shop, eight leave an entry"
text: Step through the replay with the engine in DetectionOnly.
tables:
  "waf: audit log entries":
    columns: [attack, rule families]
    rows: []
simulate:
  - caption: attacker sends sqli-login through r1 and fw1 to waf. Rule 942100 matches the user field, and 949110 reports the score of 5.
    send: [{path: [attacker, r1, fw1, waf], label: POST /login, color: "#c92a2a"}]
    tables: {"waf: audit log entries": {set: [[sqli-login, "942 → 949110"]]}}
  - caption: waf still hands the request to shop, and attacker gets 200. The audit log keeps the entry.
    send:
      - {path: [waf, fw1, shop], label: POST /login, color: "#c92a2a"}
      - {path: [waf, fw1, r1, attacker], label: "200", color: "#2b8a3e", at: 1.5}
  - caption: Six more attacks are scored the same way, each by its own family of rules, and each reaches shop.
    send:
      - {path: [attacker, r1, fw1, waf], label: 6 attacks, color: "#c92a2a"}
      - {path: [waf, fw1, shop], label: 6 attacks, color: "#c92a2a", at: 2.2}
    tables: {"waf: audit log entries": {set: [[sqli-union, "942 → 949110"], [xss-search, "941 → 949110"], [xss-review, "941 → 949110"], [traversal, "930, 932 → 949110"], [cmd-pipe, "932 → 949110"], [ssrf-metadata, "931, 934 → 949110"]]}}
  - caption: "crs-test, CRS's own install test, matches 930120 and 932160. Eight entries so far."
    send:
      - {path: [attacker, r1, fw1, waf], label: crs-test, color: "#c92a2a"}
      - {path: [waf, fw1, shop], label: crs-test, color: "#c92a2a", at: 2.2}
    tables: {"waf: audit log entries": {set: [[crs-test, "930, 932 → 949110"]]}}
  - caption: "cmd-semicolon, host=warehouse; id, matches no rule at all. It reaches shop like the rest, and the audit log gets no entry."
    send:
      - {path: [attacker, r1, fw1, waf], label: "GET /ping", color: "#c92a2a"}
      - {path: [waf, fw1, shop], label: "GET /ping", color: "#c92a2a", at: 2.2}
    ports: {waf:eth1: {text: no entry, tone: warn}}
```

```quiz
question: "In detection only, the audit log shows 949110 'Inbound Anomaly Score Exceeded (Total Score: 5)' for the login attack, but the attacker got 200. Why?"
choices:
  - text: "949110 only reports; another rule does the blocking"
    why: "949110 is the rule that blocks in CRS. With the engine On, its match refuses the request."
  - text: "The engine in DetectionOnly runs every rule, including 949110, but never carries out a block"
    correct: true
    why: "DetectionOnly evaluates and logs every rule, so 949110 still matches, but disruptive actions such as deny are not executed."
  - text: "A score of 5 is below the threshold"
    why: "The default inbound threshold is 5, and 949110 matches when the score is at or above it."
```

## Part 3 — The evidence, off the box

The audit log lives on `waf`. An attacker who takes over the WAF, or an operator who fills its disk, takes
the evidence with it. So the WAF's messages should also go to a log server. ModSecurity writes one line
per matched rule to nginx's error log, at nginx's `info` level, and nginx can send its error log by syslog
itself, with no extra daemon on `waf`.

The point of the second copy is who can change it. A record kept on the machine it describes is only
as trustworthy as that machine, and the WAF is a host in this design that everyone on the internet
may talk to. A line that has already left can't be edited from there.

```show
title: ModSecurity's messages travel to log1
text: Run the attack replay after Task 3. Each matched rule is one syslog message from waf to log1.
live:
  link: log1:eth1
  filter: udp port 514
simulate:
  - {path: [attacker, r1, fw1, waf], label: "POST /login (SQLi)", color: "#e8590c"}
  - {path: [waf, fw1, log1], label: "syslog: id 942100", color: "#1c7ed6", at: 1.6}
  - {path: [waf, fw1, log1], label: "syslog: id 949110", color: "#1c7ed6", at: 2.2}
```

```show
title: What log1 keeps
text: "On log1 after Task 3 and one replay of the nine attacks, in our run."
simplifies: "The syslog line is one line on log1; here it is split at its fields, and its tags are cut (…)."
scene: {type: terminal, host: "log1", prompt: "#", from: "throwaway run of websec-waf-detect (Task 3, the review's attacks), rsyslog on log1"}
simulate:
  - caption: "The nine attack requests became 34 lines in the file rsyslog keeps for waf: one per matched rule."
    run:
      cmd: wc -l /var/log/remote/waf.log
      out: 34 /var/log/remote/waf.log
      hl: {"34": info}
  - caption: "The SQL injection's line. log1 stamped it with its own time and waf's address; the rest is what nginx wrote: rule file, id, message and the matched text. Warning. is detection only's word: the request still reached the shop."
    run:
      cmd: grep 'id "942100"' /var/log/remote/waf.log | head -1
      out: |
        2026-12-19T18:30:43.680500+00:00 192.168.20.10 waf: 2026/12/19 18:30:43 [info] 450#450: *1
        ModSecurity: Warning. detected SQLi using libinjection.
        [file "/usr/share/modsecurity-crs4/rules/REQUEST-942-APPLICATION-ATTACK-SQLI.conf"] [line "46"]
        [id "942100"] [rev ""] [msg "SQL Injection Attack Detected via libinjection"]
        [data "Matched Data: s&1c found within ARGS:user: ' OR 1=1--"] [severity "2"]
        [ver "OWASP_CRS/4.25.2"] … [uri "/login"] [unique_id "179770504342.135734"] [ref "v183,10"],
        client: 203.0.113.66, server: waf, request: "POST /login HTTP/1.1", host: "waf"
      hl: {"192.168.20.10 waf:": info, "ModSecurity: Warning.": info, "[id \"942100\"]": warn, "client: 203.0.113.66": warn}
```

**Predict.** The site's error log is set to `warn`, nginx's usual level. ModSecurity writes its messages at
`info`. Which of them would reach `log1`?

**Task 3.** Give the site an error log of its own at level `info`, kept on `waf`, and a second one sent to
`log1` by syslog.

```bash on:waf
sed -i 's|^    modsecurity on;$|    error_log /var/log/nginx/shop-error.log info;\n    error_log syslog:server=192.168.40.10:514,tag=waf info;\n\n    modsecurity on;|' \
    /etc/nginx/sites-available/shop
nginx -t && systemctl reload nginx.service
```

| Part | Means |
|---|---|
| `error_log /var/log/nginx/shop-error.log info` | this site's error log, kept on `waf`; a second `error_log` adds a destination, it doesn't replace one |
| `syslog:server=192.168.40.10:514` | send each line by syslog over UDP to `log1` |
| `tag=waf` | the program name each message carries, so `log1` can tell sources apart |
| `info` | the lowest level written; ModSecurity's messages are `info`, so `warn` would drop them all |

Replay the attacks, then read what arrived:

```bash on:log1
tail -2 /var/log/remote/waf.log
```

```text
2026-12-18T13:07:46.750314+00:00 192.168.20.10 waf: 2026/12/18 13:07:46 [info] 373#373: *23 ModSecurity: Warning. detected SQLi using libinjection. [file "/usr/share/modsecurity-crs4/rules/REQUEST-942-APPLICATION-ATTACK-SQLI.conf"] [line "46"] [id "942100"] [msg "SQL Injection Attack Detected via libinjection"] [data "Matched Data: s&1c found within ARGS:user: ' OR 1=1--"] [severity "2"] ... client: 203.0.113.66, server: waf, request: "POST /login HTTP/1.1", host: "waf"
```

**What happened.** Each matched rule became one syslog message: `log1` stamped it with its own receive
time and `waf`'s address, then the line nginx wrote, with the rule's file, id, message, matched data and
the client. `Warning.` is detection only's word; with blocking on, the same line says the request was
refused.

The audit log stays on `waf` with the full request; `log1` keeps a copy of the verdicts that the
WAF itself can't erase. Syslog over UDP has no delivery guarantee, which is acceptable for a lab and the
reason production shippers use TCP or a queue.

```quiz
question: "You set the site's syslog error_log to level `warn` and nothing reaches log1, although the audit log fills up. Why?"
choices:
  - text: "UDP syslog is dropped by fw1"
    why: "fw1 allows waf to log1 on UDP 514, and with level info the same messages arrive."
  - text: "ModSecurity's messages are written at nginx's info level, below warn"
    correct: true
    why: "error_log writes its level and everything more severe. info is less severe than warn, so a warn log drops every ModSecurity line."
  - text: "The audit log and the error log can't both be on"
    why: "They are independent: the audit log is ModSecurity's file, the error log is nginx's."
```

## Security lens

- In detection only, the WAF protects nothing: every attack in this lab reached `shop`. Keep this phase
  short and planned, with a date for blocking (`websec-waf-block`).
- `fw1` still lets the internet reach `shop` directly. Run **Test your defense: the attacks, straight at shop** in **Tests** and compare the audit log: nothing. `websec-waf-limits` closes that path.
- `shop` trusts `X-Forwarded-For` from anyone. Only the proxy's own address should be believed;
  `grep xff=- /var/log/shop/access.log` on `shop` shows the requests that didn't come through `waf`.
- The audit log holds request bodies (`C`), so passwords and personal data end up in it. Limit who reads
  it, and keep it no longer than you need.
- An attacker who can read the WAF's rules learns what it doesn't see, as `; id` showed. The shop's code
  must still be fixed.

## Summary

- You put nginx in front of the shop as a reverse proxy. The shop now sees the proxy as its peer, and the customer's address arrives only as a header.
- A forwarded address is a claim. Believe it only when the connection comes from a proxy you run.
- You loaded ModSecurity and the Core Rule Set in detection only: every rule runs and every match is logged, but nothing is refused.
- The replay showed what that means: all nine attacks reached the shop, eight of them were scored, and one matched no rule at all.
- An audit log entry names the request, each rule that matched, the field and the matched text, and ends with the total score.
- A generic rule set misses some attacks, because a rule wide enough to catch them would also flag ordinary text.
- The WAF's messages go to a log server as well, so a copy of the evidence is out of reach of anyone who takes over the WAF.
- Watching protects nothing, so this phase needs an end date. The log holds request bodies, so limit who reads it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Reverse proxy | A server that takes the customer's connection and opens its own to the application | Concepts for this lab |
| Peer address | The address at the other end of the connection itself, which a header can't change | Part 1 — nginx in front of the shop |
| Detection only | The engine mode in which rules run and log but never refuse a request | Concepts for this lab |
| Audit log | One entry per flagged transaction, with the request, the rules and the matched data | Concepts for this lab |
| Rule family | The first three digits of a rule's id, which say what kind of attack it looks for | Concepts for this lab |
| Blocking evaluation | The rule that compares the total score with the threshold; here it can only log | Concepts for this lab |
| Error log level | The lowest severity a log keeps; set too high, it drops ModSecurity's messages | Part 3 — The evidence, off the box |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check websec-waf-detect
```

## Further consideration

1. Detection only on real traffic finds false positives, but how long do you run it? What would you
   measure to decide that the WAF is ready to block?
2. ModSecurity's messages went to `log1` over UDP. What is lost when `log1` is down, and how would you
   change the design so the verdicts survive?

## Reference

- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)): `SecRuleEngine` and DetectionOnly, `SecAuditEngine RelevantOnly`, `SecAuditLogFormat`, `SecAuditLogParts` (Part 2)
- [ModSecurity-nginx README](https://github.com/owasp-modsecurity/ModSecurity-nginx): `modsecurity`, `modsecurity_rules_file` (Part 2)
- [CRS documentation: Installing CRS](https://coreruleset.org/docs/1-getting-started/1-1-crs-installation/): `crs-setup.conf` before the rules, the `?foo=/etc/passwd&bar=/bin/sh` test request (Part 2)
- [CRS documentation: Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/): severity points, threshold 5, rule 949110 (Concepts, Part 2)
- [CRS rules folder](https://github.com/coreruleset/coreruleset/tree/main/rules): the rule families 930, 931, 932, 934, 941, 942 (Part 2)
- [nginx: ngx_http_proxy_module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html): `proxy_pass`, `proxy_set_header`, `$proxy_add_x_forwarded_for` (Part 1)
- [nginx: error_log and logging to syslog](https://nginx.org/en/docs/syslog.html): `syslog:server=`, `tag=` (Part 3)
- [nginx core module: error_log](https://nginx.org/en/docs/ngx_core_module.html#error_log): levels, several logs on one level (Part 3)
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1): syslog severities 0 to 7, which ModSecurity's severity numbers follow (Concepts)
- [RFC 7239 §1](https://www.rfc-editor.org/rfc/rfc7239.html#section-1): what a proxy hides, and why it has to be passed on (Concepts)
- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)), SecRequestBodyLimitAction: partial processing in detection only (Concepts)
- Christian Folini and Ivan Ristić, [*ModSecurity Handbook: Getting Started*, 2nd edition, chapter 1](https://www.feistyduck.com/library/modsecurity-handbook-2ed-free/online/ch01-introduction.html), Feisty Duck: the visibility problem (Concepts); the first version, an Apache module, in November 2002 (Introduction)
- [OWASP Virtual Patching Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Virtual_Patching_Cheat_Sheet.html), Preparation Phase: what not to capture in an audit log (Concepts)
- Microsoft Learn, [Azure WAF DRS and CRS rule groups and rules](https://learn.microsoft.com/en-us/azure/web-application-firewall/ag/application-gateway-crs-rulegroups-rules): default rule set 2.2 based on OWASP CRS 3.3.4, anomaly scoring by default (Introduction)
- Google Cloud, [Cloud Armor preconfigured WAF rules](https://cloud.google.com/armor/docs/waf-rules): the preconfigured rules are based on the OWASP ModSecurity Core Rule Set (Introduction)
- [OWASP blog, 9 January 2024: Trustwave transfers ModSecurity custodianship to OWASP](https://owasp.github.io/blog/2024/01/09/ModSecurity.html): ModSecurity an OWASP project since 2024 (Introduction)
