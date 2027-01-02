# Lessons learned: the report, and a detection for the gap

## Introduction

**The problem.** When an incident is over, the people who handled it know what happened, and nobody else does. The part of incident response that makes the next incident smaller is written afterwards: a report that someone who wasn't there can follow, and at least one change that closes a gap the incident showed. A lesson that only says "be more careful" changes nothing; one that adds a detection, with a test that proves it fires, does.

**Where it came from.** `soc-reading-incident-response` tells how response teams began, and why the current National Institute of Standards and Technology (NIST) guide treats learning as something every phase feeds, not a meeting at the end. The way this lab writes the report, blaming no person, comes from a field outside security: Concepts quotes the postmortem chapter of Google's book on site reliability engineering, which explains why a blameless report is the one that brings problems to light.

**Where this lab fits.** This is the last of five labs in the `soc-incident` series of the Detect and respond module. It starts from the clean `srv1` of `soc-incident-eradicate-recover`, writes the story of IR-1 from `soc-incident-scope` onward, and turns its plainest gap into a rule for Loki's ruler, the same kind of rule `soc-triage-rules` wrote. The module goes on with `soc-reading-backup-recovery`.

## Before you start

- `soc-incident-eradicate-recover`: srv1 is clean, the way in is closed and the web site is back.
- `soc-reading-incident-response`, sections "Communicate, report, learn" and "From four phases to the CSF Functions" (Cybersecurity Framework).
- Helpful, not required: the alert triage labs, where Loki's ruler and Alertmanager are introduced. This
  lab explains again what it uses.

## Scenario

IR-1 is over on `srv1`. What is left is the part that makes the next incident smaller: a post-incident
report that someone who wasn't there can follow, and at least one change that closes a gap the incident
showed. One gap is plain: when the intruder installed a timer, no alert fired. You will write the report
on `siem`, then turn that gap into a Loki alert rule and prove it fires.

| Node | Role in this lab | Addresses |
|---|---|---|
| `siem` | the analyst's workstation: the record `/root/cases/IR-1.md`, the evidence, Loki and Alertmanager | `eth1` `192.168.40.10/24` |
| `srv1` | the timeline's source (its journal); the new rule watches its log | `eth1` `192.168.20.10/24` |

## Concepts for this lab

### What a post-incident report is for

The report is for people who weren't in the response: leadership, the asset owner, the next on-call
analyst, an auditor. It answers what happened, why, what helped, what didn't, and what changes now.
NIST puts lessons in its CSF 2.0 under the Identify Function's Improvement category (ID.IM): improvements are found from
incidents and their handling (ID.IM-03), and the response plans are updated (ID.IM-04).

| Section | Holds | Comes from |
|---|---|---|
| Timeline | each step with its time in Coordinated Universal Time (UTC) and the source that shows it | srv1's journal, the record, the custody log |
| Root cause | what made it possible, not what the intruder did | the evidence and the fixes in `soc-incident-eradicate-recover` |
| What worked | detections and steps that did their job | the alerts, the containment |
| What didn't | gaps: what was missed or slow | the timeline's empty spots |
| Actions | each change, with an owner and a due date | the gaps |

In Google's book on site reliability engineering, John Lunney and Sue Lueder describe a postmortem as a
written record of an incident, its impact, the actions taken, its root causes and the follow-up actions
to prevent a recurrence.

