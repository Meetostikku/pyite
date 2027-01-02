# Stand up Prometheus and Grafana

## Introduction

**What you build.** Routers keep counters: bytes in and out of each interface, errors, drops.
The counters only help if something reads them often and keeps them over time. This lab starts that
collecting half of a monitoring stack: Prometheus, which pulls the counters from every router every few
seconds and stores them, and Grafana, which draws them. The `auto-observability-primer` lesson tells how
Prometheus, Alertmanager and Grafana came to be; here is the part of that story behind the collecting.

**Where it came from.** Prometheus's design was influenced by Google's Borgmon. Google's Site Reliability Engineering (SRE) book describes it: it also fetches a page of variables from each target over the Hypertext Transfer Protocol (HTTP) ([Wikipedia: Prometheus (software)](https://en.wikipedia.org/wiki/Prometheus_(software)); [SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).
The page a target publishes has its own history: its documentation dates the text format's inception to April 2014 ([Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)), months before SoundCloud announced Prometheus in public in January 2015 ([Volz and Rabenstein, 2015](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud)).

**Where it's used today.** The same page format is what Kubernetes' own components publish on `/metrics`,
and the Kubernetes documentation suggests a Prometheus server to gather them in production
([Kubernetes: Metrics for system components](https://kubernetes.io/docs/concepts/cluster-administration/system-metrics/)).

**Where this lab fits.** This is the first lab of the Observability with Prometheus and Grafana series,
after the `auto-observability-primer` reading. Everything later runs on the stack you start here:
`auto-observability-promql` queries it, `auto-observability-exporter` adds an exporter of your own,
`auto-observability-dashboards` keeps a dashboard as code, and `auto-observability-alerts` adds alerts.

## Before you start

- `auto-telemetry-frr`: scraping one exporter with Prometheus, and pull compared with push, where the router streams its Border Gateway Protocol (BGP) state over BGP Monitoring Protocol (BMP).
- `ospf-adjacencies-hellos` and `bgp-reading-ibgp-and-best-path` (optional): the protocols the routers run. Here they only have to be up.
- Everyday Linux shell use: pipes, writing a file from the shell, and running a program in the background.

## Scenario

Three FRRouting (FRR) routers, `r1`, `r2` and `r3`, run Open Shortest Path First (OSPF) and internal BGP (iBGP) in Autonomous System (AS) 65000. Each router already runs `node_exporter`, a small program that publishes the router's Linux interface counters on its loopback, port 9100. Nobody is collecting them. The `monitor` host has Prometheus, Grafana and Alertmanager installed, none of them running.

In this lab you start Prometheus so it collects all three routers every 5 seconds, learn to read what it collects, and start Grafana on top of it. The rest of the series builds on this stack: queries (lab 2), your own exporter (lab 3), dashboards (lab 4) and alerts (lab 5).

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `monitor` | Prometheus `127.0.0.1:9090`, Grafana `127.0.0.1:3000`, helpers `prom` and `gapi` | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | FRR, `node_exporter` on `10.255.0.1:9100` | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `r2`; `eth2` `10.0.2.0/31` → `r3`; `eth3` `192.168.1.1/24` → `monitor` |
| `r2` | FRR, `node_exporter` on `10.255.0.2:9100` | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `r1`; `eth2` `10.0.3.0/31` → `r3` |
| `r3` | FRR, `node_exporter` on `10.255.0.3:9100` | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `r1`; `eth2` `10.0.3.1/31` → `r2` |

Each router originates one customer prefix in BGP (`172.16.1.0/24`, `172.16.2.0/24`, `172.16.3.0/24`), so there is protocol state to watch later in the series.

## Concepts for this lab

### Observability in one picture

A network you can't see is a network you debug by guessing. **Monitoring** answers questions you already know to ask ("is the link up?"). **Observability** is having enough numbers, kept over time, to answer questions you didn't plan for ("why was r1 slow at 03:12?"). This series builds the most common open-source stack for it:

- **Exporters** sit next to the thing being measured and publish its numbers as a plain-text web page. `node_exporter` publishes Linux numbers; in lab 3 you write one for FRR.
- **Prometheus** fetches (*scrapes*) every exporter on a timer and stores each number with a timestamp in its **time series database (TSDB)** on disk. It answers questions in its own query language, the Prometheus Query Language (PromQL).
- **Grafana** stores no measurements at all. It asks Prometheus and draws the answers as dashboards.
- **Alertmanager** (lab 5) receives alerts that Prometheus raises and decides who to tell.

```mermaid
flowchart LR
  NE["node_exporter<br/>r1, r2, r3 :9100"] -->|scraped every 5 s| P["Prometheus<br/>monitor :9090"]
  P -->|PromQL| G["Grafana<br/>monitor :3000"]
  P -->|alerts| A["Alertmanager<br/>monitor :9093"]
```

### Pull, not push

Prometheus *pulls*: it opens a HyperText Transfer Protocol (HTTP) connection to each target and asks `GET /metrics`. The older Simple Network Management Protocol (SNMP) polling works the same way, only every 5 minutes instead of every few seconds.

The Prometheus Frequently Asked Questions (FAQ) page gives three reasons to pull: you can start extra monitoring instances as needed, such as on a laptop while developing changes; you can more easily and reliably tell if a target is down; and you can inspect a target's health with a web browser. The FAQ calls pulling only slightly better than pushing ([Prometheus FAQ](https://prometheus.io/docs/introduction/faq/)).

Pull has a useful side effect. If a target doesn't answer, Prometheus knows at once, and records it as `up = 0`. The trade-off is that Prometheus must be able to reach every target over the network, and short-lived batch jobs that exit before a scrape arrives need an intermediary such as the Pushgateway, which jobs push to and Prometheus scrapes.

Prometheus also keeps its storage on local disk rather than a distributed cluster. The overview says each server is standalone, not depending on network storage or other remote services, so you can rely on it when other parts of your infrastructure are broken ([Prometheus: overview](https://prometheus.io/docs/introduction/overview/)).

<details class="deeper"><summary>Going deeper: a web page, not SNMP</summary>

Google's SRE chapter notes a tension between Borgmon's pages, called varz, and SNMP. SNMP is designed to need very little from the transport and to keep working when most other network applications fail; scraping a web page over HTTP seems at odds with that principle. The chapter says experience shows this is rarely an issue, because the monitoring system is built to survive network and machine failures, and a failed collection is itself a signal that alerting rules can use ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

</details>

### The exposition format and the data model

An exporter's page is the **exposition format**: one line per number. The text format is human-readable, easy to assemble and readable line by line, according to the Prometheus exposition format documentation, so you can read an exporter's output yourself. Prometheus also supports a binary protobuf format, which is not human readable ([Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)).

```text
# HELP node_network_receive_bytes_total Network device statistic receive_bytes.
# TYPE node_network_receive_bytes_total counter
node_network_receive_bytes_total{device="eth1"} 6858
```

Each line carries three parts, and every part has a specific job in the time series database:

- **Metric name** (`node_network_receive_bytes_total`): what is measured. By convention it names the subsystem first and the unit last (`_bytes`, `_seconds`), and a counter ends in `_total`.
- **Labels** (`device="eth1"`): which one. Each distinct set of labels is its own **time series**. `eth1`, `eth2` and `eth3` on `r1` are three series of one metric. Because identity is key-value labels rather than one hierarchical name, a query can select or aggregate on any label without renaming the metric.
- **Value**: a 64-bit floating-point number. There is no timestamp on the line here: the format allows an optional one, but the exporter guidelines say to let Prometheus set it, and each stored sample carries a millisecond-precision timestamp ([Prometheus: data model](https://prometheus.io/docs/concepts/data_model/)).

Prometheus adds two labels of its own to everything it stores: `job` (the name of the scrape job) and `instance` (the target's `host:port`). You can add more per target, as you will in Task 1. The name itself is stored as one more label, `__name__`, which is why the `prom` helper prints it next to the others.

<details class="deeper"><summary>Going deeper: what Prometheus does with each scrape, and how it stores it</summary>

**After the GET.** For each target, every `scrape_interval` Prometheus sends the request, waits at
most `scrape_timeout` (10 s by default, never longer than the interval), parses the page, applies
the job's **metric relabeling** rules (`metric_relabel_configs`: rename, drop or add labels, or
drop whole series before they are stored), attaches `job`, `instance` and your target labels, and stamps every sample with
the time the scrape started. It also writes `up`, `scrape_duration_seconds` and
`scrape_samples_scraped` for the target. A series that was in the last scrape but not this one
gets a **staleness marker**, so graphs stop drawing it instead of repeating the last value.

**On disk.** New samples go to an in-memory **head block** and, for crash safety, to a
write-ahead log (WAL) under `--storage.tsdb.path`. Every two hours the head is cut into an
immutable block on disk; background compaction merges small blocks into larger ones. Samples are
compressed with delta-of-delta timestamps and XOR-encoded values (the technique Facebook engineers
published as Gorilla, [Pelkonen et al., 2015](https://www.vldb.org/pvldb/vol8/p1816-teller.pdf); a comment in
Prometheus's encoder notes where its millisecond timestamps differ from Gorilla's), about 1 to 2 bytes per
sample ([Prometheus: storage](https://prometheus.io/docs/prometheus/latest/storage/)). By default data is kept for 15 days
(`--storage.tsdb.retention.time`).

**Where this storage came from.** This layout dates from Prometheus 2.0. Fabian Reinartz's announcement
explains the problem it answered: as environments such as
Kubernetes made monitored targets more dynamic, the 1.x storage needed careful tuning for its load, and
users were bound to hit hard limits. In early 2017 a new time series database began as an experiment, was stabilized
over six months, and shipped in Prometheus 2.0 on 8 November 2017 ([Announcing Prometheus 2.0](https://prometheus.io/blog/2017/11/08/announcing-prometheus-2-0/)).

**Cardinality** is the number of distinct series, and it, not the number of samples, is what costs
memory. Each new label value is a new series: a label holding a customer's Internet Protocol (IP) address or a
timestamp would create millions. Keep label values to small, known sets (router names, interface
names).

</details>

### Counters, gauges and histograms

Choosing the wrong math for a metric produces convincing but wrong graphs: reading a counter raw hides traffic speed, while taking the rate of a gauge turns every normal dip into a false counter reset. The `# TYPE` line says how to read a number:

| Type | Behavior | Example in this lab | What you do with it |
|---|---|---|---|
| **counter** | only goes up (resets to 0 when the process restarts) | `node_network_receive_bytes_total` | look at its rate of change, never its raw value |
| **gauge** | goes up and down | `node_network_up`, `node_network_mtu_bytes` | read it as it is |
| **histogram** | a set of counters, one per bucket | `prometheus_http_request_duration_seconds` | estimate percentiles |

A **histogram** counts observations into buckets labeled `le` ("less than or equal"). Each bucket is cumulative: `le="0.2"` includes everything in `le="0.1"`. It also keeps `_sum` and `_count`, so `_sum / _count` is the average. You will meet a real one in Part 2.

Why cumulative counts instead of pre-computed averages or percentiles? Because you can add cumulative bucket counts across ten routers and then compute the fleet-wide 95th percentile (the value 95% of the measurements are at or below), whereas averaging ten separate percentiles is mathematically invalid.

### Reaching the web pages

Grafana and Prometheus both have browser interfaces, and PYITE opens them in a new browser tab: click `monitor` in the topology and use its **Web pages** buttons, or the **Open Grafana ↗** buttons in this workbook (grayed until the lab runs). The tasks still work through their **HTTP Application Programming Interfaces (APIs)** with `curl` on `monitor`, and that is not a detour: the browser pages call exactly these APIs, and the APIs are what you automate. The browser is where you look; the API is what you script.

Two helpers on `monitor` keep the commands short: `prom '<query>'` asks Prometheus and prints `labels  value` lines; `gapi <path>` calls Grafana's API as the lab's admin user.

## Part 1 — Scraping the routers

### What one scrape returns

Fetch `r1`'s page once by hand, as Prometheus is about to do every 5 seconds:

```bash on:monitor
curl -s http://10.255.0.1:9100/metrics | grep -v '^#' | wc -l
curl -s http://10.255.0.1:9100/metrics | grep -E 'node_network_(receive_bytes_total|up|mtu_bytes|carrier_changes_total)' | grep -E 'TYPE|eth1'
```

```text
162
# TYPE node_network_carrier_changes_total counter
node_network_carrier_changes_total{device="eth1"} 2
# TYPE node_network_mtu_bytes gauge
node_network_mtu_bytes{device="eth1"} 1500
# TYPE node_network_receive_bytes_total counter
node_network_receive_bytes_total{device="eth1"} 6858
# TYPE node_network_up gauge
node_network_up{device="eth1"} 1
```

The page holds 162 samples. That is small because `node_exporter` here runs only its network collectors, and it leaves out `lo` and the management interface `eth0`.

Your count may be 290 instead. Run `ip -br link` on `r1`: if it also lists `gre0`, `gretap0`, `erspan0` and `tunl0`, each adds 32 samples. The kernel adds these idle tunnel devices to every node once any lab has loaded its tunnel modules.

Two things to notice. First, `carrier_changes_total` is a counter: it goes up by one every time the link loses or regains carrier, so it detects flaps (a link that goes down and comes back). Second, every scrape of the three routers crosses `monitor–r1`, the only link into the monitoring Local Area Network (LAN) `192.168.1.0/24`.

```show
title: One scrape cycle, every 5 seconds
text: "Live once Task 1 starts Prometheus: scrapes (Transmission Control Protocol (TCP) port 9100) cross monitor–r1, the one link into the monitoring Local Area Network (LAN). Simulate walks one cycle."
live:
  link: monitor:eth1
  filter: tcp port 9100
  label: "scrape"
  color: "#1c7ed6"
tables:
  "monitor: targets":
    columns: [target, health]
    rows:
      - ["r1 :9100", unknown]
      - ["r2 :9100", unknown]
      - ["r3 :9100", unknown]
simulate:
  - caption: "The scrape timer fires. Prometheus sends GET /metrics to r1's loopback; r1 is one hop away."
    send:
      - {from: monitor, to: r1, label: "GET /metrics", color: "#1c7ed6"}
  - caption: "r1's node_exporter reads the kernel's interface counters at that moment and answers with 162 samples. Prometheus stamps them with its own clock and writes up=1."
    send:
      - {from: r1, to: monitor, label: "162 samples", color: "#2b8a3e"}
    tables: {"monitor: targets": {set: [["r1 :9100", "up (2 ms)"]]}}
  - caption: "The same for r2: the request is routed through r1, because monitor's only link is monitor–r1."
    send:
      - {path: [monitor, r1, r2], label: "GET /metrics", color: "#1c7ed6"}
      - {path: [r2, r1, monitor], label: "samples", color: "#2b8a3e", at: 1.4}
    tables: {"monitor: targets": {set: [["r2 :9100", "up (3 ms)"]]}}
  - caption: "And r3. Five seconds later the whole cycle starts again, whether or not a single counter moved."
    send:
      - {path: [monitor, r1, r3], label: "GET /metrics", color: "#1c7ed6"}
      - {path: [r3, r1, monitor], label: "samples", color: "#2b8a3e", at: 1.4}
    tables: {"monitor: targets": {set: [["r3 :9100", "up (3 ms)"]]}}
  - caption: "If a router stopped answering, its scrape would fail and Prometheus would write up=0 for it: silence is visible."
    ports: {r1:eth2: {text: "no answer?", tone: warn}}
    tables: {"monitor: targets": {set: [["r3 :9100", "down → up=0"]]}}
```

### Scrape jobs and target labels

Prometheus reads one YAML Ain't Markup Language (YAML) file, `prometheus.yml`. A **job** is a named list of targets scraped the same way. Each `static_configs` entry can attach **target labels**, which land on every series from that target. Because the router label is attached in Prometheus's scrape configuration rather than inside each exporter, the exporter itself needs to know nothing about which router it runs on, and one central file holds the names. A `router` label is also far easier to query and read than `instance="10.255.0.2:9100"`.

**Predict:** Prometheus also scrapes itself in the file below. When you list the targets, how many will there be, and which one will have no `router` label?

**Task 1.** On `monitor`, write `/etc/prometheus/prometheus.yml` with a 5-second scrape interval and two jobs: `prometheus` (itself, `127.0.0.1:9090`) and `routers` (the three `node_exporter`s, each with its `router` label). Start Prometheus and list its targets.

```bash on:monitor
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
  - job_name: routers
    static_configs:
      - targets: ['10.255.0.1:9100']
        labels: {router: r1}
      - targets: ['10.255.0.2:9100']
        labels: {router: r2}
      - targets: ['10.255.0.3:9100']
        labels: {router: r3}
YML
prometheus --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus \
  --web.listen-address=127.0.0.1:9090 >/var/log/prometheus.log 2>&1 &
sleep 12
curl -s http://127.0.0.1:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job)  \(.labels.router // "-")  \(.scrapeUrl)  \(.health)  \(.lastScrapeDuration)"'
prom up
```

```text
prometheus  -  http://127.0.0.1:9090/metrics  up  0.002216625
routers  r1  http://10.255.0.1:9100/metrics  up  0.001999667
routers  r2  http://10.255.0.2:9100/metrics  up  0.00294125
routers  r3  http://10.255.0.3:9100/metrics  up  0.002832875
__name__=up instance=10.255.0.1:9100 job=routers router=r1  1
__name__=up instance=127.0.0.1:9090 job=prometheus  1
__name__=up instance=10.255.0.2:9100 job=routers router=r2  1
__name__=up instance=10.255.0.3:9100 job=routers router=r3  1
```

This is the **targets page** of the web interface, as data. Each line is one target: its job, its `router` label, the Uniform Resource Locator (URL) scraped, `health`, and how long the last scrape took (a few milliseconds). The **Prometheus scrape targets** test in **Tests** prints the same list with `lastError`, the first place to look when a target is `down`.

### What happened

Four targets, and the `prometheus` job has no `router` label because you gave it none.

`up` is not something any exporter published: Prometheus writes it for every target after every scrape, 1 if the scrape worked and 0 if it didn't. That makes "is my monitoring itself working?" one query.

`monitor` reaches `r2` and `r3` only because `r1` advertises the monitoring LAN `192.168.1.0/24` into OSPF; if OSPF broke, the scrapes would fail and `up` would say so. The monitoring path shares fate with the network it monitors, which is why large networks give it a separate management network.

**In the browser.** [Open Prometheus](web:monitor:9090) and choose **Status → Targets**: the same four targets, each with its labels, its last scrape and its duration, refreshed as you watch. Type `up` in the query box and press **Execute** for the four series from `prom up`.

> **Think about it:** with a 5-second scrape interval, what is the shortest link flap `node_network_up` can miss entirely? Which counter in the first output would still catch it?

```quiz
question: "Where does the up metric come from?"
choices:
  - text: "Prometheus writes it for every target after every scrape: 1 if the scrape worked, 0 if not"
    correct: true
    why: "No exporter publishes up; that's why it can tell you when an exporter is unreachable."
  - text: "node_exporter publishes it on each router"
    why: "A dead exporter couldn't publish anything, so up has to come from Prometheus."
  - text: "Grafana computes it from the other metrics"
    why: "Grafana only queries; up already exists in Prometheus."
```

```quiz
question: "OSPF breaks between r1 and r2. What happens to Prometheus's view of r2?"
choices:
  - text: "The scrape fails and up{router=\"r2\"} becomes 0, because monitor reaches r2 through the routed network"
    correct: true
    why: "The monitoring path shares fate with the network it monitors, unless it has its own management network."
  - text: "Nothing, because monitor connects to every router directly"
    why: "monitor connects to r1 only; r2 and r3 are reached through OSPF."
  - text: "Prometheus keeps the last values and marks them fresh"
    why: "A failed scrape is recorded as up 0; no new samples arrive."
```

## Part 2 — Reading a histogram

Counters and gauges are one number each. A latency can't be summed up in one number: if 99 requests finish in 2 milliseconds and 1 stalls for 10 seconds, the average is roughly 100 milliseconds and hides the timeout completely. A **histogram** keeps the shape of the distribution so you can see tail latency. Prometheus measures its own HTTP handlers with one.

**Predict:** Prometheus has answered its own scrape of `/metrics` a couple of times by now, each in a few milliseconds. Which buckets of the histogram below will hold those requests: only the smallest, or all of them?

Look at the handler that serves `/metrics`:

```bash on:monitor
curl -s http://127.0.0.1:9090/metrics | grep prometheus_http_request_duration_seconds | grep -E 'TYPE|handler="/metrics"'
```

```text
# TYPE prometheus_http_request_duration_seconds histogram
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="0.1"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="0.2"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="0.4"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="1"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="3"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="8"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="20"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="60"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="120"} 2
prometheus_http_request_duration_seconds_bucket{handler="/metrics",le="+Inf"} 2
prometheus_http_request_duration_seconds_sum{handler="/metrics"} 0.003079042
prometheus_http_request_duration_seconds_count{handler="/metrics"} 2
```

<details class="deeper"><summary>Going deeper: histograms, summaries and percentiles</summary>

Prometheus has a fourth type, the **summary**, which also measures latencies but computes the
quantiles (for example the 0.95 quantile, the 95th percentile) inside the program and exports them
directly. The choice matters:

| | Histogram | Summary |
|---|---|---|
| Quantile computed | in Prometheus, at query time (`histogram_quantile`) | in the program, before export |
| Can be added up across routers | yes: sum the bucket rates, then compute | no: percentiles don't add |
| Accuracy | limited by bucket edges | error configurable, generally very low, for that one process |
| Choose quantile later | yes | no, fixed when the program was written |

For a fleet, histograms win: "the 95th percentile across all routers" is a sum of buckets followed
by one quantile calculation, which summaries can't give you. The cost is the bucket edges:
`histogram_quantile` assumes values are spread evenly inside a bucket, so with buckets at 0.1 and
0.2 seconds it can only say "somewhere in between". Newer Prometheus versions also offer **native
histograms**, which choose exponentially spaced buckets automatically and store them as one series.

</details>

```mermaid
flowchart LR
  R["a request taking 0.0015 s"] --> B1["le=0.1 +1"]
  R --> B2["le=0.2 +1"]
  R --> B3["… every bucket up to +Inf +1"]
  R --> S["_sum +0.0015, _count +1"]
```

```show
title: How a histogram counts requests
text: "The /metrics handler's histogram from this lab's run: one counter per bucket edge (le), plus _sum and _count."
simplifies: "The metric name, prometheus_http_request_duration_seconds, and its handler label are left out of each row."
scene:
  type: table
  from: "auto-observability-stack, Part 2 curl of Prometheus's own /metrics in this README"
tables:
  "handler=\"/metrics\"":
    columns: [series, value]
    rows:
      - ['_bucket{le="0.1"}', "2"]
      - ['_bucket{le="0.2"}', "2"]
      - ['_bucket{le="0.4"}', "2"]
      - ['_bucket{le="1"}', "2"]
      - ['_bucket{le="3"}', "2"]
      - ['_bucket{le="8"}', "2"]
      - ['_bucket{le="20"}', "2"]
      - ['_bucket{le="60"}', "2"]
      - ['_bucket{le="120"}', "2"]
      - ['_bucket{le="+Inf"}', "2"]
      - [_sum, "0.003079042"]
      - [_count, "2"]
simulate:
  - caption: "Prometheus has answered two scrapes of its own /metrics. Both took less than 0.1 s, so the smallest bucket, le=\"0.1\" (at or under 0.1 s), counts 2."
    mark: {"handler=\"/metrics\"": {'_bucket{le="0.1"}': ok}}
  - caption: "Buckets are cumulative: a request at or under 0.1 s is also at or under 0.2 s, 1 s and 120 s. So every larger bucket counts the same 2."
    mark: {"handler=\"/metrics\"": {'_bucket{le="0.2"}': info, '_bucket{le="1"}': info, '_bucket{le="120"}': info}}
  - caption: "The +Inf bucket holds every request, so it always equals _count."
    mark: {"handler=\"/metrics\"": {'_bucket{le="+Inf"}': ok, _count: ok}}
  - caption: "_sum adds the durations: 0.003079042 s for two requests, about 1.5 ms each. A slow request would raise the larger buckets but not le=\"0.1\": that gap is what histogram_quantile() reads."
    mark: {"handler=\"/metrics\"": {_sum: info}}
```

### What happened

Two requests so far (`_count` = 2) took 3 milliseconds together (`_sum`), so the average is 1.5 ms. Both fell in the smallest bucket, `le="0.1"`, and therefore in every larger one too: buckets are cumulative, and `+Inf` always equals `_count`. Every line is a counter, so in lab 2 the same `rate()` you use on interface bytes works here, and `histogram_quantile()` turns bucket rates into "95% of requests took less than X". The buckets are fixed when the program is written, so a histogram is only as precise as its bucket edges.

```quiz
question: "Two requests, both in the le=\"0.1\" bucket. What does the le=\"1\" bucket show?"
choices:
  - text: "2, because buckets are cumulative: each counts every request at or below its edge"
    correct: true
    why: "Anything at or under 0.1 s is also at or under 1 s; +Inf always equals _count."
  - text: "0, because both requests are already in the smaller bucket"
    why: "Buckets aren't exclusive ranges in Prometheus; they're cumulative counts."
  - text: "1, half of the requests"
    why: "Both requests were under 0.1 s, so both are under 1 s too."
```

```quiz
question: "Why is a histogram's quantile only as precise as its bucket edges?"
choices:
  - text: "It records only how many requests fell under each fixed edge, not the exact durations"
    correct: true
    why: "histogram_quantile interpolates inside a bucket, so it can't be more precise than the bucket."
  - text: "Because Prometheus rounds every value to one decimal"
    why: "_sum keeps exact totals; the loss comes from bucketing individual requests."
  - text: "Because buckets reset every scrape"
    why: "They are counters and only grow; the precision limit is the edges."
```

## Part 3 — Grafana on top

Grafana keeps no measurements. It keeps **data sources** (where to ask), **dashboards** (what to ask and how to draw it) and users. Keeping visualization separate from storage means you never pay to duplicate time series, and one Grafana server can draw Prometheus metrics beside logs or Structured Query Language (SQL) tables. Every panel you will build in lab 4 becomes a PromQL query sent to Prometheus at the moment someone looks at it.

You could add the data source with a click or an API call, but then it lives only in Grafana's database: if the server is rebuilt, the setup vanishes, and nobody can review who changed a URL or timeout. **Provisioning** is the alternative: Grafana reads YAML files from `/etc/grafana/provisioning/` at start-up and creates what they describe ([Grafana: provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/)). A file can go in version control and be reviewed; a click can't.

```mermaid
sequenceDiagram
  participant U as you (gapi)
  participant G as Grafana :3000
  participant P as Prometheus :9090
  U->>G: GET /api/datasources/uid/prom/health
  G->>P: GET /api/v1/query (test query)
  P-->>G: success
  G-->>U: status OK
```

**Predict:** Grafana's admin password comes from `/etc/grafana/grafana.ini`, a file the lab wrote. If you started Grafana before writing the data source file, would the data source appear on its own a minute later?

**Task 2.** Provision Prometheus as Grafana's default data source with the fixed identifier (`uid`) `prom`, start Grafana, and ask Grafana to test the data source.

```bash on:monitor
cat > /etc/grafana/provisioning/datasources/prometheus.yaml <<'YML'
apiVersion: 1
datasources:
  - name: Prometheus
    uid: prom
    type: prometheus
    access: proxy
    url: http://127.0.0.1:9090
    isDefault: true
YML
grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &
sleep 10
gapi /api/health; echo
gapi /api/datasources/uid/prom/health; echo
gapi /api/datasources/proxy/uid/prom/api/v1/query --get --data-urlencode 'query=up{job="routers"}' | jq -c '.data.result[] | [.metric.router, .value[1]]'
```

```text
{
  "commit": "14063e87062",
  "database": "ok",
  "version": "11.0.8"
}
{"details":{"application":"Prometheus","features":{"rulerApiEnabled":false}},"message":"Successfully queried the Prometheus API.","status":"OK"}
["r1","1"]
["r2","1"]
["r3","1"]
```

```show
title: Grafana asks, Prometheus answers
text: "Grafana stores no samples: every check and every panel is a query sent to Prometheus. Task 2's calls, in order."
simplifies: "The HTTP headers, the basic-auth login and the exact test query Grafana sends for the health check are left out."
scene:
  type: ladder
  from: "auto-observability-stack, Task 2 output in this README (Grafana 11.0.8, Prometheus 2.52.0)"
  parties: [{gapi: you (gapi)}, {grafana: Grafana :3000}, {prom: Prometheus :9090}]
simulate:
  - caption: "Grafana starts and reads its setup files (/etc/grafana/provisioning) before serving anything, so the data source with uid prom exists from its first request."
    mark: {grafana: "data source prom"}
  - caption: "gapi asks for a health check. Grafana, not your client, sends a test query to Prometheus on 127.0.0.1 (access: proxy)."
    send:
      - {from: gapi, to: grafana, label: GET /api/datasources/uid/prom/health}
      - {from: grafana, to: prom, label: test query, at: 0.7}
      - {from: prom, to: grafana, label: success, at: 1.4}
      - {from: grafana, to: gapi, label: "status OK", color: "#2b8a3e", at: 2.1, pdu: {proto: HTTP 200 OK, status: OK, message: Successfully queried the Prometheus API.}}
  - caption: "The proxy path goes one step further: Grafana forwards your request to Prometheus's own query API and hands back its answer."
    send:
      - {from: gapi, to: grafana, label: "GET …/proxy/uid/prom/api/v1/query"}
      - {from: grafana, to: prom, label: "GET /api/v1/query up{job=\"routers\"}", at: 0.7}
      - {from: prom, to: grafana, label: "r1 1, r2 1, r3 1", at: 1.4}
      - {from: grafana, to: gapi, label: "r1 1, r2 1, r3 1", color: "#2b8a3e", at: 2.1}
  - caption: "Those up values were written by scrapes that crossed the lab's links, the cycle of Part 1. Grafana only read them."
    mark: {prom: "up=1 from scrapes"}
```

### What happened

Grafana 11.0.8 started, read the provisioning file and created the data source before it served its first request, so no click was needed. The health check made Grafana send a test query to Prometheus. The last command went one step further: `/api/datasources/proxy/uid/prom/…` makes Grafana forward a request to Prometheus on your behalf. That is what `access: proxy` means: the Grafana server talks to Prometheus, never your browser, so Prometheus can stay on `127.0.0.1`. To the Predict: no. Provisioning runs at start-up; a file added later needs a restart (or, for some kinds, a reload call).

<details class="deeper"><summary>Going deeper: proxy access, and what Grafana stores</summary>

Grafana keeps its own small database (SQLite by default, a `grafana.db` file in its data folder): users,
organizations, data sources, dashboards and alert rules, never measurements. A data source with
`access: proxy` makes the Grafana server send every query on the browser's behalf, adding the data
source's credentials itself. The browser never sees the Prometheus address or its password, and
Prometheus only has to accept connections from Grafana. The other mode, `direct` (Browser in the
interface), sends queries straight from the browser; some data sources support only proxy.

At each start Grafana creates a provisioned data source from the file, or, if it already exists,
reconfigures it to match the file; the file's `editable` setting decides whether users may change
it in the interface. Dashboards and panels refer to the data
source by that `uid`, which is why the series fixes it to `prom`: a dashboard file that names `prom`
works on any Grafana with the same provisioning, whatever internal number its database gave it.

</details>

**In the browser.** [Open Grafana](web:monitor:3000) and sign in as `admin` with the lab's password `pyite-lab` (from `/etc/grafana/grafana.ini`; a lab-only credential). Under **Connections → Data sources** the Prometheus entry is there, marked as provisioned, so the page won't let you edit it: the file is its source. **Explore** with `up{job="routers"}` draws the three series you just read with `gapi`; the page sent the same `/api/ds/query` call you'll send yourself in the dashboards lab.

```quiz
question: "What does access: proxy mean for the Prometheus data source?"
choices:
  - text: "The Grafana server sends the queries to Prometheus, so Prometheus can stay on 127.0.0.1"
    correct: true
    why: "Your browser only talks to Grafana; Grafana forwards to Prometheus."
  - text: "Your browser queries Prometheus directly"
    why: "That's browser access mode, which would need Prometheus reachable from your machine."
  - text: "Prometheus pushes data into Grafana"
    why: "Grafana always queries; nothing is pushed."
```

```quiz
question: "If you add the data-source provisioning file after Grafana has started, what happens?"
choices:
  - text: "Nothing until Grafana restarts, because provisioning runs at start-up"
    correct: true
    why: "Grafana reads provisioning files when it starts (or on some reload calls)."
  - text: "The data source appears within a minute"
    why: "Grafana doesn't watch the folder for data sources."
  - text: "Grafana rejects the file as a duplicate"
    why: "There is no duplicate; it simply isn't read yet."
```

## Security lens

- Prometheus and `node_exporter` have no login. Anyone who reaches `10.255.0.1:9100` reads the router's interface inventory and Media Access Control (MAC) addresses (`node_network_info`); anyone who reaches `:9090` can query everything and, with `--web.enable-lifecycle`, shut Prometheus down. Here both listen only on a loopback or `127.0.0.1`.
- Notice it: `ss -lntp` on each node shows what listens where; a `0.0.0.0:9100` line means every interface, including customer-facing ones.
- Grafana's admin password `pyite-lab` sits in a lab file. In production keep secrets out of provisioning files (Grafana reads `$__file{…}` and environment variables) and put Grafana behind single sign-on.
- Stop it: bind exporters to a management address, filter port 9100 with an access list, or turn on the Transport Layer Security (TLS) and basic authentication that both Prometheus and its exporters support through a web configuration file.

## Summary

- Prometheus pulls: every 5 seconds here it asks each exporter for its page, stamps the samples with its own clock and stores them. Grafana only asks Prometheus and draws the answers.
- One time series is one metric name with one distinct set of labels. Prometheus adds the job and instance labels, and you added a router label per target in the scrape configuration.
- Prometheus writes the up metric for every target after every scrape, so an exporter that can't be reached is visible at once.
- A counter is read by its rate of change, a gauge as it is, and a histogram through its cumulative buckets.
- A histogram knows only how many observations fell at or under each bucket edge, so a percentile from it is only as precise as those edges.
- You started Prometheus with two jobs and four targets, and found all four up.
- You provisioned Grafana's data source from a file. Grafana reads such files at start-up, so the setup can be reviewed and survives a rebuild.
- The scrapes here cross the same links they measure, so the monitoring path shares fate with the network.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Exporter | A program next to the thing being measured that publishes its numbers as a plain-text web page | Observability in one picture |
| Time series database | Prometheus's store on disk, which keeps each number with a timestamp | Observability in one picture |
| Exposition format | The text format of an exporter's page: one line per number | The exposition format and the data model |
| Label | A name and value that say which one a metric is about; each distinct set is its own series | The exposition format and the data model |
| Counter | A number that only goes up, and resets to 0 when the process restarts | Counters, gauges and histograms |
| Gauge | A number that goes up and down | Counters, gauges and histograms |
| Histogram | A set of counters, one per bucket, that keeps the shape of a distribution | Counters, gauges and histograms |
| Job | A named list of targets scraped the same way | Part 1 |
| Target label | A label the scrape configuration attaches to every series from one target | Part 1 |
| Data source | Grafana's record of where to ask for data | Part 3 |
| Provisioning | Grafana creating what files describe when it starts | Part 3 |

## Verify

```console
labctl check auto-observability-stack
```

## Further consideration

1. Prometheus stamps samples with its own clock. What goes wrong in a graph if one scrape of `r3` is delayed by 3 seconds, and why does a 5-second interval make it worse than a 60-second one?
2. Monitoring traffic here shares links with the network it watches. What would you lose, and gain, by giving `monitor` its own path to each router?
3. Each target here carries one `router` label. In a network of 500 routers, which other labels (site, role, vendor) would you add per target, and how would you keep the number of series small?

## Reference

- [Prometheus: FAQ](https://prometheus.io/docs/introduction/faq/): why pull over HTTP rather than push (extra instances, telling if a target is down, browser inspection; "slightly better"), Pushgateway when you must push (Concepts)
- [Wikipedia: Prometheus (software)](https://en.wikipedia.org/wiki/Prometheus_(software)) and [Google SRE book: Practical alerting from time-series data](https://sre.google/sre-book/practical-alerting/): Borgmon influenced the design and fetches a /varz page from each target over HTTP (Introduction).
- [Prometheus: writing exporters](https://prometheus.io/docs/instrumenting/writing_exporters/): let Prometheus set timestamps (Concepts).
- [Prometheus Pushgateway README](https://github.com/prometheus/pushgateway): ephemeral and batch jobs push here because they may not live long enough to be scraped (Concepts).
- [Prometheus: comparison to Graphite](https://prometheus.io/docs/introduction/comparison/): dimensions as explicit key-value labels instead of dot-separated names (Concepts).
- [Prometheus: overview](https://prometheus.io/docs/introduction/overview/): standalone servers independent of network storage during outages (Concepts)
- Jamie Wilkinson, ["Practical Alerting from Time-Series Data"](https://sre.google/sre-book/practical-alerting/), chapter 10 of Google's *Site Reliability Engineering*, edited by Beyer, Jones, Petoff and Murphy, O'Reilly, 2016 ([Preface](https://sre.google/sre-book/preface/)): varz is unlike SNMP, which is designed for minimal transport requirements; scraping over HTTP rarely an issue in practice, and collection failure is a signal for rules (Concepts, Going deeper: a web page, not SNMP).
- Julius Volz and Björn Rabenstein, ["Prometheus: Monitoring at SoundCloud"](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud), SoundCloud Backstage Blog, 26 January 2015: the public announcement (Introduction).
- [Kubernetes: Metrics for Kubernetes system components](https://kubernetes.io/docs/concepts/cluster-administration/system-metrics/): components emit metrics in Prometheus format on `/metrics`; a Prometheus server to gather them in production (Introduction).
- Fabian Reinartz, ["Announcing Prometheus 2.0"](https://prometheus.io/blog/2017/11/08/announcing-prometheus-2-0/), Prometheus blog, 8 November 2017: more dynamic environments strained the 1.x storage; the new time series database began as an experiment in early 2017 (Going deeper).
- [Prometheus: data model](https://prometheus.io/docs/concepts/data_model/): metric names, labels, time series, 64-bit float values and millisecond timestamps (Concepts)
- [Prometheus: storage](https://prometheus.io/docs/prometheus/latest/storage/): two-hour blocks, write-ahead log, compaction, 15-day default retention, 1–2 bytes per sample (Going deeper).
- [Prometheus TSDB chunk format](https://github.com/prometheus/prometheus/blob/main/tsdb/docs/format/chunks.md) and [`tsdb/chunkenc/xor.go`](https://github.com/prometheus/prometheus/blob/main/tsdb/chunkenc/xor.go): delta-of-delta timestamps and XOR values; a comment in that encoder contrasts Gorilla's second-resolution timestamps with Prometheus's milliseconds (Going deeper).
- T. Pelkonen, S. Franklin, J. Teller, P. Cavallaro, Q. Huang, J. Meza and K. Veeraraghavan, ["Gorilla: A Fast, Scalable, In-Memory Time Series Database"](https://www.vldb.org/pvldb/vol8/p1816-teller.pdf), Proceedings of the VLDB Endowment, vol. 8, no. 12, 2015 (Facebook): compresses timestamps with delta-of-delta and floating-point values by XOR with the previous value (Going deeper).
- [Prometheus: histograms and summaries](https://prometheus.io/docs/practices/histograms/): quantile error, aggregation, choosing quantiles later (Going deeper).
- [Prometheus: metric types](https://prometheus.io/docs/concepts/metric_types/): counter, gauge, histogram, summary (Concepts, Part 2)
- [Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/): the text format, its inception in April 2014 (Introduction, Concepts, Part 1)
- [Prometheus: configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `scrape_configs`, `static_configs`, target labels (Task 1)
- [Prometheus: jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/): the `job`, `instance` labels and `up` (Part 1)
- [Prometheus HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): `/api/v1/targets`, `/api/v1/query` (all Parts)
- [node_exporter](https://github.com/prometheus/node_exporter): collectors and flags used on the routers
- [Grafana: provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/): data source files (Task 2); data source `access` (proxy or direct), `editable`, reconfiguring an existing data source (Going deeper)
- [Grafana HTTP API: data sources](https://grafana.com/docs/grafana/latest/developers/http_api/data_source/): health check and proxy calls (Task 2)
