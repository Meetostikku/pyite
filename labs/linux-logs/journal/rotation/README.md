# Rotating logs with logrotate

## Introduction

**Where we are.** The series so far: lab 1, `logs-journal-journalctl`, read the journal; lab 2, `logs-journal-persistent`, kept it on disk within a size limit; lab 3, `logs-journal-syslog`, wrote messages to text files. The primer, `logs-primer`, tells where the journal and syslog came from.

**The problem.** The journal limits its own size, but a text log file only grows. Nothing in the program that writes it, and nothing in the file system, ever trims it, so sooner or later it fills the disk. **Rotation** is the usual answer: now and then, close off the current file, keep a few old copies, and throw the oldest away. On Debian the program that does it is **logrotate**, which rotates, compresses and removes log files by the rules you give it ([logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html)).

**Where it came from.** The people named in logrotate's manual are Erik Troan, Preston Brown and Jan Kaluza ([logrotate's own manual source](https://raw.githubusercontent.com/logrotate/logrotate/main/logrotate.8.in)).

**Where this lab fits.** This is lab 4, the last of the `logs-journal` series. "Lab 2" below is the lab on a persistent journal, and "lab 3" the one on syslog files and a log server. After it, the module turns to the audit trail (`logs-reading-audit`) and to a host's resources (`logs-performance`).

## Before you start

- `logs-journal-syslog`: log files under `/var/log`.
- `systemd-units-timers`: timers and drop-ins.
- `systemd-processes-ps-signals`: processes and signals, SIGHUP among them.

## Scenario

The `orders` service writes a line for every order into `/var/log/orders/orders.log`. That is about 100 bytes a second, some 9 megabytes (MB) a day, and nobody has ever cleaned it up.

The journal limits its own size (lab 2), but a program's own text files grow until the disk is full. In this lab you:

- give `orders` a rotation rule;
- find out why the first rotation doesn't work as you'd expect, and fix it;
- make rotation keep up with a fast-growing log.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation that also collects logs | `eth1` `192.168.1.20/24` |

> **What's real here.** logrotate, its rules, its state file and `logrotate.timer` on `srv1` are Debian's own, and they behave as on any Debian server. Two things are staged:
>
> - `orders` is a small script the lab installed. It writes one made-up order line a second, and it reopens its log when it receives SIGHUP, the hangup signal. Real programs that reopen on SIGHUP work the same way; many others don't, which Part 2 is about.
> - A real fast log might grow by gigabytes a day. `orders` grows slowly, so in Part 3 you set up hourly, size-based rotation and check the settings, without waiting for the file to reach the size.

## Concepts for this lab

The primer, `logs-primer`, explains rotation and the open-file problem. This lab needs four ideas from it.

### What rotation means

**The plain idea.** A log that only grows will fill the disk. Rotation keeps a fixed number of old pieces and throws the oldest away, like keeping only the last seven days' newspapers.

**The bargain.** Rotation trades history for room. How much history you keep is the count multiplied by the interval: daily with seven copies is a week. If somebody asks about last month, the answer is gone for good. So the number shouldn't be a habit copied from another file. Ask how late a problem is usually noticed, and keep more than that.

**The steps.** **Rotating** a log means five things (logrotate(8)):

1. Delete the oldest old file beyond the count you keep.
2. Rename the others up a number: the old `.1` becomes `.2`, and so on.
3. Rename the current file: `orders.log` becomes `orders.log.1`.
4. Start a new, empty `orders.log`.
5. Compress the old files with `gzip`, which adds `.gz` to their names.

`logrotate` does this for every file it has a rule for.

**Why whole files, and not just the old lines?** A file system can add to the end of a file cheaply, but can't cut off its beginning without writing the rest again.

Closing a file and starting a new one is a rename, which takes no time however big the file is. Whole files are also easy to compress, copy to another machine and delete. (This is the lesson's own reasoning; logrotate's manual only says that it exists to ease the administration of systems that produce many log files.)

### Where the rules are

**The main file.** `/etc/logrotate.conf` holds the defaults. It also includes every file in `/etc/logrotate.d/`, where packages and administrators put one file per program. On `srv1` the defaults are Debian's:

```text
weekly
rotate 4
create
include /etc/logrotate.d
```

Read: rotate weekly, keep 4 old files, create a new empty file after each rotation, and read the rules in `/etc/logrotate.d`.

**Why one file per program.** A package can bring its rule along when it is installed and take it away again when it is removed, and nobody has to edit a shared file. It is the same idea as a drop-in for systemd. (The reason is the lesson's own; the manual doesn't state it.)

**A rule** names one or more files (wildcards allowed) and, in braces, directives that override the defaults:

| Directive | Means |
|---|---|
| `daily`, `weekly`, `monthly` | how often, at most |
| `rotate 7` | keep 7 old files; delete older ones |
| `compress`, `delaycompress` | gzip old files; but leave the newest old file (`.1`) uncompressed until next time |
| `missingok`, `notifempty` | no error if the file is missing; don't rotate an empty file |
| `create` | after renaming, create a new empty file with the same owner and mode |
| `postrotate` … `endscript` | commands to run after rotating, typically telling the program |
| `copytruncate` | copy the file, then empty the original in place, instead of renaming it |
| `maxsize 1M` | rotate as soon as the file is bigger, even before its time is up |

**Why wait a round before compressing?** Right after a rename, the program may still be writing into the old file for a moment. Compressing it then could lose those last lines, or confuse the program. Leaving the newest old file alone for one round avoids that, at the cost of one uncompressed file. It is also the file you're most likely to want to read. (The last point is the lesson's own.)

