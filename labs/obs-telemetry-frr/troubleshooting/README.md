# Telemetry pipeline troubleshooting: the frozen counter, the rule that never fires and the series that multiply

## Introduction

**Where the story starts.** The module's reading, `tel-primer`, tells where streaming telemetry came from and what a pipeline chooses at scale. The `tel-lab` series then built one, step by step: a collector into Prometheus (`tel-lab-pipeline`), one counter read three ways (`tel-lab-compare`), and state changes turned into pages (`tel-lab-events`).

**The problem this lab practices.** A telemetry pipeline can fail quietly: what breaks is what the team sees, a panel, a count or a page, and often nothing reports the problem. Finding it means following one value from the router, through each stage of the pipeline, to the place where it is drawn or alerted on, and checking at each stage whether it is still what it should be.

**Where this lab fits.** This is the last lesson of the Observability area's telemetry module. Three tickets wait, each a report from someone on the team. The network is the series' network, and the checks from the earlier labs apply here too.

## Before you start

**This is the FRR version of `tel-troubleshooting`.** FRRouting (FRR) has no gRPC Network Management Interface (gNMI) server, so the tickets here are about a scraped pipeline: exporters, the textfile collector, Prometheus and its rules. What an FRR-only learner can't see: a **subscription** that fails or falls behind, **on-change** updates that stop arriving, and the **router's timestamps** that show how old a value is.

Here the age of a value comes from the collector's clock, the files' modification times and the scrapes. The SR Linux version, `tel-troubleshooting`, has gNMI tickets on the same network shape.

- `tel-pipeline-frr`: the exporters, the scrape jobs and `bgp-textfile`.
- `tel-events-frr`: the BGPPeerDown and BGPSessionReset rules, Alertmanager (which groups alerts and sends them on) and the pager.

There are no quiz questions here. Each ticket is a report from someone on the team; the fault is somewhere between FRR and the pager, and you find it.

## Scenario

It's the morning after a maintenance window. The team runs `tel-events-frr`'s pipeline on all three routers: frr_exporter and node_exporter with the textfile collector, `bgp-textfile` writing each Border Gateway Protocol (BGP) session's established and dropped counts every 15 seconds, Prometheus scraping every 15 seconds with the BGP rules evaluated every 5, and Alertmanager sending every alert to the pager. Three tickets are waiting.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| r1 | FRR, autonomous system (AS) 65001; node_exporter :9100, frr_exporter :9342 | 10.255.0.1 | eth1 192.168.11.1/24 → cli1, eth2 10.0.12.0/31 → r2, eth3 10.0.13.0/31 → r3 |
| r2 | FRR, AS 65002; the same | 10.255.0.2 | eth1 192.168.22.1/24 → srv1, eth2 10.0.12.1/31 → r1, eth3 10.0.23.0/31 → r3 |
| r3 | FRR, AS 65003; the same | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.23.1/31 → r2, eth3 192.168.100.1/24 → collector |
| cli1, srv1 | hosts | | eth1 192.168.11.10/24, 192.168.22.10/24 |
| collector | Prometheus 2.52 (:9090), Alertmanager 0.27 (:9093), pager (:9099), Grafana 11.0 (:3000) | | eth1 192.168.100.10/24 |

The helpers from the earlier labs are here: `prom '<query>'` and `reload-prom` on collector, `reload-am` and `pager-log` too, and `pull`, `restore` and `wait-page` on the routers.

## Concepts for this lab

**Follow the value, one hop at a time.** Every number on a dashboard took the same path: FRR's own view (vtysh) → an exporter's page (or a `.prom` file the textfile collector reads) → a scrape → Prometheus's storage → a query, a rule, a page. When a number is wrong or missing, compare it at each hop, starting where it's born. The hop where it changes is where the fault is.

