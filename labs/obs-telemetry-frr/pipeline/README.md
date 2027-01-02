# A metrics pipeline for FRR routers: scrape, process, store

## Introduction

**Where the story starts.** The module's reading, `tel-primer`, tells where streaming telemetry comes from: operators' complaints about the Simple Network Management Protocol (SNMP), OpenConfig and its gRPC Network Management Interface (gNMI), and Prometheus, built at SoundCloud. It also lays out the choices a telemetry pipeline makes at scale. This lab builds one.

**The problem this lab solves.** Reading one router by hand, as in the `auto-telemetry` labs, shows that a router can report; it isn't yet something a team can use. A team needs every router's numbers in one store, for months, drawn on a dashboard, and no more of them than it pays to keep. That takes a pipeline between the routers and the store, which collects, processes and stores what the routers report, and it takes counting what lands in the store: Prometheus's unit is the **series**, one metric name with one exact set of labels, and every label value makes a new one.

**Why the store counts series.** SoundCloud, where Prometheus started in 2012, had run into serious limitations with a monitoring setup based mostly on StatsD and Graphite, and a multi-dimensional data model was the first feature its engineers listed as needed ([Volz and Rabenstein, 2015](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud); [overview](https://prometheus.io/docs/introduction/overview/)). Those dimensions are the labels on each metric name, which is why every new label value makes a new series (*Concepts for this lab*).

**Where it's used today.** gnmic, the collector in this lab's SR Linux version, isn't tied to one store. Its documentation lists outputs for files, Prometheus (scraped, or by remote write), InfluxDB, ClickHouse, Kafka, NATS and OpenTelemetry, and says the point of several outputs is to collect once and export the same updates to several places ([gnmic: outputs](https://gnmic.openconfig.net/user_guide/outputs/output_intro/)). The SR Linux version uses one of them, Prometheus.

**Where this lab fits.** This is the first of three labs in the `tel-lab` series, in the Observability area's telemetry module. It builds the pipeline that the next two measure: `tel-lab-compare` reads one counter through three pipelines at once, and `tel-lab-events` turns state changes into pages. On SR Linux the routers stream into gnmic over gNMI; FRRouting (FRR) has no gNMI server, so its version of this lab, `tel-pipeline-frr`, builds the same pipeline from exporters that Prometheus scrapes.

## Before you start

**This is the FRR version of `tel-lab-pipeline`.** FRRouting (FRR) has no gRPC Network Management Interface (gNMI) server, so here the routers' numbers reach Prometheus through two exporters that Prometheus scrapes, instead of a stream the router pushes. Three things a learner on FRR only can't see in this lab:

- a **subscription**: the collector asks once and the router keeps sending;
- **on-change** updates: a router telling you the moment a state changes;
- the **router's own timestamp** on each value.

The SR Linux version, `tel-lab-pipeline`, builds the same pipeline on gNMI with gnmic, and shows all three.

What this lab assumes:

- `tel-primer`: telemetry at scale, a collector's three stages, and its section *Streaming push against scraped pull*, which this lab puts into practice.
- `auto-observability-stack`: Prometheus scrape jobs, exporters, `up` (whether a target's last scrape worked), names and labels. This lab assumes you've written a scrape job before.
- `auto-observability-exporter`: an exporter of your own, and node_exporter's textfile collector, which Part 5 uses.

## Scenario

A network team streams gNMI telemetry from its SR Linux routers into Prometheus. Three FRR routers, `r1`, `r2` and `r3`, each in its own autonomous system (AS) and joined by external Border Gateway Protocol (eBGP) sessions, have to land in the same store. FRR can't stream, so each router runs two **exporters**, small web servers that answer "what are your numbers right now?" when asked.

Both exporters already run on every router, listening on the router's loopback. Prometheus on `collector` runs too, but it scrapes only itself. Your job: build the pipeline from the routers to a Grafana dashboard, find out how many series it creates, and cut that to what the team uses.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| r1 | FRR, AS 65001; node_exporter :9100, frr_exporter :9342 | 10.255.0.1 | eth1 192.168.11.1/24 → cli1, eth2 10.0.12.0/31 → r2, eth3 10.0.13.0/31 → r3 |
| r2 | FRR, AS 65002; the same exporters | 10.255.0.2 | eth1 192.168.22.1/24 → srv1, eth2 10.0.12.1/31 → r1, eth3 10.0.23.0/31 → r3 |
| r3 | FRR, AS 65003; the same exporters | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.23.1/31 → r2, eth3 192.168.100.1/24 → collector |
| cli1 | a host on r1's local area network (LAN), iperf3 client | | eth1 192.168.11.10/24 |
| srv1 | a host on r2's LAN, iperf3 server | | eth1 192.168.22.10/24 |
| collector | Prometheus 2.52 (:9090), Grafana 11.0 (:3000) | | eth1 192.168.100.10/24 |

Every scrape leaves `collector`, crosses `r3` and reaches a router's loopback. Each router advertises its loopback and its LAN in BGP, so pulling one link between two routers doesn't cut the collector off from either of them.

## Concepts for this lab

**A pull pipeline's three stages.** `tel-primer` named a collector's stages: subscribe, process, output. A Prometheus pipeline has the same three, under other names:

| Stage | gNMI with gnmic | Prometheus and exporters |
|---|---|---|
| collect | gnmic subscribes to paths; the router pushes | Prometheus scrapes each exporter's page on a timer: a **scrape job** in `prometheus.yml` |
| process | gnmic's processors rename, convert and drop | the exporter's own options (what it collects at all), then `metric_relabel_configs` on the collector |
| store and draw | an output, such as a Prometheus endpoint | Prometheus's time-series database (TSDB); Grafana reads it |

**A scrape.** Every scrape interval, Prometheus sends a Hypertext Transfer Protocol (HTTP) `GET /metrics` to each target and reads the page that comes back: plain text, one sample per line, a metric name, labels in braces and a value. There is no timestamp on the lines, so Prometheus stamps every sample with the time it started the scrape. That is the first thing pull costs you on FRR: the time on a value is the collector's, not the router's. The page format allows an optional timestamp ([exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)), but neither exporter here writes one.

**A series.** A metric name plus one exact set of labels is one **time series**: `node_network_transmit_bytes_total{device="eth2", router="r1"}` and the same name with `device="eth3"` are two. Each scrape appends one sample to every series on the page. How many series you have is the pipeline's **cardinality**; how often you scrape is its **cadence**. Storage and memory grow with both, multiplied: 1,000 series scraped every second store 1,000 samples a second, the same as 15,000 series scraped every 15 seconds. Prometheus's instrumentation guide puts it plainly for labels: "try to keep the cardinality of your metrics below 10" ([instrumentation](https://prometheus.io/docs/practices/instrumentation/#do-not-overuse-labels)).

**Why series are the unit, and why they cost.** Prometheus was built around labels: key and value pairs on a metric name, which carry the dimensions of its multi-dimensional data model ([overview](https://prometheus.io/docs/introduction/overview/)). The project's own advice names the price: every label set is another series, with memory, processor, disk and network costs ([instrumentation](https://prometheus.io/docs/practices/instrumentation/#do-not-overuse-labels)). So the question this lab keeps asking, how many series, is the question that decides how big the collector has to be.

**Why Prometheus pulls.** Prometheus's frequently asked questions give three reasons for scraping rather than receiving pushes: you can start an extra Prometheus whenever you need one, even on a laptop; you can tell more easily and reliably whether a target is down; and you can open a target's page in a browser to see its health. It calls pull only "slightly better" than push ([Prometheus: frequently asked questions](https://prometheus.io/docs/introduction/faq/)). Here the whole path is pull: the routers send nothing on their own, and Prometheus reads each exporter's page when it asks.

**Two places to relabel.** A scrape job can change labels at two points. `relabel_configs` work on the *target*, before the scrape: which address to ask, which labels the target gets. `metric_relabel_configs` work on the *samples*, after the scrape and "as the last step before ingestion": keep some, drop others, rename labels ([configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#relabel_config)). Each rule has an `action`; this lab uses `keep` (only what matches stays) and `drop` (what matches goes). Neither one makes the scrape any smaller: the exporter still built the whole page, and the network still carried it. Only the exporter's own options do that.

## Part 1 — From the routers to the collector

Start with the collect stage. A **scrape job** names a set of targets that are scraped the same way: one job for node_exporter on all three routers, another for frr_exporter. Prometheus gives every target two labels by itself, `job` (the job's name) and `instance` (the address it scraped). An address is a poor name for a router, so give each target a `router` label of your own; every series from that target carries it.

Watch the scrapes cross the wire before you write the job. The card shows the scrape traffic on `collector`'s only link, and nothing moves until the jobs exist:

```show
title: Telemetry on the collector's link
text: "Live: every scrape is a small TCP connection from collector to one router's exporter, crossing r3. Nothing moves until Task 1's jobs exist; then six targets every 15 s."
live:
  link: collector:eth1
  filter: tcp port 9100 or tcp port 9342
  label: scrape
  color: "#868e96"
```

**Task 1.** On `collector`, write `/etc/prometheus/prometheus.yml` with two jobs, `node` (port 9100) and `frr` (port 9342), each scraping all three routers' loopbacks every 15 seconds, and each target labeled with its `router`. Then check the file and reload Prometheus:

```sh on:collector
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 15s
  evaluation_interval: 15s
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
  - job_name: node
    static_configs:
      - {targets: ['10.255.0.1:9100'], labels: {router: r1}}
      - {targets: ['10.255.0.2:9100'], labels: {router: r2}}
      - {targets: ['10.255.0.3:9100'], labels: {router: r3}}
  - job_name: frr
    static_configs:
      - {targets: ['10.255.0.1:9342'], labels: {router: r1}}
      - {targets: ['10.255.0.2:9342'], labels: {router: r2}}
      - {targets: ['10.255.0.3:9342'], labels: {router: r3}}
YML
reload-prom
```

| Line | Meaning |
|---|---|
| `scrape_interval: 15s` | how often every job scrapes, unless a job sets its own. Prometheus's default is one minute ([configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/)) |
| `job_name` | the `job` label on every series from these targets |
| `static_configs` | targets written out by hand; `labels` adds labels to every series from that target |
| `reload-prom` | the lab's helper: `promtool check config`, then `SIGHUP` to Prometheus, which reads the file again without a restart |

Give it one scrape interval, then look at the targets:

```sh on:collector
curl -s http://127.0.0.1:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job) \(.labels.router // "-") \(.health) \(.lastScrapeDuration)"'
```

```text
frr r2 up 0.026482498
frr r3 up 0.02850103
frr r1 up 0.019648871
node r1 up 0.102846294
node r2 up 0.127115837
node r3 up 0.0869988
prometheus - up 0.03013304
```

**What happened.** Prometheus now asks for seven pages every 15 seconds, and the card shows each one as a short connection. `lastScrapeDuration` is how long the last page took, in seconds: node_exporter's pages took 87 to 127 milliseconds here and frr_exporter's 20 to 29, because node_exporter's are bigger.

Over the next minute, in another capture (run 20261224-222916), node_exporter's scrapes took 8 to 21 milliseconds and frr_exporter's 2 to 10: the first scrapes are the slowest. Part 2 finds out how much bigger node_exporter's pages are.

The output above, and every number in this workbook marked as measured, comes from a dispatch capture, the recorded output of a test run of this lab on PYITE's Linux test laptop on Dec 24, 2026 (run 20261224-181651); yours will differ a little.

Notice what you didn't do: tell any router anything. On SR Linux, gnmic opens a subscription on each router and the router keeps it. Here the routers don't know Prometheus exists until it knocks, and a router that stops answering is noticed at once: its `up` series goes to 0 on the next scrape.

```quiz
question: "r2's node_exporter stops answering. When does Prometheus know?"
choices:
  - text: "At once: the router tells Prometheus it is going away"
    why: "An exporter never contacts Prometheus. It only answers when asked."
  - text: "At the next scrape of r2, when up{job=\"node\", router=\"r2\"} becomes 0"
    correct: true
    why: "Prometheus writes up = 0 for a target whose scrape fails, so a silent target is noticed within one scrape interval."
  - text: "Never, until someone looks at the dashboard"
    why: "The up series is written whether or not anyone looks; an alert on up == 0 would fire."
```

## Part 2 — Count the series

Before you process anything, count it. Every line on an exporter's page becomes a series, and the series are what you pay for: memory in Prometheus's in-memory **head block**, where the newest two hours of samples live ([storage](https://prometheus.io/docs/prometheus/latest/storage/)), and disk after that.

`scrape_samples_scraped` is a series Prometheus writes for every target after each scrape: the number of samples on the page. Ask for it:

```sh on:collector
prom 'scrape_samples_scraped'
```

What did node_exporter send? Here is one page, cut into its collectors:

```show
title: Where the series come from
text: "r1's node_exporter 1.8.0 with every default collector, scraped once. Most of it is about the machine, not the router's interfaces."
simplifies: "The page's sample count and its eight biggest groups of metrics; the smaller groups are left out."
scene: {type: terminal, host: "collector", prompt: "#", from: "tel-pipeline-frr dispatch capture 20261224-181651 (Yoga), r1, Dec 24"}
simulate:
  - caption: "One page from r1's node_exporter, counted: 656 sample lines, every one a series once Prometheus stores it."
    run:
      cmd: "curl -s 10.255.0.1:9100/metrics | grep -vc '^#'"
      out: |
        656
      hl: {"656": warn}
  - caption: "Grouped by the start of each name. The network collectors (node_network) are the biggest group, but there's memory, network statistics, CPUs, disks and file systems too."
    run:
      cmd: "curl -s 10.255.0.1:9100/metrics | grep -v '^#' | cut -d_ -f1-2 | sort | uniq -c | sort -rn | head -8"
      out: |
            179 node_network
             92 node_scrape
             55 node_memory
             41 node_netstat
             40 node_cpu
             36 node_disk
             35 node_filesystem
             28 node_softnet
      hl: {"179 node_network": ok, "40 node_cpu": bad, "36 node_disk": bad, "35 node_filesystem": bad}
  - caption: "A router container has no disks or file systems of its own, yet 71 lines describe the host's. node_scrape is node_exporter reporting on its own collectors."
    run:
      hl: {"92 node_scrape": info}
```

node_exporter turns on several dozen collectors by default, one per corner of a Linux machine. On a router container most of them describe the machine underneath, not the router. Three routers at 656 or 657 each is nearly 2,000 series from one exporter before anyone has drawn a graph.

**Cut at the source.** The cheapest series is one the exporter never builds: it costs no work on the router, no bytes on the wire and no work at the collector. node_exporter's `--collector.disable-defaults` turns every collector off, and `--collector.<name>` turns one back on ([node_exporter](https://github.com/prometheus/node_exporter#collectors)). The team graphs interfaces, so keep `netdev` (each interface's byte, packet, error and drop counters, from the kernel), `netclass` (each interface's state, speed and carrier changes, from `/sys/class/net`) and `textfile` (metrics read from a file; Part 5 uses it).

> **Predict:** with only those three collectors, about how many samples will r1's page have, and why not exactly 179?

**Task 2.** Restart node_exporter on `r1`, `r2` and `r3` with only the network and textfile collectors. On `r1`, in its shell:

```sh on:r1
pkill -x node_exporter; while pgrep -x node_exporter >/dev/null; do sleep 0.2; done
nohup node_exporter --web.listen-address=10.255.0.1:9100 \
  --collector.disable-defaults --collector.netdev --collector.netclass --collector.textfile \
  --collector.textfile.directory=/var/lib/node_exporter/textfile >/var/log/node_exporter.log 2>&1 &
```

Do the same on `r2` with `10.255.0.2` and on `r3` with `10.255.0.3`. After the next scrape:

```sh on:collector
prom 'scrape_samples_scraped{job="node"}'
```

```text
__name__=scrape_samples_scraped instance=10.255.0.2:9100 job=node router=r2  233
__name__=scrape_samples_scraped instance=10.255.0.3:9100 job=node router=r3  233
__name__=scrape_samples_scraped instance=10.255.0.1:9100 job=node router=r1  233
```

**What happened.** 656 became 233 on r1, with nothing lost that the team uses. It isn't 179 because the page also carries 54 lines of node_exporter's own numbers: `node_scrape_*` for the three collectors left, the Go runtime (`go_*`), and process and `promhttp` metrics. 179 is what `netdev` and `netclass` publish together, all under `node_network_`.

A smaller page should also take less time to build, which matters at a 1-second cadence. That isn't measured here; the Runs tab in Part 3 reads `scrape_duration_seconds` for r1, so you can check it yourself.

What you couldn't do is ask for *one interface's counters*. An exporter publishes what its authors chose, per collector; gNMI lets the collector name a path, down to one leaf of one interface, and the router sends only that. On FRR, the exporter's options are as fine as the cut at the source gets.

```quiz
question: "Why trim node_exporter on the router, rather than only filtering at the collector?"
choices:
  - text: "Filtering at the collector doesn't work for node_exporter"
    why: "metric_relabel_configs work on any job's samples; Part 3 uses them."
  - text: "Trimming at the source saves the router's work and the network's bytes too, not only the store's"
    correct: true
    why: "A sample dropped at the collector was still built by the exporter and carried by every scrape."
  - text: "Prometheus can store at most 300 series per target"
    why: "There's no such limit by default; 300 is only this lab's check."
```

## Part 3 — Process at the collector

Trimming collectors works by whole collector. Inside the 233 there is still more than the team graphs: the loopback `lo` and the management interface `eth0` on every router, and `netclass` series such as each interface's hardware address and duplex. The collector's own filter, `metric_relabel_configs`, works sample by sample. Two rules do it here, and order matters, because each rule sees only what the one before it left:

1. **keep** by name: only the interface counters and states the team uses survive.
2. **drop** by `device`: of those, the series for `lo` and `eth0` go.

```show
title: What each processing step removes
text: "The same page, rule by rule. Each rule sees only what the rule before it left."
simplifies: "r1 after Task 3. 55 and 33 are r1's page counted with each rule's regex in turn; 33 stored is scrape_samples_post_metric_relabeling."
scene:
  type: lanes
  from: "tel-pipeline-frr dispatch capture 20261224-181651 (Yoga), r1 after Task 3, Dec 24"
  lanes: [{page: "r1's page"}]
  slots: [{scr: scraped}, {keep: "keep: by name"}, {drop: "drop: lo, eth0"}, {tsdb: stored}]
simulate:
  - caption: "The scrape brings r1's whole page: 233 samples, the number scrape_samples_scraped reports."
    pins: {now: scr}
    mark: {page.scr: {text: "233 samples", tone: info}}
  - caption: "keep by __name__: every sample whose name doesn't match the list goes, the exporter's own numbers too."
    pins: {now: keep}
    mark: {page.keep: {text: "55 left", tone: warn}}
  - caption: "drop by device: the loopback's and eth0's series go. What is left is eth1, eth2 and eth3."
    pins: {now: drop}
    mark: {page.drop: {text: "33 left", tone: warn}}
  - caption: "What the store keeps: scrape_samples_post_metric_relabeling reports it, scrape after scrape."
    pins: {now: tsdb}
    mark: {page.tsdb: {text: "33 stored", tone: ok}}
```

**Task 3.** Add the two rules to the `node` job in `/etc/prometheus/prometheus.yml`, under its `static_configs`, at the same depth:

```yaml
    metric_relabel_configs:
      - source_labels: [__name__]
        regex: 'node_network_(receive|transmit)_(bytes|packets|errs|drop)_total|node_network_(up|carrier_changes_total|mtu_bytes)'
        action: keep
      - source_labels: [device]
        regex: 'lo|eth0'
        action: drop
```

| Field | Meaning |
|---|---|
| `source_labels: [__name__]` | the value the rule tests: the metric's name, which Prometheus keeps in a label called `__name__` |
| `regex` | matched against the whole value (Prometheus anchors it at both ends) |
| `action: keep` / `drop` | keep only the samples that match, or drop the ones that do |

Edit it with `vi /etc/prometheus/prometheus.yml`, or write the whole file again with the rules in place. Then `reload-prom`, and after the next scrape:

```sh on:collector
reload-prom
sleep 16
prom 'scrape_samples_scraped{job="node"}'
prom 'scrape_samples_post_metric_relabeling{job="node"}'
```

**What happened.** Two numbers now differ for each router: what came over the wire, and what was kept. Part 4 draws both.

The filter can also be too good. Anything you later want from this job must match the keep rule, or it vanishes without an error: Prometheus doesn't warn about a series it was told to drop. Part 5 runs straight into that.

**Measure it.** Open the **Runs** tab. Two levers: r1's node_exporter collectors (every default, or network and textfile only), and Prometheus's scrape interval (15, 5 or 1 s). Each run waits 40 seconds and reads Prometheus's own numbers. Run it once as it is and pin it. Then run it with every default collector, then with a 1-second scrape. Which number does each lever move?

The collectors lever moves what r1 sends; the filter keeps what's kept the same; the interval multiplies the samples stored per second but leaves the number of series alone. Cardinality and cadence are separate dials, and the store's growth is their product.

```quiz
question: "After Task 3, r1 eth2's speed series (node_network_speed_bytes) is missing from Prometheus. Why?"
choices:
  - text: "node_exporter's netclass collector doesn't publish speed"
    why: "It does publish speed from /sys/class/net; it was on r1's page after Task 2."
  - text: "The keep rule's list of names doesn't include it, so it was dropped after the scrape"
    correct: true
    why: "keep drops every sample whose name doesn't match the regex, silently; the series is still on r1's page."
  - text: "The drop rule removes every series with a device label"
    why: "It drops only device values that match lo|eth0; eth1 to eth3 stay."
```

## Part 4 — A Grafana panel

Grafana already runs on `collector`, with Prometheus as its data source, and loads its dashboard from a file, `/var/lib/grafana/dashboards/pipeline.json` ([Grafana provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/)). Nothing to write here: the dashboard waited for the pipeline you just built. [Open Grafana](web:collector:3000) (user `admin`, password `pyite-lab`, this lab's own test login) and open **Dashboards → Lab → Telemetry pipeline**. It has two panels:

| Panel | Its query |
|---|---|
| Bits per second sent, per router and interface | `8 * rate(node_network_transmit_bytes_total{job="node"}[1m])` |
| Samples per scrape: scraped and kept | `scrape_samples_scraped{job=~"node\|frr"}` and `scrape_samples_post_metric_relabeling{job=~"node\|frr"}` |

The upper panel draws bits per second sent on each router's interfaces, eth1 to eth3 only, because the drop rule removed `lo` and `eth0` before anything was stored. Run the **Tests** entry *Send 20 Mbit/s from cli1 to srv1 for 10 s* and watch r1 eth2 and r2 eth1 climb together. That's the pipeline's third stage, store and draw, working.

The lower panel draws both sample counts for each router, and the gap between them is Part 3's filter at work.

`rate(...[1m])` is the counter's increase per second over the last minute ([PromQL functions: rate](https://prometheus.io/docs/prometheus/latest/querying/functions/#rate)). With a 15-second scrape, a one-minute window holds about four samples, and `rate` needs at least two.

```show
title: "The panel's query, piece by piece"
text: "What each part of the upper panel's query, 8 * rate(node_network_transmit_bytes_total{job=\"node\"}[1m]), does to the samples Prometheus stored."
simplifies: "The query's parts in words, from the lab's dashboard file; Prometheus's documentation for rate covers how it extrapolates at the window's edges."
scene: {type: table, from: "tel-pipeline-frr: /var/lib/grafana/dashboards/pipeline.json on collector"}
tables:
  "8 * rate(...[1m])":
    columns: [piece, does]
    rows:
      - ["the name and {job=\"node\"}", "every kept series"]
      - ["[1m]", "its samples of the last minute"]
      - ["rate(...)", "increase per second"]
      - ["8 *", "bytes to bits per second"]
simulate:
  - caption: "The name and the job pick every series the filter kept: one line per router and interface, eth1 to eth3."
    mark: {"8 * rate(...[1m])": {"the name and {job=\"node\"}": {does: info}}}
  - caption: "A one-minute window over a 15-second scrape holds about four samples: rate needs at least two."
    mark: {"8 * rate(...[1m])": {"[1m]": {does: warn}}}
  - caption: "rate works out the counter's increase per second across the window, and copes with a counter that restarts from zero."
    mark: {"8 * rate(...[1m])": {"rate(...)": {does: ok}}}
  - caption: "Bytes times 8 is bits: the panel's unit is bits per second."
    mark: {"8 * rate(...[1m])": {"8 *": {does: info}}}
```

```quiz
question: "You change the upper panel's window from [1m] to [15s], with Prometheus still scraping every 15 seconds. What does the panel show?"
choices:
  - text: "Gaps: a 15-second window often holds only one sample, and rate needs two"
    correct: true
    why: "rate works out an increase between samples inside the window. With samples 15 s apart, a 15-second window frequently has one, and rate returns nothing for that moment."
  - text: "The same lines, only more detailed"
    why: "A shorter window can't show more detail than the samples have. The detail is set by the 15-second scrape, not by the query."
  - text: "Four times the rate, because the window is a quarter as long"
    why: "rate is per second whatever the window. A shorter window changes how many samples it averages over, not the unit."
```

## Part 5 — Pulled from FRR: what the exporters publish

The team wants to know how often each BGP session has gone down. FRR knows: `show bgp neighbors` prints "Connections established 1; dropped 0" for every neighbor. frr_exporter 1.12.0 doesn't publish it. Its BGP series on these routers are `frr_bgp_peer_state`, `frr_bgp_peer_uptime_seconds`, `frr_bgp_peer_message_received_total`, `frr_bgp_peer_message_sent_total`, `frr_bgp_peer_prefixes_received_count_total`, `frr_bgp_peer_prefixes_advertised_count_total` and a few totals for the whole BGP process; nothing counts sessions coming and going.

That matters on a pull pipeline. A gauge such as `frr_bgp_peer_state` is only what the router said at the moment of a scrape: a session that drops and comes back between two scrapes leaves no trace in it. A **counter** that FRR increments each time a session drops keeps the evidence until someone reads it. On SR Linux you'd subscribe to the neighbor's state on change and never miss the edge; on FRR, the counter is the next best thing.

**The textfile collector.** node_exporter reads every file ending in `.prom` in its textfile directory at each scrape and serves the lines in it as if they were its own ([textfile collector](https://github.com/prometheus/node_exporter#textfile-collector)). Anything that can write a file can publish a metric, with no new exporter: the method `auto-observability-exporter` taught. Here a short script asks FRR for its neighbors as JavaScript Object Notation (JSON), turns two fields into Prometheus's text format with `jq`, and writes the file. It's already on every router:

```sh on:r1
cat /usr/local/bin/bgp-textfile
```

```text
#!/bin/sh
dir=/var/lib/node_exporter/textfile
while :; do
  vtysh -c 'show bgp neighbors json' | jq -r '
    "# HELP bgp_neighbor_connections_established_total Times the session reached Established (FRR connectionsEstablished).",
    "# TYPE bgp_neighbor_connections_established_total counter",
    (to_entries[] | "bgp_neighbor_connections_established_total{peer=\"\(.key)\",peer_as=\"\(.value.remoteAs)\"} \(.value.connectionsEstablished)"),
    "# HELP bgp_neighbor_connections_dropped_total Times an Established session went down (FRR connectionsDropped).",
    "# TYPE bgp_neighbor_connections_dropped_total counter",
    (to_entries[] | "bgp_neighbor_connections_dropped_total{peer=\"\(.key)\",peer_as=\"\(.value.remoteAs)\"} \(.value.connectionsDropped)")
  ' > $dir/bgp.prom.$$ && mv $dir/bgp.prom.$$ $dir/bgp.prom
  sleep "${1:-15}"
done
```

Three choices in it are worth copying:

- **Write, then move.** node_exporter could read the file while it's half written. The script writes `bgp.prom.<process ID>` and renames it, which replaces the old file in one step; node_exporter's README shows the same pattern.
- **Names of its own.** The counters end in `_total`, as Prometheus's naming guide asks of a counter ([naming](https://prometheus.io/docs/practices/naming/#metric-names)), and don't start with `frr_`, which belongs to frr_exporter.
- **Bounded labels.** `peer` and `peer_as` have one value per neighbor. Part of `tel-troubleshooting-frr` is about a label that doesn't.

Its cadence is its own: the file is as fresh as the script's last loop, whatever the scrape interval. And each loop is work on the router: in a capture of eight runs on r1 with two neighbors (run 20261224-222916), one `vtysh -c 'show bgp neighbors json'` took 9 to 13 milliseconds, timed from Python around the command. frr_exporter avoids vtysh by default; its README calls the vtysh mode "far slower" than reading the daemons' sockets ([frr_exporter](https://github.com/tynany/frr_exporter#vtysh)).

```show
title: A scrape of r1, and what it carries
text: "r1's textfile, written by bgp-textfile, then read back through node_exporter's page."
simplifies: "The HELP and TYPE lines of the second counter are left out."
scene: {type: terminal, host: "r1", prompt: "#", from: "tel-pipeline-frr dispatch capture 20261224-181651 (Yoga), FRR 10.4.1, r1, Dec 24"}
simulate:
  - caption: "FRR's own count of each session's ups and downs, in show bgp neighbors."
    run:
      cmd: "vtysh -c 'show bgp neighbors 10.0.12.1' | grep Connections"
      out: |
          Connections established 1; dropped 0
      hl: {"dropped 0": info}
  - caption: "The same count in FRR's JSON, which the script reads: connectionsDropped (and connectionsEstablished beside it)."
    run:
      cmd: "vtysh -c 'show bgp neighbors 10.0.12.1 json' | jq -c '.[] | {remoteAs, connectionsDropped}'"
      out: |
        {"remoteAs":65002,"connectionsDropped":0}
      hl: {"\"connectionsDropped\":0": info}
  - caption: "The file the script wrote: two counters per neighbor, in Prometheus's text format."
    run:
      cmd: "grep -v '^#' /var/lib/node_exporter/textfile/bgp.prom"
      out: |
        bgp_neighbor_connections_established_total{peer="10.0.12.1",peer_as="65002"} 1
        bgp_neighbor_connections_established_total{peer="10.0.13.1",peer_as="65003"} 1
        bgp_neighbor_connections_dropped_total{peer="10.0.12.1",peer_as="65002"} 0
        bgp_neighbor_connections_dropped_total{peer="10.0.13.1",peer_as="65003"} 0
      hl: {"bgp_neighbor_connections_dropped_total{peer=\"10.0.12.1\",peer_as=\"65002\"} 0": ok}
```

**Task 4.** Start `bgp-textfile` on `r1`, writing every 15 seconds:

```sh on:r1
nohup bgp-textfile 15 >/dev/null 2>&1 &
sleep 1; grep -v '^#' /var/lib/node_exporter/textfile/bgp.prom
```

Then make sure the counters reach Prometheus. Look for them there after a scrape:

```sh on:collector
sleep 16; prom 'bgp_neighbor_connections_dropped_total'
```

> **Predict:** r1's page has them now (`curl -s http://10.255.0.1:9100/metrics | grep bgp_neighbor`). Will Prometheus?

It won't: Task 3's keep rule drops every name it doesn't list. Add the two counters to the keep rule's regex, so it ends `...node_network_(up|carrier_changes_total|mtu_bytes)|bgp_neighbor_connections_(established|dropped)_total'`, then `reload-prom` and ask again.

**What happened.** The page had the counters the moment the file existed, but the store didn't until the filter let them in: a filter at the collector is part of the pipeline, and every new metric has to pass it.

Now take r1's session to r2 down and up once (`ip link set eth2 down; sleep 2; ip link set eth2 up` in r1's shell).

In the capture, the link went down at 06:22:53 for 2 seconds; r1's session was in OpenSent at 06:22:56.039 and Established at 06:22:56.701, within 2 seconds of the link coming back. The scrapes every 15 seconds read `frr_bgp_peer_state` as 1 at every one of them, from 06:21:45 to 06:23:30, but `bgp_neighbor_connections_dropped_total` went from 0 to 1. `tel-events-frr` builds an alert on that difference.

```show
title: "What happened: the counters on r1's page, then in the store"
text: "Step through the scrapes after Task 4: the keep rule, the fix, and the link bounce that only the counter remembers."
tables:
  "collector: Prometheus has":
    columns: ["series (r1, peer r2)", value]
    rows:
      - [frr_bgp_peer_state, "1"]
simulate:
  - caption: "Prometheus on collector scrapes r1's node_exporter, 10.255.0.1:9100. r1's page now carries the two bgp_neighbor counters from the textfile."
    send: [{path: [collector, r3, r1], label: GET /metrics, color: "#e8590c"}, {path: [r1, r3, collector], label: page + bgp_neighbor_*, color: "#1c7ed6", at: 1.6}]
  - caption: "Task 3's keep rule drops every name it doesn't list, so the counters never reach the store."
    ports: {collector:eth1: {text: keep rule drops, tone: warn}}
  - caption: "The regex now lists bgp_neighbor_connections_(established|dropped)_total. After reload-prom, the next scrape stores both."
    send: [{path: [collector, r3, r1], label: GET /metrics, color: "#e8590c"}, {path: [r1, r3, collector], label: page + bgp_neighbor_*, color: "#1c7ed6", at: 1.6}]
    ports: {collector:eth1: {text: counters kept, tone: ok}}
    tables: {"collector: Prometheus has": {set: [[bgp_neighbor_connections_dropped_total, "0"]]}}
  - caption: "r1's eth2 goes down for 2 seconds at 06:22:53, and the session to r2 with it."
    links: {r1:eth2: down}
  - caption: "The link comes back. r1's session is in OpenSent at 06:22:56.039 and Established at 06:22:56.701, all between two scrapes."
    links: {r1:eth2: up}
    send: [{from: r1, to: r2, label: OPEN, color: "#2b8a3e"}, {from: r2, to: r1, label: OPEN, color: "#2b8a3e", at: 0.8}]
  - caption: "The next scrape: frr_bgp_peer_state reads 1, as at every scrape from 06:21:45 to 06:23:30. The counter went from 0 to 1."
    send: [{path: [collector, r3, r1], label: GET /metrics, color: "#e8590c"}, {path: [r1, r3, collector], label: page, color: "#1c7ed6", at: 1.6}]
    tables: {"collector: Prometheus has": {set: [[bgp_neighbor_connections_dropped_total, "1"]]}}
```

```quiz
question: "bgp-textfile stops (someone kills it). What does Prometheus show for r1's counters a minute later?"
choices:
  - text: "Nothing: the series disappear at the next scrape"
    why: "The file stays where it is, and node_exporter serves whatever it holds at every scrape."
  - text: "The last values the script wrote, unchanged, scrape after scrape"
    correct: true
    why: "node_exporter reads the file as it is; only the file's age (node_textfile_mtime_seconds) shows it's no longer written."
  - text: "Zero, because node_exporter resets counters it can't update"
    why: "node_exporter doesn't know where the numbers come from; it never changes them."
```

## Implementation notes

- **FRR against SR Linux.** In `tel-lab-pipeline`, gnmic subscribes to paths and SR Linux pushes each update with its own nanosecond timestamp ([gNMI specification §2.2.1](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md#221-timestamps)). Here every value is what an exporter chose to publish, read when Prometheus asked, and stamped with Prometheus's time. node_exporter's README says its textfile collector doesn't support timestamps either.
- **frr_exporter reads sockets, not vtysh.** By default it "sends commands to FRR via the Unix sockets exposed by each FRR daemon" ([frr_exporter](https://github.com/tynany/frr_exporter#sending-commands-to-frr)); on r1 its BGP collector took 1.1 to 16.2 ms a scrape over five minutes in the capture (`frr_scrape_duration_seconds{collector="bgp"}`). The textfile script uses vtysh, 9 to 13 ms a run in the capture on this small router: fine every 15 seconds, and a cost that grows with the number of neighbors whatever the interval.
- **frr_exporter's own health.** `frr_collector_up` is 0 for `ospf` and `bfd` on these routers. They run no ospfd, and for it the exporter logs `dial unix /var/run/frr/ospfd.vty: connect: no such file or directory` at every scrape. A failed collector is a series, not a failed scrape, so `up` stays 1.
- **Series linger.** A dropped series is marked stale at the next scrape, so queries stop returning it ([staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/#staleness)), but it stays counted in `prometheus_tsdb_head_series` until the head block is cut. That's why the Runs tab's "Series in memory" falls slowly.

## Summary

- A pull pipeline has three stages: Prometheus scrapes each exporter's page on a timer, the exporter's options and the collector's rules decide what is kept, and Prometheus stores what Grafana draws.
- Two scrape jobs cover three routers and two exporters, and a label of your own names the router on every series.
- Every line on an exporter's page becomes a series. Cardinality and cadence are separate dials, and the store grows with their product.
- The cheapest series is one the exporter never builds: turning off collectors took a router's page from 656 samples to 233, saving the router's work and the network's bytes too.
- Rules at the collector work sample by sample, in order, and took the 233 samples to 33 stored, but the page still crosses the network whole.
- A keep rule drops every name it doesn't list, silently, so each new metric has to be let through the filter.
- You published a metric frr_exporter doesn't have, FRR's own count of dropped sessions, by writing a file that node_exporter serves.
- A session that dropped and came back between two scrapes left no trace in the state gauge, but the counter went up by one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Scrape | One request for a target's page of numbers, repeated every scrape interval | Concepts for this lab |
| Scrape job | A set of targets that Prometheus scrapes the same way | Part 1 |
| Exporter | A small web server that answers with a device's numbers when asked | Scenario |
| Series | A metric name plus one exact set of labels | Concepts for this lab |
| Cardinality | How many series the pipeline has | Concepts for this lab |
| Cadence | How often the pipeline scrapes | Concepts for this lab |
| Target relabeling | Rules that change a target's address or labels before the scrape | Concepts for this lab |
| Metric relabeling | Rules that keep, drop or rename samples after the scrape, before they are stored | Concepts for this lab |
| Head block | Where Prometheus holds the newest samples in memory | Part 2 |
| Gauge | A value that is only what the router said at the moment of a scrape | Part 5 |
| Counter | A number that goes up each time something happens, so it keeps the evidence until someone reads it | Part 5 |
| Textfile collector | The part of node_exporter that serves metrics from files | Part 5 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tel-pipeline-frr
```

## Security lens

- **The exporters answer anyone who can route to them.** node_exporter (:9100) and frr_exporter (:9342) listen on each router's loopback, which every router advertises in BGP, and neither page asks for a login. frr_exporter's page names every BGP peer and its state ([frr_exporter](https://github.com/tynany/frr_exporter)): a map of who the site peers with. Let only the collector reach those ports, with a filter on each router.
- **Whoever can write to the textfile directory can write metrics.** node_exporter serves every `.prom` file in `/var/lib/node_exporter/textfile` as its own ([textfile collector](https://github.com/prometheus/node_exporter#textfile-collector)). Keep the directory writable only by the user that runs `bgp-textfile`.
- **Prometheus answers every query on port 9090.** Here it listens on every address of `collector`, with no login, and holds every router's numbers. Let only the team's own hosts reach it. Grafana's `pyite-lab` password is this lab's own test login: change it before anything real is drawn there.

## Further consideration

1. The keep rule lists names the team uses today. What would you put in its place if three teams shared this Prometheus and each wanted different interface metrics?
2. Each router is scraped through r3. If r3 failed, every router would look down at once. How would you tell "three routers are down" from "the path to them is"?
3. bgp-textfile runs every 15 seconds whatever the scrape interval. What goes wrong if Prometheus scrapes every second and the script still writes every 15?
4. The SR Linux version names one leaf per subscription. Which of node_exporter's options come closest to that, and where do they stop?

## Reference

- [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): scrape_config, defaults (1 m interval, 10 s timeout), `relabel_configs` and `metric_relabel_configs`, `keep` and `drop` (Parts 1 and 3)
- [Prometheus storage](https://prometheus.io/docs/prometheus/latest/storage/): the head block in memory, two-hour blocks (Part 2)
- [Querying basics, staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/#staleness): a series that stops appearing is marked stale (Implementation notes)
- [Exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/): the text format, the optional timestamp (Concepts)
- [Instrumentation: do not overuse labels](https://prometheus.io/docs/practices/instrumentation/#do-not-overuse-labels) and [naming](https://prometheus.io/docs/practices/naming/#metric-names): cardinality and `_total` (Concepts, Part 5)
- [node_exporter](https://github.com/prometheus/node_exporter): collectors, `--collector.disable-defaults`, the textfile collector and its write-then-move advice (Parts 2 and 5)
- [frr_exporter](https://github.com/tynany/frr_exporter): socket and vtysh modes, default collectors, port 9342 (Part 5, Implementation notes)
- [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): timestamps set by the target (§2.2.1), STREAM subscriptions (§3.5.1.5.2) (Before you start, Implementation notes)
- Julius Volz and Björn Rabenstein, [Prometheus: Monitoring at SoundCloud](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud), SoundCloud developers blog, January 26, 2015: why SoundCloud built Prometheus, its need for a multi-dimensional data model (Introduction)
- [Prometheus: overview](https://prometheus.io/docs/introduction/overview/): started in 2012, labels as key-value pairs (Introduction, Concepts)
- [Prometheus: frequently asked questions](https://prometheus.io/docs/introduction/faq/): "Why do you pull rather than push?" (Concepts)
- [gnmic: outputs](https://gnmic.openconfig.net/user_guide/outputs/output_intro/): the output types, and collecting once for several outputs (Introduction)
- [Grafana provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/): data sources and dashboards from files (Part 4)
- [PromQL functions: rate](https://prometheus.io/docs/prometheus/latest/querying/functions/#rate): the panel's query (Part 4)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `show bgp neighbors` and its JSON (Part 5)
- Measured in dispatch captures of this lab on Dec 24, 2026 (run 20261224-181651 on the Linux test laptop, run 20261224-222916 on the Mac test machine): node_exporter 656 samples with its default collectors and 233 with netdev, netclass and textfile; 55 and 33 through the two rules; frr_exporter 83; scrape durations; frr_exporter's BGP collector 1.1–16.2 ms; vtysh 9–13 ms; the flap seen in the counter and not in the gauge
