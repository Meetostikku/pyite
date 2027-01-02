# Burn rates in action: which faults page, which only ticket

## Introduction

**Recap.** `slo-primer` tells this module's story: a Service Level Objective (SLO) sets a target for what users feel, and alerts fire when the error budget it leaves is spent too fast. `slo-reading-burn-rate` explains those burn-rate rules, and `slo-web-budget` loaded them for `web1`.

**The problem: rules nobody has seen fire.** Rules that have never fired against a real fault are still a guess about what they will do. This lab makes faults of known size on one path and measures, for each, what reaches the on-call phone and the ticket queue, and how long it takes.

**Where it came from: netem.** The faults come from netem, the Linux network emulator, which adds delay and loss to the packets an interface sends. The first source its manual page lists is Stephen Hemminger's paper "Network Emulation with NetEm", from the Open Source Development Lab, April 2005 ([tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html)).

**Where this lab fits.** This is the third of four steps in the `slo-web` series. It keeps the rules of `slo-web-budget` unchanged, and `slo-web-alert-design` then decides where their page and ticket go.

## Before you start

- `slo-web-budget`: web1's Service Level Objective (SLO), Sloth's rules and the lab's windows (the workbook's divided by 120).
- `slo-reading-burn-rate`: the time a burn-rate rule takes to fire, and why the short window helps.

## Scenario

`web1` has an SLO, its rules are loaded, and the budget is on a dashboard. Before anyone is woken up by these rules, you want to know what they do. In this lab you break path B three ways, a blip, a total loss and a light loss, and measure for each one what reached the on-call phone and the ticket queue, and when. The **Runs** tab repeats any fault you like and compares two runs side by side.

| Node | Role | Interfaces |
|---|---|---|
| `r1`, `r2`, `r3` | FRRouting (FRR): path A is r1–r3, path B r2–r3 (the one you break, at `r2 eth1`) | as in `slo-web-sli` |
| `probe1`, `probe2` | blackbox_exporter at site A and site B | eth1 to their routers, eth2 out of band to monitor |
| `web1` | nginx, the service | eth1 192.168.3.10/24 |
| `monitor` | Prometheus, Alertmanager, Grafana, `pager` | eth1, eth2 out of band; eth3 192.168.30.10/24 |

`pager` keeps every message Alertmanager sends in `/var/log/pages.jsonl`. `pages` shows the newest; `pages mark <text>` writes a marker line, and `pages since <text>` says what arrived after the newest marker that starts with that text, up to the next marker.

## Concepts for this lab

**From a fault to an error ratio.** Every fault here is loss that netem, Linux's queueing discipline for adding delay or loss, puts on path B, so it touches site B's probes only. The SLO counts both sites, so the error ratio is site B's failure rate halved. A total loss of path B is an error ratio of 50 %.

A loss of a few percent fails a smaller share of site B's probes: a lost first packet of the Transmission Control Protocol (TCP) handshake isn't sent again for a second (the initial retransmission timeout, Request for Comments (RFC) 6298 §2), longer than the 800 ms timeout, while a lost later packet is usually sent again in time.

Measured on this lab, 6 % loss on path B failed 5.0 % of site B's probes over 3 minutes in one capture, an error ratio of 2.5 % (dispatch-logs/20261224-180958-build-obs-area), and gave a 3-minute error ratio of 3.3 % in another (20261225-122610-obs-cur-c).

**From an error ratio to an alert.** The rules from `slo-web-budget`, with the error ratio each pair of windows needs. From top to bottom they are the fast page, the slow page, the fast ticket and the slow ticket:

| Alert | Long / short window | Burn rate | Error ratio needed, both windows |
|---|---|---|---|
| page | 30 s / 2.5 s | 14.4 | 14.4 % |
| page | 3 min / 15 s | 6 | 6 % |
| ticket | 12 min / 1 min | 3 | 3 % |
| ticket | 36 min / 3 min | 1 | 1 % |

For a steady error ratio that starts from a clean history, the long window decides when a condition first holds, because it is the slower to fill. The workbook gives that time as the budget share of the threshold divided by the error ratio, times the window ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), option 4).

