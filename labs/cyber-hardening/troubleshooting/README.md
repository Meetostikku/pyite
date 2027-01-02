# Hardening troubleshooting: when the scan and the server disagree

## Introduction

**What this lab is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about: one published checklist, run the same way by every scanner, with results anyone can reread. Its value rests on people trusting those results. So when a scan says one thing and the people who run the server say another, someone has to find out which is right, and why they differ, without weakening the baseline to make the argument go away. This lab gives you three such disagreements as tickets and a method for working through any of them.

**Where this lab fits.** This is the last lab of the module "Hardening to a baseline in practice". It uses everything the scan series built on `srv1`, from `baseline-scan-first-scan` to `baseline-scan-drift`: the fixes by hand, the deviation register with its tailored profile, and the scheduled scan.

## Before you start

- `baseline-scan-first-scan` and `baseline-scan-read-findings`: running `oscap`, opening the reports, reading a rule's details.
- `baseline-scan-fix-by-hand`: fixing Secure Shell (SSH) and the login notice, and rescanning one rule with `rule-result`.
- `baseline-scan-deviations` and `baseline-scan-drift`: the tailoring file, the deviation register and the nightly scan unit.
- `baseline-primer`: the result types, especially `notselected`, and what an Open Vulnerability and Assessment Language (OVAL) check collects.

## Scenario

`srv1` was hardened to the Security Technical Implementation Guide (STIG) profile last quarter, the way this module did it: SSH fixed by hand, the login notice, idle timeouts, a deviation register with a tailoring file, and a nightly scan. This week three tickets came in, and the change log says only "SSH settings tidied up into one file (Monday)", "login notice re-copied from the policy document (Tuesday)" and "nightly scan unit cleaned up (Wednesday)".

1. **Ticket 1, the auditor:** "Your last scan still fails `sshd_disable_root_login` (high on our list). The team says root logins were turned off months ago, and they showed me a test login being refused."
2. **Ticket 2, the auditor again:** "`banner_etc_issue` fails, but I can see the right notice on the console and before every SSH login. Is the scanner wrong?"
3. **Ticket 3, the security team:** "The dashboard's copy of `latest.html` from `srv1` hasn't changed since Wednesday. Nobody touched the timer."

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | the hardened server; the scanner runs here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (AlmaLinux 10, systemd) | the administrators' workstation | `eth1` `192.168.1.20/24` |

The design you must keep:

| Policy | Where you met it |
|---|---|
| root can't log in over SSH; people log in as themselves, with keys | `baseline-scan-fix-by-hand` |
| the approved notice, exactly as the profile has it, on the console and before SSH logins | `baseline-scan-fix-by-hand` |
| four rules are deviations on record, and the nightly scan uses the tailored profile that leaves them out | `baseline-scan-deviations`, `baseline-scan-drift` |

You may change anything on `srv1`. You may not close a ticket by weakening the baseline:

- SSH stays on for ordinary users.
- No rule is deselected that isn't in the register.
- The scan stays on its schedule.

Open a terminal on `srv1`; you are `root`. The scan reports are on `srv1`'s **Scan reports** page (the node window's **Web pages** row).

### What's real here, and what isn't

- **`srv1` is a container** on the lab's virtual machine (VM), not a whole server. It runs on the VM's kernel, so the kernel, boot and disk rules can't be met here; lesson `baseline-reading-what-a-container-cant-show` explains which. None of the three tickets is about those rules. SSH, the notice file, `systemd` units and the scanner are all `srv1`'s own, and behave as on a real AlmaLinux 10 server.
- **"Nightly" is a timer.** The scan is started by a `systemd` timer on `srv1`, just as on a real server. You don't have to wait for the night: you can start the scan's service yourself to try a fix.
- **The tickets and the change log are a story.** The people, dates and dashboard are invented for the lab. The faults behind the tickets are real, on `srv1`, and the lab's checks look at `srv1` itself.

## Concepts for this lab

This lab teaches no new tool. It adds a way to work when a scanner and a person disagree.

### The scanner's evidence

Every rule result comes with evidence. In the HyperText Markup Language (HTML) report, click a rule's title to see its details. They show what its check collected (the lines or values it found, and from which files) and what it expected. The results file holds the same under each rule.

When someone says "but it's fixed", the question is always the same: what does the check read, and what do you read? Often they aren't the same thing.

