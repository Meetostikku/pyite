# Working the alert queue

## Introduction

**The problem.** Rules raise alerts, but an alert is only a claim that something might be an attack. Someone has to decide, for each one, whether it is real and whether it matters, and write down why. The real one goes on to incident response. The rest must be closed in a way that keeps them from coming back at every evaluation, because a queue full of the same harmless alerts numbs the people who read it, and the real alert gets waved through with the others.

**Where it came from.** `soc-primer` introduced the four outcomes of a rule, true and false positives and negatives, the benign alert, and alert fatigue. This lab puts them to work on a real queue. Its tools are Alertmanager's silences, which hide alerts that match exact labels for a set time, and the case record, which holds each verdict and its reason. The incident response guide of the National Institute of Standards and Technology (NIST) describes the same split of work, tools filtering and people judging; Concepts quotes it.

**Where this lab fits.** This is the last of five labs in the `soc-triage` series of the Detect and respond module. It works the alerts that `soc-triage-rules` raises, finishes case SOC-1 from `soc-triage-timeline`, and escalates it. The `soc-incident` series, after the reading `soc-reading-incident-response`, picks up the same compromise.

## Before you start

- `soc-triage-rules` is solved: three rules in Loki's ruler, the part of Loki that runs rules on a schedule, and Alertmanager routing critical alerts to `soc-oncall`. This lab starts there.
- `soc-primer`, the parts on an alert's life and on the four outcomes: true and false positives, benign alerts, and alert fatigue.
- The case record SOC-1 from the timeline lab, which this lab finishes.

## Scenario

It's the start of your shift at the security operations center (SOC). The queue holds four alerts. Each needs a verdict backed by evidence. The real one goes to incident response with case SOC-1. The ones that need no action are closed in a way that keeps them from coming back every evaluation, without hiding anything else.

| Node | Role | Address |
|---|---|---|
| mallory | attacker | 203.0.113.66 |
| scan1 | research scanner, every 2 minutes | 203.0.113.50 |
| fw1 | firewall | 203.0.113.1, 192.168.20.1, 192.168.40.1 |
| srv1 | web server | 192.168.20.10 |
| ids | Suricata | 192.168.40.20 |
| mon1 | monitoring server, every 15 seconds | 192.168.40.30 |
| siem | Loki, Alertmanager, Grafana, the case records | 192.168.40.10 |

Run **Test your defense: scan and SSH guesses from mallory** (a port scan and Secure Shell (SSH) password guesses) from **Tests** once, so all four alerts are firing.

## Concepts for this lab

**Verdicts.** The security operations center gives each alert one of four verdicts, written exactly like this in the case record:

| Verdict | Means | What happens next |
|---|---|---|
| `true-positive` | the rule caught a real attack | escalate, with the evidence |
| `false-positive` | the rule fired, but what it claims didn't happen (no attack) | close; fix the rule or the thing that trips it |
| `benign` | the claim is true, but it is harmless and expected | close, with the reason |
| `duplicate` | another alert in the queue is about the same thing | close, pointing to the alert you keep |

**Evidence, not names.** An address called "monitoring" isn't proof. The evidence is in the lines behind each alert: which account, how often, from where, and whether anything worked.

NIST's incident response guide, Special Publication (SP) 800-61 Rev. 3, describes the same job in two notes on Adverse Event Analysis. The volume of potentially adverse events is generally quite high, so tools should filter it down to a subset suitable for human analysis; and anomalies "may have benign or malicious foundations" ([SP 800-61r3 §3.2, Table 3, DE.AE](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)).

The rules did the filtering. The verdict is the human half: the rule can't tell a broken health check from a guesser, because both write the same kind of line.

**Silences.** Alertmanager can't delete an alert: as long as the rule fires, the ruler sends it again. A **silence** tells Alertmanager to stop showing and notifying alerts that match a set of **matchers** (`label=value`), from a start to an end time, with an author and a comment. Silenced alerts still exist and still show in Alertmanager's application programming interface (API) with their state `suppressed`. When the silence ends, they come back.

