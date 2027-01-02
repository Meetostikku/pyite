# Play a shift, count the pages, tune it

## Introduction

**Where this lab picks up.** `oncall-reading-fatigue` tells the story of alert fatigue, from alarms in hospitals
to Google's site reliability engineering (SRE) book, and defines the counts this lab takes: pages, duplicates,
night pages and pages that needed nothing. `oncall-primer` tells where on-call itself came from. Here the counts
stop being definitions and become measurements of one shift.

**The problem it solves.** Everyone on a rotation has an opinion about the pager, and opinions are hard to act
on. The SRE book puts the goal in numbers: at most 2 incidents per 12-hour shift, and noisy alerts tuned "to
approach a 1:1 alert/incident ratio", one page per real problem ([SRE book ch.
11](https://sre.google/sre-book/being-on-call/)). Reaching that means knowing where the extra pages come from,
changing the configuration, and then checking that the real outage still pages. Tuning that quiets the pager by
hiding real problems is worse than the noise.

**Where this lab fits.** It is the third and last lab of the `oncall-shift` series in the module "On-call: who
gets the page". It plays a shift through the routes of `oncall-shift-route` and the escalation of
`oncall-shift-escalate`, twice, and compares the runs. `oncall-watchdog` comes next and asks what happens when
paging itself stops.

## Before you start

- `oncall-shift-route` and `oncall-shift-escalate`: routes by severity, the rotation, escalation and
  acknowledgment. Your copies in `/root/oncall` carry all of it into this lab.
- `oncall-reading-fatigue`: the counts this lab measures, and what `group_by`, `repeat_interval` and
  `inhibit_rules` do to them.
- `auto-observability-alerts`: alert rules and `for:`. The rules stay the Observability team's here.

## Scenario

You have routes and an escalation policy, but no idea yet whether they make a shift bearable. Opinions about
alerting are cheap; counts are not. In this lab you play a scripted shift of real faults on Copperleaf's
network, once with the configuration the team found and once with yours, and count what reached a person:
pages, duplicates, pages in the night, pages that needed nothing, and, the one number that must never get
worse, whether the real outage paged.

The faults are real. `oncall-shift play` asks `oncall-node` on each router or web server to break something,
Prometheus sees it through the customers' probes and the nodes' metrics, the rules fire, and Alertmanager
and the pager do whatever the configuration in use tells them. Nothing is simulated after the fault.

> **The lab compresses time.** A lab day is 20 minutes: four 5-minute shifts (you, jo, you, jo), with the
> night, the quiet hours, from minute 10 to 20. The shift you play is the first 15 minutes of a lab day, so
> its outage lands in the night. Real shifts are 12 hours or a week; the Google Site Reliability Engineering
> (SRE) book's budget of 2 incidents counts per 12-hour shift.

| Node | Role | Address |
|---|---|---|
| `mon` | your terminal; Prometheus, Alertmanager, pyite-pager, ntfy, the clock and the shift player | `eth1` `192.168.0.12/24` |
| `core1`, `core2` | FRRouting (FRR) cores; the link `core1 eth3`–`core2 eth3` flaps in the shift | `192.168.0.3`, `.4` |
| `edge2` | FRR edge; its Border Gateway Protocol (BGP) session to `isp2` drops in the shift | `192.168.0.2` |
| `web1`, `web2` | the shop; `web1`'s log disk fills, then both stop in a bad deploy | `192.168.0.31`, `.32` |
| `cust1`, `cust2` | customers whose probes see the shop the way a buyer does | `192.168.0.41`, `.42` |
| `git` | Gitea, `netops/ops`: the tickets your warnings open | `192.168.0.11` |

## Concepts for this lab

### The shift

The player runs the same four faults on every run, and cleans up the disk fault, at fixed seconds after the
lab day starts:

| At | Fault | Alert | `severity` | Needs a person? |
|---|---|---|---|---|
| +30 s | `core1`'s link to `core2` goes down 15 s, up 30 s, four times | `LinkDown` | info | no: OSPF (Open Shortest Path First) routes around it |
| +150 s | `/var/log/shop` on `web1` fills to 92 % | `DiskFilling` | warning | yes, in working hours |
| +330 s | `edge2`'s BGP session to `isp2` is shut for 45 s | `BGPPeerDown` | warning | not really: `isp1` carries the shop |
| +600 s | `web1`'s log is cleaned; the night begins | — | — | — |
| +630 s | a bad deploy stops nginx on `web1` and `web2` for 150 s | `ShopDownFromCustomer`, `WebDown` | critical | yes, now: the real outage |
| +900 s | the shift ends; every node is reset | — | — | — |

`oncall-shift play` resets the lab's clock first, so the shift always starts a lab day: you hold the pager for
the first two faults and the outage, jo for the BGP blip.

### The counts

The **Experiments** tab reads the pager's log for the shift's window and turns it into tiles:

| Tile | Counts | Points at |
|---|---|---|
| Pages to a person | `page` events: notifications that paged the primary | grouping, routing |
| Escalations | messages at step 1 or later: nobody acknowledged in time | acknowledging, the policy's waits |
| Duplicate pages | pages for an alert that had already paged in this shift | `group_by`, `repeat_interval`, flapping |
| Pages in quiet hours | pages in the clock's night | what may page at night |
| Pages that needed nothing | marked `no-action`, or not marked and not `ShopDownFromCustomer` or `DiskFilling` | routing by severity |
| Outage paged someone | yes if a `ShopDownFromCustomer` alert reached a person | never tune this away |
| Outage: fault to page | seconds from the deploy going bad to its first page | a system time, never a target for you |

`acted:` in the lab's file says which alerts need someone: the outage and the filling disk. Mark a page
yourself (`pyite-pager mark P0007 --by you acted`) and your mark counts instead.

### The three settings you tune

**`group_by`** decides which alerts share one notification. `'...'` groups by every label: each customer
and each server is its own group, so one outage seen by two customers through two servers is six pages.
`[alertname, service]` makes it one page per kind of problem per service, listing every alert in it. It is
"one only wants to get a single page", in the words of Alertmanager's concepts page.

**`repeat_interval`** is how long Alertmanager waits before sending a group that is still firing again. The
found value is 2 minutes: an alert that keeps firing pages again every 2 minutes, and each repeat is a
duplicate. Alertmanager's default is 4 hours; the tuned value here is 1 hour.

**`inhibit_rules`** mute some alerts while another fires. With `source_matchers` `ShopDownFromCustomer`,
`target_matchers` `WebDown` and `equal: [service]`, the per-server alerts say nothing new while customers
can't reach the shop at all, so they are held back, but only for the same `service`. The documentation's
warning applies: an alert that matches both sides can't be inhibited by another one that does, so keep the
two sides apart.

### A page that never hears the end

The rotation lives in Alertmanager: your route is active only in `you-shift`, jo's only in `jo-shift`, and
Alertmanager's documentation says a route outside its active time interval sends no notifications.

A page
you got just before the shift change can therefore miss its **resolved** message: the alert ends in jo's
shift, your route is silent then, and jo's route never paged it. The page stays open in the pager, where it
can escalate and turn the next page about the same alert into a duplicate.

The fix is a route that is never
muted and pages nobody: `resolver`, first among the critical routes with `continue: true`, sends every
notification to `oncall-ticket`'s `/resolved`, which drops the firing alerts and hands only the ended ones
to the pager. (The pager's own `rotation` has no such gap; this lab keeps
the rotation in Alertmanager so the routing tree shows it.)

### Quiet because blind

Every one of these settings removes pages, and so does turning the pager off. A configuration that pages
less is only better if the outage still pages. That is why the tiles include **Outage paged someone**, and
why the lab's first verdict rule is about it: "The real outage paged nobody: this configuration is quiet
because it is blind."

Noise blinds too, just more slowly. The SRE book tells of Google's Bigtable team, whose email and paging
alerts fired so often that it "often missed the problems that actually affected users". Its fix was not
silence: it worked on Bigtable's performance, set a temporary, looser latency target, and turned off the email
alerts, which gave it "breathing room to actually fix the longer-term problems"
([SRE book ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)). Fewer pages and the outage
still paging are the two halves of the same goal, which is why the lab counts both.

## Part 1 — Play the shift as the team found it

```show
title: "The shift, minute by minute"
text: "The four faults oncall-shift plays and the disk's cleanup, who holds the pager for each, and the alert each raises."
simplifies: "The flap's four cycles are one cell; ShopDown is short for ShopDownFromCustomer."
scene:
  type: lanes
  from: "oncall-shift FULL plan and oncall-clock's day (configs/mon.sh); alerts from rules.yml"
  lanes: [{who: on call}, {fault: fault}, {alert: alert}]
  slots: [{t30: "+30 s"}, {t150: "+150 s"}, {t330: "+330 s"}, {t600: "+600 s"}, {t630: "+630 s night"}, {t900: "+900 s"}]
simulate:
  - caption: "+30 s. The core1–core2 link flaps four times. OSPF routes around it each time; LinkDown is info, and needs nobody."
    pins: {now: t30}
    mark: {who.t30: you, fault.t30: {text: "core link flaps x4", tone: warn}, alert.t30: {text: "LinkDown (info)", tone: muted}}
  - caption: "+150 s. web1's log disk fills to 92 %. DiskFilling is a warning: someone must clean it, this week."
    pins: {now: t150}
    mark: {who.t150: you, fault.t150: {text: "web1 disk 92 %", tone: warn}, alert.t150: {text: "DiskFilling (warning)", tone: info}}
  - caption: "+330 s, jo's shift. edge2's session to isp2 is shut for 45 s; isp1 still carries the shop."
    pins: {now: t330}
    mark: {who.t330: jo, fault.t330: {text: "edge2–isp2 down 45 s", tone: warn}, alert.t330: {text: "BGPPeerDown (warning)", tone: info}}
  - caption: "+600 s. web1's log is cleaned and the lab's night begins. The pager is yours again."
    pins: {now: t600}
    mark: {who.t600: {text: "you, night", tone: warn}, fault.t600: {text: "disk cleaned", tone: ok}}
  - caption: "+630 s, at night. A bad deploy stops nginx on both web servers for 150 s: the shop is down for every customer. This is the one that must page."
    pins: {now: t630}
    mark: {who.t630: {text: "you, night", tone: warn}, fault.t630: {text: "web1 + web2 down", tone: bad}, alert.t630: {text: "ShopDown + WebDown", tone: bad}}
  - caption: "+900 s. The shift ends and every node is reset. The tiles count what reached a person in between."
    pins: {now: t900}
    mark: {fault.t900: {text: "all reset", tone: ok}}
```

**Predict:** with everything paging you, grouped by every label and repeated every 2 minutes, roughly how
many pages will this 15-minute shift make? How many of them will need you?

**Task 1.** Play the shift with the configuration as the team found it.

**In the viewer.** Open the **Viewer** and its **Experiments** tab. Set **Alert configuration** to
**As the team found it** and press **▶ Run**. The lever runs `oncall-alerts use found` on `mon`, and the run
then plays the whole shift, about 16 minutes including the wait for the lab day to start. While it plays,
follow it on `mon`:

```bash on:mon
oncall-clock show
pyite-pager pages
```

When the run ends, read the tiles and the verdict, and press **Pin this run**: the next run is drawn
against it. `oncall-shift list` on `mon` lists every shift played and the configuration each ran with;
`oncall-shift pages` lists what the last one paged, one line per page:

```bash on:mon
oncall-shift list
oncall-shift pages
```

The lab's own tests play the same four faults squeezed into 70 seconds (`oncall-shift play --short`). In a
run of the whole lab on Dec 24 that short shift, with the configuration as found, paged twelve times (the
first lines are the route lab's test alerts, still firing and repeating):

```text
shift-20261224T180831Z  18:08:31–18:09:41  short  found alerts
18:08:34  +    3 s  P0006  critical RouteTestCritical  (dup of P0005)
18:08:34  +    3 s  P0007  warning  RouteTestWarning
18:08:40  +    9 s  P0008  info     LinkDown
18:08:40  +    9 s  P0009  info     LinkDown
18:08:44  +   13 s  P0010  warning  BGPPeerDown
18:09:24  +   53 s  P0011  critical ShopDownFromCustomer
18:09:24  +   53 s  P0012  critical ShopDownFromCustomer
18:09:24  +   53 s  P0013  critical WebDown
18:09:24  +   53 s  P0014  critical WebDown
18:09:24  +   53 s  P0015  critical WebDown
18:09:24  +   53 s  P0016  critical WebDown
18:09:36  +   65 s  P0017  warning  DiskFilling
12 pages in shift-20261224T180831Z (found alerts)
```

```show
title: "What the found configuration cost"
text: "The short shift's pages with the configuration as found, counted by what they were for."
simplifies: "The 70-second shift the lab's tests play, not the 15-minute one; a full run's tiles are larger."
scene:
  type: table
  from: "oncall-shift pages, short shift, found configuration (whole-lab run, Dec 24)"
tables:
  tiles:
    columns: [pages for, found]
    rows:
      - [all pages, "12"]
      - [the link (info), "2"]
      - [warnings, "3"]
      - [the route lab's test alert, "1"]
      - [the outage, "6"]
simulate:
  - caption: "Every page went to you, whatever its severity: 12 in 70 seconds."
    mark: {tiles: {all pages: warn}}
  - caption: "Two LinkDown pages for the flapping link: information nobody needs to act on."
    mark: {tiles: {the link (info): warn}}
  - caption: "Three warnings paged too: the BGP blip, the disk, and the route lab's test warning. They need someone, in working hours."
    mark: {tiles: {warnings: warn}}
  - caption: "The route lab's test critical alert was still firing and paged again: a duplicate of the open P0005."
    mark: {tiles: {the route lab's test alert: warn}}
  - caption: "The outage was six pages: one ShopDownFromCustomer per customer and one WebDown per customer and server. It paged; that is the line a tuned configuration has to keep."
    mark: {tiles: {the outage: ok}}
```

### What happened

The found configuration has one route, so every alert reached you, and `'...'` made every label set its own
page: `LinkDown` pages for the flaps, `DiskFilling`, `BGPPeerDown`, and for the outage one `ShopDownFromCustomer`
per customer and one `WebDown` per customer and server. Every one of them that stayed firing came back
2 minutes later as a duplicate. The outage did page, at night, along with the rest.

The SRE book's budget is
2 incidents per 12-hour shift, an incident being everything with one root cause: this shift had two that
needed someone, the disk and the outage, and many more pages than that.

```quiz
question: "A shift had 2 incidents that needed someone and many times that number of pages. What does the gap point at?"
choices:
  - text: "The alert configuration: pages per incident (grouping, repeats, inhibition) and pages for things that need nobody (routing)"
    correct: true
    why: "Two incidents is within the SRE book's budget; the extra pages are what a configuration can remove."
  - text: "Reliability: the network fails too often"
    why: "The shift's faults are fixed and the same on every run; only the configuration changes the count."
  - text: "Nothing, as long as the outage paged"
    why: "The outage paging is necessary, not sufficient: every extra page makes the next one read more slowly."
```

## Part 2 — Tune: one page per problem, none for its echoes

Your copy already routes by severity (`oncall-shift-route`), so `LinkDown` is only logged and the warnings
open tickets. What remains is how many pages each problem makes. Here is the outage's burst of alerts,
posted by hand to Alertmanager, against each configuration:

```show
title: "The outage's six alerts, two configurations"
text: "Both customers see the shop and both servers down: two ShopDownFromCustomer and four WebDown alerts, posted at once."
simplifies: "The alerts were posted with amtool, not raised by the real faults; the pages tables are trimmed to the columns that matter."
scene:
  - type: terminal
    id: found
    host: "mon: as found"
    prompt: "#"
    from: "six alerts via amtool, alertmanager-found.yml, a throwaway run of mon's tools at 07:59 UTC (Dec 24)"
  - type: terminal
    id: tuned
    host: "mon: yours, tuned"
    prompt: "#"
    from: "the same six alerts, the fatigue solution's file, a throwaway run at 08:05 UTC (Dec 24)"
simulate:
  - caption: "As found: group_by '...' makes each alert its own group. Five seconds after the burst, six pages, all to you."
    run:
      found:
        cmd: pyite-pager pages
        out: |
          PAGE   CREATED (UTC)        SEV       ALERT                        TO
          P0001  2026-12-24 07:59:41  critical  ShopDownFromCustomer         you
          P0002  2026-12-24 07:59:42  critical  WebDown                      you
          P0003  2026-12-24 07:59:42  critical  WebDown                      you
          P0004  2026-12-24 07:59:43  critical  ShopDownFromCustomer         you
          P0005  2026-12-24 07:59:43  critical  WebDown                      you
          P0006  2026-12-24 07:59:43  critical  WebDown                      you
        hl: {"P0006": bad}
  - caption: "Two minutes later, repeat_interval 2m: the same alerts page again, and the pager ties each to the open page it repeats."
    run:
      found:
        cmd: pyite-pager pages
        out: |
          P0007  2026-12-24 08:01:43  critical  ShopDownFromCustomer         you   OPEN dup of P0004
          P0008  2026-12-24 08:01:43  critical  WebDown                      you   OPEN dup of P0006
        hl: {"dup of P0004": warn, "dup of P0006": warn}
  - caption: "Tuned: the inhibit rule holds back all four WebDown alerts while ShopDownFromCustomer fires for the same service."
    run:
      tuned:
        cmd: amtool alert query --inhibited
        out: |
          Alertname  Starts At                Summary                          State
          WebDown    2026-12-24 08:05:06 UTC  web1 does not answer from cust2  suppressed
          WebDown    2026-12-24 08:05:06 UTC  web2 does not answer from cust2  suppressed
          WebDown    2026-12-24 08:05:06 UTC  web1 does not answer from cust1  suppressed
          WebDown    2026-12-24 08:05:06 UTC  web2 does not answer from cust1  suppressed
        hl: {"suppressed": ok}
  - caption: "group_by [alertname, service] puts both customers' ShopDownFromCustomer in one group: one page, after group_wait (10 s), to jo, on call at 08:05."
    run:
      tuned:
        cmd: pyite-pager pages
        out: |
          PAGE   CREATED (UTC)        SEV       ALERT                        TO
          P0001  2026-12-24 08:05:16  critical  ShopDownFromCustomer         jo
        hl: {"P0001": ok}
```

The tuned page lists both alerts. Its log line carries both fingerprints (the alerts' ids) and the group key,
which names the grouping labels:

```text
{"ts": "2026-12-24T08:05:16.659Z", "event": "page", "page": "P0001", "alerts": [{"alertname": "ShopDownFromCustomer", … "customer": "cust1", … {"alertname": "ShopDownFromCustomer", … "customer": "cust2", …], "fingerprints": ["cd6c628ff8075511", "6346928df56c7570"], "severity": "critical", "group_key": "{}/{severity=\"critical\"}:{alertname=\"ShopDownFromCustomer\", service=\"shop\"}", "receiver": "pager-jo", "source": null, "primary": "jo", "dup_of": null}
```

**Predict:** which of the three settings removes the per-server pages, and which removes the second page for
the same customer two minutes later?

**Task 2.** Write the tuned routing into your copy, with the `resolver` route, and add the resolver to your test file. Task 3 puts it in use, once Task 1's shift has ended.

```bash on:mon
cat > /root/oncall/alertmanager.yml <<'YML'
# Copperleaf's routing, by severity: critical pages the person on call, warnings open a ticket, info is logged.
# Tuned after a measured shift: one page per problem, not per label set; no page for a server while the whole
# shop is already paging.
route:
  receiver: log
  group_by: [alertname, service]   # was '...': every customer and every server paged on its own
  group_wait: 10s
  group_interval: 1m
  repeat_interval: 1h              # was 2m: a firing alert paged again every two minutes
  routes:
    - matchers: ['severity="critical"']
      receiver: resolver           # new: never muted, so a page from the last shift hears that its alert ended
      continue: true
    - matchers: ['severity="critical"']
      receiver: pager-you
      active_time_intervals: [you-shift]
      continue: true
    - matchers: ['severity="critical"']
      receiver: pager-jo
      active_time_intervals: [jo-shift]
    - matchers: ['severity="warning"']
      receiver: ticket
    - matchers: ['severity="info"']
      receiver: log
inhibit_rules:
  # while customers can't reach the shop at all, the per-server WebDown alerts say nothing new
  - source_matchers: ['alertname="ShopDownFromCustomer"']
    target_matchers: ['alertname="WebDown"']
    equal: [service]
receivers:
  - name: pager-you
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=you", send_resolved: true}]
  - name: pager-jo
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=jo", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
  - name: resolver
    webhook_configs: [{url: "http://127.0.0.1:9097/resolved", send_resolved: true}]
# oncall-clock: begin
# oncall-clock: end
YML
sed -i 's/^pager-you,pager-jo /resolver,pager-you,pager-jo /' /root/oncall/routes-test.txt
oncall-routes-test /root/oncall/routes-test.txt
```

- `group_wait: 10s` (was 5 s) gives an outage's alerts from both customers time to arrive before the first
  message leaves. It also delays every first page by 5 seconds: the **Outage: fault to page** tile shows it.
- `group_interval: 1m` (was 30 s): how often a group that changed is sent again.
- `equal: [service]` keeps the inhibition to the shop: a `ShopDownFromCustomer` for another service could
  never hold back the shop's `WebDown`.
- The `resolver` route is the one change to who gets an alert: every critical alert now reaches it first,
  so the `sed` line adds it to the two critical lines of your test file (`-i` edits the file in place; `s/A/B/`
  replaces A with B on each line that starts with it). It pages nobody: `oncall-ticket`'s `/resolved` passes
  only alerts that ended on to the pager, which closes the pages that hold them.

Once the found shift has ended, `oncall-alerts use yours` checks and installs the file, and
`oncall-check tuned` reads it. Besides `group_by` and the inhibit rule, it checks that the pager's routes
wait longer than the shift's 150-second outage before sending a firing page again (`repeat_interval`):

```text
in use: yours (Alertmanager and Prometheus reloaded, the pager restarted)
correct: grouped by what matters, no repeat within the outage, WebDown held back under it, every ending reaches the pager
```

### What happened

The burst showed each setting at work on the outage. `inhibit_rules` removed the four per-server pages,
`group_by` folded two customers into one page, and `repeat_interval: 1h` means that one page does not come
back while the outage lasts 150 seconds. Severity routing, already yours, removes the flapping link and the
warnings from the pager altogether. Nothing here touches the alert rules: the same alerts fire, and
`amtool alert query --inhibited` still shows the muted ones, so nothing is hidden from someone who looks.

```quiz
question: "Which setting removes the page for WebDown on web1 while the whole shop is down?"
choices:
  - text: "The inhibit rule: ShopDownFromCustomer fires for service shop, so WebDown with the same service is held back"
    correct: true
    why: "Inhibition mutes target alerts while a source alert with the equal labels fires."
  - text: "group_by [alertname, service]"
    why: "WebDown and ShopDownFromCustomer have different alertnames, so grouping keeps them apart."
  - text: "repeat_interval: 1h"
    why: "That removes repeats of a page, not the first page for another alert."
```

## Part 3 — Play it again, and compare

**Predict:** against the pinned run, which tiles go down, which stay, and what happens to **Outage: fault to
page**?

**Task 3.** When the found shift has ended, put your configuration in use and play the same shift again.

**In the viewer.** In the **Experiments** tab, set **Alert configuration** to **Yours (/root/oncall)**
and press **▶ Run**. The lever runs `oncall-alerts use yours`. Your copy also carries `oncall-shift-escalate`'s
policy, so a page nobody acknowledges within 60 s escalates to jo: acknowledge the outage's page when it
comes (`pyite-pager ack <id> --by you --note '…'`), as you would on a real night. When the run ends, read it
against the pinned one:

```bash on:mon
oncall-shift list
oncall-check shifts
```

After the short shift was played again with yours (same run, Dec 24):

```text
shift-20261224T180831Z  18:08:31–18:09:41  short  found alerts
shift-20261224T180944Z  18:09:44–18:10:54  short  yours alerts
correct: shift-20261224T180831Z (found) 12 pages, shift-20261224T180944Z (yours) 1, and the outage still paged
```

`oncall-shift pages` for the second shift listed one page,
`18:10:41  +   58 s  P0018  critical ShopDownFromCustomer  (dup of P0011)`: the outage, once, for both
customers. The pager called it a duplicate because the found shift's outage page was still open (see
**Implementation notes**).

```show
title: "Found against yours"
text: "The two short shifts side by side: the same faults at the same seconds, two configurations."
simplifies: "The 70-second shifts the lab's tests play, counted from oncall-shift pages; a full run's tiles are larger."
scene:
  type: table
  from: "oncall-shift pages and oncall-check shifts, two short shifts (whole-lab run, Dec 24)"
tables:
  compare:
    columns: [pages for, found, yours]
    rows:
      - [all pages, "12", "1"]
      - [the link (info), "2", "0"]
      - [warnings, "3", "0"]
      - [the route lab's test alert, "1", "0"]
      - [the outage, "6", "1"]
      - [outage paged someone, "yes", "yes"]
simulate:
  - caption: "Severity routing took the link and the warnings off the pager: they went to the log and to tickets."
    mark: {compare: {the link (info): ok, warnings: ok}}
  - caption: "Grouping by alertname and service folded both customers into one page, and the inhibit rule held back the four WebDown pages."
    mark: {compare: {the outage: ok}}
  - caption: "The outage still paged. That is the line that makes fewer pages a better configuration, not a blind one."
    mark: {compare: {outage paged someone: ok}}
```

### What happened

The second run played the same faults at the same seconds, so every difference in the tiles is the
configuration's. The verdict compares with the pinned run only once the outage has paged; if it hadn't, the
first rule would have said so before anything else. That order is deliberate. A tuned configuration earns
its fewer pages by still waking someone for the shop being down, at night, within the same handful of
seconds.

**What if: quiet because blind.** Give both critical routes `active_time_intervals: [office-hours]` in your
copy, run again and look at the first tile. The outage at +630 s is in the night, so no critical route is
active: the run pages almost nobody, and the verdict says the configuration is blind. Put your tuned file
back afterward and run `oncall-alerts use yours`.

```quiz
question: "A tuned run shows half the pages of the pinned one, and Outage paged someone: no. Is it better?"
choices:
  - text: "No: it is quiet because it is blind; the real outage reached nobody"
    correct: true
    why: "Fewer pages only count as better if the pages that matter still arrive."
  - text: "Yes: half the pages is half the fatigue"
    why: "A missed outage costs customers far more than the pages saved."
  - text: "It depends on the duplicates tile"
    why: "No duplicate count makes up for the outage paging nobody."
```

## Implementation notes

<details class="deeper"><summary>What the counts can and can't see</summary>

- **Duplicates** count pages the pager tied to an open page (`dup_of`) and pages whose alerts had already
  paged in the shift's window, so a flapping alert that resolves and fires again is a duplicate too.
- Without the `resolver` route, a page sent in one shift may never get its resolved message if the alert ends
  after the shift changes (see **A page that never hears the end**). The found configuration has one
  receiver and no rotation, so it doesn't have the gap; a rotation without the resolver would.
- Switching configurations has a gap of its own. In a test run (Dec 24, two short shifts back to back), the
  four `WebDown` pages from the found shift were still open after the switch (`pyite-pager pages --open`),
  and the next shift's outage page was counted as a duplicate of an outage page from the found shift. Acknowledge or mark the found
  run's open pages (`pyite-pager pages --open`) before you compare, or play the found run again after yours.
- **Pages that needed nothing** trusts marks over the lab's list: mark a page `acted` or `no-action` with
  `pyite-pager mark` and the tile uses your word.

</details>

## Security lens

- Inhibition and silences are powerful mutes. A rule with a broad source (any critical alert) or no `equal`
  could hold back alerts for other services during one service's outage. Review inhibit rules like routes,
  and keep their sides apart, as the documentation advises.
- `amtool alert query --inhibited` and `amtool silence query` show what is being held back. Someone who can
  post to Alertmanager's application programming interface (API) on `:9093` can post a fake `ShopDownFromCustomer` that inhibits the real
  per-server alerts. Keep the API on the management network, behind authentication.
- A tuning change is a change to who gets woken up: put it through the same routing tests and review as any
  other configuration, and keep the shift runs as evidence.

## Summary

- You played the same scripted shift of real faults with two configurations, so every difference in the counts
  comes from the configuration.
- As found, the short test shift made twelve pages, six of them for one outage. Tuned, it made one, and the
  outage still paged.
- Severity routing takes the alerts that need nobody now off the pager: they go to the log or to a ticket.
- Grouping by alert name and service folds what several customers see into one page. The inhibit rule holds back
  the per-server alerts while the whole shop is down.
- A longer repeat interval keeps a firing alert from paging again during the outage.
- With a rotation in Alertmanager, a page sent just before a shift change can miss its resolved message. A
  resolver route that is never muted closes that gap and pages nobody.
- A configuration that pages less is better only if the real outage still pages. Otherwise it is quiet because
  it is blind.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Duplicate page | a page for an alert that had already paged in this shift | The counts |
| Page that needed nothing | a page marked as needing no action, or left unmarked for an alert the lab expects nobody to act on | The counts |
| Fault to page | the seconds from the deploy going bad to its first page; a system time, never a target for you | The counts |
| Grouping | deciding which alerts share one notification, by the labels they have in common | The three settings you tune |
| Repeat interval | how long Alertmanager waits before sending a group that is still firing again | The three settings you tune |
| Inhibit rule | a rule that mutes some alerts while another one fires, for the same service here | The three settings you tune |
| Resolver route | a route that is never muted and pages nobody; it passes only the ended alerts on to the pager | A page that never hears the end |
| Quiet because blind | fewer pages because the outage no longer pages, not because the noise is gone | Quiet because blind |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check oncall-shift-fatigue
```

## Further consideration

1. `WebDown` is critical. With the inhibition it pages only when one server is down and the shop still
   works. Should that wake someone at night at all, or open a ticket?
2. The flapping core link no longer pages anyone. Who now finds out that the link has a real fault, and how
   soon? What would you add so it isn't forgotten?
3. The lab's shift is one scripted night. How would you measure fatigue over a real month: which counts, per
   person or per rotation, and what trend would make you act?
4. `group_wait: 10s` trades seconds of delay for one page. How would you decide that trade for a
   service whose customers notice within seconds?

## Reference

- [Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/): `group_by` and
  `'...'`, which "effectively disables aggregation entirely"; `group_wait`, `group_interval`,
  `repeat_interval` and their defaults (30s, 5m, 4h); `inhibit_rules` `source_matchers`, `target_matchers`,
  `equal`, and the both-sides case; `active_time_intervals` (Concepts, Parts 2–3). Read Dec 24; the lab runs
  Alertmanager 0.27.0.
- [Alertmanager: concepts](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, "one only
  wants to get a single page"; inhibition (Concepts).
- [Google SRE book, ch. 11 "Being On-Call"](https://sre.google/sre-book/being-on-call/): 2 incidents per
  12-hour shift, an incident as everything with one root cause, noisy alerts tuned "to approach a 1:1
  alert/incident ratio", fatigue making serious alerts "treated with less attention" (Introduction, Scenario, Part 1).
- [Google SRE book, ch. 6 "Monitoring Distributed Systems"](https://sre.google/sre-book/monitoring-distributed-systems/),
  "Bigtable SRE: A Tale of Over-Alerting": alerts so frequent the team "often missed the problems that actually
  affected users"; performance work, a temporary latency target at the 75th percentile, email alerts turned off;
  "breathing room to actually fix the longer-term problems" (Concepts: quiet because blind). Read Dec 26.
- [Google SRE Workbook, ch. 8 "On-Call"](https://sre.google/workbook/on-call/): pager load per shift and
  watching it over time (Further consideration).
- `docs/WORKBOOK_ICD.md` §8.11 "Shift runs" and `labctl/pyite/shift.py` (PYITE): the tiles and how each is
  counted from the pager's log; `docs/ITOPS_COMPONENTS.md` §2: `dup_of`, marks, the untested resolved case
  (Concepts, Implementation notes).
- Captured for this workbook (Dec 24) in throwaway `pyite/host` containers on the CI laptop running mon's own
  tools from `configs/mon.sh` with Alertmanager 0.27.0 and pyite-pager (ntfy stubbed): the six-alert burst
  against both configurations and `oncall-alerts use yours` (Part 2). `oncall-check tuned` comes from a run
  of the whole lab through the project's test dispatcher (Dec 25, all three checks passing). `oncall-shift list`,
  `oncall-shift pages` and `oncall-check shifts` come from a run of the whole lab through the project's test
  dispatcher (Dec 24, two short shifts, all three checks passing); a full 15-minute run's tiles were not
  captured.
