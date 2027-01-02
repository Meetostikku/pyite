# Watching a network with metrics: Prometheus, alerts and Grafana

## Introduction

**What monitoring is for.** A router that is down tells nobody. Someone notices when a user calls, and then the first questions are
always the same: since when, how often, and what else changed at the same time? Monitoring answers them before
the call. Every few seconds a program asks every router for a few hundred numbers (bytes sent, errors, Border Gateway Protocol (BGP)
sessions up), keeps them with the time, and lets you draw them, query them and be woken up when one of them
goes wrong.

This module builds that with three open-source programs on one host, `monitor`:

- **Prometheus** collects the numbers and answers questions about them.
- **Alertmanager** turns Prometheus's alerts into notifications for a person.
- **Grafana** draws them as dashboards.

**Where it came from.** Prometheus was built for a monitoring problem that kept moving. The company SoundCloud had split its
software into hundreds of small services, with many thousands of copies
(instances) running and changing at the same time. Its engineers could find no existing system that met all
their needs at once ([Volz and Rabenstein, 2015](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud)).

SoundCloud's monitoring at the time, built on the tools StatsD and Graphite, had
in the words of two of its engineers "a number of serious limitations". In 2012 a SoundCloud engineer, Matt T.
Proud, started what they called an ambitious pet project, and the company adopted it as its monitoring system.
Julius Volz and Björn Rabenstein introduced it publicly in January 2015 ([Volz and Rabenstein, 2015](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud)).
In May 2016 Prometheus joined the Cloud Native Computing Foundation, the second project it hosted after
Kubernetes ([CNCF, 9 May 2016](https://www.cncf.io/announcements/2016/05/09/cloud-native-computing-foundation-accepts-prometheus-as-second-hosted-project/)).
In August 2018 it became the foundation's second project to graduate, again after Kubernetes ([CNCF, 9 August 2018](https://www.cncf.io/announcements/2018/08/09/prometheus-graduates/)).

**Borgmon, the ancestor at Google.** Prometheus's design was influenced by Borgmon, Google's internal
monitoring system ([Wikipedia: Prometheus (software)](https://en.wikipedia.org/wiki/Prometheus_(software)#History)),
which also fetches a page of variables from each target over the Hypertext Transfer Protocol (HTTP) at set intervals ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).
Jamie Wilkinson's chapter of Google's Site Reliability Engineering (SRE) book tells that story. Borgmon was
built shortly after Google's job scheduler, Borg, was created in 2003. Google's monitoring then moved, over
about ten years, from custom scripts that checked a service and alerted, kept apart from the graphs of
trends, to collecting time series as the system's main job, with one rule language for both charts and
alerts ([Wilkinson, SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

**Graphite.** Chris Davis first wrote it at Orbitz in 2006, and a team of volunteers now develops it
([Graphite FAQ](https://graphite.readthedocs.io/en/latest/faq.html)).

**Grafana.** Grafana began as one engineer's itch. Torkel Ödegaard loved how easy Kibana 3, a dashboard tool for logs in Elasticsearch,
made building dashboards, but wanted one focused on time series and graphs, with less visual noise and
Graphite's nested query expressions easier to read and edit. In Grafana's first version, in 2014, the graph panel started as a fork of
Kibana's histogram panel and spoke only to Graphite ([Ödegaard, 2019](https://grafana.com/blog/2019/09/03/the-mostly-complete-history-of-grafana-ux/)).
The first Grafana poster read "Democratize metrics": observability tools for everyone in an organization,
not only the one operations person. The company behind it, Grafana Labs, was founded in 2014 as Raintank
([Grafana Labs, 2024](https://grafana.com/blog/the-story-of-grafana-documentary-the-business-of-open-source/)).

**Where it's used today.** Prometheus's text format has become a common way for software to publish
its numbers. Kubernetes, for one, has its own components publish their metrics in Prometheus format on a
`/metrics` web page, and its documentation suggests a Prometheus server to gather them in production
([Kubernetes: Metrics for system components](https://kubernetes.io/docs/concepts/cluster-administration/system-metrics/)).
When Prometheus graduated in 2018, the foundation that hosts it listed users such as DigitalOcean and Uber,
and the Linux vendors Red Hat and SUSE described using it in their own offerings
([CNCF, 9 August 2018](https://www.cncf.io/announcements/2018/08/09/prometheus-graduates/)).

**Where this lesson fits.** This reading lesson has nothing to run. It explains the ideas this module's labs use and how the parts connect,
so that when a graph is empty or a page never comes, you know which part to ask. The labs that follow build
it one piece at a time, starting with `auto-observability-stack`:

```mermaid
flowchart TD
  P["auto-observability-primer<br/>(this lesson)"] --> S["auto-observability-stack<br/>Prometheus scrapes three routers"]
  S --> Q["auto-observability-promql<br/>rate(), sum by, recording rules"]
  Q --> E["auto-observability-exporter<br/>your own exporter for BGP and OSPF"]
  E --> D["auto-observability-dashboards<br/>a dashboard as code"]
  D --> A["auto-observability-alerts<br/>rules, Alertmanager, a pager"]
  A --> C["auto-observability-scale<br/>replicas, remote write, clustered alerting"]
  C --> K["auto-observability-capacity<br/>95th percentile, headroom, predictions"]
  K --> T["auto-observability-troubleshooting<br/>three tickets"]
```

## Before you start

- `auto-telemetry-frr`: one exporter scraped by Prometheus, and pull compared with push. This module builds
  a whole monitoring stack on that idea.
- `auto-reading-gnmi-telemetry` (optional): streaming telemetry, the push side of the same question.
- `ospf-adjacencies-hellos` and `bgp-reading-ibgp-and-best-path` (optional): the protocols the routers run,
  Open Shortest Path First (OSPF) and the Border Gateway Protocol (BGP). It's enough to know that a BGP
  session is up or down, and that a healthy OSPF neighbor reaches the state called Full.

## The big picture

The whole chain once, before each section takes one part of it:

```show
title: "Who asks whom: the three programs on monitor"
text: "One BGP session goes down on r1. Follow the numbers from the router to a graph and to a person."
simplifies: "One router of three; the rule evaluation every 5 seconds and Alertmanager's grouping wait are each drawn once."
scene:
  type: ladder
  parties: [{r1: "r1 exporter :9100"}, {prom: "Prometheus :9090"}, {graf: Grafana}, {am: "Alertmanager :9093"}, {pager: "pager :9099"}]
  from: "auto-observability series configs: prometheus.yml, alertmanager.yml, routers.json"
simulate:
  - caption: "Every 5 seconds (scrape_interval: 5s) Prometheus asks the exporter for its page; the router never sends anything by itself."
    send: [{from: prom, to: r1, label: "GET /metrics"}, {from: r1, to: prom, label: "200: one line per series"}]
    mark: {prom: "stores each value"}
  - caption: "A person opens the Routers dashboard. Grafana stores no numbers: each panel sends its query to Prometheus and draws the answer."
    send: [{from: graf, to: prom, label: "query: one per panel"}, {from: prom, to: graf, label: "series to draw"}]
  - caption: "Prometheus also runs the alerting rules every 5 seconds. BGPPeerDown has been true for its for: of 20 seconds, so it fires and goes to Alertmanager."
    send: [{from: prom, to: am, label: "BGPPeerDown firing"}]
    mark: {prom: {text: rule fired, tone: bad}}
  - caption: "Alertmanager picks the receiver from its route (pager) and posts one notification to its webhook. Three programs, three jobs: collect, draw, tell."
    send: [{from: am, to: pager, label: "POST: firing"}]
    mark: {pager: {text: paged, tone: warn}}
```

## Concepts for this lesson

- **Metric.** A named number about a system, such as the bytes an interface has sent.
- **Label.** A name and a value attached to a metric that says which one it is: `device="eth1"`,
  `router="r1"`.
- **Time series.** One metric with one set of labels, as a list of values over time.
- **Sample.** One value of a time series, with the time it was taken.
- **Scrape.** Prometheus asking a target for its metrics over the Hypertext Transfer Protocol (HTTP).
- **Target.** An address Prometheus scrapes, such as `10.255.0.1:9100`.
- **Exporter.** A small program that publishes a system's numbers as a page Prometheus can scrape.
  `node_exporter` publishes a Linux machine's counters.
- **Job.** A group of targets scraped the same way, named in Prometheus's configuration.
- **PromQL.** Prometheus's query language.
- **Recording rule.** A query Prometheus runs on a schedule, keeping the result as a new time series.
- **Alerting rule.** A query that, when it returns something for long enough, becomes an alert.
- **Receiver.** Where Alertmanager sends a notification: an email, a paging service, or a webhook (a web
  address it posts the message to).

## Pull: Prometheus asks, every few seconds

The design SoundCloud's engineers described has four parts: a data model with labels on every metric, a query
language over them, **servers that pull metrics from their targets over HTTP**, and servers that each
stand alone on local disk, with no shared storage to depend on. The pull model is where this Part starts.
(Who built it, and when, is in the Introduction.)

```show
title: What SoundCloud needed, and what Prometheus did about it
text: "The problem in 2012 and the design its engineers described in 2015 (Volz and Rabenstein, Prometheus: Monitoring at SoundCloud, January 2015; prometheus.io overview)."
simplifies: "Four of the design points; the push gateway for short-lived jobs and the alerting pieces are left out. Three instances stand for many thousands."
stage:
  nodes:
    disk: {at: [40, 130], icon: "💾", label: local disk}
    prom: {at: [240, 130], kind: server, label: Prometheus server}
    s1: {at: [450, 30], kind: server, label: service instance}
    s2: {at: [450, 130], kind: server, label: service instance}
    s3: {at: [450, 230], kind: server, label: service instance}
  links:
    - disk-prom
    - prom-s1
    - prom-s2
    - prom-s3
start:
  links: {disk:prom: none}
tables:
  "monitoring at SoundCloud":
    columns: [need, Prometheus's answer]
    rows: []
simulate:
  - caption: "The problem: hundreds of services and many thousands of instances, appearing and changing all the time. StatsD and Graphite had serious limitations (Volz and Rabenstein, 2015)."
    ports: {prom:s2: {text: serious limits, tone: bad}}
    tables: {"monitoring at SoundCloud": {set: [[many changing instances, "?"]]}}
  - caption: "2012: a pet project starts. Each metric carries labels, so data can be sliced by instance, service or endpoint."
    ports: {prom:s2: null, s1:prom: {text: labels, tone: ok}, s2:prom: {text: labels, tone: ok}, s3:prom: {text: labels, tone: ok}}
    tables: {"monitoring at SoundCloud": {set: [[many changing instances, labels on every metric]]}}
  - caption: "Collection: the Prometheus server pulls each target's metrics over HTTP, on its own schedule."
    send:
      - {from: prom, to: s1, label: HTTP pull}
      - {from: prom, to: s2, label: HTTP pull}
      - {from: prom, to: s3, label: HTTP pull}
      - {from: s1, to: prom, label: metrics, at: 0.8}
      - {from: s2, to: prom, label: metrics, at: 0.8}
      - {from: s3, to: prom, label: metrics, at: 0.8}
    tables: {"monitoring at SoundCloud": {set: [[collection, pull over HTTP]]}}
  - caption: "Each server stores data on its own local disk and needs no distributed storage, so a team can run its own."
    links: {disk:prom: up}
    send: [{from: prom, to: disk, label: store}]
    ports: {prom:disk: {text: standalone, tone: ok}}
    tables: {"monitoring at SoundCloud": {set: [[storage, standalone server]]}}
  - caption: "2016: Prometheus joins the Cloud Native Computing Foundation, its second project after Kubernetes (prometheus.io). The pull model is what this Part teaches."
    tables: {"monitoring at SoundCloud": {set: [[governance, "foundation project, 2016"]]}}
```

Prometheus's overview says it plainly: "time series collection happens via a pull model over HTTP". Each
target publishes a page of metrics; every **scrape interval** Prometheus fetches it and stores what it read.
The default interval is one minute (`scrape_interval`, "default = 1m") ([Prometheus: Configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/)); the labs use 5 seconds so that you
see changes while you watch.

Why pull instead of push? The Prometheus FAQ lists three advantages of pulling over HTTP: you can start extra
monitoring instances as needed, for example on your laptop while developing changes; you can more easily and
reliably tell if a target is down; and you can inspect a target's health by browsing to it ([Prometheus FAQ](https://prometheus.io/docs/introduction/faq/)). The FAQ is modest
about it: it calls pulling slightly better than pushing and says it should not be a major point when you
choose a monitoring system.

Because the server initiates each scrape, a second
Prometheus instance for testing needs no change on any router. The trade-off is reachability: Prometheus must
be able to open a connection to every target. For ephemeral and batch jobs that may not live long enough to be
scraped there is the Pushgateway, a go-between that jobs push their metrics to and Prometheus scrapes.

Pull has one big gift: Prometheus knows when it *couldn't* ask. For every scrape it writes a metric of its
own, `up`, which is "`1` if the instance is healthy, i.e. reachable, or `0` if the scrape failed". A router
that is quiet still answers, with `up` 1; a router whose exporter is unreachable gets `up` 0, and the targets
page gives the reason, such as "connection refused". That is the first place to look when a router
disappears from the graphs.

<details class="deeper"><summary>Going deeper: why local disk beat a distributed cluster</summary>

Prometheus also made an unusual storage choice: every server keeps its time series on its own local disk,
with no built-in clustering or replication. That sounds limiting until you remember when monitoring matters
most: during a major outage, when networks partition and distributed storage clusters are often the very
thing failing.

The Prometheus overview states that each server is standalone and does not depend on network storage or
other remote services, so it stays the system you can rely on when the rest of your infrastructure is
broken. The cost is that one server is neither arbitrarily scalable nor durable against a dead drive. Teams
that need high availability or years of history add independent replicas and remote storage on top, which
the scaling lab later in this module builds step by step.

</details>

```show
title: "A scrape cycle, and a target that doesn't answer"
text: "Prometheus on monitor asks three routers' node_exporters for their metrics every 5 seconds."
simplifies: "The three routers are reached directly; in the labs every scrape crosses r1."
stage:
  nodes:
    mon: {at: [80, 140], kind: server, label: "monitor (Prometheus)"}
    r1: {at: [480, 40], kind: router, label: "r1 :9100"}
    r2: {at: [480, 140], kind: router, label: "r2 :9100"}
    r3: {at: [480, 240], kind: router, label: "r3 :9100"}
  links: [mon-r1, mon-r2, mon-r3]
tables:
  "up (job routers)":
    columns: [router, up]
    rows:
      - [r1, "-"]
      - [r2, "-"]
      - [r3, "-"]
simulate:
  - caption: "Every 5 seconds Prometheus sends each target GET /metrics."
    send: [{from: mon, to: r1, label: "GET /metrics", color: "#1c7ed6"}, {from: mon, to: r2, label: "GET /metrics", color: "#1c7ed6"}, {from: mon, to: r3, label: "GET /metrics", color: "#1c7ed6"}]
  - caption: "r1 and r2 answer with a page of text, one line per time series. Prometheus stores each value with the scrape's time, and writes up 1 for both."
    send: [{from: r1, to: mon, label: "200 · metrics", color: "#2b8a3e"}, {from: r2, to: mon, label: "200 · metrics", color: "#2b8a3e"}]
    tables: {"up (job routers)": {set: [[r1, "1"], [r2, "1"]]}}
  - caption: "Nothing listens on r3's address and port, so the connection is refused. Prometheus stores no metrics for r3 this time, and writes up 0 with the error."
    send: [{from: mon, to: r3, label: "GET /metrics", color: "#c92a2a", drop: "connection refused"}]
    tables: {"up (job routers)": {set: [[r3, "0"]]}}
    ports: {mon:r3: {text: "up 0", tone: bad}}
  - caption: "On a graph, r3 simply stops; up says why. A target that is down and a router that is idle look different only because Prometheus does the asking."
```

```quiz
question: "r2 carried almost no traffic all night, and its graph is flat, close to zero. r3's graph has a gap. Which one may have a monitoring problem, and how do you tell?"
choices:
  - text: "r3: its gap means no samples were stored, and up for r3's target says whether the scrape failed"
    correct: true
    why: "A quiet router still answers the scrape (up 1) and reports zero growth; a missing sample means Prometheus couldn't ask, and up 0 with the last error says why."
  - text: "r2: a flat line near zero means the exporter stopped"
    why: "A stopped exporter leaves no samples at all, so the line would break, not lie flat."
  - text: "Neither: graphs always have gaps at night"
    why: "With a 5-second scrape and a reachable target, every interval has a sample."
```

## What a metric is

A metric page is plain text. Measured on r1's `node_exporter` in `auto-observability-troubleshooting`, a minute after the start:

```console
# HELP node_network_transmit_bytes_total Network device statistic transmit_bytes.
# TYPE node_network_transmit_bytes_total counter
node_network_transmit_bytes_total{device="eth1"} 12544
```

The `HELP` line says what it is, the `TYPE` line what kind of number, and the last line is one time series:
the name, its labels in braces, and the value. Prometheus's data model: "Every time series is uniquely
identified by its metric name and optional key-value pairs called labels" ([Prometheus: Data model](https://prometheus.io/docs/concepts/data_model/)). Each sample pairs a 64-bit
floating-point number with a millisecond-precision timestamp. When Prometheus stores it, it adds labels of
its own: `job` (the group of targets) and `instance` (the target's address and port) from the scrape, and in
the labs `router`.

Graphite, an older tool, names a series with dot-separated components that implicitly encode its dimensions,
such as router.r1.eth1.tx_bytes. Prometheus's comparison page contrasts that with Prometheus encoding
dimensions explicitly as key-value labels, which it says allows easy filtering, grouping, and matching by
those labels in the query language ([Prometheus: Comparison to alternatives](https://prometheus.io/docs/introduction/comparison/)).

The trade-off is **cardinality**, the number of distinct series. Prometheus's naming guidance warns that
every unique combination of label pairs is a new time series and can dramatically increase the data stored,
so unbounded values such as user IDs do not belong in labels.

The metric type tells you which math is safe to apply. Treating a counter like a gauge turns every router
reboot into a bogus cliff on a graph, while taking the rate of a gauge mistakes a normal drop for a counter
reset. Here is what each type means and what you ask of it:

| Type | Prometheus's words | Network examples | Ask it |
|---|---|---|---|
| counter | a value that "can only increase or be reset to zero on restart" | bytes sent, errors received, BGP session drops | how fast it grows: `rate()` |
| gauge | "a single numerical value that can arbitrarily go up and down" | BGP session up (1 or 0), prefixes received | its value now, or its lowest in a window |
| histogram | "counting them in configurable buckets" | how long a check took | percentiles over time |

A percentile is the value that a given share of the measurements are at or below: for the 95th, 95% of them.

A counter on its own says little: 6858 bytes received since the exporter started. What you want is how fast it
is growing, which is the next section.

```show
title: "Reading one scrape, line by line"
text: "r1's node_exporter page in auto-observability-stack, filtered to four metrics of eth1."
simplifies: "The page held 162 samples; four series and their TYPE lines are shown, HELP lines left out. The lab's grep names the four metrics; here it is shortened to <the four metrics>."
scene: {type: terminal, host: "monitor", prompt: "#", from: "auto-observability-stack, Part 1 output (node_exporter on r1)"}
simulate:
  - caption: "Prometheus would store each of these lines as one sample of one series. How many does r1 publish? 162 lines without the comments."
    run:
      cmd: "curl -s http://10.255.0.1:9100/metrics | grep -v '^#' | wc -l"
      out: |
        162
      hl: {"162": info}
  - caption: "The TYPE line comes first and says what kind of number follows. carrier_changes_total is a counter: it goes up by one each time eth1 loses or regains carrier."
    run:
      cmd: "curl -s http://10.255.0.1:9100/metrics | grep -E '<the four metrics>' | grep -E 'TYPE|eth1'"
      out: |
        # TYPE node_network_carrier_changes_total counter
        node_network_carrier_changes_total{device="eth1"} 2
        # TYPE node_network_mtu_bytes gauge
        node_network_mtu_bytes{device="eth1"} 1500
        # TYPE node_network_receive_bytes_total counter
        node_network_receive_bytes_total{device="eth1"} 6858
        # TYPE node_network_up gauge
        node_network_up{device="eth1"} 1
      hl: {"carrier_changes_total counter": info, "{device=\"eth1\"} 2": info}
  - caption: "The name, then the labels in braces, then the value. device=\"eth1\" is what makes this a different series from the same metric on eth2."
    run:
      hl: {"{device=\"eth1\"} 6858": ok}
  - caption: "Gauges are read as they are: the MTU is 1500 and the interface is up (1). Counters are read by how fast they grow, so 6858 bytes means nothing until rate() compares it with the last scrape."
    run:
      hl: {"mtu_bytes gauge": ok, "node_network_up gauge": ok, "receive_bytes_total counter": warn}
```

```quiz
question: "Which of these is a counter you would read with rate(), not as it is?"
choices:
  - text: "node_network_receive_bytes_total"
    correct: true
    why: "Its TYPE line says counter: it only grows (or resets to zero when the exporter restarts), so the useful question is how fast."
  - text: "node_network_mtu_bytes"
    why: "A gauge: the MTU is a value now, not a total."
  - text: "node_network_up"
    why: "A gauge that is 1 or 0: read it as it is."
```

## Asking questions: instant and range

PromQL selects series by name and labels. `node_network_transmit_bytes_total{router="r1"}` is an **instant
vector**: the latest sample of each matching series. Add a duration in brackets and it becomes a **range
vector**, which "select[s] a range of samples back" from now: `[1m]` is every sample of the last minute.

`rate()` turns a counter's range into a speed: it "calculates the per-second average rate of increase of the
time series in the range vector", and a counter that drops to zero because the exporter restarted is
handled for you: "Breaks in monotonicity (such as counter resets due to target restarts) are automatically
adjusted for" ([Prometheus: rate()](https://prometheus.io/docs/prometheus/latest/querying/functions/#rate)). Bytes per second times 8 is bits per second, the unit links are sold in.

The range must hold enough samples to see an increase. To measure an increase you need at least two points,
so the range has to span at least two scrapes. Measured in the labs, with a 5-second scrape: a `[1m]` range
held 12 samples and `rate()` returned a value, while a `[4s]` range held one sample and returned nothing at
all. Grafana offers a variable, `$__rate_interval`,
for exactly this choice, so a panel's range follows the data source's scrape interval.

<details class="deeper"><summary>Going deeper: staleness and the five-minute lookback</summary>

Series from different routers do not precisely align in time. When you run an instant query such as a sum across
three routers, Prometheus must pick one value per series at the exact evaluation timestamp. To do that, it
looks backward for the newest sample within a lookback period, which defaults to five minutes ([Prometheus: Querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/)).

Without a safeguard, a router that disappears would keep showing its last value for five minutes, making a
dead link look alive. Prometheus solves this with explicit staleness markers: when a target stops returning
a series or is removed from scraping, Prometheus records a staleness marker so any query after that point
treats the series as absent immediately instead of repeating stale data.

</details>

```show
title: "rate() over a range of samples"
text: "One byte counter on r1, scraped every 5 seconds, asked with two ranges."
simplifies: "Labels other than device and router left out of the answers; one interface shown."
scene: {type: terminal, host: "monitor", prompt: "#", from: "auto-observability-troubleshooting, Prometheus 2.52, scrape every 5 s"}
simulate:
  - caption: "How many samples does a one-minute range hold? count_over_time counts them: 12, one every 5 seconds."
    run:
      cmd: "prom 'count_over_time(node_network_transmit_bytes_total{router=\"r1\",device=\"eth1\"}[1m])'"
      out: |
        device=eth1 instance=10.255.0.1:9100 job=routers router=r1  12
      hl: {"  12": ok}
  - caption: "rate() over that minute divides the increase by the time between the first and last sample; times 8 gives bits per second."
    run:
      cmd: "prom 'rate(node_network_transmit_bytes_total{router=\"r1\",device=\"eth1\"}[1m]) * 8'"
      out: |
        device=eth1 instance=10.255.0.1:9100 job=routers router=r1  1336.7519502482135
      hl: {"1336.7519502482135": ok}
  - caption: "A 4-second range is shorter than the scrape interval: it holds one sample at most."
    run:
      cmd: "prom 'count_over_time(node_network_transmit_bytes_total{router=\"r1\",device=\"eth1\"}[4s])'"
      out: |
        device=eth1 instance=10.255.0.1:9100 job=routers router=r1  1
      hl: {"  1": warn}
  - caption: "With one sample there is no increase to measure, so rate() returns nothing at all: not zero, no series. A panel built on it says No data."
    run:
      cmd: "prom 'rate(node_network_transmit_bytes_total{router=\"r1\",device=\"eth1\"}[4s])'"
      out: ""
```

A query you run again and again is better kept as a **recording rule**: Prometheus evaluates it on a schedule
and stores the result under a new name. Without recording rules, every engineer who opens a busy dashboard
forces Prometheus to evaluate the same expression over raw samples at read time. Recording rules shift that work to evaluation time: they "allow you to precompute frequently
needed or computationally expensive expressions" at the small cost of storing one extra series.

The naming convention is "`level:metric:operations`", as in the labs'
`instance_device:node_network_transmit_bits:rate1m` ([Prometheus: Recording rules practices](https://prometheus.io/docs/practices/rules/)). The name is a promise about the expression: a rule
called `rate1m` should compute a rate over one minute.

```quiz
question: "A panel draws rate(node_network_transmit_bytes_total[10s]), and Prometheus scrapes every 30 seconds. What does the panel show?"
choices:
  - text: "Nothing: a 10-second range holds at most one sample 30 seconds apart, so rate() has no increase to compute"
    correct: true
    why: "The range must span at least two scrapes; with a 30 s interval that means well over 30 s."
  - text: "The same graph as with [1m], only less smooth"
    why: "That's true only while the range still holds two samples or more."
  - text: "Zero, because nothing changed in 10 seconds"
    why: "An empty result is not zero: no series comes back at all."
```

## Alerts: inactive, pending, firing

An **alerting rule** is a query with a condition, such as `frr_bgp_peer_up == 0`. While the query returns
nothing, the alert is inactive. When it returns a series, the alert becomes **pending**; Prometheus's
documentation: "Elements that are active, but not firing yet, are in the pending state." The optional `for`
clause sets how long: Prometheus waits "a certain duration between first encountering" the condition and
firing. Only then is the alert **firing**, and only firing alerts go to Alertmanager.

`for` is how a team trades speed for calm: a BGP session that flaps for 3 seconds should not wake anyone at
night, one that stays down for 20 seconds should. (A session or an alert **flaps** when it keeps coming and
going.) Google learned the same with Borgmon, its internal monitoring system, as its Site
Reliability Engineering (SRE) book tells: alerts can "flap", so its rules allow a minimum duration the condition must hold, typically at least two rule evaluation
cycles so that one missed collection can't cause a false alert ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

Each alert carries labels (`severity: critical`) and
annotations (a summary for the person who reads it).

```show
title: "BGPPeerDown from pending to resolved"
text: "r3's session to r1 goes down; the rule says frr_bgp_peer_up == 0 for 20 seconds."
simplifies: "Times from two runs of the same lab (the first for pending and firing, the second for the page and its resolution); rule evaluations every 5 seconds drawn only where the state changes."
scene:
  type: ladder
  parties: [{r1: r1's exporter}, {prom: Prometheus}, {am: Alertmanager}, {pager: pager}]
  from: "auto-observability-troubleshooting, Prometheus 2.52, Alertmanager 0.27, Dec 20 2026"
simulate:
  - caption: "The session drops. At the next scrape r1's exporter reports frr_bgp_peer_up 0 for peer 10.255.0.3, the rule's query returns that series, and the alert is pending (07:24:34)."
    send: [{from: r1, to: prom, label: "frr_bgp_peer_up 0", time: "07:24:34"}]
    mark: {prom: {text: pending, tone: warn}}
  - caption: "Still true 20 seconds later: the alert fires (07:24:54) and Prometheus sends it to Alertmanager with its labels, severity critical among them."
    send: [{from: prom, to: am, label: "BGPPeerDown firing", time: "07:24:54"}]
    mark: {prom: {text: firing, tone: bad}}
  - caption: "Alertmanager waits group_wait for related alerts, picks the receiver from its routing tree, and sends one notification. In the first run its first attempt left 8 seconds after firing."
    send: [{from: am, to: pager, label: "webhook POST: firing", time: "+8 s"}]
  - caption: "The session comes back. The query returns nothing, the alert resolves, and since the receiver has send_resolved, the pager hears that too: 30 seconds after the page in the second run."
    send: [{from: r1, to: prom, label: "frr_bgp_peer_up 1"}, {from: am, to: pager, label: "webhook POST: resolved", time: "+30 s"}]
    mark: {prom: {text: inactive, tone: ok}}
```

```quiz
question: "BGPPeerDown has for: 20s. r3's session drops for 12 seconds, comes back, and drops again 30 seconds later for good. When does the alert fire?"
choices:
  - text: "20 seconds after the second drop: the first one ended while the alert was still pending, so its clock started again"
    correct: true
    why: "for: counts how long the condition has been true without a break. The first outage went back to inactive; the second has to last 20 s on its own."
  - text: "8 seconds after the second drop, since 12 + 8 = 20"
    why: "Pending time isn't added up across outages: the alert left pending when the session came back."
  - text: "At once, because the session flapped"
    why: "for: holds an alert in pending exactly to keep short flaps from paging anyone."
```

## Alertmanager: who gets told

Prometheus decides *that* something is wrong; Alertmanager decides *who hears about it, and how often*. Why
split those two jobs into separate programs? In production, teams run multiple Prometheus servers for high
availability or across sites. If each Prometheus paged on its own, one router outage would fire duplicate
pages from every server, and silencing a maintenance window would mean editing every Prometheus separately.
Centralizing routing, deduplication, and silences in Alertmanager lets Prometheus stay focused on scraping
and rule evaluation.

One Alertmanager can serve many Prometheus servers: it deduplicates, groups and routes their alerts, and
silences and inhibits them ([Alertmanager overview](https://prometheus.io/docs/alerting/latest/alertmanager/)).

Its configuration is a **routing tree**: "Every alert enters the routing tree at the configured top-level
route", then walks down the child routes whose `matchers` it fulfils. The order matters: "If `continue` is
set to false, it stops after the first matching child." The route it stops at names the **receiver**.

Three more ideas keep a bad night bearable, all from Alertmanager's documentation:

- **Grouping** "categorizes alerts of similar nature into a single notification": twenty routers losing the
  same upstream are one page, not twenty.
- **Inhibition** suppresses "notifications for certain alerts if certain other alerts are already firing".
- **Silences** "mute alerts for a given time", for planned work.

Three timers control how fast and how often Alertmanager speaks, and getting them wrong either delays an
incident response or floods the on-call phone: `group_wait` waits before the first notification of a new
group (default 30s) so sibling alerts can arrive and merge into one page; `group_interval` waits before
sending updates when new alerts join or leave an active group (default 5m); and `repeat_interval` waits
before resending an unchanged firing alert (default 4h) ([Alertmanager: Configuration](https://prometheus.io/docs/alerting/latest/configuration/)). The labs shorten the first two so that you see them
in minutes.

A route that sends to the wrong receiver fails quietly: Prometheus shows the alert firing, Alertmanager
shows it active, and the person never hears. With Alertmanager's command-line client,
`amtool config routes test` prints the receivers a set of labels
would reach, without sending anything, so you can test the tree before you trust it.

<details class="deeper"><summary>Going deeper: what Prometheus kept from Borgmon</summary>

Wilkinson's chapter adds that Prometheus shares many similarities with Borgmon, especially in the rule language. Three
of them appear in this lesson ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)):

- **A metric for a failed scrape.** Borgmon recorded "synthetic" variables for each target, such as whether it
  responded to a collection, so that rules could easily detect a task that was unavailable.
- **Rule names in three parts.** Borgmon's rules already named their results that way, such as
  task:http_requests:rate10m for each task's request rate over 10 minutes.
- **A central Alertmanager.** Each Borgmon sent its alerts to a centrally run service already called the
  Alertmanager, which routed each notification to the right destination. It could inhibit some alerts while
  others were active, and deduplicate the same alert, with the same labels, arriving from several Borgmon.

</details>

```show
title: "One alert through the routing tree"
text: "The alerts lab's alertmanager.yml, drawn as the tree Alertmanager walks. BGPPeerDown arrives for r3."
simplifies: "The top-level route only, as in the alerts lab; child routes (routes:) would hang under it and be tried in order."
scene:
  type: tree
  layout: outline
  from: "auto-observability-alerts, Task 1 alertmanager.yml and alerts.yml"
  nodes:
    - {id: route, label: "route (top level)"}
    - {id: gby, label: "group_by", parent: route}
    - {id: gwait, label: "group_wait: 5s", parent: route}
    - {id: gint, label: "group_interval: 30s", parent: route}
    - {id: rep, label: "repeat_interval: 4h", parent: route}
    - {id: rcv, label: "receiver: pager", parent: route}
    - {id: receivers, label: "receivers"}
    - {id: pager, label: "pager", parent: receivers}
    - {id: hook, label: "webhook 127.0.0.1:9099", parent: pager}
    - {id: sres, label: "send_resolved: true", parent: pager}
start: {mark: {gby: {text: "alertname, router", tone: muted}}}
simulate:
  - caption: "The alert arrives with its labels: alertname BGPPeerDown, router r3, severity critical. Every alert enters at the top-level route."
    mark: {route: {text: "BGPPeerDown r3", tone: info}}
  - caption: "There are no child routes to try, so the walk stops here and the route's receiver, pager, is the one."
    mark: {rcv: {text: matched, tone: ok}}
  - caption: "group_by puts it in the group alertname=BGPPeerDown, router=r3. An InterfaceErrors alert for r2 would start a group of its own."
    mark: {gby: {text: "group BGPPeerDown/r3", tone: info}}
  - caption: "A new group waits group_wait (5 s) for related alerts, then one notification goes out."
    mark: {gwait: {text: waited, tone: info}, hook: {text: "POST firing", tone: warn}}
  - caption: "Still firing later? Changes to the group go out after group_interval (30 s); the same alert is repeated only after repeat_interval (4 h). When it clears, send_resolved tells the pager."
    mark: {gint: muted, rep: muted, sres: {text: "POST resolved", tone: ok}}
```

```quiz
question: "BGPPeerDown is firing in Prometheus and listed in Alertmanager, but the on-call phone got nothing. Which question narrows it down fastest?"
choices:
  - text: "Which receiver does an alert with these labels reach in the routing tree, and what happened when Alertmanager notified it?"
    correct: true
    why: "Prometheus did its part; the routing tree decides the receiver, and Alertmanager's log and metrics say whether that notification worked."
  - text: "Is the for: duration long enough?"
    why: "for: only delays firing, and the alert is already firing."
  - text: "Is the exporter on r1 still running?"
    why: "Without it the alert couldn't be firing on BGP state at all."
```

## Grafana: dashboards as code

Grafana draws what Prometheus answers, and stores no measurements of its own. Keeping visualization separate
from storage lets one dashboard tool query Prometheus alongside logs, traces, or SQL databases without
copying data into a second database. A **data source** tells it where Prometheus is; a **dashboard** is a
set of panels, each with a PromQL query; a **variable** such as `$router` lets one dashboard show any router.
Every panel query runs in Prometheus, so a panel that says No data is a query that returned nothing; ask
Prometheus the same query and you see the same emptiness.

Dashboards clicked together in the browser get lost and drift between colleagues: someone edits a panel
during an outage, forgets to document it, and a rebuild wipes the change away. Grafana can instead read
data sources and dashboards from files at start-up (**provisioning**): "You can manage dashboards in Grafana
by adding one or more YAML configuration files". With `allowUiUpdates` false, "you can't save changes to a
provisioned dashboard" from the browser ([Grafana: Provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/)), so the file in the repository stays the truth, reviewed like any
other code.

```show
title: "What Grafana reads at start-up"
text: "The files the labs' monitor host gives Grafana, and what each one does when Grafana starts."
simplifies: "Paths shortened under /etc/grafana and /var/lib/grafana; one dashboard and its two panels."
scene:
  type: tree
  layout: outline
  from: "auto-observability series: monitor.sh provisioning files and routers.json"
  nodes:
    - {id: prov, label: "provisioning/"}
    - {id: ds, label: "datasources/", parent: prov}
    - {id: dsf, label: "prometheus.yaml", parent: ds}
    - {id: db, label: "dashboards/", parent: prov}
    - {id: dbf, label: "pyite.yaml", parent: db}
    - {id: dir, label: "dashboards/ (var/lib)"}
    - {id: json, label: "routers.json", parent: dir}
    - {id: p1, label: "panel: Traffic sent", parent: json}
    - {id: p2, label: "panel: BGP sessions up", parent: json}
simulate:
  - caption: "Grafana reads the data source file: one Prometheus, uid prom, at http://127.0.0.1:9090, the default."
    mark: {dsf: {text: "Prometheus, uid prom", tone: ok}}
  - caption: "It reads the dashboard provider pyite: load every file in /var/lib/grafana/dashboards, and allowUiUpdates false."
    mark: {dbf: {text: "allowUiUpdates false", tone: info}}
  - caption: "It loads routers.json, whose two panels each hold a PromQL query for the data source uid prom."
    mark: {json: {text: "uid routers", tone: ok}, p1: info, p2: info}
  - caption: "Someone edits a panel in the browser and presses Save: Grafana refuses, because the dashboard is provisioned and UI updates are off. The change has to go into routers.json, through review."
    mark: {json: {text: "save refused", tone: warn}}
```

```quiz
question: "A colleague fixed a panel's query in the browser last week, and after Grafana restarted the old query was back. Why?"
choices:
  - text: "The dashboard is provisioned from a file, and Grafana loads the file again; the fix belonged in the file"
    correct: true
    why: "With provisioning the file is the truth. allowUiUpdates false refuses the save outright, which makes the mistake visible at once."
  - text: "Grafana keeps only one week of dashboard history"
    why: "Nothing expired: the provisioned file was read again."
  - text: "Prometheus reset its recording rules"
    why: "A panel's query lives in Grafana's dashboard, not in Prometheus."
```

## What to watch on a network

Rob Ewaschuk's chapter of Google's SRE book: "The four golden signals of monitoring are latency, traffic,
errors, and saturation" ([Ewaschuk, SRE book ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)). For a network they become round-trip time, bits per second per interface, errored
frames and drops, and how full the links are. Add the control plane, which carries none of the traffic but
decides all of it: BGP sessions up, prefixes received, OSPF neighbors in the Full state.

Prometheus's own advice for alerts is short: "keep alerting simple, alert on symptoms, have good consoles to
allow pinpointing causes" ([Prometheus: Alerting practices](https://prometheus.io/docs/practices/alerting/)). The same page says to alert on symptoms associated with end-user pain rather than
trying to catch every possible way that pain could be caused, and to avoid pages where there is nothing to do.

A failed upstream BGP session is one symptom that many different underlying faults can
produce; a brief processor spike is a cause that may hurt nobody. Put symptoms on the pager and causes on your Grafana dashboards so the engineer who wakes up can find out why.

```show
title: "The four golden signals, on these routers"
text: "Each signal from the SRE book, and the series in the labs that answers it."
simplifies: "Metric names from the auto-observability labs; latency has no series there, since no lab runs a probe."
scene: {type: table, from: "auto-observability series: node_exporter, exporter and alerts labs"}
tables:
  signals:
    columns: [signal, on a network, series in the labs]
    rows:
      - [latency, round-trip time, "none: needs a probe"]
      - [traffic, bits per second, "…transmit_bits:rate1m"]
      - [errors, errored frames, node_network_receive_errs_total]
      - [saturation, how full a link is, "rate1m against link speed"]
      - [control plane, BGP sessions up, frr_bgp_peer_up]
simulate:
  - caption: "Traffic: the recording rule instance_device:node_network_transmit_bits:rate1m, bits per second per interface."
    mark: {signals: {traffic: ok}}
  - caption: "Errors: a counter of errored frames; the InterfaceErrors alert asks whether it grew in the last 2 minutes."
    mark: {signals: {errors: ok}}
  - caption: "Saturation: the same rate compared with what the link can carry. Control plane: frr_bgp_peer_up, the exporter you write, and the BGPPeerDown alert."
    mark: {signals: {saturation: info, "control plane": ok}}
  - caption: "Latency has no series in these labs: node_exporter counts, it doesn't measure delay. A probe that sends packets and times them would add it."
    mark: {signals: {latency: warn}}
```

```quiz
question: "Which alert follows Prometheus's advice to alert on symptoms?"
choices:
  - text: "The BGP session to the upstream has been down for 20 seconds"
    correct: true
    why: "Someone must act on it, and traffic is already affected."
  - text: "A router's CPU went above 50% for one scrape"
    why: "A possible cause, seen once: a console shows it, a page for it is noise."
  - text: "Any counter increased"
    why: "Counters increase all the time; a pager that rings for them gets ignored."
```

## Summary

- Prometheus pulls: every scrape interval it asks each target for a page of metrics over HTTP and stores what it
  read. It must therefore be able to reach every target.
- For every scrape Prometheus writes a metric of its own, up: 1 if the scrape worked, 0 if it failed. That tells
  a target that can't be reached from a router that is quiet.
- A time series is one metric name with one set of labels. Every new combination of labels is a new series, so
  unbounded values don't belong in labels.
- Read a counter by how fast it grows and a gauge as it is. The rate function needs a range that holds at least
  two samples; with fewer it returns nothing, which is not the same as zero.
- A recording rule stores the result of a query as a new series, so a busy dashboard doesn't compute it again and
  again.
- An alert goes from inactive to pending to firing. The rule's "for" time holds short flaps back, at the price of
  hearing about a real outage later.
- Prometheus decides that something is wrong; Alertmanager decides who hears about it and how often, by walking a
  routing tree to a receiver.
- Grafana stores no measurements. Dashboards kept as provisioned files can be reviewed like code and survive a
  rebuild. Page on symptoms, and keep causes on the dashboards.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Scrape interval | How often Prometheus fetches each target's page; 1 minute by default, 5 seconds in the labs | Pull: Prometheus asks, every few seconds |
| Exporter | A small program that publishes a system's numbers as a page Prometheus can scrape | Concepts for this lesson |
| Time series | One metric with one set of labels, as a list of values over time | What a metric is |
| Cardinality | The number of distinct series | What a metric is |
| Counter | A value that only increases, or resets to zero on restart | What a metric is |
| Gauge | A single value that can go up and down | What a metric is |
| Instant vector | The latest sample of each matching series | Asking questions: instant and range |
| Range vector | Every sample of each matching series over a window of time | Asking questions: instant and range |
| Recording rule | A query run on a schedule, its result stored as a new series | Asking questions: instant and range |
| Pending | The state of an alert whose condition is true, but not yet for long enough to fire | Alerts: inactive, pending, firing |
| Routing tree | Alertmanager's configuration, walked from the top route to the receiver that matches | Alertmanager: who gets told |
| Provisioning | Grafana reading its data sources and dashboards from files | Grafana: dashboards as code |

## Check your understanding

1. r3 vanished from every graph, and r3 itself works fine. What does Prometheus record that tells you where
   to look next?

   <details class="deeper"><summary>Answer</summary>

   `up` for r3's target is 0, and the targets page shows the scrape's last error, such as connection refused
   or a timeout. That points at the exporter's side: what it listens on, and whether monitor can reach it.

   </details>

2. Why does a BGP drop counter keep the evidence of a 3-second outage when the `frr_bgp_peer_up` gauge
   doesn't?

   <details class="deeper"><summary>Answer</summary>

   The gauge went back to 1 before the next scrape could see 0; the counter went up by one and never comes
   down, so `increase()` over the window shows it.

   </details>

3. A panel built on `rate(x[5s])` shows No data with a 5-second scrape interval. Why, and what range would
   you choose?

   <details class="deeper"><summary>Answer</summary>

   The range holds at most one sample, and `rate()` needs at least two to see an increase. Use a range that
   spans several scrapes, such as `[1m]`, or Grafana's `$__rate_interval`.

   </details>

4. An alert has `for: 20s`. The session is down for 10 seconds and comes back. Who is told?

   <details class="deeper"><summary>Answer</summary>

   Nobody: the alert was pending and went back to inactive without firing. Only firing alerts reach
   Alertmanager.

   </details>

5. Critical alerts fire, but only warnings reach the pager. Where in Alertmanager's configuration do you
   look, and with which command can you check it without waiting for an outage?

   <details class="deeper"><summary>Answer</summary>

   The routing tree: a child route whose matchers catch `severity="critical"` names a different receiver,
   and without `continue` the walk stops there. `amtool config routes test severity=critical` prints the
   receiver such an alert reaches.

   </details>

## Where you'll see this

- `auto-observability-stack`: Prometheus scraping three routers, targets and `up`, and Grafana's data source.
- `auto-observability-promql`: `rate()`, `sum by`, `topk` and recording rules.
- `auto-observability-exporter`: an exporter of your own for BGP and OSPF, and the textfile collector.
- `auto-observability-dashboards`: a dashboard with a router variable, kept as provisioned JSON.
- `auto-observability-alerts`: alerting rules, Alertmanager and a pager, with a real BGP outage.
- The lab "When one Prometheus isn't enough": retention, replicas, a long-term store and a dead man's switch.
- The lab "Capacity planning from interface counters": percentiles, headroom, and an alert before a link fills.
- `auto-observability-troubleshooting`: three tickets, from a missing router to a page that never came.
- `auto-telemetry-frr`: pull compared with push, in the Networking automation lessons.

## Reference

- Julius Volz and Björn Rabenstein, ["Prometheus: Monitoring at SoundCloud"](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud), SoundCloud Backstage Blog, 26 January 2015: hundreds of services and many thousand instances; StatsD and Graphite's "serious limitations"; a colleague's 2012 pet project (Matt T. Proud); labels, a query language, pull over HTTP, standalone servers on local disk (Introduction, pull).
- [Prometheus documentation: Overview](https://prometheus.io/docs/introduction/overview/): originally built at SoundCloud, since 2012; joined the Cloud Native Computing Foundation in 2016 as its second hosted project after Kubernetes; standalone servers independent of network storage during outages (pull).
- Cloud Native Computing Foundation, ["Cloud Native Computing Foundation accepts Prometheus as second hosted project"](https://www.cncf.io/announcements/2016/05/09/cloud-native-computing-foundation-accepts-prometheus-as-second-hosted-project/), 9 May 2016: accepted as an incubated project; inspired by Borgmon (Introduction).
- Cloud Native Computing Foundation, ["Cloud Native Computing Foundation announces Prometheus graduation"](https://www.cncf.io/announcements/2018/08/09/prometheus-graduates/), 9 August 2018: the second project to graduate, after Kubernetes; users including DigitalOcean and Uber; Red Hat and SUSE on using it in their offerings (Introduction).
- [Kubernetes: Metrics for Kubernetes system components](https://kubernetes.io/docs/concepts/cluster-administration/system-metrics/): components emit metrics in Prometheus format on `/metrics`; a Prometheus server to gather them in production (Introduction).
- [Graphite FAQ](https://graphite.readthedocs.io/en/latest/faq.html), Graphite documentation: initially developed by Chris Davis at Orbitz, first written in 2006, now developed by a team of volunteers (Introduction).
- Torkel Ödegaard, ["The (Mostly) Complete History of Grafana UX"](https://grafana.com/blog/2019/09/03/the-mostly-complete-history-of-grafana-ux/), Grafana Labs blog, 2019: Kibana 3 (for logs in Elasticsearch) as the starting point, less visual noise, an easier editor for Graphite's nested expressions, Grafana v1 in 2014 with a graph panel forked from Kibana's histogram panel for Graphite only, the "Democratize metrics" poster (Introduction).
- Michelle Tan, ["'The Story of Grafana' documentary: The business of open source"](https://grafana.com/blog/the-story-of-grafana-documentary-the-business-of-open-source/), Grafana Labs blog, 19 January 2024: Grafana Labs founded in 2014 as Raintank (Introduction).
- [Prometheus: FAQ](https://prometheus.io/docs/introduction/faq/): why Prometheus pulls over HTTP rather than pushes (detecting dead targets, running local test instances, manual browser inspection), the "slightly better" caveat, and the Pushgateway when you must push (pull).
- [Prometheus: Comparison to alternatives (Graphite)](https://prometheus.io/docs/introduction/comparison/): Graphite dot-separated names implicitly encode dimensions; Prometheus encodes them explicitly as labels (what a metric is).
- [Prometheus: Metric and label naming](https://prometheus.io/docs/practices/naming/): every unique combination of label pairs is a new time series; avoid high-cardinality labels (what a metric is).
- Jamie Wilkinson, ["Practical Alerting from Time-Series Data"](https://sre.google/sre-book/practical-alerting/), chapter 10 of Betsy Beyer, Chris Jones, Jennifer Petoff and Niall Richard Murphy (eds.), *Site Reliability Engineering*, O'Reilly, 2016 (editors and year as the book's own [Preface](https://sre.google/sre-book/preface/) gives them): Borgmon built shortly after Borg (2003); ten years from check scripts to time series and a rule language; Borgmon fetches a /varz page from each target at set intervals; "synthetic" per-target variables; rule names such as task:http_requests:rate10m; a minimum duration against flapping, typically two evaluation cycles; the central Alertmanager that routes, inhibits and deduplicates; Prometheus shares many similarities with Borgmon (Introduction, alerts, Alertmanager Going deeper).
- [Wikipedia: Prometheus (software), History](https://en.wikipedia.org/wiki/Prometheus_(software)#History): the design was influenced by Borgmon (Introduction).
- [Prometheus Pushgateway README](https://github.com/prometheus/pushgateway): exists so ephemeral and batch jobs, which may not live long enough to be scraped, can push metrics (pull).
- [Prometheus: Storage](https://prometheus.io/docs/prometheus/latest/storage/): local storage is not clustered or replicated, nor arbitrarily scalable or durable (pull, Going deeper).
- [Prometheus: Overview](https://prometheus.io/docs/introduction/overview/): "time series collection happens via a pull model over HTTP" (pull).
- [Prometheus: Configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `scrape_interval` "default = 1m", `scrape_timeout` "default = 10s" (pull).
- [Prometheus: Jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/): `up` is "`1` if the instance is healthy, i.e. reachable, or `0` if the scrape failed" (pull).
- [Prometheus: Data model](https://prometheus.io/docs/concepts/data_model/): a series "uniquely identified by its metric name and optional key-value pairs called labels"; samples hold a 64-bit floating-point value and a millisecond-precision timestamp (what a metric is).
- [Prometheus: Metric types](https://prometheus.io/docs/concepts/metric_types/): counter, gauge and histogram (what a metric is).
- [Prometheus: Querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/): instant and range vector selectors, durations such as `[5m]`, staleness markers and the 5-minute default lookback period (asking questions).
- [Prometheus: Query functions, rate()](https://prometheus.io/docs/prometheus/latest/querying/functions/#rate): "per-second average rate of increase", counter resets "automatically adjusted for", counters only (asking questions).
- [Prometheus: Recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/) and [Recording rules practices](https://prometheus.io/docs/practices/rules/): "precompute frequently needed or computationally expensive expressions"; "`level:metric:operations`" (recording rules).
- [Prometheus: Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): the `for` clause, pending and firing (alerts).
- [Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): deduplicating, grouping and routing; silencing and inhibition (Alertmanager).
- [Alertmanager: Configuration](https://prometheus.io/docs/alerting/latest/configuration/): the routing tree, matchers, `continue`, `group_wait` (30s), `group_interval` (5m), `repeat_interval` (4h) (Alertmanager).
- [Alertmanager README](https://github.com/prometheus/alertmanager): `amtool config routes test` prints the receivers an alert would match (Alertmanager).
- [Prometheus: Alerting practices](https://prometheus.io/docs/practices/alerting/): "alert on symptoms" (what to watch).
- [node_exporter README](https://github.com/prometheus/node_exporter): port 9100 by default; the textfile collector (what a metric is).
- [Grafana: Provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/): data sources and dashboards from YAML files, `allowUiUpdates` (Grafana).
- [Grafana: Prometheus query editor](https://grafana.com/docs/grafana/latest/datasources/prometheus/query-editor/): `rate(...[$__rate_interval])` (asking questions).
- Rob Ewaschuk, ["Monitoring Distributed Systems"](https://sre.google/sre-book/monitoring-distributed-systems/), chapter 6 of the same SRE book: the four golden signals (what to watch).
- Measured for this lesson in `auto-observability-troubleshooting` (Prometheus 2.52, Alertmanager 0.27, Grafana 11.0, Dec 20 2026): the metric lines shown, the sample counts in a `[1m]` and a sub-interval range, and BGPPeerDown through pending, firing and resolved.
