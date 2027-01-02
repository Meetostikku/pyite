# Burn rate: alerting on how fast the error budget goes

## Introduction

**Recap.** `slo-primer` told this module's story: a Service Level Indicator (SLI) measures what users feel, a Service Level Objective (SLO) is the target for it, and the gap between the target and perfect is an error budget, ideas that come from Google's Site Reliability Engineering (SRE) books. This reading takes the next step: when that budget should wake someone.

**The problem.** The primer ended with a budget: at 99.9 % over 30 days, web1 may fail about 43 minutes' worth. The budget says how much may go wrong in a month. It doesn't say when to wake someone up. A fault that would spend the whole month's budget by lunchtime needs a person now; one that would spend it in three weeks can wait for a ticket; a blip that spends half a percent needs nobody.

**The answer: burn rate.** The **burn rate** is what tells these apart: how fast the budget is being spent, compared with the speed that would spend exactly all of it by the end of the period. Alerting on burn rate is the subject of chapter 5 of Google's SRE workbook, [Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/).

It builds up six ways to alert, each fixing a flaw in the one before, and ends with **multiwindow, multi-burn-rate alerts**, which most tools now generate for you. In this module's labs that tool is Sloth ([sloth.dev](https://sloth.dev/)), and the last section of this lesson reads the rules it writes.

The chapter's starting point is a claim and an aim. The claim: SLOs that measure reliability as customers feel it are the best signal of when an on-call engineer should respond. The aim: specific guidance for turning those SLOs into alert rules, so that a problem is answered before too much of the budget is gone ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). Everything in this lesson is the chapter's answer to that how.

**Where it came from.** "Alerting on SLOs" is by Steven Thurgood, with Jess Frame, Anthony Lenton, Carmela Quinito, Anton Tolchanov and Nejc Trdin, in *The Site Reliability Workbook* (O'Reilly, 2018) ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)).

**Sloth.** Its home page says it is based on Google's SRE book, and the page footer names Xabier Larrakoetxea ([Sloth](https://sloth.dev/)).

**Where it's used today.** Hosted SLO products build burn rate in too: Grafana SLO, for one, shows the burn rate beside the error budget on its dashboard and sets up alert rules for each SLO ([Grafana SLO](https://grafana.com/docs/grafana-cloud/alerting-and-irm/slo/)).

**Where this lesson fits.** This is the second reading of the `obs-slo` module, after `slo-primer`. The `slo-web` series puts it into practice: `slo-web-budget` generates these rules with Sloth, and `slo-web-burn` measures which faults page and which only open a ticket.

## Before you start

- `slo-primer`: SLIs as good events over valid events, the SLO, the error budget, and why only symptoms should page.
- `auto-observability-promql`: `rate()`, ratios of two sums, and recording rules.
- `auto-observability-alerts`: alerting rules, `for:`, and how Alertmanager routes by a `severity` label.

## The big picture

This lesson has nothing to run. Its SLO numbers are the workbook's (99.9 % over 30 days), its rules are the ones Sloth generated from this lesson's SLO file on the `monitor` node of `slo-web`, and every worked example says so.

```mermaid
flowchart LR
  P["probe_success<br/>from blackbox_exporter"] --> R["recording rules<br/>error ratio over<br/>5m, 30m, 1h, 2h, 6h, 1d, 3d"]
  R --> B["burn rate =<br/>error ratio / budget"]
  B --> F{"long window AND<br/>short window<br/>above the threshold?"}
  F -->|"14.4x or 6x"| PG["page"]
  F -->|"3x or 1x"| TK["ticket"]
  F -->|"no"| N["nothing"]
```

The three faults of the Introduction's problem paragraph make the idea concrete. Each is a different speed of spending, and the speed, not the size of the error ratio on its own, decides who is told and when. The card puts numbers on them from the workbook's table and from this lesson's own worked example of probes.

```show
title: Three faults, three answers
text: "web1 at 99.9 % over 30 days: a total outage, a steady 0.2 % of failed probes, and one failed probe that isn't followed by another."
simplifies: "Steady faults; the first two rows are the workbook's Table 5-4, the third is this lesson's worked example of two sites probing every 15 seconds."
scene:
  type: table
  from: "Google SRE workbook, Alerting on SLOs, Table 5-4; this lesson's worked example"
tables:
  "web1, 99.9 % over 30 days":
    columns: [fault, "burn rate", "if it went on", "who is told"]
    rows:
      - ["every probe fails", "1,000", "budget gone in 43 min", page]
      - ["0.2 % of probes fail", "2", "budget gone in 15 days", ticket]
      - ["1 failed probe, then none", "2.1 for that hour", "it doesn't go on", nobody]
simulate:
  - caption: "A total outage burns at 1,000: the whole month's budget would be gone in 43 minutes. Only a page, within minutes, leaves time to act."
    mark: {"web1, 99.9 % over 30 days": {"every probe fails": bad}}
  - caption: "0.2 % of probes failing burns at 2: the budget would last 15 days. It needs a person, in working hours: a ticket."
    mark: {"web1, 99.9 % over 30 days": {"0.2 % of probes fail": warn}}
  - caption: "One failed probe out of 480 in an hour is a burn rate of 2.1 for that hour, then nothing. It spends a fraction of a percent of the budget and needs nobody."
    mark: {"web1, 99.9 % over 30 days": {"1 failed probe, then none": muted}}
  - caption: "The burn rate sorts all three, but it needs a window to be measured over. Choosing those windows, and how many, is the rest of this lesson."
    mark: {"web1, 99.9 % over 30 days": {"every probe fails": {"burn rate": info}, "0.2 % of probes fail": {"burn rate": info}, "1 failed probe, then none": {"burn rate": info}}}
```

### Concepts for this lesson

- **Error ratio.** Bad events over valid events in a window: 1 minus the Service Level Indicator (SLI).
- **Burn rate.** The error ratio divided by the error budget (1 − SLO). A burn rate of 1 spends the budget exactly at the end of the period.
- **Alert window.** The stretch of recent time an alert rule averages over: the last hour, the last six hours.
- **Long window, short window.** Two windows in one rule: the long one says enough budget was spent; the short one says it is still being spent now.
- **Precision.** Of the alerts that fired, the share that were about something significant.
- **Recall.** Of the significant events, the share that raised an alert.
- **Detection time.** How long after a fault starts the alert fires.
- **Reset time.** How long the alert keeps firing after the fault is fixed.

```quiz
question: "Two services both see 0.2 % of their requests fail for a day. One has an SLO of 99.9 %, the other 99 %. Which is in more trouble?"
choices:
  - text: "The 99.9 % service: 0.2 % is twice its budget's rate, while for the 99 % service it is a fifth of its rate"
    correct: true
    why: "Burn rate is the error ratio divided by the budget: 0.2 % / 0.1 % = 2, and 0.2 % / 1 % = 0.2. The same errors are fast for one and slow for the other."
  - text: "Both equally, because their error ratios are the same"
    why: "The error ratio alone says nothing about urgency. What matters is how fast it spends each service's own budget."
  - text: "The 99 % service, because its SLO is the weaker one"
    why: "A looser SLO means a bigger budget, so the same errors spend it more slowly. At 0.2 % the 99 % service would never run out."
```

## Burn rate: how fast the budget goes

The workbook defines burn rate as how fast, relative to the SLO, the service spends its error budget ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). With an SLO of 99.9 % over 30 days, the budget is 0.1 %. A steady error ratio of 0.1 % spends exactly all of it in 30 days: a burn rate of 1. Twice that error ratio spends it in half the time. So:

- **burn rate** = error ratio ÷ (1 − SLO)
- **time until the budget is gone** = the SLO period ÷ burn rate

The workbook's Table 5-4 gives four points on that line:

| Burn rate | Error rate for a 99.9 % SLO | Time to exhaustion |
|---|---|---|
| 1 | 0.1 % | 30 days |
| 2 | 0.2 % | 15 days |
| 10 | 1 % | 3 days |
| 1,000 | 100 % | 43 minutes |

*Source: Google SRE workbook, [Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), Table 5-4.*

The last row is the one to remember: at 99.9 %, a total outage spends the whole month's budget in 43 minutes. Whatever pages for it has to fire well inside that.

```show
title: The same budget at four speeds
text: "The workbook's Table 5-4: one month's budget at 99.9 %, spent at four burn rates."
simplifies: "Four rows of the workbook's table; the colors are this lesson's reading of them."
scene:
  type: table
  from: "Google SRE workbook, Alerting on SLOs, Table 5-4"
tables:
  "99.9 % over 30 days":
    columns: [burn rate, error rate, "budget gone in"]
    rows:
      - ["1", "0.1 %", "30 days"]
      - ["2", "0.2 %", "15 days"]
      - ["10", "1 %", "3 days"]
      - ["1,000", "100 %", "43 minutes"]
simulate:
  - caption: "Burn rate 1: errors at exactly the SLO's allowance. The budget lasts the whole period, and ends at zero. Nothing to do."
    mark: {"99.9 % over 30 days": {"1": ok}}
  - caption: "Burn rate 2: twice the allowance, gone in 15 days. Someone should look this week: a ticket."
    mark: {"99.9 % over 30 days": {"2": warn}}
  - caption: "Burn rate 10: 1 % of requests failing, gone in 3 days. Soon enough to need a person today."
    mark: {"99.9 % over 30 days": {"10": bad}}
  - caption: "Burn rate 1,000: everything failing. The month's budget is gone in 43 minutes; only a page is fast enough."
    mark: {"99.9 % over 30 days": {"1,000": bad}}
```

```quiz
question: "web1's probes fail at 1 % for a whole day. At 99.9 % over 30 days, how long would the budget last at that rate?"
choices:
  - text: "3 days: 1 % is a burn rate of 10, and 30 days / 10 = 3 days"
    correct: true
    why: "Burn rate = 1 % / 0.1 % = 10; time until the budget is gone = the period / the burn rate. It is Table 5-4's third row."
  - text: "30 days, because the SLO period is 30 days whatever happens"
    why: "30 days is how long the budget lasts at a burn rate of exactly 1. A faster burn spends it sooner."
  - text: "1 % of 30 days, about 7 hours"
    why: "That would be the time if 1 % were the whole budget. The budget is 0.1 %, and 1 % errors spend it in a tenth of the period."
```

```quiz
question: "A burn rate of 1 means what, for web1 at 99.9 % over 30 days?"
choices:
  - text: "Errors at exactly the allowance: the budget ends at zero on the last day, and the SLO is just met"
    correct: true
    why: "A burn rate of 1 is the speed that spends exactly the whole budget in exactly the period. It is fine, but it leaves no room."
  - text: "1 % of the probes are failing"
    why: "A burn rate is relative to the budget. For a 99.9 % SLO, a burn rate of 1 is an error ratio of 0.1 %, not 1 %."
  - text: "The budget is gone"
    why: "Burn rate is a speed, not an amount. The budget left depends on how long the service has burned at what rate."
```

## Four ways to judge an alert

Before comparing rules, the workbook names four things to judge each one by ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). A **significant event** is one that spends a large part of the budget.

- **Precision**: of the alerts that fire, the share about significant events. 100 % means every alert mattered.
- **Recall**: of the significant events, the share that raised an alert. 100 % means none were missed.
- **Detection time**: how long a fault runs before the alert fires. A long one spends budget unseen.
- **Reset time**: how long the alert keeps firing once the fault is over. A long one confuses people, or teaches them to ignore it.

Precision and recall pull against each other, and so do detection time and precision: a rule that fires fast on a short window also fires on short blips. Each of the six options below moves along those trades.

```show
title: One alert rule, four grades
text: "What each of the workbook's four attributes asks of a rule, in this module's words."
simplifies: "The attributes as the workbook defines them; the right column is a plain reading, not the workbook's."
scene:
  type: table
  from: "Google SRE workbook, Alerting on SLOs, Alerting Considerations"
tables:
  "grading a rule":
    columns: [attribute, "asks", "bad when"]
    rows:
      - [precision, "did the alerts matter?", "pages for blips"]
      - [recall, "were faults missed?", "a slow burn never fires"]
      - [detection time, "how fast does it fire?", "the budget is gone first"]
      - [reset time, "how fast does it stop?", "fires hours after the fix"]
simulate:
  - caption: "Precision and recall are about which events alert. A rule that pages for every blip has poor precision; one that ignores slow burns has poor recall."
    mark: {"grading a rule": {precision: info, recall: info}}
  - caption: "Detection time and reset time are about when. A long window is slow to start and slow to stop; a short one is quick at both, and noisy."
    mark: {"grading a rule": {detection time: warn, reset time: warn}}
```

```quiz
question: "A rule pages on every 2-minute blip that spends 0.01 % of the budget, and the team acts on none of them. Which of the four attributes is poor?"
choices:
  - text: "Precision: most of its alerts are about events that don't matter"
    correct: true
    why: "Precision is the share of alerts that were about significant events. A blip that spends 0.01 % of the budget is not significant."
  - text: "Recall: it misses the events that matter"
    why: "Nothing says it misses anything. A rule that fires on everything usually has high recall and poor precision."
  - text: "Reset time: it fires for too long after the fault"
    why: "The blips are short and nothing says the alerts outlast them. The problem is that they fire at all."
```

## From one window to many: the workbook's six options

The workbook builds its recommendation in six steps, for an SLO of 99.9 % over 30 days ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). The numbers below are the workbook's.

1. **Error rate ≥ SLO over a short window.** Alert when the error ratio over the last 10 minutes reaches 0.1 %. Detection is fast, 0.6 seconds for a total outage, and nothing that threatens the SLO is missed. But precision is poor: a 0.1 % error rate for 10 minutes fires while spending only 0.02 % of the budget, and you could get up to 144 alerts a day, act on none, and still meet the SLO.
2. **A longer window.** Alert only when 5 % of the budget is spent, which with the same threshold means a 36-hour window. Precision is better and a total outage is still found in 2 minutes 10 seconds, but the reset time is terrible: after a total outage the alert keeps firing for 36 hours, and long windows are expensive to compute.
3. **A duration (`for:`).** Keep a short window and add `for: 1h`. It looks cheap but the workbook advises against it: a total outage and a 0.2 % error rate both alert after the same hour, by which time the total outage has spent 140 % of the budget; and if the ratio dips below the threshold for a moment the timer starts again, so faults that come and go may never alert. Its example, 5-minute spikes of 100 % errors every 10 minutes, spends 35 % of the budget without one alert.
4. **Burn rate over one window.** Fix the window at one hour and alert when 5 % of the budget is spent in it: a burn rate of 36, so the threshold is 36 × 0.1 %. Precision is good, the window is cheap, detection is good, and the reset time is down to 58 minutes. But recall is low: a burn rate of 35 never fires, though it spends the whole budget in 20.5 hours.
5. **Several burn rates.** Use more than one window and threshold, and send the slower ones as tickets (Table 5-6, below). Fast burns page, slow ones open tickets, nothing significant is missed. But there are more numbers to manage, the three-day window resets slowly, and one big fault fires all three rules at once unless something suppresses the extra notifications.
6. **Multiwindow, multi-burn-rate.** Give every rule a second, short window, and fire only when both are above the threshold. The short window says the budget is *still* being spent, so the alert stops soon after the fault does. This is the workbook's recommended option (Table 5-8, next section).

