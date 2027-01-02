# An SLO as a file: Sloth's rules and the error budget

## Introduction

**Recap.** `slo-primer` tells this module's story: a Service Level Indicator (SLI) measures what users feel, a Service Level Objective (SLO) is the target for it over a period, and the gap between the target and perfect is the error budget, as Google's Site Reliability Engineering (SRE) books describe them. `slo-web-sli` gave `web1` its SLIs. This lab writes down how good they have to be.

**The problem: an SLO is a lot of rules.** An SLO on its own is one number. Alerting on it, the way `slo-reading-burn-rate` explains, takes an error ratio over each alert window, the budget and its burn rate, and four alert conditions, all for one SLO. Sloth, a Prometheus SLO generator whose home page says it is based on Google's SRE book, writes them from a short SLO file ([Sloth](https://sloth.dev/)).

Its documentation gives the reason for generating rules at all: written by hand, SLO rules are hard, error-prone and pure toil, while generated ones are known to work, follow one naming convention, and pick up a fix for every SLO at once ([Sloth: frequently asked questions](https://sloth.dev/faq/)). The effect is that you load rules you didn't write, which is why Part 2 reads every one.

**Where this lab fits.** This is the second of four steps in the `slo-web` series. It starts from the SLIs of `slo-web-sli`, and the rules it loads are the ones `slo-web-burn` puts to the test with real faults.

## Before you start

- `slo-web-sli`: the probes from two sites, `probe_success`, and the Service Level Indicators (SLIs) built on it.
- `slo-reading-burn-rate`: burn rate for a Service Level Objective (SLO), the Site Reliability Engineering (SRE) workbook's multiwindow, multi-burn-rate table, and how Sloth turns an SLO file into rules.
- Grafana in outline: a dashboard is a set of panels, and each panel shows the result of a query. The dashboard file is given to you.

## Scenario

Prometheus now probes `web1` from both sites once a second, and you have SLIs for each site. Nobody has said yet how good `web1` has to be. In this lab you write that down as a Service Level Objective (SLO) file, have Sloth generate the recording and alerting rules from it, load and read every rule, and put the error budget on a dashboard. Then a short outage of path B spends some of it.

| Node | Role | Interfaces |
|---|---|---|
| `r1`, `r2`, `r3` | FRRouting (FRR), Autonomous System (AS) 65001, 65002, 65003: path A is r1–r3, path B r2–r3 | as in `slo-web-sli` |
| `probe1`, `probe2` | blackbox_exporter at site A and site B | eth1 192.168.1.10, 192.168.2.10; eth2 out of band to monitor |
| `web1` | nginx, the service | eth1 192.168.3.10/24 |
| `monitor` | Prometheus, Alertmanager, Grafana, Sloth v0.16.0, `pager` | eth1, eth2 out of band; eth3 192.168.30.10/24 |

## Concepts for this lab

**Sloth generates rules; Prometheus runs them.** Sloth reads an SLO file and writes a Prometheus rule file. It runs nothing itself ([Sloth: architecture](https://sloth.dev/introduction/architecture/)).

For each SLO it writes three groups:

- the **SLI** recording rules: the error ratio over each alert window;
- the **metadata** recording rules, for dashboards: objective, budget, burn rate, budget left;
- the **alerts**, a page and a ticket, each built the multiwindow, multi-burn-rate way of the SRE workbook's option 6 ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)).

**The lab's windows: the workbook's divided by 120.** A real SLO period is 28 or 30 days, and the workbook's fastest page looks at the last hour. A lab can't wait that long. So this lab uses an SLO period of **6 hours instead of 30 days, and every window is divided by the same 120**.

Sloth allows this: its default windows come from a catalog it loads at start, and an `AlertWindows` file adds a period of your own, with each window and the share of the budget it stands for ([Sloth: SLO period windows](https://sloth.dev/usage/slo-period-windows/)). The lab's file is `/etc/sloth/windows/lab-6h.yml`:

| Alert | Workbook, 30 days: long / short window | This lab, 6 hours: long / short | Burn rate | Budget spent when it fires |
|---|---|---|---|---|
| page | 1 hour / 5 minutes | 30 s / 2.5 s | 14.4 | 2 % |
| page | 6 hours / 30 minutes | 3 min / 15 s | 6 | 5 % |
| ticket | 1 day / 2 hours | 12 min / 1 min | 3 | 10 % |
| ticket | 3 days / 6 hours | 36 min / 3 min | 1 | 10 % |

The two page rows are called the **fast page** (14.4) and the **slow page** (6) from here on, and the two ticket rows the **fast ticket** (3) and the **slow ticket** (1).

The workbook's windows are its Table 5-8 and the 1-day ticket rule from its example rules ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). Because the windows and the period shrink together, the burn rates and budget shares stay the workbook's own. What changes is time: **every time you measure in this module is 120 times shorter than it would be with real windows**. A page that fires 9 seconds into a fault here would fire after 18 minutes with a 30-day SLO.

Prometheus writes 2.5 seconds as `2s500ms`, so the fastest rule is called `slo:sli_error:ratio_rate2s500ms`.

**Why 99 % and not 99.9 %.** At 99.9 %, the budget is one failed probe in 1,000. With two probes a second, the 30-second window holds 60 probes, so one failed probe is an error ratio of 1.7 %, over the fast page's 1.44 %: a single lost packet would page. That is the workbook's low-traffic problem (`slo-reading-burn-rate`). This lab's SLO is 99 %, so the fast page needs nine failures in 30 seconds.

## Part 1 — Writing the SLO

**Task 1.** On `monitor`, write `web1`'s SLO and generate its rules into Prometheus's rule folder:

```bash on:monitor
cat > /etc/sloth/web1.yml <<'YML'
version: "prometheus/v1"
service: "web1"
labels:
  owner: "noc"
slos:
  - name: "availability"
    objective: 99
    description: "Share of HTTP probes of web1, from both sites, that get a 2xx answer within 800 ms."
    sli:
      raw:
        error_ratio_query: 1 - avg(avg_over_time(probe_success{job="blackbox-http"}[{{.window}}]))
    alerting:
      name: Web1Availability
      annotations:
        summary: "web1's probes are failing faster than the SLO allows"
      page_alert:
        labels:
          severity: page
      ticket_alert:
        labels:
          severity: ticket
YML
sloth generate --no-color --default-slo-period=6h --slo-period-windows-path=/etc/sloth/windows \
  -i /etc/sloth/web1.yml -o /etc/prometheus/rules/web1-slo.yml
```

| Field | Meaning |
|---|---|
| `service`, `slos[].name` | names that end up in every rule's labels: `sloth_service="web1"`, `sloth_slo="availability"` |
| `objective: 99` | the SLO: 99 % of probes good, a budget of 1 % |
| `sli.raw.error_ratio_query` | a query that gives the error ratio directly; Sloth puts each window where `{{.window}}` is |
| `page_alert`, `ticket_alert` | labels for the two alerts, which Alertmanager will route on |
| `--default-slo-period=6h`, `--slo-period-windows-path` | use the lab's 6-hour windows instead of the 30-day catalog |

The SLI is the error ratio: one minus the share of good probes, both sites together. Unlike `slo-web-sli`'s per-site SLIs, there is no `by (site)`: the SLO is for the service, as all its users see it.

```show
title: sloth generate with the lab's windows
text: "Task 1 on monitor, then the generated file read with grep."
simplifies: "Sloth's log lines are cut short (…) and its third (Plugins loaded) left out; the file has more labels than shown."
scene: {type: terminal, host: "root@monitor", prompt: "#", from: "capture slo-web 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c, slo-web-budget Task 1"}
simulate:
  - caption: "Sloth loads the lab's catalog, a 6-hour period, instead of its default 30 days, and generates one SLO."
    run:
      cmd: "sloth generate --no-color --default-slo-period=6h … -o /etc/prometheus/rules/web1-slo.yml"
      out: |
        time=… level=info msg="Using custom slo period windows catalog" … window=6h
        time=… level=info msg="SLO period windows loaded" … window=6h windows=1
      hl: {window=6h: info}
  - caption: "The SLI group: one error ratio per window the alerts need, from 2.5 seconds to 36 minutes, and one for the whole 6-hour period."
    run:
      cmd: "grep -E 'record: slo:sli' /etc/prometheus/rules/web1-slo.yml"
      out: |
        - record: slo:sli_error:ratio_rate2s500ms
        - record: slo:sli_error:ratio_rate15s
        - record: slo:sli_error:ratio_rate30s
        - record: slo:sli_error:ratio_rate1m
        - record: slo:sli_error:ratio_rate3m
        - record: slo:sli_error:ratio_rate12m
        - record: slo:sli_error:ratio_rate36m
        - record: slo:sli_error:ratio_rate6h
      hl: {"ratio_rate2s500ms": bad, "ratio_rate36m": warn, "ratio_rate6h": ok}
  - caption: "The period in days, as Sloth writes it: 6 hours is a quarter of a day."
    run:
      cmd: "grep -A1 'record: slo:time_period:days' /etc/prometheus/rules/web1-slo.yml"
      out: |
          - record: slo:time_period:days
            expr: vector(0.25)
      hl: {"vector(0.25)": info}
```

**What happened.** Sloth filled the windows into your query eight times, added the metadata rules and the two alerts, and wrote a 179-line file. `promtool check rules /etc/prometheus/rules/web1-slo.yml` counts its 17 rules. Nothing runs yet: Prometheus hasn't read the file.

```quiz
question: "You leave out --default-slo-period and --slo-period-windows-path. What changes in the generated file?"
choices:
  - text: "The windows become the workbook's 30-day ones (5 minutes to 3 days), so no alert could fire within a lab's time"
    correct: true
    why: "Without them Sloth uses its default 30-day catalog. The rules are correct, just 120 times slower."
  - text: "Nothing: the objective decides the windows"
    why: "The objective decides the thresholds (14.4 × 1 %). The windows come from the period's catalog."
  - text: "Sloth refuses to generate"
    why: "30 days is its default; it generates happily."
```

## Part 2 — Reading every generated rule

**Task 2.** Load the rules:

```bash on:monitor
prom-reload
curl -s http://127.0.0.1:9090/api/v1/rules | jq -r '.data.groups[] | "\(.name) \(.rules | length) rules"'
```

Three new groups, `sloth-slo-sli-recordings-web1-availability` (8 rules), `sloth-slo-meta-recordings-web1-availability` (7) and `sloth-slo-alerts-web1-availability` (2). Now read them in `/etc/prometheus/rules/web1-slo.yml`, group by group:

```show
title: What each generated rule computes
text: "The 17 rules in web1-slo.yml, by group. Step through the groups."
simplifies: "Rule names shortened to their last part; labels left out."
scene:
  type: table
  from: "capture slo-web 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c, web1-slo.yml"
tables:
  "web1-slo.yml":
    columns: [rule, computes]
    rows:
      - ["ratio_rate2s500ms … 36m", "1 − good share, that window"]
      - ["ratio_rate6h", "mean of the 2.5 s ratio, 6 h"]
      - ["objective:ratio", "0.99"]
      - ["error_budget:ratio", "1 − 0.99"]
      - ["current_burn_rate:ratio", "2.5 s ratio ÷ budget"]
      - ["period_burn_rate:ratio", "6 h ratio ÷ budget"]
      - ["period_error_budget_remaining", "1 − period burn rate"]
      - ["alert, page", "14.4x 30s+2.5s or 6x 3m+15s"]
      - ["alert, ticket", "3x 12m+1m or 1x 36m+3m"]
simulate:
  - caption: "The SLI group: your query, once per window. Seven windows are the alerts' long and short ones; the 6-hour one is the period, for the budget."
    mark: {"web1-slo.yml": {"ratio_rate2s500ms … 36m": info, "ratio_rate6h": info}}
  - caption: "The 6-hour ratio isn't a 6-hour query: Sloth averages the 2.5-second rule's results over 6 hours, which is cheaper. Its documentation says this trades some precision for speed, and --disable-optimized-rules turns it off."
    mark: {"web1-slo.yml": {"ratio_rate6h": warn}}
  - caption: "The metadata group is for people: the objective, the budget, how fast it burns now and over the period, and what is left. The dashboard in Part 3 reads these."
    mark: {"web1-slo.yml": {"objective:ratio": ok, "error_budget:ratio": ok, "current_burn_rate:ratio": ok, "period_burn_rate:ratio": ok, "period_error_budget_remaining": ok}}
  - caption: "The two alerts are the workbook's option 6, scaled: each pair of windows must both be over the threshold, and either pair fires the alert. The page has severity=page, the ticket severity=ticket."
    mark: {"web1-slo.yml": {"alert, page": bad, "alert, ticket": warn}}
```

The burn rate times the budget is the error ratio each condition needs: 14.4 × 1 % = 14.4 % for the fast page, 6 % for the slow page, 3 % and 1 % for the two ticket conditions. Sloth writes them as `(14.4 * 0.01)`, `(5.999999999999999 * 0.01)`, `(2.9999999999999996 * 0.01)` and `(1 * 0.01)`: the burn rates as a computer stores them. The budget rule is `vector(1-0.99)`, which Prometheus prints as 0.010000000000000009.

Read the meta rules with `prom 'slo:objective:ratio'`, `prom 'slo:error_budget:ratio'` and `prom 'slo:period_error_budget_remaining:ratio'`. The last is 1: nothing has failed since the rules were loaded.

**What happened.** Prometheus evaluates all three groups every second. The alerts are inactive: every window's error ratio is 0. `ALERTS` is empty.

```quiz
question: "Path B fails completely and path A is fine. Which error ratio do the 30-second and 2.5-second windows reach, and does the fast page fire?"
choices:
  - text: "About 50 %, over 14.4 % in both windows: it fires"
    correct: true
    why: "Half the probes (site B's) fail, so the service-wide error ratio is 50 %, far over 14.4 %. The 30-second window crosses after about 9 seconds."
  - text: "100 %: it fires"
    why: "The SLI averages both sites. Site A's probes still succeed."
  - text: "50 %, but it doesn't fire: only site B is affected"
    why: "The SLO is for the service. Half the users failing is far over any threshold."
```

## Part 3 — The error budget on a dashboard

**Why a dashboard.** An alert says "now". A team also needs to know how much budget is left this period, to decide whether to take risks or to slow down and fix things. That number, with the burn rate per window, is the dashboard.

**Task 3.** Give Grafana a dashboard file. It reads every JavaScript Object Notation (JSON) file in `/var/lib/grafana/dashboards` and looks again every 10 seconds ([Grafana provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/#dashboards)). The file is long; the solution has it in full. Its three panels:

| Panel | Query |
|---|---|
| Error budget left (stat) | `slo:period_error_budget_remaining:ratio{sloth_service="web1", sloth_slo="availability"}` |
| Error budget left, over time | the same, as a line |
| Burn rate per window | `{__name__=~"slo:sli_error:ratio_rate.+", sloth_service="web1", sloth_window!="6h"} / 0.01`, one line per `sloth_window` |

```bash on:monitor
cat > /var/lib/grafana/dashboards/web1-slo.json <<'JSON'
{
  "uid": "web1-slo",
  "title": "web1 SLO",
  "schemaVersion": 39,
  "refresh": "5s",
  "time": {"from": "now-30m", "to": "now"},
  "panels": [
    {"type": "stat", "title": "Error budget left (this lab's 6-hour period)",
     "gridPos": {"x": 0, "y": 0, "w": 8, "h": 8},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "slo:period_error_budget_remaining:ratio{sloth_service=\"web1\", sloth_slo=\"availability\"}"}],
     "fieldConfig": {"defaults": {"unit": "percentunit", "decimals": 1,
       "thresholds": {"mode": "absolute", "steps": [{"color": "red", "value": null}, {"color": "orange", "value": 0.25}, {"color": "green", "value": 0.5}]}}}},
    {"type": "timeseries", "title": "Error budget left, over time",
     "gridPos": {"x": 8, "y": 0, "w": 16, "h": 8},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "slo:period_error_budget_remaining:ratio{sloth_service=\"web1\", sloth_slo=\"availability\"}", "legendFormat": "budget left"}],
     "fieldConfig": {"defaults": {"unit": "percentunit"}}},
    {"type": "timeseries", "title": "Burn rate per window (error ratio / budget)",
     "gridPos": {"x": 0, "y": 8, "w": 24, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "{__name__=~\"slo:sli_error:ratio_rate.+\", sloth_service=\"web1\", sloth_window!=\"6h\"} / 0.01", "legendFormat": "{{sloth_window}}"}],
     "fieldConfig": {"defaults": {"unit": "x"}}}
  ]
}
JSON
```

Open **Grafana** (user `admin`, password `pyite-lab`, a lab-only test credential), folder **Lab**, dashboard **web1 SLO**: 100 % left, every burn rate 0.

Now spend some budget. On `r2`, drop everything on path B for 5 seconds:

```bash on:r2
tc qdisc replace dev eth1 root netem loss 100%; sleep 5; tc qdisc del dev eth1 root
```

```show
title: Five seconds without path B
text: "During Task 3's outage: site B's probes leave probe2, cross r2 and are dropped on r2–r3. Path A's go on."
live:
  link: r2:eth2
  filter: tcp port 80
  label: probe, dropped
  color: "#c92a2a"
simulate:
  - caption: "During Task 3's outage, site B's probes leave probe2 and cross r2, and everything on r2–r3 is dropped for 5 seconds."
    links: {r2:eth1: blocked}
    send: [{path: [probe2, r2, r3], label: probe, color: "#c92a2a", drop: path B down}]
  - caption: "Path A's probes go on and succeed, so the error ratio across both sites is 50 %."
    send:
      - {path: [probe1, r1, r3, web1], label: probe, color: "#1c7ed6"}
      - {path: [web1, r3, r1, probe1], label: 200 OK, color: "#2b8a3e", at: 1.2}
  - caption: "Path B comes back. No alert fires, but the budget stat drops sharply: the 6-hour ratio averages only the few hundred samples this young Prometheus has."
    links: {r2:eth1: up}
  - caption: "Each clean second makes the history longer and the stat climbs back. With a full 6 hours, the same outage is under 2 % of the budget."
```

**What happened.** For 5 seconds every site B probe failed: an error ratio of 50 %. The 2.5-second and 15-second windows jumped first and fell back first; read in the 75 seconds after, the 15-second one was at most 23.3 % and the 30-second one at most 11.7 % (seven failed probes out of 60) before the outage left them. With a full history that would be all: the fast page needs 14.4 % in both of its windows, and the slow page 6 % over 3 minutes.

Measured on this lab (capture slo-web, 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c), with the outage about 5 minutes after the rules were loaded, no condition held, so no alert could fire, but the stat fell to **−8.1 %**, the lowest value in the 75 seconds after the outage. It climbed back as clean seconds went by: +12.3 % 74 seconds after the outage, +25.8 % after 141 seconds, +35.8 % after 207 seconds.

Nothing is wrong with the rules. The 6-hour ratio is an average over the samples Prometheus *has*, and 74 seconds after the outage it had 361 of them (`prom 'count_over_time(slo:sli_error:ratio_rate2s500ms[6h])'`, one per second since Task 2's reload). A few seconds at 50 % are a large share of a few hundred. Each clean second after the outage makes the history longer and the ratio smaller: 494 samples two minutes later.

The other windows read `probe_success` itself, which Prometheus had kept since `slo-web-sli`'s Task 1, more than 12 minutes but less than 36. So the ticket's 12-minute window was at 0.5 % and its 36-minute one at 0.3 %, under their 3 % and 1 %, and no ticket fired, though its short windows were over (1 minute 5.8 %, 3 minutes 1.9 %).

With 6 full hours of history the same outage is seven failed probes, 3.5 error-seconds in 21,600 (an error-second is one second in which every probe fails, or two seconds in which half do): under 2 % of the budget.

A young Prometheus, or one that lost its storage, overstates the budget this way, and every window longer than the history it has. Wait a few minutes and run the outage again: with more samples behind it, the stat drops far less. In a real service, keep the history for the whole period, and trust the budget only once the period is full.

```quiz
question: "Prometheus has run the SLO rules for 30 minutes of a 6-hour period. A 5-second outage at 50 % errors happens. Roughly how much of the 1 % budget does the stat say is gone?"
choices:
  - text: "About 14 %: 2.5 error-seconds out of 1,800 seconds is 0.14 %, a seventh of the 1 % budget"
    correct: true
    why: "The ratio is over the 30 minutes of history, not 6 hours. Over a full period it would be 2.5 ÷ 21,600, about 1 % of the budget."
  - text: "About 1 %: 5 seconds out of 6 hours"
    why: "That is what it would say with a full 6 hours of history."
  - text: "Nothing: no alert fired"
    why: "The budget is spent by every failed probe, whether an alert fires or not."
```

## Implementation notes

- Sloth also has an `events` SLI, `error_query` and `total_query`, for counters such as requests and errors; `raw` fits probes, whose average is already a ratio ([Sloth: command line, generate](https://sloth.dev/usage/cli/)).
- Sloth's rule names (`slo:sli_error:ratio_rate<window>`) and labels (`sloth_id`, `sloth_service`, `sloth_slo`, `sloth_window`) are the same for every SLO, so one dashboard can show them all with a variable for `sloth_service`.

## Security lens

- **What an attacker could do:** someone who can write `/etc/sloth/web1.yml` or `/etc/prometheus/rules/` can lower the objective, or change the query so it never sees errors, and every alert after it goes quiet.
- **How you'd notice:** `prom 'sloth_slo_info'` shows each SLO's objective and Sloth version as labels; a change there with no change request is a finding. `promtool check rules` doesn't help: a quiet rule is a valid rule.
- **How you'd stop it:** keep SLO files in version control, generate the rules in a pipeline, and let the monitoring host only read them.
- **The dashboard is a credential:** Grafana's admin password here is a lab-only value. A real Grafana gets its users from the organization's sign-in, with viewers unable to edit dashboards.

## Summary

- You wrote web1's SLO as a file, generated its 17 rules with Sloth, loaded and read them, and put the error budget on a dashboard.
- Sloth only writes rules. Prometheus runs them, so a new SLO does nothing until Prometheus has read the file.
- This lab's SLO period is 6 hours instead of 30 days, with every window divided by 120. Burn rates and budget shares stay the workbook's; only the times shrink.
- The objective sets the thresholds, and the period's catalog sets the windows.
- Each condition's threshold is its burn rate times the budget: at 99 %, the fast page needs an error ratio of 14.4 %.
- The SLO covers both sites together, so losing all of one site's probes is an error ratio of about 50 %.
- Every failed probe spends budget, whether an alert fires or not.
- A Prometheus with less history than the period overstates what a fault spent, because the ratio is over the samples it has.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SLO file | The objective, the SLI's query and the two alerts' labels, from which Sloth generates the rules | Part 1 — Writing the SLO |
| SLI rules | Recording rules for the error ratio, one per window | Concepts for this lab |
| Metadata rules | Recording rules for the objective, budget, burn rate and budget left | Concepts for this lab |
| SLO period | The time the budget covers: 6 hours in this lab, 28 or 30 days in real use | Concepts for this lab |
| Window catalog | The file that gives Sloth each alert's windows and the budget share each stands for | Concepts for this lab |
| Fast page, slow page | The two page conditions, at burn rates 14.4 and 6 | Concepts for this lab |
| Fast ticket, slow ticket | The two ticket conditions, at burn rates 3 and 1 | Concepts for this lab |
| Budget left | One minus the burn rate over the whole period | Part 2 — Reading every generated rule |
| Error-second | One second in which every probe fails, or the equivalent | Part 3 — The error budget on a dashboard |

## Verify

```console
labctl check slo-web-budget
```

## Further consideration

1. The SLO is for the service, both sites together. When would you write one SLO per site instead, and what would that do to how fast a one-site fault pages?
2. The ticket's slowest window is 36 minutes here, 3 days in the workbook. What does a 3-day window catch that the 1-day one doesn't?

## Reference

- [Sloth: architecture](https://sloth.dev/introduction/architecture/) and [Sloth: default spec](https://sloth.dev/specs/default/): what Sloth generates, and the Prometheus spec (Part 1).
- [Sloth: SLO period windows](https://sloth.dev/usage/slo-period-windows/): `AlertWindows`, `--slo-period-windows-path`, `--default-slo-period` (Concepts, Part 1).
- [Sloth: CLI generate](https://sloth.dev/usage/cli/): `sloth generate`, optimized rules and `--disable-optimized-rules` (Part 2).
- [Google SRE workbook, Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/): Table 5-8, the example rules for option 6, low-traffic services (Concepts, Part 2).
- [Grafana provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/#dashboards): dashboards from files (Part 3).
- [Prometheus recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/): rule groups and their evaluation (Part 2).
- [Sloth: frequently asked questions](https://sloth.dev/faq/): why generate SLO rules rather than write them (Introduction).
- [Sloth](https://sloth.dev/): a Prometheus SLO generator, based on Google's SRE book (Introduction).
