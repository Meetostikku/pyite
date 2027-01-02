# One timeline across three sources

## Introduction

**The problem.** An alert says that an address did something. Before anyone closes it or hands it on, someone has to tell the story once, in order, with times another analyst can check: when did the address first appear, what did it try, and did it get in? Three sources each hold part of that story. A **timeline** puts their lines in one sequence, and it becomes the spine of the investigation's written record.

**Where it came from.** `soc-primer` tells of the 1986 watch at Lawrence Berkeley Laboratory, where the team kept a logbook beside its printouts, and it introduced the case record this lab starts. What this lab adds is a rule for writing times in it, one zone and one precision, which comes from the Internet's date and time format, Request for Comments (RFC) 3339; Concepts tells why the rule makes a timeline sortable by any tool.

**Where this lab fits.** This is the third of five labs in the `soc-triage` series of the Detect and respond module. It uses the event times and the `src_ip` label of `soc-triage-time`, does by hand what `soc-triage-rules` then writes down as rules, and opens case SOC-1, which `soc-triage-queue` finishes and the `soc-incident` series takes over.

## Before you start

- `soc-triage-time` is solved: Loki stores every line at the time written in it, and all three sources carry the label `src_ip`. This lab starts there.
- `soc-primer`, the part on case records: what goes in one and why.
- Basics assumed: editing a text file in a terminal, and simple regular expressions.

## Scenario

Overnight, the intrusion detection system (IDS) alerted on a burst of Secure Shell (SSH) connections to `srv1` from 203.0.113.66. Before anyone writes a rule or closes an alert, the security operations center (SOC) wants the story told once, in order, with times another analyst can check: when did this address first appear, what did it try, and did it get in?

You open case **SOC-1**. In this lab you'll find every line about the address across the three sources, read them as one sequence, and write the case record on `siem`.

| Node | Role | Address | Clock |
|---|---|---|---|
| mallory | the address in the alert | 203.0.113.66 | Coordinated Universal Time (UTC) |
| scan1 | research scanner | 203.0.113.50 | UTC |
| fw1 | firewall, `job="firewall"` | 203.0.113.1 | America/Chicago |
| srv1 | web server, `job="auth"` | 192.168.20.10 | America/Chicago |
| ids | Suricata, `job="suricata"` | 192.168.40.20 | UTC |
| mon1 | monitoring server | 192.168.40.30 | UTC |
| siem | Loki, Grafana, lnav, the case records | 192.168.40.10 | UTC |

## Concepts for this lab

**A timeline** is the list of key events of an investigation, in time order, each with its time, its source and what happened. It is the spine of the case record: every later claim ("the login came after the scan") points back to rows in it. A good timeline row can be checked: someone else can find the line it came from.

**One time zone, one precision.** Mixing zones in one timeline is the classic mistake. This case record uses UTC everywhere, written as `2026-12-18T03:40:35Z`: date, `T`, time, and `Z` for UTC (zero offset), to the second. Times are cut to the second, not rounded: `03:40:35.913` is written `03:40:35`.

The rule has a reason beyond tidiness. RFC 3339, the Internet's profile for date and time stamps, orders its fields from the least precise (the year) to the most precise (the fraction of a second), and points out what that buys: if every time is in the same zone, written the same way (all Z, say) and with the same number of fractional digits, the strings sort as plain text into time order ([RFC 3339 §5.1](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.1)).

So a timeline kept this way can be sorted by any tool, even one that knows nothing about dates. Mix the forms and a text sort goes wrong without any warning: 2026-12-17T21:40:35-06:00 sorts before 2026-12-18T03:39:00Z, though it is a minute and a half later, and 03:40:35.913Z sorts before 03:40:35Z.

**LogQL line filters.** A stream selector picks streams by label; line filters then keep or drop lines by their text. They chain, left to right:

| Filter | Keeps lines that |
|---|---|
| `\|= "text"` | contain `text` |
| `!= "text"` | don't contain it |
| `\|~ "regex"` | match the regular expression |
| `!~ "regex"` | don't match it |

