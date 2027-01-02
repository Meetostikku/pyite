# From log lines to a metric, an alert and a dashboard

## Introduction

**What this lab does, and the problem.** A query answers only when someone runs it, and nobody sits watching one. The questions a network team asks every day have to run on their own: counted into a number on a schedule, compared with a threshold that raises an alert, and shown on one screen beside the log lines behind the number. This lab builds all three from the Border Gateway Protocol (BGP) lines already in Loki.

**Where it came from.** Loki was built to sit beside the metrics store Prometheus: its makers wanted a log line's labels to match the labels on the metrics from the same place, a story `syslog-primer` and `syslog-pipeline-parse` tell. Loki's ruler carries that one step further. Grafana's documentation describes Prometheus-compatible alerting and recording rules, in rule files identical to Prometheus rule files, that produce Prometheus metrics from log entries ([Grafana Loki, Alerting and recording rules](https://grafana.com/docs/loki/latest/alert/)).

**Where this lab fits.** This is the last of four labs in the `syslog-pipeline` series of the module *Logs from a network*. It turns the queries of `syslog-pipeline-parse` into rules. After it, `syslog-troubleshooting` works three tickets on a site's log path, and the optional `syslog-opensearch` puts the same lines in a second kind of store.

## Before you start

<!-- only: srl -->
- `syslog-pipeline-parse`: the `regexp` parser, `count_over_time` and `sum by`, and the label `kind="session"`. This step turns those queries into rules.
<!-- /only -->
<!-- only: frr -->
**This is the FRR version of `syslog-pipeline-metrics`.** The rules here count the words FRRouting (FRR) uses for Border Gateway Protocol (BGP) sessions (`%ADJCHANGE`), so on four FRR routers one rule covers every router. The SR Linux version, `syslog-pipeline-metrics`, has the same rules, with SR Linux's `srl1` left out of the count because its BGP manager words a session change differently; this version can't show that gap. The numbers below are from this version's own measured run.

- `syslog-pipeline-parse-frr`: the `regexp` parser, `count_over_time` and `sum by`, and the label `kind="session"`. This step turns those queries into rules.
<!-- /only -->
- `auto-observability-alerts` (Automation): Prometheus alerting rules, and Alertmanager, which receives the alerts and passes them on. This step writes the same kind of rule, evaluated by Loki over log lines.

## Scenario

The network team can now ask Loki anything about its routers' logs. But nobody sits watching a query. They want three things that work on their own: a number for how often Border Gateway Protocol (BGP) sessions change, kept as a metric beside the routers' other metrics; an alert when one session keeps going down; and one screen that shows both the number and the lines behind it.

All three run on `logs`. Loki's **ruler**, which evaluates rules on a schedule, is already turned on there. It sends the results of recording rules, which save a query's answer as a metric, to Prometheus, and alerts to Alertmanager.

| Program on logs | Role in this step |
|---|---|
| Loki's ruler | reads rule files from `/etc/loki/rules/fake/`, evaluates them every 30 s |
| Prometheus | stores the recording rule's results (its remote-write receiver, which accepts samples that another program sends, is on) |
| Alertmanager | holds the alerts, in the receiver `noc-queue` |
| Grafana | dashboards from files in `/var/lib/grafana/dashboards/` |

## Concepts for this lab

**Logs and metrics.** A metric is a number sampled over time: cheap to store, quick to graph and to compare with a threshold, and kept for months.

A log line is an event with its details: which peer, which reason. Prometheus's documentation says recording rules precompute frequently needed or expensive expressions and save the result as a new time series, which is often much faster to query, especially for dashboards that rerun the same expression on every refresh ([Prometheus, Recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/)).

Counting log lines into a metric on a fixed schedule is a **recording rule**. What the metric loses is the detail: once counted, a Down is a 1, with no peer and no reason, unless you keep them as labels, with the same care for how many values they take as in Loki.

**Rules in Loki.** A Loki rule file has the same layout as a Prometheus one: **groups**, each with an `interval` and a list of **rules**, but each rule's `expr` is a LogQL metric query.

