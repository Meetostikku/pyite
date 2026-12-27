# cron, at and systemd timers

## Before you start

- `systemd-units-unit-files`: writing a service unit, `Type=oneshot`, `WantedBy=`.
- `systemd-units-services`: `systemctl enable --now`.

## Scenario

`srv1` runs nginx and the status page writer, and boots into `multi-user.target`. The office wants two jobs done later, without anyone at the keyboard:

- a copy of the status page kept in `/var/backups`, taken on a schedule;
- nginx restarted once, tonight at 02:00, when nobody is using the intranet.

Linux has three ways to run something later, and you will meet all three on real servers. In this lab you schedule the copy with cron, the one-time restart with at, and the copy again as a systemd timer, then compare them. In real life you'd keep one copy job, not two; this lab keeps both so you can compare them.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

cron and atd are installed, enabled and running on `srv1`. The lab's clock is Coordinated Universal Time (UTC). Open a terminal on `srv1`; you are `root`.

> **What's real here.** All three schedulers really run on `srv1`, a container with systemd as process 1, and every job you set up really fires. Two things differ from a typical real server. First, `srv1` has no mail system, so cron and at can't mail a job's output to anyone; you will see cron throw it away. Second, you won't sit up until 02:00: the at job stays queued, and the check reads the queue. The timer fires every five minutes, but you also start its service by hand so you don't have to wait.

## Concepts for this lab

### Three schedulers

Each scheduler is its own program reading its own files:

- `cron` wakes up every minute and checks every crontab, its files of scheduled lines (cron(8)).
- `atd` runs jobs queued with `at` when their time comes (at(1)).
- A timer is a unit, watched by systemd itself.

| | cron | at | systemd timer |
|---|---|---|---|
| Runs a job | again and again, on a schedule | once, at a given time | on a schedule, after boot, or after the last run |
| The schedule lives in | `/etc/crontab`, `/etc/cron.d/*`, each user's crontab | the at queue in `/var/spool/cron/atjobs` | a `.timer` unit, next to a `.service` unit |
| The job's output goes | to mail for the crontab's owner (or nowhere, with no mail system) | to mail for the user who queued it | to the journal, under the service |
| Its record | `CMD` lines in the journal under `cron` | nothing after it ran | `systemctl list-timers`, the service's status and journal |

### Writing time for cron

A cron line starts with five time fields. In the system files only, the user to run as comes next. The command comes last (crontab(5)):

```text
# minute  hour  day-of-month  month  day-of-week  user  command
  30      2     *             *      1-5          root  /usr/local/bin/backup
```

That line means "02:30, Monday to Friday". Each field takes:

| Write | Means | Example |
|---|---|---|
| `*` | every value | `*` in the hour field: every hour |
| `1-5` | a range | Monday to Friday |
| `1,15` | a list | the 1st and the 15th |
| `*/5` | every fifth value | `*/5` in the minute field: every five minutes |

Day of week counts from Sunday, 0 (7 is Sunday too). A `%` in the command is turned into a new line, so write `\%` when you mean the character, as in `date +\%F`.

Where the line goes decides whether it has the user field:

- **System crontabs**: `/etc/crontab` and files in `/etc/cron.d/`. They have the user field. You edit them as files, and cron notices the change.
- **A user's own crontab**: edited with `crontab -e` and listed with `crontab -l`. It has no user field: the job runs as that user. It is kept in `/var/spool/cron/crontabs`, and you never edit it there directly.

