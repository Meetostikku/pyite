# A gnmic pipeline for two routers, and the series it makes

## Before you start

- `tel-primer`: dial-in and dial-out, encodings, OpenConfig against native paths, cadence against cardinality, a collector's three stages, and streaming push against scraped pull. This lab builds the pipeline that reading describes.
- `auto-telemetry`: one subscription with gnmic, a client for the gRPC Network Management Interface (gNMI), and a file output. Here the same tool runs for hours, for two routers, and feeds Prometheus.
- `auto-observability-stack`: Prometheus scrapes (fetching a page of numbers on a timer) and Grafana panels. You don't set either up from nothing here: both already run on `collector`.

## Scenario

A small provider network has two Nokia SR Linux routers, `srl1` and `srl2`, and one FRRouting (FRR) router, `r1`, between them. Customer traffic goes from `cli1`, behind `srl1`, to `srv1`, behind `srl2`, through `r1`. Every router has its own link to `collector` on a telemetry local area network (LAN), so watching the network never shares a link with the traffic it watches.

The team wants one place for every router's interface counters. The SR Linux routers can stream them over gNMI. FRR can't, so `r1` runs two **exporters**, small programs that publish a page of numbers, and Prometheus fetches those pages instead. Your job: build the gNMI half with gnmic, keep only what the team needs, draw it in Grafana, and put `r1` beside it.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | a customer's host | | eth1 192.168.1.10/24 → srl1 |
| srl1 | SR Linux, autonomous system (AS) 65001, a gNMI target | 10.255.0.1 | e1-1 192.168.1.1/24 → cli1, e1-2 10.0.1.0/31 → r1, e1-3 172.16.1.1/24 → collector |
| r1 | FRR, AS 65000, node_exporter, frr_exporter and snmpd | 10.255.0.3 | eth1 10.0.1.1/31 → srl1, eth2 10.0.2.0/31 → srl2, eth3 172.16.3.1/24 → collector |
| srl2 | SR Linux, AS 65002, a gNMI target | 10.255.0.2 | e1-1 10.0.2.1/31 → r1, e1-2 192.168.2.1/24 → srv1, e1-3 172.16.2.1/24 → collector |
| srv1 | a server, iperf3 server | | eth1 192.168.2.10/24 → srl2 |
| collector | gnmic, Prometheus, Alertmanager, Grafana, snmp_exporter | | eth1 172.16.1.10/24 → srl1, eth2 172.16.2.10/24 → srl2, eth3 172.16.3.10/24 → r1 |

The routers speak the Border Gateway Protocol (BGP) with each other: each SR Linux router announces its customer LAN, and `r1` passes it on. The telemetry LANs aren't announced, so the collector can reach each router but nothing else. Prometheus and Grafana already run on `collector`; Prometheus has nothing to scrape until you add a file to `/etc/prometheus/scrape.d/`.

## Concepts for this lab

**A collector that keeps running.** In `auto-telemetry`, gnmic ran for a few seconds and stopped. A collector is the same program left running: it holds one subscription open to each target, and passes every update through its three stages, as `tel-primer` showed: **subscribe** (the targets and paths), **process** (processors that change or drop what arrives), **output** (where it goes). This lab's output is gnmic's **Prometheus output**: gnmic holds the metrics it receives in an in-memory cache and builds a web page from the cache on port 9804, in the format Prometheus scrapes ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)).

```mermaid
flowchart LR
  S1["srl1"] -->|"gNMI stream<br/>TCP 57400"| G["gnmic on collector<br/>subscribe → process → output"]
  S2["srl2"] -->|"gNMI stream"| G
  G -->|"newest values<br/>127.0.0.1:9804/metrics"| P["Prometheus<br/>scrapes every 10 s"]
  P --> GR["Grafana panel"]
  R1["r1: node_exporter :9100<br/>frr_exporter :9342"] -->|"answers each scrape"| P
```

Two halves of the same picture meet at Prometheus. On the left, the routers push and gnmic holds what they send. On the right, Prometheus pulls from `r1` whenever its scrape interval says so.

