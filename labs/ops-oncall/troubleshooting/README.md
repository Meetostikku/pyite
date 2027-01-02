# On-call troubleshooting

## Introduction

**Where this lab picks up.** `oncall-primer` tells where on-call came from, and the labs after it built
Copperleaf's paging piece by piece: routes by severity and rotation in `oncall-shift-route`, escalation in
`oncall-shift-escalate`, tuning in `oncall-shift-fatigue`, and a check on the paging path in `oncall-watchdog`.
This lab is what comes after building: keeping it right while other people change it.

**The problem.** Paging configuration is never finished. A team edits it as people join, leave and swap shifts,
often by hand and in a hurry, and a mistake in it doesn't show as an error. It shows as a page that goes
somewhere it shouldn't, or nowhere. The people who notice see a symptom on their phone, not a cause. Working
back from that symptom to one line of configuration, and proving the fix with a test before it goes in, is the
skill this lab practices. The method, and why a fixed method beats a first guess under pressure, is in Concepts
below.

**Where this lab fits.** It is the last lab of the module "On-call: who gets the page": three tickets, each from
a person who saw something go wrong with their pages. It uses the same tools as the labs before it,
Alertmanager, `amtool` and the pager's log, and changes no alert rules.

## Before you start

- `oncall-shift-route`: routes by severity, `active_time_intervals`, `continue`, and a routing test file for
  `amtool config routes test`.
- `oncall-shift-escalate`: the pager's escalation policy, acknowledgments and the pager's log.
- `oncall-shift-fatigue`: duplicates and `dup_of`, grouping and inhibition, counted over a shift.
- `auto-observability-alerts`: the alert rules themselves. This lab doesn't change them; it is about the people
  the alerts reach.

## Scenario

A week has passed since the shift labs. The team kept the routing you built and has changed it a few times
since, by hand and in a hurry, the way configuration grows. Three people have written to you. Each saw a
symptom on their phone or in a log, not a cause. Find each cause, fix it in your copy of the configuration,
prove the fix with `amtool` before it goes in, and confirm it the way the person who wrote would.

**This lab runs on real time.** The shift labs squeezed a day into 20 minutes so a whole rotation fit in one
sitting. A time zone means nothing on a squeezed clock, so this lab has no lab clock: the rotation is written
in real hours, at Copperleaf's office in Denver, Colorado. This week it is:

- **you**: on call around the clock, all week, as the primary;
- **jo**: paged together with you during her shift at the Denver office, when she is in the office and can start
  at once: ten hours every day this week. Outside her shift she is not on the rotation;
- **escalation** in the pager, as you set it up in `oncall-shift-escalate`: a page nobody acknowledges goes on to
  jo after 60 seconds and to lee after 120. Real rotations run a week or more per person; the 60 seconds are the
  lab's, picked so you can watch a step.

**jo's shift depends on when you start the lab.** The lab sets it when it first boots: it begins at the next full
hour in Denver plus four hours, and runs ten hours. So jo is off shift when you start, and she stays off for
four to five hours, long enough for the first ticket's mistake to show at once, whatever the hour or the day.
Read the times for your run with **jo's shift this week** (in **Tests**), or in the comment above `jo-days` in
the team's file. The cards below are from one run; your times will differ, the mistake won't.

Everything you work with is on `mon`, your terminal:

| Node | Role | Address |
|---|---|---|
| `mon` | Prometheus, Alertmanager 0.27, `pyite-pager` and ntfy; your terminal | `eth1` `192.168.0.12/24` |
| `git` | Gitea, the ops tracker (`netops/ops`), where Alertmanager's ticket receiver opens issues | `eth1` `192.168.0.11/24` |
| `edge1`, `edge2` | FRRouting (FRR) edges, autonomous system (AS) 64500, to isp1 and isp2 | `eth1` `.1`, `.2` |
| `core1`, `core2` | the site cores, open shortest path first (OSPF) area 0, in front of web1 and web2 | `eth1` `.3`, `.4` |
| `isp1`, `isp2` | the two Internet providers, AS 64511 and AS 64512 | loopbacks `10.255.1.1`, `.2` |
| `web1`, `web2` | the shop, one web server per site | `eth1` `.31`, `.32`; `198.51.100.10`, `.74` |
| `cust1`, `cust2` | customers behind isp1 and isp2, probing the shop | `eth1` `.41`, `.42` |
| `sw1` | the ops local area network (LAN) switch | |

The ops LAN `192.168.0.0/24` is management only; every Internet Protocol (IP) address is in the **IPAM** (IP Address Management) panel. On `mon`:

| File | What it is |
|---|---|
| `/etc/alertmanager/alertmanager.yml` | Alertmanager's configuration **in use** |
| `/etc/pyite-pager/pager.yaml` | the pager's configuration in use (people, escalation, its own time zone) |
| `/root/oncall/alertmanager.yml`, `pager.yaml`, `rules.yml` | **your copies**: edit these |
| `/var/log/pyite-pager.jsonl` | the pager's log: one JavaScript Object Notation (JSON) line per event (page, send, escalate, ack, resolve) |

