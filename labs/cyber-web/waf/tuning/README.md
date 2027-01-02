# Paranoia level 2, tuned against a day of normal traffic

## Introduction

**What this lab is about.** More protection from a web application firewall (WAF) means rules that
are more suspicious of ordinary text, and so more real customers refused. This lab raises the Core
Rule Set (CRS) to paranoia level 2, measures what that costs on a recorded day of normal traffic,
tunes it back with narrow exclusions, and writes a **virtual patch**: a rule for one known flaw while
the fix in the code waits.

**The story so far.** `websec-reading-waf` tells ModSecurity's story and how paranoia levels and
exclusions work. `websec-waf-block` turned blocking on at level 1 and met the first false positive,
Mary's delivery note.

**Where it came from.** The levels were added for CRS 3, to bring back rules that had been dropped for
causing too many false positives; "The cost of a paranoia level", below, tells it. Virtual patches
have a well-known recent case, the Log4Shell flaw of December 2021; `websec-reading-waf` tells it
("Virtual patching").

**Where this lab fits.** This is the third lab of the `waf` series, after `websec-waf-block`.
`websec-waf-limits` follows, and asks what the tuned WAF still can't see.

## Before you start

- `websec-waf-block`: blocking on at paranoia level 1, and the first false positive, Mary's delivery note
  (rule `942350` on the argument `note`). This lab starts where it ended.
- `websec-reading-waf`: what a paranoia level is, and the two kinds of rule exclusion. You also read JavaScript Object Notation (JSON) with the command-line tool jq; the filter is given and explained.

## Scenario

The web application firewall (WAF) on `waf` blocks at paranoia level 1, and Mary's order still fails.
The shop's owners want more protection than level 1 gives, and no more failed orders. On `client` is a
recorded day of normal traffic, `/root/corpus/normal-day.txt`: 500 requests from customers, no attacks.
You raise the level, measure what it costs on that day, tune it away one exclusion at a time, and patch
the one attack no generic rule caught.

| Node | Address | Here |
|---|---|---|
| `client` | `198.51.100.10` | `shop-replay` replays the day through `waf`; `--blocked` lists what was blocked |
| `attacker` | `203.0.113.66` | replays the review's attacks, from **Tests** |
| `waf` | `192.168.20.10` | nginx, ModSecurity 3.0.18 and the OWASP Core Rule Set (CRS) 4.25.2, blocking at level 1 |
| `shop` | `192.168.30.10` | the stand-in backend |

## Concepts for this lab

### The cost of a paranoia level

