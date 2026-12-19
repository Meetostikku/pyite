# Rules that raise alerts

## Before you start

- `soc-triage-timeline` is solved: you followed 203.0.113.66 through three sources by hand and wrote case SOC-1. This lab starts there.
- `soc-reading-correlation`, the parts on rules and on joins: a LogQL metric query, a threshold, and `and on (src_ip)`.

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

In this lab Loki reads rules from files under `/etc/loki/rules/fake/` (`fake` is the name of the one tenant when Loki runs without logins). It looks for changed files every 10 seconds and evaluates the group every 10 seconds. When a rule fires, the ruler sends the alert to **Alertmanager** at `127.0.0.1:9093`, and keeps sending it while the rule still fires. When the expression stops returning that series, the alert **resolves**.

**One alert per series.** `sum by (src_ip) (...)` returns one number per address. A threshold keeps only some of them. Each address left is its own alert, with its own `src_ip` label. That is why the rule names the label you group by: it decides what "one alert" means.

**Window and threshold.** `[5m]` and `> 5` together decide what the rule catches. A longer window or a lower threshold catches slower attacks, and more harmless noise. A shorter window or a higher threshold is quieter, and misses an attacker who paces himself. The `soc-primer` reading called the missed ones false negatives.

**Alertmanager's route.** Alertmanager decides where each alert goes with a tree of **routes**. The top route catches everything; child routes with `matchers` catch alerts whose labels match, and the first child that matches wins. Each route names a **receiver**: in a real SOC that's an email address, a chat channel or a pager. Here receivers have no address: they are named queues you see in the web page and in its application programming interface (API).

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
text: "Step through one evaluation of the threshold rule while mallory guesses."
simplifies: "One evaluation every few seconds of the attack; the ruler runs every 10 seconds. The counts are from one measured run."
stage:
  nodes:
    srv1: {at: [40, 150], kind: server, label: "auth log"}
    ruler: {at: [280, 150], kind: server, label: "Loki ruler"}
    am: {at: [540, 150], kind: server, label: "Alertmanager"}
  links:
    - srv1-ruler
    - ruler-am
tables:
  "count, last 5 minutes":
    columns: [src_ip, failed logins, "> 5?"]
    rows: [["192.168.40.30", "16", "yes"]]
simulate:
  - caption: "Before the attack only mon1 is over the threshold. The ruler sends one alert, SSHBruteForce for 192.168.40.30."
    send: [{from: ruler, to: am, label: "SSHBruteForce .40.30"}]
  - caption: "mallory has made three wrong guesses. The count for 203.0.113.66 is 3: below the threshold, no alert."
    send: [{from: srv1, to: ruler, label: "3 × Failed"}]
    tables: {"count, last 5 minutes": {set: [["203.0.113.66", "3", "no"]]}}
  - caption: "After the sixth guess the count is 6. At the next evaluation the rule returns a series for the address, and Alertmanager gets a second alert."
    send: [{from: srv1, to: ruler, label: "6 × Failed"}, {from: ruler, to: am, label: "SSHBruteForce .66", at: 0.8, color: "#c92a2a"}]
    tables: {"count, last 5 minutes": {set: [["203.0.113.66", "6", "yes"]]}}
  - caption: "Five minutes after the last guess, the failures slide out of the window. The series is gone, and the alert resolves."
    tables: {"count, last 5 minutes": {set: [["203.0.113.66", "0", "no"]]}}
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

Each rule should say `ok`; a rule with an error shows it in `/var/log/loki.log`. Run **Attack from mallory** from **Tests**, then list the alerts again with the `wget ... /api/v2/alerts` command above.

**In the browser.** [Open Alertmanager](web:siem:9093): each alert is a row with its labels; **Info** shows its annotations.