| Rule | What it does with the result |
|---|---|
| `record: <name>` | writes it as a metric with that name, one series per label set (here, to Prometheus by remote write) |
| `alert: <name>` | makes an alert for each series where the expression has a value, with the rule's `labels` and `annotations` |

A Prometheus rule's `expr` only ever looks back over Prometheus's samples; a Loki rule's `expr` reads log lines. That's why these rules run in Loki, and only their results go to Prometheus and Alertmanager.

**Naming recorded metrics.** Prometheus's guidance for recording rules is a name of the form `level:metric:operations`: the labels kept, the thing measured, and what was done to it ([naming best practices](https://prometheus.io/docs/practices/rules/)). `bgp:session_changes:count5m` reads as: per BGP labels, session changes, counted over 5 minutes.

**The alert's life.** Alerting is split between two programs: the ruler evaluates the rules, and **Alertmanager** takes the alerts it sends and deduplicates, groups and routes them to receivers.

An alerting rule's alert is **pending** while its condition holds for less than the rule's `for` (none here, so it fires at once), then **firing**. The ruler sends firing alerts to Alertmanager, which groups them by `alertname` and `host` here and holds them in the queue. When the condition stops holding, the alert resolves.

<details class="deeper"><summary>Going deeper: how Alertmanager prevents alert storms</summary>

The Alertmanager documentation says grouping is especially useful during larger outages, when many systems fail at once and hundreds of alerts may be firing together. It describes three mechanisms ([Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/)):

- **Grouping.** Alerts of similar nature, grouped by labels such as the alert name, are combined into a single notification. The group wait setting makes Alertmanager wait before the first notification for a new group, which allows more alerts, and any inhibiting alerts, to arrive first.
- **Deduplication.** Alertmanager deduplicates alerts. In a high-availability cluster every instance receives alerts independently, and notification state is replicated between the peers.
- **Inhibition.** Inhibition suppresses notifications for certain alerts while certain other alerts are already firing. The documentation's example: when an alert says an entire cluster is not reachable, Alertmanager can mute the other alerts about that cluster.

</details>

## Part 1 — A metric from lines

<!-- only: srl -->
```show
title: Loki's ruler, writing to Prometheus
text: "Step through one evaluation of the recording rule after Task 1 (bgp:session_changes:count5m), with the numbers from this lab's measured run."
simplifies: "One evaluation of the rule; the ruler repeats it every 30 seconds."
scene: {type: table, from: "syslog-pipeline-metrics, Task 1: Loki 3.7 ruler and Prometheus 3.13 on logs"}
tables:
  "the recorded series":
    columns: [host, state, value]
    rows:
      - [r1, Down, "4"]
      - [r1, Up, "4"]
      - [r2, Down, "…"]
simulate:
  - caption: "Every 30 s the ruler runs the rule's LogQL: count the last 5 minutes of FRR's session lines, by host and by the state the regexp pulled out."
    mark: {"the recorded series": {r1: {value: info}}}
  - caption: "Each result is one series. The ruler sends them to Prometheus by remote write, under the name the rule records."
    mark: {"the recorded series": {r1: {state: ok}}}
  - caption: "In Prometheus it's a metric like any other: graph it, alert on it, keep it for a year. The peers and reasons stayed in Loki."
    mark: {"the recorded series": {r2: {value: warn}}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Loki's ruler, writing to Prometheus
text: "Step through one evaluation of the recording rule after Task 1 (bgp:session_changes:count5m), with the numbers from this lab's measured run."
simplifies: "One evaluation of the rule; the ruler repeats it every 30 seconds."
scene: {type: table, from: "syslog-pipeline-metrics-frr, Task 1: Loki 3.7 ruler and Prometheus 3.13 on logs"}
tables:
  "the recorded series":
    columns: [host, state, value]
    rows:
      - [r1, Down, "1"]
      - [r1, Up, "1"]
      - [r2, Down, "1"]
simulate:
  - caption: "Every 30 s the ruler runs the rule's LogQL: count the last 5 minutes of FRR's session lines, by host and by the state the regexp pulled out."
    mark: {"the recorded series": {r1: {value: info}}}
  - caption: "Each result is one series. The ruler sends them to Prometheus by remote write, under the name the rule records."
    mark: {"the recorded series": {r1: {state: ok}}}
  - caption: "In Prometheus it's a metric like any other: graph it, alert on it, keep it for a year. The peers and reasons stayed in Loki."
    mark: {"the recorded series": {r2: {value: warn}}}
```
<!-- /only -->

