<!-- only: srl -->
# Telemetry troubleshooting: the graph with holes, the panel that never drew and the series that kept multiplying
<!-- /only -->
<!-- only: frr -->
# Telemetry pipeline troubleshooting: the frozen counter, the rule that never fires and the series that multiply
<!-- /only -->

## Introduction

**Where the story starts.** The module's reading, `tel-primer`, tells where streaming telemetry came from and what a pipeline chooses at scale. The `tel-lab` series then built one, step by step: a collector into Prometheus (`tel-lab-pipeline`), one counter read three ways (`tel-lab-compare`), and state changes turned into pages (`tel-lab-events`).

**The problem this lab practices.** A telemetry pipeline can fail quietly: what breaks is what the team sees, a panel, a count or a page, and often nothing reports the problem. Finding it means following one value from the router, through each stage of the pipeline, to the place where it is drawn or alerted on, and checking at each stage whether it is still what it should be.

**Where this lab fits.** This is the last lesson of the Observability area's telemetry module. Three tickets wait, each a report from someone on the team. The network is the series' network, and the checks from the earlier labs apply here too.

## Before you start

<!-- only: srl -->
- The `tel-lab` series, all three steps: gnmic, a client for the gRPC Network Management Interface (gNMI), as a collector with a Prometheus output and processors, the sample interval against the scrape, and on-change events. This lab's network is that series' network, with a collector the night shift set up and three things wrong with it.
- `tel-primer`, *Cadence against cardinality*: what one time series is, and what multiplies series and samples.
<!-- /only -->
<!-- only: frr -->
**This is the FRR version of `tel-troubleshooting`.** FRRouting (FRR) has no gRPC Network Management Interface (gNMI) server, so the tickets here are about a scraped pipeline: exporters, the textfile collector, Prometheus and its rules. What an FRR-only learner can't see: a **subscription** that fails or falls behind, **on-change** updates that stop arriving, and the **router's timestamps** that show how old a value is.

Here the age of a value comes from the collector's clock, the files' modification times and the scrapes. The SR Linux version, `tel-troubleshooting`, has gNMI tickets on the same network shape.

- `tel-pipeline-frr`: the exporters, the scrape jobs and `bgp-textfile`.
- `tel-events-frr`: the BGPPeerDown and BGPSessionReset rules, Alertmanager (which groups alerts and sends them on) and the pager.

There are no quiz questions here. Each ticket is a report from someone on the team; the fault is somewhere between FRR and the pager, and you find it.
<!-- /only -->

## Scenario

<!-- only: srl -->
The network operations center (NOC) runs one gnmic collector, `noc`, for both SR Linux routers. Its file is `/etc/gnmic/noc.yaml`; it logs to `/var/log/gnmic-noc.log`; Prometheus scrapes its page every 15 seconds, and Grafana has a dashboard, **NOC links**, in the folder Lab. Three tickets are open:
<!-- /only -->
<!-- only: frr -->
It's the morning after a maintenance window. The team runs `tel-events-frr`'s pipeline on all three routers: frr_exporter and node_exporter with the textfile collector, `bgp-textfile` writing each Border Gateway Protocol (BGP) session's established and dropped counts every 15 seconds, Prometheus scraping every 15 seconds with the BGP rules evaluated every 5, and Alertmanager sending every alert to the pager. Three tickets are waiting.
<!-- /only -->

