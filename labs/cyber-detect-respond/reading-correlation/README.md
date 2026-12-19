# Logs from many places, joined into one story

## Before you start

- `soc-primer`: events, alerts, incidents, and what a security operations center (SOC) does with them.
- `security-detection-central-logging` (security): syslog, rsyslog as a collector, and why logs belong on a separate server.

## One attack, three witnesses

Imagine a break-in at a shop with three witnesses. The guard at the door saw someone try every door handle and get turned away from most of them. The camera inside saw a figure walk in through the one unlocked door. The till recorded who logged in and when. None of the three knows the whole story. Put their accounts side by side, in time order, and it becomes clear.

A small site's logs work the same way. In this module's network, one attacker on the internet, `mallory` at 203.0.113.66, does two things: a quick scan of eight ports on the web server `srv1`, then ten password guesses over Secure Shell (SSH). Three devices write about it:

- **The firewall, `fw1`**, sees every packet that crosses it, and decides which pass. It knows addresses, ports and its own verdict. It doesn't see inside the packets it lets through, and it can't tell a right password from a wrong one.
- **The intrusion detection system (IDS), `ids`**, sees a copy of everything on the link to `srv1`, after the firewall. It matches traffic against rules: "5 new SSH connections from one address within 60 seconds." It never sees what the firewall dropped, and it can't read the encrypted SSH session, so it can't see whether a login worked.
- **The server, `srv1`**, sees the login itself: which account, which address, failed or accepted. It doesn't see the scan of ports the firewall dropped, because those packets never reached it.

```show
title: The same attack, seen three ways
text: "Step through mallory's attack and the line each device writes."
simplifies: "One packet stands for each burst; the real attack sends dozens. The log lines are shortened from real ones measured in soc-triage."
stage:
  nodes:
    mallory: {at: [40, 130], icon: "☠", label: "203.0.113.66"}
    fw1: {at: [230, 130], kind: router, label: "firewall"}
    srv1: {at: [450, 130], kind: server, label: "web server"}
    ids: {at: [340, 250], kind: server, label: "IDS, on a copy"}
  links:
    - mallory-fw1
    - fw1-srv1
    - fw1-ids
tables:
  "what each device wrote":
    columns: [device, line]
    rows: []
simulate:
  - caption: "mallory probes port 23 on srv1. The firewall allows only SSH and the website, so it drops the packet and logs it."
    send: [{from: mallory, to: fw1, label: "SYN :23", color: "#c92a2a", drop: "not allowed"}]
    tables: {"what each device wrote": {set: [[fw1, "DROP-IN src_ip 203.0.113.66 dest_port 23"]]}}
  - caption: "mallory opens an SSH connection. The firewall lets it through and logs the new connection. Its copy reaches the IDS, which counts it."
    send:
      - {path: [mallory, fw1, srv1], label: "SYN :22", color: "#e8590c"}
      - {from: fw1, to: ids, label: "copy", at: 1.2}
    tables: {"what each device wrote": {set: [[fw1, "SSH-NEW src_ip 203.0.113.66 dest_port 22"]]}}
  - caption: "The guess is wrong. Only srv1 knows: it writes Failed password for deploy from 203.0.113.66."
    send: [{path: [mallory, fw1, srv1], label: "password", color: "#e8590c"}]
    tables: {"what each device wrote": {set: [[srv1, "Failed password for deploy from 203.0.113.66"]]}}
  - caption: "After the fifth new SSH connection within 60 seconds, the IDS rule fires and the IDS writes an alert."
    send: [{from: fw1, to: ids, label: "copy, 5th SYN"}]
    tables: {"what each device wrote": {set: [[ids, "alert PYITE SSH connection burst, src_ip 203.0.113.66"]]}}
  - caption: "The tenth guess is right. srv1 writes Accepted password. Three devices, three partial stories: only together do they say scan, guessing, and a break-in."
    send: [{path: [mallory, fw1, srv1], label: "right password", color: "#c92a2a"}]
    tables: {"what each device wrote": {set: [[srv1, "Accepted password for deploy from 203.0.113.66"]]}}
```