That gap is built into how the checks are designed. OVAL's design principles say its checks should not require changes to the scanned system, the example given being read-only, and that each item it collects models data taken from the system ([OVAL Community Guidelines, Design Principles](https://oval-community-guidelines.readthedocs.io/en/5.11.2_release/oval-design-principles.html)).

What that buys is a check that is safe to run anywhere, as often as you like, and evidence anyone can reread later. What it costs is that the scanner reports what it collected, which is not always what a running service is doing. Your job in a disagreement is to put those two side by side.

### Three questions for any finding

1. **What does the rule check, exactly?** Read the rule's description and its check in the report.
2. **What does the system really do?** Ask the service itself (`sshd -T`, `systemctl status`), not its files.
3. **Where do the two differ?** That difference is the ticket.

```show
title: "When the person and the scanner disagree"
text: "Step through the three questions for a finding someone says is fixed. Each arrow means 'look here next'."
simplifies: "The questions apply to any rule; one generic finding is shown, with no values."
stage:
  nodes:
    who: {at: [60, 140], icon: "👤", label: "'it's fixed'"}
    rule: {at: [280, 40], icon: "📋", label: "what the rule reads"}
    svc: {at: [280, 240], icon: "⚙", label: "what the service does"}
    diff: {at: [500, 140], icon: "🔎", label: "the difference"}
  links:
    - who-rule
    - who-svc
    - rule-diff
    - svc-diff
simulate:
  - caption: "Question 1. Read the rule: its description, and what its check collected and expected, in the report."
    send: [{from: who, to: rule, label: "1", color: "#1c7ed6"}]
  - caption: "Question 2. Ask the service, not its files: the value it really uses right now."
    send: [{from: who, to: svc, label: "2", color: "#1c7ed6"}]
  - caption: "Question 3. Put the two answers side by side. Where they differ is the cause of the ticket, and the place to fix. When they agree and the rescan passes, the ticket is closed."
    send: [{from: rule, to: diff, label: "3", color: "#e8590c"}, {from: svc, to: diff, label: "3", color: "#e8590c", at: 0.3}]
```

### Your tools

Each tool answers one question. Together they cover the three questions for all three tickets.

| Question | Tool | What it prints |
|---|---|---|
| what did the check collect and expect? | the rule's details in a report on the **Scan reports** page | the rule's text, the items its check found and from which files |
| does this one rule pass now? | `rule-result RULE` | the rule's id and its result, from a fresh scan of that one rule |
| what does a saved results file say about a rule? | `rule-result -f FILE RULE` | the same, read from the file without scanning |
| which settings does `sshd` really use? | `sshd -T` | every setting after all its files are read, one lowercase keyword and value per line (sshd(8)) |
| are two files the same? | `cmp FILE1 FILE2` | nothing if they are identical; otherwise the first byte and line where they differ (cmp(1)) |
| how do they differ? | `diff FILE1 FILE2` | the lines that differ (diff(1)) |
| when does a timer fire next, and when did it last? | `systemctl list-timers` | one row per timer: next run, time left, last run, the unit it starts |
| how did a service end? | `systemctl status UNIT` | whether it is running, and the result and exit code of its last run |
| what did a service print? | `journalctl -u UNIT` | the unit's log lines, oldest first |
| what does a unit run? | `systemctl cat UNIT` | the unit file(s) as `systemd` reads them |

`rule-result` is a small helper on `srv1` that the lab's checks use too (`baseline-scan-fix-by-hand`); `cat /usr/local/bin/rule-result` shows how it works. Remember also the scanner's exit codes (oscap(8)): 0 when every rule passed, 2 when at least one rule failed, 1 when the scan itself had an error. A failed rule is not a failed scan.

## Part 1 — Ticket 1: the root login finding that "was fixed"

### Where to look

Two readers can tell you about root logins: `sshd` itself, and the rule's check. Start with both views.

1. Run **SSH from ws1 to srv1 as root** in **Tests**. It shows the refusal the team showed the auditor.
2. Ask `sshd` which setting it really uses, with `sshd -T`.
3. Open the rule in a report, or rescan it with `rule-result`, and read what its check collected and what it expected.

