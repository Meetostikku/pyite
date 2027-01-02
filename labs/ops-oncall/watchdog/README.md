# When paging itself breaks: the watchdog and silences

## Introduction

**Where this lab picks up.** `oncall-primer` tells where on-call came from, and the `oncall-shift` series
(`oncall-shift-route`, `oncall-shift-escalate`, `oncall-shift-fatigue`) built Copperleaf's routes, escalation
and counts. All of that assumes the pages are still being sent. This lab is about the two ways they stop: by
accident and on purpose.

**The problem.** A paging system is a chain of programs, and a broken link doesn't announce itself. When
alerting stops, nothing arrives, and nothing arriving is also what a good night looks like. The opposite risk is
deliberate: a **silence** in Alertmanager keeps a planned change from waking anyone, and a silence left in place
too long, or matching too much, keeps a real outage quiet too.

**Where the answer came from.** Prometheus's own alerting practices call the first problem **metamonitoring**:
having confidence that monitoring itself is working, best by testing the whole path to the notification
([Prometheus: Alerting practices](https://prometheus.io/docs/practices/alerting/)). The standard trick is an
alert that always fires, with something at the far end that raises the alarm when it stops arriving, the way a
dead man's switch works: Healthchecks.io describes its own service as "a dead man's switch for processes that
need to run continuously" ([Healthchecks.io documentation](https://healthchecks.io/docs/)). Concepts below takes
both apart.

**Where it's used today.** kube-prometheus, the Prometheus Operator project's manifests for monitoring
Kubernetes, ships this always-firing alert as `Watchdog` in its default rules, and its default Alertmanager
configuration routes it to a receiver of its own ([kube-prometheus:
`alertmanager-secret.yaml`](https://raw.githubusercontent.com/prometheus-operator/kube-prometheus/main/manifests/alertmanager-secret.yaml)).

**Where this lab fits.** It comes after the `oncall-shift` series in the module "On-call: who gets the page",
and before `oncall-troubleshooting`, the module's last lab. Part 1 adds the Watchdog and a heartbeat watcher;
Parts 2 and 3 are about silences.

## Before you start

- `oncall-shift-route`: Alertmanager's routing tree, receivers, and `amtool config routes test`.
- `oncall-shift-escalate`: the pager, its escalation policy and its log, and acknowledgments.
- `auto-observability-alerts`: alert rules, `for:`, and how Alertmanager groups alerts before it sends them.

## Scenario

A week after the shift labs, Copperleaf's paging works: critical alerts page the person on call, warnings
open a ticket in `netops/ops`, and everything else is logged. This week you hold the pager all day, and a page
nobody acknowledges climbs to jo after two minutes and to lee after four.

Every one of those promises has the same weak spot. Each one depends on a chain of programs: Prometheus
works out the alert, Alertmanager routes it, the pager turns it into a page, ntfy delivers it to a phone. If
any link stops, the alerts it should have carried simply never arrive, and **nothing says so**.

A quiet night
on call looks exactly the same as a night when the pager has been down since six o'clock. That is the first
half of this lab: make the path prove, all the time, that it still works, and make its silence loud.

The second half is the other way paging goes quiet: on purpose. A **silence** tells Alertmanager to say
nothing about some alerts for a while. Used well, it keeps a planned change from waking anyone. Used
carelessly, it keeps a real outage from waking anyone either.

- **Part 1.** Add the always-firing `Watchdog` alert and route it, through the pager, to a heartbeat topic
  that a small watcher reads. Then stop the pager and watch the watcher raise the alarm on a path that doesn't
  need it.
- **Part 2.** isp2 does the maintenance jo's handover warned about. Silence exactly the alert it will cause,
  for exactly as long as the change, with your name and a reason on it; then expire it.
- **Part 3.** priya deploys the shop, the shop goes down, and nobody is paged. Find out why from
  Alertmanager's own state, fix it, and write a guard so it doesn't happen again.

| Node | Role | Address |
|---|---|---|
| `mon` | your terminal. Prometheus `:9090`, Alertmanager `:9093`, pyite-pager `:9095`, ntfy `:2586`, oncall-ticket `:9097` | `eth1` `192.168.0.12/24` |
| `git` | Gitea `:3000`, the team's tracker `netops/ops` (labels `alert`, `handover`, `incident`) | `eth1` `192.168.0.11/24` |
| `edge1`, `edge2` | FRRouting (FRR) edges: external Border Gateway Protocol (BGP) to `isp1` and `isp2`, Open Shortest Path First (OSPF) inside | lo `10.255.0.1`, `.2`; `eth1` `192.168.0.1`, `.2` |
| `core1`, `core2` | FRR cores, OSPF area 0; the shop's two server networks | lo `10.255.0.3`, `.4`; `eth1` `192.168.0.3`, `.4` |
| `isp1`, `isp2` | the two Internet service providers (ISPs), each with a customer network | lo `10.255.1.1`, `.2` |
| `web1`, `web2` | the shop (nginx), with oncall-node `:9310` for disk and nginx state | `eth2` `198.51.100.10`, `198.51.100.74` |
| `cust1`, `cust2` | customers: ops-probe `:9115` asks `web1`, `web2` and "the shop" (either one) every second | `eth2` `203.0.113.10`, `192.0.2.10` |
| `sw1` | the ops local area network (LAN) `192.168.0.0/24`, management only, never routed | — |

The people: **you** hold the pager, **jo** and **lee** are the escalation steps, **priya** owns the shop as a
service. Each has a Gitea account with a test password for this lab only: `<name>-lab-pw1`.

> **What's real here.** Prometheus, Alertmanager 0.35 and `amtool`, ntfy and Gitea are the real programs.
> `pyite-pager` is PYITE's small stand-in for a paging service. `oncall-heartbeat` is this lab's stand-in
> for a heartbeat service (a "dead man's switch" such as Healthchecks.io): about 150 lines of Python on
> `mon` that read one ntfy topic. `oncall-change` starts the lab's two changes, and `oncall-alerts` puts
> your copy of the configuration in use, after checking it. Each says below exactly what it does.

> **The lab compresses time.** Its Watchdog beats every 10 to 15 seconds and the watcher calls it stale after 40,
> so a failure shows within a minute. A real setup beats far less often; the values here are picked so the
> lab fits in one sitting, and are not advice.

## Concepts for this lab

### The paging path, and how it fails quietly

A page reaches you through a chain, and each link is a separate program on `mon`:

| Link | What it does | If it stops |
|---|---|---|
| Prometheus | evaluates the rules every 2 s and sends firing alerts to Alertmanager | no alert is ever raised |
| Alertmanager | groups, routes and silences alerts, and calls a receiver's webhook (a Hypertext Transfer Protocol (HTTP) POST to an address) | no alert reaches any receiver |
| pyite-pager | turns a notification into a page, picks who gets it, escalates | Alertmanager's webhook is refused; it logs a warning and retries |
| ntfy | delivers the page to the person's phone or browser | the pager's publish fails |

Not one of these failures makes a sound. An alert that is never sent can't tell anyone it wasn't sent, and a
pager that is down can't page about itself. From the phone in your pocket, a broken chain and a quiet night
look the same: nothing.

The first two links are separate programs because the project lays alerting out that way. Prometheus's
documentation says "Alerting with Prometheus
is separated into two parts": alerting rules in Prometheus send alerts to an Alertmanager, which handles
silencing, inhibition, aggregation and "sending out notifications"
([Prometheus, Alerting overview](https://prometheus.io/docs/alerting/latest/overview/)). The overview doesn't
say why; for the person on call, it means one more program that can stop on its own.

Prometheus's own documentation, on alerting practices, names the cure under **metamonitoring**: "It is
important to have confidence that monitoring is working." It asks for alerts on the monitoring pieces
themselves, and adds that a test of the whole path is better than alerts on each piece: in its example, "a
blackbox test that alerts are getting from PushGateway to Prometheus to Alertmanager to email". A test of
the whole path catches the failure nobody thought to write an alert for.

### An alert that always fires: the Watchdog

The simplest test of the whole path is an alert that is **always** firing. Then something should arrive at
the far end all the time, and its absence is the news.

kube-prometheus, the Prometheus Operator project's set of manifests and rules for monitoring Kubernetes,
ships exactly this rule, named `Watchdog`:

```yaml
- alert: Watchdog
  expr: vector(1)
  labels: {severity: none}
  annotations:
    summary: An alert that should always be firing to certify that Alertmanager is working properly.
```

Read it piece by piece:

- **`expr: vector(1)`.** An alerting rule fires "whenever the alert expression results in one or more
  vector elements", in the words of Prometheus's alerting-rules page. `vector(1)` is a function that, per
  Prometheus's function reference, "converts the scalar s to a float sample and returns it as a
  single-element instant vector with no labels." It needs no metric and no target: it returns one element at
  every evaluation, so the alert fires from the first evaluation and never stops.
- **No `for:`.** `for` makes Prometheus wait before a new alert goes from pending to firing. The Watchdog
  wants none: it should fire at once.
- **`severity: none`.** It is not a problem to anyone, and the label keeps it out of every route that
  matches on severity: in Copperleaf's tree it would otherwise end at the top route's `log` receiver.

The rule's runbook says what it is for: "This is an alert meant to ensure that the entire alerting
pipeline is functional", "always firing", and so it should "always fire against a receiver". The other half
is the receiver's: "If not firing then it should alert external systems that this alerting system is no
longer working."

### The heartbeat: someone has to notice the silence

An always-firing alert proves nothing by itself. It needs a listener that expects it and raises the alarm
when it stops: a **heartbeat** monitor, also called a **dead man's switch**. Healthchecks.io, a heartbeat service, describes
the idea in one line: "It raises an alert as soon as a ping does not arrive on time." Its documentation calls
its own role "a dead man's switch for processes that need to run continuously."

Three things decide whether a heartbeat is worth having:

1. **Where the beat is heard.** The Watchdog proves the path up to the place its beat arrives, and not one
   link further. A beat that ends at Alertmanager's own log proves Prometheus and Alertmanager work. A beat
   that goes through the pager to ntfy proves the pager and ntfy too. In this lab the Watchdog goes to the
   pager, which pages a pretend person, `heartbeat`, on the ntfy topic `heartbeat`. The watcher,
   `oncall-heartbeat`, reads that topic. A beat only counts if it came all the way through.
2. **How the alarm leaves.** The alarm must not use the path it is watching: a pager that is down can't
   carry the news that it is down. `oncall-heartbeat` publishes its alarm straight to ntfy's topic
   `page-you`, with no Prometheus, no Alertmanager and no pager in between. In production the heartbeat
   service usually lives somewhere else entirely, another site or a hosted service, which is what the
   runbook's "external systems" means; on `mon` the lab can only show the idea.
3. **How quickly "late" becomes "down".** The watcher calls the heartbeat stale after 40 s without a beat.
   The beats must therefore come well inside that, which is Alertmanager's timers' job.

### Alertmanager's timers decide the beat

Prometheus sends firing alerts to Alertmanager, and sends a firing alert again no sooner than its
`--rules.alert.resend-delay`, "Minimum amount of time to wait before resending an alert to Alertmanager"
(default 1m; `mon` runs it at 10s). Alertmanager decides
when a **notification** leaves for a receiver. Three timers on a route, from Alertmanager's configuration
reference:

| Timer | Default | What it does |
|---|---|---|
| `group_wait` | 30s | how long a new group waits before its first notification |
| `group_interval` | 5m | "a recurring timer that starts as soon as group_wait has elapsed": the next notification for the group, at the earliest, if something in it changed |
| `repeat_interval` | 4h | "How long to wait before repeating the last notification" when nothing changed |

The Watchdog never changes, so after its first notification only `repeat_interval` sends it again. The same
page adds a rule that matters here: "Since the repeat_interval is checked after each group_interval, it
should be a multiple of the group_interval", and it is rounded up if it isn't. So the beat comes every
`repeat_interval`, rounded up to the next `group_interval`. This lab's heartbeat route sets `group_interval`
to 5 s, `repeat_interval` to 10 s and `group_wait` to 0 s: in the lab's runs, a beat every 10 to 15 s, at
least two of them inside the watcher's 40 s.

Each beat is a page in the pager, with `heartbeat` as the primary. A page nobody acknowledges climbs the
escalation list, and a heartbeat must never wake jo. So `oncall-heartbeat` acknowledges every heartbeat page
as `heartbeat` as soon as it sees it, and `pyite-pager pages --open` stays a list of real pages.

### Silences

The second half of the lab is a feature, not a failure. Alertmanager's documentation: "Silences are a
straightforward way to simply mute alerts for a given time. A silence is configured based on matchers, just
like the routing tree." An alert that matches **all** the matchers of an active silence is muted: it still
comes in from Prometheus, it is still in Alertmanager, and `amtool alert query --silenced` still shows it. It
is just never sent to a receiver.

A silence is not part of the configuration file. It is state: made at run time, through the web page or the
API (`amtool` uses the API), stored in Alertmanager's data directory, and gone when it ends. Each has:

| Field | What it is |
|---|---|
| `id` | a random identifier; you need it to expire the silence |
| matchers | label tests like `alertname="BGPPeerDown"`, `=`, `!=`, `=~` or `!~`, all of which must hold |
| `startsAt`, `endsAt` | when it holds; before the start it is `pending`, after the end `expired` |
| `createdBy` | the author: whoever says they made it |
| `comment` | why |

Two neighbors do similar jobs and are easy to mix up. An **inhibition** rule, in the configuration file,
holds back some alerts while another alert fires (Copperleaf's holds back `WebDown` while
`ShopDownFromCustomer` fires for the same service). A **mute time interval** on a route mutes it at fixed
times, every week. A silence is the one for a single, unplanned-in-the-file window: a change tonight.

### What makes a good silence

A silence is a promise that nobody needs to hear about some alerts for a while. It is a good one when:

- **its matchers are narrow.** Exactly the alerts the change will cause, on exactly the device it touches.
  `node=edge2` alone would hide a disk filling on edge2; `service=shop` would hide the shop going down.
- **it is short.** As long as the change, plus a little. When it ends by itself, nobody has to remember it.
- **it says who and why.** `createdBy` and `comment` are what the next person reads when they wonder why the
  shop's alerts are quiet.
- **it is expired when the change is done**, not left to run out.

A forgotten silence is the worst case: it fails the same way the broken pager does, silently, and the
Watchdog can't see it, because the Watchdog isn't silenced. That is Part 3.

## Part 1 — An alert that always fires, and a heartbeat that notices

You are going to add the Watchdog, send its beat through the pager to the topic `heartbeat`, and then break
the pager on purpose to see that the silence becomes loud.

**Task 1.** Make the Watchdog beat through the pager to the topic `heartbeat`, confirm the beat arrives, then
stop the pager, wait for the stale alarm on `page-you`, and start the pager again.

First, look at the heartbeat as the lab starts. The watcher has been running since `mon` booted, but there
is nothing to hear yet:

```bash on:mon
oncall-heartbeat status
```

```text
heartbeat: never seen: no message on the ntfy topic heartbeat yet
```

**Step 1: the rule.** Your copy of the rules is `/root/oncall/rules.yml`; start it from the Observability team's file
in `/etc/oncall/files`, so the block is safe to paste twice. Add a group of its own at the end, so the rule that watches the system stays apart from the rules
about the shop and the network. It is kube-prometheus's rule, with its summary:

```bash on:mon
cp /etc/oncall/files/rules.yml /root/oncall/rules.yml
cat >> /root/oncall/rules.yml <<'YML'
  - name: meta
    rules:
      - alert: Watchdog                  # always firing: proves the whole path to a person works
        expr: vector(1)
        labels: {severity: none}
        annotations: {summary: "An alert that should always be firing to certify that Alertmanager is working properly."}
YML
```

- `- name: meta` is a new item in the file's `groups:` list, indented two spaces like the `shop` and
  `network` groups above it. `promtool check rules` runs on it when you put it in use.
- No `for:`: the alert fires at the first evaluation, 2 s after Prometheus loads it.

**Step 2: a person for the beat.** The pager only pages people it knows, and `?to=` must name one of them
(otherwise it answers the webhook with an error, `to=... is not in people`). Give the beat a pretend person
with a topic of its own, so no real person's phone ever shows it:

```bash on:mon
sed '/^  lee:/a\
  heartbeat: {topic: heartbeat}' /etc/oncall/files/pager.yaml > /root/oncall/pager.yaml
grep -A4 '^people:' /root/oncall/pager.yaml
```

```text
people:
  you: {topic: page-you}
  jo:  {topic: page-jo}
  lee: {topic: page-lee}
  heartbeat: {topic: heartbeat}
```

**Step 3: the route.** Write your copy of Alertmanager's file. It is the team's file with one route added,
first in the list, and one receiver:

```bash on:mon
cat > /root/oncall/alertmanager.yml <<'YML'
# Copperleaf's routing: the Watchdog beats through the pager to the topic heartbeat; critical alerts page the person
# on call, warnings open a ticket, everything else is logged.
route:
  receiver: log
  group_by: [alertname, service]
  group_wait: 10s
  group_interval: 30s
  repeat_interval: 1h
  routes:
    - matchers: ['alertname="Watchdog"']
      receiver: heartbeat
      group_wait: 0s
      group_interval: 5s
      repeat_interval: 10s
    - matchers: ['severity="critical"']
      receiver: pager
    - matchers: ['severity="warning"']
      receiver: ticket
inhibit_rules:
  - source_matchers: ['alertname="ShopDownFromCustomer"']
    target_matchers: ['alertname="WebDown"']
    equal: [service]
receivers:
  - name: heartbeat
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=heartbeat&source=watchdog", send_resolved: false}]
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
YML
oncall-alerts use yours
```

What each new line does:

- **`matchers: ['alertname="Watchdog"']`, first.** The Watchdog has no severity a person cares about, so it
  is matched by name. It comes first and has no `continue`, so it ends there: it can never reach a person's
  route by accident.
- **`group_wait: 0s`.** The first beat leaves as soon as the alert arrives.
- **`group_interval: 5s`, `repeat_interval: 10s`.** The beat's rate. The configuration reference checks the
  repeat at each group interval, so the beat comes at the first 5-second tick at least 10 s after the last
  one. The watcher calls it stale after 40 s.
- **`?to=heartbeat&source=watchdog`.** The pager pages `heartbeat` (skipping its rotation) and records
  `source: watchdog` on the page.
- **`send_resolved: false`.** The Watchdog never resolves; if it ever does, it is because Prometheus lost it,
  and the missing beat says so already.

`oncall-alerts use yours` checks all three files (`amtool check-config`, `promtool check rules`,
`pyite-pager check`), changes nothing if one fails, then puts them in place, restarts the pager and reloads
Alertmanager and Prometheus:

```text
in use: yours (Alertmanager and Prometheus reloaded, the pager restarted)
```

Ask Alertmanager where the Watchdog goes, the way the shift labs taught:

```bash on:mon
amtool config routes --config.file=/etc/alertmanager/alertmanager.yml
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml alertname=Watchdog severity=none
```

```text
Warning: --config.file flag overrides the --alertmanager.url.
Routing tree:
.
└── default-route  receiver: log
    ├── {alertname="Watchdog"}  receiver: heartbeat
    ├── {severity="critical"}  receiver: pager
    └── {severity="warning"}  receiver: ticket
Warning: --config.file flag overrides the --alertmanager.url.
heartbeat
```

Before you look, predict.

> **Predict.** Prometheus fires the Watchdog within seconds. What will the pager's list of pages look like a
> minute later, and who will have acknowledged them?


```show
title: "One beat, from the rule to the topic"
text: "The Watchdog's first beat in the lab's run, as Prometheus's API and the pager's log recorded it."
simplifies: "Prometheus's evaluations every 2 s and Alertmanager's grouping are left out; one beat of many."
scene:
  type: ladder
  from: "oncall-watchdog capture, CI laptop, Dec 25: Prometheus alerts API, pyite-pager log"
  parties: [{prom: Prometheus}, {am: Alertmanager}, {pager: pyite-pager}, {ntfy: "ntfy: heartbeat"}, {hb: oncall-heartbeat}]
simulate:
  - caption: "Prometheus loads the rule and evaluates vector(1): one element, so the Watchdog is active at once (no for:) and firing. activeAt 23:36:37."
    mark: {prom: {text: "Watchdog firing", tone: ok}}
    send: [{from: prom, to: am, label: "alert Watchdog, severity=none", time: "23:36:37"}]
  - caption: "Alertmanager walks the tree: the first route matches alertname=\"Watchdog\" and ends the search. Its receiver is heartbeat: the pager with ?to=heartbeat. In this run, before the fix in Implementation notes, the first notification came a minute after the alert went active; now it comes at once."
    send: [{from: am, to: pager, label: "POST /alertmanager?to=heartbeat", time: "23:37:39.881"}]
    mark: {pager: "P0001, primary heartbeat"}
  - caption: "The pager publishes the page to heartbeat's topic. Severity none has no entry in pager.yaml, so it goes at the default priority."
    send: [{from: pager, to: ntfy, label: "[P0001] none: Watchdog", time: "23:37:40.488"}]
  - caption: "The watcher polls the topic, sees the beat and acknowledges the page as heartbeat, so it never escalates to jo."
    send: [{from: ntfy, to: hb, label: "poll: 1 new message"}, {from: hb, to: pager, label: "ack P0001 by heartbeat", time: "23:37:43.296"}]
    mark: {hb: {text: fresh, tone: ok}}
  - caption: "Nothing about the alert changed, so every later notification is a repeat: later in the run pages came at 23:44:17, :32 and :47, every 10 to 15 s, for as long as the whole path works."
    send: [{from: am, to: pager, label: "repeat", time: "23:44:17"}, {from: am, to: pager, label: "repeat", time: "23:44:32"}]
```

Now look, a few minutes on:

```bash on:mon
oncall-heartbeat status
pyite-pager pages | head -4
pyite-pager pages --open
grep '"page": "P0001"' /var/log/pyite-pager.jsonl
```

```text
heartbeat: fresh, last beat 16 s ago at 23:42:05 UTC (stale after 40 s)
PAGE   CREATED (UTC)        SEV       ALERT                        TO             ACKED BY  MARK      STATE
P0001  2026-12-25 23:37:39  none      Watchdog                     heartbeat      heartbeat -         acked
P0002  2026-12-25 23:38:28  none      Watchdog                     heartbeat      heartbeat -         acked
P0003  2026-12-25 23:38:38  none      Watchdog                     heartbeat      heartbeat -         acked
PAGE   CREATED (UTC)        SEV       ALERT                        TO             ACKED BY  MARK      STATE
{"ts": "2026-12-25T23:37:39.881Z", "event": "page", "page": "P0001", "alerts": [{"alertname": "Watchdog", "fingerprint": "448881ef475b9b26", "severity": "none", …
{"ts": "2026-12-25T23:37:40.488Z", "event": "send", "page": "P0001", "to": "heartbeat", "step": 0, "topic": "heartbeat", "ok": true, "error": null, "kind": "page"}
{"ts": "2026-12-25T23:37:43.296Z", "event": "ack", "page": "P0001", "by": "heartbeat", "note": "beat seen by oncall-heartbeat", "via": "api"}
```

Every beat is a page, primary `heartbeat`, and every one is acknowledged by `heartbeat` within a few
seconds, so `pyite-pager pages --open` lists nothing: the open list stays for real pages. The pager's log
for the first page has the three events the card showed: `page` (the notification from Alertmanager),
`send` (the publish to the topic `heartbeat`, `ok: true`) and `ack` by the watcher, through the pager's
API. In the run, the pages came every 10 to 15 seconds: the repeat at the first 5-second tick at least
10 s after the last notification.

The beats themselves are ntfy messages on the topic `heartbeat`, which is what the watcher reads (ntfy's
poll API: `/heartbeat/json?poll=1&since=40s`, one JavaScript Object Notation (JSON) message per line):

```text
{"time":1798242216,"title":"[P0023] none: Watchdog","message":"An alert that should always be firing to certify that Alertmanager is working properly.\non call: heartbeat","priority":3}
{"time":1798242231,"title":"[P0024] none: Watchdog","message":"An alert that should always be firing to certify that Alertmanager is working properly.\non call: heartbeat","priority":3}
{"time":1798242242,"title":"[P0025] none: Watchdog","message":"An alert that should always be firing to certify that Alertmanager is working properly.\non call: heartbeat","priority":3}
```

`time` is a Unix time stamp, seconds: 15 s, then 11 s apart. `priority: 3` is the pager's default, since
`severity: none` has no entry in its `severity:` table.

### Break the path on purpose

A heartbeat you have never seen fail is a heartbeat you are trusting on faith. Stop the pager, the link in the
middle of the chain, the way a crash or a bad upgrade would:

```bash on:mon
pkill -f 'pyite-pager serve'
sleep 20
grep 'receiver=heartbeat' /var/log/alertmanager.log | tail -n 2
```

> **Predict.** The pager is down. Alertmanager is fine and keeps trying to deliver the beat. What does
> Alertmanager's log say, and how long until the watcher calls the heartbeat stale?

```text
time=2026-12-29T17:44:01.592Z level=WARN source=retry_stage.go:174 msg="Notify attempt failed, will retry later" component=dispatcher receiver=heartbeat integration=webhook[0] aggrGroup="{}/{alertname=\"Watchdog\"}:{alertname=\"Watchdog\"}" attempts=1 reason=other err="Post \"<redacted>\": dial tcp 127.0.0.1:9095: connect: connection refused"
time=2026-12-29T17:44:11.595Z level=WARN source=retry_stage.go:174 msg="Notify attempt failed, will retry later" component=dispatcher receiver=heartbeat integration=webhook[0] aggrGroup="{}/{alertname=\"Watchdog\"}:{alertname=\"Watchdog\"}" attempts=1 reason=other err="Post \"<redacted>\": dial tcp 127.0.0.1:9095: connect: connection refused"
```

These two lines are from a run of this lab on Alertmanager 0.35, after the pager was stopped at
17:42:59. The tries come 10 s apart. It writes `<redacted>` in place of the webhook's address. Just
before each, two `ERROR` lines (`msg="Notify failed"` and `msg="Notify for alerts failed"`) say
`notify retry canceled after 6 attempts` (7 the next time): Alertmanager gives up on one round of
retries and starts the next at `attempts=1`.

Alertmanager is working: it tries the heartbeat receiver on time, finds nothing listening on port 9095
(`connection refused`), logs a warning, `will retry later`, and tries again. Nothing in Alertmanager
tells a person: a warning in a log file is not a page.

Wait for the watcher's limit to pass, and look again:

```bash on:mon
sleep 30
oncall-heartbeat status
oncall-heartbeat log | tail -n 1
```

```text
heartbeat: STALE since 23:47:04 UTC, last beat 69 s ago at 23:46:24 UTC; the alarm went to page-you
{"ts": "2026-12-25T23:47:04Z", "event": "stale", "last_beat": "2026-12-25T23:46:24Z", "age": 40, "alarm": {"ok": true, "topic": "page-you"}}
```

The pager stopped just after the beat at 23:46:24. At 23:47:04, 40 s later, the watcher's next look found
no new message on the topic, called the heartbeat stale, and published the alarm to `page-you` itself
(`"ok": true`). It raises it once: the `stale` event, then nothing more until the beat comes back.

Now start the pager again. `oncall-alerts use yours` puts the same files in use and restarts it:

```bash on:mon
oncall-alerts use yours
sleep 20
oncall-heartbeat status
oncall-heartbeat log | tail -n 1
```

```text
in use: yours (Alertmanager and Prometheus reloaded, the pager restarted)
heartbeat: fresh, last beat 7 s ago at 23:48:25 UTC (stale after 40 s)
{"ts": "2026-12-25T23:48:12Z", "event": "back", "beat": "2026-12-25T23:48:10Z", "silent_for": 106, "notice": {"ok": true, "topic": "page-you"}}
```

106 s without a beat, from 23:46:24 to 23:48:10, and the pager had been down for most of it.

**On your phone, or in the browser.** [Open ntfy](web:mon:2586) and subscribe to `page-you`: the two
messages from `oncall-heartbeat` are there, the alarm and the all-clear, and no page from the pager came
between them. Subscribe to `heartbeat` too, to watch the beats arrive.

The same messages, read with ntfy's poll API (`/page-you/json?poll=1&since=all`), filtered to the
watcher's; in the lab's run the pager was stopped twice, once by the solution and once by hand:

```text
{"time":1798241903,"title":"[heartbeat] STALE: no beat for 42 s","message":"The Watchdog's beat has not reached ntfy since 23:37:40 UTC. Something between Prometheus and ntfy is down, so no alert can page anyone that way. Sent by oncall-heartbeat, straight to ntfy."}
{"time":1798241911,"title":"[heartbeat] back: the Watchdog's beat arrives again","message":"A beat came through at 23:38:28 UTC, after 48 s without one. Pages reach ntfy again."}
{"time":1798242424,"title":"[heartbeat] STALE: no beat for 40 s","message":"The Watchdog's beat has not reached ntfy since 23:46:24 UTC. Something between Prometheus and ntfy is down, so no alert can page anyone that way. Sent by oncall-heartbeat, straight to ntfy."}
{"time":1798242491,"title":"[heartbeat] back: the Watchdog's beat arrives again","message":"A beat came through at 23:48:10 UTC, after 106 s without one. Pages reach ntfy again."}
```

```show
title: "The pager stops, and the silence gets loud"
text: "The second stop of the pager in the lab's run: what each program did, and the path the alarm took."
simplifies: "Alertmanager's retries every 10 s are drawn as one; the beats before the stop are left out."
scene:
  type: ladder
  from: "oncall-watchdog capture, Dec 25: heartbeat log, ntfy page-you, Alertmanager log"
  parties: [{am: Alertmanager}, {pager: pyite-pager}, {ntfy: ntfy}, {hb: oncall-heartbeat}]
simulate:
  - caption: "23:46:24: the last beat before the stop reaches the topic heartbeat. Then the pager is killed."
    send: [{from: pager, to: ntfy, label: "beat on heartbeat", time: "23:46:24"}]
    mark: {pager: {text: stopped, tone: bad}}
  - caption: "Alertmanager keeps trying the heartbeat receiver on time. Each try is refused: nothing listens on port 9095. It logs a warning and retries."
    send: [{from: am, to: pager, label: "POST: connection refused", drop: "nothing on :9095"}]
  - caption: "23:47:04: 40 s with no new message on the topic. The watcher calls it stale and publishes the alarm itself, straight to page-you."
    send: [{from: hb, to: ntfy, label: "[heartbeat] STALE: no beat for 40 s", time: "23:47:04"}]
    mark: {hb: {text: STALE, tone: bad}}
  - caption: "oncall-alerts use yours starts the pager. Alertmanager's next try gets through, and the beat lands at 23:48:10."
    send: [{from: am, to: pager, label: "POST /alertmanager?to=heartbeat"}, {from: pager, to: ntfy, label: "beat on heartbeat", time: "23:48:10"}]
    mark: {pager: {text: running, tone: ok}}
  - caption: "The watcher sees it, says so on page-you, and goes back to fresh: 106 s without a beat."
    send: [{from: hb, to: ntfy, label: "[heartbeat] back", time: "23:48:12"}]
    mark: {hb: {text: fresh, tone: ok}}
```

```bash on:mon
oncall-watchdog-check beat
oncall-watchdog-check stale
```

```text
correct: the Watchdog beats through the pager; last beat 15 s ago
correct: stale at 23:38:24 (alarm on page-you), back at 23:38:28 after 48 s
```

### What happened

You built the whole loop. Prometheus evaluates `vector(1)` every 2 seconds and the Watchdog fires. Alertmanager
sends a repeat every 10 to 15 seconds, on a route of its own, to the pager. The pager publishes a page for a
pretend person to the topic `heartbeat`. The watcher at the end of the path reads that topic.

When you
stopped the pager, nothing in the chain could say so: Alertmanager logged a warning and retried. The
watcher noticed the absence, 40 s after the last beat, and told you on a path that doesn't go through the
pager. When the pager came back, so did the beat, and the watcher said that too.

The heartbeat covers only the links its beat goes through. It went through Prometheus, Alertmanager, the
pager and ntfy, so a failure of any of them goes stale. It doesn't cover the watcher itself, or `mon` as a
whole: Further consideration 1.

```quiz
question: "You route the Watchdog to a receiver that only writes to Alertmanager's own log file, and watch that file for beats. The pager crashes. What does your heartbeat say?"
choices:
  - text: "Fresh: the beats still reach the log, because they never go through the pager"
    correct: true
    why: "A heartbeat proves the path up to where the beat is heard, and no further. To cover the pager, the beat has to go through it."
  - text: "Stale: Alertmanager notices the pager is down"
    why: "Alertmanager notices the pager's webhook failing, for the pager's own receivers. The log receiver works, so its beats keep coming."
  - text: "Nothing: the Watchdog stops firing"
    why: "vector(1) fires as long as Prometheus evaluates the rule. It knows nothing of the pager."
```

```quiz
question: "You change the heartbeat route to group_interval: 5m and repeat_interval: 10s. The watcher still calls a beat stale after 40 s. What happens?"
choices:
  - text: "The watcher raises a false alarm: the repeat is checked only at each 5-minute group interval, so beats come every 5 minutes"
    correct: true
    why: "The configuration reference: repeat_interval is checked after each group_interval and rounded up to a multiple of it."
  - text: "Beats come every 10 s, as repeat_interval says"
    why: "Alertmanager only looks at whether to repeat when the group interval ticks."
  - text: "Alertmanager refuses the file"
    why: "It accepts it; the docs say the repeat is rounded up, not rejected."
```

## Part 2 — Silence a planned change

jo's handover (issue #1 in `netops/ops`) warned about it: isp2 is doing maintenance on its side, and while it
does, edge2's BGP session to isp2 is down. `BGPPeerDown` is a warning, so each time it fires the ticket
receiver opens or comments on an issue in Gitea. Nobody needs a ticket for a change everyone knows about,
and an issue nobody needs teaches people to ignore issues.

**Task 2.** Silence exactly the alert isp2's change will cause, for about as long as the change, with your
name and a reason on it. Run the change under it, and expire the silence by hand once the session is back.

### What the silence will say

`amtool silence add` takes the matchers as arguments and everything else as flags. Its help on `mon`, trimmed
to the flags that matter here:

```text
usage: amtool silence add [<flags>] [<matcher-groups>...]
  -a, --author="root"       Username for CreatedBy field
  -d, --duration="1h"       Duration of silence
      --start=START         Set when the silence should start. RFC3339 format
      --end=END             Set when the silence should end (overwrites
                            duration). RFC3339 format 2006-01-02T15:04:05-07:00
  -c, --comment=COMMENT     A comment to help describe the silence
```

Two defaults are worth knowing before you rely on them:

- **The author defaults to the user you are logged in as**: on `mon` that is `root`, which tells the next
  person nothing. amtool's README says the same of its config file's `author` key: "unset defaults to your
  username".
- **A comment is required.** Without `--comment`, amtool refuses:

```text
amtool: error: comment required by config

exit 1
```

And a silence made with only `--comment` shows the default author:

```text
ID                                    Matchers            Starts At                Ends At                  Updated At               Created By  Comment
880a1d00-40af-4aa9-b471-3897f2fe44c2  {alertname="Test"}  2026-12-25 21:00:33 UTC  2026-12-25 21:01:33 UTC  2026-12-25 21:00:33 UTC  root        who am I
```

Now the real one. Each argument, in order:

- `alertname=BGPPeerDown`: only this alert. Not `node=edge2` alone, which would also hide a disk or a link on
  edge2 for the next quarter of an hour.
- `node=edge2`: only on the router the change touches. A BGP session going down on **edge1** during the window
  would still open a ticket: that would be a real problem, both ISPs at once.
- `--author=you`: who to ask.
- `--comment=...`: why, and where the details are.
- `--duration=15m`: longer than the change, short enough to end by itself if you forget it.

```bash on:mon
id=$(amtool silence add alertname=BGPPeerDown node=edge2 --author=you \
  --comment="isp2 maintenance (jo's handover, #1): edge2's session to isp2 goes down" --duration=15m)
echo $id
amtool silence query alertname=BGPPeerDown
```

`amtool silence add` prints the new silence's id, which is all you need to expire it later. `amtool silence
query` lists active silences; with matchers, only those whose matchers include them. In the lab's run (a
second window, with its own comment):

```text
88aa70fa-3dd8-459b-9f7a-bcd6a09d340f
ID                                    Matchers                              Ends At                  Created By  Comment
88aa70fa-3dd8-459b-9f7a-bcd6a09d340f  alertname="BGPPeerDown" node="edge2"  2026-12-25 21:15:52 UTC  you         isp2 maintenance, second window
```

### Run the change under it

`oncall-change isp2 30` asks `edge2`'s oncall-node to shut the BGP neighbor `100.64.2.0` for 30 seconds and
bring it back, and records the window for the checks:

```bash on:mon
oncall-change isp2 30
sleep 12
amtool alert query
amtool alert query --silenced
```

> **Predict.** Twelve seconds in, the session is down and Prometheus fires `BGPPeerDown`. Which of the two
> queries shows it?

```text
isp2: edge2's BGP session to isp2 shut at 21:00:52 UTC, back at 21:01:22 UTC
Alertname  Starts At                Summary                                                                                  State
Watchdog   2026-12-25 20:48:23 UTC  An alert that should always be firing to certify that Alertmanager is working properly.  active
---
Alertname    Starts At                Summary                                          State
BGPPeerDown  2026-12-25 21:00:55 UTC  edge2: BGP session to isp2 (100.64.2.0) is down  suppressed
```

The plain query shows only active alerts; amtool's help says so: "If none of these flags is given, only
active alerts are returned." The alert is there all the same: `--silenced` shows it, in the state
`suppressed`, 3 s after the session went down. Prometheus sent it, Alertmanager has it, and the silence keeps
it from every receiver. That is the difference between a silenced alert and an alert that never fired, and
Part 3 depends on it.

```show
title: "A silence for isp2's change, from add to expire"
text: "The second window of the lab's run: the silence, the change under it, the alert it hid, and the expiry."
simplifies: "The commands' output trimmed to the lines that matter; the first window's silence is left out."
scene:
  type: terminal
  host: "root@mon"
  prompt: "#"
  from: "oncall-watchdog capture on the CI laptop, Dec 25, Alertmanager 0.27 and amtool"
simulate:
  - caption: "The silence goes in before the change: two matchers, an author, a comment and 15 minutes. amtool prints its id."
    run:
      cmd: "amtool silence add alertname=BGPPeerDown node=edge2 --author=you --comment=... --duration=15m"
      out: |
        88aa70fa-3dd8-459b-9f7a-bcd6a09d340f
      hl: {88aa70fa-3dd8-459b-9f7a-bcd6a09d340f: info}
  - caption: "The change starts: edge2's session to isp2 is shut for 30 s."
    run:
      cmd: "oncall-change isp2 30"
      out: |
        isp2: edge2's BGP session to isp2 shut at 21:00:52 UTC, back at 21:01:22 UTC
  - caption: "Three seconds later BGPPeerDown fires. It is in Alertmanager, but only --silenced shows it: suppressed, sent to nobody."
    run:
      cmd: "amtool alert query --silenced"
      out: |
        Alertname    Starts At                Summary                                          State
        BGPPeerDown  2026-12-25 21:00:55 UTC  edge2: BGP session to isp2 (100.64.2.0) is down  suppressed
      hl: {suppressed: warn}
  - caption: "At 21:01:34 the session is back and the alert has ended: nothing is left to hide. Expire the silence now rather than let it run 14 more minutes."
    run:
      cmd: "amtool silence expire $id; amtool silence query --expired alertname=BGPPeerDown"
      out: |
        ID           Matchers                              Ends At                  Created By
        88aa70fa-…   alertname="BGPPeerDown" node="edge2"  2026-12-25 21:01:34 UTC  you
      hl: {"2026-12-25 21:01:34 UTC": ok}
```

### Expire it when the change is done

Wait until the session is back and the alert has ended (about half a minute after the change), then expire
the silence by its id:

```bash on:mon
sleep 30
amtool alert query --active --silenced alertname=BGPPeerDown
amtool silence expire $id
amtool silence query --expired alertname=BGPPeerDown
```

```text
Alertname  Starts At  Summary  State
ID                                    Matchers                              Ends At                  Created By  Comment
d26aea86-f529-4476-948a-ac9ec23dea8e  alertname="BGPPeerDown" node="edge2"  2026-12-25 20:50:01 UTC  you         isp2 maintenance (jo's handover, #1): edge2's session to isp2 goes down
88aa70fa-3dd8-459b-9f7a-bcd6a09d340f  alertname="BGPPeerDown" node="edge2"  2026-12-25 21:01:34 UTC  you         isp2 maintenance, second window
```

(The lab's run had two windows, so two expired silences.) The alert query is empty: nothing active, nothing
silenced. `amtool silence expire` prints nothing when it
works. The expired silence keeps its matchers, author and comment, and its **Ends At** is now the moment you
expired it, not the 15 minutes you asked for: an expiry is an end set to now. The extended output shows it
next to **Updated At**:

```text
ID                                    Matchers                                Starts At                Ends At                  Updated At               Created By  Comment
d26aea86-f529-4476-948a-ac9ec23dea8e  {alertname="BGPPeerDown",node="edge2"}  2026-12-25 20:49:18 UTC  2026-12-25 20:50:01 UTC  2026-12-25 20:50:01 UTC  you         isp2 maintenance (jo's handover, #1): edge2's session to isp2 goes down
```

That is how the check knows you expired it by hand: a silence that ran out by itself keeps the **Updated
At** of its creation.

Finally, the ticket receiver's log: what reached Gitea about `BGPPeerDown`.

```bash on:mon
grep BGPPeerDown /var/log/oncall-ticket.jsonl | tail -n 4
```

```text
{"ts": "2026-12-25T20:47:34Z", "path": "/ticket", "receiver": "ticket", "status": "firing", "alerts": ["BGPPeerDown", "BGPPeerDown", "BGPPeerDown", "BGPPeerDown"]}
{"ts": "2026-12-25T20:47:39Z", "path": "/ticket", "receiver": "ticket", "status": "firing", "alerts": ["BGPPeerDown", "BGPPeerDown", "BGPPeerDown", "BGPPeerDown"]}
{"ts": "2026-12-25T20:47:47Z", "path": "/ticket", "receiver": "ticket", "status": "firing", "alerts": ["BGPPeerDown", "BGPPeerDown", "BGPPeerDown", "BGPPeerDown"]}
{"ts": "2026-12-25T20:47:53Z", "path": "/ticket", "receiver": "ticket", "status": "resolved", "alerts": ["BGPPeerDown", "BGPPeerDown"]}
```

The last `BGPPeerDown` notifications the ticket receiver got are from 20:47, when the lab booted and the BGP
sessions were still coming up. Nothing during the change at 20:49:19–20:49:49: the silence held.

```bash on:mon
oncall-watchdog-check silence
```

```text
correct: silence d26aea86 by you held 20:49:18–20:50:01, across isp2's change, and was expired by hand
```

### What happened

The silence was state in Alertmanager, made through its API, with two equality matchers. Prometheus kept
sending `BGPPeerDown` while the session was down; Alertmanager kept it, matched it against every active
silence, found one whose matchers all held, and sent it to no receiver. When the change was over you ended
the silence, and the next `BGPPeerDown` would open a ticket again.

```quiz
question: "During isp2's change, edge1's session to isp1 also goes down. What happens with your silence in place?"
choices:
  - text: "edge1's BGPPeerDown opens a ticket: the silence needs node=edge2 as well as alertname=BGPPeerDown, and both must hold"
    correct: true
    why: "An alert is silenced only if it matches all the silence's matchers. node=edge1 doesn't match node=edge2."
  - text: "Nothing: every BGPPeerDown is silenced for 15 minutes"
    why: "That would be a silence with alertname=BGPPeerDown alone. The node matcher is what keeps edge1 visible."
  - text: "It pages, because two ISPs are down"
    why: "BGPPeerDown is a warning, routed to the ticket receiver. No rule here combines the two sessions."
```

```quiz
question: "You forget the last step and never run amtool silence expire. What happens?"
choices:
  - text: "The silence ends by itself 15 minutes after it was made; until then a BGPPeerDown on edge2 opens no ticket"
    correct: true
    why: "--duration set its end. A short duration is the safety net for a forgotten expiry."
  - text: "It stays until someone expires it"
    why: "Every silence has an end; --duration=15m set it 15 minutes on."
  - text: "Alertmanager expires it when the alert resolves"
    why: "A silence knows nothing of the alerts it matches. It ends at its end time, or when someone expires it."
```

<details class="deeper"><summary>Going deeper: how old silences are</summary>

Silences go back almost to Alertmanager's first releases. Its changelog mentions a silences file in release 0.0.2
(2015-06-09), before the full rewrite that became 0.1.0 (2016-02-23) ([Alertmanager
CHANGELOG](https://github.com/prometheus/alertmanager/blob/main/CHANGELOG.md)).

</details>

## Part 3 — A forgotten silence hides an outage

priya deploys a new version of the shop. The deploy goes wrong: nginx stops on both web servers, and the shop
is down for every customer. `ShopDownFromCustomer` is critical, so it should page you within a minute. It
doesn't. The Watchdog's heartbeat is fresh the whole time: the path works.

**Task 3.** Start priya's deploy, confirm the shop is down and nobody is paged, find out why from
Alertmanager's own state, put it right so the page goes out, then write `/root/oncall/silence-guard`, a check
that flags any silence longer than two hours.

```bash on:mon
oncall-change deploy 120
sleep 45
pyite-pager pages --open
```

> **Predict.** The heartbeat is fresh, the routing tree hasn't changed since Part 1, and the probes say the
> shop is down. What could stand between the alert and the pager that the Watchdog doesn't see?

```text
deploy: nginx stopped on web1 and web2 at 23:53:28 UTC, back at 23:55:28 UTC
PAGE   CREATED (UTC)        SEV       ALERT                        TO             ACKED BY  MARK      STATE
```

Forty-five seconds into the outage, the list of open pages is empty.

### Find it from Alertmanager's state

Start where the alert should be, and work outward: is it in Prometheus, is it in Alertmanager, and if it is,
why wasn't it sent?

```bash on:mon
wget -qO- 'http://127.0.0.1:9090/api/v1/query?query=ops_probe_success' | jq -r '.data.result[] | "\(.metric.customer) \(.metric.target) \(.value[1])"' | sort
amtool alert query
amtool alert query --active --silenced service=shop
```

```text
cust1 shop 0
cust1 web1 0
cust1 web2 0
cust2 shop 0
cust2 web1 0
cust2 web2 0
Alertname  Starts At                Summary                                                                                  State
Watchdog   2026-12-25 23:36:37 UTC  An alert that should always be firing to certify that Alertmanager is working properly.  active
---
Alertname             Starts At                Summary                              State
ShopDownFromCustomer  2026-12-25 23:54:01 UTC  The shop does not answer from cust2  suppressed
ShopDownFromCustomer  2026-12-25 23:54:01 UTC  The shop does not answer from cust1  suppressed
```

(The `---` lines are `echo ---` between the queries in the lab's capture.)

Read it from the outside in:

- **The probes** say every customer gets no answer from either server, nor from "the shop": the outage is real.
- **Prometheus** fired `ShopDownFromCustomer` for both customers at 23:54:01, 33 s after the deploy started:
  the rule's `for: 30s` and a probe every second. Alertmanager has them, so Prometheus and the path from it
  are fine.
- **The plain query** shows only the Watchdog: no active shop alert. **With `--silenced`** both are there,
  `suppressed`. Something muted them on purpose.

Alertmanager's API says what, for each alert (`curl -s http://127.0.0.1:9093/api/v2/alerts`, trimmed with
`jq` to the customer and the status):

```text
{"labels":{"customer":"cust2"},"status":{"inhibitedBy":[],"silencedBy":["4fe9222a-da87-4031-a9ef-3d973c4d03f1"],"state":"suppressed"}}
{"labels":{"customer":"cust1"},"status":{"inhibitedBy":[],"silencedBy":["4fe9222a-da87-4031-a9ef-3d973c4d03f1"],"state":"suppressed"}}
```

`inhibitedBy` is empty: no inhibit rule is involved. `silencedBy` names one silence, by its id. Look at it:

```bash on:mon
amtool silence query
amtool -o extended silence query service=shop
```

```text
ID                                    Matchers        Ends At                  Created By  Comment
4fe9222a-da87-4031-a9ef-3d973c4d03f1  service="shop"  2027-01-24 23:32:49 UTC  jo          CHG-0412: web1 and web2 move to the new rack; shop alerts expected during the move

ID                                    Matchers          Starts At                Ends At                  Updated At               Created By  Comment
4fe9222a-da87-4031-a9ef-3d973c4d03f1  {service="shop"}  2026-12-25 23:32:49 UTC  2027-01-24 23:32:49 UTC  2026-12-25 23:32:49 UTC  jo          CHG-0412: web1 and web2 move to the new rack; shop alerts expected during the move
```

jo made it for the morning's rack move, CHG-0412, when the lab booted at 23:32:49. It has one matcher,
`service="shop"`, so it matches every alert of the shop: `WebDown`, `DiskFilling`, and the shop down for
every customer. It ends on 2027-01-24, 30 days later. The move was over within the morning; the silence was
not.

```show
title: "The silence nobody remembered"
text: "jo's silence from the morning's change, as Alertmanager's API returns it, and what the customers saw."
simplifies: "One silence of the API's list; the probe table trimmed to the shop."
scene:
  type: terminal
  host: "root@mon"
  prompt: "#"
  from: "oncall-watchdog, first capture on the CI laptop, Dec 25, Alertmanager 0.27"
simulate:
  - caption: "The customers' probes: the shop doesn't answer from cust1 or cust2 (0 = no answer)."
    run:
      cmd: "wget -qO- 'http://127.0.0.1:9090/api/v1/query?query=ops_probe_success' | jq -r ... | sort"
      out: |
        cust1 shop 0
        cust1 web1 0
        cust1 web2 0
        cust2 shop 0
      hl: {"cust1 shop 0": bad}
  - caption: "The one active silence. Its only matcher is service=\"shop\": every alert of the shop, critical or not, whatever it is."
    run:
      cmd: "amtool silence query -o json | jq '.[0]'"
      out: |
        "comment": "CHG-0412: web1 and web2 move to the new rack; shop alerts expected during the move",
        "createdBy": "jo",
        "endsAt": "2027-01-24T20:47:03.568Z",
        "matchers": [ { "isEqual": true, "isRegex": false, "name": "service", "value": "shop" } ],
        "startsAt": "2026-12-25T20:47:03.585Z"
      hl: {'"value": "shop"': bad}
  - caption: "It started when the lab booted and ends 30 days later. The move it was for took the morning; the silence stayed, and hid priya's outage."
    run:
      hl: {"2027-01-24T20:47:03.568Z": warn}
```

### Put it right

Expire jo's silence. Its id is in the queries above; to take it from the JSON instead, select it by its
author:

```bash on:mon
jo=$(amtool silence query -o json | jq -r '.[] | select(.createdBy == "jo") | .id')
amtool silence expire $jo
sleep 30
amtool -o extended silence query --expired service=shop
pyite-pager pages --open
```

```text
ID                                    Matchers          Starts At                Ends At                  Updated At               Created By  Comment
4fe9222a-da87-4031-a9ef-3d973c4d03f1  {service="shop"}  2026-12-25 23:32:49 UTC  2026-12-25 23:57:20 UTC  2026-12-25 23:57:20 UTC  jo          CHG-0412: web1 and web2 move to the new rack; shop alerts expected during the move
PAGE   CREATED (UTC)        SEV       ALERT                        TO             ACKED BY  MARK      STATE
P0073  2026-12-25 23:57:33  critical  ShopDownFromCustomer         you            -         -         OPEN
```

These are from the lab's solved run, where priya's deploy ran a second time. jo's silence was expired at
23:57:20: its **Ends At** and **Updated At** are both that moment, as in Part 2. `P0073` paged you 13 s
later, `OPEN` and climbing the escalation list like any page.

Tell jo, and record it: a silence that hid an outage is part of the incident's story, not a footnote.

### A guard, so it doesn't happen again

A team can agree on a rule, "no silence longer than two hours; a longer change gets a fresh silence", but a
rule people have to remember is the rule that failed here. Make the rule a check. `amtool silence query -o
json` gives every active silence with its `startsAt` and `endsAt`; `jq` can compute each one's length and
pick the long ones.

```bash on:mon
cat > /root/oncall/silence-guard <<'SH'
#!/bin/sh
# silence-guard: Copperleaf's rule is that a silence lasts at most 2 hours; a longer change gets a new one.
# Lists every active silence longer than that, and exits 1 if there is one. MAX in seconds, default 7200.
max=${1:-7200}
long=$(amtool silence query -o json | jq -r --argjson max "$max" '
  def t: sub("\\.[0-9]+"; "") | fromdateiso8601;
  .[] | select((.endsAt | t) - (.startsAt | t) > $max)
      | "\(.id)  by \(.createdBy)  until \(.endsAt[0:16])  \(.comment)"')
if [ -n "$long" ]; then
  echo "silences longer than $((max / 60)) minutes:"
  echo "$long"
  exit 1
fi
echo "no silence longer than $((max / 60)) minutes"
SH
chmod 755 /root/oncall/silence-guard
/root/oncall/silence-guard
```

How it works, line by line:

- `amtool silence query -o json` lists the **active** silences (and pending ones), as JSON: the same objects
  as in the card above. Expired silences need `--expired`, so they don't count.
- `def t: sub("\\.[0-9]+"; "") | fromdateiso8601;` turns a time like `2027-01-24T20:47:03.568Z` into seconds.
  jq's `fromdateiso8601` reads whole seconds only, so the fraction is cut off first.
- `select((.endsAt | t) - (.startsAt | t) > $max)` keeps the silences whose length is over the limit, and
  the next line prints each one's id, author, end and comment: everything someone needs to ask about it.
- `exit 1` when there is one: a cron job, a pipeline step or a monitoring check can act on the exit code
  without reading the text.

```text
no silence longer than 120 minutes
```

Prove it catches what it should, with a silence of 3 hours, then without it:

```bash on:mon
id=$(amtool silence add alertname=GuardDemo --author=you --comment="guard demo: 3 hours" --duration=3h)
/root/oncall/silence-guard; echo "exit $?"
amtool silence expire $id
/root/oncall/silence-guard; echo "exit $?"
```

```text
silences longer than 120 minutes:
3f1ff577-7745-41ac-9252-f57a92eea659  by you  until 2026-12-26T02:58  guard demo: 3 hours
exit 1
no silence longer than 120 minutes
exit 0
```

The check does the same with a 3-hour and a 1-hour silence of its own, and expires both:

```bash on:mon
oncall-watchdog-check outage
oncall-watchdog-check guard
```

```text
correct: jo's silence expired at 23:57:20; P0073 paged you for ShopDownFromCustomer at 23:57:33
correct: silence-guard flags a 3-hour silence by its id and lets a 1-hour one through
```

### What happened

The outage was real and the path was healthy, and still nobody was paged. Prometheus fired
`ShopDownFromCustomer` and Alertmanager received it, then held it back from every receiver because it
matched an active silence. Nothing about that is an error: it is what the silence was made to do, a month
longer than anyone wanted. `amtool alert query --silenced` and the API's `silencedBy` led straight to it,
and its author and comment said whose it was and why.

Expiring it let the next group interval send the
page. The guard turns "keep silences short" from a habit into a check that names the silence that breaks
it.

The Watchdog could not have caught this. Its beat has no `service` label, so jo's silence never matched
it, and the heartbeat stayed fresh through the whole outage. A heartbeat proves the path works. It doesn't
prove that every alert is allowed to use it.

```quiz
question: "Why did the Watchdog's heartbeat stay fresh while the shop's outage paged nobody?"
choices:
  - text: "The silence matched service=\"shop\", and the Watchdog has no service label: its beat was never silenced"
    correct: true
    why: "A silence mutes only alerts that match all its matchers. The heartbeat proves the path, not that every alert is allowed through it."
  - text: "The heartbeat only watches Prometheus"
    why: "It hears the beat on ntfy, after Alertmanager and the pager: it proves the whole path for the Watchdog."
  - text: "The outage was inhibited by WebDown"
    why: "The inhibit rule goes the other way: ShopDownFromCustomer holds back WebDown. And amtool showed the alert as suppressed by a silence."
```

```quiz
question: "jo needed the shop's alerts quiet while web1 and web2 moved racks, which took the morning. Which silence would have done that safely?"
choices:
  - text: "service=shop with --duration=2h, --author=jo and CHG-0412 in --comment, made again if the move ran longer, and expired when it was done"
    correct: true
    why: "Every shop alert was expected during the move, so the matcher can be that broad; the short duration is what makes it safe. Forgotten, it would have ended by itself within two hours."
  - text: "service=shop for 30 days, so it's never forgotten during the move"
    why: "That is the silence that hid priya's outage: it was still active long after the move was over."
  - text: "No silence: let everything page during the move"
    why: "Pages for a change everyone knows about train people to ignore pages. A narrow, short silence is the better tool."
```

```quiz
question: "Your guard runs every 10 minutes and passes. Which forgotten silence can it still miss?"
choices:
  - text: "A short silence, under two hours, with matchers so broad it hides real alerts while it lasts"
    correct: true
    why: "The guard checks length only. Breadth (service=shop, a regex matching everything) needs a check of its own, or review."
  - text: "A 3-day silence"
    why: "That's exactly what it flags: its length is over 7200 s."
  - text: "A silence made by someone other than you"
    why: "It reads every active silence in Alertmanager, whoever made it."
```

## Implementation notes

<details class="deeper"><summary>Things observed in this lab's runs</summary>

- **ntfy's request limit.** By default ntfy gives each address a bucket of 60 requests, refilled one every
  5 s, and answers HTTP 429 after that. On `mon` the pager publishes and the watcher polls from 127.0.0.1;
  in a first run the watcher's poll every 2 s ran the bucket dry, the watcher saw only 429s and called a
  working heartbeat stale. The lab's ntfy now lists 127.0.0.1 in `visitor-request-limit-exempt-hosts`.
  A heartbeat checker that is itself rate limited raises false alarms: count its requests.
- **The first beat took a minute.** In the lab's earlier runs the first notification reached the pager about a
  minute after the Watchdog went active (23:36:37 and 23:37:39 in one capture), and a solution that waited 40 s
  for the first beat failed. A minute is Prometheus's default `--rules.alert.resend-delay`. `mon` now starts
  Prometheus with `--rules.alert.resend-delay=10s`, and in the proving run the first page came 18 ms after the
  alert went active (activeAt 04:01:49.494, the first page at 04:01:49.512). The exact cause is suspected, not
  confirmed: `prometheus_notifications_dropped_total` stayed 0 before and after the reload, so Prometheus did
  not report losing a send. The watcher raises nothing before the first beat it has seen.
- **A beat every 20 s, not 10.** With `group_interval: 10s` and `repeat_interval: 10s` the lab's first run
  beat every 20 s (pages at 20:49:25 and 20:49:45): at the tick 10 s after a notification, slightly less
  than 10 s had passed, so the repeat waited for the next tick. The lab uses `group_interval: 5s`.
- **amtool's default author** on `mon` is `root`, the login user, and `--comment` is required (amtool
  refuses without one: `comment required by config`).

</details>

## Security lens

- **A silence is an off switch for alerts, and Alertmanager's API on `:9093` has no login in this lab.**
  Anyone on the ops LAN can make one, under any name: `createdBy` is whatever `--author` says. Someone who
  wants a fault to go unnoticed doesn't have to touch a single rule; a broad silence for 30 days does it. In
  production, put Alertmanager behind authentication on a management network, and treat silences as you
  would any change: reviewed, short, and visible.
- **Make silences visible.** Alertmanager exports how many silences it holds in each state (the
  `alertmanager_silences` metric on its own `/metrics`). A guard like Part 3's, or an alert on the number of
  active silences, turns a quiet off switch into something the team sees every day.
- **The heartbeat is a security control too.** Stopping the pager, or pointing a receiver's webhook
  somewhere else, cuts every page at once. The Watchdog's heartbeat makes that loud within a minute,
  whoever did it and however.
- **The alarm path must not share the fault.** `oncall-heartbeat` raises its alarm straight to ntfy. If ntfy
  itself is down, or `mon` is, the alarm can't leave either: that is why heartbeat services run somewhere
  else (see Further consideration).

## Summary

- Every page depends on a chain of programs, and when one of them stops nothing says so: a broken chain and a
  quiet night look the same.
- The Watchdog is an alert that always fires, so its absence is the news. It needs a listener that expects it
  and raises the alarm.
- A heartbeat proves the path only up to where the beat is heard, and its alarm must leave on a path that
  doesn't use what it watches.
- Alertmanager checks the repeat at each group interval, so those two timers set the beat, and the beat must
  come well inside the watcher's limit.
- You stopped the pager, and the watcher raised its alarm on your topic 40 seconds after the last beat, without
  the pager.
- A silence keeps matching alerts from every receiver, but the alerts are still in Alertmanager, where a query
  for silenced alerts shows them.
- A good silence has narrow matchers, a short duration, an author and a reason, and is expired when the change
  is done.
- A forgotten, broad silence hid a real outage while the heartbeat stayed fresh. Your guard now flags any
  silence longer than two hours.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Paging path | the chain a page travels: Prometheus, Alertmanager, the pager, ntfy | The paging path, and how it fails quietly |
| Metamonitoring | checking that the monitoring itself works, best with a test of the whole path | The paging path, and how it fails quietly |
| Watchdog | an alert that always fires, so that something should arrive at the far end all the time | An alert that always fires: the Watchdog |
| Heartbeat (dead man's switch) | a monitor that expects a regular signal and raises the alarm when it stops | The heartbeat: someone has to notice the silence |
| Stale | the watcher's word for a heartbeat with no beat for 40 seconds | The heartbeat: someone has to notice the silence |
| Silence | a mute for the alerts that match all its matchers, for a given time, made at run time | Silences |
| Matcher | a label test; an alert must pass all of a silence's matchers to be muted | Silences |
| Suppressed | the state of an alert that Alertmanager holds but sends to nobody | Part 2 — Silence a planned change |
| Inhibition | a rule in the configuration file that holds back some alerts while another alert fires | Silences |
| Expire | to end a silence now by setting its end to this moment | Part 2 — Silence a planned change |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check oncall-watchdog
```

## Further consideration

1. The watcher runs on `mon`, next to everything it watches. If `mon` loses power, the Watchdog, the
   pager, ntfy and the watcher all stop together, and nothing raises an alarm. Where would you run the
   heartbeat check for Copperleaf, and how would its alarm reach you if the office's network were down too?
2. The Watchdog proves Prometheus can evaluate a rule and Alertmanager can deliver a notification. It
   doesn't prove the shop's probes are still being scraped. How would you notice that `cust1`'s ops-probe
   stopped answering, so `ShopDownFromCustomer` could never fire for it?
3. Copperleaf's rule is "two hours at most" for a silence. A change window of six hours would need three
   silences in a row. Is that friction good, or would you rather allow long silences with a second person's
   approval? What would each cost at 03:00?
4. A silence on `service="shop"` hid every shop alert. Could the team's alert rules or labels be designed so a
   change silence can be narrow by default, for example a `change` label set by the deploy itself?
5. The heartbeat pages a pretend person, `heartbeat`, and the watcher acknowledges each beat. What would
   happen to the pager's numbers (pages per shift, time to acknowledge) if you counted those pages, and how
   would you keep them out of an on-call review?

## Reference

- [Prometheus: Alerting practices, Metamonitoring](https://prometheus.io/docs/practices/alerting/): "It is
  important to have confidence that monitoring is working"; alerts on the monitoring pieces themselves, and a
  blackbox test of the whole path to the notification (Introduction, Concepts).
- [kube-prometheus: `kubePrometheus-prometheusRule.yaml`](https://raw.githubusercontent.com/prometheus-operator/kube-prometheus/main/manifests/kubePrometheus-prometheusRule.yaml):
  the `Watchdog` rule, `expr: vector(1)`, `severity: none`, its summary and description (Introduction, Concepts, Part 1).
  Read Dec 25.
- [kube-prometheus: `alertmanager-secret.yaml`](https://raw.githubusercontent.com/prometheus-operator/kube-prometheus/main/manifests/alertmanager-secret.yaml):
  the default Alertmanager route with a child route `alertname = Watchdog` to a receiver of its own
  (Introduction, Part 1).
- [kube-prometheus runbook: Watchdog](https://runbooks.prometheus-operator.dev/runbooks/general/watchdog):
  "This is an alert meant to ensure that the entire alerting pipeline is functional"; always firing, against
  a receiver; "If not firing then it should alert external systems" (Concepts).
- [Prometheus: query functions, `vector()`](https://prometheus.io/docs/prometheus/latest/querying/functions/):
  "converts the scalar s to a float sample and returns it as a single-element instant vector with no labels"
  (Concepts).
- [Prometheus: command-line flags](https://prometheus.io/docs/prometheus/latest/command-line/prometheus/):
  `--rules.alert.resend-delay`, "Minimum amount of time to wait before resending an alert to Alertmanager",
  default `1m` (Concepts, Implementation notes). Read Dec 25.
- [Prometheus: alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/):
  an alert is active "whenever the alert expression results in one or more vector elements"; `for` and the
  pending state (Concepts).
- [Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/): `group_wait`
  (default 30s), `group_interval` (5m, "a recurring timer that starts as soon as group_wait has elapsed"),
  `repeat_interval` (4h, "How long to wait before repeating the last notification"), and "it should be a
  multiple of the group_interval", rounded up otherwise; inhibit rules (Concepts, Part 1). Read Dec 25; the
  lab runs Alertmanager 0.35 (measured Dec 29).
- [Alertmanager: overview, Silences and Inhibition](https://prometheus.io/docs/alerting/latest/alertmanager/):
  "Silences are a straightforward way to simply mute alerts for a given time"; "configured based on matchers,
  just like the routing tree"; an alert must match all the matchers of an active silence (Concepts, Parts 2–3).
- [Prometheus: Alerting overview](https://prometheus.io/docs/alerting/latest/overview/): "Alerting with
  Prometheus is separated into two parts"; the Alertmanager's silencing, inhibition, aggregation and
  notifications (Concepts: the paging path). Read Dec 26.
- [Alertmanager CHANGELOG](https://github.com/prometheus/alertmanager/blob/main/CHANGELOG.md): 0.0.2
  (2015-06-09), "Fixed silences.json permissions in Docker image"; 0.1.0 (2016-02-23), "a full rewrite of the
  Alertmanager" (Part 2: going deeper, how old silences are). Read Dec 26.
- [Alertmanager 0.35 `notify/retry_stage.go`](https://github.com/prometheus/alertmanager/blob/v0.35.0/notify/retry_stage.go):
  the `log/slog` calls `"Notify attempt failed, will retry later"` with `attempts`, `reason` and `err`,
  and `"Notify success"` (Concepts: the log sample). Read Dec 29.
- [Alertmanager README: amtool](https://github.com/prometheus/alertmanager/blob/main/README.md): `amtool
  silence add`, `query`, `query -q`, `expire`, `-o extended`, and the config file's `author`, "unset defaults
  to your username" (Parts 2–3).
- `amtool silence add --help`, `amtool alert query --help` (Alertmanager 0.27 in pyite/host, captured Dec 25):
  `--author` default the login user, `--duration` default `1h`, `--comment`; "If none of these flags is given,
  only active alerts are returned" (Parts 2–3).
- [Healthchecks.io documentation](https://healthchecks.io/docs/): "It raises an alert as soon as a ping does
  not arrive on time"; "a dead man's switch for processes that need to run continuously" (Introduction, Concepts).
- [ntfy: subscribe API](https://docs.ntfy.sh/subscribe/api/): `/<topic>/json`, one JSON message per line,
  `poll=1`, `since=` with a duration or a message id; the message fields `id`, `time`, `event`, `title`
  (Concepts: how the watcher reads the topic).
- [ntfy: configuration, rate limiting](https://docs.ntfy.sh/config/): `visitor-request-limit-burst` (60),
  `visitor-request-limit-replenish` (5s), `visitor-request-limit-exempt-hosts`, HTTP 429 (Implementation
  notes).
- `docs/ITOPS_COMPONENTS.md` §2 (PYITE): pyite-pager's `?to=` and `?source=`, `to=` must name a person in
  `people`, one page per firing notification, acknowledgments over the API (Part 1).
- Captured for this workbook (Dec 25) from whole-lab dispatcher runs of `oncall-watchdog` (CI laptop and the
  Mac's VM): every output above; the first-beat timing from the proving run for that fix.