`oncall-alerts use yours` checks your copies (`amtool check-config`, `promtool check rules`, `pyite-pager check`),
changes nothing if one fails, and otherwise puts them in use and reloads. `oncall-alerts use found` puts the
team's files back as you found them.

> **What's real here.** Prometheus, Alertmanager, amtool and ntfy are the real programs. `pyite-pager` is a
> small program written for these labs, standing in for a paging service: it turns each notification
> Alertmanager sends it into a page, sends it to the person's ntfy topic, escalates and takes
> acknowledgments, and logs every step. Nothing in this lab fires an alert by itself: you fire test
> alerts with `amtool alert add`.

## Concepts for this lab

### A method for a paging problem

A page has more parties than it seems: the alert rule, Alertmanager's routing tree, the time intervals a
route names, the receiver and each of its integrations, the pager, and the person's phone. The method is the
same for every ticket:

1. **Start from the person's evidence**: the page id, the time on their phone, the count in a log. Write the
   time down in Coordinated Universal Time (UTC) and in the office's time, because the programs in the path don't all use the same clock.
2. **Follow the alert through each party.** Which routes does the alert match, in which order, and which of
   them are muted or active right now? Which receiver does each one name, and where does each of its
   integrations send the notification? What did the pager make of each one, and who did it send each page to,
   at which step?
3. **Compare what the configuration says with what happened**: the receivers `amtool` lists, the pages and
   their `receiver` and `dup_of` in the pager's log, the clock of each party.
4. **Fix the cause in your copy**, test the copy with `amtool` before it goes in, then `oncall-alerts use yours`.
5. **Confirm** with the person's evidence: a test alert, and the pages it really made.

A fixed method is a guard against your own first guess. The site reliability engineering (SRE) book's
chapter "Being On-Call" warns that under stress people lean toward "unreflective and unconsidered (but
immediate) action", and gives an example: when the same alert pages for the fourth time in a week, and an
external infrastructure system caused the first three, "it is extremely tempting to exercise confirmation
bias" and blame the old cause again.

