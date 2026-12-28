# Telemetry troubleshooting: the graph with holes, the panel that never drew and the series that kept multiplying

## Before you start

- The `tel-lab` series, all three steps: gnmic, a client for the gRPC Network Management Interface (gNMI), as a collector with a Prometheus output and processors, the sample interval against the scrape, and on-change events. This lab's network is that series' network, with a collector the night shift set up and three things wrong with it.
- `tel-primer`, *Cadence against cardinality*: what one time series is, and what multiplies series and samples.

## Scenario

The network operations center (NOC) runs one gnmic collector, `noc`, for both SR Linux routers. Its file is `/etc/gnmic/noc.yaml`; it logs to `/var/log/gnmic-noc.log`; Prometheus scrapes its page every 15 seconds, and Grafana has a dashboard, **NOC links**, in the folder Lab. Three tickets are open:

1. **"srl2's uplink graph has holes."** The panel *srl2 uplink to r1* draws a line, then nothing, then a line again, all day.
2. **"srl1's uplink panel has never drawn anything."** The panel *srl1 uplink to r1* is empty since the collector was set up. gnmic's log shows no error.
3. **"The series count keeps climbing."** The panel *Series from gnmic* is many times what it was when the collector was set up, and it keeps moving. Nothing was added to the network.

| Node | Role |
|---|---|
| `srl1`, `srl2` | SR Linux routers, gNMI targets on Transmission Control Protocol (TCP) port 57400; each one's uplink goes to `r1` |
| `r1` | FRRouting (FRR) router between them |
| `cli1`, `srv1` | hosts behind `srl1` and `srl2` |
| `collector` | the NOC collector (gnmic), Prometheus and Grafana |

Each ticket is closed when the panel shows what it should, with the fix in the collector's own file: the routers are fine, and Prometheus and the dashboard are as the team wants them.

## Concepts for this lab

### Follow a value from the router to the panel

Every value on a panel has passed the same stages, and each one has its own evidence:

| Stage | Where to look |
|---|---|
| the router has it | `gnmic ... get --path ...` or `subscribe --mode once` from `collector`: ask the router directly, without the collector |
| the subscription asks for it | `/etc/gnmic/noc.yaml`: targets, subscriptions, paths, intervals |
| gnmic receives it | `/var/log/gnmic-noc.log`; `gnmic ... subscribe --path ... --format event` by hand |
| processors keep it, and how | the output's `event-processors` and the `processors:` section |
| gnmic's page shows it | `curl -s 127.0.0.1:9804/metrics \| grep -v '^#'` |
| Prometheus stores it | `prom '<metric>'`, `prom 'count_over_time(<metric>[2m])'`, `scrape_samples_scraped` |
| the panel draws it | the panel's query, run with `prom` |

Start at the panel, and walk back towards the router until you find the value. The fault is between the last stage where you saw it and the first where you didn't.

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

## Part 1 — Ticket 1: a graph you can't trust

### Where to look

1. The panel's query, by hand: `prom 'gnmic_out_octets{source="srl2"}'`, several times over two minutes. Is the series always there?
2. How many samples Prometheus stored in two minutes, against how many scrapes there were: `prom 'count_over_time(gnmic_out_octets{source="srl2",interface_name="ethernet-1/1"}[2m])'`. Prometheus scrapes every 15 seconds.
3. gnmic's page, every few seconds for two minutes: `curl -s 127.0.0.1:9804/metrics | grep 'source="srl2"'`. When does the series appear, and when does it go?
4. `/etc/gnmic/noc.yaml`: every interval that touches srl2's uplink, and every default of the output that is written nowhere in the file.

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

## Part 2 — Ticket 2: nothing arrives, and nothing reports an error

### Where to look

1. The panel's query by hand: `prom 'gnmic_in_octets{source="srl1"}'`. Which interfaces does Prometheus have for srl1, and is the uplink one of them?
2. gnmic's log: `grep -i -E 'error|srl1' /var/log/gnmic-noc.log`. Did the subscription start?
3. Ask srl1 directly, with the subscription's own paths, copied from `noc.yaml`, in a `subscribe --mode once`. What comes back?
4. Ask srl1 what it has: `get --path /interface/name`. Compare every element and key of the subscription's paths with srl1's answer and with the `tel-lab` series' workbooks.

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

## Part 3 — Ticket 3: the series that multiply

### Where to look

1. How many series each scrape brings, and how it moves: `prom 'scrape_samples_scraped{job="gnmic"}'`, a few times, 15 seconds apart.
2. By router and by name: `prom 'count by (source) ({job="gnmic"})'` and `prom 'count by (__name__) ({job="gnmic", source="srl1"})'`. Which name has far more series than it has interfaces?
3. Several of those series in full, on gnmic's page: `curl -s 127.0.0.1:9804/metrics | grep -v '^#' | grep 'source="srl1"' | head -5`. What differs from one series to the next?
4. Walk back through the stages in Concepts: the router's own answer by hand (`subscribe --mode once --format event`) against what gnmic's page shows. Where do the two first differ?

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

