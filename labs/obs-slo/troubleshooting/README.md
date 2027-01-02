# SLO troubleshooting: the green dashboard, the silent page and the budget that's always spent

## Introduction

**Recap.** `slo-primer` tells this module's story: a Service Level Indicator (SLI) measures what users feel, a Service Level Objective (SLO) is the target for it, and only a fast-burning error budget pages a person. The `slo-web` series built that chain step by step: probes and SLIs in `slo-web-sli`, the SLO and Sloth's rules in `slo-web-budget`, burn rates in `slo-web-burn`, and Alertmanager's tree in `slo-web-alert-design`.

**The problem: monitoring that disagrees with users.** SLO alerting is measurement and configuration like any other, and it can be wrong. Each ticket in this lab is a disagreement between what users feel and what the monitoring says, and the job is to find which link of the chain, from the probe to the page, gives the wrong answer, and to fix it there.

**Where this lab fits.** This is the last lab of the `obs-slo` module, after the four steps of the `slo-web` series, and its network is that series' network after `slo-web-alert-design`.

## Before you start

- The `slo-web` series, all four steps: the probes and Service Level Indicators (SLIs), the Service Level Objective (SLO) file and Sloth's rules, the burn rates, and Alertmanager's routes and inhibition. This lab's network is that series' network after its last step, with three things broken.
- `auto-observability-alerts`: Alertmanager's silences.
- Basic Border Gateway Protocol (BGP): a session between two routers, over which they exchange routes.

## Scenario

web1's SLO alerting has run for a week. Three tickets are open:

1. **"Site B says web1 is slow, the SLO says all is well."** Users at site B wait a long time for every page. The **web1 SLO** dashboard is green, and no page or ticket has fired.
2. **"Nobody was paged."** r2 is in a maintenance window. During it, the r3 end of path B went down as well, which wasn't planned, and nobody was paged.
3. **"The dashboard says the budget is gone."** The new **Error budget spent** stat says 100 %, but nothing has paged and the budget-left stat beside it is full.

| Node | Role |
|---|---|
| `r1`, `r2`, `r3` | FRRouting (FRR), Autonomous System (AS) 65001, 65002, 65003: path A is r1–r3, path B r2–r3; exporters on each loopback |
| `probe1`, `probe2` | blackbox_exporter at site A and at site B |
| `web1` | nginx, the service |
| `monitor` | Prometheus, Sloth's rules, Alertmanager, Grafana, `pager` and the runbooks |

Each ticket is closed when the measurement or the alert path is right again, fixed where it was wrong: don't loosen the SLO, and don't silence more or less than the maintenance needs.

## Concepts for this lab

### An SLI measures what it can see

A probe measures the path from where it stands. If it stands somewhere else than the users, the SLI can be perfect while the users suffer. The Site Reliability Engineering (SRE) workbook warns that a measurement taken at the server "will miss requests that fail to reach the backend" ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)). In this network each site's users reach web1 through their own router; only a probe at the site crosses the same links.

Three questions settle whether an SLI can be trusted:

| Question | Where to look here |
|---|---|
| Where does each probe run? | Prometheus's targets (Status → Targets): the scrape address of each `blackbox-http` and `blackbox-icmp` target |
| Does it cross the users' path? | the routes from that exporter to web1 (`ip route get 192.168.3.10` on it) |
| Do two kinds of probe from one place agree? | `prom 'avg by (job, site) (avg_over_time(probe_success[1m]))'` |

### A silence mutes every alert it matches

A silence is a set of matchers, "just like the routing tree", with a start and an end ([Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/)). While it is active, no message goes out for an alert whose labels fit all its matchers, whatever the comment says it was for. The matchers decide, so read them, not the comment. A silence can't be edited in place: `amtool silence expire` ends it, and `amtool silence add` adds the one that was meant.

### A panel shows what its query says