```show
title: "Two readers of the same configuration"
text: "Simulated. Where to ask sshd and the scanner what each of them read. Arrows from /etc/ssh mean 'is read by'."
simplifies: "The files and their values are not shown."
stage:
  nodes:
    files: {at: [60, 140], icon: "📁", label: "/etc/ssh"}
    sshd: {at: [320, 40], icon: "⚙", label: "sshd -T"}
    scan: {at: [320, 240], icon: "🔍", label: "the check's items"}
  links:
    - files-sshd
    - files-scan
    - sshd-scan
simulate:
  - caption: "sshd reads its configuration when it starts, and sshd -T prints the result: the values it really uses."
    send: [{from: files, to: sshd, label: "read", color: "#1c7ed6"}]
  - caption: "The rule's check reads the configuration too, and the report lists what it collected and what it expected."
    send: [{from: files, to: scan, label: "collect", color: "#1c7ed6"}]
  - caption: "Put the two answers side by side. The ticket is closed when both say what the policy asks for, and root is still refused."
    send: [{from: sshd, to: scan, label: "compare", color: "#e8590c"}]
```

**Predict.** A test login as root is refused, and the rule fails. Write down two explanations that would fit both facts, and what you would look at to tell them apart.

**Task 1.** Make `sshd_disable_root_login` pass, with root logins still refused and SSH still working for `alice`.

When it's done, `sshd -T` reports `permitrootlogin no`, `rule-result sshd_disable_root_login` reports `pass`, and **SSH from ws1 to srv1 as alice** still logs in. The **Checks** panel tests all three.

## Part 2 — Ticket 2: the right notice that fails

### Where to look

The auditor has looked at the notice and says it is right. The rule says it isn't. Settle it with evidence from both sides.

1. Find out what the rule expects: read its description and check in a report.
2. Set the file beside the expected text, using a tool from the table above. The approved text the profile expects is in `root`'s home directory.

```show
title: "Two ways to compare a notice"
text: "Simulated. Who reads the notice, and what each one compares it with."
simplifies: "The two texts are not shown."
stage:
  nodes:
    file: {at: [60, 80], icon: "📄", label: "/etc/issue"}
    exp: {at: [60, 240], icon: "📄", label: "the expected text"}
    eye: {at: [320, 40], icon: "👁", label: "a person"}
    chk: {at: [320, 160], icon: "🔍", label: "the check"}
    tool: {at: [320, 280], icon: "🛠", label: "cmp or diff"}
  links:
    - file-eye
    - file-chk
    - exp-chk
    - file-tool
    - exp-tool
simulate:
  - caption: "A person reads the notice on a screen and compares it with what they remember of the policy."
    send: [{from: file, to: eye, label: "read", color: "#2b8a3e"}]
  - caption: "The check compares the file with the text the profile expects."
    send: [{from: file, to: chk, label: "compare", color: "#1c7ed6"}, {from: exp, to: chk, label: "compare", color: "#1c7ed6", at: 0.3}]
  - caption: "When the two verdicts disagree, compare the two texts yourself with a tool, and let its answer say what to do next."
    send: [{from: file, to: tool, label: "", color: "#e8590c"}, {from: exp, to: tool, label: "", color: "#e8590c", at: 0.3}]
```

**Predict.** A person and the check disagree about the same notice. Which of the two would you trust, and what would convince the other one?

**Task 2.** Make `banner_etc_issue` pass, with `sshd` still showing the notice before login.

When it's done, `rule-result banner_etc_issue` reports `pass`, and `sshd -T` still reports `banner /etc/issue`.

## Part 3 — Ticket 3: the scan that stopped

### Where to look

A scheduled scan is a chain of four links. The timer starts the service. The service runs `oscap`. `oscap` scans and writes the results. The report, `latest.html`, comes last.

Follow the chain from the schedule to the report, one question per link:

1. Is the timer waiting, and when did it last fire? `systemctl list-timers`
2. Did it start the service, and how did the service end? `systemctl status`
3. What did that program say before it exited? `journalctl -u`

Run **The nightly scan's timer and its last log lines** in **Tests**. It runs:

```text
systemctl list-timers baseline-scan.timer --no-pager; journalctl -u baseline-scan.service -n 8 --no-pager -o cat
```

| Part | Meaning |
|---|---|
| `systemctl list-timers baseline-scan.timer` | the scan's timer only: next run, time left, last run, the unit it starts |
| `--no-pager` | print everything at once instead of opening a pager |
| `journalctl -u baseline-scan.service` | the log lines of the scan's service |
| `-n 8` | only the last eight lines |
| `-o cat` | the message text only, without date and host |

