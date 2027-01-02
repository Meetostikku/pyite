# Audit events: AU-2, AU-3 and AU-8 in the journal and syslog

## Introduction

**What it is, and the problem it solves.** When something goes wrong on a server, the first question is what happened, and the only answer is what was written down at the time. A log that misses the event, drops the user's name, runs out of room or carries the wrong time can't answer it. The Audit and Accountability (AU) family of the National Institute of Standards and Technology (NIST) catalog, Special Publication (SP) 800-53, splits "keep good logs" into separate controls: AU-2 for which events, AU-3 for what each record holds, AU-4 for room to keep them, and AU-8 for time stamps. On Debian, two loggers keep those records: journald and the older rsyslog.

**Where it came from.** `compliance-primer` tells why controls exist, and `compliance-reading-nist-controls` where the SP 800-53 catalog came from. The loggers have their own history: syslog's and rsyslog's origins are in `security-detection-central-logging`, Introduction.

The journal came much later; a fold under "Where Linux writes events" gives its designers' reasons.

**Where this lab fits.** It is the second lab of the `compliance-controls` series, on the same nodes. `compliance-controls-failed-logins` made `srv1` lock accounts after wrong passwords; this lab proves those events, and others, are recorded. `compliance-controls-boundary` follows with the firewall.

## Before you start

- `compliance-controls-failed-logins`: the AC-7 lock. This lab's logons go through the same login stack, and it uses the same test script and security plan.
- `security-detection-central-logging` (22-security), if a log collector is new to you: one server that receives the other machines' logs. This lab doesn't build one.
- `compliance-reading-nist-controls`: what a control, a parameter and evidence are.

## Scenario

`srv1` now locks accounts after five wrong passwords. The assessor's next questions are about logging, the AU family of controls:

- When something happens on this server, is it written down?
- Does the record hold enough detail to investigate later?
- Is it kept somewhere that won't fill up or vanish?

`srv1`'s System Security Plan (SSP) lists the events it must log, and how. You will prove each event is recorded, make the journal's storage match the plan, and add the plain-text log that an auditor's tools expect.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the server under assessment | `eth1` `192.168.2.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a staff workstation | `eth1` `192.168.3.10/24` |
| `fw1` | Linux (Debian 13, systemd) | the boundary firewall (lab 3) | `eth1` `203.0.113.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24` |
| `ext1` | Linux (Debian 13, systemd) | a host on the Internet | `eth1` `203.0.113.10/24` |

> **What's real here.** The loggers in this lab, journald and rsyslog, are the real Debian 13 programs, and the records are written by the real `sshd`, `sudo`, `useradd` and `userdel`. Three things differ from a real server:
>
> - rsyslog is installed on `srv1` but turned off at the start, so that you can turn it on in Part 3.
> - Logons are made by the `bad-logins` script from the previous lab, so nobody has to type.
> - The kernel's own audit system, `auditd`, can't run here. The next section explains why, and what you would add on a real server.

## Concepts for this lab

The module's reading on control catalogs introduces the AU family. Here is what this lab uses.

### Four controls that fit together

The NIST catalog, SP 800-53, splits "keep good logs" into several controls. Each one asks one question. Four matter here, quoted from release 5.2.0:

| Control | The question | Its words (excerpt) |
|---|---|---|
| AU-2 Event Logging | *which* events? | "Specify the following event types for logging within the system: [Assignment: organization-defined event types…]" and "Provide a rationale for why the event types selected for logging are deemed to be adequate to support after-the-fact investigations of incidents" |
| AU-3 Content of Audit Records | *what* does each record say? | "Ensure that audit records contain information that establishes the following: a. What type of event occurred; b. When the event occurred; c. Where the event occurred; d. Source of the event; e. Outcome of the event; and f. Identity of any individuals, subjects, or objects/entities associated with the event." |
| AU-4 Audit Log Storage Capacity | is there *room*? | "Allocate audit log storage capacity to accommodate [Assignment: organization-defined audit log retention requirements]." |
| AU-8 Time Stamps | can the times be *trusted and compared*? | "Use internal system clocks to generate time stamps for audit records" and record time stamps "that use Coordinated Universal Time, have a fixed local time offset from Coordinated Universal Time, or that include the local time offset as part of the time stamp." |

The catalog's discussions say what each property protects. Enough room "reduces the likelihood" that storage runs out and logging is lost or reduced (AU-4). Trustworthy time matters beyond the logs, because time service "can be critical to other security capabilities such as access control and identification and authentication" (AU-8) ([SP 800-53 Rev. 5.2.0, AU-4 and AU-8 discussions](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json)).

AU-2 is a decision: which events matter. AU-3, AU-4 and AU-8 are properties of what the system then writes. `srv1`'s plan made the decisions:

```text
AU-2a   event types to log ...... logons (success and failure), use of sudo, account creation and deletion
AU-4    storage capacity ........ 200 MB for the journal
AU-8b   time stamps ............. Coordinated Universal Time (UTC), with date, year and offset
```

### Why these events

Each event type answers a question an investigator will ask:

- **Failed logons** over Secure Shell (SSH) show someone guessing.
- **A successful logon** after many failures shows they got in.
- **`sudo`** is how an ordinary user becomes root on Debian, so its records say who did what with full power.
- **A new account** is a classic way to keep access after a break-in.

If any of these went unrecorded, the question "what happened on Tuesday night?" would have no answer. That reasoning is the rationale AU-2 asks the plan to write down.

Why a short list, and not "log everything"? AU-2's discussion answers that logging means choosing a subset of event types "to balance monitoring and auditing requirements with other system needs". Its example is a system able to log every file access that leaves the feature off except in specific circumstances, "due to the potential burden on system performance".

It adds two duties that follow from choosing: review the list as needs change, and remember that the trail itself can reveal personally identifiable information about the people it records ([SP 800-53 Rev. 5.2.0, AU-2 discussion](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json)).

### Where Linux writes events: the journal and syslog

On a systemd system, every log message goes first to **journald**. It stores each message as a record with many named fields, in binary files (`man systemd.journal-fields`). `journalctl` reads those files and can filter on any field. Here is one real record from `srv1`, printed with `-o verbose` and shortened:

```text
Wed 2026-12-16 03:16:28.795038 UTC [s=3f75…]
    PRIORITY=6
    SYSLOG_FACILITY=4
    _HOSTNAME=srv1
    _SYSTEMD_UNIT=ssh.service
    SYSLOG_IDENTIFIER=sshd-session
    _PID=548
    MESSAGE=Connection closed by authenticating user bob 192.168.3.10 port 50106 [preauth]
```

| Field | Value here | Meaning |
|---|---|---|
| first line | `Wed 2026-12-16 03:16:28.795038 UTC` | when, to the microsecond |
| `PRIORITY` | `6` | how important: syslog severity 6 is "informational" |
| `SYSLOG_FACILITY` | `4` | what kind of program sent it: facility 4 is security and authorization messages |
| `_HOSTNAME` | `srv1` | the machine |
| `_SYSTEMD_UNIT` | `ssh.service` | the service it came from |
| `SYSLOG_IDENTIFIER` | `sshd-session` | the program's name; `journalctl -t` filters on it |
| `_PID` | `548` | the process identifier (PID) of the program that wrote it |
| `MESSAGE` | `Connection closed by … bob …` | the text itself |

