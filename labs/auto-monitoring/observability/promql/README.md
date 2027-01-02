# PromQL for network counters

## Introduction

**What PromQL is.** A counter that only ever grows answers no question by itself: nobody can read
"how busy is this link?" from a total of bytes sent since boot. The Prometheus Query Language (PromQL)
is how you ask Prometheus such questions. It turns stored samples into rates, adds them up per router
and ranks them, and a recording rule keeps a query's answer as a new series of its own.

**Where it came from.** The `auto-observability-primer` lesson tells the story of Prometheus and of
Borgmon, the internal Google system whose design influenced it. The query language is one of the
clearest inheritances: Google's Site Reliability Engineering (SRE) book says Prometheus shares many
similarities with Borgmon, especially in the rule language ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).
Two Going deeper folds in the Concepts show the pieces that carried over: the order of rate and sum,
and the shape of rule names.

**Where this lab fits.** This is the second lab of the Observability with Prometheus and Grafana
series. It keeps the stack from `auto-observability-stack` running and turns its byte counters into
bits per second. The recording rules you write here are what `auto-observability-dashboards` draws and
`auto-observability-alerts` watches.

## Before you start

- `auto-observability-stack`: Prometheus scraping the three routers, what a metric name and its labels are, and why a counter is not read as it is. This lab starts with that stack running.
- No query language is assumed: every operator is explained before you use it.

## Scenario

Prometheus on `monitor` now scrapes the three FRRouting (FRR) routers' `node_exporter`s every 5 seconds, and Grafana is running on top of it (lab 1). The raw numbers are byte counters that only ever grow, which nobody can read as "how busy is this link?". In this lab you learn the Prometheus Query Language (PromQL) that turns them into bits per second per interface and per router, and you save the answers as **recording rules** that the dashboards and alerts in labs 4 and 5 will use.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `monitor` | Prometheus `127.0.0.1:9090`, Grafana, helper `prom` | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | FRR, `node_exporter` `:9100` | `10.255.0.1/32` | `eth1` → `r2` (`10.0.1.0/31`); `eth2` → `r3` (`10.0.2.0/31`); `eth3` → `monitor` (`192.168.1.1/24`) |
| `r2` | FRR, `node_exporter` `:9100` | `10.255.0.2/32` | `eth1` → `r1` (`10.0.1.1/31`); `eth2` → `r3` (`10.0.3.0/31`) |
| `r3` | FRR, `node_exporter` `:9100` | `10.255.0.3/32` | `eth1` → `r1` (`10.0.2.1/31`); `eth2` → `r2` (`10.0.3.1/31`) |

## Concepts for this lab

### Instant vectors and range vectors

Most PromQL expressions return one of two shapes, depending on whether you need one value per series or a history of samples:

- An **instant vector**: for each matching series, *one* value, the latest at the time you ask. `node_network_transmit_bytes_total{router="r1"}` is an instant vector of three series, one per interface.
- A **range vector**: for each series, *every* sample in a time window. Add a duration in square brackets: `node_network_transmit_bytes_total{router="r1"}[30s]` returns about six samples per series, one per 5-second scrape.

The braces are **label matchers**: `=` equal, `!=` not equal, `=~` matches a regular expression, `!~` doesn't. `{device=~"eth.*"}` keeps every `eth` interface.

What does "the latest" mean when Prometheus scrapes each router on its own schedule, so that series from different routers do not precisely align in time? When you ask a question at a point in time, Prometheus resolves every matching series by looking backward for its newest sample, up to its five-minute lookback delta. It stops early if a series has a staleness marker, which Prometheus writes when a series disappears from a target's page ([Prometheus: querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/)).

### rate(): from a counter to "per second"

A counter's raw value says how many bytes passed since the interface was created, which is useless on its own: 55,000 bytes could be an idle link running for hours or a busy link running for a second. What you want is how fast it grows. `rate(x[1m])` takes each series' samples in the last minute and returns the average increase per second. Two details make it more than "last minus first, divided by time":

- **Counter resets.** When a router reboots or a process restarts, its counters start again at 0. `rate()` sees a value drop and treats it as a reset: it adds the value before the drop, instead of computing a huge negative rate.
- **Extrapolation.** The first and last samples rarely sit exactly on the window's edges, so `rate()` stretches the slope to cover the whole window.