Two things make a good silence:

- **Narrow matchers.** `alertname=SSHBruteForce src_ip=192.168.40.30` covers one alert. `alertname=SSHBruteForce` alone would also hide `mallory`. A matcher can be a regular expression (`=~`), which is easy to make too broad.
- **A comment and an end.** The comment says why, with the case or ticket number, so the next analyst can check it. The end time makes you look again.

## Part 1 — Four alerts, four verdicts

List the queue with `amtool`, Alertmanager's command line tool:

```bash on:siem
amtool --alertmanager.url=http://127.0.0.1:9093 alert query
```

| Column | Meaning |
|---|---|
| `Alertname` | the rule that fired |
| `Starts At` | when this alert started firing |
| `Summary` | the rule's `summary` annotation |
| `State` | `active`: firing and not silenced |

Add `-o extended` to see every label, including `src_ip`. You should see four alerts:

| Alert | `src_ip` | Severity |
|---|---|---|
| `SSHBruteForce` | 192.168.40.30 | warning |
| `FirewallPortScan` | 203.0.113.50 | warning |
| `SSHBruteForce` | 203.0.113.66 | warning |
| `IDSAlertAndSSHFailures` | 203.0.113.66 | critical |

Now the evidence. For each address, look at the lines behind its alert. Which accounts does each address fail on, and does any succeed?

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=15m --limit=500 '{job="auth"} |~ "Failed|Accepted"' | grep -oE '(Failed|Accepted) password for [a-z]+ from [0-9.]+' | sort | uniq -c
```

`|~ "Failed|Accepted"` keeps lines matching either word; `grep -oE` prints only the part that names the result, the account and the address; `sort | uniq -c` counts each distinct one. Measured, after two runs of the attack, a few minutes into the lab:

```text
      2 Accepted password for deploy from 203.0.113.66
     18 Failed password for deploy from 203.0.113.66
     11 Failed password for monitor from 192.168.40.30
```

And for `scan1`, which ports it touches and whether anything else from it reached `srv1`:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 --quiet query --since=15m --limit=500 '{job="firewall", src_ip="203.0.113.50"}' | grep -oE '"oob.prefix": "[A-Z-]+' | sort | uniq -c
logcli --addr=http://127.0.0.1:3100 --quiet query --since=15m '{job="auth", src_ip="203.0.113.50"}'
```

The first counts `scan1`'s drops and allowed Secure Shell (SSH) connections; the second is empty: it never tried a login.

`mon1`'s own log shows why its check fails: on `mon1`, `tail -n 3 /var/log/check-srv1.log`.