**Task 1.** On `logs`, write a rule file with one recording rule:

```bash on:logs
cat > /etc/loki/rules/fake/bgp.yaml <<'Y'
groups:
  - name: bgp-sessions
    interval: 30s
    rules:
      - record: bgp:session_changes:count5m
        expr: |
          sum by (host, state) (count_over_time({kind="session"} |= "ADJCHANGE" | regexp "in vrf \\S+ (?P<state>Up|Down)" [5m]))
Y
```

| Part | Meaning |
|---|---|
| `/etc/loki/rules/fake/` | the ruler's folder for the tenant (one separate user of a shared Loki) `fake`, the name Loki uses when authentication is off |
| `interval: 30s` | evaluate this group every 30 seconds |
| `record: bgp:session_changes:count5m` | the name of the metric to write |
| `{kind="session"} \|= "ADJCHANGE"` | the session lines of FRRouting (FRR), by the label from the previous step, then the ADJCHANGE lines among them |
| `regexp "in vrf \\S+ (?P<state>Up\|Down)"` | the state word as an extracted label |
| `sum by (host, state) (count_over_time(... [5m]))` | the count of those lines in the last 5 minutes, per router and state |

The ruler looks for new and changed files every 10 seconds; no restart is needed. A metric needs something to count, so on `r2` restart its session to `r1`: `clear bgp 10.0.12.0`. Within a minute, ask Prometheus:

```bash on:logs
wget -qO- 'http://127.0.0.1:9090/api/v1/query?query=bgp:session_changes:count5m'
```

In this lab's measured run the answer began:

<!-- only: srl -->
```text
{"status":"success","data":{"resultType":"vector","result":[{"metric":{"__name__":"bgp:session_changes:count5m","host":"r1","state":"Down"},"value":[1798077721.841,"4"]},...
```
<!-- /only -->
<!-- only: frr -->
```text
{"status":"success","data":{"resultType":"vector","result":[{"metric":{"__name__":"bgp:session_changes:count5m","host":"r1","state":"Down"},"value":[1798241230.759,"1"]},...
```
<!-- /only -->

<!-- only: srl -->
Four Downs on `r1` in the last 5 minutes, as one sample of a Prometheus metric. Loki lists its rules at `wget -qO- http://127.0.0.1:3100/loki/api/v1/rules`. [Open Prometheus](web:logs:9090) and graph `bgp:session_changes:count5m` to watch it change every 30 seconds.
<!-- /only -->
<!-- only: frr -->
One Down on `r1` in the last 5 minutes (your `clear bgp 10.0.12.0`), as one sample of a Prometheus metric; the rest of the answer has `r1`'s Up and `r2`'s Down and Up, 1 each. Loki lists its rules at `wget -qO- http://127.0.0.1:3100/loki/api/v1/rules`. [Open Prometheus](web:logs:9090) and graph `bgp:session_changes:count5m` to watch it change every 30 seconds.
<!-- /only -->

**What happened.** The ruler found `bgp.yaml`, and every 30 seconds ran its query against Loki itself, as a query in the browser would. The result, one number per router and state, went to Prometheus over its remote-write receiver. Prometheus stored it as samples of `bgp:session_changes:count5m`.

Between evaluations nothing is written, so the metric is a step every 30 seconds, and a count of the last 5 minutes falls back to nothing 5 minutes after the last change.

```quiz
question: "The rule sums by (host, state). Why not by (host, peer, state)?"
choices:
  - text: "The peer would become a label in Prometheus, one series per peer per router, and grow as peers come and go"
    correct: true
    why: "A recorded metric's labels are Prometheus labels, with the same cost per value as in Loki. Per router and state is a handful of series; per peer would grow with the network. The lines keep the peer."
  - text: "LogQL can't sum by an extracted label"
    why: "It can: the state is an extracted label too. The question is only what's worth keeping as a metric's labels."
  - text: "Prometheus refuses labels it didn't scrape"
    why: "Remote write can send any labels. What to keep is a choice."
```