For 50 % errors and the fast page: 14.4 % ÷ 50 % × 30 s ≈ 9 s. For 3 % errors and the slow ticket: 1 % ÷ 3 % × 36 min = 12 minutes. Multiply by 120 for the workbook's windows: 17 minutes and a day.

The thresholds themselves, 2 % and 5 % of the budget for a page and 10 % for a ticket, are the workbook's recommended starting numbers for paging and a good baseline for tickets; it says the right ones depend on the service and on how many pages its on-call engineers already get ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), option 5). What this lab measures is what those starting numbers do, so you can judge whether they suit a service before anyone is woken by them.

**Two things this lab adds that a real system doesn't.** Every time here is 120 times shorter than with real windows (`slo-web-budget`, Concepts). And Prometheus is young: if the rules have run for less than a window's length, that window holds only what it has, and a fault fills it faster than the formula says. The blip in Part 1 needs a few minutes of clean history to behave as it would in a real system; the lab's solution waits about 3.5 minutes before it.

## Part 1 — A blip: nothing

**Why the short window matters.** Without short windows, a burn-rate alert keeps firing for as long as the fault is still inside its long window, long after the fault has gone. And a blip big enough to cross the long window's threshold for a moment pages, though it's over before anyone could act. The short window, one twelfth of the long one, makes each condition ask whether the budget is *still* being spent ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), option 6).

> **Predict:** path B drops everything for 3 seconds. The error ratio is 50 % for 3 seconds, 1.5 error-seconds in all (an error-second is one second in which every probe fails). Which windows go over their thresholds, and does any pair hold together?

**Task 1.** On `monitor`, check that the 3-minute window is clean (`prom 'slo:sli_error:ratio_rate3m'` at 0, or close), then mark the log:

```bash on:monitor
pages mark blip
```

On `r2`, drop everything for 3 seconds:

```bash on:r2
tc qdisc replace dev eth1 root netem loss 100%; sleep 3; tc qdisc del dev eth1 root
```

Wait a minute, then on `monitor`, `pages since blip`.

```show
title: Three seconds of silence on path B
text: "During Task 1: site B's probes reach r2 and stop on r2–r3 for three seconds. Path A goes on."
live:
  link: r2:eth1
  filter: tcp port 80
  label: probe
  color: "#c92a2a"
```

**What happened.** Measured on this lab (capture slo-web, 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c), with the 3-minute window at 0 before the blip: in the minute after it, the 15-second window reached 10 %, over its 6 %, and fell back within seconds. Its long partner hardly moved: 1.5 error-seconds are under 1 % of the 3-minute window, and it read 0.8 % (under 6 %).

The fast page's pair stayed apart too: the 2.5-second window reached 16.7 % for a moment, over its 14.4 %, but its long partner, the 30-second window, reached only 5 %. No pair held at once, so nothing fired, and `pages since blip` showed nothing sent.

```show
title: "What happened: three seconds of loss, and no pair that holds"
text: "Step through Task 1: the probes that stop on path B, then the highest value each page condition reached in the minute after."
tables:
  "page conditions: highest after the blip":
    columns: [window, threshold, highest]
    rows: []
simulate:
  - caption: "Task 1 puts 100 % loss on r2's eth1. Site B's probes to web1 stop on the r2–r3 link; site A's go on through r1. The error ratio is 50 %."
    send: [{path: [probe1, r1, r3, web1], label: probe, color: "#2b8a3e"}, {path: [probe2, r2, r3], label: probe, color: "#c92a2a", drop: netem loss 100%}]
    ports: {r2:eth1: {text: loss 100%, tone: bad}}
  - caption: "Three seconds later tc removes the loss, and site B's probes reach web1 again: 1.5 error-seconds in all."
    send: [{path: [probe1, r1, r3, web1], label: probe, color: "#2b8a3e"}, {path: [probe2, r2, r3, web1], label: probe, color: "#2b8a3e"}]
    ports: {r2:eth1: null}
  - caption: "The slow page's pair: the 15-second window reached 10 %, over its 6 %, for seconds. Its partner, the 3-minute window, read 0.8 %."
    tables: {"page conditions: highest after the blip": {set: [["15 s", "6 %", "10 %"], ["3 min", "6 %", "0.8 %"]]}}
  - caption: "The fast page's pair: the 2.5-second window reached 16.7 %, over its 14.4 %, for a moment. The 30-second window reached only 5 %."
    tables: {"page conditions: highest after the blip": {set: [["2.5 s", "14.4 %", "16.7 %"], ["30 s", "14.4 %", "5 %"]]}}
  - caption: "In each pair one window stayed under its threshold, so no alert fired and pager received nothing."
```