```show
title: Four alerts to four verdicts
text: "Step through the queue, one alert and its evidence at a time."
simplifies: "Counts are from one measured run, after two runs of the defense test; yours differ. scan1's port list is from its own script: fifteen ports, two of them let through."
scene: {type: table, from: "soc-triage-queue, amtool alert query and logcli counts on siem (measured run)"}
tables:
  "SOC-1 queue":
    columns: [who (src_ip), rule that fired, what the logs show, verdict]
    rows:
      - ["mon1 (192.168.40.30)", SSHBruteForce, "", ""]
      - ["scan1 (203.0.113.50)", FirewallPortScan, "", ""]
      - ["mallory (203.0.113.66)", SSHBruteForce, "", ""]
      - ["mallory, correlated", IDSAlertAndSSHFailures, "", ""]
simulate:
  - caption: "Four alerts, three warning and one critical. The rule's name says what it suspects; only the evidence says what happened."
  - caption: "mon1: 11 failed passwords, all for monitor, about every 18 seconds, never a success. mon1's check uses a password changed in November. The rule's claim, password guessing, is wrong: a false alarm (false-positive)."
    tables: {"SOC-1 queue": {set: [["mon1 (192.168.40.30)", SSHBruteForce, "11 failed, account monitor", "false alarm: false-positive"]]}}
    mark: {"SOC-1 queue": {"mon1 (192.168.40.30)": muted}}
  - caption: "scan1: a real scan of fifteen ports every two minutes, thirteen dropped, SSH and the web let through, and no login tried. True, but harmless: benign."
    tables: {"SOC-1 queue": {set: [["scan1 (203.0.113.50)", FirewallPortScan, "15 ports, 13 dropped, no login", "harmless: benign"]]}}
    mark: {"SOC-1 queue": {"scan1 (203.0.113.50)": muted}}
  - caption: "mallory: 18 failed passwords for deploy, and 2 Accepted password. A real attack that worked: a true positive, and the one that matters."
    tables: {"SOC-1 queue": {set: [["mallory (203.0.113.66)", SSHBruteForce, "18 failed, 2 accepted: deploy", "real attack: true-positive"]]}}
    mark: {"SOC-1 queue": {"mallory (203.0.113.66)": bad}}
  - caption: "The correlation's alert is the same attack, seen by the IDS and srv1 together. One verdict per attack: this one is the duplicate."
    tables: {"SOC-1 queue": {set: [["mallory, correlated", IDSAlertAndSSHFailures, "same address, same attack", "same attack: duplicate"]]}}
    mark: {"SOC-1 queue": {"mallory, correlated": info}}
```

**Task 1.** Add a section `## Queue` to `/root/cases/SOC-1.md` on `siem`, with one line per alert in exactly this form:

```text
## Queue

- SSHBruteForce 203.0.113.66: <verdict>
- IDSAlertAndSSHFailures 203.0.113.66: <verdict>
- SSHBruteForce 192.168.40.30: <verdict>
- FirewallPortScan 203.0.113.50: <verdict>
```

Each line is `- `, the alert's name, a space, its `src_ip`, a colon and one of `true-positive`, `false-positive`, `benign` or `duplicate`. For the two alerts about the same attack, either may be the one you keep (`true-positive`) as long as the other is its `duplicate`. Keep the rest of the record as it is.

**What happened.** You sorted four alerts by what the logs show, not by the rule's name: two rules about one address make one attack; one rule about two addresses makes two different stories. `mon1` and `mallory` tripped the same rule with the same kind of line, `Failed password`. What tells them apart is everything around it: the account, the rhythm, and the `Accepted` line at the end.

```quiz
question: "Why is mon1's alert a false positive and not benign, when its failed logins are real?"
choices:
  - text: "The rule claims password guessing, and nobody is guessing: the check has a stale password. The fix is to the check, not a note"
    correct: true
    why: "False positive means the alert's claim is wrong. The failures happened, but they aren't the attack the rule is for. scan1's scan is the claim the rule makes, and it's true: benign."
  - text: "Because mon1 is on the SOC LAN, and inside addresses can't be attackers"
    why: "An inside address can be an attacker, or a foothold for one. The verdict comes from the evidence, not the address."
  - text: "There's no difference; the two words mean the same"
    why: "They lead to different actions: a false positive asks for a fix to the rule or the source, a benign alert for a written reason."
```

## Part 2 — Silence what needs no action

`mon1`'s alert will fire every evaluation until its password is fixed, and `scan1` will survey every two minutes forever. Left alone, they are the noise that hides the next real alert.

**Task 2.** On `siem`, silence the two alerts that need no action, for 24 hours, each with a comment that gives the verdict, the reason and SOC-1. Use exact matchers on both `alertname` and `src_ip`, so `mallory`'s alerts stay visible:

```bash on:siem
amtool --alertmanager.url=http://127.0.0.1:9093 silence add --author=analyst1 --duration=24h \
  --comment="SOC-1 false positive: mon1's SSH check uses the monitor password changed in November; ticket to fix the check" \
  alertname=SSHBruteForce src_ip=192.168.40.30
amtool --alertmanager.url=http://127.0.0.1:9093 silence add --author=analyst1 --duration=24h \
  --comment="SOC-1 benign: 203.0.113.50 is a research scanner surveying the internet; srv1 shows it only SSH and HTTP" \
  alertname=FirewallPortScan src_ip=203.0.113.50
```

| Option | Meaning |
|---|---|
| `silence add` | create a silence; it prints the new silence's ID |
| `--author=analyst1` | who made it |
| `--duration=24h` | it ends 24 hours from now |
| `--comment=...` | why: required by this SOC, shown to everyone |
| `alertname=... src_ip=...` | the matchers: every one must match for an alert to be silenced |

List the silences and what they cover:

```bash on:siem
amtool --alertmanager.url=http://127.0.0.1:9093 silence query
amtool --alertmanager.url=http://127.0.0.1:9093 alert query
```

The first lists each silence with its ID, matchers, end, author and comment. The second now shows only `mallory`'s two alerts, while they still fire: they resolve about 5 minutes after the attack, so run **Test your defense: scan and SSH guesses from mallory** again if the list is empty. `alert query --silenced` shows the two you silenced. In [Alertmanager](web:siem:9093), the **Silences** tab lists them with their comments, and an alert's **Silence** button fills in its labels as matchers.

```show
title: Two narrow silences, one broad mistake
text: "Step through what each silence hides from the queue."
simplifies: "The queue's four alerts only; a real queue has more. The broad silence in the last step is only described, never added."
scene: {type: table, from: "soc-triage-queue, Task 2's amtool silence add and alert query on siem"}
tables:
  "the queue you see":
    columns: [who (src_ip), rule that fired, "shown?"]
    rows:
      - ["mon1 (192.168.40.30)", SSHBruteForce, "yes"]
      - ["scan1 (203.0.113.50)", FirewallPortScan, "yes"]
      - ["mallory (203.0.113.66)", SSHBruteForce, "yes"]
      - ["mallory, correlated", IDSAlertAndSSHFailures, "yes"]
simulate:
  - caption: "Silence alertname=SSHBruteForce src_ip=192.168.40.30. Every matcher must match, the rule and the address: only mon1's alert is hidden."
    tables: {"the queue you see": {set: [["mon1 (192.168.40.30)", SSHBruteForce, "no: silenced 24 h"]]}}
    mark: {"the queue you see": {"mon1 (192.168.40.30)": muted}}
  - caption: "Silence alertname=FirewallPortScan src_ip=203.0.113.50: scan1's alert is hidden. mallory's two remain, and amtool alert query shows only them."
    tables: {"the queue you see": {set: [["scan1 (203.0.113.50)", FirewallPortScan, "no: silenced 24 h"]]}}
    mark: {"the queue you see": {"scan1 (203.0.113.50)": muted, "mallory (203.0.113.66)": ok, "mallory, correlated": ok}}
  - caption: "The mistake: a silence with only alertname=SSHBruteForce would also hide mallory's alert, the one real attack. That's a missed attack (a false negative) made by hand."
    tables: {"the queue you see": {set: [["mallory (203.0.113.66)", SSHBruteForce, "no: hidden by mistake"]]}}
    mark: {"the queue you see": {"mallory (203.0.113.66)": bad}}
```

**What happened.** Alertmanager compared every alert's labels with each active silence. An alert matching all of a silence's matchers was marked `suppressed` and left out of notifications and of `alert query`. The ruler still sends `mon1`'s and `scan1`'s alerts every 10 seconds; Alertmanager still has them; you just don't see them for 24 hours.

Then the silences end, and if nobody fixed the check, `mon1`'s alert is back, which is the point.