## Part 2 — An alert from lines

A session that goes down once may be maintenance. One that goes down three times in ten minutes is flapping, and someone should look.

<!-- only: srl -->
```show
title: The ruler's alert, into Alertmanager's queue
text: "Step through Task 2: the ruler's view of the alert, then Alertmanager's queue, from this lab's measured run."
simplifies: "Lines from this lab's measured run, shortened where … stands and the JSON wrapped."
scene: {type: terminal, host: "root@logs", prompt: "#", from: "syslog-pipeline-metrics, Task 2 on logs (Loki 3.7, Alertmanager)"}
simulate:
  - caption: "Loki's ruler shows its alerts at a Prometheus-style address. This one is firing, with the rule's labels and its filled-in summary."
    run:
      cmd: "wget -qO- http://127.0.0.1:3100/prometheus/api/v1/alerts"
      out: |
        {"status":"success","data":{"alerts":[{"labels":{"alertname":"BGPSessionFlapping",
          "host":"r1","peer":"10.0.12.1",…},"state":"firing",…
      hl: {'"state":"firing"': warn}
  - caption: "Alertmanager holds one alert for each end of the session, each with its own host and peer."
    run:
      cmd: "amtool --alertmanager.url=http://127.0.0.1:9093 alert query"
      out: |
        Alertname           Starts At                Summary                                 State
        BGPSessionFlapping  2026-12-24 02:00:44 UTC  … 10.0.12.0 on r2 went down 3 times …  active
        BGPSessionFlapping  2026-12-24 02:00:44 UTC  … 10.0.12.1 on r1 went down 3 times …  active
      hl: {BGPSessionFlapping: warn, active: warn}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The ruler's alert, into Alertmanager's queue
text: "Step through Task 2: the ruler's view of the alert, then Alertmanager's queue, from this lab's measured run."
simplifies: "Lines from this lab's measured run, shortened where … stands and the JSON wrapped."
scene: {type: terminal, host: "root@logs", prompt: "#", from: "syslog-pipeline-metrics-frr, Task 2 on logs (Loki 3.7, Alertmanager)"}
simulate:
  - caption: "Loki's ruler shows its alerts at a Prometheus-style address. This one is firing, with the rule's labels and its filled-in summary."
    run:
      cmd: "wget -qO- http://127.0.0.1:3100/prometheus/api/v1/alerts"
      out: |
        {"status":"success","data":{"alerts":[{"labels":{"alertname":"BGPSessionFlapping",
          "host":"r1","peer":"10.0.12.1",…},"state":"firing",…
      hl: {'"state":"firing"': warn}
  - caption: "Alertmanager holds one alert for each end of the session, each with its own host and peer."
    run:
      cmd: "amtool --alertmanager.url=http://127.0.0.1:9093 alert query"
      out: |
        Alertname           Starts At                Summary                                 State
        BGPSessionFlapping  2026-12-25 23:27:44 UTC  … 10.0.12.0 on r2 went down 4 times …  active
        BGPSessionFlapping  2026-12-25 23:27:44 UTC  … 10.0.12.1 on r1 went down 4 times …  active
      hl: {BGPSessionFlapping: warn, active: warn}
```
<!-- /only -->

**Task 2.** On `logs`, add an alerting rule to the same group:

```bash on:logs
cat >> /etc/loki/rules/fake/bgp.yaml <<'Y'
      - alert: BGPSessionFlapping
        expr: |
          sum by (host, peer) (count_over_time({kind="session"} |= "ADJCHANGE" |= " Down" | regexp "neighbor (?P<peer>[0-9.]+)" [10m])) >= 3
        labels: {severity: warning}
        annotations:
          summary: "BGP session to {{ $labels.peer }} on {{ $labels.host }} went down {{ $value }} times in 10 minutes"
Y
```

| Part | Meaning |
|---|---|
| `sum by (host, peer) (count_over_time(... \|= " Down" ... [10m])) >= 3` | for each router and peer, the Down lines of the last 10 minutes; the alert holds where there are 3 or more |
| `labels: {severity: warning}` | a label added to the alert, for Alertmanager to route on |
| `annotations: summary: ...` | text for the person reading the alert; `{{ $labels.peer }}` and `{{ $value }}` are filled in at each evaluation |