**How old is it?** A value can be right and old. Prometheus marks a series stale when a scrape no longer has it, and a query stops returning it ([staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/#staleness)). But a series an exporter keeps reporting, from a file nobody updates, is never stale: it's just frozen. The textfile collector reports each file's modification time as `node_textfile_mtime_seconds` ([node_exporter](https://github.com/prometheus/node_exporter#textfile-collector)), so `time() - node_textfile_mtime_seconds` is how old each file is.

**A healthy rule can be wrong.** Prometheus reports a rule as `health: ok` when its expression evaluated without an error. An expression that returns nothing isn't an error, and a comparison on nothing returns nothing too ([querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/)). Test a rule's expression by hand, then test it again without its comparison: you should see the series it is about.

**A series is a name plus every label.** Change any label's value and you have a new series. Labels with a few values (a router, a peer) are fine; a label whose value keeps changing makes a new series each time, and the old ones stay in Prometheus's head block (the newest samples, held in memory) until they age out ([naming and labels](https://prometheus.io/docs/practices/naming/#labels)). `prometheus_tsdb_head_series` counts the series held in memory.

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

## Part 1 — Ticket 1: a graph you can't trust

> *From the on-call engineer:* "The maintenance window included a reset of r2's BGP session to r1, and I watched it happen. But the dashboard's drop counter for r2 still says 0, and no BGPSessionReset page came. The counters for r1 and r3 look fine."

**Task 1.** Find out where r2's count stops, and fix it there, so that Prometheus has r2's real count of drops on its session to r1, and follows it as it changes.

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

## Part 2 — Ticket 2: nothing arrives, and nothing reports an error

> *From the network tester:* "During the window I pulled r2–r3 for a full minute, on r3's side, to test the pager. Grafana showed the session down, `frr_bgp_peer_state` went to 0, and nothing paged. Prometheus says the BGPPeerDown rule is healthy."

**Task 2.** Find out why BGPPeerDown didn't fire, fix it, and test it the way the tester did: pull r3's eth2 (`pull eth2` on r3) until the page for r3's session to r2 arrives, then `restore eth2`.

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

## Part 3 — Ticket 3: the series that multiply

> *From the team lead:* "Prometheus's memory keeps growing, and `prometheus_tsdb_head_series` goes up every time I look, though nobody added a router or a job. It started with the maintenance window."

**Task 3.** Find what's making new series, and stop it at the source, so that each of r1's textfile counters is one series per BGP session again.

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

## Implementation notes

- **Restarting a writer.** `bgp-textfile` is a shell loop started at boot; after you edit it, stop the running loop and start it again (`pkill -f bgp-textfile`, then `nohup bgp-textfile 15 >/dev/null 2>&1 &`), or the old copy keeps running.
- **Write, then rename.** `bgp-textfile` writes to a temporary file and renames it, so node_exporter never reads half a file ([node_exporter textfile collector](https://github.com/prometheus/node_exporter#textfile-collector)).
- **On SR Linux.** Over gNMI the evidence is different: each update carries the router's own timestamp, so a value's age comes from the router rather than from a file's modification time, and SR Linux checks a subscription's path against its model when the subscription starts. `tel-troubleshooting` works its tickets there.

## Summary

- Every number on a dashboard took the same path: FRR's own view, an exporter's page or a file it reads, a scrape, Prometheus's storage, and then a query, a rule or a page.
- When a number is wrong or missing, compare it at each hop, starting where it is born. The hop where it changes is where the fault is.
- Test each hop by hand before you trust or blame anything after it.
- A series is a metric name plus every label, so count series by name and compare them side by side.
- Fix a fault at the hop where it starts, then prove the fix at the far end of the path.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hop | One place a value passes through between FRR and the pager | Concepts for this lab |
| Exporter | A program on a router that publishes its numbers as a page | Concepts for this lab |
| Scrape | One request from Prometheus for an exporter's page | Concepts for this lab |
| Alertmanager | The program that groups alerts and sends the page | Before you start |
| Series | A metric name plus every label | Concepts for this lab |
| Head block | The newest samples, which Prometheus holds in memory | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tel-troubleshooting-frr
```

## Security lens

- **The exporters answer anyone who can route to them.** Each router's node_exporter (:9100) and frr_exporter (:9342) listen on the router's loopback, 10.255.0.x, which every router advertises, and the scrapes here are plain Hypertext Transfer Protocol (HTTP) with no login. frr_exporter's page lists every BGP peer and its state ([frr_exporter](https://github.com/tynany/frr_exporter#bgp)), a map of who the site peers with. Allow only the collector to reach those ports, with a filter on each router.
- **Whoever can write to the textfile directory can write metrics.** node_exporter reads every `.prom` file in `/var/lib/node_exporter/textfile` and Prometheus stores what it reads ([node_exporter textfile collector](https://github.com/prometheus/node_exporter#textfile-collector)). Keep the directory writable only by the user that runs the writer.
- **Who may change what pages?** The alerting rules are files in `/etc/prometheus/rules/` on collector ([alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)), and Alertmanager, which decides what reaches the pager, listens on every address of collector at :9093. Keep both files editable by the monitoring team only, review every change to them, and let only the team's own hosts reach ports 9090 and 9093.

## Further consideration

1. What alert would have caught Ticket 1 before the on-call engineer did?
2. How would you test every alerting rule's expression automatically, so a broken rule is found the day it's written? (`promtool test rules` is a start.)
3. Which labels would you allow on a textfile metric, and how would you enforce it?

## Reference

- [Prometheus querying basics: staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/#staleness) (Concepts)
- [Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/) (Ticket 2)
- [Prometheus naming practices: labels](https://prometheus.io/docs/practices/naming/#labels) (Concepts, Ticket 3)
- [node_exporter textfile collector](https://github.com/prometheus/node_exporter#textfile-collector): `.prom` files, `node_textfile_mtime_seconds`, write-then-rename (Concepts, Implementation notes)
- [frr_exporter](https://github.com/tynany/frr_exporter#bgp): `frr_bgp_peer_state` (Ticket 2)