```quiz
question: "Make the blip 10 seconds long. Which alert fires?"
choices:
  - text: "The fast page: 5 error-seconds are 17 % of the 30-second window, and the 2.5-second window is at 50 % during the blip"
    correct: true
    why: "Both windows of the fast page are over 14.4 % at the same moment. A 10-second total outage of one path is worth a page here, as a 20-minute one would be with real windows."
  - text: "Nothing: blips never page"
    why: "Whether it's a blip depends on its share of the windows. Ten seconds is a third of the fast page's long window."
  - text: "Only the ticket"
    why: "The ticket's long windows (12 and 36 minutes) barely notice 5 error-seconds."
```

## Part 2 — A heavy fault: a page in seconds

**Task 2.** Mark the log and drop everything on path B for 40 seconds:

```bash on:monitor
pages mark heavy
```

```bash on:r2
tc qdisc replace dev eth1 root netem loss 100%; sleep 40; tc qdisc del dev eth1 root
```

Watch `prom 'ALERTS'` on `monitor` while it runs: the alert goes straight to **firing**, with no **pending** stage, since Sloth's alerts have no `for:`. Then `pages since heavy`.

```show
title: The fast page, window by window
text: "Path B fails completely at second 0. Step through what the two page conditions see."
simplifies: "The windows' values are from the formula for a clean history and a 50 % error ratio; the measured page time is in the text below the card."
scene:
  type: table
  from: "slo-web-burn, Task 2; rules from slo-web-budget (sloth v0.16.0)"
tables:
  "page conditions":
    columns: [window, threshold, "at 2 s", "at 9 s", "at 40 s"]
    rows:
      - ["2.5 s", "14.4 %", "40 %", "50 %", "50 %"]
      - ["30 s", "14.4 %", "3 %", "15 %", "50 %"]
      - ["15 s", "6 %", "7 %", "30 %", "50 %"]
      - ["3 min", "6 %", "0.6 %", "2.5 %", "11 %"]
simulate:
  - caption: "Two seconds in, the short windows are already over: the 2.5-second one is mostly fault. The long ones have barely started."
    mark: {"page conditions": {"2.5 s": bad, "15 s": bad}}
  - caption: "At about 9 seconds the 30-second window passes 14.4 %. With the 2.5-second one, the fast page's pair holds: the alert fires and Alertmanager sends it after its 1-second group_wait."
    mark: {"page conditions": {"30 s": bad}}
  - caption: "At 40 seconds the 3-minute window is over 6 % too, so the slow page's pair holds as well. Both are one alert, Web1Availability with severity=page: it was already firing."
    mark: {"page conditions": {"3 min": warn}}
```

**What happened.** Measured on this lab (capture slo-web, 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c), the page reached `pager` 10.9 seconds after the mark: about 9 seconds for the 30-second window to fill past 14.4 %, then up to a second each for the rule evaluation, Prometheus's send and Alertmanager's `group_wait`, and the moment between the mark and the start of the fault.

In the workbook's windows the same fault pages after about 18 minutes, having spent 2 % of a month's budget.

When the fault ended, the 2.5-second window fell to 0 within seconds and the page resolved: `pager` got the resolved message 60.9 seconds after the mark, so at most 21 seconds after the 40-second fault ended, though the 30-second and 3-minute windows were still full of the fault (the 3-minute one peaked at 11.7 %). That is the short window's other job: an alert that stops when the problem does.

```quiz
question: "The fault ends at 40 s. The 3-minute window still holds 20 error-seconds for the next three minutes. Why does the page resolve within seconds anyway?"
choices:
  - text: "Each pair also needs its short window over the threshold, and the 2.5-second and 15-second windows are clean again within seconds"
    correct: true
    why: "The short window says the budget is still being spent now. That is what the workbook added in option 6."
  - text: "Alertmanager resolves pages after 30 seconds"
    why: "Alertmanager resolves an alert when Prometheus stops sending it, which is when the expression stops being true."
  - text: "The page has a for: of 40 s"
    why: "Sloth's alerts have no for:; they are true or not at each evaluation."
```