Every field is indexed, so a filter doesn't have to read every line. Named fields also fix weaknesses of plain text logs, such as messages that can't be tied to the program that sent them (the fold below has the designers' list).

<details class="deeper"><summary>Going deeper: why the journal is built this way</summary>

Why a binary store with named fields, when text files had worked for decades? The systemd developers' design document for the journal, released in November 2011, starts from a list of problems with syslog. Messages are "generally not authenticated", so "every local process can claim to be Apache under PID 4711". The data is free-form text that analyzers must parse. Time stamps generally carry no time zone. Log files are easy for attackers to edit ([systemd journal design document](https://docs.google.com/document/pub?id=1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs)).

The answer was structured records, with every field indexed so that a filter doesn't have to read every line.

The design didn't throw syslog away. The same document says "You may run rsyslog or syslog-ng side-by-side with journald", and that is how Debian runs them on srv1: journald first, and a text copy for the tools that read text.

</details>

**rsyslog** is the older logger, and still very common. It writes messages as lines in text files. The two can run side by side: journald first, and a text copy for the tools that read text. On Debian it gets them from journald, which forwards a copy because Debian's journald settings have `ForwardToSyslog=yes`.

rsyslog sorts messages into files by **facility**, the kind of program that sent them. Debian's `/etc/rsyslog.conf` sends the `auth` and `authpriv` facilities (logins, `sudo`, `su`, account tools) to `/var/log/auth.log`. Text files are what most log collectors, and many assessors' scripts, read. On `srv1`, rsyslog is installed but turned off.

Facilities and severities belong to syslog, which is much older than journald (the Introduction has its history).

### Why not auditd?

The Linux audit framework, `auditd` and `auditctl`, records events inside the kernel: every file opened, every program run. Many hardening guides name it for AU-2.

It can't run in this lab. Every lab node is a container sharing the virtual machine's kernel. When we tried, `auditctl -s` failed with "Operation not permitted", even in a privileged container. The kernel has one audit system for the whole machine, not one per container, so a lab node can't own it. journald says the same at every boot: "Collecting audit messages is disabled."

That doesn't stop this lab. The events the plan names are all written by the programs themselves, through Pluggable Authentication Modules (PAM) and syslog, so the journal and rsyslog meet AU-2 here. On a full server or virtual machine you would add `auditd` for kernel-level events.

### Reading a record against AU-3

Here are five records as `journalctl -o short-iso-precise` prints them. Each line is: the time, the host, the program with its process number in brackets, and the message.

```text
2026-12-16T04:19:47.167114+00:00 srv1 sshd-session[478]: Failed password for bob from 192.168.3.10 port 53020 ssh2
2026-12-16T04:19:48.158833+00:00 srv1 sshd-session[481]: Accepted password for alice from 192.168.3.10 port 49464 ssh2
2026-12-16T04:19:48.497202+00:00 srv1 sudo[512]:    alice : PWD=/home/alice ; USER=root ; COMMAND=/usr/bin/id -u
2026-12-16T04:19:48.510264+00:00 srv1 useradd[519]: new user: name=au2test, UID=1003, GID=1003, home=/home/au2test, shell=/bin/sh, from=none
2026-12-16T04:19:48.520718+00:00 srv1 userdel[525]: delete user 'au2test'
```

Take the first line and look for each thing AU-3 asks for:

| AU-3 asks | The first record says |
|---|---|
| what type of event | a password logon (`sshd-session`, "password") |
| when | `2026-12-16T04:19:47.167114+00:00`: date, year, microseconds and offset |
| where | `srv1`, the SSH service |
| source | `192.168.3.10`, port 53020 |
| outcome | `Failed` |
| identity | `bob` |

All six are there. That is what an assessor checks in your evidence: not just that a line exists, but that each line could support an investigation.

Some of those answers are more trustworthy than others, and "source" and "identity" depend on it. In the journal, fields whose names start with an underscore, such as the host name and the process number in the record above, are added by journald and "cannot be altered by client code".

Fields without the underscore, the program's name among them, come from the program, and journald doesn't validate them ([systemd.journal-fields(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html)). So a program can call itself sshd-session, but it can't choose the process number journald records for it. With plain syslog, any local program could claim to be another; the journal solves that for the fields journald fills in.

The "when" has a history too, and it shows what AU-8's wording is about. The old syslog time stamp in Request for Comments (RFC) 3164 is local time in the form "Mmm dd hh:mm:ss": no year and no time zone. The RFC admits that scripts which add the year afterwards don't solve "associating a correct timezone with each record" ([RFC 3164 §4.1.2 and §5.1](https://www.rfc-editor.org/rfc/rfc3164.html)).

RFC 5424 (March 2009), the standard that replaced it, uses an RFC 3339 time stamp with an offset, and says the old one "lacks the year and time zone information" ([RFC 5424 §6.2.3 and Appendix A.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.3)). AU-8's discussion describes time as UTC, or local time "with an offset from UTC", which the old syslog time stamp lacks, so Part 3 checks the time stamps rsyslog writes, offset included.

## Part 1 — Prove the plan's events are recorded (AU-2, AU-3)

### The idea

The assessor's test for AU-2 is simple: make each kind of event happen once, then find its record. An event type the plan names, but nobody can find, is a **finding**: a recorded gap.

### See it

The card reads one failed logon's record, from Task 1's run, against the six things AU-3 asks for. sshd sees the logon and hands one message to the system log; journald stores it.

```show
title: "One event, one record, six answers"
text: "Step through the journal's record of bob's failed logon from Task 1, and find the six things AU-3 asks every audit record to say."
simplifies: "The command and the lines are shortened (…): the date after the first line, the logons' port and ssh2, the new account's home and shell. bob's port is from the full line. The values are those of Task 1's sample output. The second copy, rsyslog's text line in /var/log/auth.log, starts in Part 3."
scene:
  - {type: terminal, host: "root@srv1", prompt: "#", from: "compliance-controls-audit-events, Task 1 on srv1 (README sample output)"}
  - type: table
    from: "compliance-controls-audit-events, Task 1 on srv1 (README sample output)"
tables:
  "AU-3: what a record must say":
    columns: [AU-3 asks, "in bob's record"]
    rows:
      - [what happened (type), ""]
      - [when, ""]
      - [where, ""]
      - [from where (source), ""]
      - [result (outcome), ""]
      - [who (identity), ""]
simulate:
  - caption: "bob typed one wrong password from ws1. journalctl, filtered to the four programs the plan cares about, prints that logon first. sshd-session wrote it; journald stored it."
    run:
      cmd: "journalctl --since '-10min' -o short-iso-precise -t sshd-session -t sudo … | grep -E '…'"
      out: |
        2026-12-16T03:16:40.196299+00:00 srv1 sshd-session[604]: Failed password for bob from 192.168.3.10
      hl: {"Failed password": bad}
    tables: {"AU-3: what a record must say": {set: [[what happened (type), password logon (sshd-session)], [result (outcome), Failed]]}}
    mark: {"AU-3: what a record must say": {what happened (type): info, result (outcome): info}}
  - caption: "The rest of the line answers the other four: the time (on 2026-12-16) to the microsecond with its offset from UTC, the host and the process, the address and port the attempt came from, and the account."
    tables: {"AU-3: what a record must say": {set: [[when, "03:16:40.196299+00:00"], [where, "srv1, sshd-session[604]"], [from where (source), 192.168.3.10 port 48468], [who (identity), bob]]}}
    mark: {"AU-3: what a record must say": {when: info, where: info, from where (source): info, who (identity): info}}
  - caption: "The same search found one line for each other event type in the plan: alice's good logon, her sudo command, and an account created and deleted."
    run:
      cmd: ""
      out: |
        …03:16:41.351160+00:00 srv1 sshd-session[609]: Accepted password for alice from 192.168.3.10
        …03:16:42.090877+00:00 srv1 sudo:    alice : PWD=/home/alice ; USER=root ; COMMAND=/usr/bin/id -u
        …03:16:41.707555+00:00 srv1 useradd[616]: new user: name=au2test, UID=1003, GID=1003, …
        …03:16:41.739063+00:00 srv1 userdel[621]: delete user 'au2test'
      hl: {"COMMAND=/usr/bin/id -u": info, "USER=root": info}
  - caption: "The outcome: every event type the plan names was found, and each record answers all six questions. The sudo line says the most: who, as whom (USER=root), in which folder (PWD) and exactly what ran (COMMAND)."
    mark: {"AU-3: what a record must say": {what happened (type): ok, when: ok, where: ok, from where (source): ok, result (outcome): ok, who (identity): ok}}
```

**Predict.** The journal holds thousands of records from dozens of programs. Which field would you filter on to pull out only the records of `sudo` commands, or of new accounts?

**Task 1.** Cause one event of each type the plan lists, then collect their records into `/root/evidence/AU-2.txt` on `srv1`. First the two logons, from `ws1`: one wrong password for `bob`, then the right password for `alice`. (`bad-logins` takes the user, the host, the number of attempts and, optionally, the password; see the previous lab.)

```bash on:ws1
bad-logins bob 192.168.2.10 1
bad-logins alice 192.168.2.10 1 Lab-alice-1
```

Then a `sudo` command by `alice`, and an account created and deleted, on `srv1`:

```bash on:srv1
echo Lab-alice-1 | su - alice -c 'sudo -S -k id -u'
useradd -m au2test; userdel -r au2test
```

| Piece | What it does |
|---|---|
| `su - alice -c '…'` | runs the quoted command as `alice`, in a fresh login environment (`-`) |
| `echo Lab-alice-1 \|` | feeds `alice`'s password into that command |
| `sudo -S` | reads the password from standard input (the pipe) instead of the keyboard |
| `sudo -k` | forgets any earlier password, so `sudo` really asks |
| `id -u` | the command run as root: it prints the user's number, `0` for root |
| `useradd -m au2test` | creates the account `au2test`, with a home folder (`-m`) |
| `userdel -r au2test` | deletes it again, with its home folder (`-r`) |

Now find the records and save them:

```bash on:srv1
{
  echo "AU-2 / AU-3 evidence for srv1, collected $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "event types (SSP AU-2a): logons (success and failure), use of sudo, account creation and deletion"
  echo
  journalctl --since '-10min' --no-pager -o short-iso-precise -t sshd-session -t sudo -t useradd -t userdel \
    | grep -E 'Failed password|Accepted password|COMMAND=|new user|delete user'
} > /root/evidence/AU-2.txt
cat /root/evidence/AU-2.txt
```

| Piece | What it does |
|---|---|
| `{ … } > /root/evidence/AU-2.txt` | writes everything inside the braces into one file |
| `date -u +%Y-%m-%dT%H:%M:%SZ` | the collection time in UTC (`-u`) |
| `--since '-10min'` | only records from the last ten minutes |
| `--no-pager` | print and return, instead of opening a scrolling viewer |
| `-o short-iso-precise` | each time stamp with date, year, microseconds and offset |
| `-t sshd-session -t sudo -t useradd -t userdel` | only records from these four programs |
| `\` at the end of the line | the command carries on to the next line |
| `grep -E 'Failed password\|…'` | keeps lines that contain any one of the five phrases (`-E` lets `\|` mean "or") |

```text
2026-12-16T03:16:40.196299+00:00 srv1 sshd-session[604]: Failed password for bob from 192.168.3.10 port 48468 ssh2
2026-12-16T03:16:41.351160+00:00 srv1 sshd-session[609]: Accepted password for alice from 192.168.3.10 port 48474 ssh2
2026-12-16T03:16:42.090877+00:00 srv1 sudo:    alice : PWD=/home/alice ; USER=root ; COMMAND=/usr/bin/id -u
2026-12-16T03:16:41.707555+00:00 srv1 useradd[616]: new user: name=au2test, UID=1003, GID=1003, home=/home/au2test, shell=/bin/sh, from=none
2026-12-16T03:16:41.739063+00:00 srv1 userdel[621]: delete user 'au2test'
```

Five lines cover the plan's event types:

| Line | Event type in the plan | Read it as |
|---|---|---|
| `Failed password for bob …` | logon, failure | who (`bob`), from where (`192.168.3.10` port 48468), outcome (`Failed`) |
| `Accepted password for alice …` | logon, success | who (`alice`), from where, outcome (`Accepted`) |
| `sudo: alice : … COMMAND=/usr/bin/id -u` | use of `sudo` | who (`alice`), as whom (`USER=root`), in which folder (`PWD`), what she ran (`COMMAND`) |
| `useradd[616]: new user: name=au2test …` | account creation | the new account, its user and group numbers (`UID`, `GID`), home and shell |
| `userdel[621]: delete user 'au2test'` | account deletion | the account removed |

### What happened

Your times differ. The file may also hold older records from the last ten minutes, such as the lab's own setup creating its accounts.

Each `-t` names a **syslog identifier**, the program name a record carries. Several `-t` options are joined by "or". The four programs wrote their own records, so all four event types are there: two kinds of logon, one `sudo`, and an account created and deleted. Each line has the six things AU-3 asks for. The `sudo` line is the richest: who (`alice`), as whom (`USER=root`), where she was (`PWD`) and exactly what she ran (`COMMAND=/usr/bin/id -u`).

The `-o short-iso-precise` format matters for AU-8. The default `short` format prints "Dec 16 03:16:40", with no year and no offset. That is fine on screen and useless when comparing two servers' logs next year. The journal holds the full time either way; the output format decides what your evidence shows.

```quiz
question: "srv1's plan lists 'use of sudo' under AU-2. Which record proves that event type is logged?"
choices:
  - text: "The sudo line with alice, USER=root and COMMAND="
    correct: true
    why: "It is a record of exactly that event type, and it carries who, as whom, and the command."
  - text: "The line where alice's SSH logon was accepted"
    why: "That is a logon, a different event type in the plan's list."
  - text: "/etc/sudoers, which says alice may use sudo"
    why: "That is configuration (who is allowed), not a record that use happened."
```

## Part 2 — Room to keep them (AU-4)

### The idea

Logs thrown away too soon, or never written to disk, fail the plan as surely as logs never written. The journal has two places to keep records, and a size limit that decides how long old ones last.

### How it works

**Where.** `journald.conf`'s `Storage=` setting (`man journald.conf`) chooses where records go:

| Value | Where records go | After a reboot |
|---|---|---|
| `volatile` | memory, under `/run/log/journal` | lost |
| `persistent` | disk, under `/var/log/journal`, creating the folder if needed | kept |
| `auto` (the default) | disk only if `/var/log/journal` already exists, otherwise memory | kept only if the folder existed |

The folder exists on `srv1`, so today the journal happens to persist. An assessor reads "it depends on a folder existing" as luck, not a control. A cleanup that removes the folder silently turns logging volatile.

**How much.** `SystemMaxUse=` caps the space the system journal may use. When it's reached, journald deletes the oldest files. Its default is 10% of the file system, at most 4 GiB (gibibytes). The plan allots 200 megabytes (MB). That number, and how many days of `srv1`'s events fit in it, is the AU-4 decision.

Settings go in a **drop-in** file under `/etc/systemd/journald.conf.d/`. A drop-in wins over the main file and survives package upgrades.

```show
title: "auto, persistent, and the size limit"
text: "Step through where srv1's journal kept its records in two real runs: as the lab starts, with the folder removed, and after Task 2."
simplifies: "Three cases from two throwaway runs of this lab, read with ls -ld, journalctl --disk-usage and journald's own start-up line. journald really keeps many files and deletes whole archived files, oldest first."
scene: {type: table, from: "compliance-controls-audit-events, throwaway runs (ls -ld, journalctl --disk-usage, journald log)"}
tables:
  "where the journal writes":
    columns: [case, /var/log/journal, records go to, journald says]
    rows: []
simulate:
  - caption: "As the lab starts: journald.conf has only the commented defaults (#Storage=auto, #SystemMaxUse=), and /var/log/journal exists, so auto writes to disk. journalctl --disk-usage: 8M."
    tables: {"where the journal writes": {set: [["auto, folder there", exists, "disk", "8M in the file system"]]}}
    mark: {"where the journal writes": {"auto, folder there": ok}}
  - caption: "Remove the folder and restart journald, still on auto: ls finds no /var/log/journal, and the records go to /run/log/journal, in memory. Nothing warns, and the next reboot would lose them."
    tables: {"where the journal writes": {set: [["auto, folder removed", "No such file or directory", "memory: /run/log/journal", "Runtime Journal"]]}}
    mark: {"where the journal writes": {"auto, folder removed": bad}}
  - caption: "After Task 2's drop-in (Storage=persistent, SystemMaxUse=200M) and the restart, journald reports the limit it now enforces: System Journal (/var/log/journal/…) is 8M, max 200M, 191.9M free."
    tables: {"where the journal writes": {set: [["persistent, max 200M", exists, "disk", "max 200M, 191.9M free"]]}}
    mark: {"where the journal writes": {"persistent, max 200M": ok}}
  - caption: "The outcome Task 2 sets up: records on disk by choice, not by luck, and a cap of 200 MB. When the journal reaches it, journald deletes the oldest files, so how many days fit depends on how busy srv1 is."
```

**Predict.** After you write the drop-in, will journald use the new limit straight away?

**Task 2.** Give the journal the plan's storage in a drop-in file, restart journald, and read what it reports:

```bash on:srv1
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/50-ssp.conf <<'EOF'
# AU-4 (system security plan for srv1): keep the journal on disk, up to 200 MB
[Journal]
Storage=persistent
SystemMaxUse=200M
EOF
systemctl restart systemd-journald
systemd-analyze cat-config systemd/journald.conf | grep -v '^#' | grep .
journalctl -b -u systemd-journald --no-pager | tail -3
journalctl --disk-usage
```

| Command | What it does |
|---|---|
| `mkdir -p …journald.conf.d` | creates the drop-in folder (`-p`: no error if it's already there) |
| `cat > …/50-ssp.conf <<'EOF'` … `EOF` | writes the drop-in: the `[Journal]` section with the plan's two settings |
| `systemctl restart systemd-journald` | restarts journald, so it reads its settings again |
| `systemd-analyze cat-config systemd/journald.conf` | prints every file journald reads, in the order it reads them; the `grep`s drop comments and empty lines |
| `journalctl -b -u systemd-journald … \| tail -3` | journald's own messages since this boot (`-b`), last three lines |
| `journalctl --disk-usage` | how much space the journal uses now |

### What happened

`systemd-analyze cat-config` printed the main file and then your drop-in. That is the order journald reads them in, so your two lines win.

Restarting journald made it read them; until then it ran with the old values. That is why the check also looks for journald's own report. The line "System Journal (/var/log/journal/…) is …, max 200M, … free" is journald stating the limit it enforces. It is better evidence than the file alone, because it shows the running service, not just a setting that might not have been loaded.

```quiz
question: "srv1's journal has Storage=auto and /var/log/journal exists. Why does the plan still set persistent?"
choices:
  - text: "With auto, losing the folder silently makes the journal memory-only"
    correct: true
    why: "persistent creates the folder and always writes to disk, so storage no longer depends on a folder someone might remove."
  - text: "auto never writes to disk"
    why: "It does, when /var/log/journal exists, as it does on srv1 today."
  - text: "persistent removes the size limit"
    why: "Size is SystemMaxUse; persistent only chooses disk over memory."
```

## Part 3 — A plain-text copy with UTC times (AU-8)

### The idea

The journal's binary files need `journalctl` to read them. Most log collectors, and the log forwarding taught in the linux-logs and obs-logs modules, read text files. Turning on rsyslog gives a second, independent copy of every authentication event in `/var/log/auth.log`, with time stamps the plan accepts.

### How it works

rsyslog is a systemd service, and on `srv1` it is disabled. Starting it is not enough on its own, because of how Debian wires it up:

1. `rsyslog.service` needs a **socket unit**, `syslog.socket`, the listening point that receives log messages.
2. That socket starts only a service called `syslog.service`.
3. `syslog.service` is an **alias**, another name for `rsyslog.service`, and only `systemctl enable rsyslog` creates it.

So enable it. Enabling also makes it start at every boot, the part an assessor will ask about.

Debian 13's rsyslog writes each line's time in the format of Request for Comments (RFC) 3339, such as `2026-12-16T03:16:41.686914+00:00`. It has the date, the year, a fraction of a second and the offset from UTC, which is what AU-8 asks for. The `+00:00` is there because `srv1`'s clock is set to UTC (`timedatectl`).

The card shows the three units. Each line is a step in how systemd finds the program to start.

```show
title: "start against enable --now"
text: "Step through Task 3 as a real run printed it on srv1: the start that fails, the enable that fixes it, and the test line."
simplifies: "The commands of Task 3 with their real output, from one run; systemctl status is cut to its first three lines, and two long paths to …."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "compliance-controls-audit-events, throwaway run of Task 3 on srv1"}
simulate:
  - caption: "systemctl start fails: rsyslog needs syslog.socket, and that socket starts only a unit called syslog.service, which doesn't exist yet. Status: disabled, inactive (dead)."
    run:
      cmd: systemctl start rsyslog; systemctl status rsyslog --no-pager | head -3
      out: |
        A dependency job for rsyslog.service failed. See 'journalctl -xe' for details.
        ○ rsyslog.service - System Logging Service
             Loaded: loaded (/usr/lib/systemd/system/rsyslog.service; disabled; preset: enabled)
             Active: inactive (dead)
      hl: {"A dependency job for rsyslog.service failed.": bad, "disabled": warn}
  - caption: "enable --now creates the missing alias, syslog.service pointing at rsyslog.service, and the link that starts it at boot, then starts it. Status: enabled, active (running)."
    run:
      cmd: systemctl enable --now rsyslog; systemctl status rsyslog --no-pager | head -3
      out: |
        Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
        Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '…/rsyslog.service'.
        ● rsyslog.service - System Logging Service
             Loaded: loaded (/usr/lib/systemd/system/rsyslog.service; enabled; preset: enabled)
             Active: active (running) since Mon 2026-12-21 12:42:40 UTC; 5ms ago
      hl: {"/etc/systemd/system/syslog.service": ok, "active (running)": ok}
  - caption: "The test message lands in /var/log/auth.log within a second, with an RFC 3339 time stamp: date, year, microseconds and the offset from UTC, +00:00, because srv1's clock is on UTC."
    run:
      cmd: "logger -p authpriv.notice -t assessor 'AU-8 test from the assessor'; sleep 1; tail -n 3 …/auth.log"
      out: "2026-12-21T12:42:42.140761+00:00 srv1 assessor: AU-8 test from the assessor"
      hl: {"+00:00": ok}
```

**Predict.** Run `systemctl start rsyslog` first, before enabling it. What do you expect?

**Task 3.** Make rsyslog start now and at every boot. Then send a test message to the `authpriv` facility and find it in `/var/log/auth.log`:

```bash on:srv1
systemctl start rsyslog; systemctl status rsyslog --no-pager | head -3
systemctl enable --now rsyslog
logger -p authpriv.notice -t assessor "AU-8 test from the assessor"
sleep 1; tail -n 3 /var/log/auth.log
timedatectl | grep 'Time zone'
```

| Command | What it does |
|---|---|
| `systemctl start rsyslog` | tries to start the service now, without enabling it (the Predict) |
| `systemctl status rsyslog --no-pager \| head -3` | the first three lines of its status: name, whether it's enabled, whether it's running |
| `systemctl enable --now rsyslog` | enables it (creates the alias and the boot link) and starts it now (`--now`) |
| `logger -p authpriv.notice -t assessor "…"` | sends a test message: facility `authpriv`, priority `notice` (`-p`), program name `assessor` (`-t`) |
| `sleep 1; tail -n 3 /var/log/auth.log` | waits a second, then shows the last three lines of the file |
| `timedatectl \| grep 'Time zone'` | shows which time zone the clock uses |

The test message's line in `auth.log` reads: time stamp, host, program name, message.

```text
2026-12-16T03:20:12.118306+00:00 srv1 assessor: AU-8 test from the assessor
```

### What happened

`systemctl start` failed with "A dependency job for rsyslog.service failed". The socket couldn't find `syslog.service`, because only `enable` creates that alias. After `enable --now`, rsyslog runs and starts at boot. The `logger` line landed in `auth.log` within a second, with an RFC 3339 time stamp in UTC.

You now have two records of each authentication event, from two programs in two stores. That is also a small step towards AU-9 (protection of audit information): deleting one doesn't delete the other. A truly protected copy lives on another machine, which is the job of a central log collector.

```quiz
question: "An investigator compares srv1's auth.log with a firewall in another country. Why does AU-8 insist on UTC or an offset in every time stamp?"
choices:
  - text: "So times from different clocks and time zones can be lined up exactly"
    correct: true
    why: "With the offset in the record, 03:16+00:00 and 04:16+01:00 are clearly the same moment."
  - text: "Because UTC clocks are more accurate"
    why: "Accuracy comes from synchronizing the clock with the Network Time Protocol (NTP); UTC is about comparing times, not their precision."
  - text: "So the log files sort alphabetically"
    why: "That's a side effect of the format, not the reason the control asks for it."
```

## Summary

- AU-2 decides which events matter. AU-3, AU-4 and AU-8 describe what the system then writes: enough detail, room to keep it, and times that can be compared.
- The plan lists a short set of events on purpose, and says why each one helps an investigation.
- You caused one event of each type in the plan and found a record of each, with type, time, place, source, outcome and identity.
- Fields that journald adds itself can be trusted more than fields that a program supplies.
- You put the journal on disk by an explicit setting with a size limit, and read journald's own report of the limit it enforces.
- A service reads its settings when it starts, so a changed file proves nothing until the running service reports the new value.
- You turned on rsyslog for a second, plain-text copy, with time stamps that carry the offset from UTC.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Event type | A kind of event the plan says must be logged | Four controls that fit together |
| Audit record | The written record of one event; AU-3 lists the six things it must say | Reading a record against AU-3 |
| journald | The systemd logger that stores each message as a record with named fields | Where Linux writes events: the journal and syslog |
| rsyslog | The older logger, which writes messages as lines in text files | Where Linux writes events: the journal and syslog |
| Facility | The kind of program a syslog message came from | Where Linux writes events: the journal and syslog |
| Syslog identifier | The program name that a record carries | Part 1 — Prove the plan's events are recorded (AU-2, AU-3) |
| Persistent storage | Journal files on disk, kept after a reboot | Part 2 — Room to keep them (AU-4) |
| Drop-in | A small settings file that wins over the main one and survives upgrades | Part 2 — Room to keep them (AU-4) |
| Offset | How far a written time is from UTC, which lets times from different systems be compared | Part 3 — A plain-text copy with UTC times (AU-8) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check compliance-controls-audit-events
```

## Security lens

- An intruder with root edits `/var/log/auth.log` to remove their logon. The journal's copy, and better a remote collector's, still has it. Compare the two with `journalctl -t sshd-session` against `grep sshd /var/log/auth.log`.
- Flooding the log with thousands of failed logons can push old records out once `SystemMaxUse` is reached. Watch `journalctl --disk-usage` and the rate of `Failed password` lines.
- A clock moved backwards makes events appear out of order. `timedatectl` and the time service are part of the evidence, not an afterthought.
- Never log secrets. `sudo -S` read alice's password from a pipe, and it appears in no log line here. A script that echoes passwords into `logger` would put them in two stores at once.

## Further consideration

1. The plan's AU-2 list has no entry for changes to `/etc/pam.d`. After the last lab, would you add one, and what on `srv1` could record it without `auditd`?
2. How many days of `srv1`'s events fit in 200 MB? What would you measure to decide, and what should happen when the space runs out (AU-5 asks)?

## Reference

- [NIST SP 800-53 Rev. 5.2.0, AU-2, AU-3, AU-4, AU-8 (OSCAL catalog)](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json): the control statements quoted in Concepts; the AU-2, AU-4 and AU-8 discussions (choosing a subset of events, performance burden, privacy in the trail, running out of storage, time service), quoted in Concepts
- [systemd journal design document (November 2011)](https://docs.google.com/document/pub?id=1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs), written by the systemd developers: the problems with syslog it starts from (unauthenticated messages, free-form data, no time zone, easily edited files), implicit indexing of fields, running rsyslog or syslog-ng side by side (Concepts, journal fold)
- [systemd.journal-fields(7), freedesktop.org](https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html): trusted fields with an underscore "cannot be altered by client code"; fields without it are not validated (Concepts)
- [RFC 3164, The BSD syslog Protocol (August 2001)](https://www.rfc-editor.org/rfc/rfc3164.html): §4.1.2 the TIMESTAMP format; §5.1 the year and time zone problem (Concepts)
- [RFC 5424, The Syslog Protocol (March 2009)](https://www.rfc-editor.org/rfc/rfc5424.html): obsoletes RFC 3164; §6.2.3 TIMESTAMP from RFC 3339; Appendix A.1 the old time stamp lacks year and time zone (Concepts)
- [journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html): `-t`, `--since`, `-b`, `-u`, `-o short-iso-precise` and `verbose`, `--disk-usage` (Parts 1 and 2)
- [systemd.journal-fields(7)](https://manpages.debian.org/trixie/systemd/systemd.journal-fields.7.en.html): the fields of a record (Concepts)
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1): syslog facility and severity numbers, facility 4 and severity 6 in the verbose record (Concepts)
- [journald.conf(5)](https://manpages.debian.org/trixie/systemd/journald.conf.5.en.html): `Storage=` values, `SystemMaxUse=` and its default, `ForwardToSyslog=`, drop-in folders (Part 2)
- [systemd-analyze(1), cat-config](https://manpages.debian.org/trixie/systemd/systemd-analyze.1.en.html): the files a service reads, in order (Part 2)
- [rsyslog.conf(5)](https://manpages.debian.org/trixie/rsyslog/rsyslog.conf.5.en.html) and [rsyslog documentation](https://www.rsyslog.com/doc/): facilities and the `auth,authpriv.*` rule (Concepts, Part 3)
- [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339.html#section-5.6): the date and time format with offset (Part 3)
- [logger(1)](https://manpages.debian.org/trixie/bsdutils/logger.1.en.html): sending a test message to a facility (Part 3)
- [sudo(8)](https://manpages.debian.org/trixie/sudo/sudo.8.en.html): `-S` and `-k` (Part 1)
- [su(1)](https://manpages.debian.org/trixie/util-linux/su.1.en.html): `-` and `-c` (Part 1)
- [auditctl(8)](https://manpages.debian.org/trixie/auditd/auditctl.8.en.html): the kernel audit tool this lab can't run (measured in a lab container, 2026-12-15)