### Who runs it

**The plain idea.** logrotate is not always running. It runs, does its work and exits, so something has to start it.

On Debian 13, `logrotate.timer` starts `logrotate.service` once a day. Measured with `systemctl cat logrotate.timer`, the timer has three settings (systemd.timer(5)):

- `OnCalendar=daily`: run at midnight.
- `RandomizedDelaySec=1h`: wait a random time of up to an hour first, so many machines don't all start at once.
- `Persistent=true`: if the machine was off at that time, run as soon as it's back.

**Why the random wait?** Imagine, as the lesson's own example, a hundred virtual machines on one physical server, all compressing yesterday's logs at midnight exactly. For a few minutes the shared disk is swamped, and in the logs it looks like a mystery that happens every night. Spreading the starts over an hour hides nothing and costs nothing. systemd's manual gives this purpose: to keep similar jobs from firing together and competing for resources ([systemd.timer(5)](https://manpages.debian.org/trixie/systemd/systemd.timer.5.en.html)).

On each run, logrotate checks each rule against the time it last rotated that file. It keeps those times in its **state file**, `/var/lib/logrotate/status`.

**Why remember at all?** Since logrotate isn't always running, it can't count the days itself, so it keeps a state file. (That reasoning is the lesson's own; the manual doesn't give it.) The manual does say that logrotate locks the state file to prevent parallel runs, and exits if it can't get the lock ([logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html)).

Two options help when testing. `logrotate -d` (debug) shows what it would do and changes nothing. `-f` (force) rotates now, whether or not it is due.

### The open file

**The plain idea.** A program usually opens its log once and keeps writing to what it opened, not to the name. The kernel hands it a number for the open file, a **file descriptor**, and every write goes through that number.