Each CRS rule belongs to one Paranoia Level (PL), and level 2 runs every level 1 rule plus more
suspicious ones: for Structured Query Language (SQL) comment sequences such as `--` (`942440`), for `OR`
between values (`942390`), for HyperText Markup Language (HTML) tags (`941320`). Real text contains all of those. The level is set by one variable,
`tx.blocking_paranoia_level`, in rule `900000` of `crs-setup.conf` (CRS documentation, "Paranoia
levels"); the example is shipped commented out, with the value 1.

Why does CRS leave this to you, instead of picking a best level? Its documentation ties the choice to
the security requirements of the service and the time you have to tune.

The project's own examples put a site with no personal data at level 1, one
with names and addresses at level 2, and financial data at level 3. It also warns that tuning the
highest level can take many weeks ([CRS documentation, Paranoia
levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/)). A level is a promise of
work: choose one you have the time to tune.

The levels were added for CRS 3, by a small group who wanted to bring back rules that had been
dropped for causing too many false positives ([Open Worldwide Application Security Project (OWASP)
wiki, Paranoia Mode](https://wiki.owasp.org/index.php/OWASP_ModSec_CRS_Paranoia_Mode)). So a false
positive at level 2 is no surprise. It is the known price of rules that were kept, on purpose, for
people who would tune them.

The only honest way to choose a level is to measure it on your own traffic. A recorded day is a fixed
yardstick: replay it before and after every change, and the number of blocked requests is the number
of customers you would have failed.

This lab moves the blocking level straight away, because the traffic is a recording and no real
customer is refused. On a live site you would first raise only the detection level. The extra rules
then run and write to the log but never count toward blocking, and you raise the blocking level once
the exclusions are in place ([CRS documentation, Moving to a higher paranoia
level](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/)).

### Counting false positives with jq

Each audit log entry holds the path (`request.uri`) and, for each matched rule, its id and the matched
variable inside `details.data` ("found within `ARGS:note`"). Grouping by path, rule and argument gives
one line per false positive *kind*, which is exactly the shape an exclusion has:

```text
     10 /checkout 942440 ARGS:note
```

reads: ten requests to `/checkout` were scored by rule `942440` on the form field `note`.

### Runtime exclusions

A runtime exclusion is a rule of your own that runs before CRS's rules and changes them for one
transaction with the `ctl` action (CRS documentation, "False positives and tuning"; ModSecurity v3
reference manual, `ctl`):

```text
SecRule REQUEST_FILENAME "@streq /checkout" \
    "id:1001,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942350;ARGS:note"
```

| Part | Means |
|---|---|
| `REQUEST_FILENAME "@streq /checkout"` | only when the path, without the query string, is exactly `/checkout` |
| `id:1001` | an id of your own; CRS keeps 900,000 and up, ids below 100,000 are for local rules |
| `phase:1` | before the phase 2 rules it changes |
| `pass,nolog` | it blocks nothing and writes nothing |
| `ctl:ruleRemoveTargetById=942350;ARGS:note` | for this transaction, rule 942350 doesn't look at the argument `note` |

One rule may carry several `ctl` actions, one per rule and argument. The other tools in the manual are
wider: `ctl:ruleRemoveById` removes a whole rule from the transaction, `SecRuleRemoveById` removes it for
every transaction. Neither is used here.

Why not simply correct a rule that misfires? Changing CRS's own files makes a private version of the
rule set. Each update undoes your change, and you have to apply it again by hand ([CRS
documentation, Directly modifying CRS
rules](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/)). An exclusion
keeps your knowledge about the shop in your file, and CRS's knowledge about attacks in theirs. The
cost is small but real: a runtime exclusion is one more rule to evaluate on every request.

It has to be loaded before CRS for a simple reason. It changes how a later rule treats this request,
and a rule that has already run can't be changed.

### A virtual patch

A virtual patch is a rule for one known flaw. ModSecurity's `chain` action joins rules: the request
matches only if every rule in the chain matches, and the first rule carries the action:

```text
SecRule REQUEST_FILENAME "@streq /ping" \
    "id:1101,phase:2,deny,status:403,log,msg:'virtual patch: shell characters in host on /ping',chain"
    SecRule ARGS:host "@rx [;&|`$]" "t:none"
```

`deny,status:403` blocks at once, without waiting for an anomaly score. `@rx [;&|`$]` is a regular
expression matching any one of the five characters a shell treats as the start of another command.

This is the opposite of how CRS works. CRS lists what is bad, for every application at once. A patch
for one field can lean on what is **good**, because you know what a host name looks like.

OWASP
recommends that positive approach for virtual patches ([OWASP Virtual Patching Cheat
Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Virtual_Patching_Cheat_Sheet.html)). This
lab's rule is a halfway step: it still lists forbidden characters, but only on a field where they
never belong. The same page sets the expectation. A virtual patch shortens the time a flaw is
exposed, and it does not remove the flaw.

## Part 1 — Level 2, measured

```show
title: The day of normal traffic at level 2
text: Run A day of normal traffic from Tests after raising the level. Every 403 is a customer you would have failed.
live:
  link: waf:eth1
  filter: HTTP
  match: "403"
```

```show
title: The day's 87 blocks, counted
text: What Task 1's count printed in our run, one form at a time. Each row is one path, one rule and one form field.
simplifies: The count's lines grouped by path, in the order uniq -c printed them; the rules' messages are in the table below.
scene:
  type: table
  from: "websec-waf-tuning, Task 1: shop-replay and the jq count of modsec_audit.log"
tables:
  "the day at level 2":
    columns: [requests, count]
    rows: [[passed, "413"], [blocked (403), "87"], [failed, "0"]]
  "matches: path, rule, field":
    columns: [path rule field, times]
    rows: []
simulate:
  - caption: "shop-replay sent the day's 500 requests. At level 1 only 7 were blocked; at level 2, 87."
    mark: {"the day at level 2": {blocked (403): bad}}
  - caption: "/stock and /search: the stock page's url is a full web address by design, and searches hold -- and 'or'."
    tables: {"matches: path, rule, field": {set: [["/stock 931130 ARGS:url", "19"], ["/search 942440 ARGS:q", "6"], ["/search 942390 ARGS:q", "4"]]}}
    mark: {"matches: path, rule, field": {"/stock 931130 ARGS:url": bad}}
  - caption: "/review: customers write -- and 'OR' in their sentences. Six rules, all on the one field text."
    tables:
      "matches: path, rule, field":
        del: ["/stock 931130 ARGS:url", "/search 942440 ARGS:q", "/search 942390 ARGS:q"]
        set: [["/review 942440 ARGS:text", "16"], ["/review 942390 ARGS:text", "12"], ["/review 942200 ARGS:text", "8"],
              ["/review 942131 ARGS:text", "1"], ["/review 941320 ARGS:text", "1"], ["/review 932240 ARGS:text", "1"]]
  - caption: "/checkout: names, addresses and notes. Mary's note alone trips four rules here. No line is about /login."
    tables:
      "matches: path, rule, field":
        del: ["/review 942440 ARGS:text", "/review 942390 ARGS:text", "/review 942200 ARGS:text",
              "/review 942131 ARGS:text", "/review 941320 ARGS:text", "/review 932240 ARGS:text"]
        set: [["/checkout 942200 ARGS:address", "11"], ["/checkout 942440 ARGS:note", "10"], ["/checkout 942200 ARGS:note", "10"],
              ["/checkout 942480 ARGS:note", "7"], ["/checkout 942350 ARGS:note", "7"], ["/checkout 942210 ARGS:note", "7"],
              ["/checkout 932236 ARGS:note", "7"], ["/checkout 942440 ARGS:address", "6"]]
    mark: {"matches: path, rule, field": {"/checkout 942350 ARGS:note": warn}}
```

**Predict.** At level 1 the day had 7 blocked requests, all of them Mary's note (run it first to see).
How many of the 500 do you expect at level 2?

**Task 1.** Set the blocking paranoia level to 2, keep the audit log so far, replay the day, and write the
number of blocked requests in `/root/waf/pl2-blocked.txt`.

```bash on:waf
cat >> /etc/nginx/crs-setup.conf <<'CONF'

# The shop: blocking paranoia level 2 (websec-waf-tuning)
SecAction "id:900000,phase:1,pass,t:none,nolog,tag:'OWASP_CRS',ver:'OWASP_CRS/4.25.2',setvar:tx.blocking_paranoia_level=2"
CONF
nginx -t && systemctl reload nginx.service
cp /var/log/nginx/modsec_audit.log /root/waf/audit-pl1.log && : > /var/log/nginx/modsec_audit.log
```

```bash on:client
shop-replay | tail -1
```

```text
500 requests: 413 passed, 87 blocked (403), 0 failed
```

```bash on:waf
echo 87 > /root/waf/pl2-blocked.txt
```

Now count them, per path, rule and argument:

```bash on:waf
jq -r 'select(.transaction.client_ip == "198.51.100.10") | .transaction as $t
  | $t.messages[] | select(.details.ruleId != "949110")
  | "\($t.request.uri | split("?")[0]) \(.details.ruleId) \(.details.data | capture("within (MATCHED_VARS:)?(?<v>[A-Z_]+:[A-Za-z_]+)").v)"' \
  /var/log/nginx/modsec_audit.log | sort | uniq -c | sort -rn
```

```text
     19 /stock 931130 ARGS:url
     16 /review 942440 ARGS:text
     12 /review 942390 ARGS:text
     11 /checkout 942200 ARGS:address
     10 /checkout 942440 ARGS:note
     10 /checkout 942200 ARGS:note
      8 /review 942200 ARGS:text
      7 /checkout 942480 ARGS:note
      7 /checkout 942350 ARGS:note
      7 /checkout 942210 ARGS:note
      7 /checkout 932236 ARGS:note
      6 /search 942440 ARGS:q
      6 /checkout 942440 ARGS:address
      4 /search 942390 ARGS:q
      1 /review 942131 ARGS:text
      1 /review 941320 ARGS:text
      1 /review 932240 ARGS:text
```

| Rule | CRS's message | What it saw in the corpus |
|---|---|---|
| 931130 | Possible Remote File Inclusion (RFI) Attack: Off-Domain Reference/Link | the stock page's `url`, `http://wh1:8080/stock/7`, a full address by design |
| 942440 | SQL Comment Sequence Detected | `--` in "lamp -- spare parts", "-- 5 stars" |
| 942390 | SQL Injection Attack | "1 OR 2 servings", "2 or 3 people's desks" |
| 942200 | Detects MySQL comment-/space-obfuscated injections and backtick termination | apostrophes and punctuation in names, addresses and notes |
| 942350, 942480, 942210, 932236 | data manipulation, SQL injection, chained SQL injection, Unix command | Mary's "; drop off at the back door" |
| 942131, 941320, 932240 | Boolean SQL, HTML tag handler, command evasion | one review each: `<b>`, "O'Brien's" |

**What happened.** Level 2 failed 87 of the day's 500 requests, against 7 at level 1: the price of the
extra rules, measured. Every line is a normal customer, and every line is narrow: one path, one rule, one
form field. None of them involves the login, so the login form keeps every rule at full strength. Mary's note alone trips four rules at level 2, which is why tuning per argument beats arguing about a level.

```quiz
question: "The count shows `10 /checkout 942440 ARGS:note`. What does that tell you to exclude?"
choices:
  - text: "Rule 942440, everywhere"
    why: "That would also stop 942440 looking at the login and search fields, where `--` is a real attack sign."
  - text: "Rule 942440 on the argument note, on /checkout only"
    correct: true
    why: "The line names exactly one rule, one argument and one path. An exclusion of that shape removes the false positive and nothing else."
  - text: "Paranoia level 2 on /checkout"
    why: "That drops every level 2 rule on every field of the page, including address and name, for the sake of one rule on one field."
```

## Part 2 — One exclusion per finding

```show
title: An exclusion on /checkout, and the same text on /login
text: Simulated. Mary's note passes on /checkout once its rules skip ARGS:note there; the same text in a login field is still scored.
simulate:
  - caption: "Mary's order reaches waf. Exclusion 1001 matches the path /checkout in phase 1 and removes ARGS:note from rules 942350, 942480, 942210, 932236, 942200 and 942440, for this request only."
    send:
      - {path: [client, r1, fw1, waf], label: "POST /checkout", color: "#e8590c", pdu: {proto: HTTP POST, Path: /checkout, Arg note: "…; drop off at the back door"}}
  - caption: "In phase 2 no rule scores the note, every other field is still tested, and the order goes on to shop."
    send:
      - {path: [waf, fw1, shop], label: "POST /checkout", color: "#e8590c"}
  - caption: "The attacker sends the same words in the login form's user field. No exclusion matches /login, so 942350 tests ARGS:user and the request is refused."
    send:
      - {path: [attacker, r1, fw1, waf], label: "POST /login", color: "#c92a2a", drop: "403, rule 942350"}
```

```show
title: Mary's note on two paths, measured
text: "Mary's delivery note at level 2, sent as the note on /checkout and as the user field on /login, before and after Task 2."
simplifies: "Rule ids only; the login injection's fifth rule, 942390, is cut (+1). Scores are 949110's totals."
scene:
  type: table
  from: "throwaway run of websec-waf-tuning: curl on client, modsec_audit.log on waf"
tables:
  "requests at level 2":
    columns: [request, field, rules that scored, score, status]
    rows: []
simulate:
  - caption: "Before Task 2: on /checkout, four CRITICAL rules score the note. 20 points, refused."
    tables: {"requests at level 2": {set: [["POST /checkout", ARGS:note, 932236 942350 942210 942480, "20", "403"]]}}
    mark: {"requests at level 2": {"POST /checkout": bad}}
  - caption: "After Task 2: exclusion 1001 matches /checkout in phase 1 and takes note away from those rules. Nothing scores; the order reaches the shop."
    tables: {"requests at level 2": {set: [["POST /checkout", ARGS:note, none, "0", "200"]]}}
    mark: {"requests at level 2": {"POST /checkout": ok}}
  - caption: "The same words as the user field on /login. No exclusion matches /login, so the same four rules score them: 20, refused."
    tables: {"requests at level 2": {set: [["POST /login (note text)", ARGS:user, 932236 942350 942210 942480, "20", "403"]]}}
    mark: {"requests at level 2": {"POST /login (note text)": bad}}
  - caption: "The security review's login injection, ' OR 1=1--, still meets five rules, 942440 not among them: 25, refused."
    tables: {"requests at level 2": {set: [["POST /login (injection)", ARGS:user, 942100 942130 942180 942330 +1, "25", "403"]]}}
    mark: {"requests at level 2": {"POST /login (injection)": bad}}
```

**Predict.** The login injection, `' OR 1=1--`, contains `--`, and you are about to stop rule `942440`
looking at `--` in four fields. Will the login attack still be blocked?

**Task 2.** Write the exclusions in `/etc/nginx/shop-exclusions.conf`, one `SecRule` per path with one
`ctl:ruleRemoveTargetById` per rule and argument from the count, include the file after `crs-setup.conf`
and before the rules, and replay the day until nothing is blocked.

```bash on:waf
cat > /etc/nginx/shop-exclusions.conf <<'CONF'
# The shop's CRS rule exclusions: each removes ONE argument from ONE rule on ONE path.
SecRule REQUEST_FILENAME "@streq /checkout" \
    "id:1001,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942350;ARGS:note,\
    ctl:ruleRemoveTargetById=942480;ARGS:note,\
    ctl:ruleRemoveTargetById=942210;ARGS:note,\
    ctl:ruleRemoveTargetById=932236;ARGS:note,\
    ctl:ruleRemoveTargetById=942200;ARGS:note,\
    ctl:ruleRemoveTargetById=942440;ARGS:note,\
    ctl:ruleRemoveTargetById=942200;ARGS:address,\
    ctl:ruleRemoveTargetById=942440;ARGS:address"
SecRule REQUEST_FILENAME "@streq /review" \
    "id:1002,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942440;ARGS:text,\
    ctl:ruleRemoveTargetById=942390;ARGS:text,\
    ctl:ruleRemoveTargetById=942200;ARGS:text,\
    ctl:ruleRemoveTargetById=942131;ARGS:text,\
    ctl:ruleRemoveTargetById=941320;ARGS:text,\
    ctl:ruleRemoveTargetById=932240;ARGS:text"
SecRule REQUEST_FILENAME "@streq /search" \
    "id:1003,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942440;ARGS:q,\
    ctl:ruleRemoveTargetById=942390;ARGS:q"
SecRule REQUEST_FILENAME "@streq /stock" \
    "id:1004,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=931130;ARGS:url"
CONF
sed -i 's|^include crs-setup.conf$|include crs-setup.conf\ninclude /etc/nginx/shop-exclusions.conf|' /etc/nginx/modsecurity_includes.conf
nginx -t && systemctl reload nginx.service
```

`nginx -t` now counts 853 rules: CRS's 849 and your four. Replay the day, and the attacks:

```bash on:client
shop-replay | tail -1
```

```text
500 requests: 500 passed, 0 blocked (403), 0 failed
```

Then run **Test your defense: the review's attacks, through waf** in **Tests**.

**What happened.** Zero false positives, and the eight scored attacks still get `403`: the login injection
is in the `user` field, the union in `q` is caught by rules you didn't exclude there (`942100` and
others), the cross-site scripting (XSS) review payload by `941100` and its family, which still test
`text`.

Each exclusion gave up exactly what the count showed and nothing else. The check for this task
also reads the file: any `SecRuleRemoveById` or `ctl:ruleRemoveById`, or an exclusion not tied to a
path, fails it.

```quiz
question: "Why are the exclusions in phase 1 and in a file included before CRS's rules?"
choices:
  - text: "Because ModSecurity reads files in alphabetical order"
    why: "It reads them in the order of the include lines; the position in modsecurity_includes.conf is what matters."
  - text: "So they change the rules for this transaction before those rules run in phase 2"
    correct: true
    why: "A runtime exclusion acts on the rules that run after it. CRS's documentation places runtime exclusions before the CRS include for that reason."
  - text: "Because phase 1 is the only phase where ctl works"
    why: "ctl works in any phase, but it only affects rules that haven't run yet."
```

## Part 3 — A virtual patch for the ping page

`cmd-semicolon`, `host=warehouse; id`, has never been scored, at level 1 or level 2: no generic rule can
flag every short word after a semicolon. The shop's ping page passes `host` to a shell, and the fix in the
code is days away.

```show
title: The patch stops the one attack nothing scored
text: Run the attack replay after Task 3, and watch the link into shop - nothing crosses it.
live:
  link: shop:eth1
  filter: HTTP
  match: "GET|POST"
```

**Predict.** The patch blocks `;`, `&`, `|`, `` ` `` and `$` in `host` on `/ping`. Will the normal
status check, `host=warehouse.pyite.lab`, still pass?

**Task 3.** Write the virtual patch in `/etc/nginx/shop-patches.conf` and include it after the
exclusions.

```bash on:waf
cat > /etc/nginx/shop-patches.conf <<'CONF'
# The shop's virtual patches: one known flaw each, removed when the code is fixed.
SecRule REQUEST_FILENAME "@streq /ping" \
    "id:1101,phase:2,deny,status:403,log,msg:'virtual patch: shell characters in host on /ping',chain"
    SecRule ARGS:host "@rx [;&|`$]" "t:none"
CONF
sed -i 's|^include /etc/nginx/shop-exclusions.conf$|include /etc/nginx/shop-exclusions.conf\ninclude /etc/nginx/shop-patches.conf|' \
    /etc/nginx/modsecurity_includes.conf
nginx -t && systemctl reload nginx.service
```

Run **Test your defense: the review's attacks, through waf** in **Tests** again. Its `cmd-semicolon` line now reads:

```text
403 cmd-semicolon  GET /ping?host=warehouse%3B+id
```

```bash on:waf
grep -m1 'id "1101"' /var/log/nginx/shop-error.log | cut -c1-240
```

**What happened.** Rule `1101` matched both halves, the path `/ping` and a `;` in `host`, and denied the
request on its own, with no score. Normal checks, `host=warehouse.pyite.lab`, still pass: the patch knows
what this one field may hold, a positive rule inside a negative rule set. It also has an end date: the
day the code runs `ping` with an argument list instead of a shell, rule `1101` should go, or it becomes
one more rule nobody remembers.

```show
title: "What happened: rule 1101 on the ping page"
text: Step through the attack and a normal status check after Task 3.
simulate:
  - caption: "attacker sends cmd-semicolon, GET /ping?host=warehouse; id, through r1 and fw1 to waf."
    send: [{path: [attacker, r1, fw1, waf], label: "GET /ping", color: "#c92a2a"}]
  - caption: "Rule 1101 checks both halves: the path is /ping, and host holds a ;. It denies the request by itself, with no score."
    ports: {waf:eth1: {text: 1101 deny, tone: bad}}
  - caption: waf answers 403 and logs rule 1101 in its error log. Nothing crosses into shop.
    send: [{path: [waf, fw1, r1, attacker], label: "403", color: "#e8590c"}]
  - caption: client's status check, host=warehouse.pyite.lab, has no shell characters in host, so rule 1101 doesn't match and the request goes on to shop.
    send:
      - {path: [client, r1, fw1, waf], label: "GET /ping", color: "#1c7ed6"}
      - {path: [waf, fw1, shop], label: "GET /ping", color: "#1c7ed6", at: 2.2}
    ports: {waf:eth1: null}
```

```quiz
question: "Why does rule 1101 use deny instead of adding to the anomaly score like CRS's rules?"
choices:
  - text: "Because a custom rule can't add to CRS's score"
    why: "A local rule can add to `tx.inbound_anomaly_score_pl1` like CRS does; that is a choice, not a limit."
  - text: "Because the flaw is known and certain: on this field, the character is never legitimate"
    correct: true
    why: "Scoring is for doubtful signs that need company. A virtual patch encodes a fact about one field, so it can decide alone."
  - text: "Because deny is faster than the anomaly score"
    why: "Both are evaluated in phase 2; the difference is whether one match decides, not speed."
```

## Security lens

- Every exclusion is a hole of known size. Keep the file under review: who added each line, which
  finding it answers, and whether the field still exists. `grep -c ruleRemoveTargetById
  /etc/nginx/shop-exclusions.conf` on `waf` is the size of the debt.
- An attacker who knows `/review`'s `text` skips six rules will put the payload there. Output encoding
  in the shop's code is still the defense against cross-site scripting in reviews.
- The corpus is only as good as the day it records. Re-run it after every CRS update and every new page;
  a new field gets no exclusion until the count shows it needs one.
- The virtual patch names one field on one path. The same flaw on a second page is unpatched: fix the
  code, then remove rule `1101`.

## Summary

- You raised the blocking paranoia level to 2 and measured the price on a recorded day: 87 of 500 normal requests blocked, against 7 at level 1.
- A recorded day is a fixed yardstick. Replay it before and after every change to the rules, the pages or the level.
- Counting matches per path, rule and argument gives one line per kind of false positive, which is exactly the shape an exclusion has.
- Your exclusions brought the day to 500 passed, and the attacks the rules score were still refused.
- A runtime exclusion must be loaded before the rules it changes, because a rule that has already run can't be changed.
- A virtual patch covers what no generic rule can: it knows what one field on one page may hold, so it can deny without a score.
- Every exclusion and every patch is a debt. Review the file, and remove the patch when the code is fixed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Blocking paranoia level | The level whose rules count toward the score that blocks | Concepts for this lab |
| Detection level | A higher level whose extra rules run and log without counting, for trying a level on a live site | Concepts for this lab |
| Corpus | The recorded day of 500 normal requests used to measure false positives | Scenario |
| Runtime exclusion | A rule of your own that changes CRS's rules for the transactions it matches | Concepts for this lab |
| Chain | Two or more rules that match only if all of them do | Concepts for this lab |
| Virtual patch | A rule for one known flaw, kept until the code is fixed | Concepts for this lab |
| Positive rule | A rule based on what a field may hold, rather than on what an attack looks like | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check websec-waf-tuning
```

## Further consideration

1. The review field now skips six rules at level 2. At what number of exclusions on one field would you
   rather keep that page at level 1, and how would you run two levels on one site?
2. The recorded day was 500 requests, generated to look like customers. What would you need to record a
   real day safely, given what an audit log holds?

## Reference

- [CRS documentation: Paranoia levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/): levels as supersets, `tx.blocking_paranoia_level` (Concepts, Part 1)
- [CRS 4.25.2 `crs-setup.conf.example`](https://raw.githubusercontent.com/coreruleset/coreruleset/v4.25.2/crs-setup.conf.example): rule 900000 (Part 1)
- [CRS documentation: False positives and tuning](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/): runtime exclusions before the CRS include, `ctl:ruleRemoveTargetById` (Part 2)
- [CRS documentation: Rule ids](https://coreruleset.org/docs/3-about-rules/ruleid/): ids for local rules and for CRS (Concepts)
- [CRS rules folder](https://github.com/coreruleset/coreruleset/tree/main/rules): the messages and levels of rules 931130, 932236, 932240, 941320, 942131, 942200, 942210, 942350, 942390, 942440, 942480 (Part 1)
- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)): `ctl`, `chain`, `deny`, `REQUEST_FILENAME`, `@streq`, `@rx` (Concepts, Part 3)
- [jq manual](https://jqlang.org/manual/): `select`, `as`, string interpolation, `capture` (Part 1)
- [CRS documentation: Paranoia levels](https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/), "Choosing an Appropriate Paranoia Level" and "Moving to a Higher Paranoia Level" (Concepts)
- OWASP wiki (archive), ["OWASP ModSec CRS Paranoia Mode"](https://wiki.owasp.org/index.php/OWASP_ModSec_CRS_Paranoia_Mode): why the levels were added (Concepts)
- [CRS documentation: False positives and tuning](https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/), "Directly Modifying CRS Rules", the cost of runtime exclusions, and their placement (Concepts)
- [OWASP Virtual Patching Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Virtual_Patching_Cheat_Sheet.html): positive and negative patches, and what a patch does not do (Concepts)
