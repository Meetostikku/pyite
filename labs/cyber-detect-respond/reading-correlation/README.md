# Logs from many places, joined into one story

## Introduction

**The problem.** Imagine a break-in at a shop with three witnesses. The guard at the door saw someone try every door handle and get turned away from most of them. The camera inside saw a figure walk in through the one unlocked door. The till recorded who logged in and when. None of the three knows the whole story. Put their accounts side by side, in time order, and it becomes clear.

**What it is.** A security information and event management (SIEM) system collects the log lines of many devices in one place. **Correlating** them means finding the lines from different sources that belong to the same event, and putting them side by side in time order. It sounds like bookkeeping. It is the step that turns three partial stories into one that an analyst can act on, and it goes wrong in quiet ways: two names for the same address, a clock in the wrong zone, a line that arrived an hour late.

**Where it came from.** `soc-primer` told how watching logs began, with a laboratory's ten-month watch of an intruder in 1986. The problems of this lesson got their first guide twenty years later. The National Institute of Standards and Technology (NIST) published Special Publication (SP) 800-92, Guide to Computer Security Log Management, written by Karen Kent and Murugiah Souppaya, in September 2006. It already names what this lesson works through: timestamps that disagree, clocks to synchronize to a common source, normalizing each source's fields, and rule-based correlation as its most common form. The formats and tools are newer; each section tells its own story where it teaches it.

**Where this lesson fits.** This is the second lesson of the Detect and respond module, after `soc-primer`, and the reading behind the `soc-triage` series. Each idea here comes back in one lab: the three sources in `soc-triage-collect`, time in `soc-triage-time`, the join in `soc-triage-timeline`, rules in `soc-triage-rules`, and the queue in `soc-triage-queue`.

## Before you start

- `soc-primer`: events, alerts, incidents, and what a security operations center (SOC) does with them.
- `security-detection-central-logging` (security): syslog, rsyslog as a collector, and why logs belong on a separate server.
- Basics assumed: addresses and ports, and that a server's own log records each login.

## One attack, three witnesses

A small site's logs work the same way. In this module's network, one attacker on the internet, `mallory` at 203.0.113.66, does two things: a quick scan of eight ports on the web server `srv1`, then ten password guesses over Secure Shell (SSH). Three devices write about it:

- **The firewall, `fw1`**, sees every packet that crosses it, and decides which pass. It knows addresses, ports and its own verdict. It doesn't see inside the packets it lets through, and it can't tell a right password from a wrong one.
- **The intrusion detection system (IDS), `ids`**, sees a copy of everything on the link to `srv1`, after the firewall. It matches traffic against rules: "5 new SSH connections from one address within 60 seconds." It never sees what the firewall dropped, and it can't read the encrypted SSH session, so it can't see whether a login worked.
- **The server, `srv1`**, sees the login itself: which account, which address, failed or accepted. It doesn't see the scan of ports the firewall dropped, because those packets never reached it.

```show
title: The same attack, seen three ways
text: "Step through mallory's attack and the line each device wrote about it, oldest first."
simplifies: "Five lines from soc-triage-timeline's measured run, as lnav merged them (times in UTC), cut to the fields that matter (srv1 is 192.168.20.10); the real attack writes dozens."
scene: {type: table, from: "soc-triage-timeline, lnav over the three collected files (measured run)"}
tables:
  "what each device wrote about 203.0.113.66":
    columns: [time (UTC), device, line]
    rows: []
simulate:
  - caption: "mallory probes port 21 on srv1. The firewall allows only SSH and the website, so it drops the packet and logs it. Only fw1 knows."
    tables: {"what each device wrote about 203.0.113.66": {set: [["05:21:47.469", fw1, "DROP-IN 203.0.113.66 -> srv1:21"]]}}
    mark: {"what each device wrote about 203.0.113.66": {"05:21:47.469": warn}}
  - caption: "A second later the scan reaches port 22. The firewall lets it through and logs the new connection; a copy reaches the IDS, which counts it."
    tables: {"what each device wrote about 203.0.113.66": {set: [["05:21:48.772", fw1, "SSH-NEW 203.0.113.66 -> srv1:22"]]}}
  - caption: "The password guess is wrong. Only srv1 knows: the firewall and the IDS can't see inside the encrypted session."
    tables: {"what each device wrote about 203.0.113.66": {set: [["05:21:57", srv1, "Failed password for deploy …"]]}}
    mark: {"what each device wrote about 203.0.113.66": {"05:21:57": warn}}
  - caption: "After enough new SSH connections from one address, the IDS rule fires and the IDS writes an alert. It never saw the dropped probes, which stopped at fw1."
    tables: {"what each device wrote about 203.0.113.66": {set: [["05:22:08.369", ids, "alert PYITE SSH connection burst"]]}}
    mark: {"what each device wrote about 203.0.113.66": {"05:22:08.369": warn}}
  - caption: "The tenth guess is right, and srv1 writes Accepted password. Three devices, three partial stories: only together do they say scan, guessing, and a break-in."
    tables: {"what each device wrote about 203.0.113.66": {set: [["05:22:35", srv1, "Accepted password for deploy"]]}}
    mark: {"what each device wrote about 203.0.113.66": {"05:22:35": bad}}
```