## Part 3 — A light fault: a ticket, not a page

**Why a ticket.** An error ratio of a few percent is a slow leak. At 3 %, a 99 % SLO's budget lasts a third of its period. Someone should fix it this week; nobody should be woken for it. The ticket's conditions catch that: 3× over 12 minutes, or 1× over 36 minutes.

**Task 3.** Mark the log and put a light loss on path B. Leave it on:

```bash on:monitor
pages mark light
```

```bash on:r2
tc qdisc replace dev eth1 root netem loss 6%
```

Watch the burn rates on the **web1 SLO** dashboard, or with `prom '{__name__=~"slo:sli_error:ratio_rate.+", sloth_service="web1"} / 0.01'`. The check passes once the 3-minute window is between 1× and 6× with no page firing; that can take a few minutes while Task 2's fault leaves it.

```show
title: A light loss on path B
text: "During Task 3: about one in sixteen of the packets r2 sends towards web1 is dropped. Most probes still get through."
live:
  link: r2:eth1
  filter: tcp port 80
  label: probe
  color: "#e8590c"
simulate:
  - caption: "Task 3 puts netem loss 6% on r2's eth1: about one packet in sixteen that r2 sends towards web1 is dropped."
    ports: {r2:eth1: {text: netem loss 6%, tone: warn}}
  - caption: "Most of site B's probes still get through and count as successes."
    send:
      - {path: [probe2, r2, r3, web1], label: probe, color: "#1c7ed6"}
      - {path: [web1, r3, r2, probe2], label: 200 OK, color: "#2b8a3e", at: 1.2}
  - caption: "Now and then a probe's first handshake packet is lost. It isn't sent again within the 800 ms timeout, so the probe fails."
    send: [{path: [probe2, r2, r3], label: SYN, color: "#e8590c", drop: netem loss}]
  - caption: "The error ratio settles near 3 %: over the ticket's thresholds, under the page's. One failed probe is a big share of a 2.5-second window and a small one of the 30-second window, so the fast page stays quiet."
```

Then use the **Runs** tab to measure the whole thing from a clean start: set **Loss on path B** to 6 % and **Fault lasts** to 880 s, and run (15 minutes). Pin it, then run the heavy fault (100 %, 60 s) and the blip (100 %, 3 s) and compare. The **36 m window at the start** tile says how much of an earlier run is still in the slowest window; for a fair comparison, wait until it is 0.

**What happened.** Measured on this lab (capture slo-web, 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c), with the light loss put on about 10 minutes after Task 2's fault, which had left every window but the 36-minute one by then: 204 seconds after the mark, the 3-minute window was at 3.3 %, a burn rate of about 3.3, and the 1-minute window had moved between 0 and 7.5 % over the last 2 minutes.

