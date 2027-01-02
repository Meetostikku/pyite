# Where Linux writes down what happened

## Introduction

**What it is, and the problem it solves.** A server that misbehaves rarely tells you why on the screen. Instead, it writes **logs**: short, dated messages from programs, services, and the kernel. "Started nginx." "Out of memory: killed process 4121." "backup failed: no space left on device." When something breaks at three in the morning, the logs show what happened and in what order.

On a current Debian host, three logging layers fit together:

1. At the bottom sits the **kernel ring buffer**, the kernel's small in-memory record of its own recent messages.
2. Above it sits the **journal**, run by `systemd-journald`, which collects messages from the kernel, services, and programs into one structured store.
3. Beside the journal sits the older **syslog** tradition: plain text files in `/var/log`, written by a background service (a **daemon**) such as `rsyslog`.

This reading explains all three layers and the numbers that mark a message's severity and source. It also covers how Linux keeps logs from filling the disk, and a step-by-step method for troubleshooting a slow or failing host. The labs in this module come back to each idea on a running server.

**Where it came from: syslog.** Eric Allman, the author of the Sendmail mail server, is credited as its original inventor and author (Request for Comments (RFC) 3164, [Acknowledgements](https://www.rfc-editor.org/rfc/rfc3164.html)). An early release of Berkeley's Unix, 4.2BSD (its syslog manual page is dated 1983), still shows a link to Sendmail. Its syslog program sits inside Sendmail's source folder, and its settings file is tiny: a single digit for the least serious level to keep, then a file name. The manual page already names a weakness that is still with us, under "bugs": the most urgent levels should be allowed only to privileged programs, and weren't ([4.2BSD syslog(8)](https://minnie.tuhs.org/cgi-bin/utree.pl?file=4.2BSD/usr/man/man8/syslog.8)).

**Then rsyslog.** Linux distributions used a daemon called sysklogd through the 1990s. In 2004 Rainer Gerhards started rsyslog as a fork of it, that is, a separate project grown from a copy of its code. The project's history names what was missing: reliable transport to other machines, and precise, flexible formats for the lines ([History of rsyslog](https://www.rsyslog.com/doc/about/history.html)). It kept the old rule language.

**Then the journal.** The systemd developers Lennart Poettering and Kay Sievers published the journal's design in November 2011 ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)). Why they built it, and what it costs, is told in the first section, "Who writes logs, and where they go".

**Where it's used today.** The journal is where a current Debian server keeps its logs. Since Debian 12, rsyslog is no longer installed by default, and you read the log messages with `journalctl` from the journal's binary files under `/var/log/journal` ([Debian 12 release notes, §5.1.7](https://www.debian.org/releases/bookworm/amd64/release-notes/ch-information.en.html)). Syslog is still a network standard as well: RFC 5424 of March 2009 defines its message format on the standards track, and replaced RFC 3164 ([RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html)). Routers speak it too: the FRRouting (FRR) routers of PYITE's network labs can send their messages to syslog with `log syslog` ([FRR, Basic commands](https://docs.frrouting.org/en/latest/basic.html)).

**Where this lesson fits.** This is the first lesson of the module on logs, performance and troubleshooting. After it, the `logs-journal` series puts the journal and syslog to work on a running server, `logs-reading-audit` and `logs-audit-guest` add the kernel's audit trail, the `logs-performance` series and `logs-reading-monitoring` measure a host's resources, and `logs-troubleshooting` ends the module with tickets to solve.

## Before you start

- `systemd-primer`: Process Identifier (PID) 1, `systemd-journald`, units, and services.
- Basic shell use: running a command, reading a text file, and joining two commands with a pipe.

## Concepts for this lesson

- **Log message**: one dated record of one event, with a time, a source, and some text.
- **Journal**: systemd's structured, indexed log store, where each message is saved with named fields rather than as plain text.
- **Syslog**: the older convention for log messages, covering both a message format and daemons that write messages to text files or send them over the network.
- **Priority** (also called severity): how serious a message is, from 0 (emergency) to 7 (debug).
- **Facility**: which part of the system a message comes from, such as the kernel, mail, or authentication.
- **Kernel ring buffer**: a fixed-size area of kernel memory holding the kernel's recent messages; once full, new messages overwrite the oldest.
- **Rotation**: closing off a log file that has grown or aged, keeping a few old copies, and deleting the oldest so logs never fill the disk.

## Who writes logs, and where they go

**The plain idea.** Many programs have something to report, and one collector takes it all in. On a systemd host, that collector is `systemd-journald`. Programs hand their messages to `journald` without knowing where they end up; `journald` stores them, attaches verified labels, and can pass a copy to anyone else who wants one.

An everyday picture: a company post room. Every department drops its letters into one slot. The clerk stamps each letter with the time and the sender's real office number, files it, and makes copies for anyone on the distribution list. Where the picture stops being true: the clerk keeps every letter, not just those addressed to someone, and checks the sender's real office instead of copying the return address from the envelope.

**Where messages come from.** The systemd-journald.service(8) page lists the sources `journald` collects:

- **The kernel**, through `/dev/kmsg`, which exposes the kernel's ring buffer (covered later in this reading).
- **Syslog messages**, from any program that calls the C library's `syslog()` function or uses the `logger` tool. They write to a local communication endpoint (a **socket**) at `/dev/log`. On the lab image, `/dev/log` links to `/run/systemd/journal/dev-log`, where `journald` listens.
- **The native journal interface**, for programs written to talk to `journald` directly and send their own named fields.
- **Standard output and standard error of services.** Anything a service prints is caught and stored, line by line. A service does not need logging code at all: printing a line (such as with `echo`) from a unit's script is enough.
- **Audit records**, from the kernel's audit subsystem (which tracks security-relevant events), when the audit socket is enabled.

**Why the journal was built.** For about 30 years before the journal, Unix logged through syslog. Syslog is a trusting post room. A program hands the daemon a line of text, and the text says who sent it.

Picture an intruder who has broken into one service on a server. They can write a line that claims to come from the web server Apache, with any process number they like, and syslog files it under that name. Nothing in the line was checked. Its words were free-form too, so a tool reading the logs had to guess at their meaning with fragile text patterns.

The journal's design, published in 2011, put those two problems first on its list: message data "is generally not authenticated", and the data logged "is very free-form". The designers decided to **store every message as named fields, and let the collector add the fields that say who really sent it, read from the kernel, which no program can fake**. That is the split between client and trusted fields described next.

**What it buys, and what it costs.** Keeping fields instead of lines lets the journal index them, so finding one service's entries doesn't mean reading every line. It also keeps kernel, service and program messages in one store, in order, which separate text files can't do. The price is that the store is a binary file: a plain text tool can't read it. The design document answers "can't I have the text files?" with a plain no, and suggests running a syslog daemon such as rsyslog beside the journal when you need them ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)). That is why this lesson has three layers and not one.

<details class="deeper"><summary>Going deeper: what else the 2011 design set out to fix</summary>

The same document lists more complaints about syslog than the two above. Several of them explain a feature you will use in this module:

- **Times were ambiguous.** Traditional lines carry no time zone. Journal entries store the clock time in Coordinated Universal Time (UTC) and also the time since boot, with the boot's own identifier, as the design describes. By the lesson's own reading, that lets entries be ordered within one boot even if the clock is changed.
- **Reading was all or nothing.** Access to a log file was access to every line in it. The journal gives each user a file of their own.
- **Rotation ran on a timer.** Between two runs, a flood of messages could fill the disk. The journal checks its size as its files grow.
- **A noisy program could push out everyone else's messages.** The journal limits how fast one service may log.

One wish was small and practical: the authors wanted the status of a service to show its last few log lines. That is what you see at the bottom of a status report.

</details>

```show
title: "Who really sent this line?"
text: "Step through one forged message, first through a classic syslog daemon, then through journald."
simplifies: "The claim to be Apache with process number 4711 is the design document's own example; the message text is made up. rsyslog's own options and remote logging are left out."
stage:
  nodes:
    intruder: {at: [40, 130], kind: host, label: a broken-in service}
    syslog: {at: [300, 30], kind: server, label: a syslog daemon}
    journald: {at: [300, 230], kind: server, label: journald}
    kernel: {at: [560, 230], kind: server, label: the kernel}
  links: [intruder-syslog, intruder-journald, journald-kernel]
simulate:
  - caption: "Syslog: a process that was broken into sends a line that says it is Apache, with a made-up process number."
    send: [{from: intruder, to: syslog, label: "\"apache[4711]: all is well\"", color: "#c92a2a"}]
  - caption: "The daemon files the line under the name it claims. Nothing was checked, so the forgery reads like any other line (Introducing the Journal, 2011)."
    ports: {syslog:intruder: {text: filed as apache, tone: bad}}
  - caption: "journald: the same process sends the same line. The text becomes the MESSAGE field, and the claimed name a client field."
    send: [{from: intruder, to: journald, label: "\"apache[4711]: all is well\"", color: "#c92a2a"}]
  - caption: "journald asks the kernel who is on the other end of the socket, and adds the answers as trusted fields, starting with an underscore."
    send: [{from: kernel, to: journald, label: "real _PID, _UID, _COMM", color: "#2b8a3e"}]
  - caption: "In the end the forged name sits next to the real sender's process, user and program name, and no client can set an underscore field itself."
    ports: {journald:intruder: {text: real sender, tone: ok}}
```

**Structured, not just text.** A classic syslog entry is one line of text. A journal entry is a set of named **fields**: `MESSAGE=` holds the text, alongside fields such as `PRIORITY=`, `SYSLOG_IDENTIFIER=` (the program's tag), and `_SYSTEMD_UNIT=`.

The systemd.journal-fields(7) page divides fields into two kinds:

- **Client fields** (no leading underscore) come from the program and say whatever it chose to send.
- **Trusted fields** (with a leading underscore) are added by `journald` itself and "cannot be altered by client code".

That split is the point of trusted fields. A program can claim in its message or tag that it is `sshd`. It cannot change `_PID=` (process ID), `_UID=` (user ID), or `_COMM=` (the real program name), because `journald` reads those from the kernel's view of the sending process.

**Why a program can't lie about who it is.** The check happens at the socket. When a program sends a message, the kernel can attach the sender's process, user and group numbers to it, and journald reads those. The sender has no say in them, as it would in the text ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)). Keep the limit in mind: this proves which process sent a message, not that the message is true.

To see both kinds of fields in one record, you can send a test syslog message with `logger` and inspect the stored entry with `journalctl` (you run both commands in `logs-journal-journalctl`):

```console
$ logger -t demo -p user.err "backup failed: no space left"
$ journalctl -o verbose
```

- `logger`: writes a syslog message to `/dev/log`.
  - `-t demo`: sets the tag (`SYSLOG_IDENTIFIER=`) to `demo`.
  - `-p user.err`: sets the facility to `user` and the priority to `err`.
  - `"backup failed: no space left"`: the message text (`MESSAGE=`).
- `journalctl -o verbose`: prints journal entries with `-o verbose` (output format: every stored field on its own line, instead of a single summary line).

On the lab image, that entry looks like this (the cursor and IDs are shortened; yours will differ):

```console
Tue 2026-12-15 17:08:32.933130 UTC [s=b56b9dfd…;i=1389;b=13c7f5bf…]
    _UID=0
    _GID=0
    _BOOT_ID=13c7f5bf807c4262b789a5aa7278005a
    _HOSTNAME=602be541568a
    _TRANSPORT=syslog
    SYSLOG_IDENTIFIER=demo
    PRIORITY=3
    SYSLOG_FACILITY=1
    MESSAGE=backup failed: no space left
    _PID=145
    _COMM=logger
```

The first line shows the timestamp in Coordinated Universal Time (UTC) and an internal cursor (`s=`, `i=`, `b=`) that marks this entry's exact position in the journal. The indented lines are the entry's fields:

| Field | Example value | Set by | Meaning |
|---|---|---|---|
| `MESSAGE` | `backup failed: no space left` | Client | Message text |
| `SYSLOG_IDENTIFIER` | `demo` | Client | Tag the program chose |
| `PRIORITY` | `3` | Client | Error severity (next section) |
| `SYSLOG_FACILITY` | `1` | Client | User facility (next section) |
| `_TRANSPORT` | `syslog` | Trusted | Arrived via the syslog socket |
| `_PID` | `145` | Trusted | Sending process ID |
| `_COMM` | `logger` | Trusted | Real program name |
| `_UID` / `_GID` | `0` / `0` | Trusted | User and group IDs |
| `_BOOT_ID` | `13c7f5bf807c4262b789a5aa7278005a` | Trusted | Boot this message belongs to |
| `_HOSTNAME` | `602be541568a` | Trusted | Host name |

`_TRANSPORT=syslog` shows how the message arrived. The other `_TRANSPORT=` values listed in systemd.journal-fields(7) are `kernel`, `stdout` (a service's output), `journal` (the native interface), `audit`, and `driver` (`journald`'s own messages). `_BOOT_ID=` lets `journalctl -b` (`-b` for current boot) show entries from this boot only.

```mermaid
flowchart LR
  K["kernel<br/>/dev/kmsg"] --> J["systemd-journald"]
  S["syslog() and logger<br/>/dev/log"] --> J
  N["native journal API"] --> J
  O["service stdout and stderr"] --> J
  J --> R["/run/log/journal<br/>(volatile)"]
  J --> V["/var/log/journal<br/>(persistent)"]
  J -.->|"ForwardToSyslog=yes"| SY["a syslog daemon<br/>(rsyslog), if one runs"]
  V --> JC["journalctl"]
```

**Memory or disk.** `journald` can keep the journal in two places. `/run/log/journal` lives in memory and is lost at reboot (**volatile**). `/var/log/journal` lives on disk and survives reboots (**persistent**).

The `Storage=` setting in journald.conf(5) chooses between four modes:

- `volatile`: memory only.
- `persistent`: disk, falling back to memory early in boot or when the disk is not writable.
- `auto`: persistent if `/var/log/journal` exists, volatile otherwise.
- `none`: store nothing.

On the lab image, `/etc/systemd/journald.conf` (whose comments "show the compile time defaults") has `#Storage=auto`, and `/var/log/journal` exists, so the journal is persistent.

`journald` always starts in memory, because `/var` may not be mounted yet early in boot. Per systemd-journald.service(8), `systemd-journal-flush.service` runs `journalctl --flush` (`--flush` tells `journald` to move volatile entries from `/run/log/journal` to `/var/log/journal`) once `/var` is ready. You run `journalctl --flush` by hand in `logs-journal-persistent`. On the lab image, `journald`'s first lines show that handoff: first "Runtime Journal (/run/log/journal/…) is 8M", then "System Journal (/var/log/journal/…) is 8M, max 4G".

**What this trade-off means for you.** Memory costs no disk writes and needs no cleaning up, and the design's own answers mention embedded systems that don't want persistent logging. But a crash is exactly when you want the messages from just before, and memory is what a crash loses. Disk keeps them, though not instantly: the journal is written out every five minutes by default, and at once after a message of critical priority or worse ([journald.conf(5)](https://manpages.debian.org/trixie/systemd/journald.conf.5.en.html)). So after a sudden power cut, the last ordinary lines can still be missing.

**Who may read it.** Journal files belong to the `systemd-journal` group. Per journalctl(1), every user can read their own journal, while root and members of the `systemd-journal`, `adm`, and `wheel` groups "can read all journal files". Adding an operator to `systemd-journal` lets them read every log without giving them root.

```show
title: One message from logger to the journal
text: "A script runs logger -t demo -p user.err 'backup failed: no space left'. Follow the message."
simplifies: One message only, and rsyslog is drawn as running; on the lab image it is installed but disabled until you enable it. The PID 145 is from one measured run.
stage:
  nodes:
    app: {at: [40, 130], icon: "⚙", label: "logger · PID 145"}
    journald: {at: [300, 130], kind: server, label: systemd-journald}
    disk: {at: [560, 30], icon: "🗄", label: /var/log/journal}
    rsyslog: {at: [560, 230], kind: server, label: rsyslog}
  links: [app-journald, journald-disk, journald-rsyslog]
tables:
  "journal entry":
    columns: [field, value, set by]
    rows: []
simulate:
  - caption: logger writes the message to the socket /dev/log. It says it is "demo", priority err, facility user.
    send: [{from: app, to: journald, label: "/dev/log", color: "#1c7ed6"}]
    tables: {"journal entry": {set: [[MESSAGE, "backup failed: no space left", logger], [SYSLOG_IDENTIFIER, demo, logger], [PRIORITY, "3", logger], [SYSLOG_FACILITY, "1", logger]]}}
  - caption: journald adds the trusted fields from the kernel's view of the sender, which the sender can't change.
    ports: {journald:app: {text: "_PID=145 _UID=0", tone: info}}
    tables: {"journal entry": {set: [[_PID, "145", journald], [_COMM, logger, journald], [_TRANSPORT, syslog, journald]]}}
  - caption: journald appends the entry to the journal file on disk, because /var/log/journal exists and Storage=auto.
    send: [{from: journald, to: disk, label: "append", color: "#2b8a3e"}]
    ports: {disk:journald: {text: stored, tone: ok}}
  - caption: With ForwardToSyslog=yes, journald also passes a copy to a syslog daemon, if one is listening.
    send: [{from: journald, to: rsyslog, label: "copy", color: "#868e96"}]
    ports: {rsyslog:journald: {text: "if running", tone: warn}}
```

```quiz
question: "A program sends a syslog message whose text claims it comes from sshd, with the tag `sshd`. Which journal field still tells you which program really sent it?"
choices:
  - text: "SYSLOG_IDENTIFIER"
    why: "The identifier is the tag the program chose, so it says sshd. It has no underscore: the program sets it."
  - text: "_COMM and _PID"
    correct: true
    why: "Fields with a leading underscore are added by journald from the kernel's view of the sender and can't be altered by the program."
  - text: "MESSAGE"
    why: "The message text is whatever the program wrote, which is the claim you are trying to check."
```

## Priorities and facilities

**The plain idea.** Every log message answers two questions: how bad is it, and which part of the system is talking? Syslog answers both with small numbers, and the journal kept them. They come from the syslog protocol in Request for Comments (RFC) 5424, which replaced RFC 3164.

**Priority, or severity.** There are eight levels, and a smaller number means a more serious event. RFC 5424 §6.2.1 defines them; the short names are the ones `journalctl` and `rsyslog` use:

| Number | Name | RFC 5424 meaning |
|---|---|---|
| 0 | `emerg` | Emergency: system is unusable |
| 1 | `alert` | Alert: action must be taken immediately |
| 2 | `crit` | Critical: critical conditions |
| 3 | `err` | Error: error conditions |
| 4 | `warning` | Warning: warning conditions |
| 5 | `notice` | Notice: normal but significant condition |
| 6 | `info` | Informational: informational messages |
| 7 | `debug` | Debug: debug-level messages |

The kernel uses the same eight levels for its own messages, `KERN_EMERG` (0) to `KERN_DEBUG` (7), as listed in syslog(2).

**The levels are opinions.** The standard gives the names and a short meaning, but it can't make two programmers agree on what "critical" is. RFC 5424 says so itself: severities are very subjective, and a receiver shouldn't assume that every sender uses the same definitions ([RFC 5424 §A.3](https://www.rfc-editor.org/rfc/rfc5424.html#appendix-A.3)). You'll feel this when you filter. A search for errors finds what programs *called* errors, so a quiet result is a hint, not proof.

**Facility.** Twenty-four codes name the kind of program that sent the message. The facility is a label, not a guarantee: each program picks its own. These are some of the ones you will meet:

| Code | Name | Used for |
|---|---|---|
| 0 | `kern` | Kernel messages |
| 1 | `user` | User-level messages (the default for `logger`) |
| 3 | `daemon` | System daemons |
| 4 | `auth` | Security and authorization messages |
| 9 | `cron` | The clock daemon |
| 10 | `authpriv` | Private security and authorization messages |
| 16–23 | `local0`–`local7` | Reserved for local use |

**One number for both.** When sent over the network, a syslog message starts with its **Priority value (PRI)** inside angle brackets. RFC 5424 defines it as the facility multiplied by 8, plus the severity:

$$\text{PRI} = \text{facility} \times 8 + \text{severity}$$

Because severity never goes above 7, the two halves never collide. Divide by 8: the whole part is the facility, and the remainder is the severity.

- RFC 5424 example: `local4` (20) at severity `notice` (5) is $20 \times 8 + 5 = 165$, written `<165>`.
- RFC 5424 `su` example: `<34>` splits as $34 = 4 \times 8 + 2$, which is facility 4 (`auth`) and severity 2 (`crit`).
- Earlier example: `user.err` is $1 \times 8 + 3 = 11$. The journal stores the two halves separately as `SYSLOG_FACILITY=1` and `PRIORITY=3`.

**Why such an odd number survived.** When the authors of RFC 5424 compared real syslog senders, they found that almost nothing was common to all of them. Beyond that, messages were not formatted consistently. The one thing everybody agreed on was that a message starts with the priority value in angle brackets. So the new format kept it, and an old receiver can still sort a new message into the right place even if it understands nothing after the closing bracket ([RFC 5424 §A.1](https://www.rfc-editor.org/rfc/rfc5424.html#appendix-A.1)).

**Filtering by priority.** Asking for "errors" means that level and everything more serious. Per journalctl(1), the `-p` option filters by priority (you use this in `logs-journal-journalctl`):

- `journalctl -p err`: shows `err` and every more serious level (`crit`, `alert`, and `emerg`).
- `journalctl -p warning..err`: shows only entries within that range (`warning` and `err`).

`rsyslog`'s selectors in the next section follow the same rule.

An analogy: a hospital's triage color and ward. The color says how urgent the case is; the ward says who looks after it. Where it stops being true: in a hospital someone checks the color, whereas in syslog each program grades itself, so a noisy program may call everything an error.

```show
title: Two messages and a priority filter
text: "Step through two logger calls on a lab host, a notice and an error, then a request for errors only."
simplifies: "From a throwaway run on logs-journal-journalctl's srv1; the PRI numbers are worked out from the formula, as the journal stores facility and priority as two fields."
scene: {type: table, from: "logs-journal-journalctl srv1: logger -t demo, then journalctl -t demo (-p err, -o verbose)"}
tables:
  "journalctl -t demo":
    columns: [message, "facility (SYSLOG_FACILITY)", "severity (PRIORITY)", PRI, "-p err shows?"]
    rows: []
simulate:
  - caption: "logger -p local4.notice writes 'disk check finished'. -o verbose shows the two fields the journal stored: facility 20 (local4) and priority 5 (notice). As one syslog number that is 20 × 8 + 5 = 165."
    tables: {"journalctl -t demo": {set: [["disk check finished", "20 (local4)", "5 (notice)", "165", "…"]]}}
  - caption: "logger -p user.err writes 'backup failed': facility 1 (user), priority 3 (err), PRI 1 × 8 + 3 = 11."
    tables: {"journalctl -t demo": {set: [["backup failed", "1 (user)", "3 (err)", "11", "…"]]}}
  - caption: "journalctl -t demo -p err keeps priority 3 and lower, the more serious levels. It printed only 'backup failed'."
    tables: {"journalctl -t demo": {set: [["disk check finished", "20 (local4)", "5 (notice)", "165", "no"], ["backup failed", "1 (user)", "3 (err)", "11", "yes"]]}}
    mark: {"journalctl -t demo": {"backup failed": ok, "disk check finished": muted}}
  - caption: "Plain journalctl -t demo still prints both lines. A filter changes what you see, not what is stored."
    mark: {"journalctl -t demo": {"disk check finished": info}}
```

```quiz
question: "A syslog message arrives starting with `<38>`. What are its facility and severity?"
choices:
  - text: "Facility 3 (daemon), severity 8"
    why: "Severity only goes up to 7. Divide by 8: the whole part is the facility, the remainder the severity."
  - text: "Facility 4 (auth), severity 6 (info)"
    correct: true
    why: "38 = 4 × 8 + 6: facility 4, authorization messages, at severity 6, informational."
  - text: "Facility 38, severity 0"
    why: "Facilities stop at 23; the PRI number packs facility and severity together."
```

## Syslog files and rsyslog

**The plain idea.** Before the journal, Unix-like systems logged the syslog way: a daemon reads messages from `/dev/log` and writes each to one or more text files based on facility and priority. You read those files with everyday text tools such as `less`, `grep`, and `tail -f` (`-f` follows a file and prints new lines as they are appended). Syslog still matters because many guides, scripts, and monitoring tools expect `/var/log/syslog` or `/var/log/auth.log`, and syslog forwards logs across the network to a central server.

**Why syslog lasted.** RFC 3164, which described the existing practice in 2001, calls simplicity a basic principle of syslog. No arrangement is needed between sender and receiver, and a sender may start before any receiver exists. It also names the need that made syslog travel: people running many machines had no time to visit each one and read its log ([RFC 3164 §1](https://www.rfc-editor.org/rfc/rfc3164.html#section-1)). The same simplicity is the cost. Nothing checks the sender, and nothing confirms delivery.

**rsyslog's rules.** `rsyslog` is the syslog daemon Debian packages. It grew from a copy of an older Linux daemon and kept the old rule language, which is why rules written for much older daemons still look familiar in the file shown below.

The classic rule pairs a **selector** (`facility.priority`) with an **action** (usually a file path). Per rsyslog.conf(5), selectors follow a few simple symbols:

- `facility.priority` matches that priority and every more serious severity.
- `=` before a priority matches only that exact severity.
- `*` matches all facilities or all priorities.
- `none` excludes a facility from a rule.
- `,` lists several facilities for one rule.
- `;` joins selectors on one line, with later ones overriding earlier ones.
- `-` in front of a file name skips syncing to disk after every message.

These are the rules in the lab image's `/etc/rsyslog.conf`:

```text
*.*;auth,authpriv.none		-/var/log/syslog
auth,authpriv.*			/var/log/auth.log
cron.*				-/var/log/cron.log
kern.*				-/var/log/kern.log
mail.*				-/var/log/mail.log
user.*				-/var/log/user.log
*.emerg				:omusrmsg:*
```

Each line pairs its selector on the left with its action on the right:

| Selector | Action | What it does |
|---|---|---|
| `*.*;auth,authpriv.none` | `-/var/log/syslog` | Sends everything except authentication messages to `syslog` (buffered). |
| `auth,authpriv.*` | `/var/log/auth.log` | Sends authentication messages (which may name users and login sources) to `auth.log` only. |
| `cron.*` | `-/var/log/cron.log` | Sends scheduled-job messages to `cron.log`. |
| `kern.*` | `-/var/log/kern.log` | Sends kernel messages to `kern.log`. |
| `mail.*` | `-/var/log/mail.log` | Sends mail messages to `mail.log`. |
| `user.*` | `-/var/log/user.log` | Sends user-level messages to `user.log`. |
| `*.emerg` | `:omusrmsg:*` | Sends emergency messages to every logged-in user's terminal. |

**Debian and the journal.** Debian 12's release notes say "the rsyslog package is no longer needed on most systems" and is no longer installed by default. The journal, "stored in a binary format under `/var/log/journal`", is the log, and `journalctl` reads it. Upstream journald.conf(5) leaves `ForwardToSyslog=` off by default, while Debian ships `/usr/lib/systemd/journald.conf.d/syslog.conf` with `ForwardToSyslog=yes` so any running syslog daemon gets a copy.

**What differs on the lab image.** The lab image has `rsyslog` installed but disabled, so `/var/log/syslog` does not exist until you turn it on.

Running `systemctl start rsyslog` alone fails: `rsyslog` is started through `syslog.socket`, which looks for the name `syslog.service`, an alias created only when you enable the service. Running `systemctl enable --now rsyslog` (`enable` creates the alias and sets the service to start at boot; `--now` starts it immediately) brings it up.

Once `rsyslog` is running, a test message sent with `logger -p user.err` (`-p user.err` sets facility `user` and priority `err`) appears in both `/var/log/syslog` and `/var/log/user.log`, just as the rules above say.

Two lines of the image's `/etc/rsyslog.conf` also differ from a regular Debian host. First, its kernel input module, `imklog`, is commented out: it reads `/proc/kmsg`, which on a lab container is the shared Virtual Machine (VM) kernel log, and proc_kmsg(5) says only one process should read that file.

Second, log files belong to group `root` rather than Debian's `adm`, because the VM's security profile for `rsyslogd` does not let it change a file's group. The `logs-journal-syslog` lab walks through this and forwards messages to a second host.

**Journal or files?** Both see the same messages, so it is a choice of tools. The journal knows the trusted fields, units, and boots, and filters on any of them. Text files work with any text tool or log shipper, and you can read them on a machine without systemd.

```show
title: rsyslog files three messages by selector
text: journald forwards three messages to rsyslog. Watch which files each one lands in.
simplifies: Only three of the image's rules are drawn (syslog, auth.log, user.log); the cron, kern and mail files and the emergency rule are left out.
stage:
  nodes:
    rsyslog: {at: [40, 130], kind: server, label: rsyslog}
    syslog: {at: [420, 20], icon: "📄", label: /var/log/syslog}
    auth: {at: [420, 130], icon: "📄", label: /var/log/auth.log}
    user: {at: [420, 240], icon: "📄", label: /var/log/user.log}
  links: [rsyslog-syslog, rsyslog-auth, rsyslog-user]
tables:
  "messages":
    columns: [message, selector, files]
    rows: []
simulate:
  - caption: "daemon.info: a service started. *.* matches it, auth.none doesn't apply, so it goes to syslog only."
    send: [{from: rsyslog, to: syslog, label: daemon.info, color: "#1c7ed6"}]
    tables: {"messages": {set: [["service started", daemon.info, syslog]]}}
  - caption: "user.err: backup failed. It matches *.* and user.*, so it goes to syslog and user.log."
    send:
      - {from: rsyslog, to: syslog, label: user.err, color: "#e03131"}
      - {from: rsyslog, to: user, label: user.err, color: "#e03131"}
    tables: {"messages": {set: [["backup failed", user.err, "syslog, user.log"]]}}
  - caption: "authpriv.info: a login. auth,authpriv.none removes it from syslog; auth,authpriv.* sends it to auth.log only."
    send: [{from: rsyslog, to: auth, label: authpriv.info, color: "#2b8a3e"}]
    ports: {syslog:rsyslog: {text: "none for auth", tone: warn}}
    tables: {"messages": {set: [["login accepted", authpriv.info, auth.log]]}}
```

```quiz
question: "With the rule `mail.warning  /var/log/mail.warn`, which of these messages are written to that file?"
choices:
  - text: "Only mail messages of priority warning"
    why: "That would need `mail.=warning`. Without the `=`, a priority matches itself and everything more serious."
  - text: "Mail messages of priority warning, err, crit, alert and emerg"
    correct: true
    why: "A selector's priority matches that priority and all higher severities."
  - text: "Mail messages of priority warning, notice, info and debug"
    why: "The direction is the other way: higher severity means a smaller number, and the selector includes those."
```

## The kernel ring buffer

**The plain idea.** The kernel needs to log before any program exists: while finding hardware, before any disk is mounted, and when things go badly wrong. So it keeps its messages in its own memory. The syslog(2) page calls this a "cyclic buffer" that the kernel's `printk()` writes into "regardless of their log level". Once it is full, each new message overwrites the oldest. Nothing in it survives a reboot.

An analogy: a whiteboard by the machine-room door. People write from top to bottom and, at the bottom, start again at the top and wipe the oldest line. Where it stops being true: the kernel never runs out of whiteboard mid-sentence; every message is a whole record.

**Why it can never grow.** The buffer has a fixed size, so the kernel can always log, even when memory is short or no program is running to collect the messages. (That reason is the lesson's own reasoning.) The size is an option chosen when the kernel is built ([syslog(2)](https://man7.org/linux/man-pages/man2/syslog.2.html)). The cost is the forgetting you'll see measured below: a busy machine overwrites its own boot messages.

**Why it stores whole records.** The buffer used to be one stream of characters. When it wrapped, it could cut the oldest message in half, and a reader couldn't tell how much was gone. So it was redesigned as separate records, each with a length, a sequence number, a facility and a priority ([LWN, April 2012](https://lwn.net/Articles/492125/)). Under the new design, whole messages are dropped, and a gap in the sequence numbers tells the reader how many.

<details class="deeper"><summary>Going deeper: how the ring buffer got here</summary>

**The kernel ring buffer.** Early Linux kernels had a buffer of 4096 bytes, and since version 2.4.23 its size has been an option chosen when the kernel is built. The setting that restricts who may read it arrived in Linux 2.6.37 ([syslog(2)](https://man7.org/linux/man-pages/man2/syslog.2.html)). Kay Sievers, who presented the journal's ideas with Lennart Poettering, proposed the change from one stream of characters to separate records ([LWN, April 2012](https://lwn.net/Articles/492125/)).

</details>

**Reading it.** The `dmesg` tool reads and prints the ring buffer. By default, each line starts with seconds since the kernel booted. Common options change how `dmesg` displays or filters the buffer:

| Command | What it does |
|---|---|
| `dmesg` | Prints the whole ring buffer, with timestamps in seconds since kernel boot. |
| `dmesg -T` | Prints human-readable wall-clock timestamps instead of boot seconds (dmesg(1) warns "the timestamp could be inaccurate", such as after a suspend). |
| `dmesg -l err` | Filters (`-l`, level) to show only messages at severity `err`. |
| `dmesg -w` | Waits (`-w`, wait) and prints new kernel messages as they arrive. |

A kernel setting controls who may read the buffer. When `/proc/sys/kernel/dmesg_restrict` is `1`, only processes with the `CAP_SYSLOG` capability (a specific privilege narrower than full root) may read it, per syslog(2). On the lab image it is `1`, and you are root, so `dmesg` works.

**Why restrict reading at all?** Kernel messages describe the inside of the machine: its hardware, its drivers, and sometimes addresses in memory. That is useful to you, and useful to someone looking for a way in. (The syslog(2) page doesn't give a reason; this one is the lesson's own.)

**The journal keeps a copy.** `journald` reads kernel messages from `/dev/kmsg` as they arrive and stores them with `_TRANSPORT=kernel`. Running `journalctl -k` (`-k` for kernel) shows only those kernel entries, for the current boot unless you name another. That makes the journal a better place to look later: the ring buffer forgets old messages when it fills, while a persistent journal saved them when they arrived and keeps them across reboots.

**On the lab containers.** A container has no kernel of its own: it shares the kernel of the VM that runs every lab. So `dmesg` and `journalctl -k` on a lab host show the VM's messages, such as virtual network interfaces (`veth` devices) from other labs being created and removed:

```console
$ dmesg | tail -3
[481891.016065] vethd062c96 (unregistering): left allmulticast mode
[481891.016070] vethd062c96 (unregistering): left promiscuous mode
[481891.016073] docker0: port 4(vethd062c96) entered disabled state
```

- `dmesg | tail -3`: `dmesg` prints the ring buffer, and `|` pipes that output to `tail -3`, which keeps only the last 3 lines.
- `[481891.016065]`: seconds since the VM's kernel booted.
- `vethd062c96` and `docker0`: a container's virtual Ethernet interface being removed from the `docker0` bridge on the shared VM.

One measurement on the lab image showed the buffer forgetting. The VM had been running for about 481,900 seconds (five and a half days), yet the oldest line `dmesg` printed was from second 481,514. Everything earlier had been overwritten by busy labs. On a real server the kernel is the host's own, and the first lines of `dmesg` are its boot.

```show
title: The ring buffer is full and the kernel keeps logging
text: "Step through what dmesg and journalctl -k each still show on a lab host whose VM had been running for hours."
simplifies: "From a throwaway run on logs-journal-journalctl's srv1; each output is cut to a few lines. The kernel is the shared lab VM's, so its messages are about other labs' network interfaces."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-journal-journalctl srv1 (throwaway run): dmesg, journalctl -k, sysctl"}
simulate:
  - caption: "dmesg prints the kernel's ring buffer, oldest line first. The oldest line left is from second 27283 after the VM's kernel started: everything earlier has been written over."
    run:
      cmd: dmesg | head -2
      out: |
        [27283.487137] br-b12fa779af4a: port 5(veth829de4b) entered blocking state
        [27283.487149] br-b12fa779af4a: port 5(veth829de4b) entered forwarding state
      hl: {"[27283.487137]": warn}
  - caption: "The buffer holds 4194 lines, the newest from second 34536. About two hours of messages fit; each new one pushes out the oldest."
    run:
      cmd: dmesg | wc -l; dmesg | tail -1
      out: |
        4194
        [34536.680219] lo: left promiscuous mode
      hl: {"4194": info, "[34536.680219]": info}
  - caption: "journalctl -k shows the kernel messages journald copied as they arrived. This container's journald started at 04:45:16, so its copy begins there: the journal keeps what it read, from the moment it began reading."
    run:
      cmd: journalctl -k --no-pager | head -2
      out: |
        Dec 22 04:45:16 srv1 kernel: veth3e75845: entered allmulticast mode
        Dec 22 04:45:16 srv1 kernel: veth3e75845: entered promiscuous mode
      hl: {"04:45:16": info}
  - caption: "dmesg_restrict is 1, so only processes with CAP_SYSLOG may read the buffer. You are root here, so dmesg works."
    run:
      cmd: sysctl kernel.dmesg_restrict
      out: kernel.dmesg_restrict = 1
      hl: {"= 1": info}
```

```quiz
question: "A server has been up for three weeks. `dmesg` doesn't show the disk errors a colleague saw in the first days. Where should you look?"
choices:
  - text: "Nowhere: the messages are gone"
    why: "They are gone from the ring buffer, which overwrites old messages, but journald copied them as they arrived."
  - text: "The kernel messages stored in the journal"
    correct: true
    why: "journald reads /dev/kmsg as messages arrive and keeps them, so you can read earlier kernel messages for the current boot in the journal."
  - text: "`dmesg` with wall-clock timestamps"
    why: "Changing the time format still reads the same ring buffer, which already overwrote those lines."
```

## Keeping logs from filling the disk

**The plain idea.** Logs only grow. Left alone, a busy log fills the disk, and a full disk breaks things that have nothing to do with logging. Two mechanisms stop that: `logrotate` for text files, and `journald`'s own limits for the journal.

**Two designs for one job.** The two mechanisms differ in *when* they look. logrotate is a program that runs, checks every file, and exits. Between two runs a log can grow without limit. The journal's authors named that gap as a weakness, because someone who can make a program log a lot can use it to fill the disk ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)). So journald checks its limits itself each time a journal file has to grow. What logrotate offers in return is reach: it works on any program's text file, and it can run a command of yours afterwards.

**logrotate.** The logrotate(8) page says it "rotates, compresses, and mails system logs". On the lab image, `logrotate.timer` runs it once a day (`OnCalendar=daily`). Global defaults live in `/etc/logrotate.conf` (`weekly`, `rotate 4`, `create` on the image), and each package adds a rule file in `/etc/logrotate.d`.

The `rsyslog` rule for `/var/log/syslog` and its sibling files uses these options:

- `weekly` and `rotate 4`: rotate once a week, keep four old copies, and delete anything older.
- `compress` and `delaycompress`: compress old copies, but leave the newest old copy (`syslog.1`) plain because a program may still be finishing its last write to it.
- `missingok` and `notifempty`: skip missing or empty files without error.
- `postrotate`: run a script after rotating so the daemon reopens its files.

Each rotation renames `syslog` to `syslog.1`, shifts `syslog.1` to `syslog.2`, compresses older copies, and removes copies past the fourth. Forcing two rotations on the lab image left these files (you configure `logrotate` rules and test rotation in `logs-journal-rotation`):

```console
$ ls /var/log/syslog*
/var/log/syslog  /var/log/syslog.1  /var/log/syslog.2.gz
```

- `ls /var/log/syslog*`: lists every file in `/var/log/` whose name starts with `syslog` (`*` matches any ending).
- `/var/log/syslog` is the active log file, `/var/log/syslog.1` is the previous copy left plain by `delaycompress`, and `/var/log/syslog.2.gz` is the older copy compressed with `gzip`.

**The open-file problem.** Renaming a file does not stop a program writing into it. A program writes to the file handle (open file descriptor) it already holds, not to the name; rename(2) says open file descriptors "are also unaffected". After rotation, `rsyslog` would keep writing into `syslog.1`.

To solve this, the `rsyslog` rule's `postrotate` script sends `rsyslog` the hangup signal (`SIGHUP`). `rsyslog` closes its files and opens them again by name, creating a fresh `syslog`. For programs that cannot reopen files on a signal, `logrotate` offers `copytruncate`: copy the file, then empty the original in place. The logrotate(8) page warns that with `copytruncate`, "some logging data might be lost" between the copy and the truncate.

**The journal's own limits.** `journald` does not need `logrotate`. Per journald.conf(5), `SystemMaxUse=` caps the persistent journal at 10% of the file system and `SystemKeepFree=` keeps 15% free, each at most 4G. Individual files are capped by `SystemMaxFileSize=`, and `journald` deletes the oldest archived files to stay within those limits. On the lab image's 58G file system, 10% would be 5.8G, so the 4G cap applies ("max 4G").

**What a limit throws away.** A size limit protects the disk, not your history. If one service suddenly logs a lot, the oldest entries of *every* service go sooner. journald softens this with a rate limit: by default one service may store 10,000 messages in 30 seconds, and the rest are dropped, with one entry that says how many ([journald.conf(5)](https://manpages.debian.org/trixie/systemd/journald.conf.5.en.html)). When you find such an entry, treat it as a finding of its own. Something was very noisy, and part of its story is missing.

You can also inspect journal space and trim old archived files by hand with `journalctl` (you do both in `logs-journal-persistent`):

- `journalctl --disk-usage`: prints the total disk space currently used by active and archived journal files.
- `journalctl --vacuum-size=`: deletes the oldest archived journal files until the space they use drops below the size you give.
- `journalctl --vacuum-time=`: deletes archived journal files older than the age you give.

Neither touches the file `journald` is writing now. A vacuum is a one-off; the limits above are what keep the journal small from then on.

```show
title: logrotate rotates /var/log/syslog
text: "Step through three forced rotations of /var/log/syslog on a lab host where rsyslog has the file open, as ls -l showed the folder after each."
simplifies: "From a throwaway run on logs-journal-syslog's srv1: logrotate -f stands in for three weeks of the weekly rule, and the rule's other logs (mail.log, auth.log …) are left out."
scene:
  type: tree
  from: "logs-journal-syslog srv1 (throwaway run): logrotate -f -v /etc/logrotate.d/rsyslog, ls -l"
  nodes:
    - {id: varlog, label: "/var/log"}
    - {id: s0, parent: varlog, label: syslog}
    - {id: s1, parent: varlog, label: syslog.1, hidden: true}
    - {id: s2, parent: varlog, label: syslog.2.gz, hidden: true}
    - {id: s3, parent: varlog, label: syslog.3.gz, hidden: true}
    - {id: fd, label: "rsyslogd's descriptor 7"}
simulate:
  - caption: "Before: one file, syslog, 4383 bytes, open for writing in rsyslogd. The rule says rotate 4, weekly, compress, delaycompress, and a postrotate script."
    mark: {s0: {text: "4383 B, being written", tone: info}, fd: {text: "→ /var/log/syslog", tone: info}}
  - caption: "Rotation 1: logrotate renames syslog to syslog.1 (4706 bytes), left plain because of delaycompress. Its postrotate script, rsyslog-rotate, tells rsyslogd to reopen its files by name, so a new syslog appears at once: 298 bytes."
    add: [s1]
    mark: {s1: {text: "4706 B: was syslog", tone: muted}, s0: {text: "298 B: new", tone: ok}, fd: {text: "→ /var/log/syslog", tone: ok}}
  - caption: "Rotation 2: the old syslog.1 moves to syslog.2.gz and is compressed now, 4706 bytes down to 981. The last week's file becomes syslog.1, and rsyslogd starts a new syslog again."
    add: [s2]
    mark: {s2: {text: "981 B: compressed", tone: muted}, s1: {text: "539 B: was syslog", tone: muted}, s0: {text: "298 B: new", tone: ok}}
  - caption: "Rotation 3: every copy moves up a number. rotate 4 keeps four old copies; the fifth, syslog.5.gz, would be deleted, but it doesn't exist yet. rsyslogd never stopped writing: each time it reopened syslog by name."
    add: [s3]
    mark: {s3: {text: "981 B", tone: muted}, s2: {text: "321 B: compressed", tone: muted}, s1: {text: "498 B: was syslog", tone: muted}, s0: {text: "298 B: new", tone: ok}}
```

```quiz
question: "A rotation rule renames `app.log` to `app.log.1` but has no `postrotate` and no `copytruncate`. The app keeps running. Where do its new lines go?"
choices:
  - text: "Into a new app.log"
    why: "Nothing told the app to reopen the file, and nothing created a new one it is writing to."
  - text: "Into app.log.1"
    correct: true
    why: "The app writes to the file it has open; a rename changes the name, not the open file."
  - text: "Nowhere: the writes fail"
    why: "The open file still exists under its new name, so the writes succeed."
```

## A method for troubleshooting a host

**The plain idea.** "The server is slow" or "the service is down" is where you start, not a diagnosis. Under pressure it is tempting to try fixes at random. A method gives you an order: first read what the host recorded, then check each resource in turn so nothing is skipped and nothing is checked twice.

**Why the order matters.** Google's book on Site Reliability Engineering (SRE), its name for running large services, describes troubleshooting as a loop: look at what you can observe, form an idea of the cause, then test that idea. It lists the ways people get stuck.

They look at symptoms that don't matter, hold on to a cause because it was the cause last time, or chase two things that only happened together by chance ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). By the lesson's own reasoning, a fixed order is a guard against all three, because it makes you look before you guess.

An analogy: a mechanic with a checklist. Before taking the engine apart, they check the warning lights (the logs), then inspect each system in turn: fuel, oil, brakes, tires. Where it stops being true: a car's warning lights are wired into sensors. A host's logs only say what its programs chose to write down, so a quiet log is not proof that all is well.

**Start with the logs.** Fix the time window first: when did the problem start, and is it still happening? Then check the journal for that window across four views (you practice these queries in `logs-journal-journalctl` and `logs-troubleshooting`):

- **Errors and worse for this boot** (`journalctl -p err -b`): `-p err` filters to error severity and worse, and `-b` limits results to the current boot, catching clear failures right away.
- **One service** (`journalctl -u nginx`): `-u` selects one systemd unit (here `nginx`), showing both the service's own messages and what systemd recorded about it.
- **Kernel messages** (`journalctl -k`): `-k` shows only kernel entries, where the kernel reports out-of-memory kills, disk errors, and network links going down.
- **The list of boots** (`journalctl --list-boots`): `--list-boots` lists recorded boots with their boot IDs and time ranges, so you can see whether the host rebooted.

On a lab container, the boot list always shows a single boot. The boot ID belongs to the kernel, and the container shares the VM's kernel, so restarting a container is not a new boot. On a real host, each reboot is a new line. A message at the start of the window is a lead; it is not proof until other evidence agrees.

**Then the USE method.** Brendan Gregg's **USE method** (utilization, saturation, and errors) is a structured way to check resources. His rule: "For every resource, check utilization, saturation, and errors." He defines the three as:

- **Utilization**: "the average time that the resource was busy servicing work".
- **Saturation**: "the degree to which the resource has extra work which it can't service, often queued".
- **Errors**: "the count of error events".

The resources are the host's hardware: Central Processing Units (CPUs), memory, storage devices (both input/output (I/O) and capacity), network interfaces, and the controllers and connections between them. Gregg's Linux checklist pairs each resource with standard commands (you run them in `logs-performance-cpu-memory`, `logs-performance-disk-space`, `logs-performance-io`, and `logs-troubleshooting`):

| Resource | Command | What it shows and how options work |
|---|---|---|
| **CPU** | `vmstat 1` | Prints CPU and memory stats once per second (`1` = 1-second interval). The `r` column counts runnable processes waiting for a CPU; compare it against the CPU count for saturation. |
| **Memory** | `free`, `vmstat 1`, `journalctl -k` | `free` shows total, used, free, and available memory. In `vmstat 1`, `si` and `so` show memory swapped in and out per second; `journalctl -k` shows out-of-memory kills. |
| **Storage (I/O)** | `iostat -xz 1` | Prints disk input/output stats every `1` second: `-x` adds extended fields (busy percentage and queued work), and `-z` hides idle devices. |
| **Storage (capacity)** | `df -h` | Reports used and free space on mounted file systems; `-h` prints human-readable sizes (`M`, `G`). |
| **Network interfaces** | `ip -s link` | Lists network interfaces with packet counters; `-s` adds statistics, including interface errors and dropped packets. |
| **All resources (errors)** | `journalctl -p err -b`, `journalctl -k` | Many hardware and driver errors are written down only in the system and kernel logs. |

Gregg is clear about the method's limits. It finds "bottlenecks and errors" and should be "one tool in a larger toolbox". He estimates it "solves about 80% of server issues with 5% of the effort". A program that is slow for reasons inside itself, with every resource idle, needs other methods.

<details class="deeper"><summary>Going deeper: where the USE method came from</summary>

**The USE method.** Gregg thanks his students in performance classes and groups at Sun Microsystems who helped apply it before it had a name, and it was published in 2012 as "Thinking Methodically about Performance". Its main idea is to begin with questions, not with the numbers a tool happens to print. To test how far that goes, he applied it to a machine he knew nothing about, the Apollo Lunar Module's guidance computer, and it led him to the overload alarms that sounded during the Apollo 11 landing ([Gregg, The USE Method](https://www.brendangregg.com/usemethod.html)).

</details>

```mermaid
flowchart TD
  A["Symptom: slow or failing"] --> B["Fix the time window"]
  B --> C["Journal for that window<br/>-p err, -u unit, -k, --list-boots"]
  C --> D{"For each resource:<br/>CPU, memory, disk, network"}
  D --> U["Utilization: how busy?"]
  D --> S["Saturation: work queued?"]
  D --> E["Errors: any counted or logged?"]
  U --> F{"Found a problem?"}
  S --> F
  E --> F
  F -->|"yes"| G["Dig into that resource or service"]
  F -->|"no"| H["Next resource, or another method"]
```

```show
title: Working through a slow web server with a method
text: Users say the web server got slow around 14:00. Follow the method, one check at a time.
simplifies: A made-up incident with one finding per resource, told in words, not real readings; a real check reads numbers from the tools named in the reading.
stage:
  nodes:
    you: {at: [40, 130], icon: "👤", label: you}
    journal: {at: [300, 20], icon: "📄", label: journal}
    cpu: {at: [560, 20], icon: "⚙", label: CPU}
    mem: {at: [560, 130], icon: "▦", label: memory}
    disk: {at: [560, 240], icon: "🗄", label: disk}
  links: [you-journal, you-cpu, you-mem, you-disk]
tables:
  "findings":
    columns: [check, utilization, saturation, errors]
    rows: []
simulate:
  - caption: First the journal for 13:45 onwards. journalctl -p err shows nothing new; -u nginx shows nginx running normally.
    send: [{from: you, to: journal, label: "-p err --since 13:45", color: "#1c7ed6"}]
    tables: {"findings": {set: [[journal, "—", "—", none new]]}}
  - caption: CPU. vmstat shows the processors busy, but few processes waiting to run. Not the bottleneck.
    send: [{from: you, to: cpu, label: vmstat 1, color: "#1c7ed6"}]
    tables: {"findings": {set: [[CPU, busy, low, none]]}}
  - caption: Memory. free shows room left; vmstat shows no swapping; the kernel log has no out-of-memory kills.
    send: [{from: you, to: mem, label: free, color: "#1c7ed6"}]
    tables: {"findings": {set: [[memory, moderate, none, none]]}}
  - caption: Disk. iostat shows the disk busy nearly all the time with requests queued behind it. That is a lead to follow.
    send: [{from: you, to: disk, label: "iostat -xz 1", color: "#e03131"}]
    ports: {disk:you: {text: saturated, tone: warn}}
    tables: {"findings": {set: [[disk, very busy, queued, none]]}}
```

```quiz
question: "In the USE method, a processor busy 100% of the time with no processes waiting to run is:"
choices:
  - text: "High utilization, no saturation"
    correct: true
    why: "Utilization is how busy the resource is; saturation is extra work it can't service yet, such as processes queued to run."
  - text: "Saturated, because it is at 100%"
    why: "Saturation means work is waiting. A fully busy processor with nothing queued is fully utilized, not saturated."
  - text: "An error, because 100% is too much"
    why: "Errors are counted error events, such as failed requests or device errors; a busy resource isn't an error."
```

## Summary

- A Debian host has three logging layers: the kernel ring buffer, the journal that systemd-journald keeps, and the older syslog text files.
- The journal stores each message as named fields. Fields with a leading underscore are added by journald itself, so a program can lie in its text or tag but not about its process, user or program name.
- The journal is volatile in memory or persistent on disk. With the automatic setting it is persistent only if the folder /var/log/journal exists.
- Priorities run from 0 (emergency) to 7 (debug), and a smaller number is more serious. Each program grades its own messages, so a quiet search for errors is a hint, not proof.
- A syslog message carries facility and severity in one number: PRI = facility × 8 + severity.
- The kernel ring buffer has a fixed size, so new messages overwrite the oldest ones. The journal copies kernel messages as they arrive and can keep them across reboots.
- logrotate renames, compresses and deletes old text files, and the program must then reopen its log. journald checks its own size limits each time a journal file has to grow.
- To troubleshoot a host, fix the time window, read the logs for it, then check utilization, saturation and errors for every resource.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Journal | systemd's structured, indexed log store, kept by systemd-journald | Who writes logs, and where they go |
| Trusted field | A journal field with a leading underscore, added by journald and not changeable by the program | Who writes logs, and where they go |
| Volatile journal | A journal kept in memory and lost at reboot | Who writes logs, and where they go |
| Persistent journal | A journal kept on disk, which survives reboots | Who writes logs, and where they go |
| Priority (severity) | How serious a message is, from 0 to 7 | Priorities and facilities |
| Facility | A code for the kind of program that sent the message | Priorities and facilities |
| PRI | The number that starts a syslog message on the network: facility × 8 + severity | Priorities and facilities |
| Selector | The facility and priority part of an rsyslog rule, which picks the messages | Syslog files and rsyslog |
| Kernel ring buffer | A fixed-size area of kernel memory for the kernel's recent messages; new ones overwrite the oldest | The kernel ring buffer |
| Rotation | Closing off a log file, keeping a few old copies and deleting the oldest | Keeping logs from filling the disk |
| Vacuum | A one-off deletion of the oldest archived journal files | Keeping logs from filling the disk |
| USE method | Checking utilization, saturation and errors for every resource | A method for troubleshooting a host |

## Check your understanding

1. A colleague deletes `/var/log/journal` to "clean up". What changes about logging on that host after the next reboot, with `Storage=auto`?

   <details class="deeper"><summary>Answer</summary>

   With `auto`, the journal is persistent only if `/var/log/journal` exists. Without it, `journald` keeps the journal in `/run/log/journal` in memory, so every reboot loses the logs of the boot before.

   </details>

2. A message carries `PRI` 86. Which facility and severity is that, and would `rsyslog`'s `auth,authpriv.*` rule file it?

   <details class="deeper"><summary>Answer</summary>

   86 = 10 × 8 + 6: facility 10 (`authpriv`), severity 6 (`info`). `authpriv.*` matches every priority of that facility, so yes, it goes to `auth.log`, and the first rule's `authpriv.none` keeps it out of `/var/log/syslog`.

   </details>

3. Why do `dmesg` on a lab container and `dmesg` on your own laptop show such different things?

   <details class="deeper"><summary>Answer</summary>

   A container has no kernel of its own. The lab container shares the kernel of the VM that runs every lab, so it shows that VM's ring buffer, full of interfaces of other labs; your laptop shows its own kernel's messages.

   </details>

4. A log is rotated with `copytruncate`. Why might a few lines be missing from both the old copy and the new file?

   <details class="deeper"><summary>Answer</summary>

   Lines the program writes after the copy is taken but before the original is emptied end up in neither: they were too late for the copy and are cut off by the truncate. The logrotate page warns of exactly this.

   </details>

5. Your journal search for the time a service failed shows nothing at priority `err` or worse. Name two reasons that does not clear the host.

   <details class="deeper"><summary>Answer</summary>

   Programs grade their own messages, so a real failure may be logged at `warning` or `info`, or not at all. Also, a resource problem such as a saturated disk often logs nothing. That is why the method goes on to check utilization, saturation, and errors for each resource.

   </details>

## Where you'll see this

- `logs-journal`: the series on the journal and syslog:
  - `logs-journal-journalctl`: `journalctl` by unit, priority, time, and boot, following the journal, and JavaScript Object Notation (JSON) output.
  - `logs-journal-persistent`: a persistent journal and its size limits.
  - `logs-journal-syslog`: `rsyslog`, `logger`, and forwarding messages to `ws1`.
  - `logs-journal-rotation`: `logrotate` rules and rotating a log a program still has open.
- `logs-performance`: the series on performance and resources:
  - `logs-performance-cpu-memory`: load average, `top`, `vmstat`, `free`, and the out-of-memory killer.
  - `logs-performance-disk-space`: `df`, `du`, and the deleted file still held open.
  - `logs-performance-io`: `iostat` and `pidstat`.
- `logs-troubleshooting`: tickets with hidden faults on a slow and failing server, worked with a triage method.

## Reference

- systemd developers, ["Introducing the Journal"](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub), design document, 18 November 2011: syslog around for about 30 years, message data not authenticated (the Apache example), free-form data, trusted underscore fields clients can't set (the list of syslog's problems, and the fields section); its authors Lennart Poettering and Kay Sievers named by [LWN, 18 November 2011](https://lwn.net/Articles/468049/)
- C. Lonvick, [RFC 3164, "The BSD syslog Protocol"](https://www.rfc-editor.org/rfc/rfc3164.html), August 2001: Eric Allman as the original inventor and author of the syslog daemon and protocol (Acknowledgements), little uniformity in message content (section 1)
- [systemd-journald.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html): the sources journald collects from, structured and indexed journals, `/run/log/journal` against `/var/log/journal`, the flush by `systemd-journal-flush.service`, deleting the oldest archived files, the `systemd-journal` group.
- [journald.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html): `Storage=` values, `SystemMaxUse=` 10% and `SystemKeepFree=` 15% capped at 4G, `SystemMaxFileSize=`, `ForwardToSyslog=` off upstream.
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-p` levels and ranges, `-k`, `-b`, `--list-boots`, `-u`, `-o verbose`, `--disk-usage` and vacuuming, who may read all journal files.
- [systemd.journal-fields(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html): `MESSAGE=`, `PRIORITY=`, `SYSLOG_FACILITY=`, `SYSLOG_IDENTIFIER=`, trusted fields with a leading underscore, `_TRANSPORT=` values, `_BOOT_ID=`.
- [RFC 5424, The Syslog Protocol](https://www.rfc-editor.org/rfc/rfc5424.html), March 2009, standards track (Introduction): §6.2.1 facility and severity tables and the PRI formula with the `<165>` example; §6.5 example with `<34>`; obsoletes RFC 3164.
- [syslog(2)](https://man7.org/linux/man-pages/man2/syslog.2.html): the kernel's cyclic log buffer, kernel log levels 0 to 7, `dmesg_restrict` and `CAP_SYSLOG`.
- [dmesg(1)](https://man7.org/linux/man-pages/man1/dmesg.1.html): reading the kernel ring buffer, `-T` and its inaccurate timestamps, `-l`, `-w`.
- [rsyslog.conf(5), Debian 13](https://manpages.debian.org/trixie/rsyslog/rsyslog.conf.5.en.html): selectors, facility and priority keywords, `*`, `none`, `=`, `;`, the `-` prefix.
- [logrotate(8)](https://man7.org/linux/man-pages/man8/logrotate.8.html): rotating, compressing and removing logs, `rotate`, `compress`, `delaycompress`, `missingok`, `notifempty`, `create`, `postrotate`, `copytruncate` and its data loss, `logrotate.timer`.
- [FRR, Basic commands](https://docs.frrouting.org/en/latest/basic.html): `log syslog`, FRR logging to syslog (Introduction).
- [proc_kmsg(5)](https://man7.org/linux/man-pages/man5/proc_kmsg.5.html): only one process should read `/proc/kmsg`.
- [rename(2)](https://man7.org/linux/man-pages/man2/rename.2.html): open file descriptors are unaffected by a rename.
- [Debian 12 release notes, §5.1.7 Changes to system logging](https://www.debian.org/releases/bookworm/amd64/release-notes/ch-information.en.html): rsyslog no longer needed on most systems or installed by default; the journal in binary format under `/var/log/journal` (Introduction).
- [Brendan Gregg, The USE Method](https://www.brendangregg.com/usemethod.html): utilization, saturation and errors, the resource list, its limits.
- [Brendan Gregg, USE Method: Linux Performance Checklist](https://www.brendangregg.com/USEmethod/use-linux.html): the tool for each resource and check.
- [logger(1)](https://man7.org/linux/man-pages/man1/logger.1.html): `-t` tag and `-p` facility.priority.
- [vmstat(8)](https://man7.org/linux/man-pages/man8/vmstat.8.html) and [free(1)](https://man7.org/linux/man-pages/man1/free.1.html): the delay argument, the `r`, `si` and `so` columns, available memory.
- [iostat(1)](https://man7.org/linux/man-pages/man1/iostat.1.html): `-x` extended statistics, `-z` omits devices with no activity.
- [df(1)](https://man7.org/linux/man-pages/man1/df.1.html) and [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html): `-h` human-readable sizes; `-s` statistics.
- J. Corbet, LWN: ["Toward more reliable logging"](https://lwn.net/Articles/492125/), 13 April 2012: Kay Sievers's change of the kernel's buffer from a stream of characters to records.
- [4.2BSD syslog(8)](https://minnie.tuhs.org/cgi-bin/utree.pl?file=4.2BSD/usr/man/man8/syslog.8), Unix Tree: the first settings file, one digit and a file name, and its "bugs" section.
- C. Lonvick, [RFC 3164, Acknowledgements](https://www.rfc-editor.org/rfc/rfc3164.html): Eric Allman as the original inventor and author of syslog.
- [rsyslog, History](https://www.rsyslog.com/doc/about/history.html) and [Origins](https://www.rsyslog.com/doc/about/origins.html): sysklogd in the 1990s, the fork of 2004 and its reasons; R. Gerhards, ["Why does the world need another syslogd?"](https://rainer.gerhards.net/2007/08/why-doesworld-need-another-syslogd.html), 2007: the fork from sysklogd, by its author.
- [journald.conf(5), Debian 13](https://manpages.debian.org/trixie/systemd/journald.conf.5.en.html): writing to disk every five minutes, limits checked as files grow, the rate limit of 10,000 messages in 30 seconds.
- [Google SRE book, chapter 12: Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/): the loop of observing, guessing and testing, and the common pitfalls.
- Measured on the lab image (Debian 13.8, systemd 257.13, rsyslog 8.2504, logrotate 3.22): `#Storage=auto` in journald.conf and `/var/log/journal` present; Debian's `ForwardToSyslog=yes` drop-in; `/dev/log` linked to journald's socket; the verbose entry above; "max 4G" on a 58G file system; rsyslog disabled, `start` failing on `syslog.socket` until `enable --now`; the `/etc/rsyslog.conf` rules; `dmesg_restrict` 1; the VM's ring buffer starting at second 481,514; `imklog` commented out and file group `root` in the image's rsyslog.conf; one boot in `--list-boots`; two forced rotations giving `syslog`, `syslog.1`, `syslog.2.gz`; `logrotate.timer` daily.