Each source answers a different question. The firewall answers "who knocked, and which doors". The IDS answers "what did the traffic that got in look like". The server answers "did they get in, and as whom". The rest of this lesson is about how a security information and event management (SIEM) system puts the three accounts side by side.

## Normalizing: one name for one thing

Here are three real lines, from `soc-triage-collect`, about the same attacker. Each source writes the attacker's address differently:

```text
{"timestamp": "2026-12-17T21:39:32.321953-0600", ..., "oob.prefix": "SSH-NEW ", ..., "src_ip": "203.0.113.66", "dest_ip": "192.168.20.10"}
{"timestamp":"2026-12-18T03:39:11.366815+0000",...,"event_type":"alert","src_ip":"203.0.113.66","src_port":57798,...}
Dec 17 21:40:12 srv1 sshd-session[569]: Failed password for deploy from 203.0.113.66 port 41822 ssh2
```

The firewall's line comes from ulogd, a program that writes the packets a firewall rule logs as JavaScript Object Notation (JSON). The IDS's line comes from Suricata's `eve.json`. Both happen to call the address `src_ip`. The server's line is plain text, and the address is a word after `from`.

**Normalizing** means turning each source's way of saying a thing into one shared name and one shared form. Special Publication (SP) 800-92, the guide to computer security log management of the National Institute of Standards and Technology (NIST) ([NIST CSRC: SP 800-92](https://csrc.nist.gov/pubs/sp/800/92/final)), calls it converting "each log data field" to a particular representation, and notes that it makes analysis much easier when many formats are in use.

After normalizing, all three lines carry a field `src_ip` with the value `203.0.113.66`. Then one question, "show me everything about 203.0.113.66", works across all of them.

Without it, the analyst writes three questions in three dialects and joins the answers in their head. That is slow at 3 a.m., and it is how a line gets missed.

Normalizing has a cost. It needs a parser per source, and SP 800-92 warns that it can be resource-intensive for complex entries such as IDS records. A parser also breaks when a vendor changes its format. This module needs only a handful of shared names: `src_ip`, the source (`job`), the device (`host`) and the time.

```show
title: "Three ways to write one address, then one name"
text: "Step through how each source writes mallory's address, and what normalizing turns it into."
simplifies: "Only the address field of the three lines quoted above; the real lines carry many more fields, and each source needs its own parser."
scene: {type: table, from: "soc-triage-collect's three lines about 203.0.113.66, as quoted in this lesson"}
tables:
  "the attacker's address":
    columns: [source, as written, after normalizing]
    rows: []
simulate:
  - caption: "The firewall's line comes from ulogd, as JSON. It calls the address src_ip."
    tables: {"the attacker's address": {set: [["fw1, ulogd JSON", "\"src_ip\": \"203.0.113.66\"", ""]]}}
  - caption: "The IDS's line comes from Suricata's eve.json. It happens to call the address src_ip too."
    tables: {"the attacker's address": {set: [["ids, Suricata eve.json", "\"src_ip\":\"203.0.113.66\"", ""]]}}
  - caption: "srv1's line is plain text. There is no field at all: the address is just a word after from."
    tables: {"the attacker's address": {set: [["srv1, syslog text", "from 203.0.113.66 port 41822", ""]]}}
    mark: {"the attacker's address": {"srv1, syslog text": warn}}
  - caption: "Normalizing gives each source's way of saying it one shared name and form: all three lines now carry src_ip with the value 203.0.113.66."
    tables: {"the attacker's address": {set: [["fw1, ulogd JSON", "\"src_ip\": \"203.0.113.66\"", "src_ip=203.0.113.66"], ["ids, Suricata eve.json", "\"src_ip\":\"203.0.113.66\"", "src_ip=203.0.113.66"], ["srv1, syslog text", "from 203.0.113.66 port 41822", "src_ip=203.0.113.66"]]}}
  - caption: "Now one question, show me everything about 203.0.113.66, works across all three sources, instead of three questions in three dialects."
    mark: {"the attacker's address": {"fw1, ulogd JSON": ok, "ids, Suricata eve.json": ok, "srv1, syslog text": ok}}
```