Each source answers a different question. The firewall answers "who knocked, and which doors". The IDS answers "what did the traffic that got in look like". The server answers "did they get in, and as whom". The rest of this lesson is about how a security information and event management (SIEM) system puts the three accounts side by side.

## Normalising: one name for one thing

Here are three real lines, from `soc-triage-collect`, about the same attacker. Each source writes the attacker's address differently:

```text
{"timestamp": "2026-12-17T21:39:32.321953-0600", ..., "oob.prefix": "SSH-NEW ", ..., "src_ip": "203.0.113.66", "dest_ip": "192.168.20.10"}
{"timestamp":"2026-12-18T03:39:11.366815+0000",...,"event_type":"alert","src_ip":"203.0.113.66","src_port":57798,...}
Dec 17 21:40:12 srv1 sshd-session[569]: Failed password for deploy from 203.0.113.66 port 41822 ssh2
```

The firewall's line comes from ulogd, a program that writes the packets a firewall rule logs as JavaScript Object Notation (JSON). The IDS's line comes from Suricata's `eve.json`. Both happen to call the address `src_ip`. The server's line is plain text, and the address is a word after `from`.

**Normalising** means turning each source's way of saying a thing into one shared name and one shared form. NIST SP 800-92, the guide to computer security log management, calls it converting "each log data field" to a particular representation, and notes that it makes analysis much easier when many formats are in use. After normalising, all three lines carry a field `src_ip` with the value `203.0.113.66`. Then one question, "show me everything about 203.0.113.66", works across all of them.

Without it, the analyst writes three questions in three dialects and joins the answers in their head. That is slow at 3 a.m., and it is how a line gets missed.

Normalising has a cost. It needs a parser per source, and SP 800-92 warns that it can be resource-intensive for complex entries such as IDS records. A parser also breaks when a vendor changes its format. This module needs only a handful of shared names: `src_ip`, the source (`job`), the device (`host`) and the time.

## Time: the join key that lies

Everything an analyst concludes depends on order. "The successful login came after the guesses" is evidence of a break-in. Reverse the order and it is a user who logged in and then mistyped. So the most important field on every line is its time, and it is the field that goes wrong most often.

The three sources in this module write time in three different ways (all three were measured in `soc-triage`):

| Source | As written | What it says | What it leaves out |
|---|---|---|---|
| fw1, ulogd JSON | `2026-12-17T21:39:32.321953-0600` | local time, with its offset from UTC | nothing: the offset makes it exact |
| ids, Suricata `eve.json` | `2026-12-18T03:39:11.366815+0000` | UTC itself (offset zero) | nothing |
| srv1, syslog line | `Dec 17 21:40:12` | local time, to the second | the year, and the zone |

Coordinated Universal Time (UTC) is the world's reference clock, the same everywhere. The first two forms follow RFC 3339: a date, a time and an offset such as `-0600`, "six hours behind UTC". `21:39:32-0600` and `03:39:32+0000` the next day are the same instant.

The third form is the old syslog stamp from RFC 3164: `Mmm dd hh:mm:ss`, "the local time", with a space before a one-digit day (`Dec  7`). It has no year and no zone. RFC 3164 itself says that adding them would break the format's original intent. To place that line in time, you need to know which zone `srv1`'s clock was set to (here, America/Chicago, six hours behind UTC in December), and guess the year. The newer syslog format, RFC 5424, fixes this with a full RFC 3339 stamp, but many servers still send the old one by default.

```mermaid
flowchart TD
  A["Dec 17 21:40:12 (srv1, no zone)"] --> B{"Which zone was srv1's clock in?"}
  B -->|"America/Chicago, UTC-6"| C["2026-12-18 03:40:12 UTC: right"]
  B -->|"assumed UTC"| D["2026-12-17 21:40:12 UTC: six hours early"]
```

Two more things go wrong with time:

- **Clocks drift.** Each device stamps lines from its own clock, and a clock that isn't corrected wanders. NIST SP 800-92 gives the example of timestamps saying event A came 45 seconds before event B when it really came two minutes after. The fix is the Network Time Protocol (NTP): every device sets its clock from a shared time source, which SP 800-92 recommends. (Lab containers share the host's clock, so they never drift; real servers do.)
- **Arrival is not the event.** A line can reach the SIEM seconds or hours after it was written: a queue held it while the network was down, or the shipper was restarted and read a backlog. If the SIEM stamps each line with the time it arrived (the **ingest time**) instead of the time written in it (the **event time**), a backlog of an hour lands as one burst "now", and its order against other sources is wrong.

In `soc-triage-time` you'll see both kinds of time side by side, and make the SIEM keep each line's event time, converted to UTC.

## Joining: same key, same window

With names and times normalised, the SIEM can **correlate**: find lines from different sources that belong together. SP 800-92 calls rule-based correlation, matching log entries from several sources by rules, the most common form.

A join needs two things:

- **A key**: a field both sides share, with the same meaning. Here, `src_ip`. Other common keys are a user name, a host name, a session identifier.
- **A window**: how close in time the two sides must be. Lines from the same address a week apart are probably not one story; a minute apart, probably are.

```show
title: A five-minute window sliding over two sources
text: "The correlation asks, at each moment: did the IDS alert on an address that also failed logins in the last 5 minutes?"
simplifies: "Two sources and three addresses; the window is drawn as one evaluation every few minutes, where Loki's ruler evaluates every 10 seconds."
stage:
  nodes:
    ids: {at: [40, 60], kind: server, label: "IDS alerts"}
    auth: {at: [40, 220], kind: server, label: "failed logins"}
    join: {at: [300, 140], icon: "⋈", label: "and on (src_ip)"}
    queue: {at: [540, 140], kind: server, label: "alert queue"}
  links:
    - ids-join
    - auth-join
    - join-queue
tables:
  "inside the last 5 minutes":
    columns: [src_ip, IDS alerts, failed logins, "alert?"]
    rows: []
simulate:
  - caption: "At 03:39 only mon1's monitoring check has failed logins. The IDS has said nothing about it. One side alone: no correlated alert."
    send: [{from: auth, to: join, label: "192.168.40.30 ×16"}]
    tables: {"inside the last 5 minutes": {set: [["192.168.40.30", "0", "16", "no"]]}}
  - caption: "At 03:40 mallory's guesses arrive in the auth log, and the IDS alerts on the same address. Both sides share the key 203.0.113.66 inside the window."
    send:
      - {from: auth, to: join, label: "203.0.113.66 ×9"}
      - {from: ids, to: join, label: "203.0.113.66 ×1", at: 0.4}
    tables: {"inside the last 5 minutes": {set: [["203.0.113.66", "1", "9", "yes"]]}}
  - caption: "The join keeps only the address found on both sides, and raises one alert for it."
    send: [{from: join, to: queue, label: "alert 203.0.113.66", color: "#c92a2a"}]
  - caption: "By 03:46 mallory's lines have slid out of the window. The join finds nothing for that address, and the alert resolves."
    tables: {"inside the last 5 minutes": {set: [["203.0.113.66", "0", "0", "no"]]}}
```

A correlated alert is worth more than either half. An IDS alert alone says "lots of SSH connections", which a backup job also makes. Failed logins alone are what `mon1`'s broken check makes all day. Both together, from one address, within minutes, is much more likely to be password guessing. The price is that the join only works if the key and the clock are right on both sides, which is why normalising comes first.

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

## Naming the attack: ATT&CK

**MITRE ATT&CK** is a public catalogue of what attackers do, organised as **tactics** (the goal: get credentials, discover services) and **techniques** (how: guess passwords, scan ports), each with an identifier. Two techniques cover this module's attack:

- **T1110, Brute Force**, and its sub-technique **T1110.001, Password Guessing**: trying passwords, often from a list of common ones, without knowing the right one. ATT&CK's own detection advice for it includes repeated failed SSH logins followed by a success from the same address, which is exactly what `soc-triage-timeline` shows.
- **T1046, Network Service Discovery**: listing the services a remote host offers, typically with a port scanner. ATT&CK suggests looking for many connections to many services within a time window; `fw1`'s drop log is where this module sees it.