The workbook's Table 5-6 gives the windows and burn rates for option 5:

| SLO budget consumption | Time window | Burn rate | Notification |
|---|---|---|---|
| 2 % | 1 hour | 14.4 | Page |
| 5 % | 6 hours | 6 | Page |
| 10 % | 3 days | 1 | Ticket |

*Source: Google SRE workbook, [Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), Table 5-6.*

Where do 2 %, 5 % and 10 % come from? The chapter recommends 2 % and 5 % as reasonable starting numbers for paging and 10 % as a good baseline for tickets, and says the right ones depend on the service and on how many pages its on-call engineers already get.

For a busier service, or one where weekends and holidays are covered differently, it suggests the 6-hour rule may be better as a ticket than as a page ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). The numbers are a policy choice about how much budget may go before a person is told, and a team is expected to tune them.

The burn rates follow from the other two columns. As a worked check: the budget consumed by the time the alert fires is the burn rate × the window ÷ the period, so the burn rate is the budget share × the period ÷ the window. With a 30-day period of 720 hours: 2 % × 720 ÷ 1 = 14.4; 5 % × 720 ÷ 6 = 6; 10 % × 720 ÷ 72 = 1; and option 4's 5 % × 720 ÷ 1 = 36.

```show
title: Six rules, each fixing the last
text: "The SRE workbook's six ways to alert on a 99.9 % SLO over 30 days, what each gains and what it still gets wrong."
simplifies: "One line per option; the workbook gives each a table of pros and cons and a figure."
scene:
  type: table
  from: "Google SRE workbook, Alerting on SLOs, options 1 to 6 and Tables 5-1 to 5-9"
tables:
  "six options":
    columns: [option, rule, gains, "still wrong"]
    rows:
      - ["1", "≥ 0.1 % over 10 min", "0.6 s for an outage", "up to 144 alerts a day"]
      - ["2", "≥ 0.1 % over 36 h", "precision: 5 % spent", "fires 36 h after an outage"]
      - ["3", "1 min ratio, for: 1h", "fewer blips", "slow; spikes never fire"]
      - ["4", "burn 36 over 1 h", "5 % spent, cheap, fast", "35x never fires"]
      - ["5", "14.4x, 6x and 1x", "fast pages, slow tickets", "3 alerts at once; slow reset"]
      - ["6", "each with a short window", "stops soon after the fault", "many numbers to manage"]
simulate:
  - caption: "Option 1 is quick and misses nothing, but pages for blips that hardly touch the budget."
    mark: {"six options": {"1": {gains: ok, "still wrong": bad}}}
  - caption: "Options 2 and 3 buy precision with time: a long window that won't stop firing, or a duration that makes every fault wait an hour and misses faults that come and go."
    mark: {"six options": {"2": {"still wrong": bad}, "3": {"still wrong": bad}}}
  - caption: "Option 4 is the idea that the rest builds on: alert on the budget spent, not the error rate. One burn rate alone still misses slow burns."
    mark: {"six options": {"4": {gains: ok, "still wrong": warn}}}
  - caption: "Option 5 adds slower burn rates as tickets, so slow burns are caught too."
    mark: {"six options": {"5": {gains: ok, "still wrong": warn}}}
  - caption: "Option 6 adds a short window to each rule, so an alert stops soon after the fault does. It is the workbook's recommendation, and what Sloth generates."
    mark: {"six options": {"6": ok}}
```

<details class="deeper"><summary>Going deeper: one fault, three alerts, and how to send only one</summary>

Option 5's weak point is that a big fault fires every rule at once: a total outage crosses the 14.4x, the 6x and the 1x thresholds within minutes of each other, and the workbook says you then need alert suppression so the person isn't notified three times for one event ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)).

Sloth reduces the problem before Alertmanager sees it. It doesn't write four alerts; it writes two, each joining its two window pairs with `or`, so the 14.4x and the 6x conditions are one page alert and the 3x and 1x conditions one ticket alert. That still leaves a fast burn firing the page and, a little later, the ticket for the same SLO.

The tool for the rest is Alertmanager's **inhibition**, which `slo-web-alert-design` uses for a different pair, a link down and the alerts it explains. An inhibition rule mutes the alerts that match its `target_matchers` while an alert that matches its `source_matchers` fires, if both have the same values for the labels in `equal` ([Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/)). For the page and the ticket of one SLO, a rule could be:

```yaml
inhibit_rules:
  - source_matchers: ['severity="page"']
    target_matchers: ['severity="ticket"']
    equal: [sloth_id]
```

| Line | Meaning |
|---|---|
| `source_matchers: ['severity="page"']` | while a page fires… |
| `target_matchers: ['severity="ticket"']` | …mute tickets… |
| `equal: [sloth_id]` | …but only for the same SLO: Sloth puts a `sloth_id` label, here `web1-http-availability`, on every rule it writes for one SLO |

This rule is an example, not one the labs load. Without `equal`, any page anywhere would mute every ticket, which is the kind of silence that hides a second problem.

</details>

```quiz
question: "Option 3 adds `for: 1h` to a 1-minute error-ratio rule. Errors run at 100 % for 5 minutes, stop for 5, and repeat all day. Why does it never alert?"
choices:
  - text: "Each time the ratio drops below the threshold, the hour starts again, so the condition is never true for a full hour"
    correct: true
    why: "`for:` needs the condition to hold without a break. The workbook's example of these spikes spends 35 % of the budget without one alert."
  - text: "Because 5-minute spikes are too short for a 1-minute window to see"
    why: "The 1-minute window sees them easily; the ratio is far above the threshold during each spike. It's the duration that resets."
  - text: "Because the spikes cancel out over the hour"
    why: "Nothing cancels: half the time every request fails. The rule simply never sees an unbroken hour of it."
```

```quiz
question: "Option 4 pages at a burn rate of 36 over one hour. Why does the workbook still move on to option 5?"
choices:
  - text: "Its recall is poor: a burn rate of 35 never fires, though it spends the whole budget in under a day"
    correct: true
    why: "One threshold leaves every slower burn unseen. Option 5 adds slower burn rates over longer windows, sent as tickets."
  - text: "Its precision is poor: it pages for blips"
    why: "Its precision is good: it only fires once 5 % of the budget is gone in the hour, and a blip spends far less."
  - text: "Its one-hour window is too expensive to compute"
    why: "The workbook counts a one-hour window as cheap. It is the 36-hour and 3-day windows that cost more."
```

## Multiwindow, multi-burn-rate alerts

The last option adds a short window to every rule. The workbook's guideline is to make the short window one twelfth of the long one; it calls that a good guideline, and the chapter says no more about where the twelfth comes from. It recommends these as the starting point for a 99.9 % SLO:

| Severity | Long window | Short window | Burn rate | Error budget consumed |
|---|---|---|---|---|
| Page | 1 hour | 5 minutes | 14.4 | 2 % |
| Page | 6 hours | 30 minutes | 6 | 5 % |
| Ticket | 3 days | 6 hours | 1 | 10 % |

*Source: Google SRE workbook, [Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), Table 5-8.*

The workbook's example rules for option 6 also add a second ticket rule: a burn rate of 3 over 24 hours, with a 2-hour short window. Sloth generates all four, as the last section shows.

Why the short window helps is easiest to see on the workbook's own example: errors at 15 % for 10 minutes, against a rule with a 1-hour long window and a 5-minute short one.

