# Drift: a scheduled rescan catches what changed

## Introduction

**What this lab is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about, and the labs since `baseline-scan-first-scan` brought `srv1` to its baseline. This lab is about keeping it there, by scanning on a schedule and comparing each scan with the last one.

**The problem: a baseline is kept, not reached.** A scan you ran once proves where `srv1` was that day. A scan that runs on a schedule, and is compared with the last one, turns the baseline into something you can show you still meet.

The National Institute of Standards and Technology's (NIST's) Special Publication (SP) 800-53 asks for all three steps. Control CM-2 asks for a baseline configuration. CM-3 asks that changes to it be controlled. CA-7, continuous monitoring, asks that you keep checking.

The controls' guidance explains why "once" is never enough. CM-2 calls a baseline a documented, formally reviewed and agreed-upon specification, and says maintaining it means creating new baselines as the system changes. CM-3's change control covers unscheduled or unauthorized changes as well as planned ones. And CA-7 says "continuous" means monitoring often enough to support risk-based decisions, with different controls monitored at different frequencies ([NIST SP 800-53 Rev. 5, CM-2, CM-3 and CA-7](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)). The timer in this lab picks one such frequency: daily.

**Where the schedule comes from.** The daily scan in this lab runs as a systemd timer. systemd itself dates from 2010, when Lennart Poettering and Kay Sievers, then engineers at Red Hat, started a project to replace Linux's conventional System V init. Poettering's blog post "Rethinking PID 1" (the process identifier, PID, of the first program the kernel starts), in April 2010, introduced the first experimental version ([Wikipedia, systemd](https://en.wikipedia.org/wiki/Systemd), "History").

**Where this lab fits.** This is the last of the six labs in the scan series of the module "Hardening to a baseline in practice". It scans with the tailored profile from `baseline-scan-deviations`. After it, `baseline-network-devices` holds two routers to a baseline without a scanner, and `baseline-troubleshooting` has tickets where the scan and the server disagree.

## Before you start

- `baseline-scan-deviations`: the tailoring file `/srv/scans/srv1-tailoring.xml` and its profile `xccdf_lab.pyite_profile_stig_srv1`, which this lab's scan uses.
- `baseline-scan-fix-by-hand`: why the first `sshd` drop-in to set an option wins, and the `rule-result` helper.
- Editing a file and starting a service on a Linux command line.
- systemd units and timers help but aren't required: `systemd-units-timers` teaches them in depth.

## Scenario

`srv1` is hardened, its deviations are on record, and the tailored scan is clean except for what's still on the fix list. That was true on the day you scanned. But servers change every day: packages update, people fix urgent problems in a hurry, and a vendor file comes back.

The difference between the baseline you set and the system you have is called **drift**. In this lab you make the scan run by itself every day. Then a colleague's well-meant quick fix undoes one of your changes, and you find out exactly what changed by comparing two scans.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | the server to harden; the scanner runs here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (AlmaLinux 10, systemd) | the administrators' workstation | `eth1` `192.168.1.20/24` |

> **What's real here, and what is staged.** The schedule is real: `srv1` runs systemd as its first process, as a server does, so the timer and service you write behave exactly as on a server. The scans and the comparison are real too.
>
> Three things are staged.
>
> - **Dan and his fix**: the lab wrote his script, `/usr/local/sbin/backup-quick-fix`, into `srv1` when it started, and you play him by running it.
> - **The waiting**: instead of waiting until midnight for the timer, you start the scan service by hand each time; it runs the same command the timer would.
> - **The baseline**: the scan uses the tailored profile from the last lab, which leaves out four rules a container can't meet (`baseline-scan-deviations`), so this lab watches only rules `srv1` can actually keep.

## Concepts for this lab

### A baseline is kept, not reached

NIST's checklist guide makes the link to scanners explicit: checklists should feed continuous monitoring and deviation monitoring, and automated compliance scanners can give near real-time visibility of settings ([NIST SP 800-70 Rev. 5, Executive Summary and §4.4](https://csrc.nist.gov/pubs/sp/800/70/r5/final)). The trade-off is noise. A scan that runs every day produces a report every day, and it helps only if someone reads the difference.

### Two ways to keep a baseline

| Way | How | When it fits |
|---|---|---|
| detect | scan on a schedule, compare, tell a person | you want to know who changed what and why before it's undone |
| enforce | run the remediation on a schedule | settings that must never differ, on servers where any change goes through the automation |

Most teams do both, for different rules. This lab builds detection. Detection is what tells you that a colleague's job depends on root logins; an enforcing playbook would silently break that job again.

### A systemd service and timer

On a systemd system, a scheduled job is two units, two small text files:

- A **service** says what to run. With `Type=oneshot`, it runs to the end and stops, like a script.
- A **timer** says when to start the service.

`systemctl list-timers` shows each timer's next and last run, and `journalctl -u UNIT` shows what the service printed.

Why a timer and not the traditional cron table? Both can start a job at midnight. The timer adds two things this lab uses, and its manual page states their purpose ([systemd.timer(5)](https://man7.org/linux/man-pages/man5/systemd.timer.5.html)):

- One setting stores the last run on disk, so that a run missed while the machine was powered down is caught up as soon as the timer is active again.
- Another adds a random delay, so that timer events are spread out and workload spikes are reduced.

Because the timer starts an ordinary service, the scan's exit code, output and history also land where systemd keeps them for every other service.

`oscap` needs two settings that most jobs don't.

First, its exit code. `oscap` exits with 2 when a rule fails, and systemd treats any exit code except 0 as a failure. Without help, every scan that finds something would show as a broken service.

Second, its output: `oscap` prints a line for every rule it checks, hundreds of lines a day. Part 1 handles both.

## Part 1 — Scan on a schedule

### Why

Nobody remembers to scan. A scan that runs by itself, and keeps the previous result for comparison, is the cheapest drift detector you will ever have.

### How

Write `/etc/systemd/system/baseline-scan.service`. Before each scan, it copies the last results to `previous.xml`, so there are always two scans to compare:

```ini
[Unit]
Description=Scan srv1 against its tailored STIG profile

[Service]
Type=oneshot
ExecStartPre=-/usr/bin/cp /srv/scans/latest.xml /srv/scans/previous.xml
ExecStart=/usr/bin/oscap xccdf eval --tailoring-file /srv/scans/srv1-tailoring.xml --profile xccdf_lab.pyite_profile_stig_srv1 --results /srv/scans/latest.xml --report /srv/scans/latest.html /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
SuccessExitStatus=2
StandardOutput=null
StandardError=journal
ExecStartPost=/usr/bin/sh -c 'echo "failed rules: $$(grep -o "<result>fail</result>" /srv/scans/latest.xml | wc -l)" >&2'
```

| Line | What it does |
|---|---|
| `Type=oneshot` | the service runs its commands once, to the end, then stops |
| `ExecStartPre=-…cp …` | before the scan: copy the last results to `previous.xml`. The `-` before the command lets the very first run go on when there is no file to copy yet |
| `ExecStart=…oscap …` | the scan itself: the tailored profile from the last lab, results to `latest.xml`, report to `latest.html` |
| `SuccessExitStatus=2` | treat exit code 2 as success too: "the scan found failures" isn't "the scan failed" |
| `StandardOutput=null` | throw away `oscap`'s line-per-rule output |
| `StandardError=journal` | send error output to the journal, the system log |
| `ExecStartPost=…` | after the scan: count the failed rules in `latest.xml` and print one summary line |

`StandardOutput=null` also applies to the `ExecStartPost` command, so that command writes its summary to standard error (`>&2`), which `StandardError=journal` sends to the journal. And `$$` is how a unit file writes one `$`.

Then write `/etc/systemd/system/baseline-scan.timer`:

```ini
[Unit]
Description=Daily baseline scan of srv1

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
```

| Line | What it does |
|---|---|
| `OnCalendar=daily` | fire at midnight every day. A timer starts the service with the same name, `baseline-scan.service` |
| `RandomizedDelaySec=1h` | add a random delay of up to an hour, so that fifty servers don't all scan at once |
| `Persistent=true` | if the system was off at midnight, run the missed scan as soon as it is up again |
| `WantedBy=timers.target` | where `enable` hooks the timer in, so it starts whenever the system starts |

Now load the new files, turn the timer on, and run the service once by hand so you don't have to wait:

```bash on:srv1
systemctl daemon-reload
systemctl enable --now baseline-scan.timer
systemctl start baseline-scan.service
systemctl list-timers baseline-scan.timer --no-pager
journalctl -u baseline-scan.service -n 5 --no-pager -o cat
```

- `daemon-reload` makes systemd read the unit files again; it doesn't notice new files on its own.
- `enable --now` turns the timer on at every boot (`enable`) and starts it now (`--now`).
- `start baseline-scan.service` runs one scan straight away, so `latest.xml` exists.
- `--no-pager` prints straight to the terminal instead of a scrolling viewer.
- `journalctl -n 5 -o cat` shows the last 5 lines, as bare messages without dates and host names.

```show
title: "A timer, a service and two results files"
text: "Step through one scheduled scan, in the order systemd runs it."
simplifies: "The timer's random delay and missed-run catch-up are left out; in this lab you start the service by hand."
scene:
  type: lanes
  from: "baseline-scan-drift, systemd and OpenSCAP 1.4.6 on srv1 (list-timers, journal)"
  lanes: [{timer: timer}, {svc: service}, {files: results files}, {journal: "system log"}]
  slots: [{start: start}, {pre: "before: ExecStartPre"}, {scan: "the scan: ExecStart"}, {post: "after: ExecStartPost"}, {done: end}]
  items:
    - {id: t_next, lane: timer, at: start, text: "next: 00:03:19 UTC"}
    - {id: s_start, lane: svc, at: start, text: "start (by hand)", hidden: true}
    - {id: s_cp, lane: svc, at: pre, text: "-cp latest previous", hidden: true}
    - {id: f_prev, lane: files, at: pre, text: "previous.xml", hidden: true}
    - {id: s_scan, lane: svc, at: scan, text: "oscap xccdf eval", hidden: true}
    - {id: f_latest, lane: files, at: scan, text: "latest.xml, latest.html", hidden: true}
    - {id: j_eval, lane: journal, at: scan, text: "Return code: 2", hidden: true}
    - {id: s_count, lane: svc, at: post, text: "count the fails", hidden: true}
    - {id: j_sum, lane: journal, at: post, text: "failed rules: 114", hidden: true}
    - {id: j_done, lane: journal, at: done, text: "Deactivated successfully", hidden: true}
simulate:
  - caption: "The timer waits for its next run: midnight plus a random 3 minutes 19 seconds. In this lab you start the service by hand; it does the same either way."
    pins: {now: start}
    add: [s_start]
    mark: {t_next: info}
  - caption: "First the command run before the scan (ExecStartPre) copies the last results to previous.xml, so yesterday's scan is kept before today's overwrites it. The - lets the very first run go on with no file to copy."
    pins: {now: pre}
    add: [s_cp, f_prev]
  - caption: "The scan itself (ExecStart) writes latest.xml and latest.html into /srv/scans. OpenSCAP logs its finish line with return code 2, and SuccessExitStatus=2 makes systemd count that as success."
    pins: {now: scan}
    add: [s_scan, f_latest, j_eval]
    mark: {j_eval: warn}
  - caption: "Then the command run after it (ExecStartPost) counts the failed rules in latest.xml and writes one summary line to the system log (the journal), instead of hundreds of rule results."
    pins: {now: post}
    add: [s_count, j_sum]
    mark: {j_sum: info}
  - caption: "systemd records the run as a success. Two results files, one run apart, and a one-line summary: Part 2 compares the two files."
    pins: {now: done}
    add: [j_done]
    mark: {j_done: ok}
```

**Task 1.** Write `baseline-scan.service` and `baseline-scan.timer`, enable the timer so it is waiting for its next run, and run the service once so that `/srv/scans/latest.xml` exists.

### What happened

Measured on the lab:

```text
NEXT                        LEFT LAST PASSED UNIT                ACTIVATES
Thu 2026-12-17 00:03:19 UTC  20h -         - baseline-scan.timer baseline-scan.service
```

| Column | Value | Means |
|---|---|---|
| `NEXT` | `Thu 2026-12-17 00:03:19 UTC` | when the timer fires next: midnight plus a random 3 minutes 19 seconds |
| `LEFT` | `20h` | how long until then |
| `LAST`, `PASSED` | `-` | the timer hasn't fired yet: you started the service by hand, not through the timer |
| `UNIT`, `ACTIVATES` | | the timer, and the service it starts |

The journal shows OpenSCAP's own start and finish lines (it logs them to the system log), then your summary:

```text
Evaluation started. Content: /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml, Profile: xccdf_lab.pyite_profile_stig_srv1.
Evaluation finished. Return code: 2, Base score 51.568073.
failed rules: 114
baseline-scan.service: Deactivated successfully.
```

Line by line: the scan started with your tailored profile; it finished with return code 2 (some rules fail) and a score of about 51.6 out of 100; your `ExecStartPost` counted 114 failed rules, the same count as the tailored scan in the last lab; and systemd recorded the run as a success, as `SuccessExitStatus=2` asked.

On the lab, the scan used about 9 seconds of processor time and about 515 megabytes of memory at its peak. On a busy server that is a reason for the random delay and a quiet hour.

```quiz
question: "Without SuccessExitStatus=2, what would systemctl status baseline-scan.service say after a scan that found failed rules?"
choices:
  - text: "That the service failed, because oscap exits with 2 whenever a rule fails"
    correct: true
    why: "systemd treats any exit status except 0 as a failure unless told otherwise."
  - text: "Nothing different: the scan finished"
    why: "systemd only sees the exit status, and 2 isn't 0."
  - text: "That the timer is disabled"
    why: "The timer is independent of how the last run ended."
```

## Part 2 — Something changed

### Why

Drift rarely looks like an attack. It looks like a colleague solving a real problem under time pressure. The scan doesn't judge; it just shows what moved, and gives you the evidence to start a conversation with the person who changed it.

### How

The backup team's job has stopped working since the hardening, and Dan has a quick fix. Read it before you run it:

```bash on:srv1
cat /usr/local/sbin/backup-quick-fix
```

Run it from the **Tests** panel (**A colleague's quick fix for the backup job**), or on `srv1`. Then start the scan service, instead of waiting for the next scheduled scan.

To see what changed, list the failed rules of each results file and compare the two lists. `comm` compares two sorted lists line by line:

```bash on:srv1
systemctl start baseline-scan.service
cp /srv/scans/previous.xml /srv/scans/drift-before.xml
cp /srv/scans/latest.xml /srv/scans/drift-after.xml
fails() { xmllint --xpath "//*[local-name()='rule-result'][*[local-name()='result']='fail']/@idref" "$1" |
  grep -o 'content_rule_[a-z0-9_-]*' | sed 's/content_rule_//' | sort -u; }
comm -13 <(fails /srv/scans/previous.xml) <(fails /srv/scans/latest.xml)
comm -23 <(fails /srv/scans/previous.xml) <(fails /srv/scans/latest.xml)
```

| Piece | What it does |
|---|---|
| `cp … drift-before.xml`, `cp … drift-after.xml` | keep copies of both scans; the next scan overwrites `previous.xml` and `latest.xml` |
| `fails() { … }` | defines a small shell function: give it a results file, and it prints the file's failed rules |
| `xmllint --xpath "…"` | inside it: find every `rule-result` whose `result` is `fail`, and print its `idref`, the rule's full id |
| `grep -o …`, `sed …` | keep only the rule's short name |
| `sort -u` | sort the names and drop duplicates; `comm` needs sorted input |
| `<( … )` | the shell runs the command and hands its output to `comm` as if it were a file |
| `comm -13 A B` | print the lines only in B: rules failing now that weren't before, **newly failing** |
| `comm -23 A B` | print the lines only in A: rules that failed before and don't now, **newly passing** |

`comm` prints three columns: lines only in the first list, lines only in the second, and lines in both. Each number after `-` hides that column, so `-13` leaves only the second column and `-23` only the first.

```show
title: "Comparing two scans"
text: "Step through how comm turns two lists of failed rules into drift."
simplifies: "fails() is the function defined above; the commands keep only what each step needs."
scene: {type: terminal, host: "root@srv1: /srv/scans", prompt: "#", from: "baseline-scan-drift, OpenSCAP 1.4.6 and OpenSSH on srv1"}
simulate:
  - caption: "Dan's quick fix for the backup job runs. It says what it did, in plain words."
    run:
      cmd: /usr/local/sbin/backup-quick-fix
      out: "done: root can log in over SSH again"
      hl: {"root can log in over SSH again": warn}
  - caption: "After a rescan, comm -13 prints the rules only in the latest list: newly failing. There is one."
    run:
      cmd: "comm -13 <(fails previous.xml) <(fails latest.xml)"
      out: sshd_disable_root_login
      hl: {sshd_disable_root_login: bad}
  - caption: "comm -23 prints the rules only in the previous list: newly passing. Nothing: 114 + 1 − 0 = 115 fails, and the drift is exactly one rule."
    run:
      cmd: "comm -23 <(fails previous.xml) <(fails latest.xml)"
  - caption: "sshd agrees: 01-backup.conf sorts before your 25-permitrootlogin.conf, and the first value sshd reads wins."
    run:
      cmd: sshd -T | grep permitrootlogin
      out: permitrootlogin yes
      hl: {permitrootlogin yes: bad}
```

**Predict.** Dan's file is called `01-backup.conf`. Will `sshd` let root in, given that your fix is in `25-permitrootlogin.conf`?

**Task 2.** Run the quick fix and the scan service. Keep the two results files you compare, the scan before the quick fix as `/srv/scans/drift-before.xml` and the one after it as `/srv/scans/drift-after.xml` (the next scan overwrites `previous.xml` and `latest.xml`), and write the rules that went from pass to fail into `/srv/scans/drift.txt`, one per line.

### What happened

The quick fix prints:

```text
done: root can log in over SSH again
```

The next scan took about 14 seconds. The comparison printed one rule as newly failing:

```text
sshd_disable_root_login
```

and nothing as newly passing. So exactly one setting drifted.

Does `sshd` really let root in? `sshd -T | grep permitrootlogin` says `permitrootlogin yes`. `01-backup.conf` sorts before `25-permitrootlogin.conf`, so its value is the first one `sshd` reads, and the first value wins (lab `baseline-scan-fix-by-hand`). Your fix is still there; it just comes second.

To find the culprit file, `grep -rl 'PermitRootLogin yes' /etc/ssh` lists it, and its time in `ls -l /etc/ssh/sshd_config.d/` says when it appeared. The scan didn't need to know about Dan: it just compared the files with the baseline. The script's own comment is the start of the conversation: the backup job needs a way in, and root login is the wrong one.

```quiz
question: "The drift report shows sshd_disable_root_login newly failing. What do you do first?"
choices:
  - text: "Find the change and who made it, then fix it with them, so their real need is met without root logins"
    correct: true
    why: "Undoing it alone breaks the backup job again, and the next quick fix comes back."
  - text: "Delete the drop-in at once and say nothing"
    why: "The setting comes back, but so does the problem that caused it; drift with a reason recurs."
  - text: "Record a deviation for root logins"
    why: "A deviation is for a rule that can't apply. This one can, and the backup job has better options, such as its own account."
```

## Part 3 — Put it right, and prove it

### Why

The finding is closed when the next scheduled scan says so, not when you think you fixed it. That scan is also the evidence that the drift was found and corrected, with dates.

### How

First remove Dan's drop-in, `/etc/ssh/sshd_config.d/01-backup.conf` (with `rm`). Then check what is left, check `sshd`'s files for errors, reload `sshd`, and run the scan:

```bash on:srv1
grep -ri permitrootlogin /etc/ssh/sshd_config.d/
sshd -t && systemctl reload sshd
systemctl start baseline-scan.service
journalctl -u baseline-scan.service -n 3 --no-pager -o cat
rule-result -f /srv/scans/latest.xml sshd_disable_root_login
```

- `grep -ri` should now find only your `PermitRootLogin no` line.
- `sshd -t` checks the files and prints nothing if they are fine. `&&` runs the reload only if that check passed, because a broken file would stop `sshd` from starting again.
- The last three lines rescan and read the summary and the one rule's result.

```show
title: "Closing the loop"
text: "Step through how a drift finding is closed, and proven closed."
simplifies: "The journal is trimmed to the summary line, and the talk with the backup team happens outside the server."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "baseline-scan-drift, OpenSCAP 1.4.6 and OpenSSH on srv1"}
simulate:
  - caption: "The finding names the rule; grep names the file behind it."
    run:
      cmd: "grep -rl 'PermitRootLogin yes' /etc/ssh"
      out: /etc/ssh/sshd_config.d/01-backup.conf
      hl: {01-backup.conf: bad}
  - caption: "With the drop-in removed (rm), sshd -t checks the remaining files and sshd reloads. Now it refuses root again."
    run:
      cmd: "sshd -t && systemctl reload sshd; sshd -T | grep permitrootlogin"
      out: permitrootlogin no
      hl: {permitrootlogin no: ok}
  - caption: "The next scan runs. Its summary is back to 114: 115 − 1, exactly where srv1 was before the quick fix."
    run:
      cmd: "systemctl start baseline-scan.service; journalctl -u baseline-scan.service -n 3 --no-pager -o cat"
      out: "failed rules: 114"
      hl: {"failed rules: 114": ok}
  - caption: "The rule passes in latest.xml. That file, with its time, is the evidence that the drift was found and closed."
    run:
      cmd: rule-result -f /srv/scans/latest.xml sshd_disable_root_login
      out: sshd_disable_root_login pass
      hl: {pass: ok}
```

**Task 3.** Turn root logins off again, so that `sshd -T` says `no`, no file under `/etc/ssh` says `PermitRootLogin yes`, and the latest scan shows `sshd_disable_root_login` passing.

### What happened

After the reload, `sshd -T` says `permitrootlogin no` again. The scan's summary in the journal is back to `failed rules: 114`, and `latest.xml` has `sshd_disable_root_login pass`. 115 − 1 = 114: you are back exactly where you were before the quick fix.

The results files, with their times, are the record: what drifted, when it was found, and when it was put right. For the backup job, the lasting fix is an account of its own with a key and only the `sudo` rights it needs. That is a change you agree with the backup team, and the baseline doesn't mind it.

```quiz
question: "Why wait for a scan after the fix, instead of checking sshd -T and closing the finding?"
choices:
  - text: "The scan checks every file the rule cares about, and the new results file is the dated evidence that the drift was closed"
    correct: true
    why: "sshd -T shows only the winning value; the rule checks all of them, and the results file is the record."
  - text: "sshd -T can't be trusted"
    why: "It's accurate for sshd; it just answers a smaller question than the rule does."
  - text: "The timer needs to run once to reset"
    why: "The timer is independent of results; the scan is about evidence."
```

## Summary

- You put the tailored scan on a daily timer and kept two results files, one run apart, so that there is always something to compare.
- A baseline is kept, not reached. NIST asks for a baseline, for control over changes to it, and for monitoring that goes on.
- The scanner exits with 2 when a rule fails, so the service has to be told that 2 is a success. Otherwise every finding looks like a broken scan.
- Comparing the failed rules of two scans names the drift. Here one rule newly failed and none newly passed.
- You traced the finding to a colleague's drop-in file. Drift often has a real need behind it, so fix it together with the person who made the change.
- The finding closed when a new scan said so. That dated results file is the evidence.
- Detecting drift and enforcing the setting are two choices, and most teams use both, for different rules.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Drift | The difference between the baseline you set and the system you have | Scenario |
| Continuous monitoring | NIST control CA-7: checking often enough to support decisions about risk | Concepts for this lab |
| Detect | Scan on a schedule, compare, and tell a person | Concepts for this lab |
| Enforce | Run the remediation on a schedule | Concepts for this lab |
| Service | The systemd unit that says what to run | Concepts for this lab |
| Timer | The systemd unit that says when to start the service | Concepts for this lab |
| Journal | The system log, where the service's output lands | Part 1 — Scan on a schedule |
| Newly failing | A rule that fails in the latest scan and didn't in the one before | Part 2 — Something changed |
| File integrity monitoring | Recording a checksum of each important file and reporting any file that changes | Security lens |

## Verify

```console
labctl check baseline-scan-drift
```

The **Checks** panel runs the same checks.

## Security lens

- A drift scan only helps if somebody reads it. Send the summary line, or the comparison, somewhere a person looks every day, such as a ticket queue or the log server.
- `previous.xml` and `latest.xml` are kept only one deep here. Keep a history (one file per date) if you need to show when a setting changed, months later.
- Notice it: the scan runs as root and reads the whole system. Its unit files and the tailoring file are worth watching too: changing them is the quietest way to make drift disappear from the report.
- The same loop, scan, fix and rescan to close the item, is the core of vulnerability management, where the findings are vulnerable software versions rather than settings: `soc-reading-vulnerabilities` and the `soc-vuln` labs.
- A drift scan sees only the settings its rules name. **File integrity monitoring** watches the other side: it records a checksum of each important file (programs, libraries, configuration) and reports any file that changes, whatever the change was. NIST SP 800-53 names it SI-7, software, firmware and information integrity.
- The two fit together: the baseline says what a setting must be, and integrity monitoring says that something changed, including files no rule checks, such as a replaced `sshd` binary. As with the scan, integrity monitoring's own database and configuration are what an intruder edits first, so keep a copy where the server can't change it. `hardening-reading-integrity`, in the Linux course, explains the tools.
- Detect or enforce is a choice per rule. Enforcing everything hides the reasons for drift; detecting everything leaves the door open between the change and the next human.

## Further consideration

1. The quick fix was made in good faith to keep backups working. What process would have let Dan get what the backup job needed without changing the baseline?
2. Fifty servers scan every night. How would you collect their comparisons in one place, and which rule changes would you want to see first?
3. A rescan finds drift after it happens. `auto-reading-config-as-code`, in the Automation course, starts from the other end: intent files that are pushed to the device and compared with it. For these settings, which would you rather rely on, and what would each one miss?

## Reference

- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): CM-2, CM-3 and CA-7, and their guidance on reviewed baselines, unauthorized changes and monitoring frequency (Introduction); SI-7, software, firmware and information integrity (Security lens).
- [NIST SP 800-70 Rev. 5, National Checklist Program for IT Products (May 2026)](https://csrc.nist.gov/pubs/sp/800/70/r5/final), Executive Summary and §4.4: checklists in continuous monitoring and deviation monitoring; near real-time visibility from automated compliance scanners (Concepts).
- [systemd.timer(5) on man7.org](https://man7.org/linux/man-pages/man5/systemd.timer.5.html): the stated purposes of Persistent= (catching up missed runs) and the randomized delay (reducing workload spikes) (Concepts).
- [Wikipedia, systemd](https://en.wikipedia.org/wiki/Systemd), "History": Poettering and Sievers at Red Hat, 2010, and the "Rethinking PID 1" post of 30 April 2010 (Introduction).
- [systemd.timer(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html): `OnCalendar`, `RandomizedDelaySec`, `Persistent`, and a timer starting the service of the same name (Part 1).
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): `Type=oneshot`, `ExecStartPre` and its `-` prefix, `ExecStartPost`, `SuccessExitStatus` (Part 1).
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `StandardOutput` and `StandardError` (Part 1).
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `timers.target`, which pulls in enabled timers at boot (Part 1).
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html) and [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `daemon-reload`, `enable --now`, `list-timers`, `-n`, `-o cat` (Part 1).
- [oscap(8)](https://www.mankier.com/8/oscap): exit status 2 when a rule fails (Concepts).
- [comm(1)](https://man7.org/linux/man-pages/man1/comm.1.html): the three columns, `-13` and `-23` (Part 2).
- [sshd_config(5)](https://man.openbsd.org/sshd_config): `Include`, first obtained value wins (Part 2).
- Every output, time and count above measured on the lab (Parts 1 to 3).