Here the peer is a label of the alert, though it isn't one of the metric's. An alert exists only while its condition holds, so a label per peer costs nothing when all is well, and tells the reader exactly which session.

Then flap a session. On `r2`, three times, with about 15 seconds between:

```text on:r2
configure terminal
router bgp 65002
neighbor 10.0.12.0 shutdown
no neighbor 10.0.12.0 shutdown
end
```

Wait a few seconds between `shutdown` and `no ... shutdown` each time, so the session really goes down. Within a minute of the third, the alert is in Alertmanager: `amtool --alertmanager.url=http://127.0.0.1:9093 alert query`, or [open Alertmanager](web:logs:9093).

**What happened.** At each evaluation the ruler ran the alert's query. The first two times you shut the session, the count for `r2`'s peer 10.0.12.0 (and `r1`'s 10.0.12.1, the other end) was below 3, so nothing happened. At the first evaluation after the third, it was 3: the ruler made a firing alert for each of those series and sent them to Alertmanager.

<!-- only: srl -->
The count includes every Down in the window, so earlier resets you did yourself count too: in the measured run, `r1`'s count had reached 4 by the time the ruler was asked. Ten minutes after the third Down, the count drops below 3 and the alerts resolve.
<!-- /only -->
<!-- only: frr -->
The count includes every Down in the window, so earlier resets you did yourself count too: in the measured run, Task 1's `clear bgp 10.0.12.0` was in the window too, so both ends' counts had reached 4 by the time the ruler was asked. Ten minutes after the third Down, the count drops below 3 and the alerts resolve.
<!-- /only -->

```quiz
question: "A session flaps three times, the alert fires, and then the session stays up. When does the alert resolve?"
choices:
  - text: "When the oldest of the three Downs is more than 10 minutes old, at the next evaluation"
    correct: true
    why: "The rule counts Down lines in a sliding 10-minute window. Once one of the three leaves it, the count is 2, below the threshold, and the alert resolves."
  - text: "As soon as the session is Up again"
    why: "The rule counts Downs; an Up line doesn't change that count. It resolves when enough Downs have left the window."
  - text: "Never, until someone silences it in Alertmanager"
    why: "A silence only hides an alert. The ruler resolves it when its condition no longer holds."
```

## Part 3 — The number and the lines, side by side

A graph that jumps says "something happened at 02:00". The person on call then wants the lines from 02:00. A dashboard that has both, one above the other on the same time range, saves the trip.

<!-- only: srl -->
```show
title: "One dashboard, two data sources"
text: "Step through the dashboard Task 3 builds: what each panel asks, and from where."
simplifies: "The dashboard's two panels; Grafana draws both over the time range at the top of the page."
scene: {type: table, from: "syslog-pipeline-metrics, Task 3: Grafana 11.0 on logs"}
tables:
  "dashboard BGP sessions":
    columns: [panel, source, query]
    rows:
      - [time series, Prometheus, "bgp:session_changes:count5m"]
      - [logs, Loki, "{kind=\"session\"} |= …"]
simulate:
  - caption: "The top panel graphs the recorded metric from Prometheus: one line per router and state."
    mark: {"dashboard BGP sessions": {time series: {source: info}}}
  - caption: "The panel below shows the lines themselves from Loki, over the same time range: narrow the range on the graph and the lines follow."
    mark: {"dashboard BGP sessions": {logs: {source: ok}}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "One dashboard, two data sources"
text: "Step through the dashboard Task 3 builds: what each panel asks, and from where."
simplifies: "The dashboard's two panels; Grafana draws both over the time range at the top of the page."
scene: {type: table, from: "syslog-pipeline-metrics-frr, Task 3: Grafana 11.0 on logs"}
tables:
  "dashboard BGP sessions":
    columns: [panel, source, query]
    rows:
      - [time series, Prometheus, "bgp:session_changes:count5m"]
      - [logs, Loki, "{kind=\"session\"} |= …"]
simulate:
  - caption: "The top panel graphs the recorded metric from Prometheus: one line per router and state."
    mark: {"dashboard BGP sessions": {time series: {source: info}}}
  - caption: "The panel below shows the lines themselves from Loki, over the same time range: narrow the range on the graph and the lines follow."
    mark: {"dashboard BGP sessions": {logs: {source: ok}}}
```
<!-- /only -->

**Task 3.** On `logs`, write the dashboard as a file. Grafana on `logs` loads every JavaScript Object Notation (JSON) file in `/var/lib/grafana/dashboards/`, and looks for new ones every 10 seconds:

```bash on:logs
cat > /var/lib/grafana/dashboards/bgp.json <<'J'
{
  "uid": "bgp-sessions",
  "title": "BGP sessions",
  "schemaVersion": 39,
  "time": {"from": "now-1h", "to": "now"},
  "refresh": "30s",
  "panels": [
    {"id": 1, "type": "timeseries", "title": "Session changes in the last 5 minutes",
     "gridPos": {"x": 0, "y": 0, "w": 24, "h": 8},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "bgp:session_changes:count5m", "legendFormat": "{{host}} {{state}}"}]},
    {"id": 2, "type": "logs", "title": "The lines behind it",
     "gridPos": {"x": 0, "y": 8, "w": 24, "h": 10},
     "datasource": {"type": "loki", "uid": "loki"},
     "targets": [{"refId": "A", "expr": "{kind=\"session\"} |= \"ADJCHANGE\""}]}
  ]
}
J
```

| Field | Meaning |
|---|---|
| `uid`, `title` | the dashboard's fixed ID (its address is `/d/bgp-sessions`) and its name |
| `time`, `refresh` | show the last hour, and reload every 30 seconds |
| `panels[].type` | `timeseries` draws a graph; `logs` lists log lines |
| `panels[].datasource.uid` | `prometheus` and `loki`, the data sources already set up on `logs` |
| `targets[].expr` | each panel's query, PromQL (Prometheus's query language) for the graph and LogQL for the lines |
| `gridPos` | where the panel sits: 24 columns wide, the graph above the lines |

