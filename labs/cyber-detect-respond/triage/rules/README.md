# Rules that raise alerts

## Introduction

**The problem.** Following one attacker through three log sources by hand takes an analyst a lab's worth of queries. Nobody can do that for every address on the internet, every hour. A **detection rule** writes the search down once, as a stored question the log store asks on a schedule, and raises an alert whenever the answer crosses a threshold. The analyst then starts from the alert instead of from the raw lines.

**Where it came from.** `soc-primer` tells of the 1986 watch at Lawrence Berkeley Laboratory, where alarms paged an operator when a stolen account name appeared: rules raising alarms. The rules in this lab use a format from monitoring, not from security. Prometheus is a monitoring system first built at SoundCloud in 2012, which joined the Cloud Native Computing Foundation in 2016 as its second hosted project, after Kubernetes ([Prometheus: Overview](https://prometheus.io/docs/introduction/overview/)). Loki's ruler uses the same file format as Prometheus's alerting rules and sends its alerts to Prometheus's Alertmanager, and Concepts explains why the rule and the queue are two programs.

**Where this lab fits.** This is the fourth of five labs in the `soc-triage` series of the Detect and respond module. It turns the by-hand search of `soc-triage-timeline` into rules, the threshold and the correlation that `soc-reading-correlation` described, and `soc-triage-queue` works the alerts they raise.

## Before you start

- `soc-triage-timeline` is solved: you followed 203.0.113.66 through three sources by hand and wrote case SOC-1. This lab starts there.
- `soc-reading-correlation`, the parts on rules and on joins: a LogQL metric query, a threshold, and `and on (src_ip)`.
- Basics assumed: editing a configuration file in which indentation matters, and that a program can reread its configuration without a restart.

## Scenario

Finding SOC-1 took you a lab's worth of queries. The security operations center (SOC) can't do that for every address on the internet, every hour. So now you write down what you looked for, as rules Loki checks on its own, and let it raise an alert when they match.

One rule is already in place: `FirewallPortScan`, more than 10 different closed ports from one address in 5 minutes. You'll add two: a **threshold** on failed Secure Shell (SSH) logins, and a **correlation** that fires only when the intrusion detection system (IDS) and the server agree about the same address. The second goes to the on-call analyst; the rest wait in the queue.

| Node | Role | Address |
|---|---|---|
| mallory | attacker | 203.0.113.66 |
| scan1 | research scanner, every 2 minutes | 203.0.113.50 |
| fw1 | firewall | 203.0.113.1, 192.168.20.1, 192.168.40.1 |
| srv1 | web server | 192.168.20.10 |
| ids | Suricata | 192.168.40.20 |
| mon1 | monitoring server, every 15 seconds | 192.168.40.30 |
| siem | Loki and its ruler, Alertmanager, Grafana | 192.168.40.10 |

## Concepts for this lab

**Loki's ruler.** Part of Loki that runs stored LogQL queries on a schedule. Its rules use the same file format as Prometheus's alerting rules: a list of `groups`, each with a name, an `interval` (how often to evaluate) and `rules`. Each alerting rule has:

| Field | Meaning |
|---|---|
| `alert` | the alert's name, which becomes the label `alertname` |
| `expr` | a LogQL metric query; every series it returns is one firing alert |
| `for` | optional: how long the expression must keep returning a series before the alert fires (left out here: fire at once) |
| `labels` | labels added to the alert, such as `severity` |
| `annotations` | text for people, which can use `{{ $labels.src_ip }}` and `{{ $value }}` |

In this lab Loki reads rules from files under `/etc/loki/rules/fake/` (`fake` is the name of the one tenant, a separate customer's space in Loki, when Loki runs without logins). It looks for changed files every 10 seconds and evaluates the group every 10 seconds. When a rule fires, the ruler sends the alert to **Alertmanager** at `127.0.0.1:9093`, and keeps sending it while the rule still fires. When the expression stops returning that series, the alert **resolves**.

**Why the rule and the queue are two programs.** The format comes from Prometheus, a widely used monitoring system (Introduction). Prometheus splits alerting in two: rules in the server decide what is wrong and send alerts, and the Alertmanager manages them, with silencing, inhibition, aggregation and notifications ([Prometheus: Alerting overview](https://prometheus.io/docs/alerting/latest/overview/)). Loki's ruler reuses both halves. What the split buys you is one queue for many rule engines: the same Alertmanager could take alerts from Loki's log rules and from Prometheus's metric rules, and silence or route them all the same way.

The table's optional field for changes when an alert fires. With it, a matching series first becomes **pending**, and fires only if it is still there at every evaluation for that long; without it, the alert fires on the first evaluation ([Prometheus: Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)). That trades speed for steadiness: a condition that flickers for one evaluation never fires. This lab leaves it out, so an alert fires on the first evaluation that matches.

**One alert per series.** `sum by (src_ip) (...)` returns one number per address. A threshold keeps only some of them. Each address left is its own alert, with its own `src_ip` label. That is why the rule names the label you group by: it decides what "one alert" means.

**Window and threshold.** `[5m]` and `> 5` together decide what the rule catches. A longer window or a lower threshold catches slower attacks, and more harmless noise. A shorter window or a higher threshold is quieter, and misses an attacker who paces himself. The `soc-primer` reading called the missed ones false negatives.

**Alertmanager's route.** Alertmanager decides where each alert goes with a tree of **routes**. The top route catches everything; child routes with `matchers` catch alerts whose labels match, and the first child that matches wins. Each route names a **receiver**: in a real SOC that's an email address, a chat channel or a pager. Here receivers have no address: they are named queues you see in the web page and in its application programming interface (API).

**Why group alerts.** The Alertmanager documentation gives the reason with an outage: a network partition cuts half of a service's instances off from their database, every instance raises its own alert, and hundreds arrive at once. One only wants a single page that still shows which instances were affected, so alerts are grouped, for example by cluster and alert name, into one notification ([Prometheus: Alertmanager, Grouping](https://prometheus.io/docs/alerting/latest/alertmanager/#grouping)).

A SOC has the same problem with a scan that trips a rule on every host. Grouping by alert name and the attacker's address, as this lab does, turns many alerts about one address into one notification.

## Part 1 — A threshold rule

Look at what the ruler does now:

```bash on:siem
wget -qO- http://127.0.0.1:9093/api/v2/alerts | jq -r '.[] | [.labels.alertname, .labels.src_ip, .labels.severity] | @tsv'
```

`/api/v2/alerts` is Alertmanager's list of current alerts, as JavaScript Object Notation (JSON). `jq` prints each alert's name, address and severity on one line, tab-separated (`@tsv`). Only `FirewallPortScan` for 203.0.113.50 appears: `scan1`'s survey tries 15 ports every two minutes, and 13 of them are closed. Read the rule in `/etc/loki/rules/fake/soc.yml`: `| json dest_port` takes the port out of each line, `sum by (src_ip, dest_port)` makes one series per address and port, and `count by (src_ip)` counts those series, which is the number of different ports. Running a scan twice doesn't double it.

Before writing a rule, try its expression by hand. `logcli instant-query` evaluates a metric query once, now:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet instant-query 'sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m]))'
```

`src_ip!=""` keeps only streams that have the label; `|= "Failed password"` keeps the failed logins; `count_over_time(... [5m])` counts them per stream over the last 5 minutes; `sum by (src_ip)` adds them per address. The answer is a JSON list, one entry per address, with its `metric` (the labels) and its `value` (time and count). Even with no attack, `192.168.40.30` is there: `mon1`'s check fails about every 18 seconds, about 16 times in 5 minutes.

```show
title: From count to alert
text: "Step through the threshold rule's count, the failed logins in the last 5 minutes per address, at moments of a measured run: two runs of the defense test, then the quiet after."
simplifies: "Times are UTC on Dec 21. The counts at 10:50:14 and 10:50:31 are srv1's Failed password lines counted by hand; the others are logcli instant queries. The ruler itself evaluates every 10 seconds; mon1's count wasn't measured before 10:52."
scene:
  type: lanes
  from: "soc-triage-rules, a run of the lab's solution (Dec 21): logcli, Alertmanager API"
  lanes: [{mal: "mallory (.66)"}, {mon: "mon1 (.40.30)"}, {alert: "alert for .66"}]
  slots: [{t1: "10:50:14"}, {t2: "10:50:31"}, {t3: "10:50:54"}, {t4: "10:52:34"}, {t5: "10:53:43"}, {t6: "10:55:43"}, {t7: "10:59:35"}]
  items:
    - {id: m1, lane: mal, at: t1, text: "1 failed", hidden: true}
    - {id: m2, lane: mal, at: t2, text: "6: over 5", hidden: true}
    - {id: a3, lane: alert, at: t3, text: "firing, soc-queue", hidden: true}
    - {id: m4, lane: mal, at: t4, text: "9", hidden: true}
    - {id: o4, lane: mon, at: t4, text: "9", hidden: true}
    - {id: m5, lane: mal, at: t5, text: "18: second run", hidden: true}
    - {id: o5, lane: mon, at: t5, text: "13", hidden: true}
    - {id: m6, lane: mal, at: t6, text: "9: first run gone", hidden: true}
    - {id: o6, lane: mon, at: t6, text: "16", hidden: true}
    - {id: m7, lane: mal, at: t7, text: "none", hidden: true}
    - {id: o7, lane: mon, at: t7, text: "16", hidden: true}
    - {id: a7, lane: alert, at: t7, text: "resolved", hidden: true}
simulate:
  - caption: "The defense test's first wrong guess for deploy: srv1 logs Failed password from 203.0.113.66, and the count for the address is 1. Below the threshold: no alert."
    pins: {now: t1}
    add: [m1]
  - caption: "Seventeen seconds later the sixth wrong guess: 6 failed logins in 5 minutes, more than 5. The rule's expression now returns a series for 203.0.113.66."
    pins: {now: t2}
    add: [m2]
    mark: {m2: warn}
  - caption: "At the next evaluation after Loki has the lines, the ruler sends SSHBruteForce for 203.0.113.66, severity warning, and Alertmanager routes it to soc-queue: starts at 10:50:54."
    pins: {now: t3}
    add: [a3]
    mark: {a3: bad}
  - caption: "Two minutes later the count is 9: the nine failures before the right guess. mon1's broken check has 9 too, and climbs about every 18 seconds: its own alert, a false positive."
    pins: {now: t4}
    add: [m4, o4]
    mark: {o4: muted}
  - caption: "A second run of the test adds nine more: 18 inside the window. The alert was already firing, so nothing new is sent; it stays one alert per address."
    pins: {now: t5}
    add: [m5, o5]
  - caption: "Five minutes after the first run its lines slide out of the window, and the count drops back to the second run's 9. mon1 levels off at 16: about one failure every 18 seconds."
    pins: {now: t6}
    add: [m6, o6]
  - caption: "Five minutes after the last guess no failure from 203.0.113.66 is left in the window. The series is gone, and the alert resolves; mon1's stays, because its check keeps failing."
    pins: {now: t7}
    add: [m7, o7, a7]
    mark: {a7: ok, o7: warn}
```

**Task 1.** On `siem`, add an alerting rule `SSHBruteForce` to `/etc/loki/rules/fake/soc.yml`, beside `FirewallPortScan`: more than 5 failed SSH logins from one address within 5 minutes, one alert per address, with the label `severity: warning`. The whole file:

```bash on:siem
cat > /etc/loki/rules/fake/soc.yml <<'YML'
groups:
  - name: soc
    interval: 10s
    rules:
      - alert: FirewallPortScan
        expr: count by (src_ip) (sum by (src_ip, dest_port) (count_over_time({job="firewall", src_ip!=""} |= "DROP-IN" | json dest_port [5m]))) > 10
        labels:
          severity: warning
        annotations:
          summary: "{{ $labels.src_ip }} hit more than 10 closed ports in 5 minutes"
      - alert: SSHBruteForce
        expr: sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m])) > 5
        labels:
          severity: warning
        annotations:
          summary: "{{ $value }} failed SSH logins on srv1 from {{ $labels.src_ip }} in 5 minutes"
YML
```

Wait 20 seconds for the ruler to load it, and check that it did:

```bash on:siem
wget -qO- http://127.0.0.1:3100/prometheus/api/v1/rules | jq -r '.data.groups[].rules[] | [.name, .health] | @tsv'
```

Each rule should say `ok`; a rule with an error shows it in `/var/log/loki.log`. Run **Test your defense: scan and SSH guesses from mallory** from **Tests**, then list the alerts again with the `wget ... /api/v2/alerts` command above.

**In the browser.** [Open Alertmanager](web:siem:9093): each alert is a row with its labels; **Info** shows its annotations.

**What happened.** Every 10 seconds the ruler ran the expression over the last 5 minutes. While `mallory` guessed, the count for 203.0.113.66 climbed past 5, the expression returned a series with that `src_ip`, and the ruler sent an alert with that label plus `alertname` and `severity`. `mon1`'s address has been over the threshold since the lab started, so it fired at the first evaluation.

That is a false positive you now own: the next lab deals with it. There is no `FirewallPortScan` for `mallory`: its scan hits 6 closed ports, under the 10 the rule asks for.

```quiz
question: "You change the rule's window from [5m] to [1m] and keep > 5. Does mallory's alert still fire?"
choices:
  - text: "Yes: mallory guesses about every 4 seconds, so more than 5 failures fall within one minute of the guessing"
    correct: true
    why: "Nine failures in under 40 seconds is well over 5 per minute. The change would matter for a slower attacker, who could stay under 5 a minute but not 5 in 5 minutes."
  - text: "No: a 1-minute window is too short for Loki to count"
    why: "count_over_time works with any range; 1m is fine."
  - text: "Only if the rule also has for: 1m"
    why: "for: delays firing until the condition has held that long; it doesn't change what is counted."
```

## Part 2 — A correlation, routed by severity

`SSHBruteForce` can't tell `mon1`'s broken password from an attacker: both fail logins. The IDS adds a second witness. Its rule fires on a burst of new SSH connections from one address, which `mon1`'s check, one connection every 15 seconds, never makes. An address that both trips the IDS and fails logins, within the same 5 minutes, is far more likely to be an attack.

`and on (src_ip)` joins two metric queries: it keeps each series on the left whose `src_ip` also appears on the right, and drops the rest. Try both halves alone first, then joined:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet instant-query 'sum by (src_ip) (count_over_time({job="suricata", src_ip!=""} [5m])) and on (src_ip) sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m]))'
```

Within 5 minutes of an attack, the answer has one entry, for 203.0.113.66; `mon1`'s address isn't on the left side, so it's dropped.

```show
title: Alerts on their way to the queue
text: "The ruler on siem sends each firing alert to Alertmanager over the loopback, so no lab link carries it; watch the syslog that feeds the rules arrive instead. Run the defense test with mallory's scan and SSH guesses."
live:
  link: siem:eth1
  filter: Syslog TCP
  label: syslog
  color: "#1c7ed6"
```

```show
title: Alertmanager's route tree, severity first
text: "Step through where each alert goes, as Task 2's alertmanager.yml routes it."
simplifies: "The route tree of Task 2's alertmanager.yml; the timers (group_wait, group_interval, repeat_interval) are in the table below the task."
scene:
  type: tree
  from: "soc-triage-rules, Task 2's alertmanager.yml and amtool config routes test"
  nodes:
    - {id: root, label: "every alert (top route)"}
    - {id: crit, parent: root, label: "if severity=critical"}
    - {id: oncall, parent: crit, label: "page on-call: soc-oncall"}
    - {id: dflt, parent: root, label: "everything else"}
    - {id: queue, parent: dflt, label: "the queue: soc-queue"}
simulate:
  - caption: "Every alert enters at the top route. Alerts with the same rule name and source address (alertname and src_ip) form one group: one notification, not one per evaluation."
    mark: {root: {text: "grouped: name + address", tone: info}}
  - caption: "IDSAlertAndSSHFailures carries severity critical. The child route's matcher matches, and the first child that matches wins: the alert goes to the receiver soc-oncall, which pages the on-call analyst."
    mark: {crit: {text: IDSAlertAndSSHFailures, tone: bad}, oncall: {text: paged, tone: bad}}
  - caption: "SSHBruteForce and FirewallPortScan carry severity warning. No child matches, so they stay with the top route's receiver, soc-queue."
    mark: {dflt: {text: "SSHBruteForce, PortScan", tone: warn}, queue: {text: worked in order, tone: warn}}
  - caption: "amtool config routes test with severity=critical prints soc-oncall: the tree checked without sending an alert."
    mark: {oncall: {text: "routes test: soc-oncall", tone: ok}}
```

**Task 2.** Add a third rule, `IDSAlertAndSSHFailures`, with that joined expression and the label `severity: critical`. Then route critical alerts in Alertmanager to a receiver `soc-oncall`, and everything else to `soc-queue`. On `siem`, add this rule to the end of `/etc/loki/rules/fake/soc.yml` (keep the two above it):

```yaml
      - alert: IDSAlertAndSSHFailures
        expr: |
          sum by (src_ip) (count_over_time({job="suricata", src_ip!=""} [5m]))
            and on (src_ip)
          sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m]))
        labels:
          severity: critical
        annotations:
          summary: "the IDS alerted on {{ $labels.src_ip }}, and srv1 logged failed logins from it"
```

Then write Alertmanager's configuration, check it, and tell Alertmanager to reload it:

```bash on:siem
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: soc-queue
  group_by: [alertname, src_ip]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
  routes:
    - matchers: ['severity="critical"']
      receiver: soc-oncall
receivers:
  - name: soc-queue
  - name: soc-oncall
YML
amtool check-config /etc/alertmanager/alertmanager.yml && pkill -HUP -x alertmanager
```

| Setting | Meaning |
|---|---|
| `receiver: soc-queue` | where an alert goes if no child route matches |
| `group_by: [alertname, src_ip]` | alerts with the same name and address form one group, one notification |
| `group_wait: 5s` | wait this long after a new group's first alert, so others can join it |
| `group_interval: 30s` | how often to send an update for a group that changed |
| `repeat_interval: 4h` | how often to resend a group that hasn't changed |
| `matchers: ['severity="critical"']` | this child route takes alerts whose `severity` is exactly `critical` |

`amtool check-config` reads the file and reports errors without changing anything; `pkill -HUP` sends Alertmanager the hang-up signal, which makes it reload. Ask `amtool` which receiver a critical alert would reach:

```bash on:siem
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml severity=critical
```

It prints `soc-oncall`. Run **Test your defense: scan and SSH guesses from mallory**, then the **siem: alerts in the queue** test, which lists every alert with `amtool alert query`.

**What happened.** The ruler now evaluates three rules. For `mallory`, both halves of the join returned 203.0.113.66, so the third rule fired with `severity="critical"`. Alertmanager walked its route tree: the child route's matcher took the critical alert to `soc-oncall`; the warning alerts matched no child and stayed with `soc-queue`.

You now have four alerts, one per address and rule: `FirewallPortScan` for `scan1`, `SSHBruteForce` for `mon1` and for `mallory`, and `IDSAlertAndSSHFailures` for `mallory`. Two of them are about the same attack.

```quiz
question: "The correlation fires for mallory, and SSHBruteForce fires for mallory too. Why keep both rules?"
choices:
  - text: "The threshold still catches an attacker the IDS doesn't see, such as one opening few connections; the correlation tells the on-call analyst which ones are surest"
    correct: true
    why: "Each rule covers a different failure. The duplicate costs a line in the queue, and the next lab shows how to handle it: one verdict, one alert noted as its duplicate."
  - text: "Alertmanager needs at least two rules per address"
    why: "Alertmanager handles any number of alerts; there is no such rule."
  - text: "The correlation can't fire unless SSHBruteForce fired first"
    why: "Each rule is evaluated on its own; the correlation counts failed logins itself, with no threshold on them."
```

## Summary

- Loki's ruler runs stored queries on a schedule. Every series an expression returns becomes one firing alert, and the alert resolves when the series is gone.
- The label you group by decides what one alert means. Here it is the source address, so each address gets its own.
- The window and the threshold decide together what a rule catches: wider or lower catches slower attacks and more harmless noise.
- You wrote a threshold rule on failed logins, and it fired for the attacker and also for the monitoring server's broken check.
- You wrote a correlation that fires only when the IDS and the server agree about the same address, and it left the monitoring server out.
- The ruler decides what is wrong, and Alertmanager decides where the alert goes. One queue can serve several rule engines.
- You routed critical alerts to the on-call receiver and left everything else in the queue.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ruler | The part of Loki that runs stored queries on a schedule | Concepts for this lab |
| Alerting rule | A name, an expression, labels and text for people | Concepts for this lab |
| Resolve | What an alert does when its expression stops returning the series | Concepts for this lab |
| Pending | The state of an alert whose rule asks for the condition to last, before it fires | Concepts for this lab |
| Threshold | The number a count must pass before the rule fires | Concepts for this lab |
| Window | The length of time the rule counts over | Concepts for this lab |
| Route | A branch in Alertmanager's tree that picks alerts by their labels | Concepts for this lab |
| Receiver | Where a route sends its alerts: here a named queue | Concepts for this lab |
| Grouping | Putting alerts with the same chosen labels into one notification | Concepts for this lab |
| Correlation rule | A rule that joins two queries on a shared label | Part 2 |

## Verify

```console
labctl check soc-triage-rules
```

Each check runs **Test your defense: scan and SSH guesses from mallory** first and then waits up to 90 seconds for the ruler's next evaluations.

## Security lens

- **What an attacker could do:** read your rules. An attacker who knows the threshold is 5 failures in 5 minutes guesses 4 times every 5 minutes, and never trips it. That's about 1,150 guesses a day, enough for a list of common passwords.
- **How you'd notice:** a second rule over a longer window (`[1h]` or `[24h]`) with a low threshold, or a rule on any `Accepted password` from an address that also failed. Rules with different windows cover each other.
- **What rules can't see:** a rule is only as good as its source. If `srv1` stops forwarding its auth log, `SSHBruteForce` goes quiet and looks exactly like "no attack". Pair each detection with a rule that alerts when its source goes silent.
- **Keep rules where attackers can't edit them:** the rule files and Alertmanager's configuration are as sensitive as the firewall's rules.

## Further consideration

1. `FirewallPortScan` doesn't fire for `mallory` (6 closed ports), only for `scan1` (13 closed ports). What threshold would catch both, and what else would it catch on a real internet-facing firewall?
2. The correlation needs both halves within 5 minutes. An attacker who scans on Monday and guesses on Tuesday isn't caught. What would you change, and what would it cost?

## Reference

- Clifford Stoll, ["Stalking the Wily Hacker"](https://nsarchive.gwu.edu/document/17601-clifford-stoll-communications-acm), Communications of the ACM 31(5), May 1988 (copy held by the National Security Archive): alarms that paged an operator when a stolen account name appeared (Introduction).
- [Grafana Loki 2.9, Alerting and recording rules](https://grafana.com/docs/loki/v2.9.x/alert/): the ruler, Prometheus-compatible rule groups with LogQL `expr`, local rule storage, `alertmanager_url` (Concepts, Part 1).
- [Grafana Loki 2.9, Configuration: ruler](https://grafana.com/docs/loki/v2.9.x/configure/#ruler): `evaluation_interval`, `poll_interval`, `enable_alertmanager_v2` (Concepts).
- [Prometheus, Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `alert`, `expr`, `for`, `labels`, `annotations` and templating with `$labels` and `$value`; the pending state, and rules without for becoming active on the first evaluation (Concepts).
- [Prometheus, Overview](https://prometheus.io/docs/introduction/overview/): built at SoundCloud, since its inception in 2012; joined the Cloud Native Computing Foundation in 2016 as the second hosted project after Kubernetes (Introduction).
- [Prometheus, Alerting overview](https://prometheus.io/docs/alerting/latest/overview/): rules in Prometheus send alerts; the Alertmanager handles silencing, inhibition, aggregation and notifications (Concepts).
- [Grafana Loki 2.9, Metric queries](https://grafana.com/docs/loki/v2.9.x/query/metric_queries/): `count_over_time`, `sum by`, comparison operators and the `and` set operator with `on` (Parts 1 and 2).
- [Grafana Loki 2.9, LogCLI](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `instant-query` (Parts 1 and 2).
- [Prometheus, Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `route`, `receiver`, `group_by`, `group_wait`, `group_interval`, `repeat_interval`, child `routes` with `matchers` (Concepts, Part 2).
- [Prometheus, Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, with its network-partition example (Concepts), reloading on SIGHUP, `amtool` (Part 2).
- [Alertmanager API v2](https://github.com/prometheus/alertmanager/blob/v0.27.0/api/v2/openapi.yaml): `/api/v2/alerts` and its fields (Part 1).
- [MITRE ATT&CK T1110.001, Password Guessing](https://attack.mitre.org/techniques/T1110/001/): guessing as a risk of failures and lockouts, and lockout after a number of failed attempts as a mitigation (Security lens).