They make the report **blameless**: it looks for the contributing causes without indicting any person or
team, because where people are shamed for mistakes, "people will not bring issues to light for fear of
punishment". In their words, you can't fix people, but you can fix systems and processes ([Google SRE
book, ch. 15](https://sre.google/sre-book/postmortem-culture/)). This report follows the same rule: its
root cause names three gaps in srv1's setup and no person.

### A timeline from sources, not from memory

Every timeline entry carries a time and the place that time comes from. Memory says "about four o'clock";
the journal says `2026-12-18T05:01:36+00:00`. Times in UTC from one clock make the entries comparable, and
the source lets a reader check each line.

### Turning a gap into a detection

A lesson that only says "be more careful" changes nothing. A useful one changes a control or adds a
detection, and comes with a test that proves it works. **Loki's ruler** evaluates LogQL queries on a
schedule, like Prometheus alert rules, and sends alerts to Alertmanager when a query's result is above
a threshold. A rule file is YAML (YAML Ain't Markup Language):

| Field | Meaning |
|---|---|
| `groups[].name`, `interval` | a named group of rules and how often they are evaluated |
| `alert` | the alert's name in Alertmanager |
| `expr` | a LogQL metric query; the alert fires for each result above the threshold |
| `labels` | added to the alert, for routing (`severity`) |
| `annotations.summary` | a human sentence; `{{ $labels.host }}` is filled in per alert |

NIST's incident response guide, Special Publication (SP) 800-61 Rev. 3, names this kind of lesson directly. Improvements from incident response can go to the
response program itself, its plans and procedures, or to the rest of security, and one of its examples is
identifying attacker techniques "not currently being blocked by safeguards or flagged by detection
technologies"
([SP 800-61r3 §3.1, Table 2, ID.IM-03](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)).
The new timer went unflagged in this incident. The rule in Part 2 is that improvement, written down so it
can be tested.

### Testing a detection by replaying the behavior

The test of a rule is to do what the attacker did, safely, and see the alert. Here that is starting a
harmless timer: `systemd-run --on-active=1h /bin/true` creates a transient timer that would run `/bin/true`
in an hour. `systemd` logs `Started <name>.timer` exactly as it did for the intruder's timer.

## Part 1 — The report

### See it

```show
title: Building IR-1's timeline from three sources
text: "Step through the entries in the order they happened. Each row is a source, each column a moment."
simplifies: "Five entries from this lab's run (2026-12-18, UTC); a real timeline has many more, including every containment step."
scene:
  type: lanes
  from: "soc-incident-lessons, Task 1 (srv1 journal, IR-1.md, custody.tsv)"
  lanes: [{journal: "srv1's log"}, {record: case record}, {custody: custody log}]
  slots: [{t1: "05:01:14"}, {t2: "05:01:36"}, {t3: "05:01:39"}, {t4: "05:01:40"}, {t5: "05:07:12"}]
simulate:
  - caption: "05:01:14, srv1's log (its journal): the first Failed password for deploy from 203.0.113.66. The attack starts."
    pins: {now: t1}
    mark: {journal.t1: {text: first failed password, tone: warn}}
  - caption: "05:01:36, from the case record, IR-1.md: the first successful login as deploy, the record's key time."
    pins: {now: t2}
    mark: {record.t2: {text: first login as deploy, tone: bad}}
  - caption: "05:01:39, srv1's journal: deploy's sudo runs install, which drops /usr/local/sbin/dbus-helper."
    pins: {now: t3}
    mark: {journal.t3: {text: sudo install, tone: bad}}
  - caption: "05:01:40, srv1's journal: systemd starts dbus-helper.timer, the persistence."
    pins: {now: t4}
    mark: {journal.t4: {text: timer started, tone: bad}}
  - caption: "05:07:12, the custody log, custody.tsv: evidence collection starts. The gap after 05:01:40 is the time the timer ran with no alert of its own: that is the lesson."
    pins: {now: t5}
    mark: {custody.t5: {text: evidence collection, tone: info}}
```

### Do it

**Task 1.** Write `/root/cases/IR-1-report.md` on `siem` with the sections Timeline, Root cause, What
worked, What didn't and Actions. The timeline has at least five entries `- <time>Z what (source)` in time
order, including the record's first login; each action has `owner:` and `due:`.

Collect the times. From `siem`, read them from srv1's journal over Secure Shell (SSH):

(`-n` stops `ssh` from reading the rest of the block as its input.)

```bash on:siem
ssh -n srv1 'sudo journalctl -u ssh -o short-iso -g "Failed password for deploy" | head -1'
ssh -n srv1 'sudo journalctl -o short-iso -g "COMMAND=/usr/bin/install|Started dbus-helper.timer"'
grep 'First login' /root/cases/IR-1.md
cut -f1,2 /srv/evidence/IR-1/custody.tsv | sed -n 2p
```

`-g` takes a regular expression, so `A|B` finds both kinds of line. The second command also lists your
own `analyst` sudo lines from earlier labs, since each `journalctl -g` you ran contains the pattern: use
the `deploy` and `systemd[1]` lines. The journal prints
`2026-12-18T05:01:14+00:00`; in the report write it as `2026-12-18T05:01:14Z` (the same instant, `Z`
meaning UTC). Then write the report with your own times:

```bash on:siem
cat > /root/cases/IR-1-report.md <<'MD'
# IR-1 post-incident report: srv1 compromised through the deploy account

## Timeline
- 2026-12-18T05:01:14Z first failed SSH password for deploy from 203.0.113.66 (srv1 journal)
- 2026-12-18T05:01:36Z first successful password login as deploy from 203.0.113.66 (srv1 journal)
- 2026-12-18T05:01:39Z deploy ran sudo install of /usr/local/sbin/dbus-helper (srv1 journal)
- 2026-12-18T05:01:40Z dbus-helper.timer started: the implant calls 203.0.113.99 every 20 s (srv1 journal)
- 2026-12-18T05:07:12Z evidence collection started (custody.tsv)

## Root cause
deploy had a guessable password, sshd accepted passwords from the Internet, and deploy could run any
command with sudo without a password.

## What worked
SSHBruteForce and IDSAlert fired; the C2 block at fw1 stopped the beacons at once; evidence was collected
before anything was removed.

## What didn't
No alert fired for the successful login after the failures, or for the new systemd timer; fw1 had no
egress filtering, so srv1 could reach any address on the Internet.

## Actions
- Alert on a new systemd timer on any server. owner: SOC (analyst) due: 2027-01-08
- Egress filtering on fw1: srv1 may reach only the update mirror. owner: network team due: 2027-01-15
- Key-only login for the pipeline account, sudo limited to the deploy script. owner: platform team due: 2027-01-15
MD
```

`<<'MD'` … `MD` is a here-document: the lines between become the file, with nothing expanded because the
marker is quoted.

### What happened

The timeline shows the whole intrusion in under half a minute (26 seconds in this run), from the first
guess to a running implant, and then
a gap of several minutes before anyone acted on srv1. The gap is where the lessons are: two alerts fired,
but neither said "an outsider is now in". Each "What didn't" line leads to an action, and each action
can be checked when it is due. "SOC" in the owner field is the Security Operations Center, the team.

```quiz
question: "Why does each timeline entry name its source, like (srv1 journal)?"
choices:
  - text: "So a reader can check the time and fact, and tell evidence from someone's recollection"
    correct: true
    why: "A source makes the entry verifiable. It also shows which clock the time comes from."
  - text: "Because the lab's check requires it"
    why: "It checks the times and their order. The source is for the people who read the report."
  - text: "To show who to blame"
    why: "A post-incident report is about what failed in the system, not who; blame makes people hide mistakes."
```

## Part 2 — The detection for the gap

### See it

```show
title: srv1's log lines on their way to siem
text: "Press Live. srv1's rsyslog sends every line to siem on TCP port 514, the stream the new rule reads. Each line here is one log message, timers included."
live:
  link: srv1:eth1
  filter: tcp port 514
  label: syslog to siem
  color: "#1c7ed6"
```

```show
title: A rule for the gap, and the replay that fires it
text: "Step through Task 2 on siem: the query, the rule loaded, the replay and the alert."
simplifies: "Output from this lab's run; the timer line's description and the jq filters are cut to …. The rule file itself is in Task 2 below; Loki rereads it every 10 seconds."
scene: {type: terminal, host: "root@siem", prompt: "#", from: "soc-incident-lessons, Task 2 on siem (Loki, Alertmanager)"}
simulate:
  - caption: "First the query by hand. Loki already holds the intruder's timer: one line, written by systemd[1] itself."
    run:
      cmd: "logcli query --quiet --since=1h '{job=\"syslog\"} |~ `systemd\\[1\\]: Started .+\\.timer`'"
      out: "2026-12-18T05:01:40Z {} 2026-12-18T05:01:40+00:00 srv1 systemd[1]: Started dbus-helper.timer - …"
      hl: {"Started dbus-helper.timer": warn}
  - caption: "With ir-1.yaml in place, Loki's ruler lists the new group beside the soc group."
    run:
      cmd: "curl -s 127.0.0.1:3100/prometheus/api/v1/rules | jq -r '…'"
      out: |
        ir-1-lessons: NewSystemdTimer
        soc: SSHBruteForce, IDSAlert
      hl: {"ir-1-lessons: NewSystemdTimer": ok}
  - caption: "The replay: a harmless transient timer that would run /bin/true in an hour. systemd logs Started ir1-test.timer, as it did for the intruder's timer."
    run:
      cmd: "ssh srv1 'sudo systemd-run --on-active=1h --unit=ir1-test /bin/true'"
      out: |
        Running timer as unit: ir1-test.timer
        Will run service as unit: ir1-test.service
      hl: {"ir1-test.timer": info}
  - caption: "Twenty seconds later Alertmanager holds NewSystemdTimer for srv1, active. The gap from the timeline is now a detection, and the replay proves it."
    run:
      cmd: "sleep 20; curl -s 127.0.0.1:9093/api/v2/alerts | jq -c '…'"
      out: '["srv1","active"]'
      hl: {'["srv1","active"]': ok}
```

### Do it

**Task 2.** Add a Loki alert rule `NewSystemdTimer` that fires, per host, when srv1's syslog shows a
timer starting. Then replay a timer on srv1 and see the alert in Alertmanager.

First try the query by hand. Loki already holds the intruder's timer:

```bash on:siem
logcli query --quiet --since=1h '{job="syslog"} |~ `systemd\[1\]: Started .+\.timer`'
```

```text
2026-12-18T05:01:40Z {} 2026-12-18T05:01:40+00:00 srv1 systemd[1]: Started dbus-helper.timer - D-Bus session helper timer.
```

| Part | Meaning |
|---|---|
| `` `…` `` | a raw string in LogQL: backslashes are passed to the regular expression as they are |
| `systemd\[1\]: Started` | written by process 1, systemd itself, not by another program pretending |
| `.+\.timer` | any unit name ending in `.timer` |

The rules live in `/etc/loki/rules/fake/` (`fake` is the tenant name Loki uses when multi-tenancy is
off). Add a file next to `soc.yaml`:

```bash on:siem
cat > /etc/loki/rules/fake/ir-1.yaml <<'YML'
groups:
  - name: ir-1-lessons
    interval: 15s
    rules:
      - alert: NewSystemdTimer
        expr: 'sum by (host) (count_over_time({job="syslog"} |~ `systemd\[1\]: Started .+\.timer` [1m])) > 0'
        labels: {severity: medium}
        annotations: {summary: "a new systemd timer started on {{ $labels.host }}"}
YML
```

The expression counts matching lines in the last minute per host and fires while the count is above zero.
Loki rereads its rule files every 10 seconds in this lab. Check it loaded, then replay:

```bash on:siem
curl -s 127.0.0.1:3100/prometheus/api/v1/rules | jq -r '.data.groups[] | .name + ": " + ([.rules[].name] | join(", "))'
ssh -n srv1 'sudo systemd-run --on-active=1h --unit=ir1-test /bin/true'
sleep 20; curl -s 127.0.0.1:9093/api/v2/alerts | jq -c '.[] | select(.labels.alertname=="NewSystemdTimer") | [.labels.host, .status.state]'
```

```text
ir-1-lessons: NewSystemdTimer
soc: SSHBruteForce, IDSAlert
Running timer as unit: ir1-test.timer
Will run service as unit: ir1-test.service
["srv1","active"]
```

The alert is also on [Alertmanager's page](web:siem:9093). In this lab it was active 9 seconds after the
replay.

### What happened

The gap from the timeline is now a detection, and the replay proves it. The rule has a cost too: every
legitimate timer started anywhere (a package upgrade, an administrator's job) raises it. That is a
decision for the team: tune it (ignore known timer names), or accept a medium-severity alert that an
analyst closes in seconds. Either way, it goes in the playbook, so the next incident is caught at the
timer, minutes earlier than this one.

```quiz
question: "The new rule fires for every timer started on any server, including package upgrades. What is the best next step?"
choices:
  - text: "Measure how often it fires for normal work, then exclude known timers or accept it at a low severity"
    correct: true
    why: "A rule that is tuned on real data keeps its value; a rule that floods the queue gets ignored."
  - text: "Delete it, since false positives are worse than no alert"
    why: "Without it the next intruder's timer goes unseen again, which is the gap IR-1 found."
  - text: "Make it severity 1 so analysts react faster"
    why: "Severity follows the playbook's impact rows; a new timer alone is not an active compromise."
```

## Summary

- A post-incident report is written for people who weren't there. It says what happened, why, what
  helped, what didn't, and what changes now.
- Every timeline entry carries a time in UTC and names its source, so a reader can check it.
- The report is blameless: its root cause names three gaps in the server's setup and no person.
- You wrote a report whose actions each have an owner and a due date.
- A useful lesson changes a control or adds a detection, and comes with a test that proves it works.
- You turned one gap, a new timer that raised no alert, into a Loki alert rule.
- You proved the rule by replaying the intruder's behavior with a harmless timer and seeing the alert.
- Every detection has a cost. This one also fires for legitimate timers, so the team must tune it or
  accept closing those alerts.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Post-incident report | The written record of an incident: timeline, root cause, what worked, what didn't, actions | Concepts for this lab |
| Blameless | Looking for contributing causes without indicting a person or team | Concepts for this lab |
| Action | A change with an owner and a due date | Concepts for this lab |
| Detection gap | Something the intruder did that raised no alert | Concepts for this lab |
| Ruler | The part of Loki that evaluates queries on a schedule and sends alerts | Concepts for this lab |
| Alert rule | A named query with a threshold, labels and a sentence for people | Concepts for this lab |
| Replay | Doing safely what the attacker did, to see the alert fire | Concepts for this lab |
| Transient timer | A temporary systemd timer made by one command | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check soc-incident-lessons
```

## Security lens

- An intruder who knows the rule can avoid it: a cron job, a `systemd` service with `Restart=always`, or
  a timer started before logs reach `siem`. One rule closes one gap; the actions list is never done.
- The report names accounts, addresses and the root cause. Share it with the people who need it, and keep
  it out of public tickets: it is a guide to what was weak.
- The replay (`ir1-test.timer`) is a harmless change on a production server. Remove it afterwards with
  `systemctl stop ir1-test.timer`, and say in the change log that it was a test.

## Further consideration

1. Which other gap from the timeline would you turn into a detection: the successful login after many
   failures? How would you write it in LogQL, and how would you test it without guessing passwords?
2. Who should read the report, and which sections would each of them need: leadership, the asset owner,
   the build pipeline's team?

## Reference

- [NIST CSWP 29, CSF 2.0](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): ID.IM-03 and ID.IM-04 (Concepts)
- [NIST SP 800-61 Rev. 3](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf): continuous improvement in the CSF-based model (§2.1); ID.IM-03's notes on improvements to the program or to other risk management, such as techniques not blocked or flagged (§3.1, Table 2) (Concepts)
- John Lunney and Sue Lueder, ["Postmortem Culture: Learning from Failure"](https://sre.google/sre-book/postmortem-culture/), ch. 15 of *Site Reliability Engineering*, Google: what a postmortem records, blameless postmortems and why, fixing systems and processes rather than people (Concepts)
- [journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html): `-o short-iso`, `-g` (Part 1)
- [Grafana Loki, alerting and recording rules](https://grafana.com/docs/loki/v2.9.x/alert/): the ruler, rule files, the `fake` tenant (Concepts, Part 2)
- [Grafana Loki, LogQL](https://grafana.com/docs/loki/v2.9.x/query/): line filters, raw strings, `count_over_time` (Part 2)
- [Alertmanager API v2](https://github.com/prometheus/alertmanager/blob/v0.27.0/api/v2/openapi.yaml): `/api/v2/alerts` (Part 2)
- [systemd-run(1)](https://manpages.debian.org/trixie/systemd/systemd-run.1.en.html): `--on-active`, `--unit`, transient timers (Concepts, Part 2)
- [MITRE ATT&CK T1053.006 Systemd Timers, detection](https://attack.mitre.org/techniques/T1053/006/):
  watching for new timers (Concepts)