That is over both ticket thresholds (the 12-minute window was at 4.2×, the 36-minute one at 2.8×, part of that still Task 2's fault) and under both page thresholds (the 30-second window at 11.7×, the 3-minute one at 3.3×, under 6×), and `pages since light` showed no page.

A light fault that starts while a heavy one is still in the long windows behaves differently. In an earlier capture (dispatch-logs/20261224-233935-build-obs-area) the light loss went on right after Task 2, and while Task 2's 20 error-seconds were still in the 3-minute window, the page fired and resolved three times in under 3 minutes: the 3-minute window was over 6 % from the old fault, and the 15-second one passed 6 % whenever two probes within 15 seconds failed.

A fault that ends doesn't leave the long windows at once; that is what the **36 m window at the start** tile is for.

From a clean start, the formula in Concepts gives about 12 minutes before the 36-minute condition holds at a 3 % error ratio, and Prometheus's young history makes it sooner. The 15-minute run in the Runs tab measures it on your lab; compare it with the heavy run's page, which takes seconds.

```quiz
question: "6 % loss on path B gave an error ratio near 3 %. Why didn't the fast page fire, though some 2.5-second windows were at 50 %?"
choices:
  - text: "Its long window, 30 seconds, stayed far under 14.4 %: one failed probe in 2.5 seconds is a big share of 5 probes and a small one of 60"
    correct: true
    why: "That is the multiwindow rule at work: the short window says 'now', the long one says 'enough'. Both must agree."
  - text: "Loss never fails a probe"
    why: "A lost first handshake packet fails the probe: it isn't sent again within the 800 ms timeout."
  - text: "Pages need 100 % loss"
    why: "They need an error ratio over 14.4 % (or 6 % for 3 minutes). Losing a quarter of path B's packets would do it."
```

## Implementation notes

- netem's `loss` drops each packet independently, with the probability you give ([tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html)). Real loss often comes in bursts; netem's `loss gemodel` draws them, and a burst fails more probes in a row than the same average spread out.
- A probe's failure is all or nothing. A service with real traffic sees a partial failure as a partial error ratio at once, without waiting for probes to accumulate.

## Security lens

- **What an attacker could do:** a light, steady loss on one path stays under every page threshold by design. Someone who wants to degrade a service without waking anyone can aim for exactly that.
- **How you'd notice:** the ticket, and the budget on the dashboard falling steadily; `prom 'slo:period_burn_rate:ratio'` above 1 for hours.
- **How you'd stop it:** act on tickets within days, not weeks, and look at per-site Service Level Indicators (SLIs, `slo-web-sli`) when the service-wide budget falls with no page: a one-site problem shows there first.
- **Tampering with the measure:** whoever can reach `r2`'s shell can add netem, and whoever can reach a probe can stop it. Router and probe access belongs with the people who answer the pages.

## Summary

- You put three faults on path B and measured what each one sent: a 3-second blip sent nothing, a 40-second total loss paged about 11 seconds after the mark, and a 6 % loss stayed under the page thresholds and over the ticket ones.
- The SLO counts both sites, so a fault on one path gives an error ratio of half that site's failure rate.
- From a clean history, the long window decides when a condition first holds: the threshold divided by the error ratio, times the window.
- A blip can take a short window over its threshold while the long window hardly moves. No pair holds, so nothing fires.
- The page resolves soon after the fault ends, because the short windows are clean again while the long ones still hold the fault.
- A fault that has ended stays in the long windows for a while, and a second fault on top of it can page when it wouldn't have alone.
- Every time measured here is 120 times shorter than with the workbook's windows, and a young Prometheus fills its windows sooner than the formula says.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Error ratio | The share of probes that failed: here site B's failure rate halved | Concepts for this lab |
| Fast page, slow page | The page conditions: 14.4 % over 30 s and 2.5 s, and 6 % over 3 min and 15 s | Concepts for this lab |
| Fast ticket, slow ticket | The ticket conditions: 3 % over 12 min and 1 min, and 1 % over 36 min and 3 min | Concepts for this lab |
| Long window | The slower of a pair to fill; it decides when the condition first holds | Concepts for this lab |
| Short window | One twelfth of the long one; it asks whether the budget is still being spent | Part 1 — A blip: nothing |
| Error-second | One second in which every probe fails | Part 1 — A blip: nothing |
| Blip | A fault too short to take both windows of any pair over their threshold | Part 1 — A blip: nothing |
| Slow leak | A steady error ratio of a few percent, which calls for a ticket and not a page | Part 3 — A light fault: a ticket, not a page |

## Verify

```console
labctl check slo-web-burn
```

## Further consideration

1. The light fault raised a ticket within minutes here (72 seconds after the mark in the capture of dispatch-logs/20261224-180958-build-obs-area), which is hours in the workbook's windows. What would you want the ticket to say, so that whoever reads it the next morning can find path B?
2. A fault that comes and goes, 10 seconds on and 50 off, keeps the slow page's short window over its threshold only briefly each time. Which of the four conditions catches it, and how much budget is gone by then?

## Reference

- [Google SRE workbook, Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/): detection time for burn-rate alerts (option 4), multiwindow, multi-burn-rate alerts and the short window (option 6), Table 5-8 (Concepts, Parts 1 to 3).
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `loss` and `delay` (all Parts); its Sources section, Hemminger's 2005 NetEm paper (Introduction).
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): the initial retransmission timeout of 1 second (Concepts).
- [Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): pending, firing and `for:` (Part 2).
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `group_wait` and webhook receivers (Part 2).