Tagging a rule with a technique (`attack.t1110.001` in the Sigma rule above) does three things. It tells the analyst what the alert is about in shared words. It lets the team ask which techniques they have rules for, and which they have none for. And it links one technique to the next: once a guess works, the attacker holds a valid account (T1078, Valid Accounts), which is where the incident series starts on `srv1`.

## Going deeper

<details class="deeper"><summary>Going deeper: labels or parsing at query time</summary>

Loki stores lines in **streams**, one per distinct set of labels, and indexes only the labels. So there are two ways to make `src_ip` usable: extract it when the line arrives and make it a label (a new stream per address), or keep it in the line and extract it in each query (`| json`, `| regexp`). Grafana's label best practices warn against labels with unbounded values, because every new value makes a new stream: a large index and small chunks. Source addresses on an internet-facing site are unbounded.

In this module's lab, a handful of addresses ever appear, so `src_ip` becomes a label in `soc-triage-time`, which keeps every query short. On a busy site, you would keep the label set small (`job`, `host`) and parse the address at query time, or use Loki 3's structured metadata.

</details>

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

- [NIST SP 800-92, Guide to Computer Security Log Management](https://csrc.nist.gov/pubs/sp/800/92/final): inconsistent timestamps (the 45-seconds-versus-two-minutes example) and clock synchronization to a common time source; log normalization; rule-based correlation as the most common form (normalising, time, joining).
- [RFC 3164 §4.1.2](https://www.rfc-editor.org/rfc/rfc3164#section-4.1.2): the `Mmm dd hh:mm:ss` local-time stamp with a space-padded day and no year or zone; §5.1 on adding a year (time).
- [RFC 5424 §6.2.3](https://www.rfc-editor.org/rfc/rfc5424#section-6.2.3): the newer syslog timestamp, an RFC 3339 time with an offset (time).
- [RFC 3339 §5.6](https://www.rfc-editor.org/rfc/rfc3339#section-5.6): date and time with a numeric offset from UTC (time).
- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905): the Network Time Protocol, version 4 (time).
- [Suricata 7.0.7, EVE JSON output](https://docs.suricata.io/en/suricata-7.0.7/output/eve/eve-json-output.html): the `eve.json` alert record and its fields (three witnesses, normalising).
- [netfilter, ulogd](https://www.netfilter.org/projects/ulogd/): the userspace logging daemon for netfilter, with its JSON output (three witnesses).
- [Grafana Loki 2.9, LogQL log queries](https://grafana.com/docs/loki/v2.9.x/query/log_queries/) and [metric queries](https://grafana.com/docs/loki/v2.9.x/query/metric_queries/): stream selectors, line filters, `count_over_time`, `sum by`, comparison and the `and on` set operator (rules).
- [Grafana Loki 2.9, Alerting and recording rules](https://grafana.com/docs/loki/v2.9.x/alert/): the ruler, Prometheus-compatible rules with LogQL expressions, `alertmanager_url` (rules).
- [Grafana Loki 2.9, Label best practices](https://grafana.com/docs/loki/v2.9.x/get-started/labels/bp-labels/): bounded labels, streams, and filtering instead of high-cardinality labels (going deeper).
- [Prometheus Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, inhibition and silences (rules).
- [Sigma, Rules](https://sigmahq.io/docs/basics/rules.html): the fields of a rule (`logsource`, `detection`, `condition`, `level`, `tags`) and `sigma-cli` backends, Grafana Loki among them (Sigma).
- [Sigma, Correlation rules](https://sigmahq.io/docs/meta/correlations.html): `event_count`, `group-by`, `timespan`, `condition` (Sigma).
- [MITRE ATT&CK T1110.001, Password Guessing](https://attack.mitre.org/techniques/T1110/001/) and [T1110, Brute Force](https://attack.mitre.org/techniques/T1110/): the technique and its detection advice for sshd logs (ATT&CK).
- [MITRE ATT&CK T1078, Valid Accounts](https://attack.mitre.org/techniques/T1078/): using a real account's credentials (ATT&CK).
- [MITRE ATT&CK T1046, Network Service Discovery](https://attack.mitre.org/techniques/T1046/): scanning for remote services and detecting many probes in a time window (ATT&CK).