```show
title: A 10-minute fault against a 1-hour and a 5-minute window
text: "The workbook's Figure 5-6: 15 % errors for 10 minutes, and when each window's average is above the page threshold."
simplifies: "The workbook draws this as two curves; here each window is above the threshold or not, at five moments."
scene:
  type: lanes
  from: "Google SRE workbook, Alerting on SLOs, Figure 5-6 and its text"
  lanes: [{short: "5-min window"}, {long: "1-hour window"}, {alert: "the alert"}]
  slots: [{t0: "0: errors start"}, {t5: "+5 min"}, {t10: "+10: errors stop"}, {t15: "+15 min"}, {t70: "+70 min"}]
simulate:
  - caption: "Errors jump to 15 %. The 5-minute average goes over the threshold at once; the 1-hour average is still mostly the quiet hour before."
    pins: {now: t0}
    mark: {short.t0: {text: above, tone: bad}, long.t0: {text: below, tone: muted}, alert.t0: {text: quiet, tone: muted}}
  - caption: "After 5 minutes the 1-hour average crosses the threshold too. Both windows are above it: the alert fires."
    pins: {now: t5}
    mark: {short.t5: {text: above, tone: bad}, long.t5: {text: above, tone: bad}, alert.t5: {text: firing, tone: bad}}
  - caption: "The errors stop after 10 minutes. Both averages still include them, so the alert keeps firing for now."
    pins: {now: t10}
    mark: {short.t10: {text: above, tone: bad}, long.t10: {text: above, tone: bad}, alert.t10: {text: firing, tone: bad}}
  - caption: "5 minutes later the short window has no errors left in it and drops below the threshold. The rule needs both, so the alert stops."
    pins: {now: t15}
    mark: {short.t15: {text: below, tone: ok}, long.t15: {text: above, tone: warn}, alert.t15: {text: resolved, tone: ok}}
  - caption: "The long window stays above the threshold until about 54 minutes after the errors stopped, 64 after they began. A rule on the long window alone would have kept firing all that time."
    pins: {now: t70}
    mark: {short.t70: {text: below, tone: ok}, long.t70: {text: below, tone: ok}, alert.t70: {text: quiet, tone: muted}}
```

The long window decides **whether** enough budget was spent to matter; the short window decides **whether it is still happening**. Together they give the precision of the long window and roughly the reset time of the short one.

Notice what the generated rules don't have: a `for:` duration. The second window does the job a duration was meant to do in option 3, holding back an alert until enough has happened, without its flaw.

A duration resets each time the ratio dips; a window is an average, so a fault that comes and goes still adds up inside it. The rules Sloth writes for web1 confirm it: neither of the two alerts in the generated file has a `for:` line, so each fires on the first evaluation at which both of a pair's windows are over the threshold.

<details class="deeper"><summary>Going deeper: why the short window resets the alert</summary>

Take the workbook's example, 15 % errors for 10 minutes, against the 1-hour / 5-minute page rule. The threshold for both windows is 14.4 × 0.1 % = 1.44 %.

**Firing.** The 5-minute average is 15 % almost at once, far above 1.44 %. The 1-hour average grows by 15 % ÷ 60 = 0.25 % for every minute of errors, so it crosses 1.44 % after 1.44 ÷ 0.25 = 5.76 minutes. That is the same answer as this lesson's detection formula, 0.001 ÷ 0.15 × 60 minutes × 14.4 = 5.76 minutes; the workbook rounds it to "after 5 minutes". The alert fires then, when both windows are above.

**Holding.** When the errors stop at 10 minutes, both windows still contain them. The 1-hour window has all 10 minutes of errors in it, an average of 15 % × 10 ÷ 60 = 2.5 %, and it keeps them until they start sliding out of its far end, an hour after they began.

**Resetting.** The 5-minute window, though, only ever holds the last 5 minutes. Five minutes after the errors stop, none are left in it and its average is back near zero. The rule is "long window above **and** short window above", so the moment the short window drops, the whole condition is false and the alert resolves. The long window's slow memory can no longer keep it firing.

**Why not reset on the short window alone?** Because then it would also *fire* on the short window alone, and a 5-minute window is option 1 all over again: up to many alerts a day for blips that hardly touch the budget. The long window is what makes the alert mean "2 % of the budget is already gone"; the short one only decides whether it is still going. The workbook gives one twelfth of the long window as a good guideline for the short one, and every pair Sloth generated follows it.

</details>

```quiz
question: "A total outage of web1 ends at 10:10. The page came from the 1-hour / 5-minute rule. About when does the alert resolve?"
choices:
  - text: "Around 10:15, when the 5-minute window no longer holds any errors"
    correct: true
    why: "The rule needs both windows above the threshold. Five minutes after the fault, the short window is clean, so the condition fails even though the 1-hour average is still high."
  - text: "Around 11:10, when the 1-hour window has forgotten the outage"
    why: "That is when a rule on the long window alone would stop. The short window ends the alert about 55 minutes sooner."
  - text: "At 10:10 exactly, as soon as probes succeed again"
    why: "Both windows are averages over the past; they still contain the outage's failures for a while after it ends."
```

```quiz
question: "Why not page on the 5-minute window alone and skip the 1-hour window?"
choices:
  - text: "The 5-minute window crosses the threshold for blips that spend almost no budget; the 1-hour window makes sure 2 % is really gone"
    correct: true
    why: "The long window carries the precision. The short window is there only to show the burn is still going on."
  - text: "Prometheus can't evaluate a 5-minute window often enough"
    why: "It evaluates rules on its own interval, every second in the labs. Speed isn't the problem; noise is."
  - text: "The 5-minute window would miss total outages"
    why: "It catches them fastest of all. What it can't do on its own is tell a real burn from a blip."
```

## Detection time against precision

The workbook gives the time a burn-rate rule takes to fire for a steady error ratio as (1 − SLO) ÷ error ratio × the window × the burn rate. That lets you work out, for any fault, which rule fires first and when. As a worked example, the four rules above (Table 5-8 plus the 24-hour ticket rule) against six steady faults at 99.9 %. The long window decides the time, because the short window, being shorter, crosses first:

| Error ratio | Burn rate | Budget gone in | First rule to fire | Fires after |
|---|---|---|---|---|
| 100 % | 1,000 | 43 minutes | page, 1 h / 5 min | 52 seconds |
| 10 % | 100 | 7.2 hours | page, 1 h / 5 min | 8.6 minutes |
| 2 % | 20 | 36 hours | page, 1 h / 5 min | 43 minutes |
| 1 % | 10 | 3 days | page, 6 h / 30 min | 3.6 hours |
| 0.5 % | 5 | 6 days | ticket, 1 d / 2 h | 14.4 hours |
| 0.2 % | 2 | 15 days | ticket, 3 d / 6 h | 36 hours |

For example, 1 % errors: the 1-hour rule needs a burn rate above 14.4 and never fires; the 6-hour rule fires after 0.001 ÷ 0.01 × 6 hours × 6 = 3.6 hours. The arithmetic assumes the fault starts after a clean window and ignores the scrape and rule evaluation intervals, which add seconds to each time.

Two things stand out. First, the budget already spent when a rule fires is the same whatever the fault: the burn rate × the window ÷ the period, 2 % for the 1-hour rule and 5 % for the 6-hour rule. That is the precision the rule buys: it never fires for less. Second, the price of that precision is paid in detection time on small faults: a 1 % error rate runs 3.6 hours before anyone is paged. That's acceptable only because at that rate the budget lasts 3 days.

