# From a burn-rate alert to an exemplar's trace and its log lines

## Introduction

**Where this picks up.** The earlier labs of this series traced the shop's orders, found a slow link and kept only some traces; tracing's own story is in `trace-primer`, and exemplars were introduced in `trace-reading-sampling`. This lab joins the traces to the signal that wakes people up: an alert on a metric.

**The problem.** Nobody reads every trace. A metric counts every request at almost no cost, so a team usually notices a problem on a metric and explains it with a trace. What's missing is the step between the two: from an alert that says only "orders are slow" to one slow order. An exemplar is that step, a trace ID kept with one of the metric's measurements. The alert itself follows Google's Site Reliability Engineering (SRE) workbook, whose multiwindow burn-rate alert on a service level objective (SLO) the Concepts explain ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)).

**Where this lab fits.** This is the last of four labs in the `trace-shop` series, in "Tracing with OpenTelemetry", after `trace-shop-sampling`. The module ends with `trace-troubleshooting`.

## Before you start

- `trace-reading-sampling`: exemplars, and why a metric is the place to notice a problem and a trace the place to explain it.
- `auto-observability-promql` (or `auto-observability-primer`): histograms, `rate()` and recording rules in Prometheus.
- The slow-hop step of this series: how a delay is added to one link, and why each order's call to back pays it twice.
- `trace-shop-sampling`: the Collector's tail sampler, still on in this lab: it keeps every slow and failed trace.

## Scenario

Traces explain one order; nobody reads every trace. What wakes the team is an alert on a metric, and the alert says only "orders are slow". In this lab you build the whole path an on-call engineer follows: a **service level objective** for the shop's order times, an alert on how fast that objective is being used up, and from the alert, through an **exemplar**, to one slow order's trace and to the lines both services logged about it.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | a customer: `orders N`, `orders --background` | | eth1 192.168.1.10/24 → r1 |
| front | the shop's web front, port 8080; `/metrics` for Prometheus | | eth1 192.168.2.10/24 → r1 |
| r1 | FRR, static routes | 10.255.0.1 | eth1 192.168.1.1/24 → cli1, eth2 192.168.2.1/24 → front, eth3 192.168.9.1/24 → obs, eth4 10.0.12.0/31 → r2 |
| obs | the OpenTelemetry Collector, Jaeger, and Prometheus (port 9090) | | eth1 192.168.9.10/24 → r1 |
| r2 | FRR, static routes | 10.255.0.2 | eth1 10.0.12.1/31 → r1, eth2 192.168.3.1/24 → back |
| back | the stock service, port 8081 | | eth1 192.168.3.10/24 → r2 |

The lab starts where `trace-shop-sampling` ended: back fails about one lookup in twenty, front traces every order, and the Collector keeps every failed or slow trace and one in ten of the rest.

## Concepts for this lab

**The objective.** A Service Level Objective (SLO) is a target for how well a service works, over a window of time. The shop's: **99% of orders answered within 250 ms**. The measurement it is set on, a Service Level Indicator (SLI), is the share of orders slower than that. What the objective allows, 1% slow orders, is the **error budget**.

**The SLI from a histogram.** front counts its order times in a Prometheus histogram, `shop_order_duration_seconds`, with buckets at 25, 50, 100 and 250 ms and higher. A bucket counts every order up to its limit, so the share of slow orders over a window is

```text
1 - rate(bucket{le="0.25"}) / rate(count)
```

**Burn rate.** The Site Reliability Engineering (SRE) workbook defines the burn rate as how fast the service uses its budget, relative to the SLO: a burn rate of 1 uses exactly the whole budget over the SLO's window ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). Here it's the share of slow orders divided by 1%.

Its recommended page fires at a burn rate of **14.4** over **1 hour**, which spends 2% of a 30-day budget, and only while the burn rate over a **short window**, 5 minutes, is also above 14.4: the short window, 1/12 of the long one, makes the alert stop soon after the problem does (Table 5-8 and "Multiwindow, Multi-Burn-Rate Alerts").

This lab keeps the 14.4 and the 1/12, and scales the windows down to **6 minutes and 30 seconds**, so it pages within a lab. Real windows must not be this short.

