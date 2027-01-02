# Probes from two sites, and the SLIs they give

## Introduction

**Recap.** `slo-primer` tells this module's story: a Service Level Indicator (SLI) measures what users feel, a Service Level Objective (SLO) is the target for it, and alerts follow the error budget between the target and perfect, the way Google's Site Reliability Engineering (SRE) books describe it. Every later step needs the measurement first, and this lab makes it.

**The problem: measuring from outside.** The SRE book names two kinds of monitoring. White-box monitoring reads a system's internals: its logs, its counters, its statistics pages. Black-box monitoring tests the externally visible behavior the way a user would see it. The book calls black-box monitoring symptom-oriented: it shows problems that are happening now, not ones that might happen ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)). A measurement at the server misses requests that fail to reach it ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)), so a measurement that stands where the users are is the one that feels a broken path.

**Where it came from.** Prometheus does black-box monitoring with an exporter of its own, `blackbox_exporter`, kept in the Prometheus project's GitHub organization ([blackbox_exporter](https://github.com/prometheus/blackbox_exporter)). Prometheus's guide explains why such an exporter probes from a point of its own rather than from the server, and Concepts for this lab gives that reason ([Prometheus: the multi-target exporter pattern](https://prometheus.io/docs/guides/multi-target-exporter/)).

**Where it's used today.** Hosted services sell the same idea. Grafana Cloud's Synthetic Monitoring runs checks from probe locations around the world, and each run of a check stands for a single user at one location ([Grafana: Synthetic Monitoring](https://grafana.com/docs/grafana-cloud/testing/synthetic-monitoring/)). Grafana Alloy embeds `blackbox_exporter` as one of its components ([Grafana Alloy: prometheus.exporter.blackbox](https://grafana.com/docs/alloy/latest/reference/components/prometheus/prometheus.exporter.blackbox/)).

**Where this lab fits.** This is the module's first hands-on lab and the first of four steps in the `slo-web` series. The two SLIs you write here are the ones every later step uses: `slo-web-budget` sets an SLO on them with Sloth, `slo-web-burn` breaks a path to watch them fall, and `slo-web-alert-design` routes the alerts they raise.

## Before you start

- `slo-primer`: Service Level Indicators (SLIs), Service Level Objectives (SLOs), good events over valid events.
- `auto-observability-promql`: `avg_over_time`, `avg by`, and recording rules.
- Basic Border Gateway Protocol (BGP): a session between two routers, over which they exchange routes. You don't configure or read BGP in this lab.

## Scenario

`web1` is a small web server, and its users sit in two sites. Site A reaches it through `r1`, site B through `r2`; both meet at `r3`, the router in front of `web1`. Each site has a probe host, `probe1` and `probe2`, running `blackbox_exporter`, and `monitor` runs Prometheus, Alertmanager, Grafana and pager, a stand-in for a paging service that keeps every message Alertmanager sends it. The probes are running, but Prometheus doesn't ask them anything yet.

In this lab you have Prometheus probe `web1` from both sites, write the two SLIs every later lab uses, and see what they show when one site's path gets slow.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `r1` | FRRouting (FRR), Autonomous System (AS) 65001, site A's router | 10.255.0.1 | eth1 10.0.13.0/31 → r3 (path A), eth2 192.168.1.1/24 → probe1 |
| `r2` | FRR, AS 65002, site B's router | 10.255.0.2 | eth1 10.0.23.0/31 → r3 (path B), eth2 192.168.2.1/24 → probe2 |
| `r3` | FRR, AS 65003, in front of web1 | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.23.1/31 → r2, eth3 192.168.3.1/24 → web1, eth4 192.168.30.1/24 → monitor |
| `probe1` | blackbox_exporter, site A | | eth1 192.168.1.10/24 → r1, eth2 172.31.1.2/30 → monitor |
| `probe2` | blackbox_exporter, site B | | eth1 192.168.2.10/24 → r2, eth2 172.31.2.2/30 → monitor |
| `web1` | Debian, nginx on port 80: the service | | eth1 192.168.3.10/24 → r3 |
| `monitor` | Prometheus, Alertmanager, Grafana, Sloth, `pager` | | eth1 172.31.1.1/30 → probe1, eth2 172.31.2.1/30 → probe2, eth3 192.168.30.10/24 → r3 |

The routers speak external BGP to `r3`, with 3-second keepalives. Each router runs `node_exporter` and `frr_exporter` on its loopback, which `monitor` scrapes across the monitoring local area network (LAN) through `r3`. `monitor` reaches the two probes over their own out-of-band links, so a fault on path A or path B never stops Prometheus from reading the probe that measures it.

## Concepts for this lab

**An active probe is a fake user.** `web1` has no real users here, so something has to act like one. A **probe** sends a request on a schedule and records whether the answer was good. `blackbox_exporter` does this for Prometheus: it knows how to probe over the Hypertext Transfer Protocol (HTTP), Transmission Control Protocol (TCP), Domain Name System (DNS) and the Internet Control Message Protocol (ICMP), among others ([blackbox_exporter configuration](https://github.com/prometheus/blackbox_exporter/blob/master/CONFIGURATION.md)). It probes only when asked, and the asking is a scrape.

**The multi-target exporter pattern.** Prometheus scrapes `http://<exporter>/probe?target=<what to probe>&module=<how>`. The exporter runs the probe there and then, and answers with metrics about it. So one scrape is one probe, and the scrape interval is the probe interval. The blackbox README calls this the multi-target exporter pattern ([blackbox_exporter](https://github.com/prometheus/blackbox_exporter)).

Prometheus's guide to it gives the two reasons the design exists: some targets can't run an exporter of their own, such as network gear, and sometimes the distance is the point, the latency and reachability of a site measured from a particular place outside it ([Prometheus: the multi-target exporter pattern](https://prometheus.io/docs/guides/multi-target-exporter/)). This lab is the second case: the exporter's position is what the probe measures.

Three relabeling rules, which rewrite a target's labels before Prometheus scrapes it, make the pattern work:

1. The address in the target list becomes the `target` Uniform Resource Locator (URL) parameter.
2. That parameter becomes the `instance` label.
3. The exporter's own address replaces the first one as the address actually scraped.

**What a probe reports.** The two metrics this module uses:

| Metric | Value |
|---|---|
| `probe_success` | 1 if the probe worked (for `http_2xx`: a 2xx status within the module's timeout), else 0 |
| `probe_duration_seconds` | how long the whole probe took, from the exporter's point of view |

**Where the probe stands decides what it sees.** A probe measures the path from where it runs. `probe1` sees site A's path and `web1`; `probe2` sees site B's. A probe on `monitor` itself would see neither user path.

Google's Site Reliability Engineering (SRE) workbook describes probers for exactly this, measuring what a client gets ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)). Two limits to keep in mind: a probe sees only what it asks for (one page, here), and a probe's traffic is a tiny share of a real service's, so a real SLI usually also counts real requests at the server or the load balancer.

**An SLI is a ratio.** The workbook recommends one form for every SLI: good events divided by total events, so 0 % means all broken and 100 % all fine ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)). Here an event is one probe:

- **availability**: probes that succeeded ÷ all probes;
- **latency**: probes that succeeded in under 100 ms ÷ all probes.

The 100 ms line is this lab's choice. Measured on this lab with nothing wrong (two captures, dispatch-logs/20261224-180958-build-obs-area and 20261224-233935-build-obs-area), an HTTP probe of `web1` took 1.0 to 2.3 ms on average over a minute, and the slowest probe of a minute 1.7 to 18.7 ms. So 100 ms is far above normal and still well under the 800 ms timeout.

## Part 1 — Probing web1 from where the users are

`probe1` and `probe2` already run `blackbox_exporter` with two modules, in `/etc/blackbox/blackbox.yml`:

```yaml
modules:
  http_2xx:                 # an HTTP GET of web1's page; success is a 2xx answer within the timeout
    prober: http
    timeout: 800ms
    http:
      preferred_ip_protocol: ip4
      valid_status_codes: []     # empty: any 2xx
  icmp:                     # one ICMP echo request; success is the reply within the timeout
    prober: icmp
    timeout: 800ms
    icmp:
      preferred_ip_protocol: ip4
```

The `http` prober asks over IPv6 first unless `preferred_ip_protocol` says otherwise; this lab has no IPv6 addresses, so both modules say `ip4`. Prometheus on `monitor` scrapes once a second, with a 1-second scrape timeout. The exporter takes its timeout from the scrape's timeout, slightly reduced, or from the module's `timeout` if that is shorter ([blackbox_exporter v0.25.0 README](https://github.com/prometheus/blackbox_exporter/blob/v0.25.0/README.md); `getTimeout` in [prober/handler.go](https://github.com/prometheus/blackbox_exporter/blob/v0.25.0/prober/handler.go)). So each probe has at most 800 ms.

You can ask a probe by hand, as Prometheus will. On `monitor`:

```bash on:monitor
curl -s 'http://172.31.2.2:9115/probe?target=http://web1/&module=http_2xx' | grep -E '^probe_(success|duration_seconds|http_status_code) '
```

**Task 1.** On `monitor`, add the scrape jobs for both modules and both sites, then reload Prometheus. Prometheus reads every file in `/etc/prometheus/scrape.d/` (its `scrape_config_files` setting). The last command in the block is the lab's own: it makes Prometheus read its configuration again, and says if something in it is wrong.

```bash on:monitor
cat > /etc/prometheus/scrape.d/blackbox.yml <<'YML'
scrape_configs:
  - job_name: blackbox-http
    metrics_path: /probe
    params: {module: [http_2xx]}
    static_configs:
      - {targets: ["http://web1/"], labels: {site: a, __exporter: "172.31.1.2:9115"}}
      - {targets: ["http://web1/"], labels: {site: b, __exporter: "172.31.2.2:9115"}}
    relabel_configs:
      - {source_labels: [__address__], target_label: __param_target}
      - {source_labels: [__param_target], target_label: instance}
      - {source_labels: [__exporter], target_label: __address__}
  - job_name: blackbox-icmp
    metrics_path: /probe
    params: {module: [icmp]}
    static_configs:
      - {targets: ["web1"], labels: {site: a, __exporter: "172.31.1.2:9115"}}
      - {targets: ["web1"], labels: {site: b, __exporter: "172.31.2.2:9115"}}
    relabel_configs:
      - {source_labels: [__address__], target_label: __param_target}
      - {source_labels: [__param_target], target_label: instance}
      - {source_labels: [__exporter], target_label: __address__}
YML
prom-reload
```

| Line | Meaning |
|---|---|
| `metrics_path: /probe`, `params: {module: [http_2xx]}` | scrape the exporter's `/probe` page with `module=http_2xx` |
| `targets: ["http://web1/"]` | what to probe; it starts out as the target's address |
| `labels: {site: a, __exporter: ...}` | a `site` label on every series, and the exporter to ask, in a label whose name starts with `__`, so it is dropped once relabeling is done ([Prometheus, relabel_config](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#relabel_config)) |
| the three `relabel_configs` | target → `target` parameter → `instance` label; the exporter becomes the address scraped |

```show
title: Site B's probes on path B
text: "After Task 1: once a second, probe2 opens a TCP connection to web1 and asks for its page. Each dot is one packet of it on r2–r3."
live:
  link: r2:eth1
  filter: tcp port 80
  label: HTTP probe
  color: "#1c7ed6"
simulate:
  - caption: "Every second, Prometheus on monitor scrapes probe2's blackbox_exporter over its own out-of-band link, asking for module http_2xx and the target http://web1/."
    send: [{path: [monitor, probe2], label: "GET /probe?module=http_2xx", color: "#868e96"}]
  - caption: "The exporter runs the probe the scrape asked for: a TCP connection and an HTTP GET to web1, across site B's router and path B."
    send: [{path: [probe2, r2, r3, web1], label: HTTP probe, color: "#1c7ed6"}]
  - caption: "web1 answers. A 2xx within the 800 ms timeout counts as success."
    send: [{path: [web1, r3, r2, probe2], label: 200 OK, color: "#2b8a3e"}]
  - caption: "The exporter answers the scrape with the result, probe_success 1 and the duration, and Prometheus stores it with site b."
    send: [{path: [probe2, monitor], label: probe_success 1, color: "#2b8a3e"}]
```

Run the test **monitor: what Prometheus scrapes**: four new targets, each `up`. Then **monitor: the probes now, per site**: four `probe_success` series at 1, and their durations.

**What happened.** Every second, Prometheus sent four scrapes: two to `probe1` over its out-of-band link, two to `probe2` over its own. Each exporter ran the probe the scrape asked for, across its site's router and path to `web1`, and answered with the result. The probe traffic is what you see on `r2–r3`; the scrapes never cross it.

```quiz
question: "You move site B's blackbox_exporter onto monitor itself, and keep the job as it is otherwise. What does site B's probe_success measure now?"
choices:
  - text: "monitor's own path to web1, through r3 only: path B is never crossed, so a fault there goes unseen"
    correct: true
    why: "A probe measures the path from where it runs. monitor reaches web1 across the monitoring LAN and r3; none of site B's links are on that path."
  - text: "The same as before: the site label says b"
    why: "The label is just a name Prometheus adds. It doesn't move the probe."
  - text: "Nothing: Prometheus can't scrape an exporter on its own host"
    why: "It can; 127.0.0.1:9115 is as good an address as any. That is what makes the mistake easy."
```

## Part 2 — SLIs: good probes over valid probes

**Why record them.** You could type the SLI query every time. A **recording rule** evaluates it on a schedule (here once a second) and stores the result as a new series, so dashboards, alerts and the next labs read one cheap series. The name follows Prometheus's `level:metric:operations` convention: `sli:availability:ratio_rate1m` is an SLI, of availability, as a ratio over 1 minute.

**How.** `avg_over_time(probe_success[1m])` is the share of the last minute's probes that succeeded, because each sample is 1 or 0. `avg by (site)` keeps one series per site. For latency, `probe_duration_seconds < bool 0.1` turns each duration into 1 (under 100 ms) or 0; the `bool` modifier makes a comparison return 0 or 1 instead of filtering ([Prometheus operators](https://prometheus.io/docs/prometheus/latest/querying/operators/)). Multiplying by `probe_success` makes a failed probe count as slow, too. Averaging that over a minute needs a **subquery**, `( … )[1m:1s]`, which evaluates the inner expression once a second over the last minute ([Prometheus querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/)).

**Task 2.** On `monitor`, record both SLIs per site:

```bash on:monitor
cat > /etc/prometheus/rules/sli.yml <<'YML'
groups:
  - name: web1-sli
    rules:
      - record: sli:availability:ratio_rate1m
        expr: avg by (site) (avg_over_time(probe_success{job="blackbox-http"}[1m]))
      - record: sli:latency:ratio_rate1m
        expr: avg by (site) (avg_over_time((probe_success{job="blackbox-http"} * (probe_duration_seconds{job="blackbox-http"} < bool 0.1))[1m:1s]))
YML
promtool check rules /etc/prometheus/rules/sli.yml && prom-reload
```

```show
title: Four probes a second become two SLIs per site
text: "Step through what one second of probing becomes, from the raw samples to the recorded SLIs."
simplifies: "Values from one capture with nothing wrong, rounded; the durations are one minute's average (1.01 and 0.99 ms)."
scene:
  type: table
  from: "capture slo-web 2026-12-25, dispatch-logs/20261224-233935-build-obs-area"
tables:
  "monitor: series":
    columns: [series, "site a", "site b"]
    rows:
      - ["probe_success (http)", "1", "1"]
      - ["probe_duration_seconds (http)", "0.001", "0.001"]
      - ["sli:availability:ratio_rate1m", "1", "1"]
      - ["sli:latency:ratio_rate1m", "1", "1"]
simulate:
  - caption: "Each scrape stores one sample per site: did the probe succeed, and how long did it take. These are the events."
    mark: {"monitor: series": {"probe_success (http)": info, "probe_duration_seconds (http)": info}}
  - caption: "The availability SLI is the average of the last minute's probe_success: the share of good probes. With nothing wrong, every probe is good."
    mark: {"monitor: series": {"sli:availability:ratio_rate1m": ok}}
  - caption: "The latency SLI counts a probe as good only if it succeeded in under 100 ms. In this minute no probe at either site took that long (the slowest took 2.8 ms), so both latency SLIs are 60 ÷ 60, 1."
    mark: {"monitor: series": {"sli:latency:ratio_rate1m": ok}}
```

Read them with `prom 'sli:availability:ratio_rate1m'` and `prom 'sli:latency:ratio_rate1m'` (the lab's own command, which asks Prometheus for a query's value now): one line per site, each at or near 1.

**What happened.** Prometheus now evaluates the group every second and stores two new series per site. Both SLIs have the same valid events, every HTTP probe, and differ only in what counts as good. That is the shape the workbook asks for: one ratio, 0 to 1, whose meaning is the same whatever the query behind it.

```quiz
question: "Why does the latency SLI multiply by probe_success instead of looking at probe_duration_seconds alone?"
choices:
  - text: "A probe that failed quickly (a refused connection, a 500) would otherwise count as fast and good"
    correct: true
    why: "Failing fast is still failing. Multiplying by probe_success makes a probe good for latency only if it also succeeded."
  - text: "probe_duration_seconds is missing when a probe fails"
    why: "The exporter reports the duration for failed probes too: that's how you see a probe that hit its timeout."
  - text: "To turn seconds into a ratio"
    why: "The comparison with bool already gives 0 or 1. The multiplication is about which probes may count as good."
```

## Part 3 — One path slows down

**Why per site.** An SLI averaged over every user hides where the pain is. If site B's users all wait and site A's don't, the service-wide average looks half fine, and site B is still having a bad day. Keeping the `site` label lets you see that.

**How the lever works.** Linux's netem queueing discipline adds delay or loss to the packets an interface sends ([tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html)). On `r2`'s `eth1` it slows only what site B sends towards `web1`. An HTTP probe needs two round trips (the TCP handshake, then the request and its answer), each crossing the delay once on the way out, so 60 ms of delay should add about 120 ms to every site B probe: over the 100 ms line, under the 800 ms timeout.

> **Predict:** with 60 ms on path B, what do site B's two SLIs do, and site A's?

**Task 3.** Slow path B down for a minute, then put it back. On `r2`:

```bash on:r2
tc qdisc replace dev eth1 root netem delay 60ms
```

Watch for a minute on `monitor` with `prom 'sli:latency:ratio_rate1m'` and `prom 'probe_duration_seconds{job="blackbox-http"}'`, then on `r2`:

```bash on:r2
tc qdisc del dev eth1 root
```

The **Runs** tab does the same as an experiment: the **Delay on path B** lever sets the delay, each run adds it 5 s in and takes it off at 70 s, and the chart draws both sites' latency SLI. Pin a run at 60 ms and compare one at 30 ms or 300 ms.

```show
title: Path B with 60 ms more
text: "During Task 3: the same probes as in Part 1, each packet r2 sends towards web1 held back 60 ms. Compare with path A."
live:
  link: r2:eth1
  filter: tcp port 80
  label: slow probe
  color: "#e8590c"
```

**What happened.** Measured on this lab (capture slo-web, 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c), a 60 ms delay made site B's probes take 121 ms on average, and 80 seconds after the delay went on site B's latency SLI was 0, while its availability stayed at 1: every probe still got its page, just too late to count as good.

Site A's SLIs never moved: its latency SLI was 1 at its lowest over those two minutes. Two sites, one service, two different stories, and only the `site` label tells them apart.

```show
title: "What happened: 60 ms on path B, site by site"
text: "Step through one site B probe with the delay on, then the two sites' SLIs 80 seconds after it went on."
tables:
  "SLIs by site":
    columns: [site, latency SLI, availability SLI]
    rows:
      - [a, "1", "1"]
      - [b, "1", "1"]
simulate:
  - caption: "Task 3 adds 60 ms of delay to every packet r2 sends out of eth1, towards web1. Nothing else changes."
    ports: {r2:eth1: {text: +60 ms, tone: warn}}
  - caption: "probe2's HTTP probe. The SYN waits 60 ms at r2 on its way out; web1's SYN-ACK comes straight back."
    send: [{path: [probe2, r2, r3, web1], label: SYN +60 ms, color: "#e8590c"}, {path: [web1, r3, r2, probe2], label: SYN-ACK, color: "#1c7ed6", at: 2.2}]
  - caption: "The request waits another 60 ms, and web1 answers it. The probe succeeds in 121 ms on average: over the 100 ms line, under the 800 ms timeout."
    send: [{path: [probe2, r2, r3, web1], label: GET +60 ms, color: "#e8590c"}, {path: [web1, r3, r2, probe2], label: 200 OK, color: "#1c7ed6", at: 2.2}]
  - caption: "probe1's probes go through r1 and r3, never through r2's eth1, so they stay as fast as before."
    send: [{path: [probe1, r1, r3, web1], label: probe, color: "#2b8a3e"}, {path: [web1, r3, r1, probe1], label: 200 OK, color: "#2b8a3e", at: 2.2}]
  - caption: "80 seconds after the delay went on: site B's latency SLI is 0 and its availability stays at 1. Site A's latency SLI was 1 at its lowest."
    tables: {"SLIs by site": {set: [[b, "0", "1"]]}}
```

In the same capture, at the end of the series, 350 ms of delay made site B's probes take 707 ms on average, and all of them succeeded; at 400 ms they took 802 ms, the timeout, and all but one in 39 failed (an availability of 0.026 over 40 seconds), so the availability SLI fell too.

```quiz
question: "Site B's latency SLI is 0 and its availability SLI is 1. What do site B's users see?"
choices:
  - text: "Every page loads, but slowly: over 100 ms each time"
    correct: true
    why: "Availability 1 means every probe got a 2xx in time; latency 0 means none of them was under 100 ms."
  - text: "Some pages fail to load"
    why: "Then the availability SLI would be below 1."
  - text: "Nothing: an SLI of 0 means no data"
    why: "No data would be no series at all. 0 is a measurement: no good events in the window."
```

## Implementation notes

- `blackbox_exporter`'s `http` module records the time of each phase in `probe_http_duration_seconds{phase=...}` (resolve, connect, tls, processing, transfer: [prober/http.go, v0.25.0](https://github.com/prometheus/blackbox_exporter/blob/v0.25.0/prober/http.go)), which tells a slow connection from a slow server.
- The probes here are one request a second per site. A real service gets far more events, so its SLI comes from request counters at the server or load balancer, and probes cover the paths and hours real traffic doesn't.
- The latency SLI uses a 1-second subquery because `probe_duration_seconds` is a gauge. A service that exports a latency histogram would use its buckets instead: the share of requests in the `le="0.1"` bucket over the total.

## Security lens

- **What an attacker could do:** anyone who reaches a probe's port 9115 can make it probe any address it can reach, from inside the site. It is a request-forwarding service.
- **How you'd notice:** `blackbox_exporter`'s own log, or a capture on the probe's out-of-band link that shows `/probe` requests from anything but `monitor` (`tcpdump -ni eth2 port 9115` on `probe2`).
- **How you'd stop it:** listen only on the out-of-band address, as here, filter port 9115 to `monitor`'s address, and keep the modules to what the probes need.
- **A false "all is well":** whoever can change the scrape jobs can make an SLI measure the wrong place (Part 1's quiz). Keep the monitoring configuration in version control and review it like code.

## Summary

- You had Prometheus probe web1 from both sites once a second, recorded an availability and a latency SLI per site, and watched one site's latency SLI fall to 0 while the other stayed at 1.
- With the multi-target exporter pattern, one scrape is one probe, so the scrape interval is the probe interval.
- A probe measures the path from where it runs. A probe on the monitoring host would see neither site's path.
- Availability and latency have the same valid events, every HTTP probe, and differ only in what counts as good.
- A failed probe never counts as good for latency, however quickly it failed.
- A recording rule stores the SLI as a series of its own, so dashboards, alerts and later rules read one cheap series.
- Keep the site label on an SLI: an average over all users hides one site's bad day.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Probe | A request sent on a schedule, with a record of whether the answer was good | Concepts for this lab |
| Multi-target exporter pattern | Prometheus asks an exporter to probe a target named in the scrape's parameters | Concepts for this lab |
| Relabeling | Rewriting a target's labels before the scrape | Concepts for this lab |
| Availability SLI | Probes that succeeded over all probes | Concepts for this lab |
| Latency SLI | Probes that succeeded in under 100 ms over all probes | Concepts for this lab |
| Module | A named way to probe, set in the exporter's configuration: here one for HTTP and one for ICMP | Part 1 — Probing web1 from where the users are |
| Recording rule | A query evaluated on a schedule, whose result is stored as a new series | Part 2 — SLIs: good probes over valid probes |
| Subquery | A query evaluated at a set step over a past window, so its results can be averaged | Part 2 — SLIs: good probes over valid probes |
| netem | The Linux queueing discipline that adds delay or loss to the packets an interface sends | Part 3 — One path slows down |

## Verify

```console
labctl check slo-web-sli
```

## Further consideration

1. Site A and site B each have one probe. What would you gain from two probes per site, and what would you have to change in the SLI query?
2. The latency line is 100 ms for every user. Would you set it the same for a page and for a file download, and how would you split them?

## Reference

- [blackbox_exporter](https://github.com/prometheus/blackbox_exporter): the multi-target exporter pattern, its relabeling, `probe_success` (Parts 1 and 2).
- [blackbox_exporter v0.25.0 README](https://github.com/prometheus/blackbox_exporter/blob/v0.25.0/README.md) and [prober/handler.go](https://github.com/prometheus/blackbox_exporter/blob/v0.25.0/prober/handler.go): the probe timeout from the scrape timeout, limited by the module's `timeout` (Part 1).
- [blackbox_exporter prober/http.go, v0.25.0](https://github.com/prometheus/blackbox_exporter/blob/v0.25.0/prober/http.go): the `phase` values of `probe_http_duration_seconds` (Implementation notes).
- [Prometheus, relabel_config](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#relabel_config): labels starting with `__` are removed after target relabeling (Part 1).
- [blackbox_exporter configuration](https://github.com/prometheus/blackbox_exporter/blob/master/CONFIGURATION.md): modules, `prober`, `timeout`, `valid_status_codes`, `preferred_ip_protocol` (Part 1).
- [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `scrape_config_files`, `scrape_timeout`, `relabel_configs`, reload with `/-/reload` (Part 1).
- [Prometheus recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/) and [rule naming](https://prometheus.io/docs/practices/rules/): recording rules and the `level:metric:operations` names (Part 2).
- [Prometheus operators](https://prometheus.io/docs/prometheus/latest/querying/operators/) and [querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/): `bool` and subqueries (Part 2).
- [Google SRE workbook, Implementing SLOs](https://sre.google/workbook/implementing-slos/): SLIs as good events over total events, probers (Concepts); a measurement at the server misses requests that never reach it (Introduction).
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `delay` and `loss` (Part 3).
- [Prometheus: the multi-target exporter pattern](https://prometheus.io/docs/guides/multi-target-exporter/): why the pattern exists (Concepts).
- [Google SRE book, Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/): white-box and black-box monitoring, black-box as symptom-oriented (Introduction).
- [Grafana: Synthetic Monitoring](https://grafana.com/docs/grafana-cloud/testing/synthetic-monitoring/): checks from probe locations around the world, each run one simulated user (Introduction).
- [Grafana Alloy: prometheus.exporter.blackbox](https://grafana.com/docs/alloy/latest/reference/components/prometheus/prometheus.exporter.blackbox/): the component that embeds blackbox_exporter (Introduction).
