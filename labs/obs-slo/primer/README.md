# Alerting on what users feel: SLIs, SLOs and error budgets

## Introduction

**The problem.** A network can be full of alerts and still miss the one thing that matters: whether the people using it can do what they came to do. A link goes down, the Border Gateway Protocol (BGP) converges onto the other path, and nobody notices anything. Then on another day every interface is up, every session is Established, and a quarter of the requests to the web server time out because one path drops packets. The first day sends ten alerts and needs none. The second needs one and may send none.

**The answer: start from users.** This module turns that around. You start from what users feel, measure it, agree how good it has to be, and alert only when that agreement is in danger. The words for this come from Google's Site Reliability Engineering (SRE) books, which most tools now follow: a **Service Level Indicator (SLI)** measures the service, a **Service Level Objective (SLO)** is the target for it, and the gap between the target and perfect is an **error budget** you are allowed to spend ([SRE book: Service Level Objectives](https://sre.google/sre-book/service-level-objectives/)).

**Where it came from: site reliability engineering.** Google's SRE practice began in 2003, when Benjamin Treynor Sloss joined the company and was given a "Production Team" of seven engineers to run. He had only ever been a software engineer, so he designed and managed the group the way he would want it to work if he were an SRE himself; the book describes the result as engineers building systems to do work that sysadmins would otherwise do by hand ([SRE book: Introduction](https://sre.google/sre-book/introduction/)).