<!-- only: srl -->
1. **"srl2's uplink graph has holes."** The panel *srl2 uplink to r1* draws a line, then nothing, then a line again, all day.
2. **"srl1's uplink panel has never drawn anything."** The panel *srl1 uplink to r1* is empty since the collector was set up. gnmic's log shows no error.
3. **"The series count keeps climbing."** The panel *Series from gnmic* is many times what it was when the collector was set up, and it keeps moving. Nothing was added to the network.
<!-- /only -->
<!-- only: frr -->
| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| r1 | FRR, autonomous system (AS) 65001; node_exporter :9100, frr_exporter :9342 | 10.255.0.1 | eth1 192.168.11.1/24 → cli1, eth2 10.0.12.0/31 → r2, eth3 10.0.13.0/31 → r3 |
| r2 | FRR, AS 65002; the same | 10.255.0.2 | eth1 192.168.22.1/24 → srv1, eth2 10.0.12.1/31 → r1, eth3 10.0.23.0/31 → r3 |
| r3 | FRR, AS 65003; the same | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.23.1/31 → r2, eth3 192.168.100.1/24 → collector |
| cli1, srv1 | hosts | | eth1 192.168.11.10/24, 192.168.22.10/24 |
| collector | Prometheus 2.52 (:9090), Alertmanager 0.27 (:9093), pager (:9099), Grafana 11.0 (:3000) | | eth1 192.168.100.10/24 |
<!-- /only -->

<!-- only: srl -->
| Node | Role |
|---|---|
| `srl1`, `srl2` | SR Linux routers, gNMI targets on Transmission Control Protocol (TCP) port 57400; each one's uplink goes to `r1` |
| `r1` | FRRouting (FRR) router between them |
| `cli1`, `srv1` | hosts behind `srl1` and `srl2` |
| `collector` | the NOC collector (gnmic), Prometheus and Grafana |

Each ticket is closed when the panel shows what it should, with the fix in the collector's own file: the routers are fine, and Prometheus and the dashboard are as the team wants them.
<!-- /only -->
<!-- only: frr -->
The helpers from the earlier labs are here: `prom '<query>'` and `reload-prom` on collector, `reload-am` and `pager-log` too, and `pull`, `restore` and `wait-page` on the routers.
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
### Follow a value from the router to the panel
<!-- /only -->
<!-- only: frr -->
**Follow the value, one hop at a time.** Every number on a dashboard took the same path: FRR's own view (vtysh) → an exporter's page (or a `.prom` file the textfile collector reads) → a scrape → Prometheus's storage → a query, a rule, a page. When a number is wrong or missing, compare it at each hop, starting where it's born. The hop where it changes is where the fault is.
<!-- /only -->