```show
title: Six faults, and which rule catches each
text: "A worked example: the four rules Sloth generates for 99.9 % over 30 days, against six steady error ratios."
simplifies: "Steady faults starting from a clean window; scrape and evaluation intervals left out. slo-web-burn measures real times with netem."
scene:
  type: table
  from: "worked example; formula from the SRE workbook, Alerting on SLOs, option 4"
tables:
  "when it fires":
    columns: [errors, burn, "budget gone in", "first rule", "fires after"]
    rows:
      - ["100 %", "1,000", "43 min", "page 1 h / 5 min", "52 s"]
      - ["10 %", "100", "7.2 h", "page 1 h / 5 min", "8.6 min"]
      - ["2 %", "20", "36 h", "page 1 h / 5 min", "43 min"]
      - ["1 %", "10", "3 days", "page 6 h / 30 min", "3.6 h"]
      - ["0.5 %", "5", "6 days", "ticket 1 d / 2 h", "14.4 h"]
      - ["0.2 %", "2", "15 days", "ticket 3 d / 6 h", "36 h"]
simulate:
  - caption: "A total outage pages in under a minute, when 2 % of the budget is gone. There are still 42 minutes of budget left to act in."
    mark: {"when it fires": {"100 %": bad}}
  - caption: "10 % and 2 % errors page through the same 1-hour rule, later the smaller the fault. Each time, 2 % of the budget is spent when it fires."
    mark: {"when it fires": {"10 %": bad, "2 %": bad}}
  - caption: "1 % errors are below the 1-hour rule's 14.4. The 6-hour rule pages after 3.6 hours, with 5 % spent and the budget good for 3 days."
    mark: {"when it fires": {"1 %": warn}}
  - caption: "Slower burns only open tickets, after many hours. The budget lasts days or weeks at those rates, so working hours are soon enough."
    mark: {"when it fires": {"0.5 %": info, "0.2 %": info}}
```

<details class="deeper"><summary>Going deeper: a latency SLO burns the same way</summary>

Nothing in the burn-rate arithmetic is about availability. Any SLI written as good events over valid events has an error ratio, the bad share, and a budget, 1 minus the objective, so the same rules work for it unchanged.

Take the latency SLI of `slo-web-sli`: a probe is good if it succeeded in under 100 ms. Suppose its SLO is 99 % over 30 days, so the budget is 1 % of probes.

When 60 ms of delay on one site's path makes every probe from that site slow, as in that lab's run, and the two sites probe equally often, half of all probes are bad: an error ratio of 50 %, a burn rate of 50 % ÷ 1 % = 50. The 1-hour page rule needs 14.4, so it pages, after 0.01 ÷ 0.5 × 60 minutes × 14.4 = about 17 minutes by the formula above.

What changes is the query that counts. In a Sloth file, an `events` SLI takes two queries, `error_query` and `total_query`, each with `{{.window}}` where the window goes, instead of the `raw` ratio this lesson used ([Sloth: getting-started example](https://github.com/slok/sloth/blob/main/examples/getting-started.yml)). For a service that exports a latency histogram, the errors are the requests above the threshold: the total count minus the count in the bucket at the threshold, for example `le="0.1"` for 100 ms ([Prometheus: histograms and summaries](https://prometheus.io/docs/practices/histograms/)). As always with buckets, there must be one at exactly the threshold.

Two SLOs on one service, availability and latency, give two pairs of alerts. A total outage fails both, so the same fault pages twice unless Alertmanager groups or inhibits one, the subject of `slo-web-alert-design`.

</details>

```quiz
question: "web1's probes fail at 1 % steadily. Why does the 1-hour page rule never fire, even after a day?"
choices:
  - text: "1 % is a burn rate of 10, below the rule's 14.4, however long it lasts"
    correct: true
    why: "A window's average can't rise above the error ratio itself. At 1 %, the 1-hour average settles at 1 %, under the 1.44 % threshold; the 6-hour rule, at 6x, catches it."
  - text: "Its 5-minute window resets it every 5 minutes"
    why: "The short window only stops an alert once errors stop. At a steady 1 % it stays at 1 %, which is also under 1.44 %."
  - text: "Because a steady fault is a ticket, never a page"
    why: "A steady 1 % does page, through the 6-hour / 30-minute rule after 3.6 hours. It just isn't fast enough for the 1-hour rule."
```

```quiz
question: "When the 1-hour / 5-minute page rule fires, how much of the month's budget is already spent, whatever the fault?"
choices:
  - text: "2 %: burn rate 14.4 × 1 hour ÷ 720 hours"
    correct: true
    why: "The rule fires when the 1-hour average reaches 14.4 times the budget rate, and at that moment 14.4 / 720 = 2 % of the budget has gone, for a total outage or a smaller fault alike."
  - text: "It depends on the fault: more for a total outage"
    why: "A total outage reaches the threshold sooner, but it reaches the same threshold. The budget spent at that moment is the same."
  - text: "14.4 %"
    why: "14.4 is a burn rate, a speed. The budget spent is that speed times the window over the period: 2 %."
```

## Low-traffic services, and probes

Burn-rate rules assume enough events that one failure is a small part of a window. The workbook shows what happens without them ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)): a service with 10 requests an hour has an hourly error rate of 10 % after one failed request, which pages at once and spends 13.9 % of a 99.9 % monthly budget; it may fail only seven requests in 30 days.

(The workbook calls that a 1,000x burn rate; by the formula above, 10 % ÷ 0.1 % is 100x, which also spends 13.9 % in one hour. Either way it is far above every threshold.)

Its remedies, in the order it gives them:

- **Generate artificial traffic**: synthetic requests, such as black-box probes, give the rules more events to work with. The catch: if real users fail and the probes don't, the probes' successes hide the users' failures.
- **Combine services**: monitor several small services that share a failure domain as one larger group.
- **Change the service**: make clients retry with exponential backoff and jitter, or add fallback paths, so one failure hurts users less.
- **Lower the SLO or lengthen the window**: a product decision, made with the people who own the service.

Probes are artificial traffic with a rate you choose, so the probe interval and the number of probe sites set how much one failed probe weighs. As a worked example at 99.9 %:

```show
title: How much one failed probe weighs
text: "A worked example: one failed probe against the 1-hour page rule (burn rate 14.4, so an error ratio above 1.44 %), for three probe setups."
simplifies: "Steady probe rates; the 5-minute short window is left out, since one failure already puts it over the threshold in every row."
scene:
  type: table
  from: "worked example; thresholds from the SRE workbook, Alerting on SLOs, Table 5-8"
tables:
  "one failure in an hour":
    columns: [probing, "probes an hour", "1 failure =", "burn", "pages after"]
    rows:
      - ["1 site, every 60 s", "60", "1.67 %", "16.7", "1 failure"]
      - ["2 sites, every 15 s", "480", "0.21 %", "2.1", "7 failures"]
      - ["10 requests an hour", "10", "10 %", "100", "1 failure"]
simulate:
  - caption: "One site probing once a minute: one failed probe is 1.67 % of the hour, above 1.44 %. A single lost packet pages someone."
    mark: {"one failure in an hour": {"1 site, every 60 s": bad}}
  - caption: "Two sites every 15 seconds: 480 probes an hour. One failure is 0.21 %; it takes 7 failures in an hour to page. One lost probe does nothing."
    mark: {"one failure in an hour": {"2 sites, every 15 s": ok}}
  - caption: "The workbook's low-traffic service, for comparison: one failed request in ten pages at once."
    mark: {"one failure in an hour": {"10 requests an hour": bad}}
```