To see what any link is set up to do, print its unit with `systemctl cat`.

```show
title: "From a timer to a report"
text: "Simulated. The links between the schedule and latest.html. Each arrow means 'starts' or 'writes'."
simplifies: "Which link breaks is not shown: finding it is the ticket."
stage:
  nodes:
    timer: {at: [60, 140], icon: "⏰", label: "timer"}
    svc: {at: [250, 140], icon: "⚙", label: "service"}
    oscap: {at: [430, 140], icon: "🔍", label: "oscap"}
    html: {at: [600, 140], icon: "🧾", label: "latest.html"}
  links:
    - timer-svc
    - svc-oscap
    - oscap-html
simulate:
  - caption: "Link 1, systemctl list-timers: is the timer waiting, and when did it last fire and start the service?"
    send: [{from: timer, to: svc, label: "start", color: "#1c7ed6"}]
  - caption: "Link 2, systemctl status: how did the service's last run end?"
    send: [{from: svc, to: oscap, label: "run", color: "#1c7ed6"}]
  - caption: "Link 3, journalctl -u: what the last run logged. This arrow stays gray until you know."
    send: [{from: oscap, to: html, label: "?", color: "#868e96"}]
  - caption: "The first link whose answer is wrong is the one to fix. Then start the service once yourself and check that latest.html changes, instead of waiting for the night."
```

**Predict.** Before you run anything, pick one link and write down what each of the three commands would show if that link were the broken one.

**Task 3.** Get the nightly scan producing reports again with the tailored profile, the four deviations reading `notselected`, and its timer waiting for the next run.

When it's done, the timer is enabled and waiting, the service's last run didn't fail, and `/srv/scans/latest.xml` is a new results file from the tailored profile. In it, the four rules of the register read `notselected`: the profile left them out on purpose, which is what a deviation on record looks like.

## Summary

- You worked three tickets from the symptom to the cause and closed each one with a rescan, without weakening the baseline.
- When a person and the scanner disagree, ask three questions: what does the rule check, what does the system really do, and where do the two differ?
- Every rule result comes with evidence: what its check collected, and what it expected. Read that before you argue with the result.
- Ask a running service what it uses, rather than guessing from its files.
- A scheduled scan is a chain from timer to service to scanner to report. Follow it one link at a time, with one question for each.
- A failed rule is not a failed scan. The scanner's exit code tells the two apart.
- A ticket is closed when the evidence says so, with the policy still kept: ordinary users can log in, the register is unchanged, and the scan is on its schedule.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Collected item | A value or line that a rule's check found on the system, kept in the results as evidence | Concepts for this lab |
| Expected value | What the check wanted to find | Concepts for this lab |
| Extended test mode | A mode of the SSH server that prints every setting it would really use | Concepts for this lab |
| Exit code | The number a program ends with; the scanner's says whether all rules passed, some failed or the scan had an error | Concepts for this lab |
| Timer | The systemd unit that starts the scan on its schedule | What's real here, and what isn't |
| Service | The unit that the timer starts, and that runs the scanner | Part 3 — Ticket 3: the scan that stopped |
| Deviation register | The record of the rules left out on purpose | Scenario |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check baseline-troubleshooting
```

## Further consideration

1. For each ticket, which check, run right after the change, would have caught the problem the same day?
2. Ticket 3 went unnoticed for days. How would you notice a scan that stops running, rather than a scan that finds something?
3. The team proved Ticket 1 "fixed" with one refused login. What does a single test of behavior prove, what does a scan prove, and which would you hand an auditor?

## Reference

- [sshd_config(5)](https://man.openbsd.org/sshd_config): sshd's configuration files and keywords.
- [sshd(8)](https://man.openbsd.org/sshd): `-T`, extended test mode.
- [cmp(1)](https://man7.org/linux/man-pages/man1/cmp.1.html) and [diff(1)](https://man7.org/linux/man-pages/man1/diff.1.html): comparing two files.
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html) and [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): timers, unit status, unit files and a unit's log.
- [oscap(8)](https://www.mankier.com/8/oscap): `xccdf eval`, its options and exit codes.
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): the HTML report, and a rule's collected items (Concepts).
- [OVAL Community Guidelines 5.11.2, OVAL Design Principles](https://oval-community-guidelines.readthedocs.io/en/5.11.2_release/oval-design-principles.html): checks that don't change the scanned system, and items that model collected data (Concepts).