<!-- only: srl -->
Every value on a panel has passed the same stages, and each one has its own evidence:
<!-- /only -->
<!-- only: frr -->
**How old is it?** A value can be right and old. Prometheus marks a series stale when a scrape no longer has it, and a query stops returning it ([staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/#staleness)). But a series an exporter keeps reporting, from a file nobody updates, is never stale: it's just frozen. The textfile collector reports each file's modification time as `node_textfile_mtime_seconds` ([node_exporter](https://github.com/prometheus/node_exporter#textfile-collector)), so `time() - node_textfile_mtime_seconds` is how old each file is.
<!-- /only -->

<!-- only: srl -->
| Stage | Where to look |
|---|---|
| the router has it | `gnmic ... get --path ...` or `subscribe --mode once` from `collector`: ask the router directly, without the collector |
| the subscription asks for it | `/etc/gnmic/noc.yaml`: targets, subscriptions, paths, intervals |
| gnmic receives it | `/var/log/gnmic-noc.log`; `gnmic ... subscribe --path ... --format event` by hand |
| processors keep it, and how | the output's `event-processors` and the `processors:` section |
| gnmic's page shows it | `curl -s 127.0.0.1:9804/metrics \| grep -v '^#'` |
| Prometheus stores it | `prom '<metric>'`, `prom 'count_over_time(<metric>[2m])'`, `scrape_samples_scraped` |
| the panel draws it | the panel's query, run with `prom` |
<!-- /only -->
<!-- only: frr -->
**A healthy rule can be wrong.** Prometheus reports a rule as `health: ok` when its expression evaluated without an error. An expression that returns nothing isn't an error, and a comparison on nothing returns nothing too ([querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/)). Test a rule's expression by hand, then test it again without its comparison: you should see the series it is about.
<!-- /only -->

<!-- only: srl -->
Start at the panel, and walk back towards the router until you find the value. The fault is between the last stage where you saw it and the first where you didn't.
<!-- /only -->
<!-- only: frr -->
**A series is a name plus every label.** Change any label's value and you have a new series. Labels with a few values (a router, a peer) are fine; a label whose value keeps changing makes a new series each time, and the old ones stay in Prometheus's head block (the newest samples, held in memory) until they age out ([naming and labels](https://prometheus.io/docs/practices/naming/#labels)). `prometheus_tsdb_head_series` counts the series held in memory.
<!-- /only -->

<!-- only: srl -->
The direct question to a router, from `collector`, is the same in every ticket. A subscription in once mode gives one full answer and ends:

```bash on:collector
G='gnmic -a 172.16.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf'
$G get --path /interface/name
$G subscribe --mode once --path '/interface[name=ethernet-1/2]/statistics/in-octets' --format event
```

(srl2 is `172.16.2.1:57400`.)

### Three things that are easy to forget

- **gnmic's Prometheus output has settings of its own.** It holds each series' newest value for Prometheus to scrape, and its documented defaults apply to every setting the file doesn't write ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)).
- **A path is checked before it is used.** SR Linux checks a path's elements against its YANG (Yet Another Next Generation) model, and a key's value against the key's pattern, and rejects what doesn't fit. In this lab's dispatch capture, the recorded output of a test run (run 20261224-181635), an unknown element (`statistic`) and a badly formed key (`Ethernet-1/2`) were both rejected with `InvalidArgument`.
- **Every distinct set of labels is a new series.** A label with a few values multiplies the count; a label whose value never repeats makes a new series at every change ([Prometheus naming: labels](https://prometheus.io/docs/practices/naming/)).

```show
title: "A value's path, stage by stage"
text: "The stages one value takes from a router to a panel. Each ticket's symptom is at the right-hand end; finding the stage where it goes wrong is the ticket."
simplifies: "Where each ticket's fault is, is not shown: finding it is the ticket."
scene:
  type: lanes
  from: "tel-troubleshooting: the stages of one value, after the tel-lab series"
  lanes: [{value: one value}]
  slots: [{rtr: router}, {sub: subscription}, {proc: processors}, {page: gnmic page}, {prom: Prometheus}, {panel: panel}]
simulate:
  - caption: "The router has the value; the subscription's path and interval decide whether and how often it is sent."
    pins: {now: sub}
    mark: {value.rtr: {text: "has it", tone: info}, value.sub: {text: "asks for it", tone: info}}
  - caption: "Processors change names, values and labels, or drop the value, before the output sees it."
    pins: {now: proc}
    mark: {value.proc: {text: "kept, renamed, labeled", tone: info}}
  - caption: "gnmic's page holds the newest value; Prometheus stores it at each scrape, and the panel draws what Prometheus stored."
    pins: {now: panel}
    mark: {value.page: {text: "newest value", tone: info}, value.prom: {text: "a sample per scrape", tone: info}, value.panel: {text: "drawn", tone: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A value's path, stage by stage
text: "Five places one value passes through. Read it at each, in order, until two disagree."
simplifies: "The rule and the page are drawn as one hop."
scene:
  type: lanes
  from: "tel-troubleshooting-frr: FRR 10.4, frr_exporter 1.12.0, node_exporter 1.8.0, Prometheus 2.52"
  lanes: [{v: "one BGP number"}]
  slots: [{frr: "vtysh"}, {page: "exporter page"}, {scr: "the scrape"}, {q: "a query"}, {rule: "rule, page"}]
simulate:
  - caption: "Where it's born: show bgp neighbors on the router. This is the truth the rest should match."
    pins: {now: frr}
  - caption: "The exporter's page, read from collector with curl: the same number, as Prometheus will get it. For the textfile counters, also how old the file is."
    pins: {now: page}
  - caption: "The scrape: is the target up, and how many samples came? curl the targets API."
    pins: {now: scr}
  - caption: "A query: prom on collector. Run the rule's expression too, with and without its comparison."
    pins: {now: q}
  - caption: "The rule's state, Alertmanager's alerts and the pager's log, each in turn."
    pins: {now: rule}
```
<!-- /only -->

## Part 1 — Ticket 1: a graph you can't trust

<!-- only: srl -->
### Where to look
<!-- /only -->
<!-- only: frr -->
> *From the on-call engineer:* "The maintenance window included a reset of r2's BGP session to r1, and I watched it happen. But the dashboard's drop counter for r2 still says 0, and no BGPSessionReset page came. The counters for r1 and r3 look fine."
<!-- /only -->

<!-- only: srl -->
1. The panel's query, by hand: `prom 'gnmic_out_octets{source="srl2"}'`, several times over two minutes. Is the series always there?
2. How many samples Prometheus stored in two minutes, against how many scrapes there were: `prom 'count_over_time(gnmic_out_octets{source="srl2",interface_name="ethernet-1/1"}[2m])'`. Prometheus scrapes every 15 seconds.
3. gnmic's page, every few seconds for two minutes: `curl -s 127.0.0.1:9804/metrics | grep 'source="srl2"'`. When does the series appear, and when does it go?
4. `/etc/gnmic/noc.yaml`: every interval that touches srl2's uplink, and every default of the output that is written nowhere in the file.
<!-- /only -->
<!-- only: frr -->
**Task 1.** Find out where r2's count stops, and fix it there, so that Prometheus has r2's real count of drops on its session to r1, and follows it as it changes.
<!-- /only -->

<!-- only: srl -->
```show
title: "Ticket 1, what to compare"
text: "What count_over_time tells you about a series that's sometimes there. Prometheus scrapes every 15 seconds, so two minutes is 8 scrapes."
simplifies: "Worked from the scrape interval, not measured: your counts are what the ticket is about."
scene: {type: table}
tables:
  "srl2's uplink, last 2 minutes":
    columns: [scrapes, samples stored, means]
    rows:
      - ["8", "8", "there at every scrape"]
      - ["8", "fewer", "missing at some scrapes"]
simulate:
  - caption: "A series that's always on gnmic's page gets one sample per scrape."
    mark: {"srl2's uplink, last 2 minutes": {"8": {means: ok}}}
  - caption: "Fewer samples than scrapes: at some scrapes, the page didn't have the series. A graph draws those as holes."
    mark: {"srl2's uplink, last 2 minutes": {"fewer": {means: warn}}}
```

**Task 1.** Make srl2's uplink a series that is on gnmic's page at every scrape, with the fix in `/etc/gnmic/noc.yaml`. Restart the collector with `gnmic-ctl restart noc`, and give Prometheus two minutes to fill the window.
<!-- /only -->
<!-- only: frr -->
```show
title: Ticket 1, what to compare
text: "A counter that doesn't move: is it stuck at the source, in transit, or in storage?"
simplifies: "Questions only; the answers are r2's."
scene:
  type: table
  from: "tel-troubleshooting-frr, a method for a counter that doesn't move"
  refs: {}
tables:
  "Ticket 1":
    columns: [hop, ask, look at]
    rows:
      - [FRR, "what does r2 count?", "vtysh on r2"]
      - [exporter page, "the same number?", "curl r2 :9100/metrics"]
      - [the file, "how old is it?", "node_textfile_mtime_seconds"]
      - [the writer, "what does it do?", "the script that writes it"]
simulate:
  - caption: "Start at the source: if FRR's own count is right, the fault is downstream."
    mark: {"Ticket 1": {FRR: {ask: info}}}
  - caption: "Then each hop in turn. A value that matches but is old points at whatever should be refreshing it."
    mark: {"Ticket 1": {"the file": {ask: info}, "the writer": {ask: info}}}
```
<!-- /only -->

## Part 2 — Ticket 2: nothing arrives, and nothing reports an error

<!-- only: srl -->
### Where to look
<!-- /only -->
<!-- only: frr -->
> *From the network tester:* "During the window I pulled r2–r3 for a full minute, on r3's side, to test the pager. Grafana showed the session down, `frr_bgp_peer_state` went to 0, and nothing paged. Prometheus says the BGPPeerDown rule is healthy."
<!-- /only -->

<!-- only: srl -->
1. The panel's query by hand: `prom 'gnmic_in_octets{source="srl1"}'`. Which interfaces does Prometheus have for srl1, and is the uplink one of them?
2. gnmic's log: `grep -i -E 'error|srl1' /var/log/gnmic-noc.log`. Did the subscription start?
3. Ask srl1 directly, with the subscription's own paths, copied from `noc.yaml`, in a `subscribe --mode once`. What comes back?
4. Ask srl1 what it has: `get --path /interface/name`. Compare every element and key of the subscription's paths with srl1's answer and with the `tel-lab` series' workbooks.
<!-- /only -->
<!-- only: frr -->
**Task 2.** Find out why BGPPeerDown didn't fire, fix it, and test it the way the tester did: pull r3's eth2 (`pull eth2` on r3) until the page for r3's session to r2 arrives, then `restore eth2`.
<!-- /only -->

<!-- only: srl -->
```show
title: "Ticket 2, asking by hand"
text: "What SR Linux 25.10.1 answered in this lab's dispatch capture, to a once subscription with a broken path."
simplifies: "/interface[name=ethernet-1/2]/statistics/in-octets changed in three ways; each came back as InvalidArgument; the error texts are cut to their key words, quoted."
scene: {type: table, from: "tel-troubleshooting dispatch capture 20261224-181635 (Windows), gnmic 0.49.0, Dec 24"}
tables:
  "srl1's answer":
    columns: [what was wrong, answer]
    rows:
      - ["an element misspelled", "unknown element 'statistic'"]
      - ["a key's value badly formed", "Must match the pattern '...'"]
      - ["an OpenConfig path", "unknown element 'interfaces'"]
simulate:
  - caption: "SR Linux checks every element against its model, and says which elements it would have taken."
    mark: {"srl1's answer": {"an element misspelled": {answer: bad}}}
  - caption: "A key's value is checked against the key's pattern too: an upper-case E is rejected."
    mark: {"srl1's answer": {"a key's value badly formed": {answer: bad}}}
  - caption: "OpenConfig's models aren't on in this lab's SR Linux, so /interfaces/... is an unknown element too (tel-primer, OpenConfig against native paths)."
    mark: {"srl1's answer": {"an OpenConfig path": {answer: bad}}}
```

Each of those is an error you can see. The ticket says there is none.

**Task 2.** Get srl1's uplink counters into Prometheus under the names the panel uses, with the fix in `/etc/gnmic/noc.yaml`. Restart the collector.
<!-- /only -->
<!-- only: frr -->
```show
title: Ticket 2, asking by hand
text: "A rule is a query on a clock. Run the query yourself, at each step of the path, before blaming Alertmanager."
simplifies: "Questions only; the answers are this site's."
scene:
  type: table
  from: "tel-troubleshooting-frr, a method for an alert that doesn't fire"
  refs: {}
tables:
  "Ticket 2":
    columns: [step, ask, look at]
    rows:
      - [the rule, "what was loaded?", "the rules API"]
      - [by hand, "what does it return?", "prom, whole expression"]
      - [without comparison, "the right series?", "prom, left side only"]
      - [downstream, "did it go on?", "Alertmanager API, pager-log"]
simulate:
  - caption: "health=ok only says the expression ran. Run it yourself, with and without its comparison."
    mark: {"Ticket 2": {"without comparison": {ask: info}}}
  - caption: "Only once the expression returns the session you pulled is it worth looking at Alertmanager."
    mark: {"Ticket 2": {downstream: {ask: info}}}
```
<!-- /only -->

## Part 3 — Ticket 3: the series that multiply

<!-- only: srl -->
### Where to look
<!-- /only -->
<!-- only: frr -->
> *From the team lead:* "Prometheus's memory keeps growing, and `prometheus_tsdb_head_series` goes up every time I look, though nobody added a router or a job. It started with the maintenance window."
<!-- /only -->

<!-- only: srl -->
1. How many series each scrape brings, and how it moves: `prom 'scrape_samples_scraped{job="gnmic"}'`, a few times, 15 seconds apart.
2. By router and by name: `prom 'count by (source) ({job="gnmic"})'` and `prom 'count by (__name__) ({job="gnmic", source="srl1"})'`. Which name has far more series than it has interfaces?
3. Several of those series in full, on gnmic's page: `curl -s 127.0.0.1:9804/metrics | grep -v '^#' | grep 'source="srl1"' | head -5`. What differs from one series to the next?
4. Walk back through the stages in Concepts: the router's own answer by hand (`subscribe --mode once --format event`) against what gnmic's page shows. Where do the two first differ?
<!-- /only -->
<!-- only: frr -->
**Task 3.** Find what's making new series, and stop it at the source, so that each of r1's textfile counters is one series per BGP session again.
<!-- /only -->

<!-- only: srl -->
```show
title: "Ticket 3, where new series come from"
text: "Prometheus keeps one series per metric name and set of labels. Step through how one more label value makes one more series."
simplifies: "Label values made up to show the rule; the ticket's own labels are on gnmic's page."
scene: {type: table}
tables:
  "series for one metric":
    columns: [labels, series]
    rows:
      - ["source, interface_name", "1 per interface"]
      - ["+ a label with 3 values", "3 per interface"]
      - ["+ a label that never repeats", "1 more at every change"]
simulate:
  - caption: "The labels gnmic adds from the path and the target: bounded by the network's size."
    mark: {"series for one metric": {"source, interface_name": {series: ok}}}
  - caption: "A label with a few known values multiplies the count by that many, once."
    mark: {"series for one metric": {"+ a label with 3 values": {series: warn}}}
  - caption: "A label whose value keeps changing makes a new series each time: the count has no limit."
    mark: {"series for one metric": {"+ a label that never repeats": {series: bad}}}
```

**Task 3.** Bring the series from gnmic back to a count that only grows when the network grows, with the fix in `/etc/gnmic/noc.yaml`, keeping the short metric names the panels use. Restart the collector.
<!-- /only -->
<!-- only: frr -->
```show
title: Ticket 3, where new series come from
text: "Count series by metric name, over a few minutes, and see which count climbs. Then look at that metric's series side by side."
simplifies: "Questions only; the answers are this site's."
scene:
  type: table
  from: "tel-troubleshooting-frr, a method for series that keep growing"
  refs: {}
tables:
  "Ticket 3":
    columns: [step, ask, look at]
    rows:
      - [how many, "still growing?", "head series, twice"]
      - [which metric, "more than expected?", "count by (__name__)"]
      - [which label, "what differs?", "the series side by side"]
      - [where from, "who writes it?", "the page, then its writer"]
simulate:
  - caption: "Each series is a name plus all its labels. More series than sessions means some label has more values than it should."
    mark: {"Ticket 3": {"which label": {ask: info}}}
  - caption: "Fix it where the label is made. Old series leave the query window after a minute, and the head block after its next compaction."
    mark: {"Ticket 3": {"where from": {ask: info}}}
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **Asking SR Linux by hand.** The `G=` line in Concepts is gnmic's flags for this lab: `-a 172.16.1.1:57400` is the router's gNMI server, `-u`/`-p` the lab's login, `--skip-verify` accepts the router's Transport Layer Security (TLS) certificate without checking it (lab only), and `-e json_ietf` asks for values as JavaScript Object Notation (JSON) with names per Request for Comments (RFC) 7951, the same settings as the collectors in the `tel-lab` series ([gnmic](https://gnmic.openconfig.net/)).
- **SR Linux checks a path when the subscription starts.** SR Linux 25.10.1 checked every element of a path against its YANG model, and every key's value against the key's pattern, and answered a bad one with `InvalidArgument` in this lab's dispatch capture (gnmic 0.49.0). OpenConfig's models aren't on in this lab's SR Linux, so its native paths (`/interface[name=...]`) are the ones that work ([SR Linux 25.7: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html)).
- **One file, one restart.** `gnmic-ctl` is the series' small helper: `gnmic-ctl restart noc` stops the running collector, starts `gnmic --config /etc/gnmic/noc.yaml subscribe` again with its log in `/var/log/gnmic-noc.log`, and prints the first errors it finds there. Restart after every edit to the file, then give Prometheus a few scrapes before you judge.
- **On FRR.** FRR has no gNMI server: `tel-troubleshooting-frr` works the same three kinds of symptom on a scraped pipeline, where a value's age comes from the collector's clock and the files' modification times rather than from the router's own timestamps.
<!-- /only -->
<!-- only: frr -->
- **Restarting a writer.** `bgp-textfile` is a shell loop started at boot; after you edit it, stop the running loop and start it again (`pkill -f bgp-textfile`, then `nohup bgp-textfile 15 >/dev/null 2>&1 &`), or the old copy keeps running.
- **Write, then rename.** `bgp-textfile` writes to a temporary file and renames it, so node_exporter never reads half a file ([node_exporter textfile collector](https://github.com/prometheus/node_exporter#textfile-collector)).
- **On SR Linux.** Over gNMI the evidence is different: each update carries the router's own timestamp, so a value's age comes from the router rather than from a file's modification time, and SR Linux checks a subscription's path against its model when the subscription starts. `tel-troubleshooting` works its tickets there.
<!-- /only -->

## Summary

<!-- only: srl -->
- Every value on a panel has passed the same stages: the router, the subscription, gnmic, its processors, its page, Prometheus and the panel's query.
- Each stage has its own evidence, so you can read the value there instead of guessing.
- Start at the panel and walk back towards the router. The fault is between the last stage where you saw the value and the first where you didn't.
- Asking the router directly, without the collector, tells you what the router itself has to say.
- A series is one distinct set of labels under a metric name, and counting series by router and by name shows where they are.
- Restart the collector after every edit, then give Prometheus a few scrapes before you judge a fix.
<!-- /only -->
<!-- only: frr -->
- Every number on a dashboard took the same path: FRR's own view, an exporter's page or a file it reads, a scrape, Prometheus's storage, and then a query, a rule or a page.
- When a number is wrong or missing, compare it at each hop, starting where it is born. The hop where it changes is where the fault is.
- Test each hop by hand before you trust or blame anything after it.
- A series is a metric name plus every label, so count series by name and compare them side by side.
- Fix a fault at the hop where it starts, then prove the fix at the far end of the path.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| Stage | One place a value passes through between the router and the panel | Follow a value from the router to the panel |
| Subscription | What the collector asks a router for: paths, modes and intervals | Follow a value from the router to the panel |
| Processor | A step in gnmic that keeps, changes or drops a value | Follow a value from the router to the panel |
| gnmic's page | The web page of metrics that Prometheus scrapes | Follow a value from the router to the panel |
| Once mode | A subscription that gives one full answer and ends | Follow a value from the router to the panel |
| Path | The elements and keys that name a value in the router's model | Three things that are easy to forget |
| Series | One metric name with one distinct set of labels | Three things that are easy to forget |
<!-- /only -->
<!-- only: frr -->
| Hop | One place a value passes through between FRR and the pager | Concepts for this lab |
| Exporter | A program on a router that publishes its numbers as a page | Concepts for this lab |
| Scrape | One request from Prometheus for an exporter's page | Concepts for this lab |
| Alertmanager | The program that groups alerts and sends the page | Before you start |
| Series | A metric name plus every label | Concepts for this lab |
| Head block | The newest samples, which Prometheus holds in memory | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check tel-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check tel-troubleshooting-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- **Ask the router directly, with the collector's own login, and you see what any holder of that login sees.** The NOC collector's file holds a password that reads every router's state. Keep it readable by the collector's user only, and give that user a read-only role.
- **A label explosion is a way to take monitoring down.** Prometheus's memory grows with the number of series. A value an outsider can change should never become a label: whoever can make new values can make new series.
- **A quiet failure is a monitoring gap.** An empty panel with no error raises no alarm, so a link can be unwatched for weeks. An alert on a missing series (`absent(...)`) catches it.
<!-- /only -->
<!-- only: frr -->
- **The exporters answer anyone who can route to them.** Each router's node_exporter (:9100) and frr_exporter (:9342) listen on the router's loopback, 10.255.0.x, which every router advertises, and the scrapes here are plain Hypertext Transfer Protocol (HTTP) with no login. frr_exporter's page lists every BGP peer and its state ([frr_exporter](https://github.com/tynany/frr_exporter#bgp)), a map of who the site peers with. Allow only the collector to reach those ports, with a filter on each router.
- **Whoever can write to the textfile directory can write metrics.** node_exporter reads every `.prom` file in `/var/lib/node_exporter/textfile` and Prometheus stores what it reads ([node_exporter textfile collector](https://github.com/prometheus/node_exporter#textfile-collector)). Keep the directory writable only by the user that runs the writer.
- **Who may change what pages?** The alerting rules are files in `/etc/prometheus/rules/` on collector ([alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)), and Alertmanager, which decides what reaches the pager, listens on every address of collector at :9093. Keep both files editable by the monitoring team only, review every change to them, and let only the team's own hosts reach ports 9090 and 9093.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Ticket 1 can be fixed in two places in `noc.yaml`. Which other one is there, and what does each cost?
2. For Ticket 2, what single Prometheus alert would have caught the empty panel the first day?
3. After Ticket 3, Prometheus still has the old series on disk. What do they cost now, and when do they go?
<!-- /only -->
<!-- only: frr -->
1. What alert would have caught Ticket 1 before the on-call engineer did?
2. How would you test every alerting rule's expression automatically, so a broken rule is found the day it's written? (`promtool test rules` is a start.)
3. Which labels would you allow on a textfile metric, and how would you enforce it?
<!-- /only -->

## Reference

<!-- only: srl -->
- [gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/): its settings (Concepts, Ticket 1).
- [gnmic](https://gnmic.openconfig.net/): the `get` and `subscribe` commands, `--mode once`, `--format event` (Ticket 2).
- [SR Linux 25.7: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): paths and models (Ticket 2, Implementation notes).
- [RFC 7951](https://www.rfc-editor.org/rfc/rfc7951.html): JSON encoding of YANG data, `json_ietf` (Implementation notes).
- [gnmic event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/): one of the stages (Concepts).
- [Prometheus naming: labels](https://prometheus.io/docs/practices/naming/) and [data model](https://prometheus.io/docs/concepts/data_model/): series and cardinality (Ticket 3).
- [PromQL functions](https://prometheus.io/docs/prometheus/latest/querying/functions/): `count_over_time`, `absent` (Tickets 1 and 2).
<!-- /only -->
<!-- only: frr -->
- [Prometheus querying basics: staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/#staleness) (Concepts)
- [Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/) (Ticket 2)
- [Prometheus naming practices: labels](https://prometheus.io/docs/practices/naming/#labels) (Concepts, Ticket 3)
- [node_exporter textfile collector](https://github.com/prometheus/node_exporter#textfile-collector): `.prom` files, `node_textfile_mtime_seconds`, write-then-rename (Concepts, Implementation notes)
- [frr_exporter](https://github.com/tynany/frr_exporter#bgp): `frr_bgp_peer_state` (Ticket 2)
<!-- /only -->