On Debian, cron ignores a file in `/etc/cron.d` if its name has anything but letters, digits, `_` and `-` in it. So no dots (Debian's cron(8)). That keeps old copies left by package upgrades, such as `foo.dpkg-old`, from running.

### Writing time for a timer

A timer's `OnCalendar=` takes a calendar event, written `DayOfWeek Year-Month-Day Hour:Minute:Second` (systemd.time(7)). Any part can be `*`, a list or a range, and `/N` repeats every N. `Mon..Fri 02:30` means the same as the cron line above. `systemd-analyze calendar` tests an expression and prints when it fires next.

## Part 1 — cron

### The idea

Plenty of work is the same job at the same time, forever: rotate a log, copy a file, send a report. cron comes from 1970s Unix and is still on almost every Linux server. It is the scheduler everyone has seen, and its whole interface is a text line.

The card follows one minute of cron once your file is in place. Each line is a path something travels: cron reading the file, starting the job, and writing to the journal.

```show
title: "What cron does every minute"
text: "Step through the minute your status-snapshot line first ran, as cron's journal lines tell it."
simplifies: "The journal lines lose their date and host. The No MTA line is from a test job a minute later, which printed hello-from-cron."
scene:
  type: lanes
  from: "systemd-units-timers, Task 1: journalctl -u cron and ls -l on srv1 (this lab's run)"
  lanes: [{cron: "cron (PID 1080)"}, {job: "job (PID 1082)"}]
  slots: [{read: "checks the time"}, {open: "16:36:01 session"}, {cmd: "16:36:01 CMD"}, {close: "session closed"}, {copy: "the copy"}, {mta: "16:37:01 output"}]
simulate:
  - caption: "At the start of each minute cron checks every line's five time fields. Your line's five stars match 16:36. cron noticed the new file by itself: nothing was reloaded."
    pins: {now: read}
    mark: {cron.read: {text: "* * * * * matches", tone: info}}
  - caption: "At second 1, cron (process 1080) opens a session for root through PAM, the Linux framework that sets up logins: session opened for user root."
    pins: {now: open}
    mark: {cron.open: {text: "session opened (PAM)", tone: info}}
  - caption: "Its child, process 1082, logs the command line, (root) CMD (cp …), and runs it with /bin/sh. The CMD line says the job started, not whether it worked."
    pins: {now: cmd}
    mark: {job.cmd: {text: "logs CMD, runs cp", tone: info}}
  - caption: "The command ends, and cron closes the session: session closed for user root."
    pins: {now: close}
    mark: {cron.close: {text: session closed, tone: muted}}
  - caption: "ls -l /var/backups/ shows the result: status-cron.txt, 96 bytes, owned by root, made at 16:36."
    pins: {now: copy}
    mark: {job.copy: {text: "96 bytes, 16:36", tone: ok}}
  - caption: "A job that prints something would have its output mailed to root. srv1 has no mail transfer agent (MTA), so a test job's output was thrown away: No MTA installed, discarding output."
    pins: {now: mta}
    mark: {cron.mta: {text: "no MTA: output lost", tone: bad}}
```

**Predict.** The Concepts said how Debian's cron picks which files in `/etc/cron.d` to read. If you named the file `status-snapshot.cron`, what would happen at the next minute?

**Task 1.** Add a system cron job, in `/etc/cron.d/status-snapshot`, that copies `/var/www/html/status.txt` to `/var/backups/status-cron.txt` every minute as root. Wait for the next minute, then look for its run:

```bash on:srv1
cat > /etc/cron.d/status-snapshot <<'EOF'
# copy the status page every minute (a real snapshot would run less often)
* * * * * root cp /var/www/html/status.txt /var/backups/status-cron.txt
EOF
grep -v '^#' /etc/crontab | grep root
sleep 65; ls -l /var/backups/
journalctl -u cron -n 5
```

Line by line:

- `cat > FILE <<'EOF' … EOF` writes the lines between the two `EOF` markers into the file. The cron line reads: five `*` (every minute of every hour, every day), then `root`, then the command.
- `grep -v '^#' /etc/crontab | grep root` shows the system crontab's own lines: `-v '^#'` drops the comment lines, and the second `grep` keeps the lines that run as `root`. They are how cron runs the scripts in `/etc/cron.hourly` and its siblings.
- `sleep 65` waits a little over a minute, so the next minute has certainly started. Then `ls -l /var/backups/` lists the folder with sizes and times.
- `journalctl -u cron -n 5` shows the last 5 journal lines from the cron service (`-u` picks the unit, `-n` the number of lines).

### What happened

```text
-rw-r--r-- 1 root root 96 Dec 15 16:36 status-cron.txt
```

The copy is there: 96 bytes, owned by `root`, made at 16:36.

```text
Dec 15 16:36:01 srv1 CRON[1080]: pam_unix(cron:session): session opened for user root(uid=0) by root(uid=0)
Dec 15 16:36:01 srv1 CRON[1082]: (root) CMD (cp /var/www/html/status.txt /var/backups/status-cron.txt)
Dec 15 16:36:01 srv1 CRON[1080]: pam_unix(cron:session): session closed for user root
```

Each journal line has the time, the host, the program with its process number in brackets, and the message:

- The first and last lines are the session cron opens for the job and closes after it, through Pluggable Authentication Modules (PAM), the Linux framework that sets up logins.
- The middle line is the `CMD` line: the user in brackets, then the command.

The job ran at second 1 of the minute: cron works in whole minutes. Nothing had to be reloaded; cron noticed the new file itself.

The `CMD` line is all the record cron keeps. It says the job started, not whether it worked. A job that prints something gets this line instead of a mail. It was measured with a test job that ran `echo hello-from-cron`:

```text
Dec 15 16:37:01 srv1 CRON[1269]: (CRON) info (No MTA installed, discarding output)
```

MTA means mail transfer agent: the program that delivers mail. `srv1` has none, so the output, and any error message with it, is gone.

And the Predict: a test file named with a dot in `/etc/cron.d` never ran. Debian's cron skipped it.

`/etc/crontab` itself runs the scripts in `/etc/cron.hourly` and its siblings (the lines your `grep` showed).

<details class="deeper"><summary>Going deeper: cron.daily and anacron</summary>

On Debian, the daily, weekly and monthly lines of `/etc/crontab` only run those scripts when anacron isn't installed. anacron is a scheduler for machines that aren't on all the time: it counts in days and catches up on jobs that were missed while the machine was off (anacron(8)). When it is installed, it runs those folders instead.

</details>

```quiz
question: "A cron.d line reads 0 3 * * 0 root /usr/local/bin/backup. When does it run?"
choices:
  - text: "At 03:00 every Sunday"
    correct: true
    why: "Minute 0, hour 3, any day of month, any month, day of week 0, which is Sunday."
  - text: "At 00:03 every day"
    why: "The first field is the minute and the second the hour, so 0 3 is 03:00."
  - text: "Every three hours on Sundays"
    why: "That would be 0 */3 * * 0; a plain 3 is the hour 3 only."
```

## Part 2 — at, for once

### The idea

Some jobs run exactly once: restart a service tonight, remove a test account on Friday. A cron line for that is a trap, because it runs again next year if you forget to delete it. `at` queues a single job and forgets it once it has run.

### How at works

`at TIME` reads commands from standard input (what you type or pipe into it) and queues them as a job. `atd` runs the job with `/bin/sh` when the time comes.

The job keeps the setting you queued it from (at(1)): the working directory, the environment variables, and the umask (the default permissions for new files).

| You want | Command |
|---|---|
| queue a job | `at 02:00 tomorrow`, `at now + 2 hours`, `at noon Friday` |
| list the queue | `atq` |
| print job N in full | `at -c N` |
| remove job N | `atrm N` |

In the card, lines show where the job goes: from you into the queue, from the queue to atd, and from atd to nginx.

```show
title: "A job in the at queue"
text: "Step through queuing tonight's restart, listing the queue and reading the job back."
simplifies: "Output from this lab's run; at -c prints a whole script, and only its last three lines are shown."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-units-timers, at and atq on srv1 (this lab's run)"}
simulate:
  - caption: "at reads the command from standard input and queues it as job 1. The warning only says /bin/sh, not your bash, will run it."
    run:
      cmd: echo "systemctl restart nginx" | at 02:00 tomorrow
      out: |
        warning: commands will be executed using /bin/sh
        job 1 at Wed Dec 16 02:00:00 2026
      hl: {"job 1": info}
  - caption: "atq lists the queue: the job number, the time, the queue (a, the default) and the owner."
    run:
      cmd: atq
      out: "1\tWed Dec 16 02:00:00 2026 a root"
      hl: {"Wed Dec 16 02:00:00 2026": info}
  - caption: "at -c prints the job as atd will run it: first a cd and export lines for your setting, closed by }, then your command at the very end. At 02:00 atd runs it once with /bin/sh and removes it from the queue."
    run:
      cmd: at -c $(atq | cut -f1 | head -1) | tail -3
      out: |
        }
        systemctl restart nginx
      hl: {"systemctl restart nginx": ok}
```

**Predict.** What will `at` warn about when you queue the job?

**Task 2.** Queue `systemctl restart nginx` for 02:00 tomorrow, list the queue and read the job back:

```bash on:srv1
echo "systemctl restart nginx" | at 02:00 tomorrow
atq
at -c $(atq | cut -f1 | head -1) | tail -3
```

Line by line:

- `echo "…" | at 02:00 tomorrow` pipes the command into `at` as its standard input.
- `atq` lists the queue.
- The last line is three small tools in a row. `atq | cut -f1 | head -1` takes the first tab-separated field of `atq` (the job number), from the first job only. `$( … )` puts that number into the command, so it becomes `at -c 1`. `| tail -3` keeps the last three lines of the script.

### What happened

```text
warning: commands will be executed using /bin/sh
job 1 at Wed Dec 16 02:00:00 2026
```

The warning only tells you that your own shell, bash, won't be the one running the job. The second line is the job number and when it will run.

```text
1	Wed Dec 16 02:00:00 2026 a root
```

`atq` shows the job number, the time, the queue (`a`, the default) and the owner.

```text
}
systemctl restart nginx

```

`at -c` printed a whole script; you see its last three lines. Before them come a `cd` into the directory you were in and `export` lines for your environment; the `}` closes that part. Only at the end comes your command. That is how the job runs in the same setting you queued it from.

`atrm 1` would cancel the job; leave it queued for the check.

```quiz
question: "Why use at rather than a cron line for tonight's one restart?"
choices:
  - text: "An at job runs once and is gone; a cron line runs again until someone deletes it"
    correct: true
    why: "atd removes the job after running it; cron has no idea a line was meant for once."
  - text: "cron can't run commands as root"
    why: "System crontabs name the user, and root is common."
  - text: "Only at can run a command as root"
    why: "Both can: a system crontab names root, and an at job queued by root runs as root."
```

## Part 3 — A systemd timer

### The idea

A timer is systemd's own scheduler. It costs two files instead of one line. In return, the job is an ordinary service:

- it has a status;
- its output goes to the journal;
- it can have `User=`, limits and dependencies;
- you can run it by hand with `systemctl start` to test it.

### How a timer works

A `.timer` unit holds the schedule. When the time comes, it starts a service: by default the `.service` with the same name (systemd.timer(5)). There are two kinds of schedule:

| Key | Kind | Example |
|---|---|---|
| `OnCalendar=` | wall clock, like cron | `*:0/5`: every five minutes, on the clock |
| `OnBootSec=`, `OnUnitActiveSec=` | time since something (monotonic) | `OnBootSec=10min` and `OnUnitActiveSec=1h`: ten minutes after boot, then an hour after each run |

"Monotonic" means a clock that only counts forward from an event, such as the boot, whatever the date says.

Three more things you'll use:

- **`Persistent=true`** (for `OnCalendar=` only) stores the last run on disk. If the server was off when a run was due, the timer runs it as soon as it starts again.
- **`RandomizedDelaySec=`** adds a random delay, so a thousand servers don't all hit one backup server at the same second.
- **The service is usually `Type=oneshot`**: it runs, ends, and the timer waits for the next time. The timer, not the service, is enabled, with `WantedBy=timers.target` (systemd.special(7)).

In the card, the lines show who starts whom: the timer tells systemd, systemd starts the service, and the service writes to the journal.

```show
title: "A timer and its service"
text: "Step through status-snapshot.timer and the service it starts: list-timers's row, then the service's status after one run."
simplifies: "Two of list-timers's rows and a few columns; the service's status is cut to its state and process."
scene:
  type: table
  from: "systemd-units-timers, systemctl list-timers and status on srv1 (this lab's run)"
  refs: {timers: {ACTIVATES: services}}
tables:
  timers:
    columns: [UNIT, NEXT, LEFT, LAST, ACTIVATES]
    rows:
      - [status-snapshot.timer, "Tue 2026-12-15 16:40:00 UTC", 4min 33s, "-", status-snapshot.service]
      - [apt-daily.timer, "Wed 2026-12-16 02:45:27 UTC", 10h, "-", apt-daily.service]
  services:
    columns: [unit, Loaded, Active]
    rows:
      - [status-snapshot.service, static, inactive (dead)]
      - [apt-daily.service, static, inactive (dead)]
simulate:
  - caption: "enable --now started the timer. OnCalendar=*:0/5 normalizes to *-*-* *:00/5:00, so its next elapse is 16:40:00, 4 minutes 33 seconds away. LAST is a dash: it hasn't fired yet."
    mark: {timers: {status-snapshot.timer: {NEXT: info}}}
  - caption: "The ACTIVATES column names the service each timer starts: by default the .service with the same name. Debian schedules its own housekeeping the same way."
    mark: {timers: {status-snapshot.timer: {ACTIVATES: info}, apt-daily.timer: {ACTIVATES: muted}}}
  - caption: "The service is static: no [Install] section of its own, because only the timer is enabled."
    mark: {services: {status-snapshot.service: {Loaded: info}}}
  - caption: "You start the service once by hand. 6 ms later it is inactive (dead) again: for a oneshot that is success, since cp ran and exited with status=0/SUCCESS. Its status names its timer: TriggeredBy: status-snapshot.timer."
    tables: {services: {set: [[status-snapshot.service, static, "inactive (dead), 0/SUCCESS"]]}}
    mark: {services: {status-snapshot.service: {Active: ok}}}
```

**Predict.** `systemd-analyze calendar '*:0/5'` will print a normalized form. What will the seconds be?

**Task 3.** Write the service and its timer, enable the timer, read when it fires next, and run the service once by hand:

```bash on:srv1
cat > /etc/systemd/system/status-snapshot.service <<'EOF'
[Unit]
Description=Copy the status page to /var/backups

[Service]
Type=oneshot
ExecStart=/bin/cp /var/www/html/status.txt /var/backups/status-timer.txt
EOF
cat > /etc/systemd/system/status-snapshot.timer <<'EOF'
[Unit]
Description=Copy the status page every five minutes

[Timer]
OnCalendar=*:0/5
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now status-snapshot.timer
systemd-analyze calendar '*:0/5'
systemctl list-timers
systemctl start status-snapshot.service
systemctl status status-snapshot.service
```

The two files, key by key:

| File | Key | Means |
|---|---|---|
| `.service` | `Type=oneshot` | the service is one command that runs and ends |
| `.service` | `ExecStart=` | the command: copy the page to `status-timer.txt` |
| `.timer` | `OnCalendar=*:0/5` | any hour, minute 0 and every fifth minute after |
| `.timer` | `Persistent=true` | catch up on a run missed while the server was off |
| `.timer` | `WantedBy=timers.target` | `enable` links the timer into `timers.target`, so it starts at boot |

Then the commands: `daemon-reload` reads the new files, `enable --now` enables the timer and starts it at once, `systemd-analyze calendar` tests the expression, `list-timers` lists every timer, and `start` runs the service once, now.

### What happened

```text
  Original form: *:0/5
Normalized form: *-*-* *:00/5:00
    Next elapse: Tue 2026-12-15 16:40:00 UTC
       From now: 4min 33s left
```

The normalized form fills in every part: `*-*-*` is any date, `*` any hour, `00/5` minute 00 and every fifth after, and `:00` the second. So the answer to the Predict is 00. The next run is at 16:40, 4 minutes 33 seconds away.

```text
NEXT                            LEFT LAST PASSED UNIT                         ACTIVATES
Tue 2026-12-15 16:40:00 UTC 4min 33s -         - status-snapshot.timer        status-snapshot.service
Tue 2026-12-15 16:48:31 UTC    13min -         - systemd-tmpfiles-clean.timer systemd-tmpfiles-clean.service
Wed 2026-12-16 00:00:00 UTC       7h -         - dpkg-db-backup.timer         dpkg-db-backup.service
Wed 2026-12-16 02:45:27 UTC      10h -         - apt-daily.timer              apt-daily.service
...
```

| Column | Means |
|---|---|
| `NEXT`, `LEFT` | when the timer fires next, and how long until then |
| `LAST`, `PASSED` | when it last fired, and how long ago (`-`: not yet) |
| `UNIT`, `ACTIVATES` | the timer, and the service it starts |

Your timer is first in the list. Debian schedules some of its own housekeeping the same way: `apt-daily.timer`, `dpkg-db-backup.timer`, `man-db.timer`.

```text
○ status-snapshot.service - Copy the status page to /var/backups
     Loaded: loaded (/etc/systemd/system/status-snapshot.service; static)
     Active: inactive (dead) since Tue 2026-12-15 16:35:26 UTC; 6ms ago
TriggeredBy: ● status-snapshot.timer
    Process: 1000 ExecStart=/bin/cp /var/www/html/status.txt /var/backups/status-timer.txt (code=exited, status=0/SUCCESS)
```

Read the status field by field:

- `Loaded: … static`: the service has no `[Install]` section of its own, because only the timer is enabled.
- `Active: inactive (dead)` 6 ms after you started it: for a oneshot that is success, because the command ran and ended.
- `TriggeredBy:` names the timer that starts it.
- `Process:` shows the command and `status=0/SUCCESS`: `cp` exited with 0, no error.

The service's record lives on in `journalctl -u status-snapshot`.

```quiz
question: "srv1 is off from 01:00 to 09:00. A timer has OnCalendar=*-*-* 03:00 and Persistent=true. What happens at 09:00?"
choices:
  - text: "The service runs once as soon as the timer starts, because the 03:00 run was missed"
    correct: true
    why: "Persistent=true stores the last run on disk and catches up one missed run at start."
  - text: "Nothing until 03:00 the next day"
    why: "That is what happens without Persistent=."
  - text: "It runs six times, once for each missed hour"
    why: "The schedule is once a day, and a catch-up is a single run however many were missed."
```

## Verify

```console
labctl check systemd-units-timers
```

The **Checks** panel runs the same checks.

## Security lens

- Schedulers are a favorite place to hide: a cron line that downloads and runs a script every few minutes survives reboots and outlives the hole it came through. Look in `/etc/crontab`, `/etc/cron.d`, `/etc/cron.*/`, `/var/spool/cron/crontabs`, `atq`, and `systemctl list-timers --all`.
- `journalctl -u cron | grep CMD` shows every command cron ran, with its user; a timer's runs are in its service's journal.
- A cron job's output with no mail system is thrown away, so a failing job (or one an attacker broke) fails silently. A timer's output lands in the journal.
- Stop it: `/etc/cron.allow` and `/etc/at.allow` limit who may use `crontab` and `at` (crontab(1), at(1)); keep the system files owned by root and writable only by root.

## Further consideration

1. The cron job and the timer copy the same page. If the copy failed every time, where would you notice it first with each one?
2. A timer with `OnCalendar=daily` on a hundred servers runs all hundred at midnight. Which key would you add, and what would a cron user have to do instead?

## Reference

- [crontab(5)](https://man7.org/linux/man-pages/man5/crontab.5.html): the five time fields, ranges, lists, steps, `%` as a new line, the user field in system crontabs (Concepts, Part 1)
- [cron(8), Debian 13](https://manpages.debian.org/trixie/cron/cron.8.en.html): `/etc/cron.d` file names (no dots), output mailed to the owner, checking every minute (Concepts, Part 1)
- [crontab(1), Debian 13](https://manpages.debian.org/trixie/cron/crontab.1.en.html): `crontab -e`, `-l`, and `/etc/cron.allow` (Concepts, Security lens)
- [anacron(8), Debian 13](https://manpages.debian.org/trixie/anacron/anacron.8.en.html): periodic jobs counted in days, for machines that aren't always on (Part 1)
- [at(1), Debian 13](https://manpages.debian.org/trixie/at/at.1.en.html): `at`, `atq`, `atrm`, `at -c`, time formats, `/bin/sh`, the kept environment, `/etc/at.allow` (Part 2)
- [systemd.timer(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html): `OnCalendar=`, `OnBootSec=`, `OnUnitActiveSec=`, `Persistent=`, `RandomizedDelaySec=`, `Unit=` (Part 3)
- [systemd.time(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html): calendar events and their normalized form (Concepts, Part 3)
- [systemd-analyze(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html): `calendar` (Part 3)
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `timers.target` (Part 3)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `list-timers` and its columns (Part 3)
- Measured on this lab's `srv1` (cron 3.0pl1-197, at 3.2.5, systemd 257.13): every output above, including a test file named with a dot that cron never ran, and the discarded output