**Stored time and the time in the line.** Since `soc-triage-time`, new lines are stored at their written time. Lines Loki took in before that change keep the time the shipper read them. So for evidence, the time written in the line is what counts, and you read it from the line itself.

## Part 1 — Everything about one address

Run **Test your defense: scan and SSH guesses from mallory** from **Tests** once before you start, so the logs hold a full attack.

With `src_ip` a label in all three jobs, one selector finds the address everywhere. Ask Loki for its lines, oldest first:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=30m --limit=200 --forward '{src_ip="203.0.113.66"}'
```

| Argument | Meaning |
|---|---|
| `--since=30m` | look back 30 minutes |
| `--limit=200` | at most 200 lines |
| `--forward` | oldest first, the order a timeline reads in |
| `{src_ip="203.0.113.66"}` | every stream, in any job, with this address |

Each line of the answer starts with the stored time and the stream's labels, then the line as written. The labels tell you the source: `job="firewall"`, `job="suricata"` or `job="auth"`.

Narrow it with line filters. Only the logins that worked:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=30m --forward '{job="auth", src_ip="203.0.113.66"} |= "Accepted"'
```

Only the firewall's drops:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=30m --forward '{job="firewall", src_ip="203.0.113.66"} |= "DROP-IN"'
```

The same queries work in [Grafana](web:siem:3000) **Explore**, which also draws how many lines fall in each moment.

**The raw files, merged.** lnav, the Logfile Navigator, opens several log files at once and shows their lines in one view, sorted by the time it reads in each line.

It knows syslog by itself; for the two sources that write JavaScript Object Notation (JSON), `siem` has two small lnav formats in `/root/.lnav/formats/installed/pyite_soc.json` that tell it which field holds the time and which fields to show. Open the three files the collector writes:

```bash on:siem
lnav -c ':set-file-timezone America/Chicago /var/log/remote/srv1/*' -c ':filter-in 203\.0\.113\.66' /var/log/remote/fw1/firewall.json /var/log/remote/ids/suricata.json /var/log/remote/srv1/auth.log
```

| Part | Meaning |
|---|---|
| `-c '...'` | run an lnav command after the files are loaded |
| `:set-file-timezone America/Chicago /var/log/remote/srv1/*` | `srv1`'s stamps have no zone: read them as Chicago time. Without it, lnav takes them as `siem`'s own zone, UTC, six hours early |
| `:filter-in 203\.0\.113\.66` | show only lines that match this regular expression (the dots escaped) |

lnav shows every time in `siem`'s zone, UTC. The start of the merged view, measured:

```text
2026-12-18T05:21:47.469233+0000 fw1 DROP-IN  203.0.113.66:59504 -> 192.168.20.10:21
2026-12-18T05:21:48.772334+0000 fw1 SSH-NEW  203.0.113.66:60342 -> 192.168.20.10:22
2026-12-18T05:21:49.074650+0000 fw1 DROP-IN  203.0.113.66:37960 -> 192.168.20.10:23
...
2026-12-18T05:21:55.899968+0000 fw1 SSH-NEW  203.0.113.66:56134 -> 192.168.20.10:22
Dec 18 05:21:57 srv1 sshd-session[460]: Failed password for deploy from 203.0.113.66 port 56134 ssh2
...
2026-12-18T05:22:08.369805+0000 ids alert 203.0.113.66:35628 -> 192.168.20.10:22 PYITE SSH connection burst from one source
```

In lnav, `/` searches, `n` jumps to the next match, `q` quits. lnav is a second opinion that doesn't depend on Loki: the files are the evidence the collector wrote.

```show
title: The attack, as the three sources saw it
text: "Run the defense test with mallory's scan and SSH guesses: the scan's drops, then the SSH connections the firewall allows, on fw1's outside port."
live:
  link: fw1:eth1
  filter: tcp and host 203.0.113.66
  match: SYN
  label: SYN
  color: "#e8590c"
tables:
  "what siem holds about 203.0.113.66":
    columns: [order, job, line]
    rows: []
simulate:
  - caption: "The scan: SYNs to closed ports, each dropped at fw1 and logged with the prefix DROP-IN."
    send: [{path: [mallory, fw1, srv1], label: "SYN, closed port", color: "#e8590c", drop: DROP-IN}]
    tables: {"what siem holds about 203.0.113.66": {set: [["1", firewall, DROP-IN]]}}
  - caption: "The guesses: new SSH connections fw1 lets through, logged with the prefix SSH-NEW."
    send: [{path: [mallory, fw1, srv1], label: "SYN :22", color: "#e8590c"}]
    tables: {"what siem holds about 203.0.113.66": {set: [["2", firewall, SSH-NEW]]}}
  - caption: "ids hears the copies and alerts on the fifth new connection within 60 seconds."
    send: [{from: fw1, to: ids, label: copy, color: "#868e96"}]
    tables: {"what siem holds about 203.0.113.66": {set: [["3", suricata, "alert, sid 1000101"]]}}
  - caption: "srv1 logs each login: Failed password, then one Accepted password."
    tables: {"what siem holds about 203.0.113.66": {set: [["4", auth, "Failed, then Accepted"]]}}
  - caption: "All three sources forward their lines to siem, each under its own job. With src_ip a label in every job, one selector finds the address in all of them."
    send:
      - {from: fw1, to: siem, label: firewall, color: "#1c7ed6"}
      - {path: [ids, fw1, siem], label: suricata, color: "#1c7ed6"}
      - {path: [srv1, fw1, siem], label: auth, color: "#1c7ed6"}
```

**Task 1.** On `siem`, create the case record `/root/cases/SOC-1.md` with a title line and two fields, each on its own line:

```text
# SOC-1: password guessing against srv1

attacker: 203.0.113.66
first_seen: 2026-12-18T05:21:47Z
```

- `attacker:` the address under investigation.
- `first_seen:` the earliest time any of the three sources saw that address, as written in the line and converted to UTC, in the form above, cut to the second. Use your own time, not the one shown here.

To find it, take the oldest line about the address in each job and compare their times:

```bash on:siem
for j in firewall suricata auth; do
  logcli --addr=http://127.0.0.1:3100 --quiet query --since=24h --limit=1 --forward "{job=\"$j\", src_ip=\"203.0.113.66\"}"
done
```

Remember to convert: `fw1` writes `-0600`, so add six hours; `srv1` writes Chicago time with no zone, so add six hours too; Suricata already writes UTC (`+0000`).

**What happened.** One label, set the same way in every job, turned three searches into one. The oldest line overall is from the firewall: the scan, which comes before any login. That is the usual order of an attack and the reason the firewall's drops matter: they are the first sign, here about ten seconds before the first password guess.

```quiz
question: "The oldest auth line from 203.0.113.66 is stored at 05:23:05Z, but the line says Dec 17 23:21:57. What do you write as its time?"
choices:
  - text: "2026-12-18T05:21:57Z, from the line, converted from Chicago time to UTC"
    correct: true
    why: "The written time is the event; the stored time may be when Alloy read a backlog. srv1 keeps Chicago time, six hours behind UTC in December."
  - text: "2026-12-18T05:23:05Z, because Loki's time is in UTC already"
    why: "Loki's time is in UTC, but it may be the read time. Evidence goes by the time the device wrote."
  - text: "2026-12-17T23:21:57Z, as written"
    why: "That's Chicago time with a Z on it, which says UTC: six hours off."
```

## Part 2 — The timeline

The record now says who and when it started. Next, what happened in between, as five events every analyst can find again.

```show
title: Five first events, in the order they happened
text: "Step through the attack's five first events. Each row is a source, each column a moment in UTC."
simplifies: "Times from this lab's measured run (2026-12-18), cut to the second; in your lab they differ, and the order is the same."
scene:
  type: lanes
  from: "soc-triage-timeline, the SOC-1 record of the measured run"
  lanes: [{firewall: fw1 (firewall)}, {suricata: ids (suricata)}, {auth: srv1 (auth)}]
  slots: [{t1: "05:21:47"}, {t2: "05:21:48"}, {t3: "05:21:57"}, {t4: "05:22:08"}, {t5: "05:22:35"}]
simulate:
  - caption: "The scan starts with port 21, closed by the firewall's rules. fw1 logs its first DROP-IN for 203.0.113.66: the oldest line about the address, so first_seen."
    pins: {now: t1}
    mark: {firewall.t1: {text: first drop, tone: warn}}
  - caption: "A second later the scan reaches port 22, which is allowed. fw1 logs SSH-NEW and lets it through."
    pins: {now: t2}
    mark: {firewall.t2: {text: first SSH allowed, tone: info}}
  - caption: "After the scan, the guessing starts: srv1 logs the first Failed password for deploy from the address."
    pins: {now: t3}
    mark: {auth.t3: {text: first failed login, tone: warn}}
  - caption: "The IDS's threshold, 5 new SSH connections in 60 seconds, is crossed: the first IDS alert. It comes after the first failed login, because the IDS counts connections."
    pins: {now: t4}
    mark: {suricata.t4: {text: first IDS alert, tone: warn}}
  - caption: "The tenth guess works: srv1 logs Accepted password. The timeline tells the story no single source told."
    pins: {now: t5}
    mark: {auth.t5: {text: first login, tone: bad}}
```

**Task 2.** Add a timeline to `/root/cases/SOC-1.md`: a heading `## Timeline (UTC)` and a table with the columns `time`, `source` and `event`, one row for each of these five events about 203.0.113.66, sorted by time, oldest first:

| source | event (write it exactly like this) | the line to find |
|---|---|---|
| `firewall` | `first drop` | the oldest `DROP-IN` line |
| `firewall` | `first SSH connection allowed` | the oldest `SSH-NEW` line |
| `suricata` | `first IDS alert` | the oldest alert |
| `auth` | `first failed login` | the oldest `Failed password` line |
| `auth` | `first successful login` | the oldest `Accepted password` line |

Each time is the time written in the line, in UTC, in the same form as `first_seen`. The finished record looks like this (your times differ):

```text
# SOC-1: password guessing against srv1

attacker: 203.0.113.66
first_seen: 2026-12-18T05:21:47Z

## Timeline (UTC)

| time | source | event |
|---|---|---|
| 2026-12-18T05:21:47Z | firewall | first drop |
| 2026-12-18T05:21:48Z | firewall | first SSH connection allowed |
| 2026-12-18T05:21:57Z | auth | first failed login |
| 2026-12-18T05:22:08Z | suricata | first IDS alert |
| 2026-12-18T05:22:35Z | auth | first successful login |
```

The queries from Part 1, with a line filter for each event, give you the lines, for example:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=24h --limit=1 --forward '{job="auth", src_ip="203.0.113.66"} |= "Failed password"'
```

Edit the file with `vi` or write it with a here-document (`cat >> /root/cases/SOC-1.md <<'EOF'` ... `EOF`).

**What happened.** You joined three sources on one key, the address, and sorted their events on one clock. The result says something none of the sources says alone: a scan found SSH open, guessing started ten seconds later, the IDS noticed the burst, and the tenth guess, under 40 seconds after the first, worked.

Notice that the IDS alert comes after the first failed login: the IDS counts connections, so it can only fire once enough have been made. An alert is often not the first sign, which is why a timeline starts from the oldest evidence, not from the alert.

```quiz
question: "A colleague's timeline has the first successful login before the first failed login. What is the most likely cause?"
choices:
  - text: "A time from srv1's syslog stamp was read as UTC instead of Chicago time, or the stored time was used for some rows"
    correct: true
    why: "Six hours off, or a backlog's read time, puts rows out of order. Check each row against the time written in its line and the zone of the device that wrote it."
  - text: "The attacker logged in first, then guessed"
    why: "That's possible in general, but not with a successful login from the same address seconds after a scan; check the times before believing the order."
  - text: "Loki sorts lines by job, not by time"
    why: "Loki returns lines in time order within a query; the order problem is in the times themselves."
```

## Summary

- A timeline lists an investigation's key events in time order, each with its time, its source and what happened, so that someone else can find the line behind it.
- Keep one zone and one precision throughout. Times written the same way in UTC sort correctly even as plain text.
- You used one label selector to find every line about an address in three sources, and line filters to narrow the answer by text.
- You read the raw files merged in lnav as a second opinion that doesn't depend on Loki.
- For evidence, the time written in the line counts, and you convert it to UTC yourself where the device wrote local time.
- Your case record holds five events: the first drop, the first allowed connection, the first failed login, the first IDS alert and the first successful login.
- The alert came after the first failed login. A timeline starts from the oldest evidence, not from the alert.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Timeline | The key events of an investigation in time order, each with time, source and event | Concepts for this lab |
| Case record | The file that holds the investigation's facts, starting with who and since when | Part 1 |
| Stream selector | The part of a query that picks streams by label | Concepts for this lab |
| Line filter | A part of a query that keeps or drops lines by their text | Concepts for this lab |
| Stored time | The time Loki files a line under | Concepts for this lab |
| First seen | The earliest time any source saw the address, in UTC | Part 1 |
| lnav | A log viewer that merges several files into one view sorted by time | Part 1 |

## Verify

```console
labctl check soc-triage-timeline
```

The checks read the record and compare each time with the oldest matching line in the raw files on `siem`, allowing 2 seconds.

## Security lens

- **What an attacker could do:** an attacker who gets onto a server will try to remove their traces from its local logs. The `Accepted password` line in `srv1`'s own `/var/log/auth.log` can be deleted; the copy on `siem` can't, from `srv1`.
- **How you'd notice:** compare the server's local log with the collector's copy. Lines on `siem` that are missing on the server mean someone edited the server's log.
- **What the timeline gives the response:** the first successful login, `deploy` from 203.0.113.66, tells the incident responders which account to lock, which address to block and from which moment to look at everything `deploy` did. The incident series starts from exactly that.
- **Protect the record:** a case record is evidence too. Keep it where the people under investigation can't edit it, and note who wrote each part.

## Further consideration

1. The IDS alert came after the first failed login. What rule would have fired at the scan, before any guess, and what would it cost in alerts from `scan1`?
2. Your timeline has five rows. Which other events from the logs would an incident responder want next, and which source has them?

## Reference

- Clifford Stoll, ["Stalking the Wily Hacker"](https://nsarchive.gwu.edu/document/17601-clifford-stoll-communications-acm), Communications of the ACM 31(5), May 1988 (copy held by the National Security Archive): the logbook kept during the watch (Introduction).
- [Grafana Loki 2.9, Log queries](https://grafana.com/docs/loki/v2.9.x/query/log_queries/): stream selectors and the line filters `|=`, `!=`, `|~`, `!~` (Concepts, Part 1).
- [Grafana Loki 2.9, LogCLI](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `query`, `--since`, `--limit`, `--forward` (Parts 1 and 2).
- [Grafana 11.0, Explore](https://grafana.com/docs/grafana/v11.0/explore/): log queries and their line counts over time in the browser (Part 1).
- [lnav documentation](https://docs.lnav.org/en/latest/): several files merged in one view by time, search, `:filter-in` (Part 1).
- [RFC 3339 §5.6](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.6): `Z` for UTC in a date and time (Concepts).
- [RFC 3339 §5.1](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.1), G. Klyne and C. Newman, July 2002: fields ordered from least to most precise, so times in one zone, one form and one precision sort as strings (Concepts).
- [NIST SP 800-61 Rev. 3](https://csrc.nist.gov/pubs/sp/800/61/r3/final): incident response records and evidence (Security lens).
- [MITRE ATT&CK T1070, Indicator Removal](https://attack.mitre.org/techniques/T1070/): attackers deleting or changing logs on a host they control (Security lens).
- [MITRE ATT&CK T1110.001, Password Guessing](https://attack.mitre.org/techniques/T1110/001/): failed logins followed by a success from the same address (Part 2).
