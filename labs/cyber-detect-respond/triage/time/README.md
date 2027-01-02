# Event time, not arrival time

## Introduction

**The problem.** Every line in a log store has two times: the time written in the line, when the thing happened, and the time the store received it. As long as the shipper keeps up, the two are a second apart. After a backlog, a restart or a network break they are not, and a timeline built from arrival times puts events in the wrong order. Evidence needs the first time. A second gap is in the names: the three sources write the same address three different ways, so a question about one address can't yet be asked across all of them.

**Where it came from.** `soc-reading-correlation` showed the three ways this network writes time, and why a stamp without a zone is ambiguous anywhere but where it was written. `soc-triage-collect` built the pipeline into Loki. This lab fixes the times and the names in that pipeline, with Grafana Alloy's processing stages. Its one piece of history, why Alloy's time layouts are written as one fixed reference date, belongs to Go's time package and is told in Concepts, where you need it.

**Where this lab fits.** This is the second of five labs in the `soc-triage` series of the Detect and respond module. It starts where `soc-triage-collect` ends. With event times and a shared `src_ip` label in place, `soc-triage-timeline` can follow one address across all three sources, and `soc-triage-rules` can join them.

## Before you start

- `soc-triage-collect` is solved: the firewall's drops, the intrusion detection system's (IDS's) alerts and `srv1`'s logins reach Loki on `siem`, each line labeled `job` and `host`. This lab starts there.
- `soc-reading-correlation`, the part on time: the three ways this network writes time.
- Basics assumed: reading a simple regular expression, and that a time zone is an offset from Coordinated Universal Time (UTC).

## Scenario

The security operations center (SOC) has one rule for evidence: every line keeps the time it was written. Right now Loki stores each line at the moment Grafana Alloy read it from the file, not the moment the device wrote it. As long as Alloy keeps up, the two are a second apart. After any backlog, a restart, a network break or a full queue, they are not, and a timeline built from the stored times would put events in the wrong order.

There is a second gap. You want to ask "everything from 203.0.113.66" across all three sources, but in Loki the address is only text inside each line, written three different ways.

The network is the one from `soc-triage-collect`:

| Node | Role | Address | Clock |
|---|---|---|---|
| mallory | attacker on the internet | 203.0.113.66 | UTC |
| scan1 | research scanner | 203.0.113.50 | UTC |
| fw1 | firewall, writes ulogd JavaScript Object Notation (JSON) | 203.0.113.1, 192.168.20.1, 192.168.40.1 | America/Chicago |
| srv1 | web server, writes syslog | 192.168.20.10 | America/Chicago |
| ids | Suricata, writes `eve.json` | 192.168.40.20 | UTC |
| mon1 | monitoring server | 192.168.40.30 | UTC |
| siem | collector, Grafana Alloy, Loki, Grafana | 192.168.40.10 | UTC |

## Concepts for this lab

**Event time and ingest time.** Every line in a log store has two times. The **event time** is when the thing happened, as the device wrote it in the line. The **ingest time** is when the store received the line. Alloy, with no instructions, gives Loki the ingest time: the moment it read the line. Loki then sorts and searches by that one stored time. So if the stored time is the ingest time, every question you ask about "when" is really about "when did Alloy read it".

**Alloy's pipeline.** A `loki.process` component sits between a source and `loki.write` and runs every line through its **stages**, in the order they are written, before passing it on. Stages that matter here:

| Stage | What it does |
|---|---|
| `stage.json` | parses the line as JSON and copies the fields you name into **extracted values**, a scratch map for later stages |
| `stage.regex` | matches a regular expression against the line; each named group `(?P<name>...)` becomes an extracted value |
| `stage.timestamp` | sets the line's stored time from an extracted value, parsed with a `format` |
| `stage.labels` | turns extracted values into labels on the line's stream |

Extracted values are not stored. They live only while the line passes through one `loki.process`, unless `stage.labels` (or another stage that writes) keeps them.

**Go's reference time.** Alloy is written in Go, and `stage.timestamp` hands a custom `format` to Go's own time parser, so it uses Go's way of describing a time format: you write one fixed date, `Mon Jan 2 15:04:05 MST 2006`, in the layout your logs use. Each part of that date stands for its field: `2006` is the year, `01` the month, `02` the day, `15` the hour, `04` the minute, `05` the second, `-0700` the offset. `.999999` is up to six digits of fractions, and `_2` is a day padded with a space.

The date looks arbitrary until you write it the way Go's own documentation does, "in numerical order": 01/02 03:04:05PM '06 -0700. Month 1, day 2, hour 3 (15 on a 24-hour clock), minute 4, second 5, year 6, and a zone seven hours west of Greenwich.

The package describes the model as demonstrating what the reference time looks like formatted your way ([Go, package time](https://pkg.go.dev/time#pkg-constants)). The cost of that design is the mistake it invites: in a layout written with any other date, the parts Go doesn't recognize as the reference time are treated as literal text, echoed verbatim when formatting and expected verbatim when parsing. The layout then doesn't match your lines, and the failure rule below decides what time they get.

**When parsing fails.** If the time can't be parsed, or the value is missing, `stage.timestamp`'s `action_on_failure` decides: the default, `fudge`, gives the line the last time the stage knows plus a nanosecond; `skip` keeps the ingest time. Neither is an error you'll see unless you look. And a format with no year makes Alloy use the current year.

## Part 1 — The time written in each line

First, see the gap. Stop Alloy on `siem` for a minute, run **Test your defense: scan and SSH guesses from mallory** (a port scan and Secure Shell (SSH) password guesses) from **Tests**, then start Alloy again:

```bash on:siem
pkill -x alloy
```

When the attack has finished, start it again:

```bash on:siem
nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy --disable-reporting \
  /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &
```

Then ask Loki for the newest failed logins in the `auth` job, with their stored times:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=10m --limit=3 --output=jsonl '{job="auth"} |= "Failed password"'
```

| Argument | Meaning |
|---|---|
| `--quiet` | don't print the query details first |
| `--output=jsonl` | one JSON object per line: `labels` (those that differ between the lines in the answer, here none), `line` and `timestamp` (the stored time) |
| `--limit=3` | only the three newest lines |
| `\|= "Failed password"` | only lines with this text (a line filter, more in `soc-triage-timeline`) |

One line of a measured answer, with the shipper stopped for 45 seconds:

```text
{"labels":{},"line":"Dec 17 23:27:46 srv1 sshd-session[720]: Failed password for monitor from 192.168.40.30 port 39064 ssh2","timestamp":"2026-12-18T05:28:24.362644277Z"}
```

The line says `23:27:46` on `srv1`'s Chicago clock, which is `05:27:46` UTC the next day. Loki stored it at `05:28:24`, when the shipper started again and read the backlog. The other lines written while it was stopped, 40 seconds of them, were all stored within the same millisecond: in Loki, they happened at once.

```show
title: Three ways to write the same instant
text: "Step through three real lines, one per source, and the time in UTC that Alloy stores for each once it knows how to read it."
simplifies: "Three lines from soc-triage-collect's run, cut to the time stamp; they are seconds apart, not one instant. The UTC times are worked out with Python's datetime; the first table is this lab's measured line."
scene: {type: table, from: "soc-triage-collect lines (fw1, ids, srv1); soc-triage-time, logcli with the shipper stopped 45 s"}
tables:
  "this lab, shipper stopped":
    columns: [line says (srv1), "in UTC", stored by Loki]
    rows: [["Dec 17 23:27:46", "05:27:46", "05:28:24.36"]]
  "one line per source":
    columns: [source, written in the line, "what Alloy must know", stored (UTC)]
    rows:
      - [fw1 (ulogd), "2026-12-17T21:39:32.321953-0600", "", ""]
      - [ids (Suricata), "2026-12-18T03:39:11.366815+0000", "", ""]
      - [srv1 (syslog), "Dec 17 21:40:12", "", ""]
simulate:
  - caption: "The gap first. With no timestamp stage, Loki stores each line at the time the shipper reads it. srv1 wrote this line at 23:27:46 on its Chicago clock, 05:27:46 UTC; the shipper was stopped and read it 38 seconds later."
    mark: {"this lab, shipper stopped": {"Dec 17 23:27:46": {stored by Loki: bad}}}
  - caption: "fw1's ulogd writes its local time with an offset. -0600 means six hours behind UTC, so 21:39:32 is 03:39:32 UTC. The line carries all it needs: Alloy only needs the layout."
    tables: {"one line per source": {set: [[fw1 (ulogd), "2026-12-17T21:39:32.321953-0600", "the layout only", "03:39:32.321953"]]}}
    mark: {"one line per source": {fw1 (ulogd): ok}}
  - caption: "Suricata writes UTC itself, offset +0000. Same layout as ulogd, so the same format string reads both."
    tables: {"one line per source": {set: [[ids (Suricata), "2026-12-18T03:39:11.366815+0000", "the layout only", "03:39:11.366815"]]}}
    mark: {"one line per source": {ids (Suricata): ok}}
  - caption: "srv1's syslog stamp has no year and no zone. Alloy must be told the zone (location: America/Chicago), and it assumes the current year. Without the zone it would store 21:40:12 UTC, six hours early."
    tables: {"one line per source": {set: [[srv1 (syslog), "Dec 17 21:40:12", "layout, zone; guesses the year", "03:40:12"]]}}
    mark: {"one line per source": {srv1 (syslog): warn}}
  - caption: "With a timestamp stage per source, all three are stored at the time written in them, in UTC, whenever Alloy happens to read them. Sorted by that time, the IDS's line comes first."
    mark: {"one line per source": {fw1 (ulogd): {stored (UTC): ok}, ids (Suricata): {stored (UTC): ok}, srv1 (syslog): {stored (UTC): ok}}}
```

**Task 1.** On `siem`, give each source a pipeline that reads the time written in the line and stores the line at that time. For `fw1` and `ids`, parse the JSON field `timestamp`; for `srv1`, take the syslog stamp at the start of the line, and set the zone to America/Chicago.

While you're there, also extract the source address into a value called `src_ip` in each pipeline: from the JSON field `src_ip`, and from the word after ` from ` in the syslog line.

```bash on:siem
cat > /etc/alloy/config.alloy <<'ALLOY'
// Alloy on siem: the same three sources, now each through a loki.process pipeline that stores the line
// at the time written in it.
loki.source.file "firewall" {
  targets    = [{__path__ = "/var/log/remote/fw1/firewall.json", job = "firewall", host = "fw1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.firewall.receiver]
}

loki.process "firewall" {
  // ulogd's JSON: take two fields out of the object
  stage.json {
    expressions = {time = "timestamp", src_ip = "src_ip"}
  }
  // the time with its offset from UTC, as Go's reference time 2006-01-02 15:04:05 -0700
  stage.timestamp {
    source = "time"
    format = "2006-01-02T15:04:05.999999-0700"
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "suricata" {
  targets    = [{__path__ = "/var/log/remote/ids/suricata.json", job = "suricata", host = "ids"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.suricata.receiver]
}

loki.process "suricata" {
  stage.json {
    expressions = {time = "timestamp", src_ip = "src_ip"}
  }
  stage.timestamp {
    source = "time"
    format = "2006-01-02T15:04:05.999999-0700"
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "auth" {
  targets    = [{__path__ = "/var/log/remote/srv1/auth.log", job = "auth", host = "srv1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.auth.receiver]
}

loki.process "auth" {
  // syslog's stamp, such as "Dec 17 23:24:17": no year and no zone
  stage.regex {
    expression = `^(?P<time>[A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2}) `
  }
  stage.regex {
    expression = ` from (?P<src_ip>[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+) port `
  }
  // the zone the stamp leaves out: srv1's clock keeps Chicago time
  stage.timestamp {
    source   = "time"
    format   = "Jan _2 15:04:05"
    location = "America/Chicago"
  }
  forward_to = [loki.write.siem.receiver]
}

loki.write "siem" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY
pkill -x alloy; for i in $(seq 50); do pgrep -x alloy >/dev/null || break; sleep 0.2; done
nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy --disable-reporting \
  /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &
```

The `for` loop waits, for up to 10 seconds, until the old `alloy` has exited, so the new one does not start while the old one still holds its port and its positions files.

Each `loki.source.file` keeps its name from `soc-triage-collect`, and so its positions file: Alloy reads on from where it stopped instead of sending every line again. Only `forward_to` changed: lines now go to a `loki.process` of the same name, and from there to `loki.write`.

What each new part means:

- `stage.json { expressions = {time = "timestamp", src_ip = "src_ip"} }`: copy the JSON field `timestamp` into the extracted value `time`, and `src_ip` into `src_ip`.
- `stage.timestamp { source = "time" ... }`: set the stored time from the extracted value `time`. `format: "2006-01-02T15:04:05.999999-0700"` is the layout of both JSON sources: date, `T`, time with fractions, and the offset.
- The two regular expressions are written between backticks, Alloy's raw strings, so a backslash such as `\.` reaches the regular expression as it is. The first `stage.regex` takes the 15 characters at the start of the syslog line: month name, a space-padded day, time. The second takes the address after ` from `; a line with no such address (a session closing, say) just doesn't get one.
- `format: "Jan _2 15:04:05"` is syslog's layout, and `location: America/Chicago` is the zone `srv1`'s clock keeps. Without `location`, Alloy would read the stamp as UTC, six hours early.

Run **Test your defense: scan and SSH guesses from mallory** again, then the same `logcli` query. The stored `timestamp` of the new lines now matches the time in the line, converted to UTC: for example `Dec 17 23:26:33` in the line, `2026-12-18T05:26:33Z` stored.

**What happened.** For each new line, Alloy ran the source's `loki.process` stages in order. `stage.json` or `stage.regex` pulled out the time as text; `stage.timestamp` parsed it with the layout, applied the offset in the line (JSON sources) or the zone you gave (syslog), and replaced the read time with the result.

Loki stores and sorts by that time, so lines from three devices with two clock settings now interleave in the true order. Lines read before this change keep their old stored times: Loki doesn't rewrite what it has.

```quiz
question: "srv1's clock is set to UTC by mistake, but the timestamp stage still says location: America/Chicago. What happens to srv1's lines in Loki?"
choices:
  - text: "They're stored six hours late, because Alloy adds Chicago's offset to stamps that were already UTC"
    correct: true
    why: "A syslog stamp says nothing about its zone, so Alloy trusts the location you set. The setting must match the clock of the device that writes the line."
  - text: "Alloy notices the mismatch and uses UTC"
    why: "It can't notice: the stamp carries no zone, so there's nothing to compare against."
  - text: "Nothing changes: Loki converts all times to UTC anyway"
    why: "Loki stores what Alloy gives it. The conversion is only as right as the zone Alloy was told."
```

## Part 2 — One name for the source address

Every pipeline now extracts the source address into `src_ip`, but it is thrown away at the end of the pipeline. To search by it, it must become a **label**.

**What a label costs.** Loki keeps one **stream** per distinct set of labels, and indexes only the labels. Adding `src_ip` splits each job's stream into one stream per address. On this lab's network that's a handful. On a busy internet-facing site, it could be millions, each a stream of its own, which Loki's label guidance warns against: labels should have few, bounded values.

The alternative is to keep the address in the line and parse it at query time (`| json` or `| regexp` in LogQL). This lab uses the label so the queries stay short; the next labs depend on it.

```show
title: One stream per label set
text: "Step through what stage.labels does to the auth job's lines. Each row is one label set, and so one stream."
simplifies: "Three of the label sets: mallory, mon1, and lines with no address (a session closing). scan1's and the IPv6 address's streams are left out; the line counts aren't shown."
scene: {type: table, from: "soc-triage-time, Task 2's config.alloy and logcli labels src_ip after an attack"}
tables:
  "streams in Loki, job auth":
    columns: [src_ip label, job, host, whose lines]
    rows: [["(none)", auth, srv1, every line]]
simulate:
  - caption: "Before stage.labels, every line of the job lands in one stream: {job=auth, host=srv1}. To find mallory's lines, Loki reads them all."
  - caption: "With stage.labels for src_ip, a line from 203.0.113.66 goes to a new stream that carries the address as a label."
    tables: {"streams in Loki, job auth": {set: [["203.0.113.66", auth, srv1, "mallory's"]]}}
    mark: {"streams in Loki, job auth": {"203.0.113.66": warn}}
  - caption: "mon1's failed checks, from 192.168.40.30, get a stream of their own."
    tables: {"streams in Loki, job auth": {set: [["192.168.40.30", auth, srv1, "mon1's"]]}}
    mark: {"streams in Loki, job auth": {"192.168.40.30": info}}
  - caption: "A line with no address keeps the old label set, {job=auth, host=srv1}. Every new address is a new stream: cheap here, with four addresses; costly with millions."
    tables: {"streams in Loki, job auth": {set: [["(none)", auth, srv1, "lines with no address"]]}}
    mark: {"streams in Loki, job auth": {"(none)": muted}}
```

**Task 2.** In each of the three `loki.process` blocks, add a `stage.labels` after `stage.timestamp` that makes `src_ip` a label:

```text
  stage.labels {
    values = {src_ip = ""}
  }
```

`values` is a map from label names to extracted values; an empty value means "the extracted value with the same name". Restart Alloy as in Task 1. Then ask Loki which values the label has:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet labels --since=10m src_ip
```

After an attack, the answer lists `192.168.40.30` (`mon1`), `203.0.113.50` (`scan1`) and `203.0.113.66` (`mallory`), and an address starting `fe80::`: an IPv6 link-local address, from packets on the internet side that the firewall dropped. Now one selector works across sources:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=10m --limit=5 '{src_ip="203.0.113.66"}'
```

**In the browser.** In [Grafana](web:siem:3000) **Explore**, the label browser now offers `src_ip` beside `job` and `host`.

**What happened.** `stage.labels` copied each line's extracted `src_ip` onto the line's labels before it was pushed. Loki filed it in the stream for that label set, created on first use. Because the firewall's, the IDS's and the server's lines all use the same label name with the same form of value, the selector `{src_ip="203.0.113.66"}` picks them from every job at once. This is normalization, done at the one point where every line passes.

```quiz
question: "A colleague suggests also making the client port (src_port) a label, to search by it. Why is that a bad idea here and everywhere?"
choices:
  - text: "Every connection uses a new port, so almost every line would start a new stream"
    correct: true
    why: "Client ports change with each connection, so the label has tens of thousands of values: the unbounded label Loki's guidance warns against. Parse it at query time with | json or | regexp instead."
  - text: "Loki labels can't hold numbers"
    why: "Label values are strings; a number is fine. The problem is how many different values there are."
  - text: "Alloy can only make one label per source"
    why: "One stage.labels can set many labels at once; the cost is in the streams they create."
```

## Summary

- Every line has an event time, when it was written, and an ingest time, when the store received it. Without instructions, Loki keeps the second.
- You stopped Alloy for a while and saw the backlog stored within one millisecond, as if everything had happened at once.
- An Alloy `loki.process` runs each line through stages in order: pull out values, set the time, add labels.
- A time layout is Go's fixed reference date, written the way your logs write time. A stamp without an offset also needs the zone it was written in.
- A time that can't be parsed raises no error you will notice. By default the line gets the previous line's time plus a nanosecond.
- You turned the source address into a label with the same name in all three jobs, so one selector finds an address everywhere.
- Every distinct label value makes a new stream, so labels should have few, bounded values.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Event time | When the thing happened, as the device wrote it in the line | Concepts for this lab |
| Ingest time | When the store received the line | Concepts for this lab |
| Pipeline | The stages a `loki.process` applies to every line, in order | Concepts for this lab |
| Extracted value | A value a stage copied out of the line, kept only while the line is in the pipeline | Concepts for this lab |
| Reference time | The one fixed date Go uses to describe any time layout | Concepts for this lab |
| Failure action | What the timestamp stage does when a time can't be parsed | Concepts for this lab |
| Label | An indexed name and value on a line's stream | Part 2 |
| Stream | The lines that share one distinct set of labels | Part 2 |
| Normalization | Giving the same thing the same name and form in every source | Part 2 |

## Verify

```console
labctl check soc-triage-time
```

Each check runs **Test your defense: scan and SSH guesses from mallory** first.

## Security lens

- **What an attacker could do:** an attacker who controls a device's clock, or its zone setting, controls where its lines land on your timeline. Move a clock back an hour and the break-in seems to come before the scan that found the way in.
- **How you'd notice:** compare the written time with the ingest time. A gap that is steady across sources is a delay; a gap on one device only is its clock. Keep every device on the Network Time Protocol (NTP) and alert on offsets.
- **Labels and denial of service:** if a label's values come from attacker-controlled data (an address, a user name, a web address), the attacker can make you create a stream per request. Loki's limits (`max_streams_per_user`, per-stream rate limits) stop the store falling over, but then real lines are refused.
- **How you'd prevent it:** prefer stamps with an offset (syslog in the newer Request for Comments (RFC) 5424 format, `-0600`) at the source, label only bounded values on a busy site, and keep the raw files on the collector as evidence of what was really written.

## Further consideration

1. RFC 3164 stamps have no year. What happens to `srv1`'s lines written on 31 December and read by Alloy after midnight on 1 January?
2. `fudge` hides a parse failure by giving the line the previous line's time. When would you rather have `skip`, and how would you find lines that failed?

## Reference

- [Grafana Alloy, loki.process](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.process/): stages run in order and share the extracted map; `stage.json` and `stage.regex` (named groups, RE2) fill it, `stage.labels` with an empty value meaning the same name; `stage.timestamp` with `source`, `format` (Go's `time.Parse` layout), `location`, `action_on_failure` with `fudge` as the default, the current year for formats without one, and the upstream time when there is no timestamp stage (Concepts, Parts 1 and 2).
- [Grafana Alloy, Types and values](https://grafana.com/docs/alloy/latest/get-started/configuration-syntax/expressions/types_and_values/): raw strings between backticks, with no escape sequences (Part 1).
- [Go, package time: constants](https://pkg.go.dev/time#pkg-constants): the reference time `Mon Jan 2 15:04:05 MST 2006`, `_2` for a space-padded day, fractional seconds; the Layout constant written "in numerical order", and the model of showing the reference time formatted your way; text not recognized as part of the reference time is echoed verbatim (Concepts).
- [Grafana Loki 2.9, Label best practices](https://grafana.com/docs/loki/v2.9.x/get-started/labels/bp-labels/): bounded label values, too many streams, filtering at query time instead (Part 2, Security lens).
- [Grafana Loki 2.9, LogCLI](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `query`, `labels`, `--output=jsonl` (Parts 1 and 2).
- [RFC 3164 §4.1.2](https://www.rfc-editor.org/rfc/rfc3164.html#section-4.1.2): the `Mmm dd hh:mm:ss` local-time stamp with no year or zone (Part 1).
- [RFC 3339 §5.6](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.6): date and time with an offset from UTC (Part 1).
- [Suricata 8.0.8, EVE JSON format](https://docs.suricata.io/en/suricata-8.0.8/output/eve/eve-json-format.html#common-section): the `timestamp` and `src_ip` fields of an alert (Part 1).
- [Grafana Loki 2.9, Configuration: limits_config](https://grafana.com/docs/loki/v2.9.x/configure/#limits_config): per-tenant stream limits (Security lens).