A Grafana panel's title is a label someone wrote; its query is what it shows. Sloth's rules give the budget left as `slo:period_error_budget_remaining:ratio`, which is `1 - slo:period_burn_rate:ratio`: 1 with nothing spent ([Sloth, Introduction](https://sloth.dev/introduction/), its generated-rules example). A panel should be checked against the recording rule it means to show, once, when it's made.

## Part 1 — Ticket 1: green while site B waits

### Where to look

1. On `monitor`: Prometheus's targets. For each `blackbox-http` (Hypertext Transfer Protocol, HTTP) and `blackbox-icmp` (Internet Control Message Protocol, ICMP) target, which exporter is scraped?
2. Compare site B's HTTP and ICMP probes: `prom 'avg by (job, site) (avg_over_time(probe_success[1m]))'`.
3. Ask probe2 itself: `curl -s 'http://172.31.2.2:9115/probe?module=http_2xx&target=http://web1/' | grep -E '^probe_(success|duration_seconds)'`.
4. Then follow site B's path hop by hop: where does the time go between probe2 and web1? (`ping` from probe2, and each router's `tc qdisc show`.)

```show
title: Site B's probes on path B
text: "Watch the HTTP probes crossing r2–r3. Which probes do you see, and how long does each one take to be answered?"
live:
  link: r2:eth1
  filter: tcp port 80
  label: probe
  color: "#e8590c"
```

**Task 1.** Make site B's SLI agree with what site B's users get, and show that the SLO now sees the slowness (its page). Then find what slows site B's path and remove it.

## Part 2 — Ticket 2: the page that never came

### Where to look

1. On `monitor`: `amtool --alertmanager.url=http://127.0.0.1:9093 silence query`. What does each silence match?
2. Which alerts would it mute? `amtool --alertmanager.url=http://127.0.0.1:9093 alert query --silenced` while something fires, or read the labels of r3's LinkDown in its rule (`/etc/prometheus/rules/network.yml`) and check each matcher against them.
3. What was the maintenance for (each silence's comment), and which alerts should it keep quiet? Compare that with the alerts it really mutes.

```show
title: "A silence, checked alert by alert"
text: "Step through checking a silence: its matchers against each alert's labels, then against what it was meant for."
simplifies: "The method only; this card doesn't show the silence's matchers, which are the ticket."
scene: {type: table, from: "slo-troubleshooting, the alerting rules on monitor (network.yml, web1-slo.yml)"}
tables:
  "alerts on web1's paths":
    columns: [alert, router, "muted by the silence?", "meant to be?"]
    rows:
      - ["LinkDown r2 eth1", r2, "?", "?"]
      - ["LinkDown r3 eth2", r3, "?", "?"]
      - ["BGPPeerDown r3", r3, "?", "?"]
      - ["Web1Availability", "—", "?", "?"]
simulate:
  - caption: "Read the silence's matchers. An alert is muted when its labels fit every one of them."
    mark: {"alerts on web1's paths": {"LinkDown r2 eth1": {"muted by the silence?": info}, "LinkDown r3 eth2": {"muted by the silence?": info}, "BGPPeerDown r3": {"muted by the silence?": info}, "Web1Availability": {"muted by the silence?": info}}}
  - caption: "Now read its comment: what was the maintenance for? Fill in the last column from that, not from the matchers."
    mark: {"alerts on web1's paths": {"LinkDown r2 eth1": {"meant to be?": warn}, "LinkDown r3 eth2": {"meant to be?": warn}, "BGPPeerDown r3": {"meant to be?": warn}, "Web1Availability": {"meant to be?": warn}}}
  - caption: "Where the two columns differ, the silence mutes what it shouldn't, or misses what it should."
    mark: {"alerts on web1's paths": {"LinkDown r2 eth1": {alert: muted}, "LinkDown r3 eth2": {alert: muted}, "BGPPeerDown r3": {alert: muted}, "Web1Availability": {alert: muted}}}
```

**Task 2.** Make an unplanned fault on web1's paths page during r2's maintenance, while r2's own alerts stay quiet until the window ends.

## Part 3 — Ticket 3: a budget that's always spent

### Where to look

1. In Grafana, the **web1 SLO** dashboard: the panel's query (Edit, or the file in `/var/lib/grafana/dashboards/`; the dashboard is provisioned from that file, and with `allowUiUpdates: false`, as here, a provisioned dashboard can't be saved from the browser, so change the file).
2. On `monitor`, run the query yourself with `prom`, and next to it `prom 'slo:period_error_budget_remaining:ratio'`.
3. Compare what each stat's query returns with what its title promises, and the two stats with each other.

```show
title: "Two stats: the title, the query, the value"
text: "Step through checking a stat: what its title promises, what its query returns, and whether the two agree."
simplifies: "The method only; this card doesn't show the panels' queries, which are the ticket."
scene: {type: table, from: "slo-troubleshooting, web1-slo.json on monitor and Sloth's meta rules"}
tables:
  "web1 SLO dashboard":
    columns: [panel, "with nothing spent, should say", query, returns]
    rows:
      - ["Error budget left", "100 %", "?", "?"]
      - ["Error budget spent", "0 %", "?", "?"]
simulate:
  - caption: "A stat's title is a label someone wrote. With nothing spent, the budget left is all of it and the budget spent is none."
    mark: {"web1 SLO dashboard": {"Error budget left": {"with nothing spent, should say": info}, "Error budget spent": {"with nothing spent, should say": info}}}
  - caption: "Read each stat's query, and the recording rule it names. Run it with prom."
    mark: {"web1 SLO dashboard": {"Error budget left": {query: warn}, "Error budget spent": {query: warn}}}
  - caption: "Compare what each returns with what its title promises. A stat whose value and title disagree has the wrong query."
    mark: {"web1 SLO dashboard": {"Error budget left": {returns: muted}, "Error budget spent": {returns: muted}}}
```

**Task 3.** Make **Error budget spent** show the budget spent in this 6-hour period.

## Summary

- An SLI counts only what its probes can see, so where a probe stands matters.
- Three questions settle whether an SLI can be trusted: where each probe runs, whether it crosses the users' path, and whether two kinds of probe from one place agree.
- A silence is a set of matchers with a start and an end. While it is active, an alert whose labels fit all its matchers sends no message.
- A Grafana panel's title is a label someone wrote; its query is what it shows.
- A panel should be checked against the recording rule it means to show.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SLI | A measure of what users get, taken from wherever its probes stand | An SLI measures what it can see |
| Probe | A measurement of the path from the place where the probe stands | An SLI measures what it can see |
| Silence | A set of matchers with a start and an end, which stops messages for the alerts that fit | A silence mutes every alert it matches |
| Matcher | A condition on an alert's labels; a silence applies when all of its matchers fit | A silence mutes every alert it matches |
| Panel query | What a Grafana panel shows, whatever its title says | A panel shows what its query says |
| Recording rule | A rule's named series, such as Sloth's budget left, that a panel's query can be checked against | A panel shows what its query says |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check slo-troubleshooting
```

## Security lens

- **The scrape configuration is part of the SLO.** Whoever can edit it decides what an SLI measures, and from where, so they can make an outage invisible to the SLO without touching an alert rule. Keep Prometheus's configuration under review like the rules, and alert when the targets Prometheus scrapes differ from the inventory.
- **Silences are access control for pages.** A silence, set by mistake or on purpose, can keep the on-call engineer from hearing about a real fault. Require an author, a comment and an end time on each one, and review active silences at each shift change.
- **Dashboards persuade.** A panel that says the budget is gone can push a team to freeze changes or skip a fix. Dashboards that people decide on belong in version control with review, as here: provisioned from a file.

## Further consideration

1. In Ticket 1 the SLO was green while site B's users waited. What alert would tell you that an SLI has stopped measuring what a site's users get, before a user calls?
2. In Ticket 2, should a maintenance window silence r2's alerts, or should the alerts be routed to a different receiver during it? What does each lose?

## Reference

- [Google SRE workbook, Implementing SLOs](https://sre.google/workbook/implementing-slos/): where an SLI can be measured, and what each place misses (Concepts).
- [Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): silences and their matchers (Part 2).
- [Alertmanager](https://github.com/prometheus/alertmanager): `amtool silence query`, `expire` and `add` (Part 2).
- [Sloth, Introduction](https://sloth.dev/introduction/): the recording rules Sloth generates (Part 3).
- [Grafana, Provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/): dashboards loaded from the local filesystem, `allowUiUpdates` (Part 3).