More probes also cost more: the Art of SLOs notes that probe traffic can drown out real traffic if you aren't careful ([The Art of SLOs](https://sre.google/resources/practices-and-processes/art-of-slos/)). In this module's labs, web1 has no users at all, so the probes *are* the traffic, and `slo-web-burn` lets you see one failed probe do nothing.

The workbook also warns about the ends of the scale. With a 90 % SLO, the 2 %-in-one-hour page can never fire, because a total outage spends only 1.4 % of the budget in an hour. With 99.999 %, a total outage spends the month's budget in 26 seconds, less than many systems' collection interval: the only defense is a design where a total outage is very unlikely, such as rolling a change out to a small share of users first.

Two of the workbook's remedies carry warnings worth repeating for a network. Artificial traffic has a cost beyond the load it adds: when real users fail and the probes don't, the probes' successes hide the users' failures. A probe that sends one kind of request from one place can't stand for users who do other things from other places, which is the primer's point about probes and users.

Combining small services into one group has the opposite risk: one of them can fail completely without its failure being a significant share of the group's events, so the workbook advises grouping services that share a failure domain, such as a common backend database, so that they tend to fail together ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)).

```quiz
question: "A small internal service gets about 20 requests an hour. Its team sets a 99.9 % SLO with Sloth's default rules. What will happen?"
choices:
  - text: "One failed request is 5 % of an hour's requests, a burn rate of 50, so a single failure pages"
    correct: true
    why: "1 in 20 is 5 %, and 5 % / 0.1 % = 50, far above 14.4. With so few events, every failure looks like a fast burn."
  - text: "Nothing changes; the rules work the same for any amount of traffic"
    why: "The arithmetic is the same, but with few events the ratio jumps in big steps. One failure is a large share of the window."
  - text: "The rules never fire, because there aren't enough requests to compute a ratio"
    why: "20 requests are enough to compute a ratio. The trouble is that the ratio is too jumpy, not that it is missing."
```

```quiz
question: "To make one failed probe of web1 weigh less, the team doubles the probe rate. What new risk does the workbook point at?"
choices:
  - text: "If real users fail and the probes don't, more successful probes hide more of the users' failures"
    correct: true
    why: "Synthetic traffic is part of the SLI. The more of it there is, the more it decides the ratio, whether or not it is failing the way users are."
  - text: "The burn-rate thresholds must be doubled too"
    why: "Thresholds are about the budget, not the traffic. More probes change how much one failure weighs, not what the rules compare against."
  - text: "The error budget doubles"
    why: "The budget is a share, 0.1 %, of whatever is counted. Twice the probes means twice the allowed failures in number, but the same share."
```

## How Sloth writes the rules

Sloth exists because writing these rules by hand is, in its own documentation's words, hard, error-prone and pure toil. The file this lesson generated for one SLO holds eight SLI rules, seven metadata rules and two alerts.