That reset handling dictates the order of operations when you combine rates and sums. Always compute the rate per series first and sum afterward. The Prometheus documentation gives the same order for the same reason: if you aggregate first and take the rate afterward, the rate function cannot detect counter resets when a target restarts ([Prometheus: functions](https://prometheus.io/docs/prometheus/latest/querying/functions/)).

<details class="deeper"><summary>Going deeper: exactly how rate() computes its answer</summary>

For each series in the range, Prometheus's `rate()` does this:

1. **Total increase.** Walk the samples in order and add up the differences. Where a value is
   lower than the one before it, assume a reset and add the new value itself (the counter
   restarted at 0 and grew to it).
2. **Extrapolate to the window's edges.** The first sample is usually a little after the window
   starts, and the last a little before it ends. If the gap at an edge is less than 1.1 times the
   average interval between samples, the slope is stretched all the way to that edge; if it is
   larger (the series started or stopped inside the window), it is stretched only half an average
   interval. For a counter, the stretch at the start never goes below zero.
3. **Divide by the window length in seconds.**

That is why `rate()` of a perfectly steady counter rarely gives a whole number, and why a series
that has existed for only part of the window gives a smaller rate. Two relatives use the same
steps: `increase(x[1m])` is the total increase without the division (rate × 60), handy for "how
many carrier changes in the last hour". For **gauges**, use `deriv()` (a slope fitted by least
squares) or `delta()`; `rate()` on a gauge misreads every drop as a reset.

</details>

`irate(x[1m])` uses only the **last two** samples in the window. It reacts at once to a burst and is jumpy; `rate()` smooths over the window. Use `rate()` for alerts and slow-moving counters, and `irate()` for a fast-moving graph you watch live.

Prometheus's documentation warns that instant rate belongs only on graphs of volatile, fast-moving counters, never in alerts or slow-moving counters: brief changes in the rate can reset an alert's pending (for) clause, and graphs made entirely of rare spikes are hard to read ([Prometheus: functions, irate()](https://prometheus.io/docs/prometheus/latest/querying/functions/#irate)).

### Why rate needs a range, and how long

A rate is a change over time, so it needs at least two samples. The range must hold **at least two scrapes**, and in practice four or more, so a single late or failed scrape doesn't leave it with one sample and blank out a dashboard panel. With a 5-second scrape interval, `[1m]` holds about 12 samples. Choosing a range shorter than two scrapes does not return zero; it returns no series at all, which you will see in Part 1.

### Bits per second

Interface counters count **bytes**; links are sold and graphed in **bits per second**. Multiply by 8: `rate(node_network_transmit_bytes_total[1m]) * 8`. Arithmetic on a vector applies to every series and keeps their labels (except the metric name, which no longer describes the value).

### Aggregation: sum by and topk

Raw interface counters are great for pinpointing one bad link, but on a fleet of hundreds of routers they produce thousands of lines that no human can read at once. An **aggregation operator** collapses series along the labels you choose so you can move from interface detail to router or site totals. `sum by (router) (…)` adds up all series that share a `router` label and returns one series per router, with only that label left. `without (device)` does the opposite: keep every label except `device`. `topk(3, …)` keeps the three series with the highest values, the question "which links are busiest right now?".

```mermaid
flowchart TD
  A["node_network_transmit_bytes_total<br/>7 counters"] -->|"rate(…[1m]) * 8"| B["7 series<br/>bits/s per interface"]
  B -->|"sum by (router)"| C["3 series<br/>bits/s per router"]
  B -->|"topk(3, …)"| D["the 3 busiest interfaces"]
```

<details class="deeper"><summary>Going deeper: arithmetic between two vectors, and joining labels</summary>

`a / b`, where both sides are vectors, pairs each series on the left with the series on the right
that has **exactly the same labels** (apart from the metric name), and drops any series without a
partner. That one rule explains most empty results. Three modifiers control the pairing:

- `on(router, device)`: pair only by these labels, ignore the rest.
- `ignoring(job)`: pair by every label except these.
- `group_left(...)`: allow many series on the left to match one on the right, and copy the listed
  labels from the right side onto the result. This is how a label from an "info" metric is
  joined onto counters.

A worked example: link utilization as a fraction of speed.

```text
instance_device:node_network_transmit_bits:rate1m
  / on(instance, device)
(node_network_speed_bytes * 8)
```

Both sides carry `instance` and `device`, so each interface's rate is divided by its own speed.
Without `on(...)`, the pairing would still work here because the label sets already match; with an
extra label on one side (say a `router` label only on the left), it would return nothing.
Comparison operators (`> 0.8`) filter by default, keeping only series where the comparison is
true; add `bool` to get 0 or 1 instead.

</details>

<details class="deeper"><summary>Going deeper: rate before sum, already in Borgmon</summary>

Taking the rate first and summing after is older than Prometheus. Google's SRE book shows Borgmon with the same building blocks: a range such as [10m] after a selector, a rate() function that handles all the corner cases of counter resets, and "sum without instance" to add the per-task rates up. It gives the same order and the reason: computing the sum of rates instead of the rate of sums defends the result against counter resets or missing data, for example after a task restart or a failed collection ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

</details>

### Recording rules

Dashboards re-run the same query every time they refresh, and alerting rules run theirs on a timer, so without help Prometheus would evaluate the same expression over raw samples again and again. A **recording rule** trades a small, steady amount of write-time work and disk space for reads that the Prometheus documentation says will often be much faster: it makes Prometheus evaluate an expression on a timer (`evaluation_interval`) and store the result as a new series with a new name, in the same time series database (TSDB) that holds the scraped samples. Queries then read a precomputed series instead of recomputing a minute of raw samples.

The naming convention is `level:metric:operations`: the labels the result keeps (`instance_device`, `router`), the source metric, and what was done to it (`rate1m`) ([Prometheus: rules best practices](https://prometheus.io/docs/practices/rules/)).

<details class="deeper"><summary>Going deeper: three-part names, already in Borgmon</summary>

Borgmon's rules already used the three-part shape, naming a per-task request rate over 10 minutes task:http_requests:rate10m and its sum for a whole datacenter dc:http_requests:rate10m ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

</details>

## Part 1 — From byte counters to bits per second

### The raw material

Run the **Small traffic: monitor to r3's loopback for 10 s** test in **Tests** (forty 1,200-byte pings, about 49 kilobytes each way), then look at `r1`'s transmit counters, first as an instant vector, then the raw samples of `eth2` (the interface it uses to send to `r3`) over 30 seconds:

```bash on:monitor
prom 'node_network_transmit_bytes_total{router="r1"}'
curl -s --get --data-urlencode 'query=node_network_transmit_bytes_total{router="r1",device="eth2"}[30s]' \
  http://127.0.0.1:9090/api/v1/query | jq -r '.data.result[0].values[] | "\(.[0])  \(.[1])"'
```

```text
__name__=node_network_transmit_bytes_total device=eth1 instance=10.255.0.1:9100 job=routers router=r1  12258
__name__=node_network_transmit_bytes_total device=eth2 instance=10.255.0.1:9100 job=routers router=r1  55392
__name__=node_network_transmit_bytes_total device=eth3 instance=10.255.0.1:9100 job=routers router=r1  191155
1796614954.719  6124
1796614959.719  6678
1796614964.719  7314
1796614969.719  7868
1796614974.719  30860
1796614979.719  55392
```

The range vector shows what Prometheus really stores: a Unix timestamp (by Prometheus's clock, exactly 5 seconds apart) and a value. Between scrapes the counter crept up by about 550 bytes: the Open Shortest Path First (OSPF) Hellos and Border Gateway Protocol (BGP) keepalives. Then it jumped by 23,000 and 24,500 bytes when the pings started.

The first query may also list `gre0`, `gretap0`, `erspan0` and `tunl0` at 0. Those are idle tunnel devices the kernel adds once any lab has loaded its tunnel modules. The `device=~"eth.*"` matcher in the rules below leaves them out.

Step through the pings that made that jump, and the scrapes that recorded it:

```show
title: The pings that moved r1's eth2 counter
text: "Live while the Small traffic test runs: Internet Control Message Protocol (ICMP) echo requests and replies on r1–r3."
live:
  link: r1:eth2
  filter: icmp
  label: "ping"
  color: "#e8590c"
simulate:
  - caption: "The Small traffic test starts on monitor: four pings a second with destination address r3's loopback, 10.255.0.3. Each echo request leaves r1 on egress interface eth2, so it adds about 1,240 bytes to r1's eth2 transmit counter."
    send:
      - path: [monitor, r1, r3]
        label: "echo request 1,228 B"
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Src IP: 192.168.1.10, Dst IP: 10.255.0.3, IP length: "1,228 bytes", Data: "1,200 bytes"}
        tag: [IP length]
      - {path: [monitor, r1, r3], label: "echo request 1,228 B", color: "#e8590c", at: 0.25}
  - caption: r3 answers each one. The replies enter r1 on eth2, so they count in its receive counter, not the transmit counter you queried.
    send:
      - {path: [r3, r1, monitor], label: "echo reply", color: "#2b8a3e", pdu: {proto: ICMP echo reply, Src IP: 10.255.0.3, Dst IP: 192.168.1.10}}
      - {path: [r3, r1, monitor], label: "echo reply", color: "#2b8a3e", at: 0.25}
  - caption: "Every 5 seconds Prometheus on monitor scrapes r1's node_exporter. About twenty requests went out eth2 since the last scrape, so the counter jumps from 7,868 to 30,860 bytes, against about 550 bytes per scrape from OSPF Hellos and BGP keepalives alone."
    send:
      - {path: [monitor, r1], label: "GET /metrics", color: "#1c7ed6"}
      - {path: [r1, monitor], label: "eth2 tx 30,860", color: "#1c7ed6", at: 0.5}
    ports: {r1:eth2: {text: "tx +23 KB", tone: warn}}
  - caption: The next scrape, 5 seconds later, sees another twenty requests. The counter reads 55,392 bytes. Prometheus stores only these two numbers and their times; the rate is worked out later, at query time.
    send:
      - {path: [monitor, r1], label: "GET /metrics", color: "#1c7ed6"}
      - {path: [r1, monitor], label: "eth2 tx 55,392", color: "#1c7ed6", at: 0.5}
    ports: {r1:eth2: {text: "tx 55,392 B", tone: info}}
```

**Predict:** `rate()` over `[1m]` and over `[5s]` of the same counter, with a 5-second scrape interval. Which one gives no answer at all, and why? And what does `rate()` *without* a range return?

```bash on:monitor
prom 'rate(node_network_transmit_bytes_total{router="r1"})'
prom 'rate(node_network_transmit_bytes_total{router="r1",device="eth2"}[1m])'
prom 'irate(node_network_transmit_bytes_total{router="r1",device="eth2"}[1m])'
prom 'rate(node_network_transmit_bytes_total{router="r1",device="eth2"}[1m]) * 8'
prom 'rate(node_network_transmit_bytes_total{router="r1",device="eth2"}[5s])'
```

```text
error: invalid parameter "query": 1:6: parse error: expected type range vector in call to function "rate", got instant vector
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  928.5080076190476
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  4906.4
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  7429.038080000001
```

```show
title: What Prometheus stored, and what rate() makes of it
text: "The samples of r1's eth2 transmit counter from this run, 5 s apart, then what the rate queries above answered."
simplifies: "Six samples of one series; the timestamps are Prometheus's Unix seconds, with the milliseconds (.719) dropped."
scene:
  type: table
  from: "auto-observability-promql, Part 1 range query and rate queries in this README"
tables:
  "r1 eth2 transmit samples":
    columns: [time (Unix s), bytes]
    rows:
      - ["1796614954", "6124"]
      - ["1796614959", "6678"]
      - ["1796614964", "7314"]
      - ["1796614969", "7868"]
  "queries over those samples":
    columns: [query, answer]
    rows: []
simulate:
  - caption: "Before the pings: four samples, each about 550 bytes above the last. That is OSPF Hellos and BGP keepalives."
  - caption: "The pings start. The next scrape reads 30,860 bytes: 22,992 more in 5 s."
    tables: {"r1 eth2 transmit samples": {set: [["1796614974", "30860"]]}}
    mark: {"r1 eth2 transmit samples": {"1796614974": warn}}
  - caption: "And 5 s later 55,392. Prometheus stores only these pairs of time and value; every rate is worked out at query time."
    tables: {"r1 eth2 transmit samples": {set: [["1796614979", "55392"]]}}
    mark: {"r1 eth2 transmit samples": {"1796614979": warn}}
  - caption: "rate over [1m] averages the whole minute, mostly quiet. irate uses only the last two samples, so it sees just the burst."
    tables: {"queries over those samples": {set: [["rate(…[1m])", "928.508 B/s"], ["irate(…[1m])", "4906.4 B/s"]]}}
  - caption: "Times 8 gives bits per second. A [5s] window holds one sample, and a rate needs two, so it gives no answer at all."
    tables: {"queries over those samples": {set: [["rate(…[1m]) * 8", "7429.038 b/s"], ["rate(…[5s])", "(empty result)"]]}}
    mark: {"queries over those samples": {"rate(…[5s])": bad}}
```

### What happened

Without a range, Prometheus refuses before it runs anything: `rate` is typed to take a range vector, and a single value per series has no slope.

`[1m]` gives 928 bytes per second averaged over the minute, of which only the last 10 seconds were busy. `irate` looks at the last two samples only (24,532 bytes in 5 seconds) and reports 4,906 bytes per second: five times higher, because it sees just the burst. Times 8, the one-minute rate is about 7.4 kilobits per second.

`[5s]` returned nothing: the window held one sample, and a rate needs two. That is why the range must hold at least two scrapes, and in practice four.

```quiz
question: "With a 5-second scrape interval, why does rate(...[5s]) return nothing?"
choices:
  - text: "The window holds only one sample, and a rate needs at least two"
    correct: true
    why: "Use a range several scrapes long, at least four, so rate always has samples to compare."
  - text: "rate refuses ranges shorter than a minute"
    why: "Any range works if it holds two or more samples."
  - text: "The counter reset during those 5 seconds"
    why: "rate handles resets; the problem is too few samples."
```

```quiz
question: "During a 10-second ping burst, why does irate report about five times what rate over [1m] does?"
choices:
  - text: "irate uses only the last two samples, so it sees just the burst; rate averages over the whole minute"
    correct: true
    why: "Short bursts look large to irate and small to a one-minute rate."
  - text: "irate counts bits and rate counts bytes"
    why: "Both use the same counter; multiply either by 8 for bits."
  - text: "rate drops samples it considers outliers"
    why: "rate keeps every sample; it simply averages over a longer window."
```

## Part 2 — Recording bits per second

**Predict:** a recording rule stores its result as a new series every 5 seconds. Once both rules run, which labels will `instance_device:node_network_transmit_bits:rate1m` keep: only the two in its name, or all of its source's labels?

```mermaid
flowchart LR
  S["scrape every 5 s<br/>raw counters"] --> T["TSDB"]
  T --> R["rule group network<br/>every 5 s"]
  R -->|"new series"| T
  T --> Q["Grafana, alerts<br/>read the result"]
```

**Task 1.** On `monitor`, write two recording rules that give every interface's receive and transmit rate in bits per second, add a `rule_files` line to `prometheus.yml` (the rest of the file is lab 1's), and reload Prometheus. `promtool` checks a rules file before you load it.

```bash on:monitor
cat > /etc/prometheus/rules/network.yml <<'YML'
groups:
  - name: network
    interval: 5s
    rules:
      - record: instance_device:node_network_receive_bits:rate1m
        expr: rate(node_network_receive_bytes_total{device=~"eth.*"}[1m]) * 8
      - record: instance_device:node_network_transmit_bits:rate1m
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[1m]) * 8
YML
promtool check rules /etc/prometheus/rules/network.yml
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
rule_files:
  - /etc/prometheus/rules/*.yml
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
pkill -HUP -x prometheus
sleep 12
curl -s http://127.0.0.1:9090/api/v1/rules | jq -r '.data.groups[].rules[] | "\(.name)  \(.health)"'
prom 'count(instance_device:node_network_transmit_bits:rate1m)'
```

```text
Checking /etc/prometheus/rules/network.yml
  SUCCESS: 2 rules found

instance_device:node_network_receive_bits:rate1m  ok
instance_device:node_network_transmit_bits:rate1m  ok
  7
```

`SIGHUP`, the hang-up signal that `pkill -HUP` sends, makes Prometheus re-read its configuration and rule files without a restart, so no samples are lost. The count is seven series: three interfaces on `r1`, two on `r2`, two on `r3`.

```show
title: A recording rule writes a new series
text: "Scrapes feed raw counters into the time series database (TSDB); every 5 s the rule group reads them and stores its result as a sample of a new series. A run with the Small traffic test."
simplifies: "Times are the last digits of Prometheus's Unix timestamps; the receive rule and the other six interfaces are left out. The new series keeps device, instance, job and router."
scene:
  type: table
  from: "auto-observability-promql, throwaway run Dec 19 (Prometheus 2.52.0): range queries"
tables:
  "raw: r1 eth2 tx bytes":
    columns: [time, bytes]
    rows:
      - ["…6819.717", "17549"]
      - ["…6824.717", "18103"]
      - ["…6829.717", "18739"]
  "new: r1 eth2 tx bits/s":
    columns: [time, "rate(…[1m]) * 8"]
    rows:
      - ["…6823.819", "1090.47"]
      - ["…6828.819", "1078.55"]
simulate:
  - caption: "Before the pings: a scrape every 5 s, then the rule group about 4 s later. Each run of the rule adds one sample to the new series: about 1.1 kb/s of OSPF and BGP."
    mark: {"new: r1 eth2 tx bits/s": {"…6828.819": info}}
  - caption: "The rule runs again, then the next scrape brings the first pings: 25,394 bytes more in 5 s."
    tables:
      "new: r1 eth2 tx bits/s": {set: [["…6833.819", "1090.47"]]}
      "raw: r1 eth2 tx bytes": {set: [["…6834.717", "44133"]]}
    mark: {"raw: r1 eth2 tx bytes": {"…6834.717": warn}}
  - caption: "The next run of the rule sees that jump in its one-minute window: 4,636 b/s. Nothing crosses the network for this: it is arithmetic on stored samples."
    tables: {"new: r1 eth2 tx bits/s": {set: [["…6838.819", "4636.36"]]}}
    mark: {"new: r1 eth2 tx bits/s": {"…6838.819": warn}}
  - caption: "A second busy scrape, 24,614 bytes more, and the next run stores 8,136 b/s. Grafana and alerts read these stored samples instead of computing a minute of raw ones each time."
    tables:
      "raw: r1 eth2 tx bytes": {set: [["…6839.717", "68747"]]}
      "new: r1 eth2 tx bits/s": {set: [["…6843.819", "8136"]]}
    mark: {"raw: r1 eth2 tx bytes": {"…6839.717": warn}, "new: r1 eth2 tx bits/s": {"…6843.819": warn}}
```

### What happened

Every 5 seconds Prometheus now evaluates both expressions and writes the results as two new metrics, with the same labels as their sources. They are ordinary series: you can query them, graph them, and keep them longer than the raw counters. The name tells a reader what they are without opening the rules file: per `instance` and `device`, the receive or transmit bits, as a one-minute rate.

```quiz
question: "What does a recording rule do?"
choices:
  - text: "Evaluates an expression every interval and stores the result as a new series"
    correct: true
    why: "The result is an ordinary series you can query, graph and keep longer than the raw counters."
  - text: "Renames a metric inside the exporter"
    why: "The exporter is untouched; Prometheus computes and stores the new series itself."
  - text: "Records Grafana's queries for replay"
    why: "Recording rules live in Prometheus and have nothing to do with Grafana's queries."
```

```quiz
question: "Which labels does instance_device:node_network_transmit_bits:rate1m keep?"
choices:
  - text: "The same labels as its source series, such as instance, device and router"
    correct: true
    why: "rate() and * 8 keep labels; only the metric name changes."
  - text: "Only instance and device, the ones in its name"
    why: "The name is a convention for readers; it doesn't drop labels."
  - text: "None, because recording rules strip labels"
    why: "Only an aggregation such as sum by would drop labels."
```

## Part 3 — Per router, and the busiest links

**Predict:** you add the transmit rates of all of `r1`'s interfaces. `eth3` faces `monitor`. Will it be `r1`'s busiest interface even when nobody runs the ping test, and why?

**Task 2.** Rewrite the rules file with a third rule, `router:node_network_transmit_bits:rate1m`, that sums the per-interface transmit rate by `router`. Then rank the interfaces with `topk`.

```bash on:monitor
cat > /etc/prometheus/rules/network.yml <<'YML'
groups:
  - name: network
    interval: 5s
    rules:
      - record: instance_device:node_network_receive_bits:rate1m
        expr: rate(node_network_receive_bytes_total{device=~"eth.*"}[1m]) * 8
      - record: instance_device:node_network_transmit_bits:rate1m
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[1m]) * 8
      - record: router:node_network_transmit_bits:rate1m
        expr: sum by (router) (instance_device:node_network_transmit_bits:rate1m)
YML
promtool check rules /etc/prometheus/rules/network.yml
pkill -HUP -x prometheus
sleep 12
prom 'router:node_network_transmit_bits:rate1m'
prom 'topk(2, instance_device:node_network_transmit_bits:rate1m)'
```

```text
Checking /etc/prometheus/rules/network.yml
  SUCCESS: 3 rules found

__name__=router:node_network_transmit_bits:rate1m router=r1  32376.581818181818
__name__=router:node_network_transmit_bits:rate1m router=r2  5537.018181818181
__name__=router:node_network_transmit_bits:rate1m router=r3  12763.927272727271
__name__=instance_device:node_network_transmit_bits:rate1m device=eth3 instance=10.255.0.1:9100 job=routers router=r1  22993.30909090909
__name__=instance_device:node_network_transmit_bits:rate1m device=eth1 instance=10.255.0.3:9100 job=routers router=r3  12547.636363636362
```

```show
title: sum by (router) collapses seven series into three
text: "One instant query of each rule's result at the same moment, in bits per second, from a run with the Small traffic test."
simplifies: "Rates rounded to whole bits per second; each series' instance and job labels are left out."
scene:
  type: table
  from: "auto-observability-promql, throwaway run Dec 19 (Prometheus 2.52.0): instant queries at one time"
  refs: {"per interface": {router: "per router"}}
tables:
  "per interface":
    columns: [series, router, bps]
    rows:
      - [r1 eth1, r1, "1090"]
      - [r1 eth2, r1, "8136"]
      - [r1 eth3, r1, "25589"]
      - [r2 eth1, r2, "5522"]
      - [r2 eth2, r2, "204"]
      - [r3 eth1, r3, "12573"]
      - [r3 eth2, r3, "204"]
  "per router":
    columns: [router, bps]
    rows: []
simulate:
  - caption: "instance_device:node_network_transmit_bits:rate1m has seven series: three interfaces on r1, two on r2, two on r3."
  - caption: "sum by (router) groups the rows that share a router label. r1's three interfaces add up to 34,816 b/s."
    tables: {"per router": {set: [[r1, "34816"]]}}
    mark: {"per router": {r1: info}}
  - caption: "r2 and r3 likewise. device, instance and job are dropped: they differ inside each group, so no single value fits."
    tables: {"per router": {set: [[r2, "5727"], [r3, "12778"]]}}
  - caption: "topk(2, …) on the per-interface series keeps the two largest: r1 eth3, which carries every scrape answer to monitor, and r3 eth1, which carried the ping replies."
    mark: {"per interface": {r1 eth3: warn, r3 eth1: warn}}
```

### What happened

`sum by (router)` collapsed seven series into three and dropped every label except `router`; `device`, `instance` and `job` are gone because they differ inside each group. The busiest interface is `r1 eth3`, the one that faces `monitor`: it carries every scrape answer for all three routers, about 23 kilobits per second of measurements. Monitoring has a cost, and here it is the biggest flow in the network. `r3 eth1` comes next because it carried the ping replies.

> **Think about it:** what would `sum(rate(...))` and `rate(sum(...))` give if `r2` restarted and its counters reset to 0? Why does the order matter?

```quiz
question: "sum by (router) runs over seven interface series. What comes out?"
choices:
  - text: "Three series, one per router, with only the router label left"
    correct: true
    why: "Labels that differ inside a group, like device and instance, are dropped."
  - text: "Seven series with a new total label"
    why: "Aggregation collapses series; it doesn't add labels."
  - text: "One series for the whole network"
    why: "That would be sum without by; by (router) keeps one per router."
```

```quiz
question: "Why is r1's eth3 the busiest interface even with no test traffic?"
choices:
  - text: "It faces monitor and carries every scrape answer from all three routers"
    correct: true
    why: "Monitoring has a cost, and here it's the biggest flow in the network."
  - text: "OSPF hellos are larger on eth3"
    why: "Hellos are tiny and go on every OSPF link; scrapes dominate."
  - text: "eth3 is the only interface Prometheus can measure"
    why: "node_exporter reports every interface; eth3 simply sends the most."
```

## Security lens

- Rule files and `prometheus.yml` are code that runs every 5 seconds. A careless or hostile rule like `count({__name__=~".+"})` over a long range touches every series and can starve the server.
- Notice it: `curl -s http://127.0.0.1:9090/api/v1/rules | jq '.data.groups[].rules[] | {name, evaluationTime}'` shows how long each rule takes; `prometheus_rule_group_last_duration_seconds` graphs it.
- High-cardinality labels (a label per source address, per session) multiply series and memory. An attacker who controls a label value can grow your database.
- Stop it: review rule files like code, check them with `promtool` in a pipeline, and cap ingestion with `sample_limit` and `label_limit` per scrape job.

## Summary

- An instant vector has one value per series, the latest; a range vector has every sample in a time window. The rate function needs a range vector.
- A rate needs at least two samples, so the range must hold at least two scrapes, and in practice four or more. A shorter range returns no series at all, not zero.
- Rate averages over the whole window and handles counter resets. Irate uses only the last two samples, so in this lab it reported a burst about five times higher.
- Compute the rate of each series first and sum afterward. The other way round, a counter reset can no longer be detected.
- Byte counters times 8 give bits per second, the unit links are sold and graphed in.
- Summing by router collapsed seven interface series into three and dropped every other label; topk picks out the busiest series.
- You saved the per-interface and per-router rates as recording rules, which Prometheus evaluates every 5 seconds and stores as ordinary series.
- The busiest interface was the one that carries the scrape answers to monitor: measuring has a cost.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Instant vector | One value for each matching series, the latest at the time you ask | Instant vectors and range vectors |
| Range vector | Every sample in a time window, for each matching series | Instant vectors and range vectors |
| Label matcher | A condition in braces that selects series by a label's value | Instant vectors and range vectors |
| Lookback delta | How far back Prometheus looks for a series' latest sample, five minutes | Instant vectors and range vectors |
| Counter reset | A counter starting again at 0, which the rate function detects as a drop | rate(): from a counter to "per second" |
| Extrapolation | Stretching the slope between the first and last samples to cover the whole window | rate(): from a counter to "per second" |
| Aggregation operator | An operator that collapses series along the labels you choose | Aggregation: sum by and topk |
| Recording rule | An expression evaluated on a timer, its result stored as a new series | Recording rules |
| Rule group | Rules listed together in a rules file and evaluated at one interval | Part 2 |

## Verify

```console
labctl check auto-observability-promql
```

## Further consideration

1. Your graph shows a 1-minute rate and you look for a 2-second microburst. Which setting hides it, the scrape interval or the range, and which tool from the earlier labs would see it?
2. When would you graph `irate()` and alert on `rate()`, and what would go wrong the other way round?
3. Your recording rules keep a one-minute rate. Which other windows would a team want (5 minutes, 1 hour), and what does each extra rule cost Prometheus?

## Reference

- [Prometheus: querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/): instant and range vectors, label matchers, staleness and the 5-minute default lookback delta (Concepts, Part 1)
- [Prometheus `promql/functions.go`, `extrapolatedRate`](https://github.com/prometheus/prometheus/blob/main/promql/functions.go): reset handling, the 1.1 × average-interval extrapolation threshold, half-interval extrapolation, no extrapolation below zero for counters, division by the range (Going deeper).
- [Prometheus: functions](https://prometheus.io/docs/prometheus/latest/querying/functions/): `rate()`, `irate()` (only for volatile fast-moving graphs, not alerts), per-series counter resets and extrapolation (Concepts, Part 1)
- [Prometheus: operators](https://prometheus.io/docs/prometheus/latest/querying/operators/): arithmetic, `sum by`, `topk` (Part 3)
- [Prometheus: recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/): rule files, `promtool check rules` (Task 1)
- Jamie Wilkinson, ["Practical Alerting from Time-Series Data"](https://sre.google/sre-book/practical-alerting/), chapter 10 of Google's *Site Reliability Engineering*, edited by Beyer, Jones, Petoff and Murphy, O'Reilly, 2016 ([Preface](https://sre.google/sre-book/preface/)): Borgmon's range selectors, rate() handling counter resets, sum without instance, sum of rates rather than rate of sums, rule names task:http_requests:rate10m and dc:http_requests:rate10m; Prometheus shares many similarities with Borgmon's rule language (Introduction, Concepts Going deeper folds).
- [Wikipedia: Prometheus (software), History](https://en.wikipedia.org/wiki/Prometheus_(software)#History): the design was influenced by Borgmon (Introduction).
- [Prometheus: rules best practices](https://prometheus.io/docs/practices/rules/): the `level:metric:operations` naming (Concepts, Task 1)
