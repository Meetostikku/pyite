# Services troubleshooting

## Introduction

**What it is, and the problem it solves.** Troubleshooting a service is not guessing at fixes. systemd keeps a record of almost everything it does: what it started, when, what the program said, how it ended and who asked. Your job is to read that record in a sensible order until it tells you where to look. Then you change one thing and prove the change from the user's side.

So why insist on reading before acting? Because restarting a service replaces the state you wanted to read with a new one, and the evidence goes with it. Reading costs a minute and changes nothing. (This is the lesson's own advice, not a quotation.)

**Where it came from.** That record wasn't always there. On older systems, the main evidence of how a service started was a line on the screen during boot, marked as passed or failed, and as boots became faster those lines flew past unread.

In 2010 Lennart Poettering, one of systemd's authors, gave this as the reason systemd remembers the outcome for every service: whether it started, exited with an error, ran out of time or ended abnormally, at boot or later ([Poettering, "systemd for Administrators, Part 1"](http://0pointer.de/blog/projects/systemd-for-admins-1.html)). You can ask days later what happened.

Poettering and Kay Sievers proposed the journal, the log that holds much of that record, in November 2011. Its storage format was argued over right away; the LWN article describes it as clearly binary ([LWN, "That newfangled Journal thing"](https://lwn.net/Articles/468381/)).

**Where this lab fits.** This is the last lab of the module. It puts `systemd-units-services`, `systemd-units-unit-files` and `systemd-units-timers` to work on three tickets from the office, with faults hidden for you to find. Concepts gives you a method and the tools to read; each ticket is then yours to work.

## Before you start

This lab puts three earlier labs to work. Finish them first. From each one, you need:

- `systemd-units-services`: `systemctl status`, `start`, `enable`, unit states.
- `systemd-units-unit-files`: `[Unit]`, `[Service]` and `[Install]`, `User=`, `Restart=`, drop-ins.
- `systemd-units-timers`: timers, `OnCalendar=`, `systemctl list-timers`.

`systemd-primer` explains units, dependencies and jobs from the ground up, if any of those words feel shaky.

## Scenario

You look after `srv1`, the office server, and three tickets are waiting:

1. **Ticket 1, accounts:** "No invoices have come out since the server was set up. The new invoice service, `invoiced`, was installed and enabled yesterday."
2. **Ticket 2, the warehouse:** "Every morning the order queue has stopped moving. We start `queue-worker` again by hand at eight and it runs fine all day."
3. **Ticket 3, the database team:** "There is no database backup in `/var/backups/db`, ever. The backup timer `db-backup.timer` was set up for 01:00 every night."

Every program in this lab is a small script the lab wrote (in `/usr/local/bin` and `/usr/local/sbin`), with its unit file in `/etc/systemd/system`. Fix each ticket so that it stays fixed after a restart of the service, the next night and the next boot, without changing what the service is for.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a container, not a whole computer. systemd really runs as process 1 inside it, so the units, the jobs, the journal and every command in this lab are real. What the container can't do is boot: it shares the kernel of the lab's virtual machine and has no boot of its own.
>
> So "after the next boot" here means after `systemctl daemon-reload` and a restart of the unit. The unit files and drop-ins you change are the same ones a real boot reads.
>
> The lab also can't make you wait for a night or a morning. When `srv1` starts, its set-up plays out what the tickets describe straight away, so the times in the journal are from when the lab started, not from the night. The programs are short scripts standing in for real services, but systemd treats them exactly as it would any other.

## Concepts for this lab

### A method for a service ticket

Think of it as a doctor's routine: ask what hurts, check the vital signs, read the notes, and only then treat. Each step below is one question, with the command that answers it.

1. **Restate the symptom as a question about one unit.** "No invoices" becomes "is `invoiced.service` running, and if not, why not?". "Dead every morning" becomes "when did `queue-worker.service` stop, and what stopped it?".
2. **Ask systemd for the unit's state:** `systemctl status UNIT`. Read the state, the result and how the main process ended before anything else.
3. **Read the unit's own history:** `journalctl -u UNIT`. What the program printed sits there next to what systemd did with it.
4. **Widen the time window, not the unit.** If the unit's history says it was stopped, look at the whole journal around that moment: `journalctl --since "…" --until "…"`. Something else happened then.
5. **Read the unit as systemd sees it.** A unit can be changed by **drop-ins**: small `.conf` files in a folder named after the unit (`UNIT.d/`), each overriding a few settings. `systemctl cat UNIT` prints the unit file and every drop-in, in the order they apply. `systemctl show -p Setting UNIT` prints the value one setting ends up with.
6. **Reproduce before you fix** when you can: start the unit, run the job, and watch the same failure happen.
7. **Change one thing, then prove it** the way the ticket's users would see it: a heartbeat file, a backup that appears, a worker still running after the job that used to stop it.

### Reading systemctl status

`systemctl status` is the first screen you read for any service. Here is a healthy one, `cron`, for comparison:

```text
● cron.service - Regular background program processing daemon
     Loaded: loaded (/usr/lib/systemd/system/cron.service; enabled; preset: enabled)
     Active: active (running) since Tue 2026-12-15 16:46:10 UTC; 51s ago
   Main PID: 102 (cron)
      Tasks: 1 (limit: 4295)
     CGroup: /system.slice/cron.service
             └─102 /usr/sbin/cron -f
```

Read it top to bottom. The first line names the unit and its description. `Loaded:` says which file systemd read and that the service is enabled, so it starts at boot. `Active:` says it has been running for 51 seconds. `Main PID:` gives the process identifier (PID) of its main process, 102. `CGroup:` lists every process in the service's control group, the kernel's grouping of a service's processes; here that is just process 102.

The table says what each line answers, and the values you will meet when things go wrong:

| Line | Question it answers | Values to know |
|---|---|---|
| the dot | the short verdict | `●` green active, `○` inactive, `×` failed |
| `Loaded:` | did systemd read a unit file, which one, and will it start at boot? | `loaded`, `not-found`, `masked`; `enabled` or `disabled` |
| `Active:` | what is it doing now, and since when? | `active (running)`, `active (exited)`, `inactive (dead)`, `activating (auto-restart)`, `failed` |
| `(Result: …)` | how the last run ended, when it didn't end well | `exit-code`, `signal`, `timeout`, `core-dump`, `oom-kill`, `start-limit-hit` |
| `Process:` / `Main PID:` | how the main process ended | `code=exited, status=1/FAILURE`, `code=killed, signal=TERM` |
| `CGroup:` | every process the unit owns right now | |

`(Result: …)` is not a line of its own: it appears on the `Active:` line, after the state, when the last run went wrong.

**Exit statuses.** When a program ends by itself, it hands back a number, its exit status. `0` means success. The program chooses any other number, and `1` usually just means "something went wrong": the program's own message, in the journal, says what. systemd has a few numbers of its own, for when it fails before the program even runs. Two examples are 203 (`EXEC`, the program couldn't be started) and 217 (`USER`, the user in `User=` couldn't be found). systemd.exec(5) lists them all under "Process exit codes".

Those numbers are high for a reason. The Linux Standard Base (LSB), a shared specification for Linux systems, suggests reserving exit codes from 200 upward for implementations, such as a service manager, and systemd put its own there (systemd.exec(5)). The codes appear at a particular moment: the new process already exists, but your program hasn't been loaded into it yet (systemd.exec(5)). That makes the number itself a clue to *where* to look: a code from 200 upward comes from systemd's own set-up, a small one from the program.

**Signals.** `code=killed` means the process didn't exit by itself: a signal ended it. A signal is a short message the kernel delivers to a process, such as `TERM` ("please stop"). The journal says who sent it.

The card follows one start of a service and shows where each step leaves its trace.

```show
title: "Where each part of a service start is written down"
text: "Step through one start of a service and the record each step leaves."
simplifies: "One start of one service; dependencies, drop-ins and restarts are left out."
stage:
  nodes:
    you: {at: [40, 130], icon: "⌨", label: "systemctl start"}
    pid1: {at: [230, 130], icon: "①", label: "systemd"}
    proc: {at: [430, 130], icon: "⚙", label: "the service's process"}
    journal: {at: [330, 260], icon: "📜", label: "journal"}
  links:
    - you-pid1
    - pid1-proc
    - pid1-journal
    - proc-journal
tables:
  "where to read it":
    columns: [what happened, where you see it]
    rows: []
simulate:
  - caption: "systemctl asks systemd to start the unit. systemd reads the unit file and its drop-ins: systemctl cat shows exactly what it read."
    send: [{from: you, to: pid1, label: "start job", color: "#1c7ed6"}]
    tables: {"where to read it": {set: [["the unit as systemd read it", "systemctl cat UNIT"]]}}
  - caption: "systemd sets up the process (its user, folders, limits) and runs ExecStart. A failure here gets one of systemd's own exit codes."
    send: [{from: pid1, to: proc, label: "fork + exec", color: "#1c7ed6"}]
    tables: {"where to read it": {set: [["the setup and the start", "journalctl -u UNIT (systemd[1] lines)"]]}}
  - caption: "The program writes to standard output and standard error. systemd passes both to the journal, tagged with the unit."
    send: [{from: proc, to: journal, label: "its messages", color: "#2b8a3e"}]
    tables: {"where to read it": {set: [["what the program said", "journalctl -u UNIT (program lines)"]]}}
  - caption: "When the process ends, systemd records how (an exit status or a signal) and the unit's result, and logs that too."
    send: [{from: pid1, to: journal, label: "exit status, result", color: "#c92a2a"}]
    tables: {"where to read it": {set: [["how it ended", "systemctl status UNIT, systemctl show -p Result"]]}}
  - caption: "The table now holds four places, one per part of the start. When a service misbehaves, read them in the method's order: status first, then the unit's journal, then the unit as systemd read it."
```

### The journal: questions it answers

The journal is systemd's log. Every service's output and every message from systemd itself land there, each line tagged with the unit it belongs to. `journalctl` reads it; its options pick which lines you see.

| Question | Command |
|---|---|
| what did this unit and its program say, most recent last? | `journalctl -u UNIT --no-pager` |
| what happened on the whole server in a time window? | `journalctl --since "2026-12-15 16:45" --until "2026-12-15 16:46"` |
| only the errors since boot? | `journalctl -b -p err` |
| the end of the log, with explanations where systemd has them | `journalctl -xe` |

The options, one by one (journalctl(1)):

- `-u UNIT`: only lines about this unit, from the program and from systemd.
- `--no-pager`: print straight to the terminal instead of through a scrolling viewer.
- `--since` and `--until`: only lines between two times.
- `-b`: only lines since the current boot. In this container, that means since the container started.
- `-p err`: only lines of priority "error" or more serious.
- `-x`: add an explanation from systemd's message catalog under the lines that have one. `-e`: jump to the end of the log.

**Why one log for everything?** A service's story has at least two narrators, the program and the service manager. When each writes to its own file, you have to match them up by hand. Because the journal belongs to systemd, it can capture what every service prints, check where many messages came from and attach extra facts to them. It's also why the status command can show a service's last few lines ([LWN, "That newfangled Journal thing"](https://lwn.net/Articles/468381/)). The entries are indexed by those facts, which is what makes a question like "only this unit" possible ([Poettering, Part XVII](http://0pointer.de/blog/projects/journalctl.html)).

The trade-off: the log is stored in a binary format, not as plain text, so you need its own reader to see it.

Each line starts with the time, the host and the process that wrote it, with its PID in square brackets. `systemd[1]` is systemd itself, always PID 1. `invoiced[235]` is the program. That tells you at once whether a message is *about* the program or *from* it.

### Timers: when, and what

A timer is two units working together. The `.timer` knows *when*; the unit it starts knows *what*. By default a timer starts the service with the same name: `backup.timer` starts `backup.service`. `systemctl status TIMER` prints that unit on its `Triggers:` line (systemd.timer(5)).

`systemctl list-timers --all` gives every timer's next and last run in one table. `--all` includes timers that aren't currently running, which the plain command leaves out. A dash means "none":

```text
NEXT                            LEFT LAST PASSED UNIT                         ACTIVATES
Wed 2026-12-16 00:00:00 UTC       7h -         - dpkg-db-backup.timer         dpkg-db-backup.service
```

Read it left to right. `NEXT` is when the timer fires next, and `LEFT` is how long until then: 7 hours. `LAST` and `PASSED` are when it last fired and how long ago; here both are dashes, so it hasn't fired yet. `UNIT` is the timer, and `ACTIVATES` is the unit it starts when it fires.

Two more facts help with a timer that never fires. First, `systemd-analyze calendar "*-*-* 01:00:00"` checks a schedule expression and prints the next time it matches. If it prints a time, the schedule is written correctly. Second, a timer that is `inactive` has no next run at all, whatever its schedule says: only a started timer is waiting.

## How to work a ticket

For each ticket:

1. Write down the symptom as a question about one unit.
2. Gather evidence with the method above, until you can say what the cause is.
3. Fix it in the place that will survive a restart: a unit file or drop-in in `/etc/systemd/system`, or a file's settings. A one-off command alone doesn't count.
4. Run `systemctl daemon-reload` after editing a unit, so systemd reads your change.
5. Confirm the fix the way the ticket's users would see it.

The **Tests** panel has three helpers: **Is systemd happy on srv1?**, **srv1's timers** and **The last 20 lines of srv1's journal**.

## Part 1 — Ticket 1: invoiced

Start where the user's complaint points: the unit they named.

```bash on:srv1
systemctl status invoiced --no-pager
```

- `status` prints the unit's state and its last few journal lines.
- `invoiced` is the unit. With no type after the name, `systemctl` assumes `.service`.
- `--no-pager` prints everything at once instead of in a scrolling viewer.

Read the output with the status table from Concepts: the dot, then `Loaded:`, `Active:` with any `(Result: …)`, then how the main process ended.

Questions to answer before you change anything:

- What state is it in, and what was the result of its last run?
- Did the program get as far as running, or did systemd fail before it? Which line of `status` tells you?
- What did the program itself say? Look for lines tagged `invoiced[…]`, not `systemd[1]`, in `journalctl -u invoiced`.
- Which user does it run as, and what does it need to read or write to work? `systemctl cat invoiced` and the script itself (`cat /usr/local/bin/invoiced`) tell you.
- Could that user do what the program tried? `runuser -u USER -- COMMAND` runs one command as that user, so you can try it yourself. `-u USER` names the user; everything after `--` is the command to run (runuser(1)).

A service can be set to restart itself when it fails, with `Restart=` in its unit file. That helps with a problem that goes away on its own. The card shows what happens when it doesn't.

```show
title: "A restart policy: how systemd responds to a failed start"
text: "Step through a service with Restart=on-failure failing again and again."
simplifies: "The exact timing of the restart limit is left out; see StartLimitIntervalSec= and StartLimitBurst= in systemd.unit(5)."
stage:
  nodes:
    pid1: {at: [60, 130], icon: "①", label: "systemd"}
    svc: {at: [320, 130], icon: "⚙", label: "a service"}
  links:
    - pid1-svc
start:
  ports:
    svc:pid1: {text: "inactive", tone: muted}
simulate:
  - caption: "systemd starts the service. Its process exits with a non-zero status, so the run counts as a failure."
    send: [{from: pid1, to: svc, label: "start"}, {from: svc, to: pid1, label: "exit 1", color: "#c92a2a", at: 0.7}]
    ports: {svc:pid1: {text: "auto-restart", tone: warn}}
  - caption: "Restart=on-failure tells systemd to try again after RestartSec=. Each try is logged with a restart counter."
    send: [{from: pid1, to: svc, label: "start again"}, {from: svc, to: pid1, label: "exit 1", color: "#c92a2a", at: 0.7}]
  - caption: "Restarting can't fix a cause that doesn't change. Too many failed starts in a short time and systemd gives up: the unit is failed until someone acts."
    ports: {svc:pid1: {text: "failed", tone: bad}}
```

<!-- leak-ok: reset-failed -->

**Task 1.** Get `invoiced` running, as the user its unit names, so that it writes `/var/lib/invoiced/heartbeat` every few seconds. A unit that systemd gave up on may need `systemctl reset-failed invoiced` before it will start again: `reset-failed` clears the failed state and the count of failed starts (systemctl(1)).

Confirm as accounts would see it:

```bash on:srv1
systemctl status invoiced --no-pager
cat /var/lib/invoiced/heartbeat; sleep 6; cat /var/lib/invoiced/heartbeat
```

The second line runs three commands one after another (`;` separates them): print the heartbeat file, wait six seconds, print it again.

**What you should see.** `status` shows a green dot and `Active: active (running)`, with a `Main PID:` that stays the same if you run it again. The two `cat` commands each print one number, and the second is larger. The script writes `date +%s` into the file, the number of seconds since 1 January 1970 (date(1)). A larger second number means the service wrote a fresh heartbeat while you waited, so it is doing its work, not just sitting there.

To see which user it runs as, `systemctl show -P MainPID invoiced` prints the main PID and `ps -o user= -p PID` prints that process's owner.

## Part 2 — Ticket 2: queue-worker

The warehouse says the worker runs all day and is dead every morning. Something happens at night.

```bash on:srv1
systemctl status queue-worker --no-pager
journalctl -u queue-worker --no-pager | tail -20
```

The first line is the same `status` as in Part 1. The second prints this unit's journal and passes it to `tail -20`, which keeps only the last 20 lines: the most recent events, including how the last run ended.

Questions to answer:

- How did the main process end: did it exit by itself, or was it killed? With which signal?
- Did systemd write `Stopping queue-worker.service…`? That line means a **stop job**: something asked systemd to stop the unit, rather than the program dying on its own.
- What else ran at that exact time? Take the time of the stop from the journal and look at the whole journal for that minute.
- What runs at night on this server? `systemctl list-timers --all` lists every scheduled job and when it last ran.
- Can you reproduce it? Start the worker, run the night's job by hand, and watch the worker.

A running service can end in four ways, and each leaves a different trace. The last is the kernel's out-of-memory (OOM) killer, which ends a process when memory runs out. The card steps through all four.

```show
title: "Four ways a running service ends, and the trace each one leaves"
text: "Step through each way a service can stop, and how the journal and status tell them apart."
simplifies: "Each ending is shown on its own; in a real journal they are mixed with other units' messages."
stage:
  nodes:
    other: {at: [40, 40], icon: "⚙", label: "another unit or a person"}
    pid1: {at: [40, 220], icon: "①", label: "systemd"}
    svc: {at: [300, 130], icon: "⚙", label: "the service"}
    kernel: {at: [540, 130], kind: server, label: "kernel"}
  links:
    - other-pid1
    - pid1-svc
    - svc-kernel
tables:
  "how it ended":
    columns: [cause, status shows, journal shows]
    rows: []
simulate:
  - caption: "The program exits by itself, cleanly or with an error."
    send: [{from: svc, to: pid1, label: "exit status", color: "#1c7ed6"}]
    tables: {"how it ended": {set: [["it exited", "code=exited, status=N", "Main process exited"]]}}
  - caption: "A process outside systemd, kill from a shell for example, has the kernel deliver a signal to it."
    send: [{from: kernel, to: svc, label: "signal", color: "#c92a2a"}]
    tables: {"how it ended": {set: [["a signal from outside", "code=killed, signal=X", "no Stopping line before it"]]}}
  - caption: "systemd itself stops it, because a stop job asked it to. A person or another unit can be behind that job."
    send: [{from: other, to: pid1, label: "a stop job", color: "#c92a2a"}, {from: pid1, to: svc, label: "SIGTERM", color: "#c92a2a", at: 0.7}]
    tables: {"how it ended": {set: [["a stop job", "code=killed, signal=TERM, as from outside", "Stopping UNIT, then Stopped UNIT"]]}}
  - caption: "The kernel kills it for using more memory than allowed."
    send: [{from: kernel, to: svc, label: "out of memory", color: "#c92a2a"}]
    tables: {"how it ended": {set: [["out of memory", "Result: oom-kill", "killed by the OOM killer"]]}}
  - caption: "Four endings, four traces. status alone can't tell a stop job from an outside signal: both show the signal on the Main PID line. The journal can, by whether a Stopping line came first. Match status and the journal to one row, and that row tells you where to look next."
```

`SIGTERM`, on the card's third step, is the `TERM` signal: a stop job sends it first, asking the processes to end cleanly (systemd.kill(5)). Once you know which kind of ending it was, you know where to look next: in the program, in whoever sent the signal, or in the unit that asked systemd for the stop.

**Task 2.** Make sure `queue-worker` keeps running through the night's scheduled work, and that the night's work still does its job. Start the worker again once it is fixed.

Confirm by doing what the night does:

```bash on:srv1
systemctl start queue-worker
systemctl list-timers --all --no-pager | grep queue
```

- `systemctl start queue-worker` starts the worker now.
- `list-timers --all --no-pager` lists every timer, as in Concepts.
- `| grep queue` keeps only the lines that contain `queue`. The header line is filtered out too, so the columns are, in order: `NEXT`, `LEFT`, `LAST`, `PASSED`, `UNIT`, `ACTIVATES`.

The last column, `ACTIVATES`, names the unit the timer starts. Run that unit by hand with `systemctl start`, wait a few seconds, and check two things: the worker is still `active (running)`, and the job still wrote its output.

**What you should see.** `systemctl status queue-worker` still shows a green dot and `active (running)` after the job has run, and the worker's journal keeps adding lines. The job's own output is there too: the script the timer's unit runs says where it writes. Together these are what the warehouse wants: the night's work happened, and the queue kept moving through it.

## Part 3 — Ticket 3: the database backup

The database team says the backup has never run. Start with the timer: does systemd think it is waiting to fire at all?

```bash on:srv1
systemctl list-timers --all --no-pager
systemctl status db-backup.timer --no-pager
journalctl -u db-backup.timer --no-pager | tail
```

- The first line is the timer table from Concepts, for every timer on the server.
- The second is `status` for the timer unit. A timer's status adds a `Triggers:` line, naming the unit it starts.
- The third is the timer's own journal. `tail` with no number keeps the last 10 lines.

Questions to answer:

- Does the timer have a next run at all? If `NEXT` is a dash, the schedule doesn't matter yet: the timer isn't waiting.
- Is the schedule valid? `systemd-analyze calendar` with the timer's `OnCalendar=` value answers that.
- What does the timer start? Read its `Triggers:` line, then look for that unit: `systemctl status UNIT`, `systemctl list-unit-files 'db*'`. `list-unit-files` lists the unit files systemd knows of, and whether each is enabled; `'db*'` keeps only the names that start with `db`.
- What did systemd say when it tried to start the timer?
- Will the backup itself work once it runs? A service you can start by hand (`systemctl start …`) and whose output you can see in `/var/backups/db` proves that half on its own.

The card follows a timer from the moment it is started to its first run.

```show
title: "How a timer runs its service"
text: "Step through a healthy timer from its start to its service's run: status-snapshot.timer from systemd-units-timers."
simplifies: "A timer from another lab, as its run printed it. There the service was started by hand, which is what the timer does when it elapses. Persistent= and random delays are left out."
scene:
  type: lanes
  from: "systemd-units-timers, list-timers and systemctl status on srv1 (that lab's run)"
  lanes: [{timer: the timer}, {svc: the service}]
  slots: [{start: "enable --now"}, {wait: "waiting"}, {fire: "elapses: start"}, {after: "after the run"}]
simulate:
  - caption: "enable --now links the timer into timers.target for every boot, and starts it now. If systemd can't start a timer, it logs why in the timer's own journal, and the timer stays inactive."
    pins: {now: start}
    mark: {timer.start: {text: started, tone: ok}, svc.start: {text: "static: no [Install]", tone: muted}}
  - caption: "A started timer waits. systemd works out when the schedule matches next: list-timers's NEXT and LEFT columns, here 16:40:00, 4min 33s left. A dash under NEXT means it isn't waiting at all."
    pins: {now: wait}
    mark: {timer.wait: {text: "NEXT 16:40:00", tone: info}}
  - caption: "When it elapses, systemd starts the service, exactly as systemctl start does. In that run, process 1000 ran /bin/cp."
    pins: {now: fire}
    mark: {svc.fire: {text: "PID 1000: /bin/cp", tone: info}}
  - caption: "A oneshot service runs and ends: inactive (dead) with status=0/SUCCESS is a good run. Its status names its timer, TriggeredBy: status-snapshot.timer, which waits for the next match."
    pins: {now: after}
    mark: {svc.after: {text: "dead, 0/SUCCESS", tone: ok}, timer.after: {text: waits for next match, tone: ok}}
```

**Task 3.** Make `db-backup.timer` wait for 01:00 every night and start the database backup when it fires, so that it survives a reboot. Test the backup itself by starting the unit the timer triggers by hand and looking in `/var/backups/db`.

Confirm:

```bash on:srv1
systemctl list-timers --all --no-pager | grep db
ls -l /var/backups/db
```

The first line keeps only the timer rows that contain `db`. The second lists the backup folder, one file per line, with each file's size and time (`-l`, the long listing).

**What you should see.** The `db-backup.timer` row has a date and time under `NEXT`: the next 01:00. In `/var/backups/db` there is at least one file from your test run; the script `/usr/local/sbin/db-backup` puts the date and time in each file's name. Both halves together answer the ticket: the timer is waiting for the night, and what it starts really makes a backup.

## Implementation notes

- No real boot happens in the container (see **What's real here** under Scenario). The unit files and drop-ins under `/etc/systemd/system` are what a real boot reads, so a fix there is a fix that survives one.
- The lab's journal is persistent (`/var/log/journal`), so `journalctl` shows everything since the container started, including what happened before you opened your terminal.

## Summary

- Read before you act. A restart replaces the state you wanted to read with a new one.
- Turn each ticket into a question about one unit, then ask systemd for that unit's state before anything else.
- The status shows the state, the result of the last run and how the main process ended. The unit's journal shows what the program said next to what systemd did.
- A process either exits by itself with a number or is ended by a signal. The trace says which.
- When a unit's own history isn't enough, look at the whole server's journal around the same moment.
- A timer is two units: one knows when, the other knows what. Check each half on its own.
- You fixed each ticket in a file that outlives a restart, and proved the fix the way the ticket's users would see it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Result | How a unit's last run ended, when it didn't end well | Reading systemctl status |
| Exit status | The number a program hands back when it ends by itself; 0 means success | Reading systemctl status |
| Signal | A short message the kernel delivers to a process | Reading systemctl status |
| Control group | The kernel's grouping of a service's processes | Reading systemctl status |
| Drop-in | A small file that overrides a few settings of a unit | A method for a service ticket |
| Journal | systemd's log, with each line tagged with its unit | The journal: questions it answers |
| Timer | A unit that knows when to start another unit | Timers: when, and what |

## Verify

```console
labctl check systemd-troubleshooting
```

The **Checks** panel runs the same checks. The Ticket 2 check runs the night's job itself, then looks at the worker.

## Further consideration

1. Ticket 2 was reported as "dead every morning", but the journal could tell you the exact minute it stopped. What would you change on a real server so that a service stopping at 02:30 wakes someone, or at least leaves a ticket, instead of being found at eight?
2. For each ticket, what single change to how the service was installed would have caught the problem the day it was set up? Think of `systemd-analyze verify`, a test start, and checking `systemctl list-timers` after enabling a timer.
3. You fixed each ticket in a file under `/etc/systemd/system`. A future package upgrade ships new unit files in `/usr/lib/systemd/system`. Which of your fixes would survive it, and why do drop-ins matter here?

## Reference

- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `status`, `cat`, `show`, `list-timers`, `list-unit-files`, `reset-failed`, `daemon-reload`, `--no-pager` (Concepts, Parts 1–3)
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-u`, `--since`, `--until`, `-b`, `-p`, `-x`, `-e`, `--no-pager` (Concepts, Parts 1 and 2)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `User=`, and the process exit codes systemd uses of its own, 203 `EXEC` and 217 `USER` (Concepts, Part 1)
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): `Type=`, `Restart=`, `RestartSec=`, results such as `exit-code`, `signal`, `oom-kill` and `start-limit-hit` (Concepts, Part 1)
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): unit dependencies and ordering, drop-in folders, `StartLimitIntervalSec=` and `StartLimitBurst=` (Concepts, Parts 1 and 2, Further consideration)
- [systemd.timer(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html): a timer and the unit it triggers, by default the one with the same name, `OnCalendar=`, `Persistent=` (Concepts, Part 3)
- [systemd.time(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html) and [systemd-analyze(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html): calendar expressions, `systemd-analyze calendar` and `verify` (Concepts, Part 3, Further consideration)
- [systemd.kill(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html): how a stop job ends a unit's processes, SIGTERM first (Part 2)
- [runuser(1)](https://man7.org/linux/man-pages/man1/runuser.1.html): running one command as another user, `-u` (Part 1)
- [date(1)](https://man7.org/linux/man-pages/man1/date.1.html): `+%s`, seconds since 1970-01-01 00:00 UTC (Part 1)
- Lennart Poettering, "systemd for Administrators", [Part 1, "Verifying Bootup"](http://0pointer.de/blog/projects/systemd-for-admins-1.html), 2010, and [Part XVII, "Using the Journal"](http://0pointer.de/blog/projects/journalctl.html), 2012: why systemd remembers how each service ended, and the journal's index (Introduction, Concepts)
- [LWN, "That newfangled Journal thing"](https://lwn.net/Articles/468381/), 2011: who proposed the journal, what it gains and the binary format (Introduction, Concepts)