For outages of complex systems it prefers the deliberate way of
thinking, because "Intuition can be wrong and is often less supportable by obvious data"
([SRE book ch. 11](https://sre.google/sre-book/being-on-call/)).
Following each party in turn, and writing down what each one did, keeps the evidence ahead of the hunch.

### Where each piece of state lives

| Question | Where to ask |
|---|---|
| Which routes exist, in which order, with which matchers, `continue` and receiver | `amtool config routes show --config.file=FILE` |
| Which receivers an alert with these labels reaches | `amtool config routes test --config.file=FILE LABELS...` |
| When a route may notify | the route's `active_time_intervals` and `mute_time_intervals`, and the `time_intervals:` they name |
| Where a receiver sends | its `webhook_configs:` in the file, one entry per integration |
| Which pages were made, through which receiver, for whom | `pyite-pager pages`, and the `page` events in `/var/log/pyite-pager.jsonl` |
| Whether a person got a page or an escalation step | `send` events: `step` 0 is the primary, 1 and up are escalation steps |
| Who a page goes on to when nobody acknowledges it, and when | the pager's `escalation:` in `/etc/pyite-pager/pager.yaml`; its `escalate` events in the log |
| What time it is for each party | `date -u`; `TZ=America/Denver date` |

### How Alertmanager walks the routing tree

Every alert enters at the top route, which matches everything, and is tried against the child routes in the
order they are written. Alertmanager's documentation puts it this way: if `continue` is false, the default,
"it stops after the first matching child"; if `continue` is true on a matching route, "the alert will continue
matching against subsequent siblings". So the order of the routes is part of what they mean. A route written
first takes the alerts it matches away from every route after it, unless it says `continue: true`.

`amtool config routes test` walks the tree the same way and prints the receivers of every route the alert
matched, in tree order. It doesn't look at the clock, and that is correct: time intervals don't change which
routes match. A route outside its active time "will send notifications only when active, but otherwise acts
normally", the docs say, and that includes ending the walk when it has no `continue`. So `amtool` tells you
**where** an alert goes; the time intervals tell you **when** each of those routes may notify.

### Time intervals and time zones

A time interval is a named list of entries; each entry can give `times`, `weekdays`, `days_of_month`,
`months`, `years` and `location`. An instant is in the entry when every field it gives matches. `times`
include the start and exclude the end, so `08:00` to `18:00` ends just before 18:00. `weekdays` ranges such
as `monday:friday` include both ends.

`location` says which clock the entry is read on. The documentation: "A string that matches a location in the
IANA time zone database", such as `Australia/Sydney`, or `'Local'` for the clock of the machine Alertmanager
runs on, or `'UTC'`.

Why an IANA name rather than a fixed offset: Denver is seven hours behind UTC in winter (Mountain Standard
Time, which `date` prints as `MST`) and six in summer (Mountain Daylight Time). In the United States, daylight saving time begins at 2:00
a.m. on the second Sunday of March and ends at 2:00 a.m. on the first Sunday of November, according to the National Institute of Standards and Technology (NIST). The name
`America/Denver` carries those rules with it, so one interval stays right all year.

The pager has a clock setting of its own, `timezone:` in `pager.yaml`. It is used for the pager's own
rotation and quiet hours, which this lab doesn't use (Alertmanager says who is primary with `?to=`). Two
programs, two settings: setting one doesn't set the other.

### Receivers, integrations and pages

A receiver is a name for a list of integrations: "Configurations for several notification integrations", in
the docs. Each `webhook_configs` entry is one integration, and each integration gets its own copy of every
notification the receiver is sent: two entries are two deliveries.

`pyite-pager` makes **one page per notification** it receives, and doesn't de-duplicate before sending, as a
real paging service with de-duplication turned off wouldn't. It writes a `page` event for each one, naming
the Alertmanager `receiver` it came through, the `primary` (the person in `?to=`), an optional `source`
(from `?source=`) and `dup_of`: the id of the earliest page still open, not acknowledged and not resolved, that
carries one of the same alerts. And each page escalates on its own, through the pager's escalation steps,
whether or not it is a duplicate.

The SRE book's "Being On-Call" chapter says why a duplicate matters: "Noisy alerts that systematically generate
more than one alert per incident should be tweaked", so that the person on call can "focus on the incident
instead of triaging duplicate alerts".

### How the pager escalates a page

Alertmanager decides who is paged first: the person in each receiver's `?to=`. Everything after that is the
pager's. Its `escalation:` in `pager.yaml` is a list of steps, each with `after` (seconds since the page was
made) and `to` (a name from its `people:`). While a page is neither acknowledged nor resolved, each step whose
time has come is taken once, in order:

- the pager writes an `escalate` event with the `step` number (1 is the first step after the primary), its `to`
  and `after`, and `skipped`, which is true when that person already has this page;
- if the step isn't skipped, it sends the page to that person, and writes a `send` event with the same `step`;
- after the last step nothing more happens: the page stays open until someone acknowledges it.

An acknowledgment or a resolve stops the steps. When the alert resolves, every person the page reached gets
the resolved message too (a `send` with `kind` `resolved`), escalation steps included. The steps are the same
for every page, whoever the primary was, and Alertmanager's file says nothing about them: `amtool` can't show
them.

So the step number on a `send` tells you which program chose the person: `step` 0 came from Alertmanager's
`?to=`, every other step from the pager's own list. To watch the pager on its own, without Alertmanager:

```bash on:mon
pyite-pager test --to you "test: who comes next"
```

- `test` makes a page from a made-up alert, `alertname=PagerTest`, that escalates like any other.
- `--to you` makes you its primary, as `?to=you` would; the quoted text is the page's summary.

Acknowledge it when you're done watching (`pyite-pager ack Pnnnn --by you --note test`), or it stays open.

### Firing a test alert

`amtool alert add` posts an alert to Alertmanager as Prometheus would. Give it the labels of the real alert
you want to imitate and an end time, so it resolves by itself and the next test starts clean:

```bash on:mon
end=$(date -u -d @$(( $(date +%s) + 120 )) +%Y-%m-%dT%H:%M:%SZ)
amtool alert add alertname=ShopDownFromCustomer severity=critical service=shop customer=cust1 \
  --annotation='summary="test: the shop does not answer from cust1"' --end="$end"
```

- `date +%s` is now in seconds since 1970; `$(( ... + 120 ))` adds two minutes; `date -u -d @N +FORMAT`
  prints that instant in UTC in the Request for Comments (RFC) 3339 form amtool asks for.
- `alertname=... severity=... service=... customer=...` are the alert's labels, exactly what routing matches on.
- `--annotation='summary="..."'` is the text on the page; amtool wants the value quoted inside the quotes.
- `--end` is when the alert stops firing. Alertmanager then sends a resolved notification and the pager marks
  the page resolved. A new test inside those two minutes with the same labels is the same alert: no new page.

About 10 seconds later (the route's `group_wait`) the pages appear in `pyite-pager pages`. An unacknowledged
test page escalates after 60 s, as in **How the pager escalates a page**; acknowledge it if you like:
`pyite-pager ack P0001 --by you --note test`.
Fire one alert at a time: while ShopDownFromCustomer fires, the inhibit rule holds back WebDown for the same
service, so a WebDown test fired then pages nobody.

## Part 1 — Ticket 1: jo is paged before her shift

> **Ticket.** "The pager just paged me for the shop, hours before my shift starts at the office. I'm on the
> rotation on my shift only; outside it the pager is yours. It's not the first time this week. — jo"

### Where to look

jo's evidence is a time. First see which routes a critical shop alert reaches, and which of them pages jo:

```bash on:mon
amtool config routes show --config.file=/etc/alertmanager/alertmanager.yml
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml \
  alertname=ShopDownFromCustomer severity=critical service=shop customer=cust1
```

- `config routes show` prints the routing tree as Alertmanager loads it, one line per route: its matchers, `continue: true`
  where set, and its receiver. It doesn't print time intervals.
- `--config.file=` reads that file instead of asking the running Alertmanager; here, the file in use. Point it at
  `/root/oncall/alertmanager.yml` to test your copy before it goes in.
- `config routes test` followed by labels walks the tree for an alert with those labels and prints the receivers
  it reaches, in tree order.

Then read the route that names jo's receiver and the time interval it names:

```bash on:mon
grep -n -B1 -A3 'receiver: pager-jo' /etc/alertmanager/alertmanager.yml
grep -A4 'name: jo-days' /etc/alertmanager/alertmanager.yml
```

- `grep -n` numbers the lines; `-B1 -A3` shows one line before and three after each match, so the matchers above
  a route's receiver and the intervals below it come with it. `-A4` shows the interval's four lines after its name.

And put the time of jo's page on both clocks:

```bash on:mon
jq -c 'select(.event == "page") | {ts, page, receiver, primary}' /var/log/pyite-pager.jsonl
date -u
TZ=America/Denver date
```

- `jq -c 'select(.event == "page") | {...}'` keeps only the `page` events of the log and prints the chosen
  fields on one line each (`-c`, compact). `ts` is always UTC (it ends in `Z`).
- `TZ=America/Denver date` runs `date` with the environment variable `TZ` set to the office's zone, for this one
  command; `date -u` prints the same instant in UTC.

```show
title: "One test alert, two clocks"
text: "A test ShopDownFromCustomer alert fired with the team's file, at 20:42 UTC. Read who got a page, then what time that was for jo, then her shift."
simplifies: "ntfy's side of the pages isn't shown, only the pager's log; the last grep line, receivers:, is left out."
scene: {type: terminal, host: "root@mon", prompt: "#", from: "oncall-troubleshooting on mon as deployed, test dispatcher capture, Dec 25 2026"}
simulate:
  - caption: "The pager's log: two page events for one alert, each with the receiver it came through and the person it pages. One of them pages jo, through pager-jo."
    run:
      cmd: "jq -c 'select(.event == \"page\") | {ts, page, receiver, primary}' /var/log/pyite-pager.jsonl"
      out: |
        {"ts":"2026-12-25T20:42:26.584Z","page":"P0001","receiver":"pager-you","primary":"you"}
        {"ts":"2026-12-25T20:42:26.720Z","page":"P0002","receiver":"pager-jo","primary":"jo"}
      hl: {'"receiver":"pager-jo","primary":"jo"': warn}
  - caption: "The log's times are UTC. jo's shift is in Denver's hours. The same instant, a minute later, on the two clocks:"
    run:
      cmd: date -u
      out: "Fri Dec 25 20:43:32 UTC 2026"
      hl: {"20:43:32 UTC": info}
  - caption: "In Denver it is a quarter to two in the afternoon, Mountain Standard Time."
    run:
      cmd: TZ=America/Denver date
      out: "Fri Dec 25 13:43:54 MST 2026"
      hl: {"13:43:54 MST": warn}
  - caption: "jo's route is active only in the interval it names. The lab set her shift when it booted: 18:00 to 04:00 in Denver, past midnight, so the interval has two ranges of times. Read the interval entry by entry: which times, and on which clock those times are read."
    run:
      cmd: "grep -B1 -A5 'name: jo-days' /etc/alertmanager/alertmanager.yml"
      out: |
          # jo's shift this week: 18:00 to 04:00 at the Denver office, every day
          - name: jo-days
            time_intervals:
              - times:
                  - {start_time: '18:00', end_time: '24:00'}
                  - {start_time: '00:00', end_time: '04:00'}
      hl: {"name: jo-days": info}
```

**Predict.** jo's page was a `page` event through `pager-jo`, with `primary` jo. If instead she had been reached
as the escalation step after you didn't acknowledge, which event in the log would show it, and with which
`step`?

**Predict.** Without changing anything, read `jo-days` entry by entry, as Alertmanager would. At what time on
the office's clock does jo's route start to notify, and when does it stop? Does that match **jo's shift this
week**?

**Task 1.** Make jo's route notify during her shift in Denver (**jo's shift this week**), and at no other time,
all year. Edit `/root/oncall/alertmanager.yml`, run `amtool check-config /root/oncall/alertmanager.yml`, then
`oncall-alerts use yours`. Test it with **The time in Denver and in UTC** and a test alert: whether jo gets a page
now should match whether it is her shift in Denver now.

**What the check confirms.** Reading the configuration in use, not the clock: every route that pages jo on her
shift is active every day during her shift's hours in Denver, checked every 30 minutes over a week in January
and a week in July, and inactive at every other half hour.

**What happened.** Look back at where the evidence was: a person who knew her own hours, a time in the
pager's log, and the same instant read on two clocks. `amtool` couldn't show this one, because it doesn't look
at the clock; only reading the interval against the clocks of the people and programs involved did. And a fix
to anything about time has to hold at more than one time of year: the check tries a week in January and one
in July for that reason.

> **Think about it:** your team gets someone in Berlin. Would you write each person's hours on their own clock,
> or everyone's on one clock? What does each choice cost the next person who reads the file?

## Part 2 — Ticket 2: jo was paged on your shift

> **Ticket.** "Yesterday web2 stopped answering for ten minutes. I'm on call all week, and my phone stayed quiet
> the whole time. jo got the page, off shift, and messaged me to ask if I'd seen it. — you"

### Where to look

Your phone stayed quiet, and you are on call around the clock, so this is a different question: not **when**
jo's route notifies, but **which** route took the alert. Compare the alert that went wrong with one that didn't:

```bash on:mon
amtool config routes show --config.file=/etc/alertmanager/alertmanager.yml
for a in WebDown ShopDownFromCustomer; do
  printf '%-22s ' $a
  amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml \
    alertname=$a severity=critical service=shop target=web2 customer=cust1
done
```

- The `for` loop runs the same test twice, once per alert name; `printf '%-22s '` prints the name padded to 22
  characters so the two answers line up. The other labels are the same, as Prometheus's rules give both
  alerts `severity=critical` and `service=shop`.

Then reproduce it: fire a test WebDown alert (as in **Firing a test alert**, with `alertname=WebDown` and
`target=web2`), wait 15 seconds and read `pyite-pager pages`.

```show
title: "Two critical alerts for the shop, two walks through the tree"
text: "The routing tree the running Alertmanager loaded, then where amtool sends each alert. Follow each alert down the list from the top."
simplifies: "Routes only; time intervals don't show here, because they don't change which routes match."
scene: {type: terminal, host: "root@mon", prompt: "#", from: "oncall-troubleshooting on mon as deployed, test dispatcher capture, Dec 25 2026"}
simulate:
  - caption: "Without --config.file, amtool asks the running Alertmanager (mon's amtool config names it). The top route takes everything, then the child routes in the order written: matchers, continue: true where set, receiver."
    run:
      cmd: amtool config routes show
      out: |
        Routing tree:
        .
        └── default-route  receiver: log
            ├── {alertname="WebDown"}  receiver: pager-jo
            ├── {severity="critical"}  continue: true  receiver: pager-you
            ├── {severity="critical"}  receiver: pager-jo
            ├── {severity="warning"}  receiver: ticket
            └── {severity="info"}  receiver: log
      hl: {"default-route  receiver: log": info}
  - caption: "ShopDownFromCustomer: it matches routes in turn; a route with continue: true lets it go on to the next sibling, and the first one without it ends the walk."
    run:
      cmd: amtool config routes test alertname=ShopDownFromCustomer severity=critical service=shop
      out: "pager-you,pager-jo"
      hl: {"pager-you,pager-jo": info}
  - caption: "WebDown, the same severity and service: one receiver. Which route ended its walk, and what did the routes below it never see?"
    run:
      cmd: amtool config routes test alertname=WebDown severity=critical service=shop
      out: "pager-jo"
      hl: {"pager-jo": warn}
  - caption: "A test WebDown alert, in the pager: one page, P0003, to jo, and none to you (the first 80 columns of the list; P0001 and P0002 are the shop test from Part 1, with everyone they reached)."
    run:
      cmd: pyite-pager pages | cut -c 1-80
      out: |
        PAGE   CREATED (UTC)        SEV       ALERT                        TO           
        P0001  2026-12-25 20:42:26  critical  ShopDownFromCustomer         you,sam,lee  
        P0002  2026-12-25 20:42:26  critical  ShopDownFromCustomer         jo,sam,lee   
        P0003  2026-12-25 20:50:23  critical  WebDown                      jo           
      hl: {"WebDown                      jo": warn}
```

**Predict.** Before you change anything, walk a WebDown alert for web1 down the tree by hand, route by route:
which route does it match first, and which routes below it does it never reach? Would the answer be different
at a time jo is on shift?

**Task 2.** Make a WebDown alert reach the same people as any other critical alert for the shop, whatever the
day. Change your copy, test it with `amtool config routes test --config.file=/root/oncall/alertmanager.yml ...`
for both alerts before `oncall-alerts use yours`, then fire a test WebDown alert. Test it with **Where a
critical shop alert goes**.

**What the check confirms.** In the configuration in use, `amtool config routes test` gives a WebDown alert
exactly the receivers it gives a ShopDownFromCustomer alert, and `pager-you` is among them.

**What happened.** Comparing two alerts that should be treated alike, and finding the first place their walks
part, turned "jo got my page" into one line of the tree. The tree did what it says, top to bottom; every route
is part of the meaning of the ones after it. That is why a routing test file is worth keeping, with a line for
each alert the team pages for and the receivers it must reach: run before every change, it says at once when
a change takes an alert away from someone.

> **Think about it:** sometimes one service's alerts really should reach its expert as well as the person on
> call. How would you write that, and which line in the routing test file would prove it?

## Part 3 — Ticket 3: sam still gets the shop's pages

> **Ticket.** "I moved to the platform team in November, and my phone still gets Copperleaf's shop pages, a
> minute or so after they start, and the resolved message after them. I'm not on your rotation any more, so I
> guess someone who is didn't get them. — sam"

### Where to look

sam's evidence is a name and a delay. Two programs decide who is told: start with the one you know best. Does
anything in Alertmanager's file, or in the tree it loaded, name sam?

```bash on:mon
grep -c sam /etc/alertmanager/alertmanager.yml
amtool config routes show | grep -c sam
```

- `grep -c` prints how many lines match instead of the lines themselves: `0` means the file never names sam.
- `amtool config routes show | grep -c sam` counts the same in the tree the running Alertmanager loaded.

Then reproduce it on the pager's side. Fire a test alert (as in **Firing a test alert**), don't acknowledge
it, and after a minute and again after two, read who each page was sent to, and why:

```bash on:mon
jq -c 'select(.event == "send") | {ts, page, to, step, kind}' /var/log/pyite-pager.jsonl
jq -c 'select(.event == "escalate") | {ts, page, step, to, after, skipped}' /var/log/pyite-pager.jsonl
sed -n '/^people:/,$p' /etc/pyite-pager/pager.yaml
```

- The first `jq` keeps the `send` events: the page, the person (`to`), the `step` (0 is the primary from
  Alertmanager's `?to=`, 1 and up are the pager's escalation steps) and the `kind`, `page` or `resolved`.
- The second keeps the `escalate` events: which step came due for which page, who it names, after how many
  seconds, and whether it was `skipped` because that person already had the page.
- `sed -n '/^people:/,$p'` prints the pager's file from `people:` to the end: who it can page, and what it
  does after the primary.

`pyite-pager test --to you "test: who comes next"` (in **How the pager escalates a page**) shows the same
without Alertmanager in the path.

```show
title: "One page, send by send"
text: "The test alert from Part 1, left unacknowledged, as the pager logged it over the next three minutes. Read who each send went to, at which step and how long after the page was made, and then which program chose that person."
simplifies: "Five fields of each send and six of each escalate event; the page events are in Part 1's card, the pager's summary list in the next card."
scene: {type: terminal, host: "root@mon", prompt: "#", from: "oncall-troubleshooting on mon as deployed, test dispatcher capture, Dec 25 2026"}
simulate:
  - caption: "Alertmanager's side first. Neither its file nor the tree it loaded names sam: grep counts no line in either."
    run:
      cmd: "grep -c sam /etc/alertmanager/alertmanager.yml; amtool config routes show | grep -c sam"
      out: |
        0
        0
      hl: {"0": info}
  - caption: "The pager's sends. Step 0 at 20:42:26 is each page's primary, as Alertmanager's ?to= said: you for P0001, jo for P0002. One minute later, step 1 of each page goes to sam; a minute after that, step 2 to lee. When the alert ends, everyone each page reached gets the resolved message, sam too."
    run:
      cmd: "jq -c 'select(.event == \"send\") | {ts, page, to, step, kind}' /var/log/pyite-pager.jsonl"
      out: |
        {"ts":"2026-12-25T20:42:26.720Z","page":"P0001","to":"you","step":0,"kind":"page"}
        {"ts":"2026-12-25T20:42:26.755Z","page":"P0002","to":"jo","step":0,"kind":"page"}
        {"ts":"2026-12-25T20:43:26.685Z","page":"P0001","to":"sam","step":1,"kind":"page"}
        {"ts":"2026-12-25T20:43:27.733Z","page":"P0002","to":"sam","step":1,"kind":"page"}
        {"ts":"2026-12-25T20:44:26.951Z","page":"P0001","to":"lee","step":2,"kind":"page"}
        {"ts":"2026-12-25T20:44:27.016Z","page":"P0002","to":"lee","step":2,"kind":"page"}
        {"ts":"2026-12-25T20:45:26.650Z","page":"P0001","to":"you","step":0,"kind":"resolved"}
        {"ts":"2026-12-25T20:45:26.676Z","page":"P0001","to":"sam","step":0,"kind":"resolved"}
        {"ts":"2026-12-25T20:45:26.707Z","page":"P0001","to":"lee","step":0,"kind":"resolved"}
        {"ts":"2026-12-25T20:45:26.722Z","page":"P0002","to":"jo","step":0,"kind":"resolved"}
        {"ts":"2026-12-25T20:45:26.774Z","page":"P0002","to":"sam","step":0,"kind":"resolved"}
        {"ts":"2026-12-25T20:45:26.790Z","page":"P0002","to":"lee","step":0,"kind":"resolved"}
      hl: {'"to":"sam","step":1': warn}
  - caption: "The escalate events say why: each step came due after its after seconds, and none was skipped, because nobody it named had the page yet. Which file holds the list these steps come from?"
    run:
      cmd: "jq -c 'select(.event==\"escalate\") | {ts,page,step,to,after,skipped}' /var/log/pyite-pager.jsonl"
      out: |
        {"ts":"2026-12-25T20:43:26.628Z","page":"P0001","step":1,"to":"sam","after":60.0,"skipped":false}
        {"ts":"2026-12-25T20:43:27.685Z","page":"P0002","step":1,"to":"sam","after":60.0,"skipped":false}
        {"ts":"2026-12-25T20:44:26.884Z","page":"P0001","step":2,"to":"lee","after":120.0,"skipped":false}
        {"ts":"2026-12-25T20:44:26.951Z","page":"P0002","step":2,"to":"lee","after":120.0,"skipped":false}
      hl: {'"step":1': warn}
```

```show
title: "The fixes in use, on the running lab"
text: "After the three fixes and oncall-alerts use yours: the three checks, the routing tree and the pager's steps now in use, and a test alert fired afterward."
simplifies: "The lab's own test run applied the three solutions; this card shows what it read afterward. The escalation lines are the solution's rewrite of the pager's file (PyYAML, comments dropped)."
scene: {type: terminal, host: "root@mon", prompt: "#", from: "oncall-troubleshooting on mon after the solutions, the same capture, Dec 25 2026"}
simulate:
  - caption: "Each check reads the configuration in use and passes."
    run:
      cmd: "for t in ticket1 ticket2 ticket3; do oncall-tshoot-check $t; done | fold -s -w 96"
      out: |
        correct: jo's working-hours route is active on her shift, 18:00 to 04:00 Denver time, winter 
        and summer, and never outside it
        correct: WebDown and ShopDownFromCustomer both reach pager-you,pager-jo
        correct: a page nobody acknowledges goes on to jo after 60 s, lee after 120 s, and to nobody 
        else
      hl: {"correct:": ok}
  - caption: "The tree in use: no WebDown route in front, one critical route per person."
    run:
      cmd: amtool config routes show
      out: |
        Routing tree:
        .
        └── default-route  receiver: log
            ├── {severity="critical"}  continue: true  receiver: pager-you
            ├── {severity="critical"}  receiver: pager-jo
            ├── {severity="warning"}  receiver: ticket
            └── {severity="info"}  receiver: log
      hl: {"receiver: pager-you": ok}
  - caption: "The pager's escalation in use, as the solution wrote it."
    run:
      cmd: "grep -n -A6 '^escalation:' /etc/pyite-pager/pager.yaml"
      out: |
        22:escalation:
        23-- after: 60
        24-  to: jo
        25-- after: 120
        26-  to: lee
        27-severity:
        28-  critical: 5
      hl: {"to: jo": ok}
  - caption: "A test ShopDownFromCustomer alert after the fixes is P0005, made at 20:54:35 UTC, 13:54 in Denver: off jo's shift, so Alertmanager paged you alone, and a minute later the pager's first step brought in jo. The list was read just before 20:56:12 UTC, before the alert ended (P0003 and P0004 are Part 2's WebDown test)."
    run:
      cmd: "pyite-pager pages | tr -s ' '"
      out: |
        PAGE CREATED (UTC) SEV ALERT TO ACKED BY MARK STATE
        P0001 2026-12-25 20:42:26 critical ShopDownFromCustomer you,sam,lee - - resolved
        P0002 2026-12-25 20:42:26 critical ShopDownFromCustomer jo,sam,lee - - resolved dup of P0001
        P0003 2026-12-25 20:50:23 critical WebDown jo,lee - - resolved
        P0004 2026-12-25 20:51:09 critical WebDown you,jo - - resolved dup of P0003
        P0005 2026-12-25 20:54:35 critical ShopDownFromCustomer you,jo - - OPEN
      hl: {"P0005 2026-12-25 20:54:35 critical ShopDownFromCustomer you,jo": ok}
```

**Predict.** From the sends alone, before you open the pager's file: which step number reached sam, how many
seconds after the page was made, and which program chose the person for that step? Would acknowledging the
page within 30 seconds have kept it from sam?

**Task 3.** Make a page nobody acknowledges go on to the people on this week's escalation, jo after 60 seconds
and lee after 120 (the **Scenario**), and to nobody else. Edit your copy, `/root/oncall/pager.yaml`, check it
with `pyite-pager check -c /root/oncall/pager.yaml`, then `oncall-alerts use yours`. Fire a test alert, leave
it unacknowledged for two minutes, and read the sends again (**Who each page was sent to, step by step**, in
**Tests**).

- `pyite-pager check -c FILE` reads the file as the pager would and prints who is on call now and how many
  escalation steps it has, or the first error it finds; `oncall-alerts use yours` runs the same check first.

**What the check confirms.** In the pager's file in use, the escalation steps are exactly jo after 60 s and then
lee after 120 s; the file passes `pyite-pager check`; and the running pager started after the file last
changed, so the steps it uses are the ones in the file.

**What happened.** Alertmanager's tools could only rule a party out here: the routing tree says who is paged
first and nothing about who comes next. The step number on each send, and the seconds before it, pointed at
the program that decides the rest. Two programs, two files, and a routing test reads only one of them: a
change to either one is a change to who is woken.

> **Think about it:** a paging service can show its escalation policy as a page of its own. Who on your team
> would read it, and how often? What would a weekly on-call review compare it with?

## Summary

- A page has several parties: the alert rule, the routing tree, the time intervals a route names, the receiver and
  its integrations, the pager and the phone. Follow the alert through each one in turn.
- Start from the person's evidence, and write its time in UTC and in the office's time, because the programs in
  the path don't all use the same clock.
- A fixed method guards against your first guess: compare what the configuration says with what happened, change
  your copy, test it before it goes in, and confirm it with the person's own evidence.
- Each question has a place to ask: amtool for the routes and receivers, the configuration files for the time
  intervals and integrations, and the pager's log for pages, sends and escalations.
- amtool tells you where an alert goes, and the time intervals tell you when each route may notify.
- The pager makes one page per notification it receives, and the step number on a send tells you which program
  chose the person.
- A test alert needs the labels of the real one and an end time. Fire one at a time, because an inhibit rule can
  hold another back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Confirmation bias | blaming the cause you already expect instead of following the evidence | A method for a paging problem |
| Routing tree | the ordered routes an alert is tried against, from the top route down | How Alertmanager walks the routing tree |
| Time interval | a named list of entries that say when a route may notify | Time intervals and time zones |
| Receiver | a named list of integrations, each of which sends a notification somewhere | Receivers, integrations and pages |
| Page | what the pager makes of one notification it receives | Receivers, integrations and pages |
| Send event | a line in the pager's log for a page going to one person, with the step that chose them | How the pager escalates a page |
| Resolved notification | the message sent when an alert ends, which marks its page resolved | Firing a test alert |
| Test alert | an alert you add with amtool alert add, with the real alert's labels and an end time | Firing a test alert |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check oncall-troubleshooting
```

## Security lens

- A change to the routing tree is a change of who is responsible for what. Treat it like a change to an access
  list: reviewed, tested with the routing test file, and with a reason written down.
- The pager's file decides who is woken when nobody answers. Review a change to it the way you review the
  routing tree: a routing test never reads it.
- Every webhook uniform resource locator (URL) in a receiver is a place your alerts, with their labels and summaries, are sent. Keep
  receivers to the endpoints you own and know, and remove one when it is replaced.
- Paging someone outside their agreed hours is a broken promise to a person, and people who are woken for
  nothing stop trusting the pager. That is a reliability problem: the next real page is answered later.
- `pyite-pager` here has no authentication on its application programming interface (API), as befits a lab LAN. A real paging service's webhook URL
  is a credential: anyone who has it can page your team.

## Further consideration

1. `amtool config routes test` doesn't look at the clock. How would you test the time side of routing before a
   change goes in: a tool, a review rule, or a list of "who is paged at these five instants"?
2. Routes are often added for a while, for a migration or a busy week. What would make a temporary route expire,
   or at least be found again, when its reason is gone?
3. Should checks like `oncall-tshoot-check` run in a pipeline on every change to the file, as the `checks`
   workflow does for routers in `cicd-pipe-validate`? What would they need to know that the file doesn't say?
4. The pager and Alertmanager each have a clock setting. Which one would you rather own the rotation, and why?

## Reference

- [Prometheus docs, Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/):
  `route` and `continue`, `active_time_intervals` and `mute_time_intervals` ("otherwise acts normally"),
  `time_interval` (`times`, `weekdays`, `location`), receivers and `webhook_config`, inhibit
  rules (Concepts, Tickets 1–3)
- amtool's own help, `amtool config routes test --help` and `amtool alert add --help`, Alertmanager 0.27.0:
  receivers in tree order, `--start` and `--end` in RFC 3339 (Concepts, Tickets 1–3)
- [NIST, Daylight Saving Time](https://www.nist.gov/pml/time-and-frequency-division/popular-links/daylight-saving-time-dst):
  when DST begins and ends in the United States (Concepts, Ticket 1)
- [IANA, Time Zone Database](https://www.iana.org/time-zones): the zone names Alertmanager's `location` takes
  (Concepts)
- [Google SRE book, Being On-Call](https://sre.google/sre-book/being-on-call/): duplicate alerts per incident
  should be tweaked; in "Feeling Safe", "unreflective and unconsidered (but immediate) action" under stress,
  the fourth-page example of confirmation bias, "Intuition can be wrong" (Concepts). Read Dec 26.
- `pyite-pager`'s interface, docs/ITOPS_COMPONENTS.md §2: one page per notification, `dup_of`, the escalation
  steps (`after`, `to`, skipped when the person already has the page, stopped by an acknowledgment or a
  resolve), `page`, `send` and `escalate` events, `pyite-pager test` (Concepts, Ticket 3)