[Open Grafana](web:logs:3000) (user `admin`, password `pyite-lab`, a lab-only test credential), go to **Dashboards**, folder **Lab**, **BGP sessions**. Drag across a step in the graph: the time range narrows, and the logs panel shows just the lines from those minutes.

**What happened.** Grafana's file provider found `bgp.json` within 10 seconds and loaded it into the folder **Lab**. Each panel queries its own data source when the page draws it: the graph asks Prometheus for the recorded metric, the logs panel asks Loki for the lines, both over the page's time range. That shared range is the link between the number and the lines.

Keeping dashboards as provisioned files instead of hand-edited browser state means they can live in version control, go through peer review, and be rebuilt identically if the Grafana server is ever replaced.

```quiz
question: "Someone changes the dashboard in Grafana's page and wants to keep the change. What does Grafana do with it?"
choices:
  - text: "It can't write the change back to bgp.json; with allowUiUpdates off, as here, the change can't be saved over the provisioned dashboard at all"
    correct: true
    why: "Grafana reads provisioned dashboards from their files and never writes them back. To change one for good, change the file, and keep the file somewhere it can be reviewed, as with any configuration."
  - text: "It writes the change back to bgp.json"
    why: "Grafana's file provider only reads files; its documentation says changes can't be saved back to the provisioning source."
  - text: "It deletes the file and keeps the page's version"
    why: "The file stays, and stays the source of the dashboard."
```

## Summary