## Implementation notes

- **Asking SR Linux by hand.** The `G=` line in Concepts is gnmic's flags for this lab: `-a 172.16.1.1:57400` is the router's gNMI server, `-u`/`-p` the lab's login, `--skip-verify` accepts the router's Transport Layer Security (TLS) certificate without checking it (lab only), and `-e json_ietf` asks for values as JavaScript Object Notation (JSON) with names per Request for Comments (RFC) 7951, the same settings as the collectors in the `tel-lab` series ([gnmic](https://gnmic.openconfig.net/)).
- **SR Linux checks a path when the subscription starts.** SR Linux 25.10.1 checked every element of a path against its YANG model, and every key's value against the key's pattern, and answered a bad one with `InvalidArgument` in this lab's dispatch capture (gnmic 0.49.0). OpenConfig's models aren't on in this lab's SR Linux, so its native paths (`/interface[name=...]`) are the ones that work ([SR Linux 25.7: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html)).
- **One file, one restart.** `gnmic-ctl` is the series' small helper: `gnmic-ctl restart noc` stops the running collector, starts `gnmic --config /etc/gnmic/noc.yaml subscribe` again with its log in `/var/log/gnmic-noc.log`, and prints the first errors it finds there. Restart after every edit to the file, then give Prometheus a few scrapes before you judge.
- **On FRR.** FRR has no gNMI server: `tel-troubleshooting-frr` works the same three kinds of symptom on a scraped pipeline, where a value's age comes from the collector's clock and the files' modification times rather than from the router's own timestamps.

## Summary

- Every value on a panel has passed the same stages: the router, the subscription, gnmic, its processors, its page, Prometheus and the panel's query.
- Each stage has its own evidence, so you can read the value there instead of guessing.
- Start at the panel and walk back towards the router. The fault is between the last stage where you saw the value and the first where you didn't.
- Asking the router directly, without the collector, tells you what the router itself has to say.
- A series is one distinct set of labels under a metric name, and counting series by router and by name shows where they are.
- Restart the collector after every edit, then give Prometheus a few scrapes before you judge a fix.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Stage | One place a value passes through between the router and the panel | Follow a value from the router to the panel |
| Subscription | What the collector asks a router for: paths, modes and intervals | Follow a value from the router to the panel |
| Processor | A step in gnmic that keeps, changes or drops a value | Follow a value from the router to the panel |
| gnmic's page | The web page of metrics that Prometheus scrapes | Follow a value from the router to the panel |
| Once mode | A subscription that gives one full answer and ends | Follow a value from the router to the panel |
| Path | The elements and keys that name a value in the router's model | Three things that are easy to forget |
| Series | One metric name with one distinct set of labels | Three things that are easy to forget |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tel-troubleshooting
```

## Security lens

- **Ask the router directly, with the collector's own login, and you see what any holder of that login sees.** The NOC collector's file holds a password that reads every router's state. Keep it readable by the collector's user only, and give that user a read-only role.
- **A label explosion is a way to take monitoring down.** Prometheus's memory grows with the number of series. A value an outsider can change should never become a label: whoever can make new values can make new series.
- **A quiet failure is a monitoring gap.** An empty panel with no error raises no alarm, so a link can be unwatched for weeks. An alert on a missing series (`absent(...)`) catches it.

## Further consideration

1. Ticket 1 can be fixed in two places in `noc.yaml`. Which other one is there, and what does each cost?
2. For Ticket 2, what single Prometheus alert would have caught the empty panel the first day?
3. After Ticket 3, Prometheus still has the old series on disk. What do they cost now, and when do they go?

## Reference

- [gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/): its settings (Concepts, Ticket 1).
- [gnmic](https://gnmic.openconfig.net/): the `get` and `subscribe` commands, `--mode once`, `--format event` (Ticket 2).
- [SR Linux 25.7: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): paths and models (Ticket 2, Implementation notes).
- [RFC 7951](https://www.rfc-editor.org/rfc/rfc7951.html): JSON encoding of YANG data, `json_ietf` (Implementation notes).
- [gnmic event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/): one of the stages (Concepts).
- [Prometheus naming: labels](https://prometheus.io/docs/practices/naming/) and [data model](https://prometheus.io/docs/concepts/data_model/): series and cardinality (Ticket 3).
- [PromQL functions](https://prometheus.io/docs/prometheus/latest/querying/functions/): `count_over_time`, `absent` (Tickets 1 and 2).
