# The timeline: five records, one clock

## Introduction

**What a timeline is.** A postmortem's timeline is the list of what happened when, from the change that started it to the fix that ended it. It is the report's evidence: how long the impact lasted and how long detection took are each two of its rows subtracted. PagerDuty's postmortem guide asks for it to start before anyone noticed, to be filled from monitoring, logs and deployments, and for each entry to say where its data came from ([PagerDuty, step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step)).

**The problem it solves.** No single system saw the whole incident. Each moment was written down by the system that took part in it, and each system writes time its own way: with an offset, in Coordinated Universal Time (UTC), with no zone at all, or as seconds since 1970. Rows from different records can only be sorted and subtracted once every time is on one clock. A timeline copied from memory, or from the incident issue alone, misses the moments before anyone noticed.

**Where it came from.** The rule for writing one clock is Request for Comments (RFC) 3339, "Date and Time on the Internet: Timestamps". It was written by G. Klyne and C. Newman and published in July 2002. It opens by admitting that date and time formats "cause a lot of confusion and interoperability problems on the Internet" ([RFC 3339 §1](https://www.rfc-editor.org/rfc/rfc3339.html#section-1)). Its answer, UTC with a numeric offset, is the one this lab's Concepts explain.

**Where it's used today.** The format lives on in the current syslog standard, RFC 5424, whose timestamp is derived from RFC 3339, with an offset ([RFC 5424 §6.2.3](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.3)). Google's example postmortem writes its whole timeline on one clock: all times UTC ([Site Reliability Engineering, Example Postmortem](https://sre.google/sre-book/example-postmortem/)). Where postmortems themselves came from is told in `pm-primer`'s Introduction.

**Where this lab fits.** This is the first lab of the review series and the postmortem module's first hands-on lab, after the readings `pm-primer` and `pm-reading-actions`. It builds the timeline of CHG-1014 from five records. The next labs build on it: `pm-review-write` writes the report from the timeline, `pm-review-actions` turns it into tracked actions, and `pm-review-problem` looks for the problem behind earlier incidents.

## Before you start

- `pm-primer`: what a postmortem is, why it is blameless, and why the outage and the incident are not the same length. This series puts that lesson to work.
- `inc-drill`: the CHG-1014 incident itself, from the page to the revert.
- `soc-triage-time`: event time against the time a log store received a line, and converting a log's local time to Coordinated Universal Time (UTC). This lab uses the same idea on five different records.
- Assumed: the path of an alert from a Prometheus rule through Alertmanager to the pager, what a log label is in Loki, and Git merges. The commands that read each record are explained here.
- Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own files and issues are replaced by the reference ones.

## Scenario

It is the morning after CHG-1014. The change meant to null-route one scanner on edge1 dropped every reply to isp1's customers instead, cust1 couldn't load the shop, and the revert brought it back. The incident issue is closed, and you, the incident commander, own the postmortem. Over this series you build its timeline from the records (this lab), write it blameless (`pm-review-write`), turn it into tracked actions (`pm-review-actions`) and find the problem behind three earlier incidents (`pm-review-problem`).

So that every record you read is real, the lab replays the incident on the live network when it starts: the deploy, the outage, the page, the incident and the revert, in about four minutes. Run **The replay: how far it got** from **Tests** and wait for `done`. The replay runs on the lab's own clock, so your times are today's and differ from the ones shown here. Only the merge keeps its time from the story: 21:40 shop time, the evening before.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: clones of `netops/network` in `/root/network` and `netops/ops` in `/root/ops`, Git, `curl`, `jq` | `eth1` `192.168.0.10/24` |
| `git` | Gitea, `http://git:3000/`: the routers' repository, the team's tracker and the colleagues sam, jo, priya and lee | `eth1` `192.168.0.11/24` |
| `mon` | Prometheus, Alertmanager, the pager, ntfy, rsyslog, Loki and Grafana Alloy | `eth1` `192.168.0.12/24` |
| `edge1`, `edge2` | Copperleaf's edge routers, FRRouting (FRR) 10.4, autonomous system (AS) 64500, eBGP to isp1 and isp2; `netapply`, the deploy application programming interface (API), on port 8080 | `eth1` `.1`, `.2`; loopbacks `10.255.0.1`, `.2` |
| `core1`, `core2` | the site cores, Open Shortest Path First (OSPF) area 0 with the edges; web1 and web2 behind them | `eth1` `.3`, `.4` |
| `web1`, `web2` | the shop, nginx; it is up when either answers | `198.51.100.10`, `198.51.100.74` |
| `isp1`, `isp2` | the Internet service providers (ISPs), AS 64511 and 64512 | `100.64.1.0`, `100.64.2.0` |
| `cust1` | a customer behind isp1, runs `ops-probe` | `203.0.113.10` |
| `cust2` | a customer behind isp2, runs `ops-probe` | `192.0.2.10` |
| `sw1` | the ops local area network (LAN) joining every `eth1`, management only, never routed | `192.168.0.0/24` |

Your Gitea account is `you` (test password in `/root/gitea-login.txt` on ctl); ctl already has a token for it in `~/.config/gitea/token` and in Git's credential store.

## Concepts for this lab

### Ten moments, five records

A postmortem's timeline answers "what happened when", and the template in `netops/ops` asks for ten key moments. No single system saw all of them. Each moment was written down by the one system that took part in it, at the moment it happened:

| Key | The moment | The record that holds it |
|---|---|---|
| `merged` | CHG-1014 goes into `main` | the Git history of `netops/network` |
| `deployed` | the change reaches edge1 | edge1's `netapply` log line, kept in Loki |
| `impact-start` | cust1's first failed probe | Prometheus, the probe's samples |
| `alert` | Alertmanager sends the notification | Alertmanager's log |
| `page`, `ack` | the page goes out; you acknowledge (ack) it | the pager's log |
| `declared`, `resolved` | the incident is opened; closed | the incident issue in Gitea |
| `mitigated` | the revert reaches edge1 | edge1's log line in Loki |
| `impact-end` | cust1's first good probe again | Prometheus |

### Why the incident issue is not enough

The incident issue looks like a timeline already: its comments carry times. But it starts when a person declared the incident, and by then the outage had been running for a minute and a half. It knows nothing about the merge, the deploy, the first failed probe or the alert, and its comment times were typed by busy people. PagerDuty's postmortem guide says to start the timeline before the incident and to fill it from monitoring, logs and deployments, because impact often starts before anyone notices ([PagerDuty, step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step)).

### Every row names its source

The same guide asks for each timeline entry to point at where its data came from: a graph, a log search. A time with a source can be checked by anyone, and argued about with evidence. A time without one is somebody's memory. The template's **Source** column is for that, and the team's lint, `tools/pm-lint.py`, refuses a row without it.

### One clock: UTC

The five records write time in four ways:

| Written as | Example from this lab | Meaning |
|---|---|---|
| an offset | `2026-12-24T21:40:00-06:00` | local time six hours behind UTC: add six hours |
| `Z` | `2026-12-26T00:13:22Z` | UTC itself |
| no zone at all | `Dec 25 18:11:49` | the writer's local time; you must find out which |
| seconds since 1970 | `1798243910` | Unix time, always UTC |

An offset is "local time minus UTC" ([Request for Comments (RFC) 3339 §4.2](https://www.rfc-editor.org/rfc/rfc3339.html#section-4.2)), so `-06:00` means you add six hours to reach UTC, and `Z` means an offset of zero. A syslog line in the classic format of [RFC 3164 §4.1.2](https://www.rfc-editor.org/rfc/rfc3164.html#section-4.1.2) carries local time as `Mmm dd hh:mm:ss`, with no year and no zone. The template wants every time in UTC, written `YYYY-MM-DD HH:MM:SS`, so that rows from different records can be sorted and subtracted. Google's example postmortem says it at the top of its timeline: all times UTC ([Site Reliability Engineering, Example Postmortem](https://sre.google/sre-book/example-postmortem/)).

Why UTC and not the shop's own time? RFC 3339's reason is that daylight saving rules for local time zones are so convoluted, and can change by local law at unpredictable times, that true interoperability is best achieved with UTC ([RFC 3339 §4.1](https://www.rfc-editor.org/rfc/rfc3339.html#section-4.1)). The RFC keeps the offset because the local time is still useful information; alphabetic zone names had "resulted in poor interoperability in the past", so the offset is a number.

The same RFC explains why the template's order of fields matters. When the parts of a date and time run from least precise to most precise, year first and seconds last, the strings can be sorted as plain text and come out in time order ([RFC 3339 §5.1](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.1)). That is what lets ten rows from five records be sorted at all.

The syslog line has no year and no zone: it is in the old format, which RFC 3164 wrote down as it was already in the field, rather than designing one. Its successor, RFC 5424, carries an offset instead, and says why: the old timestamp "lacks the year and time zone information" ([RFC 5424, Appendix A.1](https://www.rfc-editor.org/rfc/rfc5424.html#appendix-A.1)). This lab's records still include a line in the old format, so you still have to find out its writer's zone.

```show
title: Ten keys, five records
text: "Step through which record holds which moment of CHG-1014, in the order the moments happened."
simplifies: "The records only; the times are in each Part, from this lab's run."
scene: {type: table, from: "pm-review-timeline: the template's keys and the records pm-check reads"}
tables:
  "the timeline's sources":
    columns: [key, record, writes time as]
    rows: []
simulate:
  - caption: "The change. Git keeps the merge with its committer's offset; edge1's deploy API logs the apply in the shop's local time, and Loki keeps the line."
    tables: {"the timeline's sources": {set: [[merged, Git history, "offset, -06:00"], [deployed, "edge1's line, in Loki", "local, no zone"]]}}
  - caption: "Detection. cust1's probe fails in Prometheus first; then Alertmanager notifies the pager, the pager pages you and you acknowledge."
    tables: {"the timeline's sources": {set: [[impact-start, Prometheus, Unix seconds], [alert, "Alertmanager's log", "UTC, Z"], [page, "the pager's log", "UTC, Z"], [ack, "the pager's log", "UTC, Z"]]}}
  - caption: "The response. The incident issue holds declared and resolved; edge1's line for the revert is mitigated; Prometheus shows the first good probe."
    tables: {"the timeline's sources": {set: [[declared, incident issue, "UTC, Z"], [mitigated, "edge1's line, in Loki", "local, no zone"], [impact-end, Prometheus, Unix seconds], [resolved, incident issue, "UTC, Z"]]}}
  - caption: "Only two of the ten rows come from the incident issue. The other eight happened in systems the responders never typed into."
    mark: {"the timeline's sources": {declared: ok, resolved: ok}}
```

## Part 1 — The change: merged and deployed

### The idea

Git records two times on every commit: the **author date**, when the change was written, and the **committer date**, when this commit was made. For a merge commit the committer date is the moment the change went into `main`. `git log` prints either with the zone it was recorded in: `%aI` and `%cI` are the author and committer dates in strict ISO 8601, the International Organization for Standardization (ISO) date format ([git-log, pretty formats](https://git-scm.com/docs/git-log)).

On ctl, list the last merges of `netops/network`:

```bash on:ctl
cd /root/network && git pull -q && git log --merges --format='%h %cI %an %s' -3
```

| Part | What it does |
|---|---|
| `--merges` | only merge commits (commits with two parents) |
| `%h` | the short commit hash |
| `%cI` | the committer date, strict ISO 8601, with its offset |
| `%an` `%s` | the author's name and the commit's subject |
| `-3` | the newest three |

```text
6680c01 2026-12-26T00:13:58Z sam Merge pull request 'Revert CHG-1014 on edge1' (#2) from sam/revert-chg-1014 into main
f37211b 2026-12-24T21:40:00-06:00 jo Merge pull request 'CHG-1014: edge1: null-route the scanner hitting the shop's login' (#1) from sam/chg-1014 into main
```

The two merges carry different zones because different machines wrote them: jo merged CHG-1014 on a machine set to the shop's time, `-06:00`, and the revert was merged with Gitea's merge button, on a server that writes UTC. Read the zone from each record; never assume it. `21:40 -06:00` is `03:40:00` UTC the next day. GNU `date` does the sum for you: `-d` reads a date string, `-u` prints UTC ([date(1)](https://man7.org/linux/man-pages/man1/date.1.html)). Here it is on the same shop time one evening earlier, Dec 23:

```bash on:ctl
date -u -d '2026-12-23T21:40:00-06:00' '+%F %T'
```

```text
2026-12-24 03:40:00
```

For this run's merge, Dec 24 at 21:40 `-06:00`, the sum gives `2026-12-25 03:40:00`, as `pm-check sources` reads it for `merged`.

Now the deploy. edge1's deploy API, `netapply`, sends a syslog line to mon for every apply; rsyslog writes each router's lines to its own file, and Grafana Alloy ships those lines into Loki with the labels `job="routers"` and `host`. Ask Loki on mon with `logcli`:

```bash on:mon
LOKI_ADDR=http://localhost:3100 logcli query --quiet --since=2h --forward --timezone=UTC '{job="routers", host="edge1"} |= "applied commit"'
```

| Part | What it does |
|---|---|
| `LOKI_ADDR=…` | the Loki server to ask |
| `--quiet` | no query details before the answer |
| `--since=2h` | look back two hours (the default is one) |
| `--forward` | oldest first, the order a timeline reads |
| `--timezone=UTC` | print the first column in UTC (the default is the local zone) |
| `{job="routers", host="edge1"}` | the stream selector: edge1's lines only |
| `\|= "applied commit"` | a line filter: lines that contain this text ([Loki, log queries](https://grafana.com/docs/loki/latest/query/log_queries/)) |

```text
2026-12-26T00:11:49Z {} Dec 25 18:11:49 edge1 netapply: applied commit f37211b3b9 from 192.168.0.11
2026-12-26T00:14:00Z {} Dec 25 18:14:00 edge1 netapply: applied commit 6680c01a56 from 192.168.0.11
```

Each answer line has three parts: the time Loki stored, the labels (`{}`: none that differ between the lines), and the line as edge1 sent it. `f37211b3b9` is CHG-1014's merge commit, so the first line is `deployed`; the second, the revert's merge `6680c01`, is `mitigated` for Part 3.

### Two times in one line

The line's own stamp, `Dec 25 18:11:49`, is edge1's event time: no zone, no year. Which zone? Ask edge1:

```bash on:edge1
cat /etc/TZ; TZ=$(cat /etc/TZ) date; date -u
```

```text
CST6CDT,M3.2.0,M11.1.0
Fri Dec 25 18:20:06 CST 2026
Sat Dec 26 00:20:06 UTC 2026
```

`CST6CDT` means US Central time: in December, UTC−6. So `18:11:49` on Dec 25 is `00:11:49` UTC, already Dec 26: a line with no zone and no year can even carry the wrong day.

<details class="deeper"><summary>Going deeper: reading the POSIX time-zone string</summary>

This is a Portable Operating System Interface (POSIX) time-zone string, read left to right: standard time is called `CST` and is 6 hours west of UTC; daylight time is `CDT`, from the second Sunday of March (`M3.2.0`: month 3, week 2, day 0 = Sunday) to the first Sunday of November ([POSIX, the time-zone variable](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html)). In December that is UTC−6, so `18:11:49` on Dec 25 is `00:11:49` UTC, already Dec 26: a line with no zone and no year can even carry the wrong day.

In July the same line would be five hours behind, which is why you look up the rule, not a remembered number.

</details>

<details class="deeper"><summary>Going deeper: where the zoneless syslog stamp comes from</summary>

The line with no year and no zone has its own history, and its own standard tells it. RFC 3164 (C. Lonvick of Cisco Systems, August 2001) is an Informational RFC that "describes the observed behavior" of syslog as it grew on the University of California's Berkeley Software Distribution (BSD), and it credits Eric Allman as the inventor of the syslog daemon and protocol ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)).

Its successor, RFC 5424 by Rainer Gerhards (March 2009), obsoletes it.

</details>

<details class="deeper"><summary>Going deeper: Loki's column is not the event time</summary>

Loki's first column is not the event time. Grafana Alloy, the program on mon that tails the routers' files and pushes them to Loki, gives each line a timestamp when it reads it; with no `stage.timestamp` in its config, Alloy keeps that time and never looks inside the line for edge1's own stamp ([Alloy, loki.process: stage.timestamp](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.process/)). So the column says when mon read the line, not when edge1 wrote it. In this run the two agree to the second for both lines: Alloy kept up. A line read a second late shows a one-second gap; after a backlog (Alloy stopped, or mon busy) the gap would grow, and the line's own time, converted, is the evidence.

</details>

```show
title: The change, read from two records
text: "Task 1's reads on ctl and mon, and the conversion of each time to UTC."
simplifies: "Outputs cut to the lines that matter; the merge's conversion is from an earlier capture run, so its date is a day earlier (the merge is always at 21:40 shop time)."
scene:
  - {type: terminal, id: ctl, host: "root@ctl: /root/network", prompt: "#", from: "pm-review-timeline, Git and GNU date on ctl, capture run Dec 26 UTC"}
  - {type: terminal, id: mon, host: "root@mon", prompt: "#", from: "pm-review-timeline, logcli on mon, capture run Dec 26 UTC"}
simulate:
  - caption: "Git keeps jo's merge of CHG-1014 with its committer's offset: 21:40 shop time, the evening before."
    run:
      ctl:
        cmd: "git log --merges --format='%h %cI %an %s' -3"
        out: |
          6680c01 2026-12-26T00:13:58Z sam Merge pull request 'Revert CHG-1014 on edge1' (#2) ...
          f37211b 2026-12-24T21:40:00-06:00 jo Merge pull request 'CHG-1014: edge1: null-route ...
        hl: {"2026-12-24T21:40:00-06:00": warn}
  - caption: "Minus six hours from UTC means plus six to get there: 03:40:00 UTC, already the next day (shown on Dec 23's 21:40; this run's merge gives 2026-12-25 03:40:00)."
    run:
      ctl:
        cmd: "date -u -d '2026-12-23T21:40:00-06:00' '+%F %T'"
        out: "2026-12-24 03:40:00"
        hl: {"2026-12-24 03:40:00": ok}
  - caption: "edge1's line for CHG-1014's commit, f37211b3b9. Loki's column is UTC; the line's own stamp is edge1's local time, with no zone."
    run:
      mon:
        cmd: "logcli query --quiet --since=2h --forward --timezone=UTC '{…, host=\"edge1\"} |= \"applied commit\"'"
        out: |
          2026-12-26T00:11:49Z {} Dec 25 18:11:49 edge1 netapply: applied commit f37211b3b9 from 192.168.0.11
          2026-12-26T00:14:00Z {} Dec 25 18:14:00 edge1 netapply: applied commit 6680c01a56 from 192.168.0.11
        hl: {"Dec 25 18:11:49": warn, "f37211b3b9": info}
  - caption: "edge1 runs on US Central time (its /etc/TZ, read in Part 1), UTC-6 in December: 18:11:49 on Dec 25 is 00:11:49 UTC on Dec 26, the same second Loki stored. That is deployed."
    run:
      mon:
        cmd: "logcli query --quiet --since=2h --forward --timezone=UTC '{…, host=\"edge1\"} |= \"applied commit\"'"
        out: |
          2026-12-26T00:11:49Z {} Dec 25 18:11:49 edge1 netapply: applied commit f37211b3b9 from 192.168.0.11
        hl: {"2026-12-26T00:11:49Z": ok, "Dec 25 18:11:49": warn}
```

**Predict.** The merge was at 03:40 UTC on Dec 25 and the deploy at 00:11 UTC on Dec 26 in this run. Which of the two is when customers could first be hurt?

**Task 1.** On ctl, copy the template to `postmortems/CHG-1014.md` in `/root/ops`, fill the rows `merged` and `deployed` with your run's times in UTC and their sources, and push it to `main`. The shell function `row` sets one row's time and source and leaves the rest of the file alone:

```bash on:ctl
cd /root/ops && git pull -q && cp postmortems/TEMPLATE.md postmortems/CHG-1014.md
row() { python3 - "$@" <<'PY'
import pathlib, sys
key, when, source = sys.argv[1:4]
p = pathlib.Path("postmortems/CHG-1014.md")
out = []
for line in p.read_text().splitlines():
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) >= 4 and cells[0] == key:
        line = f"| {key} | {when} | {cells[2]} | {source} |"
    out.append(line)
p.write_text("\n".join(out) + "\n")
PY
}
```

Then, with your own times:

```bash on:ctl
row merged "2026-12-25 03:40:00" "Git: merge commit f37211b of netops/network#1 (git log %cI, -06:00)"
row deployed "2026-12-26 00:11:49" "Loki: edge1 netapply 'applied commit f37211b3b9' (edge1 local time, UTC-6)"
git add postmortems/CHG-1014.md && git commit -qm "postmortems/CHG-1014: timeline, the change" && git push -q
```

| Part | What it does |
|---|---|
| `row KEY TIME SOURCE` | rewrites the table row whose first cell is `KEY`; the **What happened** cell stays as the template wrote it |
| `"2026-12-25 03:40:00"` | the time in UTC, `YYYY-MM-DD HH:MM:SS`, as the template and `pm-lint` want it |
| `git push -q` | `main` of `netops/ops` takes pushes from you directly; `netops/network` is the protected one |

You can also edit the file with `nano` or `vim`; only the table's format matters. On mon, `pm-check` compares each row with its record, within five seconds:

```bash on:mon
pm-check timeline merged,deployed
```

```text
correct: merged, deployed
```

### What happened

About 20 hours passed between the merge and the deploy here: the change sat harmless in `main` until the deploy window, the time when merged changes are put on the routers, applied it. The Predict: the deploy. A merge changes a file; only the deploy changes the network. A time that is a whole number of hours off is the sign of a missed zone, and `pm-check` says so when it sees one.

```quiz
question: "A colleague copies edge1's line time, Dec 25 18:11:49, into the timeline as it is. What goes wrong?"
choices:
  - text: "The deploy lands six hours early, and every gap measured against UTC rows is six hours off"
    correct: true
    why: "The line carries US Central time with no zone. Mixed with UTC rows, it sorts and subtracts as if it were UTC."
  - text: "Nothing: Loki already converted the line to UTC"
    why: "Loki's first column is UTC, the time it stored the line. The text of the line is kept exactly as edge1 sent it."
  - text: "Only the date is wrong, because syslog has no year"
    why: "The year is a second problem; the zone is the six-hour one."
```

## Part 2 — Detection: impact-start, alert, page and ack

### The idea

The outage began for customers when edge1 started dropping replies, not when anyone was told. The first record of it is cust1's probe: `ops-probe` asks web1 and web2 for `/healthz` every second, and the shop counts as up while either answers. Prometheus scrapes the result every second as `ops_probe_success{target="shop"}`, 1 or 0.

```show
title: cust1's probes, as they run now
text: "Live: cust1 asks web1 and web2 for /healthz every second. These requests are what Prometheus records as ops_probe_success."
live:
  link: cust1:eth2
  filter: tcp port 80
```

Between that first 0 and your phone, two waits are configured on purpose. The alert rule has `for: 30s`: Prometheus keeps the alert *pending* until the condition holds at every evaluation for 30 seconds, then fires it ([Prometheus, alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)). Alertmanager then holds a new group for `group_wait: 10s`, "how long to wait before sending the first notification for a new group of alerts" ([Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/)). Both stop a one-second blip from waking someone; together they cost about 40 seconds of detection.

On mon, ask Prometheus for cust1's shop probe, starting at the deploy (your `deployed` time). Start there, not "the last 15 minutes": the probe also read 0 while the lab was starting, before routing was up, and that isn't CHG-1014.

```bash on:mon
promtool query range --start=2026-12-26T00:11:49Z --end=2026-12-26T00:14:24Z --step=1s http://localhost:9090 'ops_probe_success{target="shop",customer="cust1"}' | head -6
```

| Part | What it does |
|---|---|
| `query range` | evaluate the expression at every step between start and end ([promtool](https://prometheus.io/docs/prometheus/latest/command-line/promtool/)) |
| `--start`, `--end` | RFC 3339 times or Unix timestamps; the `Z` makes them UTC |
| `--step=1s` | one value a second, the scrape interval |
| `http://localhost:9090` | the Prometheus server |

```text
ops_probe_success{customer="cust1", exported_customer="cust1", instance="192.168.0.41:9115", job="ops-probe", target="shop"} =>
1 @[1798243909]
0 @[1798243910]
0 @[1798243911]
0 @[1798243912]
0 @[1798243913]
```

Each value is followed by its time in Unix seconds, UTC by definition. Convert the first 0 with `date` (`@` means seconds since 1970-01-01 UTC):

```bash on:mon
date -u -d @1798243910 '+%F %T'
```

It prints `2026-12-26 00:11:50`, the second `pm-check sources` also gives for `impact-start` in this run: one second after the deploy. Now the notification. Alertmanager runs here at debug level, so it logs every notification it sends:

```bash on:mon
grep 'Notify success' /var/log/alertmanager.log | grep receiver=pager
```

```text
time=2026-12-29T12:21:05.199Z level=DEBUG source=retry_stage.go:189 msg="Notify success" component=dispatcher receiver=pager integration=webhook[0] ... alerts="ShopDownFromCustomer: 1"
time=2026-12-29T12:23:05.199Z level=DEBUG source=retry_stage.go:189 msg="Notify success" component=dispatcher receiver=pager integration=webhook[0] ... alerts="ShopDownFromCustomer: 1"
```

These two lines come from another run of the lab, so their times don't match the samples above. The first line after the deploy is `alert`; the lines after it are the notifications Alertmanager sent later for the same alert group. `alerts=` counts the alerts in each notification.

The pager writes one JavaScript Object Notation (JSON) line per event; `jq` picks the sends and the ack:

```bash on:mon
jq -r 'select(.event == "send" or .event == "ack") | [.ts, .event, .page, (.to // .by), (.kind // .note)] | @tsv' /var/log/pyite-pager.jsonl
```

| Part | What it does |
|---|---|
| `select(…)` | passes on only the events named ([jq manual](https://jqlang.org/manual/)) |
| `.to // .by` | the person: `to` on a send, `by` on an ack (`//` takes the first that isn't null) |
| `@tsv` | one tab-separated line per event; `-r` prints it raw |

```text
2026-12-26T00:12:31.596Z	send	P0001	you	page
2026-12-26T00:13:07.128Z	ack	P0001	you	looking
2026-12-26T00:14:31.258Z	send	P0001	you	resolved
```

`page` is the first send of kind `page`, `ack` the ack. Notice the order: the pager sent the page at `.596`, and Alertmanager logged success at `.602`, because it logs once the pager's webhook has answered. Each record writes its own moment.

```show
title: From the first failed probe to your ack
text: "Step through how CHG-1014's outage reached you, with each message's time from its own record."
simplifies: "One probe per second is drawn as one message; the times are this lab's capture run, in UTC."
scene:
  type: ladder
  from: "pm-review-timeline capture run: Prometheus, alertmanager.log, pyite-pager.jsonl (Dec 26, UTC)"
  parties: [{cust1: "cust1, ops-probe"}, {prom: Prometheus}, {am: Alertmanager}, {pager: pager}, {you: you}]
simulate:
  - caption: "One second after the deploy, cust1's probe of the shop fails and Prometheus records a 0: impact-start."
    send: [{from: cust1, to: prom, label: "shop = 0", time: "00:11:50"}]
    mark: {prom: "pending, for: 30s"}
  - caption: "The condition held at every evaluation for 30 seconds, so the alert fires and Prometheus sends it to Alertmanager."
    send: [{from: prom, to: am, label: "ShopDownFromCustomer, firing"}]
    mark: {am: "group_wait 10s"}
  - caption: "Ten seconds later Alertmanager flushes the new group to its receiver, the pager's webhook."
    send: [{from: am, to: pager, label: "webhook: alert active"}]
  - caption: "The pager opens page P0001 and sends it to you, who are on call: page."
    send: [{from: pager, to: you, label: "page P0001", time: "00:12:31.596"}]
  - caption: "The webhook call returns, and Alertmanager logs Notify success: alert, 6 milliseconds after the page."
    send: [{from: pager, to: am, label: "200: Notify success", time: "00:12:31.602"}]
  - caption: "You acknowledge with the note looking: ack. 41 seconds of detection, then 36 seconds to answer."
    send: [{from: you, to: pager, label: "ack: looking", time: "00:13:07.128"}]
```

**Predict.** Why is `page` 6 milliseconds earlier than `alert` in this run, when the alert caused the page?

**Task 2.** Fill the rows `impact-start`, `alert`, `page` and `ack` with your run's times in UTC and their sources, and push:

```bash on:ctl
cd /root/ops
row impact-start "2026-12-26 00:11:50" "Prometheus: cust1's shop probe, first 0 after the deploy (promtool query range)"
row alert "2026-12-26 00:12:31" "Alertmanager's log on mon: Notify success, receiver=pager, [active]"
row page "2026-12-26 00:12:31" "the pager's log on mon: send P0001, kind page"
row ack "2026-12-26 00:13:07" "the pager's log on mon: ack P0001"
git commit -qam "postmortems/CHG-1014: timeline, detection" && git push -q
```

If your shell on ctl is new, paste the `row` function from Task 1 again first. Then `pm-check timeline impact-start,alert,page,ack` on mon.

### What happened

The Predict: each record writes when *it* acted. Alertmanager's "Notify success" is logged after the webhook returns, and the pager sent the page while answering the webhook. Both are true; the timeline keeps each with its own source. The gap that matters to customers is from impact-start to page: 41 seconds, of which 30 are the rule's `for` and 10 Alertmanager's `group_wait`. That number is now evidence for the review: shorter waits find outages sooner and page more often for blips.

```quiz
question: "Why is impact-start taken from cust1's probe and not from the page?"
choices:
  - text: "Customers were hurt from the first failed probe; the page came about 41 seconds later, after the rule's for and Alertmanager's group_wait"
    correct: true
    why: "The page is detection. Impact starts when users are hurt, and the probe is the record closest to what a customer saw."
  - text: "Because the pager's log is in local time"
    why: "The pager logs UTC (Z). The point is which event, not which zone."
  - text: "Because the page could have gone to the wrong person"
    why: "It went to you. Even a perfect page comes after the impact has begun."
```

## Part 3 — The response: declared, mitigated, impact-end, resolved

### The idea

The incident issue is the responders' own record. Gitea's API returns each issue's `created_at` and `closed_at` as date-times ([Gitea API, list a repository's issues](https://docs.gitea.com/api/1.25/operations/issue-list-issues/)): the moment you declared the incident, and the moment you closed it. On ctl:

```bash on:ctl
curl -s -H "Authorization: token $(cat /root/.config/gitea/token)" 'http://git:3000/api/v1/repos/netops/ops/issues?type=issues&state=all&labels=incident&limit=10' | jq -r '.[] | [.number, .created_at, .closed_at, .title] | @tsv'
```

| Part | What it does |
|---|---|
| `type=issues` | issues, not pull requests |
| `state=all` | open and closed; the default is open only, and this one is closed |
| `labels=incident` | the tracker's incident label |
| `jq -r '… \| @tsv'` | number, created, closed and title, one line each |

```text
5	2026-12-26T00:13:22Z	2026-12-26T00:15:36Z	Shop down for customers behind isp1
3	2026-12-04T19:40:00Z	2026-12-04T20:20:00Z	Product images missing for some customers
2	2026-11-04T09:05:00Z	2026-11-04T10:15:00Z	edge2's BGP session to isp2 flaps every few minutes
1	2026-10-09T18:20:00Z	2026-10-09T19:55:00Z	Checkout hangs for some customers
```

Issue #5 is CHG-1014's: `declared` and `resolved`, already UTC. The others come back in `pm-review-problem`. Read its comments too (`…/issues/5/comments`): the decision to revert, then sam's "Revert deployed", at `00:15:05` UTC in this run. sam wrote it after the deploy tool had finished. The router's own line is the better record of when the revert took effect: edge1's `applied commit 6680c01a56` from Part 1, stored by Loki at `00:14:00` UTC, 65 seconds earlier. That is `mitigated`.

Last, `impact-end`: the first good probe after the revert. Run the range query from Part 2 again, and look for where the zeros end:

```bash on:mon
promtool query range --start=2026-12-26T00:11:49Z --end=2026-12-26T00:14:24Z --step=1s http://localhost:9090 'ops_probe_success{target="shop",customer="cust1"}' | grep -n -m3 -B1 '^1' | tail -2
```

```text
135:1 @[1798244042]
136:1 @[1798244043]
```

`grep -n -m3 -B1 '^1'` numbers the lines and stops at the third value of 1: the one before the outage, then the first two after it, which `tail -2` keeps. Line 135 is the first good probe again. `date -u -d @1798244042 '+%F %T'` turns it into `2026-12-26 00:14:02`, the second `pm-check sources` gives for `impact-end`: two seconds after Loki stored edge1's revert line, cust1 loaded the shop again.

```show
title: What each record saw of CHG-1014
text: "Step through the incident's moments, and see how much of it the incident issue alone holds."
simplifies: "Eight of the ten keys (merged, the day before, and alert are left out); times are this lab's capture run, UTC."
scene:
  type: lanes
  from: "pm-review-timeline capture run, Dec 26 UTC (Loki, Prometheus, the pager's log, Gitea issue #5)"
  lanes: [{users: cust1}, {team: responders}, {issue: incident issue}]
  slots: [{dep: "00:11:49 deployed"}, {imp: "00:11:50 impact"}, {page: "00:12:31 page"}, {ack: "00:13:07 ack"}, {decl: "00:13:22 declared"}, {mit: "00:14:00 mitigated"}, {end: "00:14:02 impact-end"}, {res: "00:15:36 resolved"}]
simulate:
  - caption: "edge1 applies CHG-1014 and a second later cust1's probe fails. Nobody knows yet; the issue doesn't exist."
    pins: {now: imp}
    mark: {users.imp: {text: shop down, tone: bad}}
  - caption: "41 seconds after the impact began, the page reaches you, and you ack it 36 seconds later."
    pins: {now: ack}
    mark: {team.page: {text: paged, tone: warn}, team.ack: {text: ack, tone: info}}
  - caption: "You declare the incident: the issue's first moment, 92 seconds into the outage."
    pins: {now: decl}
    mark: {issue.decl: {text: created_at, tone: info}}
  - caption: "The revert reaches edge1, and two seconds later cust1's probe succeeds: impact-end. The outage lasted 2 minutes 12 seconds."
    pins: {now: end}
    mark: {team.mit: {text: revert applied, tone: ok}, users.end: {text: shop back, tone: ok}}
  - caption: "After 30 steady seconds you close the issue: resolved. The issue spans 2 min 14 s, close to the outage's 2 min 12 s, but it misses the first 92 seconds."
    pins: {now: res}
    mark: {issue.res: {text: closed_at, tone: ok}}
```

**Predict.** If the postmortem took its impact from the incident issue alone, how long would it say customers were hurt, and from when?

**Task 3.** Fill `declared`, `mitigated`, `impact-end` and `resolved` with your run's times and sources, and push:

```bash on:ctl
cd /root/ops
row declared "2026-12-26 00:13:22" "Gitea: netops/ops#5 created_at"
row mitigated "2026-12-26 00:14:00" "Loki: edge1 netapply 'applied commit 6680c01a56', the revert (UTC-6)"
row impact-end "2026-12-26 00:14:02" "Prometheus: cust1's shop probe, first 1 after the revert"
row resolved "2026-12-26 00:15:36" "Gitea: netops/ops#5 closed_at"
git commit -qam "postmortems/CHG-1014: timeline, the response" && git push -q
sed -n '/^| Key/,/^$/p' postmortems/CHG-1014.md
```

### What happened

The reference run's table, every row with its source:

```text
| Key | Time (UTC) | What happened | Source |
|---|---|---|---|
| merged | 2026-12-25 03:40:00 | the change is merged into main | Git history: the merge commit of netops/network#1 (git log --format=%cI) |
| deployed | 2026-12-26 00:11:49 | the change reaches the router | Loki: edge1's netapply line 'applied commit' (edge1's local time, UTC-6) |
| impact-start | 2026-12-26 00:11:50 | the first failed probe from a customer | Prometheus: cust1's shop probe, first 0 |
| alert | 2026-12-26 00:12:31 | Alertmanager sends the alert's notification | Alertmanager's log on mon: Notify success, receiver pager |
| page | 2026-12-26 00:12:31 | the pager sends the page | the pager's log on mon: send, step 0 |
| ack | 2026-12-26 00:13:07 | the page is acknowledged | the pager's log on mon: ack |
| declared | 2026-12-26 00:13:22 | the incident is declared | Gitea: the incident issue's created_at |
| mitigated | 2026-12-26 00:14:00 | the mitigation reaches the router | Loki: edge1's 'applied commit' of the revert |
| impact-end | 2026-12-26 00:14:02 | the first successful probe again | Prometheus: cust1's shop probe, first 1 after the revert |
| resolved | 2026-12-26 00:15:36 | the incident is resolved and closed | Gitea: the incident issue's closed_at |
```

The Predict: from 00:13:22 to 00:15:36, 2 minutes 14 seconds, starting 92 seconds late. The real outage, from the probes, ran 00:11:50 to 00:14:02: 2 minutes 12 seconds. The lengths are close only by chance; the start is wrong, and the whole of detection disappears. With the ten rows on one clock, the review can now ask its questions with numbers: 41 seconds to page, 92 to declare, 2 from revert to recovery.

```quiz
question: "sam's comment \"Revert deployed\" carries a later time than edge1's line for the revert, stored at 00:14:00 UTC. Which goes in the mitigated row, and why?"
choices:
  - text: "00:14:00: the router's line was written when the change took effect; the comment was written by a person afterwards"
    correct: true
    why: "Take each moment from the system that took part in it. The comment is a useful pointer to the record, not the record."
  - text: "The comment's time: the incident issue is the official record"
    why: "It is the official record of the response, and it still only knows when sam typed, after the deploy tool had finished."
  - text: "Either: the timeline only needs the minute"
    why: "The template wants seconds, and here a minute's error would put recovery before mitigation."
```

## Part 4 — Incident metrics: what the timeline measures

### The idea

With ten rows on one clock, the timeline can be subtracted. Reviews often report three differences, and this team's postmortems give them a section:

| Metric | From | To | What it holds in this lab |
|---|---|---|---|
| **time to detect** | `impact-start` | `page` | how long the monitoring took to tell a person: the probe, the rule's `for: 30s`, Alertmanager's `group_wait: 10s`, the pager |
| **time to declare** | `impact-start` | `declared` | detection, then the time from the page to an incident issue: the ack, a first look, the decision to declare |
| **time to mitigate** | `impact-start` | `mitigated` | everything until the revert reached edge1: the decision, the revert's pull request, the deploy |

Teams draw these lines differently: some start time to detect at the deploy, some end time to mitigate at the first good probe. A number without its two end points can't be compared with anyone's, so each line names its two keys. Here all three start at `impact-start`, when customers were first hurt.

### Information about the system, not a target

Time to detect is 41 seconds here, and 40 of them are configuration: the rule's `for` and `group_wait` (Part 2). Time to mitigate holds a decision, a pull request and a deploy. So the numbers describe this system, its alerting, paging and change path, on one night: evidence for the review's questions, never a score for the people in the timeline. The team sets no targets on them; a target turns a description into a goal.

Numbers across many incidents need even more care. Štěpán Davidovič, a site reliability engineer at Google, tested the "mean time to" metrics (MTTx) on real incident data and found them, in his words, "dangerously misleading in most practical scenarios" ([*Incident Metrics in SRE*, O'Reilly, 2021](https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/)). So this postmortem uses its three numbers for this one incident, each broken into the steps the timeline shows, and never averages them into a trend.

<details class="deeper"><summary>Going deeper: what Davidovič found about MTTx</summary>

He tested mean time to recover, mitigate and detect on the incidents of three companies' public status pages and on Google's own data:

- Incident durations follow a positively skewed distribution: most incidents end quickly, a few last very long, and the variance is huge.
- Incidents are few. With so few, and so varied, a mean moves a lot by chance. In his simulation on one company's data, a "half-hour improvement" in mean time to recover showed up 19% of the time, although nothing about the incidents had changed.
- The median and the high percentiles do no better, and other incident metrics, such as the time to detection, have the same problem.
- What works better: narrow questions about one step of an incident's life (his example is studying the time to detection on its own), and direct reliability indicators, such as service level objectives, for the question "are we getting more reliable?".

</details>

On ctl, compute them from your own timeline. The shell function `at` turns one row's time into Unix seconds:

```bash on:ctl
cd /root/ops
at() { date -u -d "$(awk -F' *[|] *' -v k="$1" '$2 == k {print $3}' postmortems/CHG-1014.md)" +%s; }
for m in "detect page" "declare declared" "mitigate mitigated"; do set -- $m; echo "time to $1: $(( $(at $2) - $(at impact-start) )) s"; done
```

| Part | What it does |
|---|---|
| `awk -F' *[\|] *'` | splits each line at `\|` and the spaces around it, so in a table row field 2 is the key and field 3 the time |
| `-v k="$1" '$2 == k {print $3}'` | prints the time of the row whose key is the function's first argument |
| `date -u -d "…" +%s` | reads that time as UTC and prints it as seconds since 1970 ([date(1)](https://man7.org/linux/man-pages/man1/date.1.html)) |
| `set -- $m` | splits each pair, such as `detect page`, into `$1` (the metric) and `$2` (the key it ends at) |
| `$(( … ))` | the shell's arithmetic: the end's seconds minus `impact-start`'s |

```text
time to detect: 41 s
time to declare: 92 s
time to mitigate: 130 s
```

```show
title: Three intervals, one start
text: "Step through the three metrics of this run, each measured from impact-start, and what each one is made of."
simplifies: "Whole seconds from this lab's capture run, as the timeline's rows give them."
scene: {type: table, from: "pm-review-timeline capture run, Dec 26 UTC: the at() loop on ctl"}
tables:
  "incident metrics":
    columns: [metric, from, to, seconds, made of]
    rows: []
simulate:
  - caption: "Time to detect: from cust1's first failed probe to the page. 30 s of it is the rule's for, 10 s Alertmanager's group_wait: configuration, chosen on purpose."
    tables: {"incident metrics": {set: [[time to detect, impact-start, page, "41", "for 30 s + group_wait 10 s"]]}}
    mark: {"incident metrics": {time to detect: {made of: info}}}
  - caption: "Time to declare: detection, then the ack and a first look before the incident issue was opened."
    tables: {"incident metrics": {set: [[time to declare, impact-start, declared, "92", "detect + ack + first look"]]}}
  - caption: "Time to mitigate: until the revert reached edge1. It holds the decision, the revert's pull request and the deploy."
    tables: {"incident metrics": {set: [[time to mitigate, impact-start, mitigated, "130", "declare + revert + deploy"]]}}
  - caption: "Each number describes this system on one night. None of them is a score for the people in the timeline, and none is a target."
    mark: {"incident metrics": {time to detect: ok, time to declare: ok, time to mitigate: ok}}
```

**Predict.** Suppose a manager set a target: time to detect under 20 seconds. Which two settings on mon would meet it fastest, and what would the team get in return?

**Task 4.** Add the three metrics to the postmortem in a section of their own, `## Incident metrics`, each line naming its two keys, and push. With your own numbers:

```bash on:ctl
cd /root/ops
cat >> postmortems/CHG-1014.md <<'MD'

## Incident metrics

- time to detect: 41 s (impact-start to page)
- time to declare: 92 s (impact-start to declared)
- time to mitigate: 130 s (impact-start to mitigated)
MD
git commit -qam "postmortems/CHG-1014: incident metrics" && git push -q
```

| Part | What it does |
|---|---|
| `cat >> … <<'MD'` | appends the lines up to `MD` to the end of the file |
| `## Incident metrics` | the section `pm-check metrics` reads; `pm-lint` skips sections it doesn't know |
| `time to detect: <n> s` | the form the check reads: the metric, a colon, whole seconds |

On mon:

```bash on:mon
pm-check metrics
```

```text
correct: time to detect, declare and mitigate match the records
```

### What happened

The numbers nest, so a review breaks a long time to mitigate into its steps: here 41 s of detection, 51 s from the page to the declaration, 38 s from the declaration to the revert on edge1.

The Predict: the rule's `for: 30s` and Alertmanager's `group_wait: 10s`. Cutting both meets the target and pages the team for every blip the waits now absorb.

```quiz
question: "Next month an incident's time to detect is 6 minutes, against 41 seconds here. What does that tell you?"
choices:
  - text: "Something about that incident's detection path: which probe or alert noticed it, and why later. Its own timeline answers that"
    correct: true
    why: "Each number describes one incident's system. A slower detection sends you to that timeline's rows between impact-start and the page."
  - text: "The on-call engineer was slower that night"
    why: "Detection ends at the page, before anyone on call acts. Here, 40 of its 41 seconds are configuration."
  - text: "Detection is getting worse over time"
    why: "Two incidents are not a trend. Davidovič found incidents too few, and their durations too varied, for even a year's worth to show one reliably."
```

```quiz
question: "A team averages its time to mitigate over this quarter's 12 incidents and sees it fall by a third. Why is that weak evidence of improvement?"
choices:
  - text: "Incident durations are skewed and vary hugely, so with few incidents the mean moves a lot by chance alone"
    correct: true
    why: "Davidovič's simulations found sizable apparent improvements in mean time to recover where nothing about the incidents had changed."
  - text: "The median would have shown the truth"
    why: "He tested the median and the percentiles too: they have the same problem, for the same reasons."
  - text: "Nothing: 12 incidents are enough, so the fall is real"
    why: "His confidence intervals stayed wide even with far more incidents than a quarter holds."
```

## Summary

- You built a timeline of ten key moments from five records, and every row names its source, so anyone can check it.
- The incident issue holds only two of the ten moments, declared and resolved. It starts when a person declares the incident, here 92 seconds after the impact began.
- Read the zone from each record and convert to UTC. A syslog line with neither a zone nor a year can be hours off, and even on the wrong day.
- A merge changes a file; only the deploy changes the network. In this run the change sat harmless for about 20 hours.
- Impact runs from the first failed probe to the first good one, here 2 minutes 12 seconds. The page came 41 seconds in, and 40 of those were waits configured on purpose.
- Take each moment from the system that took part in it. The router's own line is a better record of the mitigation than a comment typed afterwards.
- Time to detect, declare and mitigate describe the system during one incident. They are not a score or a target, and averages over a few varied incidents don't show a trend.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Key | the name of one of the ten moments the template asks for | Ten moments, five records |
| Source | the record a row's time came from, so that anyone can check it | Every row names its source |
| Offset | local time minus UTC, written after a time | One clock: UTC |
| Unix time | seconds since 1970, always UTC | One clock: UTC |
| Committer date | when a commit was made; for a merge, the moment the change went into the main branch | Part 1 — The change: merged and deployed |
| Event time | the time the writer of a log line put in it, as opposed to when the log store received it | Two times in one line |
| Impact start | a customer's first failed probe | Part 2 — Detection: impact-start, alert, page and ack |
| Pending | an alert whose condition holds but has not yet held for the rule's full wait | Part 2 — Detection: impact-start, alert, page and ack |
| Time to detect | from impact start to the page | Part 4 — Incident metrics: what the timeline measures |
| Time to declare | from impact start to the opening of the incident issue | Part 4 — Incident metrics: what the timeline measures |
| Time to mitigate | from impact start to the revert reaching the router | Part 4 — Incident metrics: what the timeline measures |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pm-review-timeline
```

## Security lens

- A timeline is only as good as its records. Anyone who can write `/var/log/alertmanager.log` or the pager's log on mon can rewrite history; in a real setup ship them off the host as they are written.
- A record with no zone invites a wrong conversion. A router's local-time syslog line is exactly what an attacker's timeline benefits from: notice it with `cat /etc/TZ` on the router, and prefer syslog with full timestamps.
- `postmortems/CHG-1014.md` sits on `main`, which you can push to directly. `git log --format='%h %cI %an %s' -- postmortems/CHG-1014.md` in `/root/ops` shows who changed the timeline and when; review before publishing.
- The Gitea token in `~/.config/gitea/token` can open and close issues as you, and so move `declared` and `resolved`. Keep it at mode 600 and its scopes narrow, as ctl sets them.

## Further consideration

1. Alertmanager's `group_wait` and the rule's `for` cost 40 of the 41 seconds of detection here. What would you weigh before shortening them, and which other row of the timeline would you watch afterwards?
2. Every clock in this lab is one host's clock. If mon's clock ran 20 seconds fast, which rows would move against which, and how would you find out?
3. Your manager asks for a dashboard of time to detect, declare and mitigate across every incident this year. What question is the manager really asking, and which record would answer it better: the three numbers averaged, the detection steps of a few incidents studied one by one, or the shop's availability measured from the probes?

## Reference

- [PagerDuty, the postmortem process step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step): start the timeline before detection, fill it from monitoring, logs and deployments, each entry with where its data came from (Introduction, Concepts)
- [Site Reliability Engineering, Appendix D, Example Postmortem](https://sre.google/sre-book/example-postmortem/): a timeline in UTC, "all times UTC" (Introduction, Concepts)
- [RFC 3339 §4.2](https://www.rfc-editor.org/rfc/rfc3339.html#section-4.2): offsets are local time minus UTC; `Z` is an offset of 00:00 (Concepts, Part 1)
- [RFC 3164 §4.1.2](https://www.rfc-editor.org/rfc/rfc3164.html#section-4.1.2): the BSD syslog timestamp, local time as `Mmm dd hh:mm:ss`, no year or zone (Concepts, Part 1)
- [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339.html), also: G. Klyne and C. Newman, July 2002; §1 "confusion and interoperability problems"; §4.1 why UTC (daylight saving rules); §4.2 numeric offsets after alphabetic labels interoperated poorly; §5.1 least to most precise, sortable as strings (Introduction, Concepts)
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html), also: C. Lonvick, Cisco Systems, August 2001, Informational; the abstract's "observed behavior" and BSD origin; Eric Allman credited in the acknowledgments (Part 1, the syslog fold)
- [RFC 5424, The Syslog Protocol](https://www.rfc-editor.org/rfc/rfc5424.html): R. Gerhards, March 2009; obsoletes RFC 3164; Appendix A.1, the old timestamp "lacks the year and time zone information"; §6.2.3, the timestamp derived from RFC 3339 (Introduction, Concepts, Part 1)
- [POSIX Base Definitions, ch. 8, the TZ variable](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html): `std offset dst`, a positive offset is west of the prime meridian, the `Mm.n.d` rule (Part 1)
- [git-log documentation](https://git-scm.com/docs/git-log): `--merges`, `%h`, `%cI`, `%aI`, `%an`, `%s` (Part 1)
- [date(1), GNU coreutils](https://man7.org/linux/man-pages/man1/date.1.html): `-u`, `-d`, free-format date strings with a numeric zone, `@` seconds since the Epoch (Parts 1–3)
- [Grafana Loki, LogCLI reference](https://grafana.com/docs/loki/latest/query/logcli/getting-started/): `LOKI_ADDR`, `--since`, `--forward`, `--timezone`, `--quiet`, the default output (Part 1)
- [Grafana Loki, log queries](https://grafana.com/docs/loki/latest/query/log_queries/): stream selectors and the `|=` line filter (Part 1)
- [Grafana Alloy, loki.source.file](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.file/): tailing files named by `__path__`, the `file_match` block, the read positions kept under `--storage.path` (Part 1)
- [Grafana Alloy, loki.process: stage.timestamp](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.process/): with no timestamp stage, an entry keeps the time its source gave it (Part 1)
- [Grafana Loki, Promtail agent](https://grafana.com/docs/loki/latest/send-data/promtail/): Promtail, which shipped these logs in earlier versions of this lab, is end of life as of March 2, 2026; Grafana Alloy replaces it (the Host table)
- [Prometheus, promtool](https://prometheus.io/docs/prometheus/latest/command-line/promtool/): `query range`, `--start`, `--end`, `--step` (Parts 2–3)
- [Prometheus, alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `for`, the pending state (Part 2)
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `group_by`, `group_wait`, `send_resolved` (Part 2)
- [jq manual](https://jqlang.org/manual/): `select`, `//`, `@tsv`, `-r` (Part 2)
- [Štěpán Davidovič, *Incident Metrics in SRE* (O'Reilly, 2021)](https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/): incident durations positively skewed with huge variance, MTTx metrics misleading for trends, the median and percentiles no better, narrower questions such as time to detection, and service level objectives instead (Part 4)
- [Gitea API, list a repository's issues](https://docs.gitea.com/api/1.25/operations/issue-list-issues/): `state`, `labels`, `type`, `limit`; `created_at` and `closed_at` (Part 3)