**What happened.** Every 10 seconds the ruler ran the expression over the last 5 minutes. While `mallory` guessed, the count for 203.0.113.66 climbed past 5, the expression returned a series with that `src_ip`, and the ruler sent an alert with that label plus `alertname` and `severity`. `mon1`'s address has been over the threshold since the lab started, so it fired at the first evaluation. That is a false positive you now own: the next lab deals with it. There is no `FirewallPortScan` for `mallory`: its scan hits 6 closed ports, under the 10 the rule asks for.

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
text: "The ruler on siem sends each firing alert to Alertmanager over the loopback, so no lab link carries it; watch the syslog that feeds the rules arrive instead. Run Attack from mallory."
live:
  link: siem:eth1
  filter: Syslog TCP
  label: syslog
  color: "#1c7ed6"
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

It prints `soc-oncall`. Run **Attack from mallory**, then the **siem: alerts in the queue** test, which lists every alert with `amtool alert query`.

**What happened.** The ruler now evaluates three rules. For `mallory`, both halves of the join returned 203.0.113.66, so the third rule fired with `severity="critical"`. Alertmanager walked its route tree: the child route's matcher took the critical alert to `soc-oncall`; the warning alerts matched no child and stayed with `soc-queue`. You now have four alerts, one per address and rule: `FirewallPortScan` for `scan1`, `SSHBruteForce` for `mon1` and for `mallory`, and `IDSAlertAndSSHFailures` for `mallory`. Two of them are about the same attack.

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

## Verify

```console
labctl check soc-triage-rules
```

Each check runs **Attack from mallory** first and then waits up to 90 seconds for the ruler's next evaluations.

## Security lens

- **What an attacker could do:** read your rules. An attacker who knows the threshold is 5 failures in 5 minutes guesses 4 times every 5 minutes, and never trips it. That's about 1,150 guesses a day, enough for a list of common passwords.
- **How you'd notice:** a second rule over a longer window (`[1h]` or `[24h]`) with a low threshold, or a rule on any `Accepted password` from an address that also failed. Rules with different windows cover each other.
- **What rules can't see:** a rule is only as good as its source. If `srv1` stops forwarding its auth log, `SSHBruteForce` goes quiet and looks exactly like "no attack". Pair each detection with a rule that alerts when its source goes silent.
- **Keep rules where attackers can't edit them:** the rule files and Alertmanager's configuration are as sensitive as the firewall's rules.

## Further consideration

1. `FirewallPortScan` doesn't fire for `mallory` (6 closed ports), only for `scan1` (13 closed ports). What threshold would catch both, and what else would it catch on a real internet-facing firewall?
2. The correlation needs both halves within 5 minutes. An attacker who scans on Monday and guesses on Tuesday isn't caught. What would you change, and what would it cost?

## Reference

- [Grafana Loki 2.9, Alerting and recording rules](https://grafana.com/docs/loki/v2.9.x/alert/): the ruler, Prometheus-compatible rule groups with LogQL `expr`, local rule storage, `alertmanager_url` (Concepts, Part 1).
- [Grafana Loki 2.9, Configuration: ruler](https://grafana.com/docs/loki/v2.9.x/configure/#ruler): `evaluation_interval`, `poll_interval`, `enable_alertmanager_v2` (Concepts).
- [Prometheus, Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `alert`, `expr`, `for`, `labels`, `annotations` and templating with `$labels` and `$value` (Concepts).
- [Grafana Loki 2.9, Metric queries](https://grafana.com/docs/loki/v2.9.x/query/metric_queries/): `count_over_time`, `sum by`, comparison operators and the `and` set operator with `on` (Parts 1 and 2).
- [Grafana Loki 2.9, LogCLI](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `instant-query` (Parts 1 and 2).
- [Prometheus, Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `route`, `receiver`, `group_by`, `group_wait`, `group_interval`, `repeat_interval`, child `routes` with `matchers` (Concepts, Part 2).
- [Prometheus, Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, reloading on SIGHUP, `amtool` (Part 2).
- [Alertmanager API v2](https://github.com/prometheus/alertmanager/blob/v0.27.0/api/v2/openapi.yaml): `/api/v2/alerts` and its fields (Part 1).
- [MITRE ATT&CK T1110.001, Password Guessing](https://attack.mitre.org/techniques/T1110/001/): guessing as a risk of failures and lockouts, and lockout after a number of failed attempts as a mitigation (Security lens).