Google described the practice publicly in *Site Reliability Engineering: How Google Runs Production Systems*, edited by Betsy Beyer, Chris Jones, Jennifer Petoff and Niall Richard Murphy (O'Reilly, 2016), and followed it with *The Site Reliability Workbook* (O'Reilly, 2018), edited by Betsy Beyer, Niall Richard Murphy, David K. Rensin, Kent Kawahara and Stephen Thorne ([Wikipedia: Site reliability engineering](https://en.wikipedia.org/wiki/Site_reliability_engineering)). The first book is a set of essays by members and alumni of Google's SRE organization, closer to conference proceedings than to one author's book, so each chapter cited in this module has its own authors.

**Service level agreements.** The Service Level Agreement (SLA) is a term with an older history: fixed-line telephone operators have used service level agreements since the late 1980s ([Wikipedia: Service-level agreement](https://en.wikipedia.org/wiki/Service-level_agreement)).

**The SRE book's chapters.** The SLO chapter is by Chris Jones, John Wilkes and Niall Murphy, with Cody Smith; its sidebar on Chubby is by Marc Alvidrez ([Service Level Objectives](https://sre.google/sre-book/service-level-objectives/)).

**Symptom-based alerting.** The SRE book's and Prometheus's advice on alerting share a person. The SRE book's monitoring chapter was written by Rob Ewaschuk, and Prometheus's alerting page opens by recommending his essay "My Philosophy on Alerting", which it describes as based on his observations at Google ([Prometheus: alerting practices](https://prometheus.io/docs/practices/alerting/)). Prometheus itself has Google roots too: it was started at SoundCloud in 2012, and its design was influenced by Borgmon, Google's internal monitoring system, which treated time series as the input for alerts ([Wikipedia: Prometheus](https://en.wikipedia.org/wiki/Prometheus_%28software%29)).

**Where it's used today.** The practice has long left Google. The SRE workbook's case-study chapter tells how two very different companies, Evernote and The Home Depot, adopted SLOs, and says that for Google's Customer Reliability Engineering team, which helps Google Cloud customers, almost every customer interaction starts and ends with SLOs ([SLO Engineering Case Studies](https://sre.google/workbook/slo-engineering-case-studies/)). Monitoring products build them in: Google Cloud Monitoring lets you pick SLIs for a service, set SLOs on them and use the error budget they imply ([Google Cloud: SLO monitoring concepts](https://docs.cloud.google.com/stackdriver/docs/solutions/slo-monitoring)), and Grafana SLO shows burn rate, error budget and SLI results on a dashboard, with alert rules for each SLO ([Grafana SLO](https://grafana.com/docs/grafana-cloud/alerting-and-irm/slo/)). With plain Prometheus, a generator such as Sloth writes the rules from an SLO file ([Sloth](https://sloth.dev/)), and this module's labs use it.

**Where this lesson fits.** This reading opens `obs-slo`, the Observability area's sixth module, after `obs-telemetry`, and it tells the module's whole story; the later lessons only recap it. After `slo-reading-burn-rate`, the `slo-web` series builds everything on one small network, in four steps: `slo-web-sli`, `slo-web-budget`, `slo-web-burn` and `slo-web-alert-design`. `slo-troubleshooting` closes the module. This module stops where the page is sent. What happens once a person has it, being on call, running the incident and writing the postmortem, belongs to the IT operations area.

## Before you start

- `auto-observability-alerts`: alerting rules, `for:`, and Alertmanager's routing, grouping, inhibition and silences. This module builds on them and doesn't teach them again.
- `auto-observability-promql`: `rate()`, `sum by`, and recording rules.
- `snmp-primer`: the five signals, and where an active probe fits among them.
- Basic Border Gateway Protocol (BGP): two routers hold a session, whose working state is called Established, and when a link fails BGP can move traffic onto another path.

## The big picture

In this module's labs the service is a web server, `web1`, and the measuring is done by probes: `blackbox_exporter` on two hosts in two sites sends a request to `web1` once a second and reports whether it worked and how long it took ([blackbox_exporter](https://github.com/prometheus/blackbox_exporter)). This lesson has nothing to run. It explains each idea and the arithmetic behind it. The next lesson, `slo-reading-burn-rate`, turns the error budget into alert rules.

```mermaid
flowchart LR
  P["probe1, probe2<br/>blackbox_exporter"] -->|"HTTP, ICMP"| W["web1<br/>the service"]
  P -->|"probe_success<br/>probe_duration_seconds"| PR["Prometheus<br/>SLI = good / valid"]
  PR --> S["SLO and error budget<br/>how much is left"]
  S --> A["alert rules<br/>symptoms only"]
  A --> AM["Alertmanager"]
  AM -->|"urgent"| PG["page"]
  AM -->|"can wait"| TK["ticket"]
  PG -.-> OPS["on-call, incident response<br/>(IT operations)"]
```

The card below follows one probe through the network the labs build, `slo-web`.

Two things about it shape the rest of the module. The request that *asks* for a probe and the probe itself take different roads: Prometheus on `monitor` reaches each probe host over a link of its own, out of band, so a broken path can't stop it from collecting results. The probe, on the other hand, goes the way a user at that site would, through the site's router and r3, so it feels whatever that path does. And because each site has its own path, the two sites can disagree, which is the point of having two.

```show
title: One probe, from a site to a page
text: "slo-web's network: Prometheus on monitor asks each site's blackbox_exporter for a probe of web1 once a second; the probe crosses the site's router and r3."
simplifies: "The monitoring LAN behind r3 and the routers' own exporters are left out, and one GET stands for the TCP handshake and the request. The 60 ms fault is the one slo-web-sli adds on r2."
stage:
  nodes:
    monitor: {at: [60, 150], kind: server, label: "monitor"}
    probe1: {at: [250, 40], kind: host, label: "probe1, site A"}
    probe2: {at: [250, 260], kind: host, label: "probe2, site B"}
    r1: {at: [470, 40], label: r1}
    r2: {at: [470, 260], label: r2}
    r3: {at: [680, 150], label: r3}
    web1: {at: [900, 150], kind: server, label: web1}
  links: [{monitor-probe1: out of band}, {monitor-probe2: out of band}, probe1-r1, probe2-r2, r1-r3, r2-r3, r3-web1]
simulate:
  - caption: "Once a second, Prometheus on monitor asks probe1's blackbox_exporter for one probe of web1. The request goes over the out-of-band link and never touches a router."
    send: [{from: monitor, to: probe1, label: "/probe?target=web1", color: "#1c7ed6"}]
  - caption: "probe1 sends the probe the way a user at site A would: an HTTP GET through r1 and r3 to web1."
    send: [{path: [probe1, r1, r3, web1], label: "GET /", color: "#e8590c"}]
  - caption: "web1 answers and the reply comes back. The probe counts as a success if a 2xx answer arrives within the module's 800 ms timeout."
    send: [{path: [web1, r3, r1, probe1], label: "200 OK", color: "#c2255c"}]
  - caption: "probe1 hands the result to Prometheus as metrics: probe_success 1, and how long the probe took."
    send: [{from: probe1, to: monitor, label: "probe_success 1", color: "#1c7ed6"}]
    ports: {monitor:probe1: {text: "site A: good", tone: ok}}
  - caption: "The same happens at site B, through r2. Each site's probes measure that site's own path to web1."
    send:
      - {path: [probe2, r2, r3, web1], label: "GET /", color: "#e8590c"}
      - {path: [web1, r3, r2, probe2], label: "200 OK", color: "#c2255c"}
    ports: {monitor:probe2: {text: "site B: good", tone: ok}}
  - caption: "In slo-web-sli, 60 ms of delay on r2's link toward r3 made site B's probes average 0.126 s while site A's stayed near 0.004 s, under the SLI's 100 ms threshold. Site B's latency SLI fell to 0; site A's stayed at 1."
    ports: {monitor:probe2: {text: "site B: slow", tone: bad}, r2:r3: {text: "+60 ms", tone: warn}}
  - caption: "Prometheus turns these 1s and 0s into SLIs and compares them with the SLO. Only when the error budget burns too fast does an alert go to Alertmanager, and from there a page to a person."
    ports: {monitor:probe2: {text: "budget burning", tone: bad}}
```

The numbers in the last two steps are measured: they come from a recorded run of `slo-web-sli` (capture `slo-web`, dispatch-logs `20261224-233935-build-obs-area`), where `tc netem`, Linux's tool for adding delay or loss to an interface, added 60 ms to packets leaving r2's link toward r3. A Hypertext Transfer Protocol (HTTP) probe crosses that delay more than once, for the Transmission Control Protocol (TCP) handshake and then for the request, which is why one 60 ms fault turned into probes of about 126 ms.

### Concepts for this lesson

- **SLI (Service Level Indicator).** A number that measures one thing users care about, such as the share of requests that succeed.
- **SLO (Service Level Objective).** The target for an SLI over a period: 99.9 % of probes succeed over 30 days.
- **SLA (Service Level Agreement).** A promise to a customer that includes a consequence, such as a refund, if an SLO is missed.
- **Good event.** One event that went the way users want: a probe that succeeded in time.
- **Valid event.** One event that counts at all. Events that aren't valid are left out of both sides of the ratio.
- **Error budget.** 100 % minus the SLO: how much may go wrong in the period. Failures spend, or **burn**, the budget.
- **Symptom.** What users feel: errors, slowness. **Cause.** Why: a link down, a full disk.
- **Page.** An alert that needs a person now. **Ticket.** An alert that needs a person, but not today.
- **Alert fatigue.** People ignoring alerts because too many of them didn't matter.
- **Runbook.** A short document for one alert: what it means and what to check first.

```quiz
question: "In slo-web, why do the probes run on probe1 and probe2 at the two sites, rather than on monitor, where Prometheus already is?"
choices:
  - text: "A probe has to cross the path a site's users take, or it can't feel what that path does to them"
    correct: true
    why: "probe1's requests go through r1 and r3, probe2's through r2 and r3. A probe sent from monitor would only test monitor's own path to web1."
  - text: "Prometheus can't send HTTP requests, so it needs a separate exporter somewhere"
    why: "It does need blackbox_exporter to make the probe, but that exporter could run on monitor too. Where it runs decides which path it measures."
  - text: "To spread the load: one host can't probe web1 once a second"
    why: "One probe a second is a tiny load. The two hosts are there for their two paths, not for capacity."
```

```quiz
question: "Site B's path to web1 gets 60 ms slower and nothing else changes. Which alert should a person get?"
choices:
  - text: "One about the symptom: site B's probes are too slow, so web1's latency SLO is burning budget"
    correct: true
    why: "Users at site B feel the slowness, and the probes measure exactly that. The cause, on r2's link, is found afterwards from the routers' own data."
  - text: "An interface alert on r2, because that is where the delay is"
    why: "The interface is up and its counters look normal: added delay raises no 'down' alarm. That is why the page has to come from the symptom."
  - text: "None, because site A's probes are still fine"
    why: "The SLI is computed per site in the labs, and site B's users are real users. One healthy site doesn't make the other one's slowness acceptable."
```

## SLI, SLO and SLA: a measure, a target, a promise

The three words are often mixed up, and the SRE book separates them carefully ([Service Level Objectives](https://sre.google/sre-book/service-level-objectives/)):

- An **SLI** is a carefully defined measure of some part of the service users get. Request latency, the error rate and availability are the common ones. Availability is often defined as the share of well-formed requests that succeed.
- An **SLO** is a target value for an SLI: "SLI ≥ target", or a range. It says how it's measured and over which period, for example 99 % of requests answered in under 100 ms.
- An **SLA** is an agreement with users that includes consequences of meeting or missing its SLOs, most often money: a rebate or a penalty. The book's test is to ask what happens if the SLO isn't met. If nothing is written down, it's an SLO, not an SLA.

Two pieces of the book's advice shape everything after this. First, start from what users care about, not from what is easy to measure. Second, have as few SLOs as you can: a handful that you can defend in a discussion about priorities. A router's CPU, its BGP session count and its interface errors are all worth graphing, but none of them is what a user of `web1` feels.

```show
title: Three words, one service
text: "The SLI, SLO and SLA for web1, the service in this module's labs, at the workbook's scale; the labs use 99 % over a 6-hour period (slo-web-budget)."
simplifies: "One availability SLI; the labs add a latency SLI. The SLA row is an example of a contract, not one the labs use."
scene:
  type: table
  from: "definitions from the SRE book, Service Level Objectives; values are this module's examples"
tables:
  "web1":
    columns: [term, "for web1", "if it's missed"]
    rows:
      - [SLI, "share of probes that succeed", "(a measure: never missed)"]
      - [SLO, "99.9 % over 30 days", "spend less, fix more"]
      - [SLA, "99.5 % or a 10 % refund", "the customer is paid"]
simulate:
  - caption: "The SLI is a measurement, nothing more: of all the probes sent to web1, the share that succeeded. Here it comes from blackbox_exporter's probe_success."
    mark: {"web1": {SLI: info}}
  - caption: "The SLO is the team's own target for that number over a period. Missing it has no legal consequence; it means the team stops taking risks and works on reliability."
    mark: {"web1": {SLO: ok}}
  - caption: "An SLA is a contract: if the number falls below what was promised, something is owed. It is usually looser than the SLO, so the team notices long before the customer is owed anything."
    mark: {"web1": {SLA: warn}}
```

The last caption follows the SRE book's own advice: keep a safety margin, an internal SLO tighter than the one you promise outside, so you have room to react before anyone is owed anything.

The SRE book's SLO chapter gives a reason to publish an objective too. Without an explicit SLO, its authors write, users form their own beliefs about how good a service is, and those beliefs can be wrong in either direction: they lean on it more than it deserves, or avoid it because they think it flakier than it is ([Service Level Objectives](https://sre.google/sre-book/service-level-objectives/)).

The chapter's example of over-reliance is Chubby, Google's lock service. Its global instance went down so rarely that other services added dependencies on it as if it never would, and then failed when it did. So SRE makes sure global Chubby meets its SLO without going far beyond it: in a quarter where real failures haven't brought availability below the target, they take it down on purpose, to flush out those dependencies soon after they are added.

The chapter on risk puts the same idea in one line: the availability target is both a minimum and a maximum, because reliability beyond it costs features, cleanup and money that users won't notice ([SRE book: Embracing Risk](https://sre.google/sre-book/embracing-risk/)).

```quiz
question: "web1's team misses its own 99.9 % target this month, but stays above the 99.5 % in the customer's contract. What has happened?"
choices:
  - text: "An SLO was missed and the SLA wasn't: the team owes the customer nothing, but should spend its time on reliability"
    correct: true
    why: "The SLO is the team's internal target with no money attached; the SLA's consequence only starts below 99.5 %. The gap between them is the safety margin."
  - text: "The SLA was broken, because the SLA is the tighter of the two numbers"
    why: "It's the other way round: the SLA is the looser promise, so a team that watches its SLO notices trouble long before the customer is owed anything."
  - text: "The SLI was missed"
    why: "An SLI is a measurement, not a target; it can't be missed. What was missed is the objective set for it."
```

```quiz
question: "A manager suggests a fourth SLO for web1: the CPU of r3 under 50 %. Why does the SRE book's advice argue against it?"
choices:
  - text: "r3's CPU is something users don't feel; an SLO should measure what they do feel"
    correct: true
    why: "Start from what users care about, and keep few SLOs. A busy router CPU belongs on a dashboard, where it can help explain an SLO that is burning."
  - text: "Prometheus can't measure a router's CPU"
    why: "It can, through an exporter on the router. Being easy to measure is exactly the wrong reason to make something an SLO."
  - text: "A CPU SLO would need an SLA first"
    why: "An SLO never needs an SLA. The objection is to what is measured, not to the paperwork."
```

## Good events over valid events

The SRE workbook recommends one shape for every SLI: the number of **good events** divided by the total number of events ([SRE workbook: Implementing SLOs](https://sre.google/workbook/implementing-slos/)). The result runs from 0 % (nothing works) to 100 % (nothing is broken), the SLO is a percentage on the same scale, and the error budget is simply 100 % minus the SLO. Because every SLI has the same three inputs, a numerator, a denominator and a threshold, the same tools can compute every SLI's budget and alerts. That is exactly what Sloth does in `slo-web-budget`.

Google's Art of SLOs workshop calls the denominator **valid events** rather than all events, and gives the reason: an event can be kept from counting against the budget in two ways. It can be counted as good, or it can be left out of the denominator by calling it invalid ([The Art of SLOs, participant handbook](https://sre.google/resources/practices-and-processes/art-of-slos/)). For a web service, validity is usually decided by what was asked for: which host name or path the SLI covers.

With probes, one event is one probe:

- **`probe_success`** is 1 when a probe worked and 0 when it didn't ([blackbox_exporter README](https://github.com/prometheus/blackbox_exporter)). An availability SLI counts the probes with 1 as good.
- **`probe_duration_seconds`** is how long the probe took. A latency SLI counts a probe as good when it succeeded *and* took less than a threshold you choose, such as 300 ms.
- **What isn't valid.** If Prometheus can't scrape a probe host at all, it records `up` as 0 for that target ([Prometheus: jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/)) and gets no `probe_success` sample from it. That probe was never sent, so it counts neither as good nor as bad. Probes you send to a test page, or during a maintenance window you agreed with users, are others you may decide aren't valid.

```show
title: Six probes, five that count
text: "Six probes of web1 in one minute from two sites, and how an availability SLI and a latency SLI count them."
simplifies: "Six probes; the values are made to show the idea. The labs probe once a second and Prometheus does the counting."
scene:
  type: table
  from: "made to show the idea; slo-web-sli measures the real probes"
tables:
  "probes of web1":
    columns: [probe, probe_success, "duration", "availability", "latency < 300 ms"]
    rows:
      - ["probe1 10:00:00", "1", "0.012 s", good, good]
      - ["probe2 10:00:05", "1", "0.410 s", good, bad]
      - ["probe1 10:00:15", "0", "5.000 s", bad, bad]
      - ["probe2 10:00:20", "1", "0.015 s", good, good]
      - ["probe1 10:00:30", "1", "0.011 s", good, good]
      - ["probe2 10:00:35", "(no scrape)", "", "not valid", "not valid"]
simulate:
  - caption: "Three probes succeeded quickly: good for both SLIs."
    mark: {"probes of web1": {"probe1 10:00:00": ok, "probe2 10:00:20": ok, "probe1 10:00:30": ok}}
  - caption: "One probe failed: it ran into its timeout. It is bad for availability and for latency."
    mark: {"probes of web1": {"probe1 10:00:15": bad}}
  - caption: "One probe succeeded but took 410 ms: good for availability, bad for latency. The same event can be good for one SLI and bad for another."
    mark: {"probes of web1": {"probe2 10:00:05": {availability: ok, "latency < 300 ms": bad}}}
  - caption: "Prometheus couldn't scrape probe2 once, so there is no probe to count. It isn't good and it isn't bad: it isn't valid."
    mark: {"probes of web1": {"probe2 10:00:35": muted}}
  - caption: "Availability: 4 good of 5 valid = 80 %. Latency: 3 good of 5 valid = 60 %. A real SLI counts thousands of probes, so one failure moves it far less."
```

A probe is not a user. It sends one kind of request from one place, and it can succeed while real users fail, or the other way round. The Art of SLOs lists both sides: a synthetic client can measure a whole multi-step journey from outside your network, but it only approximates what users do, covering every case is hard, and a high target needs frequent probes. Two probe sites on two paths, as in this module's labs, already catch a failure that one site can't see.

The SRE workbook lists four places an SLI can be measured, each closer to the user than the last and each with its own blind spot ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)):

- **The application server's own logs** miss every request that never reached it.
- **A load balancer's metrics** sit closer to the user.
- **A black-box prober**, which is what `blackbox_exporter` is, tests the service from outside, as a user would, but may miss a problem that only some users have.
- **Instrumenting the client**, a browser or an app, comes closest to what users really get, at the price of changing the client's code and building somewhere to collect what it reports.

The labs use probes because web1 has no real users to measure; a production service usually combines a prober with one of the others.

<details class="deeper"><summary>Going deeper: counting requests, or counting good minutes</summary>

There are two ways to turn "how good was it" into one number, and they give different answers for the same month.

**Request-based (also called event-based).** Count good events and divide by valid events, as above. The SRE book calls this aggregate availability and gives the example of a service with 2.5 million requests a day and a daily target of 99.99 %: it may fail 250 requests and still meet it. Google prefers it for services spread over many places, because such a service is almost never entirely up or entirely down: some share of its traffic is usually served somewhere, and counting requests captures what users saw ([SRE book: Embracing Risk](https://sre.google/sre-book/embracing-risk/)).

**Time-based (also called windows-based).** Cut the period into short intervals, call each one good or bad, and count good intervals over all intervals. The same chapter's time-based version is uptime: 99.99 % over a year allows 52.56 minutes of downtime. Google Cloud's SLO monitoring offers both kinds and works one example: 1-minute intervals over a rolling 30 days are 43,200 intervals, and a 99 % goal allows 432 bad minutes.

It also names the costs. A windows-based SLO can hide bursts, since a minute in which everything failed counts the same as a minute with one error too many, and a quiet minute weighs as much as a busy one. A target written on a percentile ("the 95th-percentile latency under 100 ms") can only be windows-based, because a percentile belongs to an interval, not to one request ([Google Cloud: SLO monitoring concepts](https://docs.cloud.google.com/stackdriver/docs/solutions/slo-monitoring)).

**Where the labs sit.** A probe runs once a second whatever the traffic, so in `slo-web` one probe stands for one second of time. Counting good probes and counting good seconds become the same thing, and the busy-minute problem can't arise. A real service, with traffic that rises and falls through the day, has to choose.

</details>

<details class="deeper"><summary>Going deeper: a latency SLI from a histogram</summary>

The labs' latency SLI is built from `probe_duration_seconds`, a gauge: one number per probe. `slo-web-sli` turns each duration into 1 or 0 with `probe_duration_seconds < bool 0.1` (under 100 ms or not) and averages those over a minute. A service that measures its own requests usually doesn't export one number per request. It exports a **histogram**: a set of counters, one per bucket, each counting the requests that took at most that long (`le`, "less or equal").

A latency SLI then needs no percentile at all: it is the share of requests in the bucket at the threshold. Prometheus's documentation gives the query for "95 % of requests within 300 ms" ([Prometheus: histograms and summaries](https://prometheus.io/docs/practices/histograms/)):

```promql
sum by (job) (rate(http_request_duration_seconds_bucket{le="0.3"}[5m]))
/
sum by (job) (rate(http_request_duration_seconds_count[5m]))
```

| Part | What it is |
|---|---|
| `http_request_duration_seconds_bucket{le="0.3"}` | the counter of requests that took 0.3 s or less |
| `http_request_duration_seconds_count` | the counter of all requests |
| `rate(…[5m])` | how fast each counter grew over the last 5 minutes, per second |
| `sum by (job)` | added up over every instance of the service |

Good events over valid events, again: the numerator is the fast requests, the denominator all of them. Two cautions from the same page. The query only works if a bucket boundary sits exactly at the threshold: with no `le="0.3"` bucket there is nothing to read, and the page notes the result is quietly incomplete if only some instances have that bucket. And counters from many instances can be added before dividing, which is why a histogram suits an SLI better than a summary, whose precomputed quantiles can't be averaged across instances.

One threshold rarely tells the whole story. The SRE workbook suggests several, such as 90 % of requests faster than 100 ms and 99 % faster than 400 ms, one for the typical request and one for the slow tail ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)). Each is its own SLI, with its own bucket.

</details>

```quiz
question: "Prometheus fails to scrape probe2 for one minute, so it has no probe_success samples from site B in that minute. What does that minute do to web1's availability SLI?"
choices:
  - text: "Nothing: no probe was recorded, so there is nothing to count as good or bad"
    correct: true
    why: "Probes that never happened aren't valid events and stay out of both sides of the ratio. A missing scrape is a monitoring problem, and the `up` series shows it."
  - text: "It counts as one minute of failed probes, so the SLI falls"
    why: "Only probes that ran and failed are bad events. Counting a missing scrape as failure would page people for a broken monitoring link, not for web1."
  - text: "It counts as good, because no failure was seen"
    why: "Counting it as good would hide a real outage that happened to fall in the gap. Leaving it out of the denominator is the neutral choice."
```

```quiz
question: "A probe of web1 succeeds in 0.410 s. The latency SLI's threshold is 300 ms. How does this one probe count?"
choices:
  - text: "Good for availability, bad for latency"
    correct: true
    why: "Each SLI has its own definition of good. The probe got its answer, so it is available; it took longer than 300 ms, so it is slow."
  - text: "Bad for both, because a slow answer is a failed answer"
    why: "Availability asks only whether a 2xx answer arrived within the timeout. Folding slowness into availability would make the two SLIs say the same thing."
  - text: "Not valid for latency, because it was too slow to measure"
    why: "It was measured: 0.410 s. Not valid is kept for events that shouldn't count at all, such as a probe that was never sent."
```

## The error budget: what you are allowed to spend

An SLO below 100 % is a decision that some failure is acceptable. The SRE book's argument is that 100 % is the wrong target for almost everything: users can't tell 99.999 % from 100 %, because their own Wi-Fi, their provider and their laptop fail far more often than that. The error budget is what's left: one minus the availability target ([SRE book: Introduction](https://sre.google/sre-book/introduction/)). A team can spend it on anything, a risky change, a maintenance window, a failure nobody planned, as long as it doesn't overspend.

The budget exists to settle an argument. The SRE book's introduction, by Benjamin Treynor Sloss, describes the usual split between developers, who want to launch, and operators, who want nothing to change once it works. Neither can say so plainly, so it turns into what he calls trench warfare: the operators add launch reviews that check for every problem that ever caused an outage, and the developers learn to ship as "flag flips" and incremental updates that skip the review.

He names the conflict as one between the pace of innovation and product stability, and the error budget as the way SRE resolves it ([SRE book: Introduction](https://sre.google/sre-book/introduction/)). Once both sides agree a number, the goal is no longer zero outages but spending the budget on as many launches as it allows. An outage becomes an expected cost of change that both teams manage, not a failure one side blames on the other.

The effect is that the number now carries weight, because the budget gates launches. If the SLI measures the wrong thing, or the SLO is set without the people who own the product, the budget can freeze launches over problems users don't feel, or let through ones they do. The book's own caution points the same way: choosing targets isn't a purely technical activity, because of the product and business implications ([SRE book: Service Level Objectives](https://sre.google/sre-book/service-level-objectives/)).

As a worked example, take web1's SLO of 99.9 % over 30 days:

- **As time:** 0.1 % of 30 days is 30 × 24 × 60 × 0.001 = **43.2 minutes** of total outage. (The SRE workbook's own table, in the next lesson, rounds this to 43 minutes.)
- **As probes:** suppose each of the two probe hosts probes web1 every 15 seconds. That is 2 × 4 × 60 × 24 × 30 = **345,600** probes in 30 days, and the budget is 0.1 % of them: about **345 failed probes**.
- **One incident:** one site's path drops everything for 20 minutes. That site's 4 probes a minute fail for 20 minutes: 80 failed probes, about **23 %** of the month's budget, while the other site's probes keep succeeding.

The workbook gives its own example the same way: a 99.9 % SLO with 3 million requests in four weeks allows 3,000 errors, and one outage that causes 1,500 of them costs half the budget ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)).

```show
title: A month's budget, spent incident by incident
text: "web1's error budget at 99.9 % over 30 days, counted in failed probes, as two incidents spend it."
simplifies: "A worked example: 15-second probes from two sites, two made-up incidents. slo-web-budget draws the real budget from Prometheus."
scene:
  type: table
  from: "worked example; the budget shape follows the SRE workbook, Implementing SLOs"
tables:
  "budget, 30 days":
    columns: [item, probes, "share of budget"]
    rows:
      - ["valid probes in 30 days", "345,600", ""]
      - ["allowed failures (0.1 %)", "345", "100 %"]
simulate:
  - caption: "Two sites, a probe every 15 seconds each: 345,600 probes in 30 days. At 99.9 %, 345 of them may fail."
    mark: {"budget, 30 days": {"allowed failures (0.1 %)": ok}}
  - caption: "Day 4: one site's path drops everything for 20 minutes. 80 probes fail, about 23 % of the budget."
    tables: {"budget, 30 days": {set: [["day 4: one site, 20 min", "80", "23 %"], ["left", "265", "77 %"]]}}
    mark: {"budget, 30 days": {"day 4: one site, 20 min": warn}}
  - caption: "Day 19: web1 itself is down for 25 minutes, so both sites fail: 200 probes, 58 % of the budget."
    tables: {"budget, 30 days": {set: [["day 19: both sites, 25 min", "200", "58 %"], ["left", "65", "19 %"]]}}
    mark: {"budget, 30 days": {"day 19: both sites, 25 min": bad}}
  - caption: "19 % is left for the last 11 days. That is the point of a budget: it tells the team, with a number, to slow down risky changes now."
    mark: {"budget, 30 days": {"left": warn}}
```

What the team does when the budget runs low is written down in advance, in an **error budget policy** that the people who build the service, the people who run it and the people who decide what it should do have all agreed to: for example, no new features until the service is back within its SLO ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)). The budget is only useful if someone has agreed to act on it.

<details class="deeper"><summary>Going deeper: what an error budget policy says</summary>

The SRE workbook prints a whole example policy, written for a made-up game service with daily backend releases and weekly app releases ([SRE workbook: Example Error Budget Policy](https://sre.google/workbook/error-budget-policy/)). Its parts are a good checklist for any policy, a network's included.

| Part | In the workbook's example |
|---|---|
| Goals | protect users from repeated SLO misses; give the team a reason to balance reliability against features |
| Non-goal | the policy is not a punishment for missing an SLO |
| SLO miss | if the budget is used up over the last four weeks, every change and release stops except fixes for the most urgent (P0) issues and security fixes, until the service is back within its SLO |
| When reliability work is required | the overspend came from a code bug or a procedural mistake, a postmortem found a hard dependency that could be softened, or errors were filed in the wrong category and so never spent budget |
| When feature work may go on | the outage came from a company-wide network problem, or from another team's service that has frozen its own releases, or the budget was spent by users outside the SLO (load testers, penetration testers) |
| Outage policy | one incident that spends more than 20 % of four weeks' budget gets a postmortem with at least one P0 action item; one class of outage that spends more than 20 % in a quarter gets a P0 item in the next quarter's plan |
| Escalation | a disagreement about the calculation or the action goes to the chief technology officer |

Two lines in it matter for a network team. First, the excused list: a "company-wide networking problem" lets the service team keep shipping. From the network team's side, that is the same budget being spent by *their* changes, which is why a network can usefully have SLOs of its own, on paths between sites, which the section "Measuring a path, not a service" below takes up.

Second, the background the workbook gives for why a freeze works at all: changes cause roughly 70 % of outages, so slowing changes is the most direct way to stop spending.

In the primer's own worked example, the 20-minute incident on day 4 cost 23 % of the month's budget. Under the workbook's outage policy, that alone would earn a postmortem with a P0 action item.

</details>

```quiz
question: "web1's SLO is 99.9 % over 30 days, probed by two sites every 15 seconds. web1 itself is down for 10 minutes. About how much of the month's budget is gone?"
choices:
  - text: "About 23 %: 80 failed probes of the 345 allowed"
    correct: true
    why: "Both sites probe 4 times a minute, so 10 minutes of total outage fail 2 × 4 × 10 = 80 probes. 80 of 345 is about 23 %."
  - text: "About 12 %, because only half the probes go to web1 from each site"
    why: "Every probe from both sites goes to web1. When web1 itself is down, both sites fail, not one."
  - text: "Under 1 %, because 10 minutes is a tiny part of 30 days"
    why: "The budget is only 0.1 % of the month, 43.2 minutes. Ten minutes of total outage is almost a quarter of it."
```

```quiz
question: "By day 20, web1 has 5 % of its month's budget left. What is the budget for, at that point?"
choices:
  - text: "A signal, agreed in advance in the error budget policy, to slow risky changes and work on reliability"
    correct: true
    why: "The number only matters because the teams agreed what it triggers. The workbook's example freezes all but urgent and security changes once the budget is gone."
  - text: "A reason to page someone at once"
    why: "A small budget left is not an emergency in itself; pages come from how fast the budget burns now, which the next lesson turns into rules."
  - text: "Nothing yet: the budget only matters at the end of the month"
    why: "The workbook's window is rolling, and a team that waits for day 30 has no room left to act. The budget is meant to change decisions before it runs out."
```

## Alert on what users feel, not on every cause

The SRE book asks two questions of a monitoring system: what's broken, and why? The "what" is the **symptom**, the "why" is the **cause** ([SRE book: Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)). Its examples include "my responses are slow" as a symptom whose cause might be partial packet loss from a damaged cable.

Prometheus's own advice says the same: have as few alerts as possible, alert on symptoms tied to users' pain rather than trying to catch every way that pain could be caused, and page on errors and latency once, as high up the stack as you can ([Prometheus: alerting practices](https://prometheus.io/docs/practices/alerting/)).

In a network this matters more than anywhere, because a network is built to survive its own causes. Redundant links, a second path, BGP and Open Shortest Path First (OSPF) reconverging: they exist so that a link failure is not something users feel. Paging someone for every link that goes down pages them for the network doing its job. The book's other point is the reverse: a failure the network can't route around, such as loss on the only path left, may raise no "down" alarm at all, while users fail.

Black-box monitoring, which a probe is, is symptom-oriented: it sees that the service doesn't work right now, not why. That is what you want from a page. White-box monitoring (interface counters, BGP state, logs) tells you why, and belongs on the dashboards and in the runbook the person reads after the page ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)).

```show
title: A cause that hurts nobody, and a symptom with no cause in sight
text: "web1 behind r3, probes from two sites, as in slo-web. First a link fails and nobody feels it; then a path loses packets and nothing is down."
simplifies: "slo-web's routers and probe sites, plus an r1–r2 link that slo-web doesn't have, so the first failure has a path to move onto; monitor and its out-of-band links are left out."
stage:
  nodes:
    probe1: {at: [60, 60], kind: host, label: probe1}
    r1: {at: [270, 60], label: r1}
    r3: {at: [480, 160], label: r3}
    web1: {at: [690, 160], kind: server, label: web1}
    r2: {at: [270, 260], label: r2}
    probe2: {at: [60, 260], kind: host, label: probe2}
  links: [probe1-r1, probe2-r2, {r1-r2: extra link}, r1-r3, r2-r3, r3-web1]
simulate:
  - caption: "Normal: probe1's probes go r1–r3, probe2's go r2–r3. Every probe succeeds."
    send:
      - {path: [probe1, r1, r3, web1], label: "probe", color: "#2b8a3e"}
      - {path: [probe2, r2, r3, web1], label: "probe", color: "#2b8a3e"}
  - caption: "The r1–r3 link fails. Interface and BGP alerts fire on r1 and r3: these are causes."
    links: {r1:r3: down}
    send:
      - {path: [r1, r2], label: "link down", color: "#c92a2a"}
  - caption: "BGP moves probe1's traffic onto r1–r2–r3. The probes still succeed: users feel nothing, the SLI doesn't move, and nobody should be paged. A ticket to repair the link is enough."
    links: {r1:r3: down}
    send:
      - {path: [probe1, r1, r2, r3, web1], label: "probe", color: "#2b8a3e"}
      - {path: [probe2, r2, r3, web1], label: "probe", color: "#2b8a3e"}
  - caption: "Another day: every link is up, but r2–r3 drops a share of its packets. No interface is down, no session drops, no cause alert fires."
    send:
      - {path: [probe2, r2, r3, web1], label: "probe", color: "#2b8a3e"}
      - {path: [probe2, r2, r3], label: "probe", color: "#c92a2a", drop: "lost on r2–r3"}
  - caption: "probe2's probes start failing: a symptom users on that path feel too. The SLI falls, the budget burns, and this is what pages. The cause is found afterwards, from the counters and the logs."
    send:
      - {path: [probe1, r1, r3, web1], label: "probe", color: "#2b8a3e"}
      - {path: [probe2, r2, r3], label: "probe", color: "#c92a2a", drop: "timed out"}
```

There is one honest exception. The SRE book allows a cause-based page when the cause is very definite and very close to hurting users, such as a disk that will be full within the hour. And in a multilayer system, one team's symptom is another team's cause: a slow database is a symptom for the database team and a cause for the web team ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)).

```quiz
question: "In the card, the r1–r3 link fails and BGP moves probe1's traffic onto r1–r2–r3 within seconds. Every probe keeps succeeding. Should the link failure page someone?"
choices:
  - text: "No: users feel nothing, so it becomes a ticket to repair the link"
    correct: true
    why: "The network did what it was built for. The link still needs fixing, since there is no spare path now, but that can wait for working hours."
  - text: "Yes, because a link down is always urgent"
    why: "A link down is a cause. Paging for every cause that redundancy absorbs pages people for the network doing its job, and teaches them to ignore pages."
  - text: "No, and it needs no alert at all, since nothing went wrong"
    why: "Something did go wrong: the network lost its redundancy. A ticket makes sure the link is repaired before a second failure hurts users."
```

```quiz
question: "r2–r3 drops 10 % of packets. Every interface is up and every BGP session is Established. Why does a probe-based SLI notice this when the cause alerts don't?"
choices:
  - text: "Probes measure the result users get, so they fail when packets are lost, whatever the reason"
    correct: true
    why: "Black-box monitoring sees the symptom directly. The cause alerts are each written for one known way of failing, and a lossy link that stays up matches none of them."
  - text: "Probes are sent more often than interface counters are read"
    why: "Frequency isn't the difference. The interface would report up however often it was read: loss doesn't take a link down."
  - text: "BGP sessions ignore loss"
    why: "A BGP session can survive moderate loss because TCP resends what was lost; that is exactly why its state says nothing about what users see."
```

## Measuring a path, not a service

Everything so far measures web1 as a site's users see it. The network team often needs a different answer: not "does web1 work from site B?" but "is the path between site B and the data center as good as it should be, for every application that uses it?" A voice call, a file copy and a web page all cross the same path and suffer from it in different ways.

The three properties of a path that decide how they suffer are **delay** (how long a packet takes), **delay variation**, often called **jitter** (how much that time changes from packet to packet), and **loss** (the share of packets that never arrive).

These are causes for the web team and symptoms for the network team, the multilayer point the SRE book makes above. A wide area network (WAN) team can set objectives on them too: delay under some number between two sites, loss under some share. They are measured the same way, by sending traffic and timing it, but with probes built for a path rather than for an application.

**Delay, one way or round trip.** A round trip needs only one clock: the sender notes when the probe left and when the answer came back. One-way delay needs a clock at each end, and the two clocks must agree. The One-Way Active Measurement Protocol (OWAMP) names good time sources for that, such as the Global Positioning System (GPS) and Network Time Protocol (NTP) servers at stratum 1 (Request for Comments (RFC) [4656 §1](https://www.rfc-editor.org/rfc/rfc4656.html#section-1)). Without them, a round trip can't tell you which direction is slow.

**Delay variation.** RFC 3393 defines IP packet delay variation as the difference between the one-way delays of two packets of the same stream, and avoids the word jitter on purpose, because different groups use it to mean different things ([RFC 3393 §1.1](https://www.rfc-editor.org/rfc/rfc3393.html#section-1.1)).

**Which packet you measure with matters.** The IP Performance Metrics (IPPM) framework warns that the value of a metric depends on the type of packet used to measure it: packets to well-known TCP ports and to unreserved User Datagram Protocol (UDP) ports can get different results, especially through firewalls ([RFC 2330 §13](https://www.rfc-editor.org/rfc/rfc2330.html#section-13)). A path that passes pings may not pass the application.

### A ping mesh with blackbox_exporter

The labs' probe hosts already have an `icmp` module next to `http_2xx`: each Internet Control Message Protocol (ICMP) probe sends **one** echo request and succeeds if the matching reply arrives within the module's timeout, 800 ms in the labs. Besides `probe_success`, it reports `probe_icmp_duration_seconds` in three phases, `resolve` (looking up the name), `setup` and `rtt`, the round trip ([blackbox_exporter: prober/icmp.go](https://github.com/prometheus/blackbox_exporter/blob/master/prober/icmp.go)). In `slo-web-sli` both sites probe web1 this way, once a second.

Why the prober sits at the site rather than on web1: Prometheus's guide to this design, the multi-target exporter pattern, says it is used when an exporter can't run on the target, as with network gear, or when what you want is the distance, such as the latency and reachability of a site from a particular point outside your network ([Prometheus: the multi-target exporter pattern](https://prometheus.io/docs/guides/multi-target-exporter/)). A ping mesh is the second case on purpose: each probe host is the point the distance is measured from.

A **ping mesh** points the same prober from every site at every other site. With N sites that is N × (N − 1) probes in each round: 12 for 4 sites, 90 for 10. From the results, Prometheus can give each pair of sites its three numbers:

- **Delay:** `probe_icmp_duration_seconds{phase="rtt"}`, one round trip per probe.
- **Variation:** how much those round trips spread over a window, for example `stddev_over_time(probe_icmp_duration_seconds{phase="rtt"}[5m])` ([Prometheus: functions](https://prometheus.io/docs/prometheus/latest/querying/functions/)). This is the variation of round trips, not RFC 3393's one-way variation.
- **Loss:** `1 - avg_over_time(probe_success{job="blackbox-icmp"}[5m])`, the share of probes with no reply in time. At one probe a second, 5 minutes hold 300 probes, so the smallest loss it can show is one in 300, about 0.33 %. A reply that comes after the timeout counts as lost.

It is cheap, open source and needs nothing at the far end except a host that answers echo requests, which every host must do ([RFC 1122 §3.2.2.6](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2.6)). That last point is also its blind spot: the operating system answers the ping, so web1 can reply to every echo request while its web server is stopped.

Ping has a second weakness as a delay measurement, which the IPPM working group's round-trip delay metric points out: the answering side is part of the measurement. A router may not handle an ICMP request in its fast path, and load on whatever answers adds uncertainty, so a ping's round trip has to be read with those in mind ([RFC 2681 §2.6](https://www.rfc-editor.org/rfc/rfc2681.html#section-2.6)). TWAMP, below, adds timestamps taken at the reflector so that its processing delay can be accounted for.

### TWAMP and STAMP

The **Two-Way Active Measurement Protocol (TWAMP)**, RFC 5357, is built for exactly this job ([RFC 5357](https://www.rfc-editor.org/rfc/rfc5357.html)). It builds on OWAMP and splits the work into four roles. A **Control-Client** asks a **Server** over TCP port 862 to set up a test session; a **Session-Sender** then sends UDP test packets, and a **Session-Reflector** sends each one back.

The reflector writes two times into the packet it returns, when it received the packet and when it sent the answer, and copies the sender's own sequence number and timestamp. The sender can then subtract the time the packet spent inside the reflector, so a slow reflector doesn't look like a slow path, and needs no clock agreement for the round trip.

RFC 5357's Appendix I describes **TWAMP Light**, in which the reflector is set up by other means and the control protocol isn't used.

The **Simple Two-way Active Measurement Protocol (STAMP)**, RFC 8762 (2020), is a simpler successor ([RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html)). Its test packets go to UDP port 862 by default and, unauthenticated, work with TWAMP Light reflectors (§4.6). Its reflector can be **stateless**, copying the sender's sequence number, in which case only round-trip loss can be measured, or **stateful**, adding a sequence number of its own, which lets the sender tell loss on the way out from loss on the way back.

TWAMP and STAMP still measure test packets, not the application: a UDP test stream can be fine while TCP to port 80 is filtered. They need a reflector at every far end. And their one-way numbers are only as good as the two ends' clocks, which is why a TWAMP test packet carries an error estimate for each side's clock.

```show
title: Three probes of one path, and what each one misses
text: "Site B's path to web1, measured three ways: the HTTP probe the SLIs use, the ICMP probe next to it, and a TWAMP or STAMP session."
simplifies: "One line per method; the 0.126 s is slo-web-sli's measured HTTP probe time with 60 ms added on r2, the rest is from the RFCs and blackbox_exporter's source."
scene:
  type: table
  from: "capture slo-web 20261224-233935-build-obs-area; RFC 5357, RFC 8762, blackbox_exporter icmp.go"
tables:
  "site B to web1":
    columns: [probe, sends, measures, misses]
    rows:
      - ["HTTP (http_2xx)", "a TCP connection and a GET", "what a user gets", "path or server: which?"]
      - ["ICMP (icmp)", "one echo request", "round trip to the host", "the application"]
      - ["TWAMP / STAMP", "a stream of UDP tests", "delay, variation, loss", "the application"]
  "a ping mesh":
    columns: [sites, "probes per round"]
    rows:
      - ["2", "2"]
      - ["4", "12"]
      - ["10", "90"]
simulate:
  - caption: "The HTTP probe is what the SLIs use: it measures what a user at site B gets. With 60 ms added on r2 it took about 0.126 s, because a TCP handshake and a request each cross the delay."
    mark: {"site B to web1": {"HTTP (http_2xx)": {measures: ok, misses: warn}}}
  - caption: "But a slow answer could be the path or web1 itself; the HTTP probe can't say which. The ICMP probe asks only the path and web1's kernel: one echo, one round trip."
    mark: {"site B to web1": {"ICMP (icmp)": {measures: ok}}}
  - caption: "web1's operating system answers the echo, not its web server. A stopped web server leaves the pings green, so the ICMP probe can't be the SLI."
    mark: {"site B to web1": {"ICMP (icmp)": {misses: bad}}}
  - caption: "A ping mesh probes every site from every other site: N × (N − 1) probes a round, 12 for four sites. Each pair gets its round-trip delay, its variation and its loss."
    mark: {"a ping mesh": {"4": info}}
  - caption: "TWAMP or STAMP send a stream of timestamped UDP tests to a reflector. The reflector's own time is subtracted, and with synchronized clocks, or a stateful STAMP reflector for loss, each direction is measured on its own."
    mark: {"site B to web1": {"TWAMP / STAMP": {measures: ok}}}
  - caption: "Neither path probe sees the application. That's why the network team's path numbers sit next to the SLO, not in place of it: one says the path is healthy, the other says users are."
    mark: {"site B to web1": {"TWAMP / STAMP": {misses: warn}, "ICMP (icmp)": {misses: warn}}}
```

The three don't compete; they answer different questions. When web1's SLO burns at site B, the path numbers for site B say at once whether to look at the network or at the server, which is what the runbook's "which site? which path?" asks. When a path's delay creeps up and no SLO moves, that is a ticket for the WAN team, before it becomes a page for anyone.

<details class="deeper"><summary>Going deeper: the four timestamps in a TWAMP test</summary>

A TWAMP test packet, in its unauthenticated form, carries these fields when it comes back from the reflector ([RFC 5357 §4.2.1](https://www.rfc-editor.org/rfc/rfc5357.html#section-4.2.1)):

| Field | Written by | What it holds |
|---|---|---|
| Sender Sequence Number | the sender, copied back | which test packet this was, to count losses |
| Sender Timestamp | the sender, copied back | when the sender sent it (call it T1) |
| Receive Timestamp | the reflector | when the reflector received it (T2) |
| Timestamp | the reflector | when the reflector sent it back (T3) |
| Sequence Number | the reflector | the reflector's own count |
| Sender TTL | the reflector | the Time to Live (TTL) the test packet arrived with |
| Error Estimate, Sender Error Estimate | each side | how good its clock is, and whether it is synchronized to an outside source |

The sender adds the fourth time itself, when the answer arrives (T4). Then:

- **Round trip without the reflector:** (T4 − T1) − (T3 − T2). Only differences on the same clock appear, so the two clocks don't need to agree. For example, T4 − T1 of 64 ms with the reflector holding the packet for 1 ms gives a round trip of 63 ms.
- **One way, there:** T2 − T1. **One way, back:** T4 − T3. Each subtracts one clock from the other, so an offset of 5 ms between the clocks is a 5 ms error in each. That is what the Error Estimate fields are for: OWAMP defines the same field, with a bit that says whether the clock is synchronized to Coordinated Universal Time (UTC) from an outside source ([RFC 4656 §4.1.2](https://www.rfc-editor.org/rfc/rfc4656.html#section-4.1.2)).
- **Sender TTL:** compared with the TTL the sender set, it gives the number of hops the test crossed on the way out, so a route change that adds a hop shows up even when the delay hardly moves.

STAMP's unauthenticated test packets are designed to work with TWAMP Light, so a STAMP sender can use a TWAMP Light reflector and the other way round ([RFC 8762 §4.6](https://www.rfc-editor.org/rfc/rfc8762.html#section-4.6)).

</details>

<details class="deeper"><summary>Going deeper: where OWAMP, TWAMP and STAMP came from</summary>

The three protocols came out of the Internet Engineering Task Force (IETF) one after another, each written to fix what the last one left open.

**OWAMP, 2006.** The IPPM working group had already defined what one-way delay and loss *are*, and several measurement platforms collected them, but there was no standard way to start a test stream between two of them and swap the packets. OWAMP's authors, Stanislav Shalunov, Benjamin Teitelbaum, Jeff W. Boote and Matthew J. Zekauskas of Internet2, with Anatoly Karp of the University of Wisconsin-Madison, also saw affordable time sources such as GPS putting accurate clocks within reach of ordinary hosts.

Their stated hope was open OWAMP servers everywhere, so that one-way delay would be as commonplace to measure as a ping's round trip ([RFC 4656 §1](https://www.rfc-editor.org/rfc/rfc4656.html#section-1)).

**Hard to spot, on purpose.** OWAMP's design goals include being hard to detect and manipulate: its test traffic is a stream of UDP packets on negotiated ports, with potentially nothing fixed in them, and an encrypted mode makes it impossible to alter a timestamp undetectably. The RFC's stated reason is that being hard to detect makes interference more difficult for intermediaries in the middle of the network. Among the attacks its security features are meant to prevent, it lists ones that give test streams special treatment or falsify timestamps ([RFC 4656 §1](https://www.rfc-editor.org/rfc/rfc4656.html#section-1)).

**TWAMP, 2008.** OWAMP measures one way only. RFC 5357, by Kaynam Hedayat (Brix Networks), Roman M. Krzanowski (Verizon), Al Morton (AT&T Labs), Kiho Yum (Juniper Networks) and Jozef Z. Babiarz (Nortel Networks), added the round trip, noting that two-way measurement is common precisely because it needs no clock agreement and only an echo at the far end. The most common echo was ping, whose issues RFC 2681 documents. TWAMP reuses OWAMP's methodology and architecture and has the reflector apply timestamps of its own, so that processing delay can be accounted for ([RFC 5357 §1](https://www.rfc-editor.org/rfc/rfc5357.html#section-1)).

**STAMP, 2020.** TWAMP Light, the control-free variant in RFC 5357's appendix, had several independent implementations in deployment, but the Broadband Forum's work on measuring from the network edge to customer equipment found that they are hard to make interoperate, because RFC 5357 hadn't specified it sufficiently. RFC 8762, by Greg Mirsky and Guo Jun (ZTE Corp.), Henrik Nydell (Accedian Networks) and Richard Foote (Nokia), defines STAMP, citing interest in a more straightforward mechanism with deterministic behavior and an inherent separation of control from test functions ([RFC 8762 §1](https://www.rfc-editor.org/rfc/rfc8762.html#section-1)).

</details>

```quiz
question: "web1 answers every ICMP probe from site B in about 1 ms, but site B's HTTP probes all fail. What can you conclude?"
choices:
  - text: "The path from site B to web1 is fine; the problem is in what the HTTP probe needs beyond it, such as the web server or a filter on TCP"
    correct: true
    why: "The echo reply shows packets cross the path and web1's kernel answers. The HTTP probe needs a TCP connection and the web server too, and a path can pass one packet type and not another."
  - text: "The HTTP probes are wrong, since the ICMP probes prove web1 is up"
    why: "web1's operating system answers pings even with its web server stopped. Users want the web page, so the HTTP probe is the one that measures what they feel."
  - text: "The path is losing packets"
    why: "Then the ICMP probes would fail too, at least some of them. Fast, steady echo replies say the path is delivering."
```

```quiz
question: "You want to know whether the delay between site A and site B is on the way out or on the way back. What does that measurement need?"
choices:
  - text: "Clocks at both ends that agree, because one-way delay subtracts one end's clock from the other's"
    correct: true
    why: "A one-way time is the far end's receive time minus the near end's send time. Any offset between the clocks lands directly in the result, which is why OWAMP and TWAMP carry an error estimate."
  - text: "A ping mesh: probing in both directions shows each direction's delay"
    why: "Each ping is still a round trip. Probing A to B and B to A gives two round trips of the same path, not the two directions separately."
  - text: "Nothing special: TWAMP measures each direction on its own wherever it runs"
    why: "TWAMP's round trip needs no clock agreement, but its one-way numbers do. Without synchronized clocks, only the round trip is trustworthy."
```

## Page, ticket, or neither

The SRE book says monitoring should produce only three kinds of output ([SRE book: Introduction](https://sre.google/sre-book/introduction/)):

- **Alerts (pages):** a person must act now, because something is happening or about to.
- **Tickets:** a person must act, but not now. If someone acts within a few days, no harm is done.
- **Logging:** nobody needs to read it unless something else sends them there.

Email that someone has to read to decide whether it matters is not on the list. The book's view is that software should do the deciding, and people should be told only when they need to act. Before you make an alert a page, the book's monitoring chapter suggests asking: is it urgent, can I act on it, are users being hurt now or very soon, could it safely wait until morning, and is someone else already being paged for the same thing ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/))?

```show
title: Four alerts, sorted
text: "Alerts the slo-web network can raise, and where each one belongs."
simplifies: "Four alerts; the labs build the real rules and their routes in slo-web-burn and slo-web-alert-design."
scene:
  type: table
  from: "sorting questions from the SRE book, Monitoring Distributed Systems; alerts are this module's"
tables:
  "where it goes":
    columns: [alert, "users hurt?", "urgent?", goes to]
    rows:
      - ["web1 budget burning fast", "yes, now", "yes", page]
      - ["web1 budget burning slowly", "a few", "days", ticket]
      - ["r1–r3 link down, rerouted", "no", "no", ticket]
      - ["r3 CPU at 70 %", "no", "no", "dashboard"]
simulate:
  - caption: "The budget is burning fast: users are failing now and the budget will be gone in hours. A person must act now: a page."
    mark: {"where it goes": {"web1 budget burning fast": bad}}
  - caption: "The budget is burning slowly: a few users fail, and at this rate it lasts days. Someone must look, in working hours: a ticket."
    mark: {"where it goes": {"web1 budget burning slowly": warn}}
  - caption: "The link is down but traffic moved: no user is hurt, and the network now has no spare path. Repair it soon: a ticket, not a page."
    mark: {"where it goes": {"r1–r3 link down, rerouted": warn}}
  - caption: "A busy CPU hurts nobody and needs nothing from anyone yet. It belongs on a dashboard, where it helps explain a page if one comes."
    mark: {"where it goes": {"r3 CPU at 70 %": muted}}
```

Burn-rate alerts make this split for you: a fast burn pages, a slow burn opens a ticket. How fast is fast is the subject of the next lesson.

```quiz
question: "Every night at 02:00 an alert fires because a backup job fills r3's log disk to 85 %, and the on-call engineer always runs the same cleanup command. What does the SRE book say this alert should become?"
choices:
  - text: "Automation: a page with a scripted response should be done by software, not a person"
    correct: true
    why: "A page should need real thought. When the response never changes, the system can run it, and nobody needs to be woken."
  - text: "A page, because a full disk is a definite cause close to hurting users"
    why: "That exception is for a disk that will really be full soon. Here the fix is known and routine, so a person adds nothing."
  - text: "An email to the team, so someone can read it in the morning"
    why: "Email that someone must read to decide whether it matters isn't one of the book's three outputs. If it needs action, it's a ticket or automation."
```

```quiz
question: "web1's budget is burning at a rate that would use it up in about ten days. Page or ticket?"
choices:
  - text: "A ticket: someone must act, but acting within working hours does no harm"
    correct: true
    why: "Users are hurt a little, and the budget lasts days at this rate. That is the book's definition of a ticket."
  - text: "A page: any burn above the SLO's allowance is urgent"
    why: "Urgency comes from how soon the budget runs out. Ten days leaves plenty of time to look in the morning."
  - text: "Neither: as long as budget is left, nothing is wrong"
    why: "A burn that empties the budget in ten days will miss the SLO if nobody acts. It needs a person, just not tonight."
```

## Alert fatigue: why fewer pages are safer

A page interrupts someone's work, their evening, or their sleep. The SRE book's warning is that when pages come too often, people start to second-guess them, skim them, or ignore them, and sometimes miss the real one hidden in the noise ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)). It holds that every page should be actionable, need real thought rather than a scripted response, and be about something new. A page with a scripted response should be automated instead.

The same book counts the load: when monitoring is badly set up it is a common cause of overload for the people on call, and it gives measurable goals such as fewer than two paging events per shift ([SRE book: Being On-Call](https://sre.google/sre-book/being-on-call/)). Low-priority alerts every hour wear people down until the serious ones get less attention than they need.

```show
title: One night, two ways to alert
text: "The same night on the slo-web network: a link flaps three times and is rerouted each time, then one path loses packets for real."
simplifies: "Made to show the idea; slo-web-alert-design measures how many pages one failure really sends."
scene:
  type: lanes
  from: "made to show the idea; slo-web-alert-design counts the real pages"
  lanes: [{link: "link alerts"}, {bgp: "BGP alerts"}, {slo: "SLO alert"}]
  slots: [{h23: "23:10 flap"}, {h01: "01:40 flap"}, {h03: "03:05 flap"}, {h04: "04:20 loss"}]
simulate:
  - caption: "Cause alerts page for every flap: link down and BGP down, three times, while every probe succeeded. Six pages, no user hurt."
    pins: {now: h03}
    mark: {link.h23: {text: page, tone: bad}, bgp.h23: {text: page, tone: bad}, link.h01: {text: page, tone: bad}, bgp.h01: {text: page, tone: bad}, link.h03: {text: page, tone: bad}, bgp.h03: {text: page, tone: bad}}
  - caption: "At 04:20 the real problem starts: loss on one path, with no link down and no session lost. The cause alerts are silent; the person on call has learned to sleep through their pager anyway."
    pins: {now: h04}
    mark: {link.h04: {text: silent, tone: muted}, bgp.h04: {text: silent, tone: muted}}
  - caption: "Alerting on the symptom instead: the flaps become tickets, which can wait for the morning, and the SLO alert pages once, at 04:20, for the failure users feel."
    mark: {link.h23: {text: ticket, tone: warn}, bgp.h23: {text: ticket, tone: warn}, link.h01: {text: ticket, tone: warn}, bgp.h01: {text: ticket, tone: warn}, link.h03: {text: ticket, tone: warn}, bgp.h03: {text: ticket, tone: warn}, slo.h04: {text: page, tone: bad}}
```

Grouping and inhibition in Alertmanager, which you met in `auto-observability-alerts`, are the other half: when one failure raises several alerts, they should reach the person as one page. `slo-web-alert-design` builds that tree.

```quiz
question: "In the card's night, why is the 04:20 page more likely to be noticed when the flaps are tickets?"
choices:
  - text: "Because it is the only page of the night, and every page so far has mattered, so the engineer has no reason to doubt it"
    correct: true
    why: "Trust in pages comes from their precision. Six pages for flaps that hurt nobody teach people to sleep through the pager."
  - text: "Because tickets block pages until they are closed"
    why: "Tickets and pages are independent. The difference is what the engineer has learned to expect from the pager."
  - text: "Because the SLO alert is louder than the link alerts"
    why: "Every page arrives the same way. What changes is how many arrive that didn't need anyone."
```

## Runbooks: what the page should say

The person who gets a page at 04:20 needs to know quickly what it means and what to check first. Google's SRE teams write this down in advance in **playbooks**, which most teams today call **runbooks**, and the SRE book reports that doing so gave roughly a threefold improvement in time to repair over working it out on the spot ([SRE book: Introduction](https://sre.google/sre-book/introduction/)). A runbook isn't a script to follow blindly, which would be a page that should be automated, but the first steps and the places to look.

The usual way to connect the two is an annotation on the alerting rule that holds the runbook's address. Prometheus's documentation names runbook links as one use of a rule's annotations ([Prometheus: alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)), and every alert carries its annotations through Alertmanager to the receiver, as you saw in the webhook payload in `auto-observability-alerts`. The kube-prometheus project puts a `runbook_url` annotation on every alert it ships, and each of its runbooks has the same four sections: Meaning, Impact, Diagnosis and Mitigation ([kube-prometheus runbooks](https://runbooks.prometheus-operator.dev/)).

```show
title: What an SLO page carries
text: "The page rule Sloth generated for web1's SLO (the file in slo-reading-burn-rate), and the runbook its link would open."
simplifies: "The generated rule's expression, its sloth_severity label and its title annotation are left out; the runbook_url and the runbook's contents are examples of what you'd add, not generated."
scene:
  type: table
  from: "capture slo-web 2026-12-25 (20261224-180958-build-obs-area); runbooks: kube-prometheus"
tables:
  "the page":
    columns: [field, value]
    rows:
      - ["alert", Web1HttpAvailability]
      - ["label: severity", page]
      - ["label: category", availability]
      - ["annotation: summary", "web1 HTTP probes are failing"]
  "the runbook":
    columns: [section, "for web1"]
    rows:
      - [Meaning, "probes of web1 fail too often"]
      - [Impact, "users of web1 see errors"]
      - [Diagnosis, "which site? which path?"]
      - [Mitigation, "move traffic off the bad path"]
simulate:
  - caption: "The alert's name and severity come from the SLO file. severity: page is what Alertmanager routes on, to the people on call."
    mark: {"the page": {"label: severity": bad, alert: info}}
  - caption: "The summary says what users feel, in words: web1's probes are failing. It doesn't guess at a cause."
    mark: {"the page": {"annotation: summary": info}}
  - caption: "You add one more annotation, runbook_url, pointing at the runbook for this alert."
    tables: {"the page": {set: [["annotation: runbook_url", "runbooks/web1-availability"]]}}
    mark: {"the page": {"annotation: runbook_url": ok}}
  - caption: "The runbook says what the alert means and who is hurt, then where to look first: which probe site fails, and which path it uses. The causes are found from there."
    mark: {"the runbook": {Meaning: info, Impact: info, Diagnosis: ok, Mitigation: ok}}
```

A good runbook changes with the network. When a page fires and the runbook didn't help, fixing the runbook is part of fixing the problem.

```quiz
question: "The page for web1 fires at 04:20. Which first step belongs in its runbook?"
choices:
  - text: "Find which probe site is failing, and which path that site's probes take"
    correct: true
    why: "The page is a symptom. The runbook's job is to point at where to look first; with two sites on two paths, the failing site narrows the cause down at once."
  - text: "Restart web1"
    why: "That is a guess at a cause and may not help at all; if the path is losing packets, web1 is fine. A fixed action that always works should be automated, not written down."
  - text: "Nothing: the alert's summary already says what is wrong"
    why: "The summary says what users feel, web1's probes are failing, on purpose without guessing why. Finding why is what the runbook helps with."
```

## Summary

- An SLI measures the service, an SLO is the target for that measure over a period, and an SLA is a promise that costs something when it's broken.
- Write an SLI as good events over valid events. An event that isn't valid stays out of both sides of the ratio.
- The error budget is 100 % minus the SLO. At 99.9 % over 30 days it is 43.2 minutes of total outage, and it only helps if the teams agreed in advance what a low budget triggers.
- Page on symptoms users feel. A cause that redundancy absorbs, such as a link that fails and is routed around, becomes a ticket.
- A probe measures the path from where it stands, with the one kind of request it sends. Two sites on two paths can disagree, and that is useful.
- Path measurements (a ping mesh, TWAMP or STAMP) say whether the path is healthy, not whether the application is. One-way delay needs clocks that agree; a round trip doesn't.
- Every alert is a page (act now), a ticket (act within days) or only a log. Too many pages teach people to ignore the one that matters.
- A runbook gives the person who is paged the meaning of the alert and the first places to look, linked from the alert's annotations.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SLI | A number that measures one thing users care about | SLI, SLO and SLA: a measure, a target, a promise |
| SLO | The target for an SLI over a period | SLI, SLO and SLA: a measure, a target, a promise |
| SLA | An agreement with users that includes consequences if its SLOs are missed | SLI, SLO and SLA: a measure, a target, a promise |
| Good event | An event that went the way users want | Good events over valid events |
| Valid event | An event that counts at all, in the denominator of the SLI | Good events over valid events |
| Error budget | 100 % minus the SLO: how much may go wrong in the period | The error budget: what you are allowed to spend |
| Error budget policy | What the teams have agreed to do when the budget runs low | The error budget: what you are allowed to spend |
| Symptom, cause | What is broken, as users feel it, and why it is broken | Alert on what users feel, not on every cause |
| Delay variation (jitter) | How much the delay changes from packet to packet | Measuring a path, not a service |
| Ping mesh | Probes from every site to every other site, giving each pair its delay, variation and loss | A ping mesh with blackbox_exporter |
| Alert fatigue | People ignoring alerts because too many of them didn't matter | Alert fatigue: why fewer pages are safer |
| Runbook | A short document for one alert: what it means and what to check first | Runbooks: what the page should say |

## Check your understanding

1. A contract says web1 will be available 99.5 % of each month or the customer gets a refund. The team's own target is 99.9 %. Which is the SLA and which is the SLO, and why is the SLO the tighter of the two?
2. An SLI counts HTTP probes of web1. Name one probe that is bad, and one that shouldn't count at all. Where does each go in the ratio?
3. web1's SLO is 99.5 % over 30 days. How many minutes of total outage is the budget? With two sites probing every 15 seconds, how many failed probes is it?
4. A link between two routers goes down at night and BGP reroutes in a second. Should anyone be paged? What should the alert become instead?
5. Every interface and BGP session is up, but users on one site see timeouts. Which signal sees it first, and why does no cause alert fire?
6. A team gets nine pages a night and acts on one. Give two changes that would make the real page more likely to be noticed.

## Where you'll see this

- `slo-reading-burn-rate`: how fast the budget is being spent, and the multiwindow, multi-burn-rate rules that page on it.
- `slo-web-sli`: blackbox_exporter probing web1 from two sites; availability and latency SLIs in PromQL, and the two sites disagreeing.
- `slo-web-budget`: the SLO as a file, Sloth's generated rules, and the budget on a dashboard.
- `slo-web-burn`: a heavy fault that pages, a light one that only opens a ticket, and a blip that does nothing.
- `slo-web-alert-design`: one failure, one page: routes, grouping, inhibition and a runbook link on every alert.
- `slo-troubleshooting`: three tickets: an SLO that stays green while users wait, a page that never came, and a budget panel that says the budget is gone.

## Implementation notes

- The labs' Prometheus scrapes `blackbox_exporter`'s `/probe` endpoint with the target and the module as parameters, as the [blackbox_exporter README](https://github.com/prometheus/blackbox_exporter) shows; each scrape is one probe. The README also suggests `probe_duration_seconds / probe_timeout_seconds` to see how much of a probe's timeout is used.
- The SRE workbook recommends a rolling window of a whole number of weeks, so every window holds the same number of weekends; it finds four weeks a good general choice ([Implementing SLOs](https://sre.google/workbook/implementing-slos/)). Sloth's default period is 30 days, and it also ships 28 days ([Sloth: SLO period windows](https://sloth.dev/usage/slo-period-windows/)).

## Reference

- [Google SRE book: Service Level Objectives](https://sre.google/sre-book/service-level-objectives/) (Chris Jones, John Wilkes and Niall Murphy with Cody Smith): SLI, SLO and SLA, choosing targets, why publish an SLO, the global Chubby planned outage
- [Google SRE book: Introduction](https://sre.google/sre-book/introduction/) (Benjamin Treynor Sloss): SRE's start at Google in 2003, the structural conflict between developers and operators that the error budget resolves, error budgets, the three kinds of monitoring output, playbooks
- [Google SRE book: Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/) (Rob Ewaschuk): symptoms against causes, black-box and white-box, what should page
- [Google SRE book: Being On-Call](https://sre.google/sre-book/being-on-call/): operational overload and alert fatigue
- [Google SRE workbook: Implementing SLOs](https://sre.google/workbook/implementing-slos/): good events over total events, error budget policies, windows
- [The Art of SLOs](https://sre.google/resources/practices-and-processes/art-of-slos/): workshop handbook; good events over valid events
- [Prometheus: alerting practices](https://prometheus.io/docs/practices/alerting/): alert on symptoms, page once per stack; based on Rob Ewaschuk's "My Philosophy on Alerting"
- [Prometheus: alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): labels and annotations on alerts
- [Prometheus: jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/): the `up` series
- [blackbox_exporter](https://github.com/prometheus/blackbox_exporter): probers, `probe_success`, `probe_duration_seconds`
- [kube-prometheus runbooks](https://runbooks.prometheus-operator.dev/): one runbook per alert, linked by `runbook_url`
- [Google SRE book: Embracing Risk](https://sre.google/sre-book/embracing-risk/) (Marc Alvidrez): time-based and aggregate (request-based) availability; the target as both a minimum and a maximum
- [Google SRE workbook: Example Error Budget Policy](https://sre.google/workbook/error-budget-policy/): SLO miss, outage and escalation policies
- [Google Cloud: SLO monitoring concepts](https://docs.cloud.google.com/stackdriver/docs/solutions/slo-monitoring): request-based and windows-based SLOs
- [Prometheus: histograms and summaries](https://prometheus.io/docs/practices/histograms/): a latency SLI from a bucket, and why a bucket must sit at the threshold
- [Prometheus: query functions](https://prometheus.io/docs/prometheus/latest/querying/functions/): `avg_over_time`, `stddev_over_time`
- [blackbox_exporter: prober/icmp.go](https://github.com/prometheus/blackbox_exporter/blob/master/prober/icmp.go): one echo request per probe, `probe_icmp_duration_seconds`
- [RFC 5357](https://www.rfc-editor.org/rfc/rfc5357.html): Two-Way Active Measurement Protocol (TWAMP), October 2008, its roles, test packets and TWAMP Light; §1 for why it was added to OWAMP, and the authors' addresses
- [RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html): Simple Two-way Active Measurement Protocol (STAMP), March 2020; §1 for why TWAMP Light needed a fuller specification, and the authors' addresses
- [RFC 4656](https://www.rfc-editor.org/rfc/rfc4656.html): One-Way Active Measurement Protocol (OWAMP), September 2006; §1 for its motivation, design goals and authors, §4.1.2 for clocks and error estimates
- [RFC 3393](https://www.rfc-editor.org/rfc/rfc3393.html): IP packet delay variation, and why it avoids the word jitter
- [RFC 2330 §13](https://www.rfc-editor.org/rfc/rfc2330.html#section-13): IPPM framework; a metric depends on the packet type used to measure it
- [RFC 1122 §3.2.2.6](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2.6): every host answers ICMP echo requests
- [RFC 2681 §2.6](https://www.rfc-editor.org/rfc/rfc2681.html#section-2.6): IPPM round-trip delay metric; the uncertainties of ping as a measurement
- [Prometheus: the multi-target exporter pattern](https://prometheus.io/docs/guides/multi-target-exporter/): why blackbox_exporter probes from a point of its own
- [Google SRE book: Preface](https://sre.google/sre-book/preface/): the book as essays by members and alumni of Google SRE
- [Wikipedia: Site reliability engineering](https://en.wikipedia.org/wiki/Site_reliability_engineering): history, and the editors and years of the SRE book (2016) and workbook (2018)
- [Google SRE books](https://sre.google/books/): the editors of the SRE book and the workbook, as Google lists them
- [Wikipedia: Service-level agreement](https://en.wikipedia.org/wiki/Service-level_agreement): SLAs at fixed-line telecom operators since the late 1980s
- [Wikipedia: Prometheus (software)](https://en.wikipedia.org/wiki/Prometheus_%28software%29): started at SoundCloud in 2012, influenced by Google's Borgmon
- [Google SRE workbook: SLO Engineering Case Studies](https://sre.google/workbook/slo-engineering-case-studies/) (Ben McCormack and William Bonnell, with others): SLOs at Evernote and The Home Depot, and in Google's Customer Reliability Engineering work (Introduction)
- [Grafana SLO](https://grafana.com/docs/grafana-cloud/alerting-and-irm/slo/): an SLO product with burn rate, error budget and SLI results on a dashboard, and alert rules per SLO (Introduction)
- [Sloth](https://sloth.dev/): a Prometheus SLO generator, based on Google's SRE book (Introduction)