```quiz
question: "A teammate silences mon1's alert with src_ip=~\"192.168.40.*\" to cover all monitoring. What does that hide?"
choices:
  - text: "Every alert from any address in 192.168.40.x that starts with that text, including the SIEM, the IDS and any future attacker on the SOC LAN"
    correct: true
    why: "A regular expression matcher covers whatever matches, now and later. An attacker who gets a foothold on the SOC LAN is silenced before they start."
  - text: "Only mon1, because the silence was created from mon1's alert"
    why: "A silence knows nothing of where it came from; it applies its matchers to every alert."
  - text: "Nothing: Alertmanager rejects regular expressions in silences"
    why: "Silences accept =~ and !~ matchers; that's why they need care."
```

## Part 3 — Escalate

The true positive is not finished by a verdict. `deploy`'s password is known to an attacker who has logged in to `srv1`, so this is now an incident, and it belongs to incident response.

```show
title: The escalation, and the alert that started it
text: "mallory's attack again, on the link between fw1 and srv1: the guesses that led to SOC-1. Run the defense test with mallory's scan and SSH guesses."
live:
  link: srv1:eth1
  filter: SSH
  match: SYN
  label: SSH
  color: "#c92a2a"
simulate:
  - caption: "mallory's guesses: one new SSH connection after another to srv1, each with a wrong password for deploy."
    send:
      - {path: [mallory, fw1, srv1], label: SSH guess, color: "#c92a2a"}
      - {path: [mallory, fw1, srv1], label: SSH guess, color: "#c92a2a", at: 1.2}
      - {path: [mallory, fw1, srv1], label: SSH guess, color: "#c92a2a", at: 2.4}
  - caption: "The IDS hears the copies. The fifth new connection within 60 seconds trips sid:1000101, the alert that opened SOC-1."
    send: [{from: fw1, to: ids, label: copy, color: "#868e96"}]
    ports: {ids:eth1: {text: alert 1000101, tone: bad}}
  - caption: "Then one guess works, and srv1 logs Accepted password for deploy."
    send: [{path: [mallory, fw1, srv1], label: right password, color: "#c92a2a"}]
    ports: {srv1:eth1: {text: deploy logged in, tone: bad}}
  - caption: "An attacker who knows deploy's password and has logged in to srv1 is no longer an alert to triage: it is an incident, and the case goes to incident response."
```

**Task 3.** Add a section `## Disposition` to `/root/cases/SOC-1.md` with three lines:

```text
## Disposition

status: escalated
escalated_to: incident response
reason: <one sentence of evidence>
```

- `status:` exactly `escalated`.
- `escalated_to:` the team that takes the case over.
- `reason:` one sentence that says what the evidence shows, at least 20 characters, such as which account, from where, and the line that proves it.

**What happened.** The case record now holds what incident response needs to start without asking you anything: who (`attacker`), since when (`first_seen`), what happened in order (the timeline), what else was in the queue and why it was set aside (the verdicts), and why it's an incident (the reason).

That is the hand-over from Detect to Respond in the terms of the National Institute of Standards and Technology (NIST) Cybersecurity Framework. The `soc-incident` series picks it up from here.

```quiz
question: "You escalate SOC-1. What should you do with mallory's two alerts in Alertmanager?"
choices:
  - text: "Leave them firing; they resolve on their own when the failures leave the 5-minute window, and a new attack from the address would fire again"
    correct: true
    why: "Silencing a true positive would hide the attacker's next attempt. The case record, not the queue, carries the decision now."
  - text: "Silence them for 24 hours, since the case is escalated"
    why: "That would hide new activity from the attacker's address, the thing incident response most needs to know about."
  - text: "Delete them"
    why: "Alertmanager can't delete an alert that the ruler keeps sending; and you'd want to see it anyway."
```

## Summary