- You counted log lines into a metric, made an alert from them, and put the number and the lines on one dashboard.
- A metric is cheap to store and quick to graph and compare; it loses the detail, which stays in the lines.
- Loki's ruler runs rules over log lines on a schedule. Recording rules send their results to Prometheus, and alerting rules send alerts to Alertmanager.
- A recorded metric is a count over a sliding window, so it falls back to nothing once the last change has left the window.
- Keep a metric's labels few: router and state here, not the peer. An alert can carry the peer, because it exists only while its condition holds.
- An alert on a count resolves when enough events have left the window, not when the session comes back up.
- The dashboard's shared time range links the graph to the lines behind it.
- A dashboard kept as a file can be reviewed, versioned and rebuilt; Grafana doesn't write changes back to it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ruler | The part of Loki that evaluates rules on a schedule | Scenario |
| Recording rule | A rule that saves a query's result as a metric | Concepts for this lab |
| Alerting rule | A rule that makes an alert for each series where its expression has a value | Concepts for this lab |
| Rule group | Rules in one file that share an evaluation interval | Concepts for this lab |
| Remote write | How the ruler sends recorded samples to Prometheus | Concepts for this lab |
| Pending | An alert whose condition has not yet held for the time the rule asks | Concepts for this lab |
| Firing | An alert the ruler sends to Alertmanager | Concepts for this lab |
| Grouping | Alertmanager's combining of similar alerts into one notification | Concepts for this lab |
| Annotation | Text for the person who reads the alert | Part 2 |
| Flapping | A session that goes down again and again, here three times in ten minutes | Part 2 |
| Provisioned dashboard | A dashboard Grafana loads from a file | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check syslog-pipeline-metrics
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check syslog-pipeline-metrics-frr
```
<!-- /only -->

## Security lens

- **What an attacker could do:** alerts are a way to make people look elsewhere. Someone who can send lines to the collector can make sessions look like they flap, and fill the queue with alerts while the real problem goes unnoticed.
- **How you'd notice:** an alert that says a session flapped while the router's own state disagrees (`show bgp summary` shows the session up for hours), or alerts for hosts whose lines arrive from an address that isn't theirs (the relay's sender table is the check).
- **How you'd stop it:** keep the sending side closed, as in the earlier steps, and keep rule files under review like configuration: a changed threshold or a deleted rule is as quiet as a deleted log line.
- **Alerts need an owner:** this queue sends nothing on. A real site routes alerts to a person or a ticket system, and checks that the route works.

## Further consideration

1. The recorded metric counts session changes in a 5-minute window, sampled every 30 seconds. How would you graph "sessions down right now" from logs, and why is that harder than counting changes?
<!-- only: srl -->
2. FRR and SR Linux both log session changes, in different words. How would you extend the recording rule to count SR Linux's too, in the same metric?
<!-- /only -->
<!-- only: frr -->
2. Every router here is FRR, so one regular expression counts them all. A second vendor would word a session change differently (SR Linux's BGP manager writes `Peer <address> moved ...` with the new state in capitals, as `syslog-pipeline-parse` shows). How would you count both in the same metric, with the same `state` values?
<!-- /only -->
3. Some sites make every alert link to a dashboard or a query. What would you put in this alert's annotations so that whoever reads it lands on the right lines?

## Reference

- [Grafana Loki, Alerting and recording rules](https://grafana.com/docs/loki/latest/alert/): the ruler, rule files, remote write of recording rules, and alerts to Alertmanager (Concepts, Parts 1 and 2); Prometheus-compatible rules and rule files (Introduction).
- [Goutham Veeramachaneni, "Loki: Prometheus-inspired, open source logging for cloud natives"](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/), Grafana Labs blog, December 2018: labels on log lines made to match the labels on metrics (Introduction).
- [Grafana Loki, Metric queries](https://grafana.com/docs/loki/latest/query/metric_queries/): `count_over_time` and `sum by` (Part 1).
- [Prometheus, Recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/) and [naming best practices for recording rules](https://prometheus.io/docs/practices/rules/): rule groups and the `level:metric:operations` form (Concepts, Part 1).
- [Prometheus, Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `labels`, `annotations`, templates and pending versus firing (Part 2).
- [Prometheus, Remote write receiver](https://prometheus.io/docs/prometheus/latest/querying/api/#remote-write-receiver): `--web.enable-remote-write-receiver` (Concepts).
- [Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, inhibition, deduplication, high availability, receivers and the queue (Part 2).
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): the group wait setting (Part 2).
- [Grafana 11.0, Provisioning](https://grafana.com/docs/grafana/v11.0/administration/provisioning/): the dashboard file provider, `updateIntervalSeconds`, `allowUiUpdates` and changes to provisioned dashboards (Part 3).
- [Grafana 11.0, Dashboard JSON model](https://grafana.com/docs/grafana/v11.0/dashboards/build-dashboards/view-dashboard-json-model/): `uid`, `panels`, `targets` and `gridPos` (Part 3).
