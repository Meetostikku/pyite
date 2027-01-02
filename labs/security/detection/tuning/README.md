# Tuning: false positives and alert floods

## Introduction

**Recap.** The detection series began in `security-detection-mirroring`, with where intrusion
detection came from, and `security-detection-rules` wrote two rules. One of them now fires all day
for a harmless health check.

**The problem.** Every rule trades two errors: alerts for things that didn't matter (false
positives) and silence for things that did (false negatives). An analyst who sees thousands of
identical alerts learns to ignore the rule, and then the real one is ignored too.

**Where it came from.** Stefan Axelsson, then at Ericsson Mobile Data Design, made the base-rate
argument for intrusion detection in 2000. He showed that for a reasonable set of assumptions the
false alarm rate, not the detection rate, is the limiting factor. To make most alarms real, the
false alarm rate has to be very low, perhaps unattainably so in some cases
([Axelsson, 2000](https://doi.org/10.1145/357830.357849)). A fold in Concepts works the numbers.

**Where this lab fits.** The third of five labs in the detection series. You suppress the
known-good source, then limit a crawler's flood to one alert. `security-detection-central-logging`,
next, sends the alerts off the sensor.

## Before you start

- "Writing Suricata rules", the lab before this one: the admin page rule and the scan rule, their
  signature IDs, and how to reload the rules. This lab changes neither rule.
- Suricata's event log, from the first lab of this series. The counting commands here read it.

## Scenario

The admin page rule works, and it fires every 5 seconds, all day, for pc1's health check. Within a
week nobody reads alert 1000001 any more, which is exactly when pc2 will request `/admin/users`. In
this lab you remove the noise without blinding the rule: first the known-good source, then the
flood a single crawler makes.

| Node | Role | Address |
|---|---|---|
| `pc1` | monitoring server, checks `/admin/health` every 5 seconds | `192.168.10.10` |
| `pc2` | staff laptop, compromised | `192.168.10.20` |
| `ids` | Suricata with the two local rules | management `192.168.30.20` |
| `srv1` | web server | `192.168.20.10` |

## Concepts for this lab

### True and false, positive and negative

| | The rule alerted | The rule stayed quiet |
|---|---|---|
| **something bad happened** | true positive | false negative (missed) |
| **nothing bad happened** | false positive (noise) | true negative |

Every rule trades the two errors. Tighten it and you miss things; loosen it and you drown. Noise is
not harmless: an analyst who sees 17,000 identical alerts a day learns to ignore the rule, and then
the true positive is ignored too. That's **alert fatigue**: a breach can be detected and still go unnoticed.

<details class="deeper"><summary>Going deeper: why rare attacks make noisy alerts (the base rate)</summary>

A rule that looks accurate can still produce mostly false alarms when the thing it hunts is rare.
Work it through with round numbers. Suppose the sensor sees 1,000,000 web requests a day, 10 of them
real attacks. A rule catches 99% of attacks and wrongly fires on 1% of normal requests:

| | Count |
|---|---|
| true positives | 99% of 10 ≈ 10 |
| false positives | 1% of 999,990 ≈ 10,000 |
| share of alerts that are real | 10 / 10,010 ≈ 0.1% |

So 999 of every 1,000 alerts are noise, even though the rule is "99% accurate". This is the
**base-rate fallacy**, and it's why the most useful measure for an alert is its *precision* (the
share of alerts that are real), not its detection rate. Rules about things that should never happen
on your network, like those in `security-detection-rules`, have high precision precisely because
the normal rate is zero.

For a reasonable set of assumptions, the false alarm rate, not the detection rate, is the limiting
factor for an intrusion detection system ([Axelsson, 2000](https://doi.org/10.1145/357830.357849)).
Tuning, the subject of this lab, is the practical answer: you can't change how rare attacks are, but
you can remove whole classes of known false alarms.
</details>

### Four ways to quiet a rule, and which to pick

| Way | Effect | Use when |
|---|---|---|
| delete or disable the rule | nothing ever alerts | the rule is wrong for this network |
| edit the rule (`!192.168.10.10` in the header) | changes the rule for everyone | rarely: you lose the record of why, and updates overwrite it |
| `suppress` in threshold.config | that rule, for that source or destination, never alerts; the rule stays as written | one known-good host or service |
| `threshold ... type limit` in threshold.config | at most N alerts per period per source or destination | a real event that repeats: one alert is enough |

Suricata reads threshold.config at start and on every rule reload. Its entries name the rule by
generator and signature ID (`gen_id 1, sig_id 1000001`), and keep the tuning next to, not inside, the
rule.

```mermaid
flowchart TD
  M[rule 1000001 matches] --> S{suppress for this source?}
  S -- yes: pc1 --> Q[no alert; flow and http events still written]
  S -- no --> L{limit: alert already sent for this source in the last 60 s?}
  L -- yes --> Q
  L -- no --> A[alert]
```

<details class="deeper"><summary>Going deeper: every thresholding option, and how they combine</summary>

Suricata has more controls than the two this lab uses:

| Keyword | Where | Effect |
|---|---|---|
| `threshold: type threshold` | rule or threshold.config | a minimum: alert only on the Nth match in the period |
| `threshold: type limit` | rule or threshold.config | alert on at most N matches per period |
| `threshold: type both` | rule or threshold.config | alert once per period, and only after N matches |
| `detection_filter` | rule | alert on every match *after* the first N in the period |
| `suppress` | threshold.config | never alert for this rule and this source, destination or either |
| `rate_filter` | threshold.config | after N matches, change the rule's action (for example from `alert` to `drop` inline) for a time |

Thresholds are tracked `by_src`, `by_dst`, `by_both` (the address pair), `by_rule` or `by_flow`;
suppressions `by_src`, `by_dst` or `by_either`. The counters live in a hash table whose size comes
from the configuration, and per-host tracking uses Suricata's host table.

Order matters: an entry in threshold.config aimed at a specific rule "will override the signature
setting" written inside that rule, and suppressions apply even to rules with their own thresholds
(Suricata's global thresholds documentation). A suppressed rule still runs its other actions, such
as setting a flowbit. Keep the file under version control with a comment per entry saying who asked
for it and why, so tuning can be reviewed and undone like any other change.
</details>

## Part 1 — Suppress the known-good source

In this Part you silence the alert for the one host whose admin requests are expected. Step through the same rule meeting both hosts:

```show
title: Suppressing one source
text: "The match still happens; only the alert is suppressed, and only for pc1. Watch the real copies of pc1's health checks, every 5 seconds, and pc2's request when you run its test."
live: {link: "ids:eth1", filter: "HTTP", match: "GET", label: "copy", color: "#7048e8"}
simulate:
  - caption: pc1's health check matches rule 1000001. A suppress entry for 192.168.10.10 drops the alert. The http event is still written.
    send:
      - {path: [pc1, sw1, r1, srv1], label: "GET /admin/health", color: "#e8590c"}
      - {from: sw1, to: ids, label: "copy: suppressed", color: "#868e96", at: 0.7}
  - caption: pc2's request matches the same rule. The suppress entry names another address, so it alerts.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "GET /admin/users", color: "#c92a2a"}
      - {from: sw1, to: ids, label: "copy: alert 1000001", color: "#7048e8", at: 0.7}
```

First, find the noise. Counting alerts by rule and source is the first thing to do with any new
rule:

```bash on:ids
jq -r 'select(.event_type=="alert") | "\(.alert.signature_id) \(.src_ip)"' /var/log/suricata/eve.json | sort | uniq -c | sort -rn
```

```vendors
junos:
  cmd: show security idp attack table
  doc: https://networkingdocs.hpe.com/documentation/software/junos-es/junos-es93/junos-es-swcmdref/show-security-idp-attack-table.html
```

```text
     12 1000001 192.168.10.20
      6 1000001 192.168.10.10
      4 1000002 192.168.10.20
```

(Your counts depend on how long the lab has run and which tests you've used; pc1's line grows by 12
a minute.)

**Predict.** After suppressing 1000001 for pc1, will Suricata still write http events for pc1's
health checks?

**Task 1.** Suppress rule 1000001 for pc1 only, and reload:

```bash on:ids
cat > /etc/suricata/threshold.config <<'CONF'
suppress gen_id 1, sig_id 1000001, track by_src, ip 192.168.10.10
CONF
kill -USR2 $(cat /var/run/suricata.pid)
```

Count pc1's events for 16 seconds:

```bash on:ids
c() { jq -c "select(.src_ip==\"192.168.10.10\" and .event_type==\"$1\")" /var/log/suricata/eve.json | wc -l; }
h1=$(c http); a1=$(c alert); sleep 16; h2=$(c http); a2=$(c alert)
echo "new_http=$((h2-h1)) new_alerts=$((a2-a1))"
```

```text
new_http=3 new_alerts=0
```

### What happened

Three health checks in 16 seconds, three http events, no alerts. pc1 checks every 5 seconds, so a
16-second window holds 3 or 4 of them (three test runs gave 3, 4 and 3). `new_alerts` is 0 every
time.

The answer to the Predict: yes, suppression stops only the alert. The record of pc1's requests is
still there if anyone ever needs it. And the rule is unchanged for every other source, so pc2's next
request alerts as before.

A suppress entry is a decision that pc1 is trusted to do this. Write down why next to it, and review
it: if pc1 is ever compromised, its requests to `/admin` will now be silent.

```quiz
question: "Why suppress rule 1000001 for pc1 rather than add !192.168.10.10 to the rule's header?"
choices:
  - text: "The rule stays as written for everyone; the exception lives in one reviewed place, threshold.config"
    correct: true
    why: "Tuning kept apart from the rule survives rule updates and is easy to audit."
  - text: "Editing the header would stop Suricata from logging pc1's http events"
    why: "Protocol logging doesn't depend on rules; either way pc1's http events are written."
  - text: "Suricata can't negate an address in a rule header"
    why: "It can: !192.168.10.10 is valid; it's just the worse place for an exception."
```

## Part 2 — One alert per crawler

### The problem

A crawler or a vulnerability scanner requests dozens of admin pages in a second. Ten alerts that say
the same thing (pc2 is in srv1's admin area) are nine too many. A **limit** keeps the first one and
drops the rest for a while, per source.

```show
title: Limit 1 per 60 seconds, by source
text: "Ten requests, one alert. Run Test your defense: pc2 crawls srv1's admin pages to watch the real requests reach the sensor port."
live: {link: "ids:eth1", filter: "HTTP", match: "GET", label: "copy", color: "#7048e8"}
simulate:
  - caption: pc2 requests /admin/users. First match for this source in 60 seconds, so it alerts.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "GET /admin/users", color: "#c92a2a"}
      - {from: sw1, to: ids, label: "copy: alert", color: "#7048e8", at: 0.7}
  - caption: Nine more admin pages within the second. They match, the limit has been reached, so no alerts.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "GET /admin/groups", color: "#c92a2a"}
      - {path: [pc2, sw1, r1, srv1], label: "GET /admin/logs", color: "#c92a2a", at: 0.3}
      - {from: sw1, to: ids, label: "copy: limited", color: "#868e96", at: 0.9}
```

```show
title: Ten requests, before and after the limit
text: "Step through two real crawls by pc2 of srv1's admin pages, one before Task 2's limit and one after: each column is a page, in the order requested."
simplifies: "The last three pages share a column. The times are eve.json's, to the millisecond (UTC); both crawls took under 30 ms. The scan rule's alert, 1000002, is in the captions."
scene:
  type: lanes
  from: "security-detection-tuning, throwaway run: eve.json alerts for 192.168.10.20, two crawls"
  lanes: [{before: "before Task 2"}, {after: "after Task 2"}]
  slots: [{users: /admin/users}, {groups: groups}, {logs: logs}, {config: config}, {backup: backup}, {audit: audit}, {keys: keys}, {rest: "roles, tokens, export"}]
simulate:
  - caption: "Before the limit, from 12:37:24.924 to .951: every one of the ten requests matched rule 1000001, and every match became an alert. Ten alerts that all say the same thing."
    mark: {before.users: {text: alert, tone: bad}, before.groups: {text: alert, tone: bad}, before.logs: {text: alert, tone: bad}, before.config: {text: alert, tone: bad}, before.backup: {text: alert, tone: bad}, before.audit: {text: alert, tone: bad}, before.keys: {text: alert, tone: bad}, before.rest: {text: "3 alerts", tone: bad}}
  - caption: "In the same crawl the scan rule fired once, at .945, between keys and roles: ten connections in a second are ten SYNs from one source. That alert is a true positive."
    mark: {before.rest: {text: "3 alerts + scan rule", tone: bad}}
  - caption: "After Task 2's threshold line (limit, by_src, count 1, seconds 60), a crawl at 12:38:44.410: /admin/users matched first and alerted."
    pins: {now: users}
    mark: {after.users: {text: "alert (first)", tone: warn}}
  - caption: "The nine other pages still matched, and eve.json still has an http event for each, from .414 to .438. The limit turned the alerts off, not the matching."
    pins: {now: rest}
    mark: {after.groups: {text: limited, tone: muted}, after.logs: {text: limited, tone: muted}, after.config: {text: limited, tone: muted}, after.backup: {text: limited, tone: muted}, after.audit: {text: limited, tone: muted}, after.keys: {text: limited, tone: muted}, after.rest: {text: "limited + scan rule", tone: muted}}
  - caption: "The scan rule fired again, at .431: the limit is for rule 1000001 only. Result: one alert per crawler per minute for the admin pages, and the full page list is still in the http events."
    pins: {now: null}
```

**Predict.** Run **Test your defense: pc2 crawls srv1's admin pages** before Task 2. How many 1000001 alerts from pc2
appear? Does any other rule fire?

**Task 2.** Limit rule 1000001 to one alert per source per minute:

```bash on:ids
cat >> /etc/suricata/threshold.config <<'CONF'
threshold gen_id 1, sig_id 1000001, type limit, track by_src, count 1, seconds 60
CONF
kill -USR2 $(cat /var/run/suricata.pid)
sleep 2; grep threshold /var/log/suricata/suricata.log | tail -1
```

```text
[467 - Suricata-Main] 2026-12-07 16:37:51 Info: threshold-config: Threshold config parsed: 2 rule(s) found
```

Run the crawl again and count pc2's alerts from the last 15 seconds:

```bash on:ids
jq -r 'select(.event_type=="alert" and .alert.signature_id==1000001 and .src_ip=="192.168.10.20") | .timestamp[0:19] + "Z" | fromdateiso8601 | select(now - . < 15)' /var/log/suricata/eve.json | wc -l
```

Before Task 2 and after it:

```text
10
1
```

### What happened

Before: ten requests, ten alerts. After: one. The other nine still matched. The limit stopped the
alerts, not the http events, so the full list of pages pc2 asked for is in eve.json.

The second half of the Predict: yes, another rule fired. The scan rule, 1000002, alerted during the
crawl, because ten connections in a second are ten synchronize (SYN) packets from one source. The
crawler *is* a kind of scan, and that alert is a true positive.

The cost of a limit: within its minute, a second, different attack on the admin pages from the
same source is silent. Pick the period to match how fast someone will look at the first alert.

```quiz
question: "With limit 1 per 60 seconds by source, pc2 requests ten admin pages, then pc1's suppression is removed. What alerts?"
choices:
  - text: "One alert for pc2; pc1's health checks alert again, at most one a minute"
    correct: true
    why: "The limit counts per source, so pc1 gets its own budget of one alert per minute."
  - text: "One alert for pc2 and none for pc1, ever"
    why: "Without the suppress entry, pc1's matches alert again, within the limit."
  - text: "One alert in total, shared by both sources"
    why: "track by_src keeps a separate count for each source address."
```

## Summary

- A rule makes two kinds of error: it alerts when nothing bad happened, or it stays quiet when
  something did. Quieting one kind risks the other.
- Noise does harm. People stop reading an alert that fires all day, and then miss the real one.
- When attacks are rare, even an accurate rule gives mostly false alarms. Judge a rule by the share
  of its alerts that are real.
- Count alerts by rule and source before you tune anything.
- Suppression silences one rule for one address and leaves the rule as written. You silenced pc1, and
  pc2's requests still alert.
- A limit keeps the first alert and drops the repeats for a while, per source. You turned ten alerts
  into one.
- Neither stops the matching or the event records. Both leave a blind spot, so write down why and
  review it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| True positive, false positive | an alert about something bad; an alert about something harmless | True and false, positive and negative |
| False negative | something bad that raised no alert | True and false, positive and negative |
| Alert fatigue | learning to ignore a rule because it fires too often | True and false, positive and negative |
| Base-rate fallacy | expecting an accurate rule to give mostly real alerts although the attack is rare | Why rare attacks make noisy alerts (fold) |
| Precision | the share of a rule's alerts that are real | Why rare attacks make noisy alerts (fold) |
| Suppress | an entry that silences one rule for one source or destination | Four ways to quiet a rule, and which to pick |
| Limit | at most a set number of alerts per period, per source or destination | Four ways to quiet a rule, and which to pick |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-detection-tuning
```

## Security lens

- Every suppression is a blind spot an attacker would like to know about. Keep them few, specific
  (one rule, one address) and reviewed.
- Measure before and after tuning: alerts per rule per day, and how many led to action. A rule that
  never leads to action is a candidate for removal or rewriting.
- Tuning by limit keeps the evidence (http and flow events); tuning by deleting the rule doesn't.

## Further consideration

1. The monitoring server moves to a new address next month. What breaks, and what would you do so
   it doesn't happen silently?
2. Would you rather suppress by source or by destination for a backup server that connects to every
   host's admin port each night? Why?
3. Your team looks at new alerts twice a day. What `seconds` value would you give the limit on rule
   1000001, and what could an attacker do inside that window?

## Reference

- [Suricata user guide: global thresholds](https://docs.suricata.io/en/latest/configuration/global-thresholds.html): `suppress`, `threshold`, `type limit` in threshold.config (Parts 1–2); `rate_filter`, `suppress` tracking, override order, tracking tables (fold)
- [Suricata user guide: thresholding keywords](https://docs.suricata.io/en/latest/rules/thresholding.html): `threshold` in a rule (Concepts); `type both`, `detection_filter`, track options (fold)
- Stefan Axelsson, "The base-rate fallacy and the difficulty of intrusion detection", Association for Computing Machinery Transactions on Information and System Security 3(3), August 2000, pp. 186–205 ([DOI link](https://doi.org/10.1145/357830.357849)): the false alarm rate as the limiting factor (fold, Introduction)
- [jq manual](https://jqlang.org/manual/): `select`, `fromdateiso8601` (Parts 1–2)