## Time: the join key that lies

Everything an analyst concludes depends on order. "The successful login came after the guesses" is evidence of a break-in. Reverse the order and it is a user who logged in and then mistyped. So the most important field on every line is its time, and it is the field that goes wrong most often.

The three sources in this module write time in three different ways (all three were measured in `soc-triage`):

| Source | As written | What it says | What it leaves out |
|---|---|---|---|
| fw1, ulogd JSON | `2026-12-17T21:39:32.321953-0600` | local time, with its offset from UTC | nothing: the offset makes it exact |
| ids, Suricata `eve.json` | `2026-12-18T03:39:11.366815+0000` | UTC itself (offset zero) | nothing |
| srv1, syslog line | `Dec 17 21:40:12` | local time, to the second | the year, and the zone |

Coordinated Universal Time (UTC) is the world's reference clock, the same everywhere. The first two forms follow Request for Comments (RFC) 3339: a date, a time and an offset such as `-0600`, "six hours behind UTC". `21:39:32-0600` and `03:39:32+0000` the next day are the same instant.

The third form is the old syslog stamp from RFC 3164: `Mmm dd hh:mm:ss`, "the local time", with a space before a one-digit day (`Dec  7`). It has no year and no zone. RFC 3164 itself says that adding them would break the format's original intent.

To place that line in time, you need to know which zone `srv1`'s clock was set to (here, America/Chicago, six hours behind UTC in December), and guess the year. The newer syslog format, RFC 5424, fixes this with a full RFC 3339 stamp, but many servers still send the old one by default.

Why do the newer formats insist on an offset? RFC 3339 gives three reasons:

- Daylight saving rules are convoluted and change by local law at unpredictable times, so interoperability is best achieved with UTC (§4.1).
- Labeling offsets with letters had interoperated poorly, and RFC 2822 had already made numeric offsets mandatory (§4.2).
- A time with no zone at all is wrong in most of the world: the RFC says reading one "will fail in approximately 23/24 of the globe" ([RFC 3339 §4.4](https://www.rfc-editor.org/rfc/rfc3339.html#section-4.4)).

That is exactly srv1's syslog line: correct where it was written, ambiguous anywhere else.

```mermaid
flowchart TD
  A["Dec 17 21:40:12 (srv1, no zone)"] --> B{"Which zone was srv1's clock in?"}
  B -->|"America/Chicago, UTC-6"| C["2026-12-18 03:40:12 UTC: right"]
  B -->|"assumed UTC"| D["2026-12-17 21:40:12 UTC: six hours early"]
```

Two more things go wrong with time:

- **Clocks drift.** Each device stamps lines from its own clock, and a clock that isn't corrected wanders. NIST SP 800-92 gives the example of timestamps saying event A came 45 seconds before event B when it really came two minutes after. The fix is the Network Time Protocol (NTP): every device sets its clock from a shared time source, which SP 800-92 recommends. (Lab containers share the host's clock, so they never drift; real servers do.)
- **Arrival is not the event.** A line can reach the SIEM seconds or hours after it was written: a queue held it while the network was down, or the shipper was restarted and read a backlog.

  If the SIEM stamps each line with the time it arrived (the **ingest time**) instead of the time written in it (the **event time**), a backlog of an hour lands as one burst "now", and its order against other sources is wrong.

In `soc-triage-time` you'll see both kinds of time side by side, and make the SIEM keep each line's event time, converted to UTC.

<details class="deeper"><summary>Going deeper: where the time formats and clock sync come from</summary>

- **The time format.** RFC 3339 was written by Graham Klyne and Chris Newman and published in July 2002 ([RFC 3339](https://www.rfc-editor.org/rfc/rfc3339.html)).
- **Clock synchronization.** David L. Mills described NTP in RFC 958 in September 1985 ([RFC 958](https://www.rfc-editor.org/rfc/rfc958.html)).

</details>

## Joining: same key, same window

With names and times normalized, the SIEM can **correlate**: find lines from different sources that belong together. SP 800-92 calls rule-based correlation, matching log entries from several sources by rules, the most common form.

A join needs two things:

- **A key**: a field both sides share, with the same meaning. Here, `src_ip`. Other common keys are a user name, a host name, a session identifier.
- **A window**: how close in time the two sides must be. Lines from the same address a week apart are probably not one story; a minute apart, probably are.

```show
title: A five-minute window sliding over two sources
text: "The correlation asks, at each moment: did the IDS alert on an address that also failed logins in the last 5 minutes? Step through four moments of a measured run."
simplifies: "Counts from a throwaway run of soc-triage-rules (Dec 21, UTC), two runs of its defense test; each is a logcli instant query over the last 5 minutes. Loki's ruler evaluates every 10 seconds; four moments are shown."
scene: {type: table, from: "throwaway run of soc-triage-rules (Dec 21): logcli instant-query, Loki ruler state"}
tables:
  "inside the last 5 minutes":
    columns: [src_ip, IDS alerts, failed logins, "correlated alert?"]
    rows:
      - ["192.168.40.30", "", "", ""]
      - ["203.0.113.66", "", "", ""]
simulate:
  - caption: "10:52:34, two minutes after mallory's first run: 9 failed logins and 1 IDS alert from 203.0.113.66, both inside the window. The key matches on both sides: one alert, IDSAlertAndSSHFailures. mon1 has 9 failed logins and no IDS alert: one side alone, no correlated alert."
    tables: {"inside the last 5 minutes": {set: [["192.168.40.30", "0", "9", "no"], ["203.0.113.66", "1", "9", "yes: critical"]]}}
    mark: {"inside the last 5 minutes": {"203.0.113.66": bad, "192.168.40.30": muted}}
  - caption: "10:53:43, during a second run: 18 failed logins and 2 IDS alerts. Still one alert for the address, not a new one per run."
    tables: {"inside the last 5 minutes": {set: [["192.168.40.30", "0", "13", "no"], ["203.0.113.66", "2", "18", "yes: critical"]]}}
  - caption: "10:55:43: the first run's lines have slid out of the window. 1 IDS alert and 9 failed logins remain, from the second run, so the join still holds."
    tables: {"inside the last 5 minutes": {set: [["192.168.40.30", "0", "16", "no"], ["203.0.113.66", "1", "9", "yes: critical"]]}}
  - caption: "10:59:35, more than 5 minutes after the last guess: nothing from 203.0.113.66 is left on either side. The join finds nothing, the rule is inactive, and the alert resolves. mon1 never had an IDS alert, so it never correlated."
    tables: {"inside the last 5 minutes": {set: [["192.168.40.30", "0", "16", "no"], ["203.0.113.66", "0", "0", "no: resolved"]]}}
    mark: {"inside the last 5 minutes": {"203.0.113.66": ok}}
```

A correlated alert is worth more than either half. An IDS alert alone says "lots of SSH connections", which a backup job also makes. Failed logins alone are what `mon1`'s broken check makes all day. Both together, from one address, within minutes, is much more likely to be password guessing. The price is that the join only works if the key and the clock are right on both sides, which is why normalizing comes first.

## How a rule becomes an alert

A **detection rule** is a stored question the SIEM asks on a schedule. Each time it runs, every answer that comes back is an alert.

In Loki, the log store this module uses, questions are written in **LogQL**, its query language. A LogQL query starts with a **stream selector** in braces, which picks lines by their labels, then optional **line filters**:

```text
{job="auth"} |= "Failed password"
```

This picks every line from the `auth` source that contains the text `Failed password`. Read it piece by piece:

| Piece | Meaning |
|---|---|
| `{job="auth"}` | lines whose label `job` is `auth`: the server's authentication log |
| `\|=` | keep lines that contain the text that follows (`!=` drops them, `\|~` matches a regular expression) |
| `"Failed password"` | the text sshd writes for each wrong password |

To turn lines into numbers, wrap the query in a **metric query**:

```text
sum by (src_ip) (count_over_time({job="auth"} |= "Failed password" [5m])) > 5
```

| Piece | Meaning |
|---|---|
| `count_over_time(... [5m])` | for each stream, how many matching lines in the last 5 minutes |
| `sum by (src_ip)` | add them up per value of the `src_ip` label: one number per address |
| `> 5` | keep only the addresses with more than 5 |

Loki's **ruler** runs such expressions every few seconds (every 10 seconds in this module). Each address left after `> 5` becomes one firing alert, with `src_ip` among its labels. The ruler sends it to **Alertmanager**, which holds the queue, groups related alerts, and lets an analyst silence them. You run these queries with `logcli`, Loki's command line client, in `soc-triage-timeline`, and write the rules in `soc-triage-rules`.

```mermaid
flowchart TD
  L["log lines in Loki"] --> Q["rule: LogQL metric query, every 10 s"]
  Q -->|"one series per src_ip over the threshold"| A["alerts, with labels"]
  A --> M["Alertmanager: route, group, silence"]
  M --> V["the queue an analyst works"]
```

The correlation from the previous section is two such counts joined with `and on (src_ip)`: keep a number from the left side only where the right side has a number for the same `src_ip`. It was measured to work on this module's stack before it went into the labs.

## Sigma: one rule, any SIEM

Every SIEM has its own query language, LogQL in Loki being one, and a detection written for one doesn't run on another. **Sigma** is an open, shared format for writing detection rules once, in YAML, so they can be translated into any of them. The SigmaHQ project maintains the format and a public collection of rules.

The problem Sigma was made for is sharing. Detection rules used to live in each vendor's or platform's own database, so a good rule written at one site couldn't help another site with a different SIEM. Sigma's own documentation compares it with Snort: what shared Snort rules do for network traffic, Sigma does for logs.

The design choice behind it is a trade-off, and the project states it. Sigma supports basic searches and only a few common correlations, such as counts and sums, which it says cover more than 90% of day-to-day detection needs. Keeping the language that small is what lets one rule translate to many SIEMs. The cost is the other side of the same choice: a detection outside that common core is written in one SIEM's own language, and doesn't travel.

A Sigma rule has a few main parts:

- `title`, `id`, `status`: what it detects, a unique identifier, how tested it is.
- `logsource`: which kind of log it reads, by `category`, `product` and `service` (here: `linux`, `auth`).
- `detection`: one or more named **selections** of field values or keywords, and a `condition` that combines them.
- `level`: the severity, from `informational` to `critical`.
- `tags`: links to outside frameworks, such as ATT&CK techniques (below).

A threshold over time is a **correlation rule**, a second document that counts the first rule's matches. Here is the brute-force rule from this module, written in Sigma for this lesson:

```yaml
title: Failed SSH password on a Linux server
name: ssh_failed_password
status: experimental
logsource:
  product: linux
  service: auth
detection:
  keywords:
    - 'Failed password for'
  condition: keywords
level: low
---
title: SSH password guessing from one address
status: experimental
correlation:
  type: event_count
  rules:
    - ssh_failed_password
  group-by:
    - src_ip
  timespan: 5m
  condition:
    gt: 5
level: medium
tags:
  - attack.credential-access
  - attack.t1110.001
```

Translated by hand to LogQL, piece by piece:

| Sigma | LogQL |
|---|---|
| `logsource: product linux, service auth` | `{job="auth"}`: the stream that carries `srv1`'s auth log |
| `keywords: 'Failed password for'` | `\|= "Failed password for"` |
| `type: event_count`, `timespan: 5m` | `count_over_time(... [5m])` |
| `group-by: src_ip` | `sum by (src_ip) (...)` |
| `condition: gt: 5` | `> 5` |

```text
sum by (src_ip) (count_over_time({job="auth"} |= "Failed password for" [5m])) > 5
```

The table shows what Sigma can't know: that this site's auth log is the stream `{job="auth"}`, and that `src_ip` is a label someone extracted from the line. That mapping from Sigma's log source and field names to one SIEM's is site configuration. The `sigma-cli` tool, with a backend per SIEM (one exists for Loki), does the translation automatically given such a mapping. This module does it by hand, so the pieces stay visible.

```show
title: "One Sigma rule, translated to LogQL piece by piece"
text: "Step through the brute-force rule above, one Sigma part at a time, and the LogQL it becomes."
simplifies: "The hand translation from this lesson; sigma-cli with its Loki backend does the same automatically, given the site's field mapping."
scene: {type: table, from: "this lesson's Sigma rule and its hand translation; SigmaHQ docs on rules and correlations"}
tables:
  "Sigma → LogQL":
    columns: [Sigma, LogQL]
    rows: []
simulate:
  - caption: "logsource says which kind of log the rule reads: product linux, service auth. On this site that is the stream job=auth."
    tables: {"Sigma → LogQL": {set: [["logsource: linux, auth", "{job=\"auth\"}"]]}}
  - caption: "The detection's keyword becomes a line filter: keep the lines that contain Failed password for."
    tables: {"Sigma → LogQL": {set: [["keywords: Failed password for", "|= \"Failed password for\""]]}}
  - caption: "The second document is a correlation rule. Its type event_count over a timespan of 5m becomes count_over_time over 5 minutes."
    tables: {"Sigma → LogQL": {set: [["event_count, timespan: 5m", "count_over_time(... [5m])"]]}}
  - caption: "group-by src_ip becomes sum by (src_ip): one number per address."
    tables: {"Sigma → LogQL": {set: [["group-by: src_ip", "sum by (src_ip) (...)"]]}}
  - caption: "The condition gt 5 becomes > 5: keep only the addresses with more than 5."
    tables: {"Sigma → LogQL": {set: [["condition: gt: 5", "> 5"]]}}
  - caption: "The finished query is the module's own rule. Two rows are site configuration Sigma can't know: that the auth log is job=auth, and that src_ip is a label someone extracted."
    mark: {"Sigma → LogQL": {"logsource: linux, auth": warn, "group-by: src_ip": warn}}
```

<details class="deeper"><summary>Going deeper: who made Sigma</summary>

Sigma was released by Florian Roth in 2017, and the project credits him and Thomas Patzke as its main developers ([Sigma, About](https://sigmahq.io/docs/guide/about.html)).

</details>

## Naming the attack: ATT&CK

**MITRE ATT&CK** is a public catalog of what attackers do, organized as **tactics** (the goal: get credentials, discover services) and **techniques** (how: guess passwords, scan ports), each with an identifier. Two techniques cover this module's attack:

- **T1110, Brute Force**, and its sub-technique **T1110.001, Password Guessing**: trying passwords, often from a list of common ones, without knowing the right one. ATT&CK's own detection advice for it includes repeated failed SSH logins followed by a success from the same address, which is exactly what `soc-triage-timeline` shows.
- **T1046, Network Service Discovery**: listing the services a remote host offers, typically with a port scanner. ATT&CK suggests looking for many connections to many services within a time window; `fw1`'s drop log is where this module sees it.

Tagging a rule with a technique (`attack.t1110.001` in the Sigma rule above) does three things. It tells the analyst what the alert is about in shared words. It lets the team ask which techniques they have rules for, and which they have none for. And it links one technique to the next: once a guess works, the attacker holds a valid account (T1078, Valid Accounts), which is where the incident series starts on `srv1`.

```show
title: "mallory's attack, named in ATT&CK"
text: "Step through the attack in order: the technique each step is, and where this module sees it."
simplifies: "Three techniques from this lesson; ATT&CK lists many more, and each has its own detection advice."
scene:
  type: lanes
  from: "MITRE ATT&CK T1046, T1110 and T1110.001, T1078 (this lesson's Reference)"
  lanes: [{tech: "ATT&CK technique"}, {seen: "where we see it"}]
  slots: [{scan: "scan the ports"}, {guess: "guess passwords"}, {valid: "use the account"}]
simulate:
  - caption: "First mallory lists srv1's services with a port scan: T1046, Network Service Discovery. ATT&CK suggests looking for many connections to many services in a time window, which fw1's drop log shows."
    pins: {now: scan}
    mark: {tech.scan: {text: "T1046", tone: info}, seen.scan: {text: "fw1's drop log", tone: warn}}
  - caption: "Then ten password guesses over SSH: T1110, Brute Force, sub-technique T1110.001, Password Guessing. Its sign is repeated failed logins, then a success, from one address."
    pins: {now: guess}
    mark: {tech.guess: {text: "T1110.001", tone: info}, seen.guess: {text: "fails, then a success", tone: bad}}
  - caption: "The Sigma rule carries the tag attack.t1110.001. Now the alert says what it is about in shared words, and the team can ask which techniques it has rules for."
    mark: {tech.guess: {text: "tag attack.t1110.001", tone: ok}}
  - caption: "Once a guess works, mallory holds a real account: T1078, Valid Accounts. That is where the incident series picks up the story on srv1."
    pins: {now: valid}
    mark: {tech.valid: {text: "T1078", tone: info}, seen.valid: {text: "soc-incident, srv1", tone: bad}}
```

## Going deeper

<details class="deeper"><summary>Going deeper: labels or parsing at query time</summary>

Loki stores lines in **streams**, one per distinct set of labels, and indexes only the labels. So there are two ways to make `src_ip` usable: extract it when the line arrives and make it a label (a new stream per address), or keep it in the line and extract it in each query (`| json`, `| regexp`). Grafana's label best practices warn against labels with unbounded values, because every new value makes a new stream: a large index and small chunks. Source addresses on an internet-facing site are unbounded.

In this module's lab, a handful of addresses ever appear, so `src_ip` becomes a label in `soc-triage-time`, which keeps every query short. On a busy site, you would keep the label set small (`job`, `host`) and parse the address at query time, or use Loki 3's structured metadata.

</details>

## Summary

- Each log source sees only part of an attack: the firewall sees who knocked, the IDS sees the traffic that got in, and the server sees whether a login worked.
- Normalizing gives one thing one name in every source, so that a single question works across all of them. It costs a parser per source.
- Time is the most important field and the one that goes wrong most often. Know each source's zone, and store the time the event happened, not the time the line arrived.
- A correlation joins sources on a shared key inside a time window, and both must be right on both sides.
- A detection rule is a stored question asked on a schedule. Every answer above its threshold becomes one alert.
- Sigma describes a detection once, in a shared format. Which log stream and which field names it means on your site is configuration you supply.
- An ATT&CK technique identifier names what the attacker did in shared words, and shows which techniques a team has no rule for.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Normalizing | Turning each source's way of saying a thing into one shared name and form | Normalizing: one name for one thing |
| Event time | When the thing happened, as written in the line | Time: the join key that lies |
| Ingest time | When the line arrived at the SIEM | Time: the join key that lies |
| Coordinated Universal Time (UTC) | The world's reference clock, the same everywhere | Time: the join key that lies |
| Correlate | Find lines from different sources that belong together | Joining: same key, same window |
| Key | A field both sides of a join share, with the same meaning | Joining: same key, same window |
| Window | How close in time the two sides of a join must be | Joining: same key, same window |
| Detection rule | A stored question the SIEM asks on a schedule | How a rule becomes an alert |
| Stream selector | The part of a LogQL query that picks lines by their labels | How a rule becomes an alert |
| Ruler | The part of Loki that runs rules and sends their alerts to Alertmanager | How a rule becomes an alert |
| Sigma | An open format for writing a detection once and translating it to any SIEM | Sigma: one rule, any SIEM |
| Technique | An entry in ATT&CK for how attackers reach a goal | Naming the attack: ATT&CK |

## Check your understanding

1. A firewall log shows 6 dropped packets from an address, and the server's auth log shows nothing from it. What can you conclude about what the attacker reached, and what can't you?
2. Two log lines say `Dec 17 21:40:12` and `2026-12-18T03:39:11+0000`. Which happened first? What do you need to know before you can answer?
3. Your correlation joins IDS alerts and failed logins by `src_ip`. The IDS calls the field `src_ip`, but a new server's log calls it `client`. What happens to the correlated alert for an attack on that server, and where would you fix it?
4. A log shipper restarts and reads an hour of backlog in one second. If the SIEM uses ingest time, what does the timeline look like, and which conclusions become wrong?
5. You find a Sigma rule for your attack in a public collection. What do you have to supply before it runs on your SIEM?

## Where you'll see this

- `soc-triage-collect`: the three sources, and what each records of the attack.
- `soc-triage-time`: the three time formats, event time against ingest time, and `src_ip` as one shared label.
- `soc-triage-timeline`: one query across all three sources, and the timeline in the case record.
- `soc-triage-rules`: the threshold rule above and the `and on (src_ip)` correlation, in Loki's ruler.
- `soc-triage-queue`: what Alertmanager does with the alerts.

## Reference

- [NIST SP 800-92, Guide to Computer Security Log Management](https://csrc.nist.gov/pubs/sp/800/92/final), Karen Kent and Murugiah Souppaya, September 2006: the authors and date (Introduction); the problems it names (Introduction); inconsistent timestamps (the 45-seconds-versus-two-minutes example) and clock synchronization to a common time source; log normalization; rule-based correlation as the most common form (normalizing, time, joining).
- [RFC 3164 §4.1.2](https://www.rfc-editor.org/rfc/rfc3164.html#section-4.1.2): the `Mmm dd hh:mm:ss` local-time stamp with a space-padded day and no year or zone; §5.1 on adding a year (time).
- [RFC 5424 §6.2.3](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.3): the newer syslog timestamp, an RFC 3339 time with an offset (time).
- [RFC 3339 §5.6](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.6): date and time with a numeric offset from UTC (time). [RFC 3339 §4.1, §4.2 and §4.4](https://www.rfc-editor.org/rfc/rfc3339.html#section-4.4), G. Klyne and C. Newman, July 2002 (time, going deeper): why UTC, offsets labeled with letters interoperating poorly, and why an unqualified local time fails "in approximately 23/24 of the globe" (time).
- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905.html): the Network Time Protocol, version 4 (time). [RFC 958](https://www.rfc-editor.org/rfc/rfc958.html), D.L. Mills, September 1985: describes NTP as evolved from the Time Protocol and the ICMP Timestamp message (time, going deeper).
- [Suricata 8.0.8, EVE JSON format](https://docs.suricata.io/en/suricata-8.0.8/output/eve/eve-json-format.html#event-type-alert): the `eve.json` alert record and its fields (three witnesses, normalizing).
- [netfilter, ulogd](https://www.netfilter.org/projects/ulogd/): the userspace logging daemon for netfilter, with its JSON output (three witnesses).
- [Grafana Loki 2.9, LogQL log queries](https://grafana.com/docs/loki/v2.9.x/query/log_queries/) and [metric queries](https://grafana.com/docs/loki/v2.9.x/query/metric_queries/): stream selectors, line filters, `count_over_time`, `sum by`, comparison and the `and on` set operator (rules).
- [Grafana Loki 2.9, Alerting and recording rules](https://grafana.com/docs/loki/v2.9.x/alert/): the ruler, Prometheus-compatible rules with LogQL expressions, `alertmanager_url` (rules).
- [Grafana Loki 2.9, Label best practices](https://grafana.com/docs/loki/v2.9.x/get-started/labels/bp-labels/): bounded labels, streams, and filtering instead of high-cardinality labels (going deeper).
- [Prometheus Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, inhibition and silences (rules).
- [Sigma, About](https://sigmahq.io/docs/guide/about.html): released by Florian Roth in 2017, credited as mainly developed by Roth and Thomas Patzke; rule sets that used to live in vendor- or platform-specific databases; the comparison with Snort; the design philosophy of basic searches and a few correlations covering more than 90% of daily needs (Sigma; the release and developers in its going-deeper fold).
- [Sigma, Rules](https://sigmahq.io/docs/basics/rules.html): the fields of a rule (`logsource`, `detection`, `condition`, `level`, `tags`) and `sigma-cli` backends, Grafana Loki among them (Sigma).
- [Sigma, Correlation rules](https://sigmahq.io/docs/meta/correlations.html): `event_count`, `group-by`, `timespan`, `condition` (Sigma).
- [MITRE ATT&CK T1110.001, Password Guessing](https://attack.mitre.org/techniques/T1110/001/) and [T1110, Brute Force](https://attack.mitre.org/techniques/T1110/): the technique and its detection advice for sshd logs (ATT&CK).
- [MITRE ATT&CK T1078, Valid Accounts](https://attack.mitre.org/techniques/T1078/): using a real account's credentials (ATT&CK).
- [MITRE ATT&CK T1046, Network Service Discovery](https://attack.mitre.org/techniques/T1046/): scanning for remote services and detecting many probes in a time window (ATT&CK).