**A series.** Prometheus stores one **series** per metric name and set of labels: `gnmic_out_octets{source="srl1", interface_name="ethernet-1/2"}` is one, and the same name with `ethernet-1/3` is another ([Prometheus data model](https://prometheus.io/docs/concepts/data_model/)). Each series costs memory and disk for as long as it keeps getting samples, so the number of series, the **cardinality**, is what grows a monitoring system's bill. A wildcard in a path multiplies it: `/interface[name=*]/statistics` is every interface times every leaf under `statistics`.

**Why series are the unit, and why they cost.** Prometheus was built around labels: key and value pairs on a metric name, which carry the dimensions of its multi-dimensional data model ([overview](https://prometheus.io/docs/introduction/overview/)). The project's own advice names the price: every label set is another series, with memory, processor, disk and network costs ([instrumentation](https://prometheus.io/docs/practices/instrumentation/#do-not-overuse-labels)). So the question this lab keeps asking, how many series, is the question that decides how big the collector has to be.

**Why Prometheus pulls.** Prometheus's frequently asked questions give three reasons for scraping rather than receiving pushes: you can start an extra Prometheus whenever you need one, even on a laptop; you can tell more easily and reliably whether a target is down; and you can open a target's page in a browser to see its health. It calls pull only "slightly better" than push ([Prometheus: frequently asked questions](https://prometheus.io/docs/introduction/faq/)). Even a streamed value meets pull on its last hop here: gnmic's Prometheus output builds its page when a scrape request arrives ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)), so Prometheus reads what the page holds at that moment.

**How gnmic names a metric.** From the metric prefix, then the path with its keys taken out, every character that isn't a letter or digit turned into `_`. The keys become labels, and gnmic adds `source` (the target's name) and `subscription_name` ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)).

The names are long because of the encoding, JSON_IETF: JavaScript Object Notation (JSON) as Request for Comments (RFC) 7951 defines it for data modeled in Yet Another Next Generation (YANG). With it, SR Linux names each **leaf** (one value in the model's tree) with its YANG module: `gnmic_srl_nokia_interfaces_interface_statistics_in_octets`.

**Processors.** A processor works on gnmic's **events**, one per update: a name, a timestamp, tags (the path's keys and the target) and values (the leaves). This lab uses three ([gnmic event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/)):

| Processor | What it does |
|---|---|
| `event-drop` | drops a whole event when a condition, written in jq (a command-line tool for filtering JSON), is true |
| `event-delete` | deletes the values (or tags) whose names match a regular expression |
| `event-strings` | changes names or values with string functions, such as `path-base` (the last element of a path) |

Processors run in the collector. The router still sends everything you subscribed to; gnmic throws part of it away before Prometheus sees it. Subscribing to fewer paths saves the router and the link too; processors are for what you can't express as a path.

## Part 1 — From the routers to the collector

Start the subscribe and output stages: both SR Linux routers, every interface's statistics, every 10 seconds.

**Task 1.** On `collector`, write gnmic's configuration and start it:

```bash on:collector
cat > /etc/gnmic/pipeline.yaml <<'YML'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf
targets:
  srl1: {address: "172.16.1.1:57400"}
  srl2: {address: "172.16.2.1:57400"}
subscriptions:
  if-stats:
    paths:
      - "/interface[name=*]/statistics"
    stream-mode: sample
    sample-interval: 10s
outputs:
  prom:
    type: prometheus
    listen: 127.0.0.1:9804
    metric-prefix: gnmic
YML
gnmic-ctl start pipeline
```

| Key | Meaning |
|---|---|
| `username`, `password` | the routers' gNMI login (containerlab's default for SR Linux; lab only) |
| `skip-verify` | accept the router's Transport Layer Security (TLS) certificate without checking it (lab only; see the Security lens) |
| `encoding: json_ietf` | values as JSON, names per RFC 7951 (`tel-primer`, Encodings) |
| `targets` | each router by a name of your choice; the name becomes the `source` label |
| `subscriptions` | what to ask for: here one path with a wildcard key, sampled every 10 s |
| `outputs` | where events go: a Prometheus page on 127.0.0.1:9804, names starting `gnmic_` |

`gnmic-ctl` is this lab's small helper: it starts `gnmic --config /etc/gnmic/pipeline.yaml subscribe` in the background, logs to `/var/log/gnmic-pipeline.log` and shows the first errors. After 10 seconds, look at what the output holds:

```bash on:collector
curl -s 127.0.0.1:9804/metrics | grep -v '^#' | grep 'ethernet-1/2' | grep srl1 | head -4
```

```text
gnmic_srl_nokia_interfaces_interface_statistics_carrier_transitions{interface_name="ethernet-1/2",source="srl1",subscription_name="if-stats"} 1
gnmic_srl_nokia_interfaces_interface_statistics_in_broadcast_packets{interface_name="ethernet-1/2",source="srl1",subscription_name="if-stats"} 0
gnmic_srl_nokia_interfaces_interface_statistics_in_discarded_packets{interface_name="ethernet-1/2",source="srl1",subscription_name="if-stats"} 0
gnmic_srl_nokia_interfaces_interface_statistics_in_error_packets{interface_name="ethernet-1/2",source="srl1",subscription_name="if-stats"} 0
```

One gNMI connection per router stays open, and the routers send on it every 10 seconds without being asked again. Watch it:

```show
title: Telemetry on the collector's link
text: "After Task 1: srl1's gNMI updates reach the collector on its own telemetry link, every 10 seconds, on one connection that stays open."
live:
  link: collector:eth1
  filter: tcp port 57400
  label: gNMI
  color: "#1c7ed6"
```

## Part 2 — Count the series

**Task 2.** Have Prometheus scrape gnmic's page every 10 seconds, then count the series:

```bash on:collector
cat > /etc/prometheus/scrape.d/gnmic.yml <<'YML'
scrape_configs:
  - job_name: gnmic
    scrape_interval: 10s
    static_configs: [{targets: ["127.0.0.1:9804"]}]
YML
prom-reload
sleep 25
prom 'scrape_samples_scraped{job="gnmic"}'
prom 'count by (source) ({job="gnmic"})'
```

`prom` asks Prometheus a question in its query language, PromQL, and prints one line per answer. `scrape_samples_scraped` is a series Prometheus writes about each of its own scrapes: how many samples the page had ([Prometheus jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/)).

```text
__name__=scrape_samples_scraped instance=127.0.0.1:9804 job=gnmic  144
source=srl1  72
source=srl2  72
  5
```

144 series from two routers, in this lab's dispatch capture, the recorded output of a test run (Dec 24, 2026, run 20261224-222855). The last line, with no label, counts the five series Prometheus writes about the scrape itself (`up` and the `scrape_` series): they carry no `source`, and they aren't on gnmic's page, so `scrape_samples_scraped` doesn't count them.

Where do 72 per router come from? Ask which interfaces and which names:

```bash on:collector
prom 'count by (interface_name) ({job="gnmic", source="srl1"})'
prom 'count by (__name__) ({job="gnmic", source="srl1"})' | wc -l
```

Four interfaces (`ethernet-1/1` to `ethernet-1/3`, and `mgmt0`, the management port) times 18 leaves under `statistics`: 72. Add a third router and you add 72 more; add a port to every router and you add 18 each.

```show
title: "Where the series come from"
text: "The count from Task 2, taken apart: interfaces times leaves times routers."
simplifies: "Counts from this lab's dispatch capture (SR Linux 25.10.1, gnmic 0.49.0); the leaf list is SR Linux's, per interface."
scene: {type: table, from: "tel-lab-pipeline dispatch capture 20261224-222855 (Mac), Dec 24"}
tables:
  "series from /interface[name=*]/statistics":
    columns: [factor, count]
    rows:
      - ["interfaces per router", "4"]
      - ["leaves under statistics", "18"]
      - ["routers", "2"]
      - ["series", "4 × 18 × 2 = 144"]
simulate:
  - caption: "The wildcard key name=* matches every interface the router has: ethernet-1/1 to 1/3, and mgmt0, the management port."
    mark: {"series from /interface[name=*]/statistics": {"interfaces per router": {count: info}}}
  - caption: "Subscribing to a container, statistics, brings every leaf in it: octets, packets by kind, discards, errors, mirror counters, carrier transitions."
    mark: {"series from /interface[name=*]/statistics": {"leaves under statistics": {count: warn}}}
  - caption: "Each router adds the same again. The series count grows with the product, not the sum."
    mark: {"series from /interface[name=*]/statistics": {"series": {count: bad}}}
```

```quiz
question: "Before any processors, a fifth interface comes up on srl1 (ethernet-1/4). How many series does srl1 add to gnmic's scrape?"
choices:
  - text: "18: one for every leaf under statistics, for the new interface"
    correct: true
    why: "The wildcard name=* picks up the new interface, and the subscription to the statistics container brings all 18 of its leaves. srl1 goes from 72 to 90 series."
  - text: "1: one series per interface"
    why: "A series is one metric name with one set of labels. Every leaf is its own metric name, so one interface is 18 series, not one."
  - text: "None until you add the interface to the subscription"
    why: "The path's key is a wildcard, so the router sends every interface it has, new ones included. That's also why a wildcard grows the bill without anyone touching the collector."
```

## Part 3 — Process at the collector

The team wants bytes and errors on the three Ethernet ports, nothing else. Three processors do it: drop events for `mgmt0`, delete every leaf except four, and shorten the names.

**Task 3.** Rewrite the configuration with processors on the output, and restart the collector:

```bash on:collector
cat > /etc/gnmic/pipeline.yaml <<'YML'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf
targets:
  srl1: {address: "172.16.1.1:57400"}
  srl2: {address: "172.16.2.1:57400"}
subscriptions:
  if-stats:
    paths:
      - "/interface[name=*]/statistics"
    stream-mode: sample
    sample-interval: 10s
outputs:
  prom:
    type: prometheus
    listen: 127.0.0.1:9804
    metric-prefix: gnmic
    event-processors: [drop-mgmt, keep-octets-and-errors, short-names]
processors:
  drop-mgmt:
    event-drop:
      condition: '.tags.interface_name == "mgmt0"'
  keep-octets-and-errors:
    event-delete:
      value-names:
        - "/statistics/(carrier-transitions|in-packets|out-packets|.*(broadcast|multicast|unicast|discarded|fcs-error|mirror).*)$"
  short-names:
    event-strings:
      value-names: [".*"]
      transforms:
        - path-base:
            apply-on: name
YML
gnmic-ctl restart pipeline
sleep 25
prom 'scrape_samples_scraped{job="gnmic"}'
prom 'count by (__name__) ({job="gnmic", source="srl1"})'
```

| Processor | Here |
|---|---|
| `drop-mgmt` | `event-drop` with a jq condition on the tag `interface_name`: the whole event for `mgmt0` goes |
| `keep-octets-and-errors` | `event-delete` on value names: 14 of the 18 leaves go, the regular expression lists them |
| `short-names` | `event-strings` with `path-base` on each value's name: `/srl_nokia-interfaces:interface/statistics/in-octets` becomes `in-octets` |

The order in `event-processors` is the order they run. The regular expression lists what to delete, not what to keep, because gnmic's expressions are Go's: Go's regular expressions have no look-ahead, so "everything except these four" can't be written as one pattern.

```text
__name__=scrape_samples_scraped instance=127.0.0.1:9804 job=gnmic  24
__name__=gnmic_in_error_packets  3
__name__=gnmic_in_octets  3
__name__=gnmic_out_error_packets  3
__name__=gnmic_out_octets  3
```

From 144 series to 24: three interfaces, four leaves, two routers. The names are now short enough to type in a query.

```show
title: "What each processing step removes"
text: "Step through what each processor removed, measured in this lab's dispatch capture with one, then two, then all three on the output."
simplifies: "scrape_samples_scraped 25 s after each restart of the collector. The removed series vanish from gnmic's page, so Prometheus marks them stale at its next scrape."
scene: {type: table, from: "tel-lab-pipeline dispatch capture 20261224-222855 (Mac), Dec 24"}
tables:
  "series in gnmic's scrape":
    columns: [after, series]
    rows:
      - ["no processors", "144"]
      - ["drop-mgmt", "108"]
      - ["keep-octets-and-errors", "24"]
      - ["short-names", "24"]
simulate:
  - caption: "drop-mgmt: one interface of four on each router, so a quarter of the series."
    mark: {"series in gnmic's scrape": {"drop-mgmt": {series: info}}}
  - caption: "keep-octets-and-errors: 4 leaves left of 18. Most of the saving is here."
    mark: {"series in gnmic's scrape": {"keep-octets-and-errors": {series: ok}}}
  - caption: "short-names renames and removes nothing: the count stays the same, only the names change."
    mark: {"series in gnmic's scrape": {"short-names": {series: info}}}
```

**See it in Runs.** Open the Runs tab: the lever turns the processors off and on (it comments out the `event-processors` line and restarts the collector). Run it with the processors off, pin the run, then run it with them on: the tiles show the series count and the number of metric names in each.

```quiz
question: "You add a fourth Ethernet port to srl1 and srl2 and keep Task 3's processors. How many series does gnmic's scrape have?"
choices:
  - text: "32: four ports times four leaves times two routers"
    correct: true
    why: "drop-mgmt only drops mgmt0, so a new port passes, with the same four leaves."
  - text: "24: the processors keep the count fixed"
    why: "Processors remove by name and condition; they don't cap the count. A new port is a new interface_name."
  - text: "40: each new port brings all 18 leaves"
    why: "keep-octets-and-errors deletes the same 14 leaves on every interface, new or old."
```

## Part 4 — A Grafana panel

Grafana already runs on `collector` with Prometheus as its data source, and loads every dashboard file in `/var/lib/grafana/dashboards` (it looks again every 10 seconds).

**Task 4.** Write a dashboard with one panel: each link's rate in megabits per second (Mbit/s), both directions:

```bash on:collector
cat > /var/lib/grafana/dashboards/links.json <<'J'
{
  "uid": "tel-links",
  "title": "Links from gNMI",
  "schemaVersion": 39,
  "time": {"from": "now-15m", "to": "now"},
  "refresh": "10s",
  "panels": [
    {"id": 1, "type": "timeseries", "title": "Link rate, Mbit/s",
     "gridPos": {"x": 0, "y": 0, "w": 24, "h": 10},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "fieldConfig": {"defaults": {"unit": "Mbits"}, "overrides": []},
     "targets": [
       {"refId": "A", "expr": "rate(gnmic_out_octets[30s]) * 8 / 1e6", "legendFormat": "{{source}} {{interface_name}} out"},
       {"refId": "B", "expr": "rate(gnmic_in_octets[30s]) * 8 / 1e6", "legendFormat": "{{source}} {{interface_name}} in"}
     ]}
  ]
}
J
```

Then send something to draw, from `cli1` to `srv1` for 30 seconds:

```bash on:cli1
iperf3 -c 192.168.2.10 -b 10M -t 30
```

Open Grafana from the node's web links (user `admin`, password `pyite-lab`, a lab-only credential), folder Lab, **Links from gNMI**. `rate(...[30s])` is the counter's increase per second over the last 30 seconds; times 8 for bits, over a million for Mbit/s ([PromQL functions: rate](https://prometheus.io/docs/prometheus/latest/querying/functions/#rate)).

With a 10-second sample, a 30-second window holds three samples, enough for `rate` to have two to work with. A window shorter than two sample intervals gives gaps, which `tel-troubleshooting` comes back to.

```show
title: "The panel's query, piece by piece"
text: "What each part of rate(gnmic_out_octets[30s]) * 8 / 1e6 does to the samples gnmic's collector stored."
simplifies: "The query's parts in words; Prometheus's documentation for rate covers how it extrapolates at the window's edges."
scene: {type: table}
tables:
  "rate(gnmic_out_octets[30s]) * 8 / 1e6":
    columns: [piece, does]
    rows:
      - ["gnmic_out_octets", "every series of the counter"]
      - ["[30s]", "its samples of the last 30 s"]
      - ["rate(...)", "increase per second"]
      - ["* 8 / 1e6", "bytes to Mbit/s"]
simulate:
  - caption: "The metric name alone picks every series with it: one line per router and interface on the panel."
    mark: {"rate(gnmic_out_octets[30s]) * 8 / 1e6": {"gnmic_out_octets": {does: info}}}
  - caption: "A 30-second window over a 10-second sample holds three samples: rate needs at least two."
    mark: {"rate(gnmic_out_octets[30s]) * 8 / 1e6": {"[30s]": {does: warn}}}
  - caption: "rate works out the counter's increase per second across the window, and copes with a counter that restarts from zero."
    mark: {"rate(gnmic_out_octets[30s]) * 8 / 1e6": {"rate(...)": {does: ok}}}
  - caption: "Octets are bytes: times 8 for bits, over a million for megabits."
    mark: {"rate(gnmic_out_octets[30s]) * 8 / 1e6": {"* 8 / 1e6": {does: info}}}
```

```quiz
question: "You change the panel's window from [30s] to [10s], with gnmic still sampling every 10 seconds. What does the panel show?"
choices:
  - text: "Gaps: a 10-second window often holds only one sample, and rate needs two"
    correct: true
    why: "rate works out an increase between samples inside the window. With samples 10 s apart, a 10-second window frequently has one, and rate returns nothing for that moment."
  - text: "The same lines, only more detailed"
    why: "A shorter window can't show more detail than the samples have. The detail is set by the 10-second sample interval, not by the query."
  - text: "Ten times the rate, because the window is a third as long"
    why: "rate is per second whatever the window. A shorter window changes how many samples it averages over, not the unit."
```

## Part 5 — Pulled from FRR: what the exporters publish

FRR has no gNMI server. `r1` runs two exporters instead, already started on its telemetry address 172.16.3.1: **node_exporter** 1.8.0 for the Linux kernel's interface counters, port 9100, and **frr_exporter** 1.12.0 for FRR's protocol state, port 9342, which reads each FRR daemon's socket at every scrape ([node_exporter](https://github.com/prometheus/node_exporter), [frr_exporter](https://github.com/tynany/frr_exporter)). They send nothing until Prometheus asks.

**Task 5.** Add both to Prometheus, every 15 seconds:

```bash on:collector
cat > /etc/prometheus/scrape.d/r1.yml <<'YML'
scrape_configs:
  - job_name: r1-node
    scrape_interval: 15s
    static_configs: [{targets: ["172.16.3.1:9100"], labels: {source: r1}}]
  - job_name: r1-frr
    scrape_interval: 15s
    static_configs: [{targets: ["172.16.3.1:9342"], labels: {source: r1}}]
YML
prom-reload
sleep 20
prom 'scrape_samples_scraped{job=~"r1-.*"}'
prom 'rate(node_network_receive_bytes_total{job="r1-node", device="eth1"}[1m]) * 8'
```

```text
__name__=scrape_samples_scraped instance=172.16.3.1:9342 job=r1-frr source=r1  79
__name__=scrape_samples_scraped instance=172.16.3.1:9100 job=r1-node source=r1  230
```

node_exporter runs here with only its two network collectors (`--collector.netdev --collector.netclass`), and still gives 230 series: 179 for `r1`'s interfaces (36 each for eth0 to eth3, 35 for the loopback) and 51 about node_exporter itself (its Go runtime, process and scrape metrics). The exporter decided what to publish, and nothing in the request can ask for less.

frr_exporter's 79 include 18 BGP series for its two peers, 4 route series, its collectors' own status and its Go runtime (counted by name in the capture).

The second query, the rate, printed nothing in the capture 20 seconds after the reload: `rate` needs at least two samples in its 1-minute window, and a 15-second job may not have them yet. Ask again a minute later.

Now compare the two halves on the wire. On the telemetry link to `r1`, each scrape is a new request from the collector and an answer from `r1`, every 15 seconds:

```show
title: A scrape of r1, and what it carries
text: "After Task 5: every 15 seconds Prometheus on the collector asks r1's node_exporter (port 9100) and frr_exporter (port 9342), and r1 answers. Compare with Part 1's live view on srl1's link, where srl1 sends without being asked."
live:
  link: collector:eth3
  filter: tcp port 9100 or tcp port 9342
  label: scrapes
  color: "#e8590c"
```

| | srl1 and srl2 (gNMI, gnmic) | r1 (FRR, scraped exporters) |
|---|---|---|
| Who starts | gnmic subscribes once; the router sends every 10 s on that connection | Prometheus sends a request every 15 s; the router answers |
| What you choose | paths, sample interval, processors | the scrape interval; the exporter chose the names and the set |
| Series in this lab | 72 a router before processors, 12 after | 230 from node_exporter, 79 from frr_exporter |
| Whose timestamp | gnmic's Prometheus output has `export-timestamps` off by default, so the scrape time; with it on, the router's | always the scrape time: the exporters' pages carry no timestamps |
| A dead target | the stream goes quiet; gnmic logs the lost connection | `up` becomes 0 at the next scrape |

The timestamps row matters more than it looks: by default, gnmic hands Prometheus values without the router's timestamp, so even the pushed half ends up stamped at scrape time. The next lab, `tel-lab-compare`, turns `export-timestamps` on and shows what it changes.

```quiz
question: "srl2's gNMI server stops answering, while gnmic and r1 keep running. What does Prometheus's up show for the jobs gnmic and r1-node?"
choices:
  - text: "1 for both: up says whether gnmic's page answered, not whether srl2 is streaming"
    correct: true
    why: "Prometheus scrapes gnmic's page on 127.0.0.1:9804, and gnmic still answers. srl2's series stop being updated and leave the page after the output's expiration (60 s by default); only gnmic's log says why."
  - text: "0 for gnmic, 1 for r1-node"
    why: "That would be true if Prometheus scraped srl2 itself. In the push half it scrapes gnmic, which is still up; a dead target is the missing up = 0 that pull has and push lacks."
  - text: "0 for both, because the network lost a router"
    why: "r1-node scrapes r1's node_exporter, which has nothing to do with srl2. Each job's up is about its own target only."
```

## Implementation notes

- **One value per series, stamped at the scrape.** gnmic's Prometheus output serves one value per series from its cache, and with `export-timestamps` off, its default, Prometheus stamps it with its own scrape time. A series that stops getting updates leaves the page after the output's `expiration`, 60 seconds by default ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)). `tel-lab-compare` turns the timestamps on.
- **SR Linux's names are long because of the encoding.** With `json_ietf`, SR Linux names each leaf with its YANG module (`srl_nokia-interfaces`), and gnmic turns the whole path into the metric name. `event-strings` with `path-base` is what shortened them to `gnmic_in_octets` in Task 3 ([gnmic event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/)).
- **Versions.** The counts in this workbook are from SR Linux 25.10.1 and gnmic 0.49.0, in this lab's dispatch capture.
- **On FRR.** `tel-pipeline-frr` builds the same three stages with Prometheus and exporters only. There the cut at the source is a whole node_exporter collector, not a path, and every value carries Prometheus's scrape time: the exporters' pages have no timestamps.

## Summary

- You ran gnmic as a long-running collector: it holds one subscription open to each of two SR Linux routers and serves what they send as a page Prometheus scrapes.
- The number of series is a product: 4 interfaces, 18 leaves and 2 routers made 144 series from one subscription.
- A wildcard key takes every interface the router has, so a new port adds its 18 series without anyone touching the collector.
- Three processors cut 144 series to 24: one dropped the management port, one deleted 14 of the 18 leaves, and one only shortened names and removed nothing.
- Processors run in the collector, in the order the output lists them. The router still sends everything you subscribed to, so a narrower path saves its work too.
- The panel draws a counter's increase per second, and the window has to hold at least two samples; one shorter than two sample intervals gives gaps.
- An FRR router's exporters decide what they publish, and Prometheus fetches the whole page at every scrape: 230 samples from one exporter and 79 from the other.
- By default both halves of this pipeline are stamped with Prometheus's scrape time, and only the pulled half shows a dead target at the next scrape.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Collector | A program left running that subscribes, processes and outputs | Concepts for this lab |
| Prometheus output | gnmic's web page of metrics, one value per series, which Prometheus scrapes | Concepts for this lab |
| Series | One metric name with one set of labels | Concepts for this lab |
| Cardinality | The number of series | Concepts for this lab |
| Event | gnmic's form of one update: a name, a timestamp, tags and values | Concepts for this lab |
| Processor | A step that changes or drops events in the collector | Concepts for this lab |
| Leaf | One value in the model's tree, such as an octet counter | Concepts for this lab |
| Wildcard key | A path key that matches every entry of a list, here every interface | Part 2 |
| Rate window | The stretch of time whose samples a rate is worked out from | Part 4 |
| Exporter | A program that publishes a page of numbers, and answers when Prometheus asks | Part 5 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tel-lab-pipeline
```

## Security lens

- **The collector holds every router's login.** `pipeline.yaml` has the routers' gNMI user and password in clear text, here containerlab's default for SR Linux. In a real network that file needs the protection of a password vault, and the user a role that can read state and nothing else.
- **`skip-verify` turns off the check on who you're talking to.** The gNMI connection is encrypted with TLS, but without checking the router's certificate the collector would stream to, and send its password to, anything that answered on port 57400. Real collectors use a certificate authority they trust (`tls-ca`), as `tel-primer` says.
- **The exporters on `r1` answer anyone who can reach them.** Neither page asks for a password. Here they listen only on the telemetry LAN's address, 172.16.3.1, which isn't announced to the customers. That's the defense: an exporter on every address would tell any host in the network the router's peers and counters.

## Further consideration

1. The team now wants packet counts too, but only on `ethernet-1/2`. Would you change the subscription's paths or the processors, and what does each choice cost the router?
2. `drop-mgmt` drops events by a tag. What would happen to the count if SR Linux renamed its management port in a later release?
3. After Task 3, the 120 series you removed vanish from gnmic's page, and Prometheus marks them stale at its next scrape ([querying basics: staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/#staleness)). Their old samples stay on disk. How long, and what decides it?

## Background

SoundCloud, where Prometheus started in 2012, had run into serious limitations with a monitoring setup based mostly on StatsD and Graphite, and a multi-dimensional data model was the first feature its engineers listed as needed ([Volz and Rabenstein, 2015](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud); [overview](https://prometheus.io/docs/introduction/overview/)).

## Reference

- [gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/): `listen`, `metric-prefix`, `export-timestamps` (off by default), `expiration` (60 s), how a metric name is built (Parts 1, 2 and 5).
- [gnmic event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/): [event-drop](https://gnmic.openconfig.net/user_guide/event_processors/event_drop/), [event-delete](https://gnmic.openconfig.net/user_guide/event_processors/event_delete/), [event-strings](https://gnmic.openconfig.net/user_guide/event_processors/event_strings/) (Part 3).
- [Prometheus data model](https://prometheus.io/docs/concepts/data_model/) and [jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/): series, labels, `scrape_samples_scraped`, `up` (Parts 2 and 5).
- [PromQL functions: rate](https://prometheus.io/docs/prometheus/latest/querying/functions/#rate) (Part 4).
- [jq](https://jqlang.github.io/jq/): a command-line JSON processor (Concepts).
- [node_exporter](https://github.com/prometheus/node_exporter) and [frr_exporter](https://github.com/tynany/frr_exporter): collectors, ports 9100 and 9342 (Part 5).
- [SR Linux 25.7: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): the gRPC server and its subscriptions (Part 1).
- Julius Volz and Björn Rabenstein, [Prometheus: Monitoring at SoundCloud](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud), SoundCloud developers blog, January 26, 2015: why SoundCloud built Prometheus, its need for a multi-dimensional data model (Background)
- [Prometheus: overview](https://prometheus.io/docs/introduction/overview/): started in 2012, labels as key-value pairs (Concepts, Background)
- [Prometheus: frequently asked questions](https://prometheus.io/docs/introduction/faq/): "Why do you pull rather than push?" (Concepts)
- [Prometheus: instrumentation, do not overuse labels](https://prometheus.io/docs/practices/instrumentation/#do-not-overuse-labels): the cost of each label set (Concepts)