- Every alert gets one of four verdicts, and the evidence behind the alert decides it, not the rule's name or the address's name.
- You sorted four alerts: one true positive with its duplicate, one false positive from a broken check, and one benign survey.
- A false positive means that what the rule claims didn't happen. A benign alert's claim is true but harmless.
- A silence hides matching alerts for a time, and the rule keeps firing behind it.
- You silenced two alerts with exact matchers, a comment and an end time, and the attacker's alerts stayed visible.
- A broad matcher can hide a real attack, so review the active silences at every shift change.
- You escalated the case with a record that says who, since when, what happened in order, and why it is an incident.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Verdict | The analyst's decision on one alert: true positive, false positive, benign or duplicate | Concepts for this lab |
| Duplicate | An alert about the same thing as another one in the queue | Concepts for this lab |
| Silence | An order to stop showing and notifying matching alerts until an end time | Concepts for this lab |
| Matcher | A label and the value it must have for a silence to apply | Concepts for this lab |
| Suppressed | The state of an alert that a silence hides | Concepts for this lab |
| Disposition | The record's closing section: status, who takes over, and why | Part 3 |
| Escalate | Hand a true positive to incident response with its evidence | Part 3 |

## Verify

```console
labctl check soc-triage-queue
```

The silence check runs **Test your defense: scan and SSH guesses from mallory** first, so `mallory`'s alert is firing when it looks.

## Security lens

- **What an attacker could do:** someone with access to Alertmanager can silence alerts, by API, with no password in this lab. A broad silence created just before an attack is a classic way to blind a SOC. Restrict who can reach port 9093.
- **How you'd notice:** review active silences at every shift change: `amtool silence query` lists them with author, comment and end. A silence with a regular expression, no comment or a long duration deserves a question.
- **Alert fatigue:** each false positive closed with a silence and a ticket is noise removed; each one left firing teaches the team to skim the queue. The fix for `mon1` is to change its password in the check, not a silence renewed every day.
- **Duplicates:** two rules on one attack are cheap; two analysts working the same attack without knowing it isn't. Writing the duplicate's verdict in the case record makes the link visible.

## Further consideration

1. Alertmanager's `inhibit_rules` can hide one alert while another fires. How would you use one to hide `SSHBruteForce` whenever `IDSAlertAndSSHFailures` fires for the same `src_ip`, and what would you lose?
2. Your silence of `scan1` ends in 24 hours. Would you rather make it longer, or change `FirewallPortScan`? What are the risks of each?

## Reference

- [Prometheus Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): silences as matchers over a time, set in the web interface or API; inhibition (Concepts, Part 2, Further consideration).
- [Prometheus, Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): matchers with `=`, `!=`, `=~`, `!~`, and `inhibit_rules` (Concepts, Part 2).
- [amtool README](https://github.com/prometheus/alertmanager/blob/v0.27.0/README.md#amtool): `alert query`, `silence add` with `--author`, `--duration`, `--comment`, and `silence query` (Parts 1 and 2).
- [Alertmanager API v2](https://github.com/prometheus/alertmanager/blob/v0.27.0/api/v2/openapi.yaml): an alert's `status.state` and `silencedBy`, a silence's `matchers` with `isEqual` and `isRegex` (Concepts, Part 2).
- [Grafana Loki 2.9, Log queries](https://grafana.com/docs/loki/v2.9.x/query/log_queries/): `|~` line filters (Part 1).
- [NIST SP 800-61 Rev. 3](https://csrc.nist.gov/pubs/sp/800/61/r3/final): Detect handing over to Respond (Part 3).
- [NIST SP 800-61 Rev. 3, PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf), §3.2, Table 3, DE.AE: R1, filtering a high volume of events down to what people can analyze, and N2, anomalies with benign or malicious foundations (Concepts).
- [Rapid7, What is alert fatigue?](https://www.rapid7.com/fundamentals/alert-fatigue-cybersecurity/): false positives and noise leading to missed threats (Security lens).
- [MITRE ATT&CK T1562, Impair Defenses](https://attack.mitre.org/techniques/T1562/): attackers disabling or modifying security tools and their alerts (Security lens).