The project lists what it buys instead: SLO files that are easy to read and declare, rules already known to work, one fix applied to every SLO at once, and the same conventions everywhere, with dashboards that load the SLOs automatically ([Sloth: frequently asked questions](https://sloth.dev/faq/)).

The effect of generating is a second layer: you read rules you didn't write, which is why the rest of this section reads them.

Sloth reads an SLO file and writes Prometheus recording and alerting rules: it doesn't run alerts itself; Prometheus does, from the rules ([Sloth: architecture](https://sloth.dev/introduction/architecture/)). For each SLO it writes three rule groups: **SLI** recording rules (the error ratio over each window), **metadata** recording rules (the objective, the budget, the burn rate, the budget left, for dashboards) and the **alerts**, two of them: a page and a ticket, built the multiwindow, multi-burn-rate way. Its default spec is plain Prometheus YAML, made for a Prometheus without Kubernetes ([Sloth: default spec](https://sloth.dev/specs/default/)).

This is the SLO file this lesson ran through Sloth v0.16.0, on the `monitor` node of `slo-web` (in `/tmp/rd`, apart from that lab's own `/etc/sloth/web1.yml`): web1's availability from blackbox_exporter's probes. Since `probe_success` is 1 or 0 for each probe, its average over a window is the share of probes that succeeded, so one minus it is the error ratio. Sloth's `raw` SLI takes that ratio as it is, with `{{.window}}` where each window goes; an `events` SLI takes an error query and a total query instead.

```yaml
version: "prometheus/v1"
service: "web1"
labels:
  owner: "noc"
slos:
  # HTTP probes of web1 from both sites; 1 failed probe in 1,000 allowed.
  - name: "http-availability"
    objective: 99.9
    description: "Share of blackbox HTTP probes of web1 that succeed."
    sli:
      raw:
        error_ratio_query: 1 - avg(avg_over_time(probe_success{job="blackbox-http"}[{{.window}}]))
    alerting:
      name: Web1HttpAvailability
      labels:
        category: "availability"
      annotations:
        summary: "web1 HTTP probes are failing"
      page_alert:
        labels:
          severity: page
      ticket_alert:
        labels:
          severity: ticket
```

```show
title: One SLO file, three groups of rules
text: "sloth generate on web1's SLO file, on slo-web's monitor node with Sloth's default 30-day windows, then the generated file read with grep and sed."
simplifies: "The log line is cut short (…) and its second line (Plugins loaded) left out; only the rule names and thresholds are shown, from a 181-line file."
scene:
  type: terminal
  host: "root@monitor:/tmp/rd"
  prompt: "$"
  from: "capture, slo-web monitor, 2026-12-25, dispatch-logs/20261224-180958-build-obs-area, sloth v0.16.0"
simulate:
  - caption: "The release binary, v0.16.0, as the image installed it after checking its published sha256."
    run:
      cmd: sloth version
      out: |
        v0.16.0
      hl: {v0.16.0: info}
  - caption: "Generate from the SLO file. It loads its default period windows, 30 days, and writes the rules to out.yml."
    run:
      cmd: sloth generate --no-color -i in/web1.yml -o out.yml
      out: |
        time=… level=info msg="SLO period windows loaded" … window=30d windows=2
      hl: {window=30d: info}
  - caption: "The SLI group: one recording rule per window, the error ratio over 5 minutes up to 3 days, and the 30-day ratio for the budget."
    run:
      cmd: "grep -E '^- name:|record: slo:sli' out.yml"
      out: |
        - name: sloth-slo-sli-recordings-web1-http-availability
          - record: slo:sli_error:ratio_rate5m
          - record: slo:sli_error:ratio_rate30m
          - record: slo:sli_error:ratio_rate1h
          - record: slo:sli_error:ratio_rate2h
          - record: slo:sli_error:ratio_rate6h
          - record: slo:sli_error:ratio_rate1d
          - record: slo:sli_error:ratio_rate3d
          - record: slo:sli_error:ratio_rate30d
        - name: sloth-slo-meta-recordings-web1-http-availability
        - name: sloth-slo-alerts-web1-http-availability
      hl: {"slo:sli_error:ratio_rate5m": info, "slo:sli_error:ratio_rate30d": ok}
  - caption: "Each SLI rule is the file's query with the window filled in."
    run:
      cmd: "grep -A1 'record: slo:sli_error:ratio_rate5m$' out.yml"
      out: |
          - record: slo:sli_error:ratio_rate5m
            expr: (1 - avg(avg_over_time(probe_success{job="blackbox-http"}[5m])))
      hl: {"[5m]": info}
  - caption: "The metadata group: the objective, the budget, the burn rate now and over the period, and the budget left, for the dashboard in slo-web-budget."
    run:
      cmd: "sed -n '76,161p' out.yml | grep -E 'name:|record:|alert:'"
      out: |
        - name: sloth-slo-meta-recordings-web1-http-availability
          - record: slo:objective:ratio
          - record: slo:error_budget:ratio
          - record: slo:time_period:days
          - record: slo:current_burn_rate:ratio
          - record: slo:period_burn_rate:ratio
          - record: slo:period_error_budget_remaining:ratio
          - record: sloth_slo_info
        - name: sloth-slo-alerts-web1-http-availability
          - alert: Web1HttpAvailability
          - alert: Web1HttpAvailability
      hl: {"slo:current_burn_rate:ratio": info, "slo:period_error_budget_remaining:ratio": ok}
  - caption: "The two alerts' conditions, window by window: the burn rate each window must exceed. The first four lines are the page, the last four the ticket."
    run:
      cmd: "grep -oE 'ratio_rate[0-9a-z]+\\{[^}]*\\} > \\([0-9.]+' out.yml | sed -E 's/\\{[^}]*\\}//'"
      out: |
        ratio_rate5m > (14.4
        ratio_rate1h > (14.4
        ratio_rate30m > (6
        ratio_rate6h > (6
        ratio_rate2h > (3
        ratio_rate1d > (3
        ratio_rate6h > (1
        ratio_rate3d > (1
      hl: {"ratio_rate5m > (14.4": bad, "ratio_rate3d > (1": warn}
```

Put side by side with the workbook, the two generated alerts are its option 6 exactly. In each alert, the two windows of a pair are joined with `and` and the two pairs with `or`, as in the workbook's example rules; Sloth labels the first `severity: page` and the second `severity: ticket`, from the SLO file, so Alertmanager can route them apart.

```show
title: Sloth's four conditions against the workbook
text: "The conditions in the two alerts Sloth generated for web1, matched to the SRE workbook's Table 5-8 and its example rules."
simplifies: "The threshold column multiplies each burn rate by web1's budget, 0.001; Sloth writes it as 0.0009999999999999432."
scene:
  type: table
  from: "capture slo-web 2026-12-25 (20261224-180958-build-obs-area); SRE workbook Table 5-8, option 6"
tables:
  "web1's alerts":
    columns: [alert, "long / short", burn rate, "error ratio over", workbook]
    rows:
      - ["page, fast", "1h / 5m", "14.4", "1.44 %", "Table 5-8, 2 %"]
      - ["page, slow", "6h / 30m", "6", "0.6 %", "Table 5-8, 5 %"]
      - ["ticket, fast", "1d / 2h", "3", "0.3 %", "option 6's example rule"]
      - ["ticket, slow", "3d / 6h", "1", "0.1 %", "Table 5-8, 10 %"]
simulate:
  - caption: "The page alert: 14.4x over 1 hour and 5 minutes, or 6x over 6 hours and 30 minutes. Table 5-8's two page rows."
    mark: {"web1's alerts": {"page, fast": bad, "page, slow": bad}}
  - caption: "The ticket alert: 3x over 1 day and 2 hours, from the workbook's example rules, or 1x over 3 days and 6 hours, Table 5-8's ticket row."
    mark: {"web1's alerts": {"ticket, fast": warn, "ticket, slow": warn}}
  - caption: "Every short window is one twelfth of its long window, as the workbook advises: 5 minutes of 1 hour, 30 minutes of 6 hours, 2 hours of 1 day, 6 hours of 3 days."
    mark: {"web1's alerts": {"page, fast": {"long / short": info}, "page, slow": {"long / short": info}, "ticket, fast": {"long / short": info}, "ticket, slow": {"long / short": info}}}
```

Three details of the generated file are worth knowing before `slo-web-budget`:

- **The 30-day ratio is an average of 5-minute ratios.** `slo:sli_error:ratio_rate30d` is `sum_over_time` of the 5-minute rule over 30 days divided by `count_over_time` of it, not one 30-day query. Sloth's documentation says it optimizes long windows this way at some cost in precision, and `--disable-optimized-rules` turns it off ([Sloth: CLI generate](https://sloth.dev/usage/cli/)).
- **Floating point shows.** The objective is written as `vector(0.9990000000000001)` and the budget as `0.0009999999999999432`: 1 − 0.999 as a computer stores it. The difference is far too small to change when an alert fires.
- **The windows can be changed.** The 30-day windows come from a catalog Sloth loads at start; an `AlertWindows` file replaces them, with each window and budget share written out, for other periods such as 7 days ([Sloth: SLO period windows](https://sloth.dev/usage/slo-period-windows/)). A lab can't wait an hour for a page, so `slo-web-budget` uses this to scale the windows down.

<details class="deeper"><summary>Going deeper: reading the page alert's expression</summary>

The page alert's expression, as Sloth wrote it for web1 (capture `slo-web`, dispatch-logs `20261224-180958-build-obs-area`), is two pairs joined by `or`. With the labels shortened to `{…}`, its first pair is:

```text
(
    max(slo:sli_error:ratio_rate5m{…} > (14.4 * 0.0009999999999999432)) without (sloth_window)
    and
    max(slo:sli_error:ratio_rate1h{…} > (14.4 * 0.0009999999999999432)) without (sloth_window)
)
or
( … the same for ratio_rate30m and ratio_rate6h, with 6 … )
```

Each operator has a precise meaning in PromQL ([Prometheus: operators](https://prometheus.io/docs/prometheus/latest/querying/operators/)):

| Part | What it does |
|---|---|
| `slo:sli_error:ratio_rate5m{…} > (14.4 * …)` | a comparison without `bool` is a filter: the series is kept only while it is above the threshold, and is empty otherwise |
| `max(…) without (sloth_window)` | drops the `sloth_window` label, which is `5m` on one side and `1h` on the other; without that the two sides would never have the same labels to match |
| `and` | keeps the left side only where the right side has a series with the same labels: both windows above the threshold |
| `or` | everything from the left, plus what the right adds: either pair is enough |

An alerting rule fires for every series its expression returns, so "returns something" is the whole condition. When the 5-minute ratio drops back under the threshold, the left side of `and` is empty, the pair returns nothing, and if the other pair returns nothing too, the alert resolves. That is the short-window reset, in the query language itself.

</details>

<details class="deeper"><summary>Going deeper: how the budget left is worked out</summary>

The dashboard number in `slo-web-budget`, `slo:period_error_budget_remaining:ratio`, is built from three of the metadata rules in the generated file (same capture as above):

- `slo:error_budget:ratio` is `vector(1-0.9990000000000001)`: 0.1 %, as the computer stores it.
- `slo:period_burn_rate:ratio` is `slo:sli_error:ratio_rate30d` divided by the budget: the burn rate over the whole 30 days.
- `slo:period_error_budget_remaining:ratio` is `1 - slo:period_burn_rate:ratio`.

So the budget left is one minus the burn rate over the period. If the error ratio over the last 30 days is 0.025 %, the period burn rate is 0.25 and 75 % of the budget is left. At exactly 0.1 % it is 0, and above that it goes negative: the SLO is missed, by however much below zero it reads.

Two consequences follow. First, the window is rolling, so the budget comes back as old failures slide out of the 30 days; it is not reset on the first of the month. Second, `slo:current_burn_rate:ratio` is the 5-minute error ratio over the budget, the burn rate *now*, and it is a different number from the period burn rate: an outage an hour ago is a big part of the 30-day ratio and no part of the 5-minute one.

</details>

```quiz
question: "In the generated page alert, why is each comparison wrapped in `max(…) without (sloth_window)` before `and`?"
choices:
  - text: "The 5-minute and 1-hour series carry different sloth_window labels, and `and` only matches series whose labels are the same"
    correct: true
    why: "Dropping sloth_window leaves the SLO's own labels on both sides, so `and` can pair the short window with the long one."
  - text: "To pick the worst of the two windows"
    why: "Each side has one series per SLO, so `max` changes no value here. It is there for the labels it drops."
  - text: "To turn the comparison into 0 or 1"
    why: "That would be the `bool` modifier. Without it, the comparison keeps the series while it is above the threshold and drops it otherwise."
```

```quiz
question: "slo:period_error_budget_remaining:ratio reads 0.4 for web1. What does that mean?"
choices:
  - text: "Over the last 30 days the burn rate was 0.6, so 40 % of the budget is left"
    correct: true
    why: "Sloth computes it as 1 minus the period burn rate. A period burn rate of 0.6 means 60 % of the budget was spent."
  - text: "The budget is burning at 0.4 right now"
    why: "That is slo:current_burn_rate:ratio, from the 5-minute window. The remaining budget is about the whole period."
  - text: "40 % of probes failed this month"
    why: "The budget is only 0.1 % of probes. 40 % failing would put the remaining budget far below zero."
```

## Summary

- Burn rate is the error ratio divided by the error budget. The SLO period divided by the burn rate is how long the budget lasts.
- At 99.9 % over 30 days, a total outage burns at 1,000 and empties the budget in 43 minutes.
- Judge an alert rule by its precision, recall, detection time and reset time. Improving one often costs another.
- One burn rate over one window misses every slower burn, so the workbook uses several: fast burns page, slow burns open tickets.
- In each rule the long window says enough budget was spent to matter, and the short window says it is still being spent. The alert needs both, so it stops soon after the fault does.
- The budget spent when a rule fires is the same for every fault that sets it off: 2 % for the 1-hour page rule and 5 % for the 6-hour one. Smaller faults only take longer to reach it.
- With few events, one failure is a large share of the window and can page by itself. The probe rate and the number of probe sites set how much one failed probe weighs.
- Sloth turns one SLO file into SLI rules, metadata rules and two alerts, whose conditions are the workbook's recommended ones. Prometheus runs them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Error ratio | Bad events over valid events in a window: 1 minus the SLI | Concepts for this lesson |
| Burn rate | How fast the budget is spent, compared with the speed that spends exactly all of it in the period | Burn rate: how fast the budget goes |
| Significant event | An event that spends a large part of the budget | Four ways to judge an alert |
| Precision | The share of alerts that were about significant events | Four ways to judge an alert |
| Recall | The share of significant events that raised an alert | Four ways to judge an alert |
| Detection time | How long a fault runs before the alert fires | Four ways to judge an alert |
| Reset time | How long the alert keeps firing once the fault is over | Four ways to judge an alert |
| Long window | The window that shows enough budget was spent to matter | Multiwindow, multi-burn-rate alerts |
| Short window | The window, one twelfth of the long one, that shows the budget is still being spent | Multiwindow, multi-burn-rate alerts |
| Low-traffic service | A service with so few events that one failure is a large share of a window | Low-traffic services, and probes |
| SLO file | The file Sloth reads: the objective, the SLI's query and the alerts' names and labels | How Sloth writes the rules |
| Metadata rules | Recording rules for dashboards: the objective, the budget, the burn rate and the budget left | How Sloth writes the rules |

## Check your understanding

1. web1's SLO is 99.9 % over 30 days and its probes have been failing at 0.5 % for the last six hours. What is the burn rate, and how long would the budget last at that rate?
2. Why does the workbook advise against `for: 1h` on a short-window error-rate rule? Give one fault it pages too late for and one it never pages for.
3. Using the formula burn rate = budget share × period ÷ window, what burn rate pages when 10 % of a 30-day budget is spent in 6 hours?
4. A 10-minute total outage of web1 ends at 10:10. With the 1-hour / 5-minute page rule, about when does the page stop? And without the short window?
5. One probe host probes web1 every 30 seconds. At 99.9 %, does one failed probe in an hour trip the 1-hour page rule? What would you change, and what does each change cost?
6. In Sloth's generated file, which rule would you graph to show how much of the month's budget is left, and which two rules does the page alert compare to 14.4 × the budget?

## Where you'll see this

- `slo-web-sli`: the SLIs these rules are built on, from probes in two sites.
- `slo-web-budget`: the SLO file, `sloth generate`, every generated rule read and loaded, the budget on a dashboard, and the windows scaled down for a lab.
- `slo-web-burn`: a lever for loss and delay on one path: a heavy fault pages within minutes, a light one only opens a ticket, a blip does nothing.
- `slo-web-alert-design`: routing the page and the ticket apart, and inhibiting the cause alerts behind them.
- `slo-troubleshooting`: three tickets: an SLO that stays green while users wait, a page that never came, and a budget panel that says the budget is gone.

## Implementation notes

- Sloth's release binaries for v0.16.0 are on its [GitHub release page](https://github.com/slok/sloth/releases/tag/v0.16.0), each with a published sha256. PYITE's `pyite/host` image downloads the one for its architecture when the image is built, checks it against that sha256 and installs it as `/usr/local/bin/sloth`; the run above used that binary, with nothing downloaded at run time.
- Sloth also accepts OpenSLO and Kubernetes specs; the Kubernetes one generates `PrometheusRule` objects for the Prometheus Operator ([Sloth: CLI generate](https://sloth.dev/usage/cli/)). The labs use the default spec, which writes plain Prometheus rule files.
- The workbook's advice for many services is not to tune windows and burn rates per service, but to pick one set and apply it to all of them, grouping request types into a few classes with similar targets ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), Alerting at Scale).

## Reference

- [Google SRE workbook: Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/) (Steven Thurgood with Jess Frame, Anthony Lenton, Carmela Quinito, Anton Tolchanov and Nejc Trdin): the chapter's aim, the starting numbers for budget consumption, the six options, Tables 5-4, 5-6 and 5-8, low-traffic services, extreme targets
- [Google SRE workbook: Implementing SLOs](https://sre.google/workbook/implementing-slos/): SLIs as ratios, error budgets
- [The Art of SLOs](https://sre.google/resources/practices-and-processes/art-of-slos/): synthetic clients, their strengths and limits
- [Sloth](https://sloth.dev/) and [slok/sloth on GitHub](https://github.com/slok/sloth): the generator
- [Sloth: architecture](https://sloth.dev/introduction/architecture/): the three rule groups and the four alert conditions
- [Sloth: default spec](https://sloth.dev/specs/default/): the `prometheus/v1` SLO file
- [Sloth: CLI generate](https://sloth.dev/usage/cli/): `sloth generate`, optimized long windows
- [Sloth: SLO period windows](https://sloth.dev/usage/slo-period-windows/): the 30-day and 28-day catalogs, `AlertWindows`
- [blackbox_exporter](https://github.com/prometheus/blackbox_exporter): `probe_success`
- [Sloth: getting-started example](https://github.com/slok/sloth/blob/main/examples/getting-started.yml): an `events` SLI with `error_query` and `total_query`
- [Prometheus: operators](https://prometheus.io/docs/prometheus/latest/querying/operators/): comparison filters, `and`, `or`, `without`
- [Prometheus: histograms and summaries](https://prometheus.io/docs/practices/histograms/): latency SLIs from buckets
- [Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/): inhibition rules
- [Sloth: frequently asked questions](https://sloth.dev/faq/): why Sloth, and what generating the rules buys
- [Sloth](https://sloth.dev/): the project's home page, "Based on Google's SRE book"; the footer names its author
- [Grafana SLO](https://grafana.com/docs/grafana-cloud/alerting-and-irm/slo/): burn rate and error budget on an SLO dashboard, alert rules per SLO (Introduction)