**Why Unix works this way.** Following the name once and then using a number is fast, and it is safe. (This paragraph is the lesson's own reasoning.) A program that is halfway through a file isn't disturbed when somebody renames or replaces it. The rest of this lab is the one case where that kindness gets in the way. The program can't know that you renamed the file *because* you wanted it to move on.

Renaming the file doesn't change the descriptor, so the program goes on writing into the renamed file. After a rotation there are two ways out:

- Tell the program to close the file and open it again by name. That is often done with the signal SIGHUP, as `orders` expects.
- Don't rename the file: copy it, then empty it in place (`copytruncate`).

**How to choose between the two.** Prefer telling the program. Nothing is lost, because the old file stays open until the program itself lets go. Copying needs no help from the program, but has two costs: room for a second copy while it runs, and a short gap in which new lines are lost. Use it when a program can't reopen its log, which is the purpose the manual gives ([logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html)).

## Part 1 — A rule for orders

### The idea

**Why.** Without a rule, logrotate never touches `orders.log`, and it grows for ever.

**How.** A file in `/etc/logrotate.d/` gives logrotate a rule for it. The card shows what one rotation does to the folder, step by step.

```show
title: "One rotation, file by file"
text: "Step through forced rotations of /var/log/orders after Task 2, as ls -l showed the folder: each run renames every copy up one number, and rotate 7 keeps seven."
simplifies: "From a run of this lab after Task 2: logrotate -f on /etc/logrotate.conf ran nine times, three seconds apart, standing in for nine days of the daily rule; runs 3 to 6 are left out."
scene: {type: table, from: "logs-journal-rotation srv1 after Task 2: logrotate -f -v /etc/logrotate.conf, ls -l (lab run)"}
tables:
  "/var/log/orders":
    columns: [file, bytes, what it is]
    rows:
      - [orders.log, "807", being written]
      - [orders.log.1, "11448", "the last rotation, plain"]
simulate:
  - caption: "Before: orders.log is being written, and orders.log.1 is left from the last rotation. The rule: daily, rotate 7, compress, delaycompress, and the postrotate SIGHUP from Task 2."
    mark: {"/var/log/orders": {orders.log: info}}
  - caption: "Run 1. orders.log.1 moves to orders.log.2.gz and is compressed now (delaycompress waits one round): 6162 bytes. orders.log becomes orders.log.1, left plain. Debian's create makes a new orders.log, and the SIGHUP makes orders write to it."
    tables: {"/var/log/orders": {set: [[orders.log, "165", "new, being written"], [orders.log.1, "1342", "was orders.log, plain"], [orders.log.2.gz, "6162", "was .1, compressed now"]]}}
    mark: {"/var/log/orders": {orders.log: ok, orders.log.2.gz: info}}
  - caption: "Run 2. Every copy moves up one: the 6162-byte file is now orders.log.3.gz, and the next .1 is compressed into .2.gz."
    tables: {"/var/log/orders": {set: [[orders.log.1, "593", "was orders.log, plain"], [orders.log.2.gz, "787", "was .1, compressed now"], [orders.log.3.gz, "6162", "was .2.gz"]]}}
    mark: {"/var/log/orders": {orders.log.2.gz: null, orders.log.3.gz: info}}
  - caption: "Run 7. The 6162-byte file has moved up to orders.log.8.gz, one more than rotate 7 keeps, and logrotate printed: removing old log /var/log/orders/orders.log.8.gz. Seven old copies are left, .1 to .7.gz."
    tables: {"/var/log/orders": {set: [[orders.log.4.gz, "391", "older"], [orders.log.5.gz, "394", "older"], [orders.log.6.gz, "389", "older"], [orders.log.7.gz, "787", "the oldest kept"], [orders.log.2.gz, "390", "was .1, compressed now"], [orders.log.3.gz, "393", "was .2.gz"]]}}
    mark: {"/var/log/orders": {orders.log.3.gz: null, orders.log.7.gz: warn}}
  - caption: "Run 8 and after: the same again, and one old copy is deleted each time. One current file and seven old ones: the folder stays bounded by the count, and the oldest day is what you give up."
    mark: {"/var/log/orders": {orders.log.7.gz: null, orders.log: ok}}
```

**Predict.** `orders.log` was created minutes ago. If your rule says `daily`, will `logrotate -d` say it needs rotating now?

**Task 1.** Write a rule that rotates `/var/log/orders/*.log` daily, keeps 7 old files, compresses all but the newest and doesn't complain about missing or empty files. Then test it without changing anything:

```bash on:srv1
cat > /etc/logrotate.d/orders <<'EOF'
/var/log/orders/*.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
}
EOF
logrotate -d /etc/logrotate.conf 2>&1 | grep -A6 'rotating pattern: /var/log/orders'
```

- `cat > /etc/logrotate.d/orders <<'EOF'` … `EOF`: write every line up to `EOF` into the file. The quotes around the first `EOF` stop the shell changing anything in between.
- The rule: the pattern `/var/log/orders/*.log` (every `.log` file in the folder), then one directive per line, as in the Concepts table.
- `logrotate -d /etc/logrotate.conf`: a dry run of the whole configuration, your file included.
- `2>&1`: logrotate writes its debug report to the error output; this sends it into the pipe too.
- `| grep -A6 'rotating pattern: /var/log/orders'`: keep the line about your rule and the 6 lines after it.

### What happened

```text
rotating pattern: /var/log/orders/*.log after 1 days empty log files are not rotated, (7 rotations), old logs are removed
considering log /var/log/orders/orders.log
Creating new state
  Now: 2026-12-15 17:26
  Last rotated at 2026-12-15 17:00
  log does not need rotating (log has already been rotated)
```

logrotate read your file through the `include` line and repeated your rule in words:

| logrotate said | From your directive |
|---|---|
| `after 1 days` | `daily` |
| `empty log files are not rotated` | `notifempty` |
| `(7 rotations)` | `rotate 7` |
| `old logs are removed` | no `mail` directive, so the oldest file is deleted, not mailed (logrotate(8)) |

Then it looked at the one file the pattern matched. It had never seen `orders.log`, so it wrote a new state entry for it ("Creating new state") and counted it as rotated at the start of the hour, 17:00. A daily rule therefore waits a full day from then, and the answer is "does not need rotating".

Testing with `/etc/logrotate.conf`, not just your file, matters. Run on its own, `/etc/logrotate.d/orders` lacks Debian's defaults, `create` among them. Part 2 shows what that costs.

**One trap in the pattern.** Your rule ends in .log, and that matters. A pattern that ends in a bare star would also match the files that were already rotated. The next run would rotate those again, and so on, until the folder is full of files with longer and longer names. logrotate's manual warns about it ([logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html)).

```quiz
question: "rotate 7 with daily, and compress. How many old copies of orders.log can exist at once?"
choices:
  - text: "Seven: orders.log.1 to orders.log.7.gz; an eighth is deleted"
    correct: true
    why: "rotate N keeps N old files; the oldest beyond that is removed."
  - text: "Seven days' worth, however many files that is"
    why: "The count is of files, not days; maxsize can make several in a day."
  - text: "Unlimited, until the disk is full"
    why: "That is what happens without a rule."
```

## Part 2 — The program that kept writing

### The idea

**Why.** A rotation renames the file, but `orders` writes through its file descriptor, not the name (Concepts). So after a rename it keeps filling the "old" file.

**How.** A `postrotate` script sends `orders` SIGHUP after each rotation. `orders` then closes its descriptor and opens `orders.log` by name, which gives it the new file. The card shows a rotation without and then with the signal.

```show
title: "orders keeps its file open"
text: "Step through a rotation with and without telling orders."
simplifies: "The descriptor is drawn as an arrow from orders to a file."
stage:
  nodes:
    orders: {at: [80, 140], icon: "⚙", label: "orders (fd 3)"}
    cur: {at: [400, 60], icon: "▤", label: "orders.log"}
    old: {at: [400, 220], icon: "▤", label: "orders.log.1"}
  links:
    - orders-cur
    - orders-old
start:
  ports:
    orders:cur: {text: "fd 3 writes here", tone: ok}
simulate:
  - caption: "orders opened orders.log at start and writes through descriptor 3 (fd 3)."
    send: [{from: orders, to: cur, label: "order …"}, {from: orders, to: cur, label: "order …", at: 0.5}]
  - caption: "logrotate renames the file. The descriptor follows the file, not the name: orders now writes into orders.log.1."
    ports: {orders:cur: null, orders:old: {text: "fd 3 writes here", tone: warn}}
    send: [{from: orders, to: old, label: "order …", color: "#e8590c"}, {from: orders, to: old, label: "order …", color: "#e8590c", at: 0.5}]
  - caption: "postrotate sends SIGHUP. orders closes the descriptor and opens orders.log by name: a new file."
    ports: {orders:old: null, orders:cur: {text: "fd 3 writes here", tone: ok}}
    send: [{from: orders, to: cur, label: "reopened", color: "#2b8a3e"}]
  - caption: "The result: new lines go to the new orders.log, and orders.log.1 stops growing, so the next rotation can compress it."
    ports: {old:orders: {text: "closed", tone: info}}
```

```show
title: "Where orders writes, after the rotation"
text: "Step through Part 2's check on srv1: the forced rotation, the folder, and the file orders' descriptor points at."
simplifies: "Output from this lab's run; ls's total line is left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-journal-rotation Part 2 on srv1 (this lab's run)"}
simulate:
  - caption: "logrotate -f rotates now, whatever the schedule: orders.log is renamed orders.log.1."
    run:
      cmd: logrotate -f /etc/logrotate.d/orders; sleep 3; ls -l /var/log/orders
      out: "-rw-r--r-- 1 root root 8259 Dec 15 17:26 orders.log.1"
      hl: {"orders.log.1": warn}
  - caption: "orders' open files live in its /proc folder. Descriptor 3 still points at the same file, now named orders.log.1: a descriptor follows the file, not its name. So orders goes on writing into the rotated file."
    run:
      cmd: ls -l /proc/$(pgrep -x orders)/fd | grep orders
      out: "l-wx------ 1 root root 64 Dec 15 17:26 3 -> /var/log/orders/orders.log.1"
      hl: {"3 -> /var/log/orders/orders.log.1": bad}
  - caption: "After Task 2 adds a postrotate that sends SIGHUP, orders reopens its file by name and says so as the first line of the new orders.log."
    run:
      cmd: head -1 /var/log/orders/orders.log
      out: "17:26:34 orders[302]: reopened /var/log/orders/orders.log"
      hl: {"reopened /var/log/orders/orders.log": ok}
```

First see the problem. Force one rotation with your rule as it is, and look:

```bash on:srv1
logrotate -f /etc/logrotate.d/orders; sleep 3
ls -l /var/log/orders
ls -l /proc/$(pgrep -x orders)/fd | grep orders
```

1. `logrotate -f /etc/logrotate.d/orders; sleep 3`: force a rotation using only your file, then wait three seconds while `orders` writes.
2. `ls -l /var/log/orders`: the files in the folder, with sizes.
3. `ls -l /proc/$(pgrep -x orders)/fd | grep orders`: the files `orders` has open. `pgrep -x orders` prints the process number of the program named exactly `orders`. `/proc/NUMBER/fd` holds one entry per open file descriptor, each pointing at its file (proc_pid_fd(5)).

```text
total 12
-rw-r--r-- 1 root root 8259 Dec 15 17:26 orders.log.1
l-wx------ 1 root root 64 Dec 15 17:26 3 -> /var/log/orders/orders.log.1
```

- **`orders.log.1`, 8259 bytes**: the renamed file. There is no new `orders.log` at all, because run on its own your file has no `create` (Part 1).
- **`3 -> /var/log/orders/orders.log.1`**: descriptor 3 of `orders` points at the renamed file. The `w` in `l-wx------` shows it is open for writing.

So `orders` is still writing into `orders.log.1`. Rotated this way, the "old" file keeps growing, and the next run would rename it again.

**Why this one is easy to miss.** Nothing fails. logrotate reports success, the folder has the right names, and the log is being written. You notice weeks later: the disk is filling although "rotation is on", or the newest lines are in the file marked as old. The check that finds it at once is the one you just ran, comparing the names in the folder with what the program really has open.

**Predict.** Task 2 sends `orders` one SIGHUP by hand before it rotates, although the new `postrotate` will send one anyway. Why is the first one needed?

**Task 2.** Make `orders` reopen its log after each rotation, get it writing to `orders.log` again, and rotate with the full configuration:

```bash on:srv1
sed -i 's/^    notifempty$/    notifempty\n    postrotate\n        systemctl kill -s HUP orders.service\n    endscript/' /etc/logrotate.d/orders
cat /etc/logrotate.d/orders
systemctl kill -s HUP orders.service; sleep 2
logrotate -f /etc/logrotate.conf; sleep 3
ls -l /var/log/orders
head -1 /var/log/orders/orders.log
```

1. `sed -i 's/…/…/' /etc/logrotate.d/orders`: edit the rule in place (`-i`). It finds the line `    notifempty` and puts three lines after it: `postrotate`, the command, and `endscript`. Each `\n` is a line break.
2. `cat /etc/logrotate.d/orders`: check the edited rule.
3. `systemctl kill -s HUP orders.service; sleep 2`: send SIGHUP to the service's processes now, then wait.
4. `logrotate -f /etc/logrotate.conf; sleep 3`: force a rotation with the whole configuration, Debian's defaults included. This forces every rule in it, not only yours.
5. `ls -l /var/log/orders`: the files and their sizes.
6. `head -1 /var/log/orders/orders.log`: the first line of the new `orders.log`.

### What happened

```text
-rw-r--r-- 1 root root  376 Dec 15 17:26 orders.log
-rw-r--r-- 1 root root  376 Dec 15 17:26 orders.log.1
-rw-r--r-- 1 root root 5304 Dec 15 17:26 orders.log.2.gz
17:26:34 orders[302]: reopened /var/log/orders/orders.log
```

The first three lines are `ls -l`; the last is `head -1`. Read the three files from the oldest:

- **`orders.log.2.gz`, 5304 bytes**: the `orders.log.1` from before, the file that kept growing. This rotation compressed it, one round late because of `delaycompress`.
- **`orders.log.1`, 376 bytes**: the `orders.log` your first SIGHUP made. `orders` opened `orders.log` by name, which created it, and wrote a few lines in it before the forced rotation renamed it.
- **`orders.log`, 376 bytes**: the new file. Debian's `create` made it, and the `postrotate` SIGHUP made `orders` open it. So its first line, from `head -1`, says `reopened`.

The first SIGHUP was needed because nothing was named `orders.log`. Without it, the pattern `*.log` would match no file, and `missingok` would let logrotate skip the rule quietly.

`systemctl kill -s HUP` sends the signal to the service's processes without needing their process numbers (systemctl(1)). Wait a few seconds and run `ls -l /var/log/orders` again: only `orders.log` grows.

**Why the order inside a rotation is safe.** logrotate makes the new file first, then runs your script, then compresses ([logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html)). So when the signal arrives, the new file already exists with the right owner and mode, and the program only has to open it. And because compressing comes last, the program has been told to let go of the old file before anything touches its contents.

**The other way.** `copytruncate` would also work without `orders`' help. logrotate copies the file and empties the original, so the descriptor stays valid. logrotate(8) warns that lines written between the copy and the emptying are lost, and that the program must open its file in append mode, where every write goes to the current end of the file. Use it for programs that can't reopen their logs.

```quiz
question: "A program can't reopen its log on any signal, and you can't restart it daily. Which directive keeps its log in check?"
choices:
  - text: "copytruncate, accepting that a few lines may be lost at each rotation"
    correct: true
    why: "The file is copied and emptied in place, so the program's open descriptor keeps working."
  - text: "create, so it gets a new file"
    why: "The program keeps writing to the renamed file; create only makes an empty file nobody writes to."
  - text: "delaycompress"
    why: "It delays compression of the newest old file; the program still writes to it."
```

## Part 3 — Rotating a fast log

### The idea

**Why.** `daily` is a minimum interval, and the timer runs logrotate only once a day anyway. A log that grows by a gigabyte an hour would fill a disk long before the next run.

**How.** Two changes, in two places:

- `maxsize 1M` in the rule: rotate whenever the file is bigger than 1M, even if a day hasn't passed.
- logrotate run more often. That is a change to its timer, not to the rule, because logrotate only checks `maxsize` when it runs.

**Why both are needed.** The size limit is only a question that logrotate asks when it runs. If it runs once a day, the answer comes once a day, however fast the file grows. The manual says the same about hourly rules: they do nothing unless you also make logrotate run every hour ([logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html)). The journal has no such gap, because journald checks its size each time a file has to grow.

```show
title: "Size and time together"
text: "Step through hourly runs with maxsize 1M."
simplifies: "Two runs and one file. No real sizes are drawn: the file is either under or over 1M. logrotate checks the state file and the size on each run."
stage:
  nodes:
    timer: {at: [60, 140], icon: "⏱", label: "logrotate.timer"}
    lr: {at: [270, 140], kind: server, label: "logrotate"}
    log: {at: [480, 140], icon: "▤", label: "orders.log"}
  links:
    - timer-lr
    - lr-log
tables:
  runs:
    columns: [time, orders.log size, "rotate?"]
    rows: []
simulate:
  - caption: "With OnCalendar=hourly the timer starts logrotate every hour. At this run the file is still small, and the daily rule isn't due."
    send: [{from: timer, to: lr, label: "10:00"}, {from: lr, to: log, label: "check", at: 0.5}]
    tables: {runs: {set: [["10:00", "under 1M", "no: under 1M, rotated today"]]}}
  - caption: "An hour later the file has passed 1M: maxsize rotates it although a day hasn't passed."
    send: [{from: timer, to: lr, label: "11:00"}, {from: lr, to: log, label: "rotate", at: 0.5, color: "#2b8a3e"}]
    tables: {runs: {set: [["10:00", "under 1M", "no: under 1M, rotated today"], ["11:00", "over 1M", "yes: bigger than maxsize"]]}}
  - caption: "The result: the file is rotated within an hour of passing 1M. How big it gets depends on how much it grows in one hour between runs."
    ports: {log:lr: {text: "rotated", tone: ok}}
```

**Predict.** A drop-in for `logrotate.timer` with only `OnCalendar=hourly`: how many times a day will the timer fire?

**Task 3.** Add `maxsize 1M` to the rule and make logrotate run every hour:

```bash on:srv1
sed -i 's/^    daily$/    daily\n    maxsize 1M/' /etc/logrotate.d/orders
mkdir -p /etc/systemd/system/logrotate.timer.d
printf '[Timer]\nOnCalendar=hourly\n' > /etc/systemd/system/logrotate.timer.d/hourly.conf
systemctl daemon-reload
systemctl show logrotate.timer -p TimersCalendar --value
```

1. `sed -i 's/^    daily$/    daily\n    maxsize 1M/' …`: add the line `maxsize 1M` after `daily` in your rule.
2. `mkdir -p /etc/systemd/system/logrotate.timer.d`: make the timer's drop-in folder (`-p`: no error if it exists).
3. `printf '[Timer]\nOnCalendar=hourly\n' > …hourly.conf`: a drop-in with a `[Timer]` section and one setting.
4. `systemctl daemon-reload`: make systemd read unit files and drop-ins again.
5. `systemctl show logrotate.timer -p TimersCalendar --value`: print only the timer's calendar schedules (`-p` picks the property, `--value` drops its name).

Then fix the drop-in as the output suggests, and check again:

```bash on:srv1
printf '[Timer]\nOnCalendar=\nOnCalendar=hourly\n' > /etc/systemd/system/logrotate.timer.d/hourly.conf
systemctl daemon-reload; systemctl restart logrotate.timer
systemctl show logrotate.timer -p TimersCalendar --value
systemctl list-timers logrotate.timer --no-pager
```

1. The new drop-in has an empty `OnCalendar=` line before `OnCalendar=hourly`.
2. `systemctl daemon-reload; systemctl restart logrotate.timer`: read it, and restart the timer so it plans its next run again.
3. `systemctl show …`: the schedules again.
4. `systemctl list-timers logrotate.timer --no-pager`: when the timer runs next, and when it last ran.

### What happened

```text
{ OnCalendar=*-*-* *:00:00 ; next_elapse=Tue 2026-12-15 18:00:00 UTC }
{ OnCalendar=*-*-* 00:00:00 ; next_elapse=Wed 2026-12-16 00:00:00 UTC }
{ OnCalendar=*-*-* *:00:00 ; next_elapse=Tue 2026-12-15 18:00:00 UTC }
NEXT                            LEFT LAST                        PASSED UNIT            ACTIVATES
Tue 2026-12-15 18:57:42 UTC 1h 31min Tue 2026-12-15 17:24:59 UTC      - logrotate.timer logrotate.service
```

**How to read a schedule.** Each `{ … }` line is one schedule. `OnCalendar=` is written out as year-month-day, then hours:minutes:seconds, where `*` means "any" (systemd.time(7)). So `*-*-* *:00:00` is every day, every hour, on the hour: `hourly`. `*-*-* 00:00:00` is every day at midnight: `daily`. `next_elapse` is the next time it matches.

**The first block** printed two lines: the first drop-in added a second schedule. `OnCalendar=` is a list, so the timer had both hourly and daily.

**The second block** printed one line. An empty `OnCalendar=` first clears the list (systemd.timer(5)), which left only hourly.

**The timer table** has one row:

| Column | Here | Means |
|---|---|---|
| `NEXT` | `18:57:42` | when the timer will next start logrotate |
| `LEFT` | `1h 31min` | how long until then |
| `LAST` | `17:24:59` | when it last started it |
| `UNIT`, `ACTIVATES` | `logrotate.timer`, `logrotate.service` | the timer, and the service it starts |

The next run is not on the hour, at 18:00, because Debian's `RandomizedDelaySec=1h` still applies: up to an hour is added at random.

Every run now checks `maxsize`, so `orders.log` never gets much past 1M before it is rotated.

**What is still not covered.** An hour is a long time for a program in trouble. If a bug makes a service write the same error thousands of times a second, the disk can fill well before the next run. Rotation tidies normal growth; it is no defense against a flood. For that you need room to spare, a file system for logs of their own, and a warning that arrives before the disk is full.

```quiz
question: "maxsize 1M is in the rule, but logrotate.timer still runs daily. orders.log grows 5M an hour. How big can it get?"
choices:
  - text: "About a day's growth, around 120M: maxsize is only checked when logrotate runs"
    correct: true
    why: "logrotate does nothing between runs; the timer decides how often it looks."
  - text: "1M: logrotate watches the file"
    why: "logrotate is not a daemon; it runs and exits."
  - text: "2M: maxsize rotates at twice its value"
    why: "It rotates as soon as the file is bigger than the size, at the next run."
```

## Summary

- Rotation keeps a fixed number of old log files and deletes the oldest. The history you keep is the count multiplied by the interval.
- logrotate is not a daemon. A timer starts it, it checks each rule against its state file, and it exits.
- You wrote a rule for the orders log in a file of its own, and tested it with a dry run before it changed anything.
- A program writes through the file descriptor it holds, not through the name. After a rename it keeps writing into the renamed file, and nothing reports an error.
- You fixed that with a script that signals the program after each rotation, so that it opens the new file by name.
- Copying the log and emptying it in place works for programs that can't reopen their log, but lines written between the two steps are lost.
- A size limit is checked only when logrotate runs. You therefore changed the timer to run every hour, clearing its old schedule before setting the new one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Rotation | Renaming the current log, starting a new one and deleting the oldest copy | What rotation means |
| Rule | A file pattern and the directives that apply to it | Where the rules are |
| Directive | One setting in a rule, such as how often to rotate or how many copies to keep | Where the rules are |
| State file | Where logrotate keeps the time it last rotated each file | Who runs it |
| Dry run (debug) | A run that shows what logrotate would do and changes nothing | Who runs it |
| File descriptor | The number the kernel gives a program for a file it has open | The open file |
| postrotate script | Commands logrotate runs after a rotation, typically to tell the program | Part 2 |
| copytruncate | Copying the log and emptying the original in place, instead of renaming it | Part 2 |
| maxsize | The size past which a file is rotated even before its time is up | Part 3 |
| Calendar schedule | A timer's list of times; an empty entry clears the list | Part 3 |

## Verify

```console
labctl check logs-journal-rotation
```

The **Checks** panel runs the same checks.

## Security lens

- A log nobody rotates fills `/var`, and a full disk stops other services from writing, sometimes from working at all: an easy denial of service for anyone who can make a program log a lot.
- Rotation deletes evidence after `rotate` runs. Keep enough history for your investigations, and copy what you must keep to a log server (lab 3).
- `create` gives the new file a mode and owner: make sure a log with private data isn't created readable by everyone. `create 0640 root adm` says it explicitly.
- `postrotate` scripts run as root. A rule file that others can write is a way to run commands as root.

**Who controls the folder?** logrotate normally works as root, renaming and creating files. If an ordinary user can write to the folder, that user could swap a file for a link at the right moment and trick root into writing somewhere else. For such folders logrotate has a directive that makes it work as a named user and group instead ([logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html)). The trick with the link is the lesson's explanation of why that matters.

## Further consideration

1. `orders` reopens its log on SIGHUP. Many programs reread their whole configuration on SIGHUP instead. What could go wrong if a rotation sent SIGHUP to such a program, and how would you check first?
2. With the journal, a program just prints to its output and journald handles size and age. When is a program's own log file still the better choice?

## Reference

- [logrotate(8)](https://manpages.debian.org/trixie/logrotate/logrotate.8.en.html): rules, `include`, `daily`, `rotate`, `compress`, `delaycompress`, `missingok`, `notifempty`, `create`, `postrotate`, `copytruncate` and its warning, `maxsize`, `-d`, `-f`, the state file (Introduction, Concepts, Parts 1–3)
- [systemd.timer(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html): `OnCalendar=` as a list, an empty value resets it, `RandomizedDelaySec=`, `Persistent=` (Concepts, Part 3)
- [systemd.time(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html): `hourly` and `daily` written out as calendar events (Part 3)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `kill -s`, `show -p`, `--value`, `list-timers`, `daemon-reload` (Parts 2–3)
- [proc_pid_fd(5)](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html): `/proc/PID/fd`, a process's open files (Part 2)
- [logrotate, manual source](https://raw.githubusercontent.com/logrotate/logrotate/main/logrotate.8.in): the authors Erik Troan, Preston Brown and Jan Kaluza (Introduction)
- [systemd.timer(5), Debian 13](https://manpages.debian.org/trixie/systemd/systemd.timer.5.en.html): why a random delay helps (Concepts)