**Exemplars.** An exemplar is a recorded value with the trace context it was measured in: OpenTelemetry's definition links traces to metrics this way ([metrics data model](https://opentelemetry.io/docs/specs/otel/metrics/data-model/), "Exemplars"). In the OpenMetrics text format, an exemplar follows a histogram bucket's value after a `#`, at most one per bucket, its label set at most 128 characters ([OpenMetrics](https://github.com/prometheus/OpenMetrics/blob/main/specification/OpenMetrics.md), "Exemplars"). front.py adds the order's trace ID to each measurement:

```python
LATENCY.labels(code=str(code)).observe(secs, exemplar={"trace_id": tid} if ctx.trace_flags.sampled else None)
```

**An exemplar is a label on a count, not an extra count.** OpenTelemetry's data model defines an exemplar as a recorded value with the time of the observation, the trace and span it was made in, and optionally a few attributes, and it says that for a histogram the exemplar's value already counts in the buckets, the count and the sum ([metrics data model](https://opentelemetry.io/docs/specs/otel/metrics/data-model/), "Exemplars"). So turning exemplars on changes nothing in the histogram's arithmetic or in the burn rate built on it: it only attaches a pointer to one of the orders already counted.

Prometheus keeps exemplars only with `--enable-feature=exemplar-storage`: a fixed-size circular buffer in memory, its size set in the `storage: exemplars:` block of the configuration file ([feature flags](https://prometheus.io/docs/prometheus/latest/feature_flags/), "Exemplars storage"), read back through its Hypertext Transfer Protocol (HTTP) Application Programming Interface (API), `/api/v1/query_exemplars` ([HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/), "Querying exemplars").

```mermaid
flowchart LR
  A["alert: burn rate > 14.4<br/>on 6 min and 30 s"] --> E["exemplar on the<br/>le=0.5 bucket"]
  E -->|"trace_id"| T["trace in Jaeger:<br/>front 307 ms, back 4.5 ms"]
  T -->|"same trace_id"| L["log lines on<br/>front and back"]
```

## Part 1 — Prometheus, with exemplars

First see what front offers. It answers in two formats, chosen by what the scraper asks for: the classic Prometheus text format, and OpenMetrics.

```bash on:obs
curl -s http://front:8080/metrics | grep 'le="0.025"'
curl -s -H 'Accept: application/openmetrics-text' http://front:8080/metrics | grep 'le="0.025"'
```

In this lab's capture, at the start of this step:

```text
shop_order_duration_seconds_bucket{code="200",le="0.025"} 174.0
shop_order_duration_seconds_bucket{code="502",le="0.025"} 11.0
shop_order_duration_seconds_bucket{code="200",le="0.025"} 174.0 # {trace_id="283dd2bc5a5b4b037c4c6cb86f84cb22"} 0.007681135000893846 1798169294.7307158
shop_order_duration_seconds_bucket{code="502",le="0.025"} 11.0 # {trace_id="facad55963f467cd3d6daa65e206233f"} 0.006828041998232948 1798169294.3563955
```

The classic format, the first two lines, has no place for exemplars. In OpenMetrics, a bucket that has counted a traced order carries one after a `#`. Here is the 500 ms bucket's line, captured later in the same run, once orders were slow:

```text
shop_order_duration_seconds_bucket{code="200",le="0.5"} 1731.0 # {trace_id="04fa686660c2e7e008a70d61cbadcefb"} 0.3077578189986525 1798170165.5241096
```

After the `#`: the exemplar's labels (the trace ID), the value measured (0.31 seconds, an order slow enough to land in the 250–500 ms bucket) and when, in seconds since 1970. A bucket with no orders between its limit and the next lower one has no exemplar: before the delay of Part 3, the capture's 500 ms bucket line was `shop_order_duration_seconds_bucket{code="200",le="0.5"} 187.0`, with none.

**Task 1.** On `obs`, start Prometheus with exemplar storage. Its configuration, `/etc/prometheus/prometheus.yml`, scrapes `front:8080` every 5 seconds and loads rules from `/etc/prometheus/rules/`:

```bash on:obs
nohup prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --enable-feature=exemplar-storage > /var/log/prometheus.log 2>&1 &
grep exemplar /var/log/prometheus.log
```

```text
ts=2026-12-25T03:29:51.571Z caller=main.go:187 level=info msg="Experimental in-memory exemplar storage enabled"
```

[Open Prometheus](web:obs:9090) to see its targets: `front:8080` should be **up** within 5 seconds.

```show
title: "One bucket line, with its exemplar"
text: "The OpenMetrics line for the 500 ms bucket, cut into its parts."
simplifies: "One bucket of one label set; front also exposes the other buckets, the count and the sum."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "le=0.5 bucket":
    columns: [part, value]
    rows:
      - ["series", "..._bucket{code=200,le=0.5}"]
      - ["count", "1731.0"]
      - ["exemplar labels", "trace_id=04fa6866..."]
      - ["exemplar value", "0.3078 s"]
      - ["exemplar time", "1798170165.524"]
simulate:
  - caption: "The bucket: 1731 orders so far took at most 0.5 seconds. It counts the faster buckets' orders too."
    mark: {"le=0.5 bucket": {"count": info}}
  - caption: "After the #: one exemplar for this bucket, the latest order measured in it, with its trace ID."
    mark: {"le=0.5 bucket": {"exemplar labels": ok}}
  - caption: "Its own value, 0.31 s: between 0.25 and 0.5, so it is a slow order, and the trace ID points at one of them."
    mark: {"le=0.5 bucket": {"exemplar value": warn}}
```

```quiz
question: "Before Part 3's delay, front's 500 ms bucket line had a count but no exemplar. Why?"
choices:
  - text: "No order had taken between 250 and 500 ms yet, and an exemplar belongs to an order measured in the bucket's own range"
    correct: true
    why: "A bucket counts every faster order too, but its exemplar is an order that landed in it. Once orders took over 300 ms, the line got one."
  - text: "Prometheus wasn't started with exemplar storage yet"
    why: "The lines come from front's /metrics, before Prometheus stores anything. The 25 ms bucket's line had an exemplar at the same time."
  - text: "front adds exemplars only to orders that failed"
    why: "front adds one for every sampled order; the 25 ms bucket for `code=200` had one."
```

## Part 2 — The burn-rate alert

**Task 2.** On `obs`, write the rule file, check it, and make Prometheus read it:

```bash on:obs
cat > /etc/prometheus/rules/shop-slo.yml <<'YAML'
groups:
  - name: shop-latency-slo
    rules:
      - record: shop:order_slow_ratio:rate6m
        expr: 1 - sum(rate(shop_order_duration_seconds_bucket{le="0.25"}[6m])) / sum(rate(shop_order_duration_seconds_count[6m]))
      - record: shop:order_slow_ratio:rate30s
        expr: 1 - sum(rate(shop_order_duration_seconds_bucket{le="0.25"}[30s])) / sum(rate(shop_order_duration_seconds_count[30s]))
      - alert: ShopLatencyBudgetBurn
        expr: shop:order_slow_ratio:rate6m / 0.01 > 14.4 and shop:order_slow_ratio:rate30s / 0.01 > 14.4
        labels:
          severity: page
        annotations:
          summary: "Orders are using the latency budget {{ $value | humanize }} times too fast"
YAML
promtool check rules /etc/prometheus/rules/shop-slo.yml
kill -HUP $(pidof prometheus)
```

```text
Checking /etc/prometheus/rules/shop-slo.yml
  SUCCESS: 3 rules found
```

| Line | Meaning |
|---|---|
| `record: shop:order_slow_ratio:rate6m` | the SLI over the long window, kept as its own series |
| `sum(rate(...{le="0.25"}[6m]))` | orders per second at most 250 ms, over 6 minutes, every `code` added up |
| `... / 0.01 > 14.4` | the burn rate: the slow share divided by the 1% budget, above 14.4 |
| `and ... rate30s ...` | the short window must agree: the alert ends about 30 seconds after the problem does |
| `kill -HUP` | Prometheus reads its configuration and rules again on SIGHUP |

```show
title: "The rule file, read as the alert"
text: "Step through how the three rules turn front's histogram into a page."
simplifies: "The rules of Task 2; Prometheus evaluates them every 5 seconds here."
scene: {type: table, from: "trace-shop-exemplars: /etc/prometheus/rules/shop-slo.yml, Prometheus 2.52.0"}
tables:
  "shop-latency-slo":
    columns: [rule, computes]
    rows:
      - ["rate6m", "slow share, last 6 min"]
      - ["rate30s", "slow share, last 30 s"]
      - ["alert", "both / 0.01 > 14.4"]
simulate:
  - caption: "The long window: of the last 6 minutes' orders, the share over 250 ms. Read as a burn rate, divided by the 1% budget."
    mark: {"shop-latency-slo": {"rate6m": info}}
  - caption: "The short window, 1/12 of the long one: the same share over 30 seconds. It drops soon after the orders are fast again."
    mark: {"shop-latency-slo": {"rate30s": info}}
  - caption: "The alert needs both above 14.4: the long window says it's serious, the short one says it's still happening."
    mark: {"shop-latency-slo": {"alert": bad}}
```

**Task 3.** On `cli1`, start a steady trickle of orders, about five a second:

```bash on:cli1
orders --background
```

```quiz
question: "Why does the alert need the 30-second window above 14.4 as well as the 6-minute one?"
choices:
  - text: "So the page stops soon after the problem does: the short window falls as soon as orders are fast again, while the long one stays high for minutes"
    correct: true
    why: "The long window says the burn is serious; the short one, 1/12 of it, says it is still happening."
  - text: "So the page fires sooner: the short window crosses 14.4 first"
    why: "Both must be above 14.4, so the slower one decides. In Part 3 the short window was at 1 from the first reading, and the long window set the time."
  - text: "So a burst of slow orders lasting only 30 seconds pages on its own"
    why: "A short burst lifts the short window but not the 6-minute one past 14.4, so the `and` keeps it from paging."
```

## Part 3 — Make it page

**Task 4.** On `r1`, delay what it sends toward r2 by 150 ms. Each order's connection crosses that way twice, so every order now takes over 300 ms:

```bash on:r1
tc qdisc replace dev eth4 root netem delay 150ms
```

Then watch the SLI and the alert on `obs`, every few seconds:

```bash on:obs
curl -s 'http://127.0.0.1:9090/api/v1/query?query=shop:order_slow_ratio:rate6m' | jq -r '.data.result[0].value[1]'
curl -s http://127.0.0.1:9090/api/v1/alerts | jq -c '.data.alerts[] | {state, activeAt, value}'
```

In this lab's capture, with the delay added at 03:39:49 (r1's `date -u +%T` just before `tc`), the two commands ran in a loop about every 9 seconds, each reading printed with the time and the short window's share as well (cut where `...` stands):

```text
03:40:31 6m 0.04507888805409466 30s 1
03:40:40 6m 0.05954198473282446 30s 1
03:40:49 6m 0.0746500777604977 30s 1
03:40:59 6m 0.09083728278041081 30s 1
03:41:08 6m 0.09888357256778313 30s 1
...
03:41:33 6m 0.14238134887593668 30s 1
03:41:42 6m 0.16186440677966107 30s 1
{"state":"firing","activeAt":"2026-12-25T03:41:33.825906249Z","value":"1.6186440677966107e+01"}
...
03:42:09 6m 0.22192273135669371 30s 1
{"state":"firing","activeAt":"2026-12-25T03:41:33.825906249Z","value":"2.219227313566937e+01"}
```

| Time | slow share, 6 min | burn rate | alert |
|---|---|---|---|
| 03:40:31 | 0.045 | 4.5 | |
| 03:41:08 | 0.099 | 9.9 | |
| 03:41:33 | 0.142 | 14.2 | fires at 03:41:33.8 (`activeAt`) |
| 03:41:42 | 0.162 | 16.2 | firing |
| 03:42:09 | 0.222 | 22.2 | firing |

The short window's share was 1, every order slow, from the first reading on; the long window decided when the page fired, 104 seconds after the delay began. Prometheus had been running for about ten minutes by then (`/api/v1/status/runtimeinfo` gave its start as 03:29:51), so the 6-minute window was full of fast orders.

Had the shop kept the same number of orders a second, a 100% slow rate would have needed about 52 seconds to push the 6-minute share past 14.4% (52 / 360). It took twice that because the orders also came more slowly: `orders --background` waits for each answer before it sleeps 0.2 seconds and sends the next, so once every order takes over 300 ms, fewer arrive each second, and the slow ones fill the window's share more slowly. A Prometheus that has run for less than 6 minutes has less history in the window, and pages sooner.

```show
title: "The SLI climbing, the page firing"
text: "Step through Task 4's first two minutes: the delay goes on, the long window's slow share climbs, the alert fires."
simplifies: "Four readings from this lab's capture and the alert's activeAt."
scene:
  type: lanes
  from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"
  lanes: [{sli: "slow share 6 min"}, {page: "alert"}]
  slots: [{s0: "03:39:49"}, {s1: "03:40:31"}, {s2: "03:41:08"}, {s3: "03:41:33"}, {s4: "03:42:09"}]
start: {pins: {now: s0}}
simulate:
  - caption: "The delay goes on. Every order from now on takes over 300 ms, past the 250 ms objective."
    pins: {now: s0}
    mark: {sli.s0: {text: "delay on", tone: info}}
  - caption: "42 seconds in: 4.5% of the 6-minute window's orders were slow. A burn rate of 4.5: too fast, but under 14.4."
    pins: {now: s1}
    mark: {sli.s1: {text: "0.045", tone: warn}}
  - caption: "79 seconds in: 9.9%, a burn rate of 9.9. Still under 14.4."
    pins: {now: s2}
    mark: {sli.s2: {text: "0.099", tone: warn}}
  - caption: "104 seconds in, the rule's evaluation finds both windows above 14.4. The alert fires."
    pins: {now: s3}
    mark: {page.s3: {text: fires, tone: bad}}
  - caption: "140 seconds in: 22.2%, a burn rate of 22: at that pace a 30-day budget would last under a day and a half."
    pins: {now: s4}
    mark: {sli.s4: {text: "0.222", tone: bad}, page.s4: {text: firing, tone: bad}}
```

```quiz
question: "From the first reading, every order was slow. Why did the alert need 104 seconds to fire, not about 52?"
choices:
  - text: "Slow orders also came less often: the background orders wait for each answer, so the slow ones filled the 6-minute window's share more slowly"
    correct: true
    why: "The share is slow orders over all orders in the window. With fewer new orders a second, the fast ones already in the window weigh more for longer."
  - text: "The 30-second window took longer to climb"
    why: "The short window's share was 1 from the first reading on; the long window decided when the page fired."
  - text: "Prometheus evaluates the rules only once a minute"
    why: "In this lab it evaluates them every 5 seconds. The delay came from the window's arithmetic, not the evaluation."
```

## Part 4 — From the alert to one order

The alert says orders are slow. Now find one, from the metric itself.

**Task 5.** On `obs`, ask Prometheus for the exemplars of the last two minutes, pick one from a slow order at least 15 seconds old (so its trace has had time to reach Jaeger), and open its trace:

```bash on:obs
now=$(date +%s)
curl -s "http://127.0.0.1:9090/api/v1/query_exemplars?query=shop_order_duration_seconds_bucket&start=$((now - 120))&end=$now" |
  jq -c '.data[] | {le: .seriesLabels.le, n: (.exemplars | length), last: .exemplars[-1].value}'
tid=$(curl -s "http://127.0.0.1:9090/api/v1/query_exemplars?query=shop_order_duration_seconds_bucket&start=$((now - 120))&end=$now" |
  jq -r '[.data[].exemplars[] | select((.value | tonumber) > 0.25 and .timestamp < now - 15)][-1].labels.trace_id')
echo $tid
curl -s "http://127.0.0.1:16686/api/v3/traces/$tid" | jq -c '.result.resourceSpans[] |
  {svc: (.resource.attributes[] | select(.key == "service.name") | .value.stringValue),
   spans: [.scopeSpans[].spans[] | {name, ms: (((.endTimeUnixNano | tonumber) - (.startTimeUnixNano | tonumber)) / 1e6)}]}'
```

In this lab's capture:

```text
{"le":"0.5","n":18,"last":"0.30977740099842777"}
{"le":"0.5","n":10,"last":"0.30679032699845266"}
1f166053c27fe2aee31dd829937b05d8
{"svc":"front","spans":[{"name":"GET /stock","ms":306.552832},{"name":"GET /order","ms":306.674944}]}
{"svc":"back","spans":[{"name":"reserve stock","ms":4.310016},{"name":"GET /stock","ms":4.450048}]}
```

The exemplar picked was `1f166053c27fe2aee31dd829937b05d8`, and its trace had four spans: on front, `GET /order` 306.7 ms and its call `GET /stock` 306.6 ms; on back, `GET /stock` 4.5 ms and `reserve stock` 4.3 ms. For this run cli1's background orders had been stopped 20 seconds before, so that the log lines below belong to the same exemplar; the same command run while the orders still flowed picked `70db52d11cdc5f1acc259709328270a0`, with front's spans at 307.4 and 307.2 ms and back's at 4.9 and 4.8 ms.


| Part | Meaning |
|---|---|
| `query_exemplars?query=...&start=&end=` | every exemplar Prometheus holds for the matching series in that time range |
| `seriesLabels.le` | the bucket the exemplar belongs to; each scrape brings at most one per bucket |
| `select(... > 0.25 ...)` | only exemplars of orders over the objective's 250 ms |
| `/api/v3/traces/<id>` | Jaeger's API: the whole trace, every service's spans |

The first command lists, per bucket, how many exemplars Prometheus holds and the newest one's value: since the delay, the new ones land in the 500 ms bucket, one series for orders answered 200 and one for 502 (the listing doesn't print the `code` label). The trace of `1f166053...` reads like `trace-shop-slow-hop`'s: front waited 307 ms for back, back worked 4.5 ms. The time was between them.

Then find what both services logged about this order, by the same ID (yours will differ):

```bash on:front
grep 1f166053c27fe2aee31dd829937b05d8 /var/log/shop/front.log
```

```bash on:back
grep 1f166053c27fe2aee31dd829937b05d8 /var/log/shop/back.log
```

Each finds one line, written by the code while it handled that order. In the capture:

```text
2026-12-25 03:43:39,198 order item=156 code=502 ms=306.8 sampled=1 trace_id=1f166053c27fe2aee31dd829937b05d8 span_id=435d59210b043c71
```

```text
2026-12-25 03:43:39,197 stock code=500 trace_id=1f166053c27fe2aee31dd829937b05d8 span_id=9c7b300d5946c8e3
```

The item, the answer and the time, joined to the trace by its ID. This slow order was also one of back's failed lookups (`stock code=500`), so front answered 502: the exemplar came from the `code="502"` series. An order that succeeded logs `code=200` on both.


Alert, metric, exemplar, trace, logs: one order, followed through all three signals by one ID.

```show
title: "From the page to one order's log lines"
text: "Step through Task 5: each hop uses the identifier the last one gave."
simplifies: "One exemplar and its order, from this lab's capture."
scene:
  type: ladder
  from: "trace-shop capture, Dec 25: trace 1f166053... (dispatch 20261224-181641-build-obs-tracing)"
  parties: [{you: "on-call"}, {prom: "Prometheus"}, {jae: "Jaeger"}, {logs: "front, back logs"}]
simulate:
  - caption: "The page: ShopLatencyBudgetBurn; in the capture its summary read 'Orders are using the latency budget 25.56 times too fast'. It names the metric, not an order."
    mark: {prom: {text: firing, tone: bad}}
  - caption: "Ask for the histogram's exemplars over 250 ms: since the delay they are in the 500 ms bucket. One of them names trace 1f166053..."
    send: [{from: you, to: prom, label: "query_exemplars"}, {from: prom, to: you, label: "le=0.5: trace_id 1f166053..."}]
  - caption: "Open that trace: front's call to back took 307 ms, back's own span 4.5 ms. The time is between the two services."
    send: [{from: you, to: jae, label: "GET /api/v3/traces/1f166053..."}, {from: jae, to: you, label: "4 spans"}]
    mark: {jae: {text: "307 ms, back 4.5 ms", tone: warn}}
  - caption: "The same ID finds both services' log lines: the item, the answer and the time. From here, slow-hop's method finds the link."
    send: [{from: you, to: logs, label: "grep 1f166053..."}]
    mark: {logs: {text: "2 lines", tone: info}}
```

```quiz
question: "In this lab the Collector keeps every trace slower than 200 ms and one in ten of the rest. You pick an exemplar from the 25 ms bucket and Jaeger answers that it has no such trace. Why?"
choices:
  - text: "The order was fast and not among the one in ten the tail sampler kept: the exemplar's trace ID was real, but its trace was dropped at the Collector"
    correct: true
    why: "front adds an exemplar for every order it records; the tail sampler decides later, in the Collector. Exemplars of slow orders always have a trace here, since the slow policy keeps them."
  - text: "Prometheus makes up trace IDs for the fast buckets"
    why: "Every exemplar's trace ID is one front.py measured; Prometheus only stores it."
  - text: "Jaeger keeps only traces with errors"
    why: "Jaeger stores whatever the Collector sends it. The decision was the Collector's."
```

## Summary

- You built the path an on-call engineer follows: an alert on a metric, an exemplar, one order's trace, and the log lines both services wrote about it. One trace ID joins the last three.
- The indicator comes from a histogram: the share of orders over 250 ms is one minus the rate of the 250 ms bucket over the rate of all orders.
- The burn rate is that share divided by the 1% the objective allows. The page fires above 14.4, and only while both windows are above it.
- The long window decides when the page starts, here 104 seconds after every order turned slow. The short window ends it soon after the problem does.
- Exemplars show only in the OpenMetrics format, at most one per bucket, and Prometheus keeps them only when exemplar storage is turned on.
- An exemplar points at an order the histogram already counted. It changes nothing in the count, the sum or the burn rate.
- The exemplar's trace showed front waiting 307 ms for back while back worked 4.5 ms, so the time was between the services.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service Level Objective (SLO) | A target for how well a service works over a window of time; here 99% of orders within 250 ms | Concepts for this lab |
| Service Level Indicator (SLI) | The measurement the objective is set on; here the share of orders slower than 250 ms | Concepts for this lab |
| Error budget | What the objective allows to go wrong: 1% slow orders | Concepts for this lab |
| Burn rate | How fast the budget is used, relative to the objective; 1 uses exactly the whole budget over its window | Concepts for this lab |
| Long window, short window | The two spans of time an alert checks: 6 minutes and 30 seconds in this lab | Concepts for this lab |
| Exemplar | A recorded value with the trace context it was measured in | Concepts for this lab |
| Exemplar storage | The fixed-size buffer in memory where Prometheus keeps exemplars | Part 1 — Prometheus, with exemplars |
| Recording rule | A query whose result Prometheus keeps as its own series; here the slow share over each window | Part 2 — The burn-rate alert |
| Firing | The state of an alert whose condition holds | Part 3 — Make it page |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check trace-shop-exemplars
```

## Security lens

- **What the path needs:** an on-call engineer who can read metrics, traces and logs of the same service. Keep the three stores' access aligned, or the path breaks at the first one they can't open.
- **What exemplars expose:** a trace ID in a metric is harmless on its own, but it is a key to everything stored under it. Treat access to exemplars like access to the traces.
- **What an attacker could do:** a burn-rate page also fires when a flood of requests makes a service slow. The trace of a slow request then shows where they queued; the logs, by the trace ID, show who sent them.

## Further consideration

1. With 6-minute and 30-second windows the alert fired 104 seconds after the delay. Real burn-rate alerts use windows of an hour and 5 minutes: why, and what would they miss with a 30-second short window alone?
2. front adds an exemplar only when its trace is sampled. With `trace-shop-sampling`'s head sampler at 10%, how many of a bucket's exemplars would point at a trace Jaeger has?
3. back's log line has the trace ID but no order item. What would you add to back's log line, or to its span, to answer "which item was slow?" without front's log?

## Reference

- [Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/): burn rate, the multiwindow, multi-burn-rate alert, Table 5-8 (Part 2).
- [OpenTelemetry metrics data model](https://opentelemetry.io/docs/specs/otel/metrics/data-model/): exemplars (Concepts).
- [OpenMetrics](https://github.com/prometheus/OpenMetrics/blob/main/specification/OpenMetrics.md): exemplars on histogram buckets (Part 1).
- [Prometheus feature flags](https://prometheus.io/docs/prometheus/latest/feature_flags/): exemplar storage (Part 1); [HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): `query_exemplars` (Part 4).
- [Jaeger APIs](https://www.jaegertracing.io/docs/latest/architecture/apis/): `/api/v3/` on port 16686 (Part 4).
