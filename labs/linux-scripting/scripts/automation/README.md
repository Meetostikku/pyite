# Automation: a check script, ShellCheck and a systemd timer

## Introduction

**What this lab is about, and the problem it solves.** The point of a script is that it can run when nobody is there: every hour, at night, on a server with no one logged in. That asks more of it than a run at the prompt. It can't ask questions, nobody reads its screen, and the only thing a scheduler learns from it is its exit status. This lab builds a check script fit for that, has a second program review it, and hands it to a scheduler.

**The story so far.** The primer `bash-primer` tells how Stephen Bourne's shell made a file of commands into a program, and `bash-scripts-conditions` how it decides on exit statuses. The story of this lab is the story of the schedulers.

**Where cron comes from.** cron is the classic Unix scheduler, and Version 7 Unix already had one: its start-up script launched /etc/cron at boot ([Version 7 Unix, /etc/rc](https://minnie.tuhs.org/cgi-bin/utree.pl?file=V7/etc/rc)). The cron that Debian ships is Vixie Cron, and its manual page names Paul Vixie as the author ([cron(8), Debian](https://manpages.debian.org/bookworm/cron/cron.8.en.html)).

**Timers in systemd.** The 2010 article in which Lennart Poettering introduced systemd already lists timers as planned work. They were to do what cron does, both for calendar times and for "this long after it last ran" ([Poettering, April 2010](https://0pointer.de/blog/projects/systemd.html)). The table of timer settings in Concepts below shows both kinds.

**Where this lab fits.** This is lab 5 of a series of five: conditions (lab 1), arguments and loops (lab 2), functions and errors (lab 3), expansions and arrays (lab 4) and automation (lab 5). The text refers to them by these numbers. It follows `bash-scripts-expansions` and ends the series. Next in the module come the reading `bash-reading-python`, then `bash-git`, which keeps these scripts in Git, and `bash-troubleshooting`, which fixes broken ones. You don't need to know systemd: the Concepts section introduces the journal, services and timers.

## Before you start

- `bash-scripts-expansions`: arrays, `${var##*/}`, `$( )` and `$(( ))`.
- `bash-scripts-functions-errors`: functions, `set -euo pipefail`, exit statuses.
- `shell-files-find`: `find -mtime`, `-print0`.

The module primer, `bash-primer`, explains how the kernel starts a script from its `#!` line and what exit codes mean. This lab relies on both.

## Scenario

The pieces are ready: `backup-check`, `backup-age`, `log-summary`. What the office really needs is one check that runs by itself every hour. Nobody should have to sit at a terminal for it, and its answer should land where an administrator looks: the system journal. In this lab you write that check, `srvcheck`. You also let ShellCheck review a colleague's clean-up script, and then hand `srvcheck` to systemd to run every hour.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

The lab starts with every script from labs 1 to 4 in `/usr/local/bin`. Open a terminal on `srv1`; you are `root`.

**What's real here.** Everything you run in this lab is the real thing: bash, ShellCheck 0.10.0, `logger`, the systemd journal, and systemd services and timers. Two things differ from a physical server. First, `srv1` is a container: a Debian 13 system that shares the kernel of the lab's virtual machine (VM) instead of booting its own. systemd still runs inside it as its first process, so units, timers and the journal work as they do on a real server.

Second, the disk that `df /` measures is the VM's disk, which all the lab's containers share, so your percentage will differ from the 41% shown here.

The lab never reboots `srv1`, so you won't see `Persistent=true` catch up a missed run. The timer itself does fire at the top of each hour for as long as the lab runs.

## Concepts for this lab

### A script that runs with nobody watching

When you run a script yourself, you see its errors and can answer its questions. When a timer runs it, nobody does. A script started by a timer has no terminal and no one to read a question. Its environment is set by systemd, not by your `~/.bashrc`, so anything you set up there is missing.

**Why this breaks so many first attempts.** A script written at a prompt picks up help it never asked for: a folder it happens to be in, a longer search path, a person who can press "y". None of that is written down in the script, so nobody misses it until the first run at night. The habits in the table have one thing in common. Each one turns something the script used to *assume* into something it *says*.

Each row below is one habit that makes a script safe to run like that. You met most of them in labs 1 to 4; `srvcheck` puts them together:

| Need | How `srvcheck` does it | Learned in |
|---|---|---|
| say which interpreter runs it | `#!/bin/bash` on line 1 (the kernel reads it on `exec`) | `bash-primer` |
| stop on unexpected errors | `set -euo pipefail` | lab 3 |
| be configurable without editing | `getopts` for `-q`, `-d DIR`, `-a DAYS` | lab 2 |
| answer in a way programs understand | exit status 0 (all good), 1 (a problem), 2 (misused) | lab 1 |
| leave a record | `logger` into the journal | this lab |
| use full paths or a known `PATH` | it lives in `/usr/local/bin`, on systemd's default `PATH` | `shell-environment-variables` |

### logger and the journal

A script that runs unattended needs somewhere to leave its answer. On Linux that place is the system log. `logger` sends one message to the system log, which on Debian 13 is the systemd journal (logger(1)). Think of `logger` as `echo` for the log: the message goes to the journal instead of the terminal, with a time stamp and a label attached.

**Why not simply write a file?** You could, and many scripts do. Then you must decide where the file goes, who may read it, and who empties it before the disk fills. The system log has already settled all of that, and it puts your message in order with everything else that happened on the machine at the time.

The authors of the Portable Operating System Interface (POSIX) standard kept logger for scripts just like this one. They felt strongly that a job running with nobody present needs some way to alert the administrator ([POSIX logger, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/logger.html)).

`srvcheck` calls it like this: `logger -t srvcheck -p user.warning -- "message"`.

| Part | Means |
|---|---|
| `-t srvcheck` | the **tag**: the name shown before the message, stored as `SYSLOG_IDENTIFIER`. `journalctl -t srvcheck` finds messages by it. |
| `-p user.warning` | the **facility** and the **priority**, joined by a dot. The facility says which kind of program sent the message; `user` means user-level messages (Request for Comments (RFC) 5424 §6.2.1). The priority says how serious it is. |
| `--` | the message starts here, even if it begins with `-` |
| `"message"` | the text to log |

The priorities come from the same document, the syslog protocol in RFC 5424. There are eight, from `emerg` (0) to `debug` (7), and a lower number is more serious. `srvcheck` uses three of them:

| Priority | Number | `srvcheck` uses it for |
|---|---|---|
| `err` | 3 | the closing summary when it found problems |
| `warning` | 4 | each problem |
| `info` | 6 | each check that passed, and "all checks passed" |

To read the messages back, `journalctl -t srvcheck` shows the messages with that tag. Adding `-p warning` shows only those at warning or worse, that is numbers 0 to 4.

**Why bother choosing a level?** Because the reader will be in a hurry. If every message has the same weight, the one that matters is buried under a day of "all is well". The level is a promise from the person who wrote the script to the person who reads the log at three in the morning. It only works if you are honest: mark everything as an error, and people stop looking.

### Services and timers

systemd starts programs and keeps track of them. It describes each job in a small text file called a **unit**. Two kinds of unit matter here:

- A **service** unit says *what* to run. `Type=oneshot` means "a program that does its job and exits", and systemd waits for it to finish.
- A **timer** unit says *when* to start a service of the same name. `systemctl enable` hooks it into `timers.target`, so it is armed at every boot (systemd.timer(5)).

Module 27 (`linux-systemd`) teaches units and timers in depth; `systemd-units-timers` is its timer lab. This lab uses only what `srvcheck` needs:

| Setting | Means | Example |
|---|---|---|
| `OnCalendar=` | at times on the calendar, like cron | `hourly` is `*-*-* *:00:00` |
| `OnUnitActiveSec=` | this long after the service last started | `OnUnitActiveSec=1h` |
| `OnBootSec=` | this long after boot (a first start for `OnUnitActiveSec=`) | `OnBootSec=5min` |
| `Persistent=true` | with `OnCalendar=`: if a run was missed while the host was off, run once at boot | |

**Why two files instead of one line.** With cron, the time and the command share a line. systemd keeps them apart, and that has a practical benefit. You can start the service by hand, in exactly the surroundings the timer gives it, without touching the schedule. You can also change the schedule without touching the command. The price is more typing, and two files that must agree on a name.

## Part 1 — `srvcheck`: a script fit to run unattended

### The idea

`srvcheck` asks two questions an administrator would ask every morning. Is the newest backup there, with data in it, and recent? Is the disk filling up? It answers on the terminal when someone runs it. It always answers in the journal too, so the answer is there afterwards, whoever (or whatever) ran it.

### How it works

Read the script in Task 1 one piece at a time. Each row below is one piece, in the order it appears:

| Piece | What it does |
|---|---|
| `dir=`, `max_age=`, `max_used=` | the defaults: where the backups are, how many days old the newest one may be (2), and how full `/` may be (90%) |
| `usage()` | prints the usage line to standard error (`>&2`) and exits with 2, which means "you called me wrongly" |
| `report PRIORITY MESSAGE` | the one function that talks. It calls `logger -t srvcheck -p "user.$1" -- "$2"`, and echoes the message unless `-q` was given. |
| `while getopts qd:a: opt` | reads the options `-q`, `-d` and `-a`. A colon after a letter means that option takes a value, which arrives in `$OPTARG`. An unknown option makes `opt` hold `?`, so the `*)` branch calls `usage`. |
| `shift $((OPTIND - 1))`, then `if [[ $# -gt 0 ]]` | drops the options that were read. Anything left over is a mistake, so it calls `usage`. |
| `shopt -s nullglob` … `shopt -u nullglob` | with `nullglob` on, a pattern that matches no file becomes nothing. The array is then empty, instead of holding the pattern's own text. It is switched off again straight after. |
| `newest=${backups[-1]}` | the last element of the array. Bash sorts a pattern's matches by name, and the dated names sort oldest first, so the last one is the newest (lab 4). |
| `age=$(( (… - …) / 86400 ))` | `date +%s` is the time now, in seconds since 1970. `stat -c %Y` is the time the file was last modified, in the same units. The difference, divided by the 86,400 seconds in a day, is the age in whole days. |
| `[[ ! -s $newest ]]` | `-s` is true if the file exists and is larger than zero bytes; `!` turns that round, so the test means "empty". |
| `df --output=pcent / \| tail -n 1 \| tr -dc '0-9'` | `df --output=pcent /` prints a heading line and then the percent of `/` in use. `tail -n 1` keeps the last line. `tr -d` deletes characters, and `-c` means "every character *not* in the list", so only the digits are left. |
| the end | if `problems` is above 0, it reports at `err` and exits 1. Otherwise it reports "all checks passed" and the script ends with status 0. |

Why does the age come from the file's modification time, and not from the date in its name? Because the timer can't trust a name someone typed.

**What the check still can't promise.** A recent file with data in it is a good sign, and no more than that. It could be half an archive, or a perfect copy of the wrong folder. The only full proof of a backup is to restore it. This check is the cheap test that you can afford every hour. A real restore, a few times a year, is the expensive test that tells you whether the cheap one means anything.

```show
title: "One run of srvcheck, from start to the journal"
text: "Step through srvcheck run by hand on srv1, with the backups as they are. Each line is a question srvcheck asks or a message it sends."
simplifies: "logger hands each message to the journal through a socket; the journal is drawn as one box and each message as one arrow."
stage:
  nodes:
    you: {at: [40, 130], icon: "⌨", label: "srvcheck"}
    backup: {at: [260, 40], icon: "📁", label: "/srv/backup"}
    disk: {at: [260, 220], icon: "💽", label: "df /"}
    journal: {at: [500, 130], icon: "📚", label: "journal"}
  links:
    - you-backup
    - you-disk
    - you-journal
tables:
  "srvcheck":
    columns: [check, result, priority]
    rows: []
simulate:
  - caption: "The array holds the four backups, sorted by name, so the last is the newest. stat says it was modified 1 day ago, under the 2-day limit, and -s says it is not empty."
    send: [{from: you, to: backup, label: "newest?", color: "#1c7ed6"}, {from: backup, to: you, label: "…-14.tar.gz, 1 day", color: "#2b8a3e", at: 0.7}]
    tables: {"srvcheck": {set: [[backup, "ok, 1 days old", info]]}}
  - caption: "report info sends backup ok … to the journal, tagged srvcheck. It also prints it, because -q was not given. info is the priority for a check that passed."
    send: [{from: you, to: journal, label: "info: backup ok", color: "#2b8a3e"}]
  - caption: "df says / is 41% in use. That is under the 90% limit, so it is reported at info too."
    send: [{from: you, to: disk, label: "pcent", color: "#1c7ed6"}, {from: disk, to: you, label: "41%", color: "#2b8a3e", at: 0.7}, {from: you, to: journal, label: "info: disk ok", color: "#2b8a3e", at: 1.4}]
    tables: {"srvcheck": {set: [[disk, "41% in use", info]]}}
  - caption: "No problems were counted, so the last message is all checks passed and the script exits 0. In the end the journal holds three info messages. With a problem it would log a warning, then a summary at err, and exit 1."
    send: [{from: you, to: journal, label: "info: all checks passed", color: "#2b8a3e"}]
    ports: {you:journal: {text: "exit 0", tone: ok}}
    tables: {"srvcheck": {set: [[summary, "all checks passed", info]]}}
```

**Predict.** What will `srvcheck -d /nope` print, at what priority will its messages reach the journal, and what exit status will it give?

**Task 1.** Write `/usr/local/bin/srvcheck`, then run it three ways and read the journal:

```bash on:srv1
cat > /usr/local/bin/srvcheck <<'EOF'
#!/bin/bash
# srvcheck: check the newest backup and the space on /, and log the result to the journal.
# usage: srvcheck [-q] [-d DIR] [-a DAYS]
set -euo pipefail

dir=/srv/backup   # where the backups are
max_age=2         # days before the newest backup counts as too old
max_used=90       # percent of / in use before it counts as a problem
quiet=no

usage() {
  echo "usage: srvcheck [-q] [-d DIR] [-a DAYS]" >&2
  exit 2
}

# report PRIORITY MESSAGE: send MESSAGE to the journal, and to the terminal unless -q
report() {
  logger -t srvcheck -p "user.$1" -- "$2"
  if [[ $quiet = no ]]; then echo "$2"; fi
}

while getopts qd:a: opt; do
  case $opt in
    q) quiet=yes ;;
    d) dir=$OPTARG ;;
    a) max_age=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
if [[ $# -gt 0 ]]; then usage; fi

problems=0

shopt -s nullglob
backups=("$dir"/*.tar.gz)
shopt -u nullglob
if [[ ${#backups[@]} -eq 0 ]]; then
  report warning "no backups in $dir"
  problems=$((problems + 1))
else
  newest=${backups[-1]}
  age=$(( ($(date +%s) - $(stat -c %Y "$newest")) / 86400 ))
  if [[ ! -s $newest ]]; then
    report warning "newest backup ${newest##*/} is empty"
    problems=$((problems + 1))
  elif [[ $age -gt $max_age ]]; then
    report warning "newest backup ${newest##*/} is $age days old"
    problems=$((problems + 1))
  else
    report info "backup ok: ${newest##*/}, $age days old"
  fi
fi

used=$(df --output=pcent / | tail -n 1 | tr -dc '0-9')
if [[ $used -gt $max_used ]]; then
  report warning "disk / is $used% full"
  problems=$((problems + 1))
else
  report info "disk ok: / is $used% full"
fi

if [[ $problems -gt 0 ]]; then
  report err "$problems problem(s) found"
  exit 1
fi
report info "all checks passed"
EOF
chmod 755 /usr/local/bin/srvcheck
srvcheck; echo "exit $?"
srvcheck -d /nope; echo "exit $?"
srvcheck -x; echo "exit $?"
journalctl -t srvcheck -p warning --no-pager -n 5
shellcheck /usr/local/bin/srvcheck && echo "ShellCheck: clean"
```

After the script itself, the block runs these commands:

| Command | What it does |
|---|---|
| `chmod 755 /usr/local/bin/srvcheck` | makes the script executable, so you can run it by name |
| `srvcheck; echo "exit $?"` | runs it with the defaults. `$?` holds the exit status of the command just before. |
| `srvcheck -d /nope; echo "exit $?"` | points it at a folder that doesn't exist |
| `srvcheck -x; echo "exit $?"` | gives it an option it doesn't know |
| `journalctl -t srvcheck -p warning --no-pager -n 5` | `-t srvcheck`: only messages with that tag. `-p warning`: only warning or worse. `--no-pager`: print straight to the terminal instead of opening a pager (a program that shows text one screen at a time). `-n 5`: only the five most recent. |
| `shellcheck /usr/local/bin/srvcheck && echo "ShellCheck: clean"` | Part 2 explains ShellCheck. Here it only confirms the script is clean: `echo` runs only if `shellcheck` exits 0. |

### What happened

```text
backup ok: office-2026-12-14.tar.gz, 1 days old
disk ok: / is 41% full
all checks passed
exit 0
no backups in /nope
disk ok: / is 41% full
1 problem(s) found
exit 1
/usr/local/bin/srvcheck: illegal option -- x
usage: srvcheck [-q] [-d DIR] [-a DAYS]
exit 2
Dec 15 17:25:22 srv1 srvcheck[999]: no backups in /nope
Dec 15 17:25:22 srv1 srvcheck[1005]: 1 problem(s) found
ShellCheck: clean
```

Read the output one run at a time:

- **Run 1, the defaults.** Both checks passed, the summary followed, and the exit status was 0.
- **Run 2, `-d /nope`.** There were no backups to find, so that was one warning. The disk check still ran and passed. One problem was counted, so the summary `1 problem(s) found` went out at `err`, and the exit status was 1.
- **Run 3, `-x`.** `getopts` printed its own complaint (`illegal option -- x`), then `usage` printed the usage line and exited 2. Nothing was checked.

The two journal lines read left to right: the date and time, the host (`srv1`), the tag (`srvcheck`), a number in brackets, and the message. The number in `srvcheck[999]` is the process identifier (PID) of each `logger`, one per message. `-p warning` showed only the warning and the error: the `info` lines are in the journal too, but below the cut.

Two more things to know. `srvcheck -a 0` is a quick way to see the "too old" branch (measured: `newest backup … is 1 days old`, exit 1). And the disk figure is the lab VM's disk, which the containers share, so yours will differ.

**Why the disk was still checked after the first problem.** Imagine two faults on the same night. A script that stopped at the first would report the backup, you would repair it, and an hour later the disk would raise a second alarm. Counting the problems and carrying on gives you the whole picture in a single message. This is the opposite of what strict mode does with *unexpected* failures. The difference is that a missing backup is a finding, and this script exists to make findings.

```quiz
question: "srvcheck finds one problem. Which of these does a monitoring tool that runs srvcheck -q see?"
choices:
  - text: "Exit status 1, and the messages in the journal tagged srvcheck"
    correct: true
    why: "-q only stops the echo; logger still writes every message, and exit 1 reports the problem."
  - text: "Nothing, because -q makes the script silent"
    why: "-q silences the terminal only; the journal and the exit status are unchanged."
  - text: "Exit status 0, because the script itself ran without errors"
    why: "srvcheck ends with exit 1 when problems is above 0, whatever went right."
```

## Part 2 — ShellCheck: a second pair of eyes

### The idea

`/usr/local/bin/rotate-uploads` is a colleague's script. It moves scans older than 30 days from `/srv/uploads` to `/srv/archive`. It has run for months, says `moved` for each file, and exits 0. Yet it has never moved a single file with a space in its name.

A person reviewing it might miss that. **ShellCheck** is a static analyzer: it reads a script without running it and reports patterns that are known to break. Each finding has a code you can look up on ShellCheck's wiki.

The idea is older than ShellCheck: since 1978 a command named lint has done the same job for C programs. The fold below has the story.

<details class="deeper"><summary>Going deeper: where tools like ShellCheck come from</summary>

In 1978 Stephen C. Johnson wrote lint, a command that examines C source programs and detects a number of bugs and obscurities, and enforces the type rules of C more strictly than the compilers do ([Johnson, "Lint, a C Program Checker", July 26, 1978](https://wolfram.schneider.org/bsd/7thEdManVol2/lint/lint.pdf)). Its name became the general word for such checkers.

ShellCheck does the same for shell scripts. Vidar Holen began it in 2012 as a chat bot, in a channel where people asked for help with bash. The same questions came up again and again, and he wanted to see how many of them a program could recognize ([Holen, "Lessons learned from writing ShellCheck"](https://www.vidarholen.net/contents/blog/?p=859)). Holen's article says it was designed to be as helpful as possible on the first pass, since each script would be checked once.

</details>

### See it

`cat` shows the script, `ls` shows the files waiting in `/srv/uploads`, and `shellcheck` reviews the script:

```bash on:srv1
cat /usr/local/bin/rotate-uploads
ls /srv/uploads
shellcheck /usr/local/bin/rotate-uploads
```

ShellCheck 0.10.0 on `srv1` reports two codes (trimmed to the first finding of each):

```text
In /usr/local/bin/rotate-uploads line 5:
mkdir -p $dest
         ^---^ SC2086 (info): Double quote to prevent globbing and word splitting.

In /usr/local/bin/rotate-uploads line 6:
for f in $(find $src -name '*.pdf' -mtime +30); do
         ^-- SC2044 (warning): For loops over find output are fragile. Use find -exec or a while read loop.
```

Each finding has the same four parts:

| Part | Example | Means |
|---|---|---|
| `In FILE line N:` | `line 5` | where the problem is |
| the next line | `mkdir -p $dest` | the line itself, copied from the script |
| `^---^` | under `$dest` | marks the exact characters the finding is about |
| code, (severity), message | `SC2086 (info): Double quote …` | the code to look up on the wiki, how serious ShellCheck rates it, and what to do. The severities, from most serious, are error, warning, info and style (shellcheck(1)). |

SC2086 is the lesson of labs 1 and 2, unquoted variables, found mechanically. SC2044 is lab 2's `$(ls)` lesson applied to `find`: the output of `$( )` is split at every space. ShellCheck exits 1 when it has findings and 0 when it has none, so it can stop a commit or a deploy that would add a known bug.

**Why the loop is worse than it looks.** After the split, each piece is also treated as a file name pattern. ShellCheck's page on this warning gives an example in which one file's name happens to look like a pattern that matches another file. One file is then handled twice, and the other not at all ([ShellCheck wiki, SC2044](https://www.shellcheck.net/wiki/SC2044)). With files being *moved*, or deleted, that is a good deal worse than an error message.

Why did nobody notice? Measured, the old script's run looked like success:

```text
moved /srv/uploads/scan
moved old
moved 2.pdf
```

The name `scan old 2.pdf` was split into three words, and the loop ran once for each. Every `mv` failed (`cannot stat '/srv/uploads/scan'`). The `echo` after each one still succeeded, and the script exited 0.

**Why the exit status lied.** Nobody wrote a lie. The script's status is that of its last command, the last command was the one that prints a message, and printing worked. This is the most common way for an unattended job to fail: it reports that it reached the end, and everybody reads that as "it did the work". Months can pass before somebody needs one of the files.

```show
title: "What the old loop does with scan old 2.pdf"
text: "Step through ShellCheck's review of rotate-uploads, the old script's run, and the fixed script's run on srv1."
simplifies: "ShellCheck's output is trimmed to the first finding of each code, and SC2044's long line is cut at the card's width. The old run's output is trimmed to the lines for one of the two old scans, and mv's error messages (cannot stat '/srv/uploads/scan', and so on) are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "bash-scripts-automation README run, ShellCheck 0.10.0 on srv1"}
simulate:
  - caption: "ShellCheck reads the script without running it. Line 6 loops over the output of $(find …): unquoted output is split at every space, so a name with spaces falls apart (SC2044)."
    run:
      cmd: shellcheck /usr/local/bin/rotate-uploads
      out: |
        In /usr/local/bin/rotate-uploads line 5:
        mkdir -p $dest
                 ^---^ SC2086 (info): Double quote to prevent globbing and word splitting.

        In /usr/local/bin/rotate-uploads line 6:
        for f in $(find $src -name '*.pdf' -mtime +30); do
                 ^-- SC2044 (warning): For loops over find output are fragile. Use find -exec or …
      hl: {"SC2044 (warning)": warn, "SC2086 (info)": info}
  - caption: "The old script runs. find prints /srv/uploads/scan old 2.pdf, the split makes three words of it, and the loop runs once per word. Every mv fails, but echo still prints moved, and the script exits 0. Nothing moved."
    run:
      cmd: rotate-uploads
      out: |
        moved /srv/uploads/scan
        moved old
        moved 2.pdf
      hl: {"moved /srv/uploads/scan": bad, "moved old": bad, "moved 2.pdf": bad}
  - caption: "The fixed script: find -print0 ends each name with a NUL byte, a byte a file name can never hold, and while read -r -d '' reads up to it. ShellCheck has nothing to report, and each moved line is now true."
    run:
      cmd: 'shellcheck /usr/local/bin/rotate-uploads && echo "ShellCheck: clean"; rotate-uploads; echo "exit $?"'
      out: |
        ShellCheck: clean
        moved /srv/uploads/scan old 2.pdf
        moved /srv/uploads/scan old 1.pdf
        exit 0
      hl: {"ShellCheck: clean": ok, "moved /srv/uploads/scan old 2.pdf": ok, "moved /srv/uploads/scan old 1.pdf": ok}
  - caption: "The two old scans are in /srv/archive with their spaces intact. scan-new-3.pdf is newer than 30 days, so find never listed it, and it stays."
    run:
      cmd: ls /srv/uploads /srv/archive
      out: |
        /srv/archive:
        scan old 1.pdf
        scan old 2.pdf

        /srv/uploads:
        scan-new-3.pdf
      hl: {"scan old 1.pdf": ok, "scan old 2.pdf": ok, "scan-new-3.pdf": info}
```

**Predict.** After the fix below, which files will be in `/srv/archive`, and which will stay in `/srv/uploads`?

**Task 2.** Fix `rotate-uploads` until ShellCheck says nothing, then run it:

```bash on:srv1
cat > /usr/local/bin/rotate-uploads <<'EOF'
#!/bin/bash
# rotate-uploads: move scans older than 30 days from SRC (default /srv/uploads) to DEST (default /srv/archive)
set -euo pipefail
src=${1:-/srv/uploads}
dest=${2:-/srv/archive}
mkdir -p "$dest"
find "$src" -name '*.pdf' -mtime +30 -print0 | while IFS= read -r -d '' f; do
  mv -- "$f" "$dest/"
  echo "moved $f"
done
EOF
shellcheck /usr/local/bin/rotate-uploads && echo "ShellCheck: clean"
rotate-uploads; echo "exit $?"
ls /srv/uploads /srv/archive
```

What changed, line by line:

| New code | What it does |
|---|---|
| `set -euo pipefail` | a failed command now stops the script, instead of the loop carrying on |
| `mkdir -p "$dest"` | the variable is quoted, so a folder name with spaces stays one argument (SC2086) |
| `find "$src" -name '*.pdf' -mtime +30 -print0` | lists files whose name ends in `.pdf` and whose data was last modified more than 30 days ago (find counts in 24-hour periods). `-print0` ends each name with a null byte instead of a newline. |
| `\| while IFS= read -r -d '' f` | reads one name per pass of the loop into `f`. `-d ''` reads up to the null byte. `IFS=` keeps leading spaces; `-r` keeps backslashes. |
| `mv -- "$f" "$dest/"` | `"$f"` stays one argument whatever the name holds. `--` ends the options, so a name that starts with `-` isn't read as one. |
| `echo "moved $f"` | quoted too, so the name prints exactly as it is |

**Why a null byte.** You need a separator that can never be part of a name. A space can, and so, surprisingly, can a newline. A file name can hold any byte except the null byte and the slash, so the null byte is the one safe choice for a separator.

For years it was an extension found in some systems only (ShellCheck's own page notes that it is not in POSIX find); the 2024 edition of the POSIX standard describes it, and shows it used with a read loop like this one ([POSIX find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)). The cost is that the list is no longer readable on a screen, so keep the plain form for looking and this form for scripts.

### What happened

```text
ShellCheck: clean
moved /srv/uploads/scan old 2.pdf
moved /srv/uploads/scan old 1.pdf
exit 0
/srv/archive:
scan old 1.pdf
scan old 2.pdf

/srv/uploads:
scan-new-3.pdf
```

ShellCheck had nothing left to report. The two old scans moved with their spaces intact, and each `moved` line is now true. `scan-new-3.pdf` is newer than 30 days, so `find` never listed it and it stayed.

`-print0` and `read -d ''` pass each name whole; `shell-files-find` used the same idea with `xargs -0`. The pipe into `while` is fine here, because nothing in the loop has to survive it (lab 2's counter did). With `set -euo pipefail`, a failed `mv` now stops the script with a non-zero status instead of printing `moved`.

ShellCheck would have caught lab 1's bug too: measured on the original `disk-alert`, it reports `SC2071 (error): > is for string comparisons. Use -gt instead.` But it finds patterns, not every bug. It is a reviewer, not a test: Task 2's check still runs the script on a name with spaces.

**How to live with a strict reviewer.** Not every warning is a bug. Sometimes you really do want a value to be split, and ShellCheck can't know that. The bad answer is to switch a whole warning off for every script. The better one is to silence it on that line only, with a comment that gives your reason, so that the next reader knows it was a decision and not an accident.

```quiz
question: "ShellCheck flags the unquoted $f in echo moved $f with SC2086 (Double quote to prevent globbing and word splitting). Why fix it, if echo prints the same text either way?"
choices:
  - text: "Unquoted, $f is also glob-expanded: a name containing * or ? could print other files' names, and runs of spaces collapse"
    correct: true
    why: "SC2086 is about word splitting and globbing; echo just makes the damage harder to see."
  - text: "There is no reason; SC2086 is only style"
    why: "Its severity is info, but the splitting and globbing it describes really happen."
  - text: "Because echo fails on names with spaces"
    why: "echo prints its arguments joined by single spaces; it doesn't fail, it changes the text."
```

## Part 3 — A service and a timer for `srvcheck`

### The idea

cron, the classic scheduler, would run `srvcheck` too. A systemd timer adds things a check needs:

- the run is a unit with a status you can ask for (`systemctl status`);
- its output lands in the journal under the unit's name;
- a missed run can be caught up (`Persistent=true`);
- `systemctl list-timers` shows when it last ran and when it runs next.

**When cron is still a fair choice.** It is a single line, every administrator can read it, and it works on nearly any Unix system. For a small job on a mixed set of machines, that is worth a lot. What it lacks is memory. Ask cron whether last night's run worked, and it can't tell you; it can only mail you the output, if mail is set up at all.

Two files do it: `srvcheck.service` says what to run, and `srvcheck.timer` says when.

### How it works

The service runs `srvcheck -q`. Nobody is watching, so the messages only need to reach the journal once, through `logger`.

When the timer fires, systemd starts `srvcheck.service`, waits for the oneshot to exit, and records the exit status. A status other than 0 marks the unit `failed`, which `systemctl --failed` lists. `systemctl start srvcheck.service` runs it at once, by hand. That is how you test it without waiting for the hour.

**Why the word "failed" is worth having.** With this, one command answers "is anything on this server broken?", for your script and for every other service at once. You didn't have to write any of that. All your script contributed was an honest exit status, which is why the earlier labs made so much fuss about it.

The two unit files in Task 3 are short. Each `[Section]` heading starts a group of settings:

| File | Line | Means |
|---|---|---|
| both | `[Unit]` `Description=` | a short, human-readable title for the unit (systemd.unit(5)) |
| `srvcheck.service` | `[Service]` `Type=oneshot` | a program that does its job and exits; systemd waits for it |
| | `ExecStart=/usr/local/bin/srvcheck -q` | the command to run, by its full path, with `-q` |
| `srvcheck.timer` | `[Timer]` `OnCalendar=hourly` | fire at the top of every hour |
| | `Persistent=true` | if a run was missed while the host was off, run once at boot |
| | `[Install]` `WantedBy=timers.target` | what `systemctl enable` hooks the timer into, so it is armed at every boot |

The diagram shows one hourly run, top to bottom:

```mermaid
sequenceDiagram
  participant T as srvcheck.timer
  participant D as systemd
  participant S as srvcheck.service
  participant J as journal
  T->>D: 18:00:00 (OnCalendar=hourly)
  D->>S: start: run srvcheck -q
  S->>J: logger: backup ok, disk ok, …
  S-->>D: exit 0
  D->>J: Finished srvcheck.service
```

```show
title: "From the timer to a result in the journal"
text: "Step through the timer firing on the hour. Each line is a path a request or a message takes."
simplifies: "systemd's job queue and dependencies are left out; the timer is drawn as sending a message to the service."
stage:
  nodes:
    timer: {at: [40, 130], icon: "⏰", label: "srvcheck.timer"}
    pid1: {at: [260, 130], icon: "⚙", label: "systemd (PID 1)"}
    svc: {at: [480, 40], icon: "📜", label: "srvcheck -q"}
    journal: {at: [480, 220], icon: "📚", label: "journal"}
  links:
    - timer-pid1
    - pid1-svc
    - svc-journal
    - pid1-journal
tables:
  "systemctl list-timers":
    columns: [NEXT, LAST, UNIT]
    rows:
      - ["18:00:00", "-", srvcheck.timer]
simulate:
  - caption: "The table is what systemctl list-timers shows: NEXT is when the timer fires next, LAST when it last fired (- for never). At 18:00:00 the calendar expression *-*-* *:00:00 matches, and the timer asks systemd to start srvcheck.service."
    send: [{from: timer, to: pid1, label: "elapsed", color: "#1c7ed6"}]
  - caption: "systemd starts the service: a new process running /usr/local/bin/srvcheck -q, with no terminal."
    send: [{from: pid1, to: svc, label: "ExecStart", color: "#1c7ed6"}]
    ports: {svc:pid1: {text: "activating", tone: info}}
  - caption: "srvcheck's logger calls put its messages in the journal, tagged srvcheck. Nothing is printed, because of -q, and there is no terminal to print to anyway."
    send: [{from: svc, to: journal, label: "backup ok, disk ok", color: "#2b8a3e"}]
  - caption: "The script exits 0. systemd logs Finished srvcheck.service, LAST becomes 18:00:00 and NEXT moves to 19:00:00. The check ran, left its answer in the journal, and the unit is ready for the next hour."
    send: [{from: svc, to: pid1, label: "exit 0", color: "#2b8a3e"}, {from: pid1, to: journal, label: "Finished", color: "#2b8a3e", at: 0.7}]
    ports: {svc:pid1: {text: "inactive · ok", tone: ok}}
    tables: {"systemctl list-timers": {set: [["19:00:00", "18:00:00", srvcheck.timer]]}}
```

**Predict.** You start the service by hand with `systemctl start srvcheck.service`. Will `systemctl list-timers` then show a time under `LAST`?

**Task 3.** Write the two units, arm the timer, run the service once by hand, and look at the result:

```bash on:srv1
cat > /etc/systemd/system/srvcheck.service <<'EOF'
[Unit]
Description=Office server check: newest backup and disk space

[Service]
Type=oneshot
ExecStart=/usr/local/bin/srvcheck -q
EOF
cat > /etc/systemd/system/srvcheck.timer <<'EOF'
[Unit]
Description=Run srvcheck every hour

[Timer]
OnCalendar=hourly
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now srvcheck.timer
systemd-analyze calendar hourly
systemctl start srvcheck.service
systemctl list-timers srvcheck.timer --no-pager
systemctl status srvcheck.service --no-pager
journalctl -u srvcheck.service --no-pager
journalctl -t srvcheck --no-pager -n 3
```

After writing the files, the block runs these commands:

| Command | What it does |
|---|---|
| `systemctl daemon-reload` | makes systemd read the unit files again, so it sees the two new ones |
| `systemctl enable --now srvcheck.timer` | `enable` links the timer into `timers.target`, so it starts at every boot; `--now` also starts it straight away |
| `systemd-analyze calendar hourly` | shows how systemd reads the calendar expression `hourly`, and when it next matches |
| `systemctl start srvcheck.service` | runs the service once, now, by hand |
| `systemctl list-timers srvcheck.timer --no-pager` | the timer's next and last firing |
| `systemctl status srvcheck.service --no-pager` | the service's state and its last run |
| `journalctl -u srvcheck.service --no-pager` | journal lines that belong to the unit |
| `journalctl -t srvcheck --no-pager -n 3` | the three most recent messages tagged `srvcheck` |

### What happened

```text
  Original form: hourly
Normalized form: *-*-* *:00:00
    Next elapse: Tue 2026-12-15 18:00:00 UTC
NEXT                         LEFT LAST PASSED UNIT           ACTIVATES
Tue 2026-12-15 18:00:00 UTC 31min -         - srvcheck.timer srvcheck.service
    Process: 969 ExecStart=/usr/local/bin/srvcheck -q (code=exited, status=0/SUCCESS)
```

Read it in three pieces:

- **`systemd-analyze calendar`.** `Normalized form` is `hourly` written out in full: `*-*-*` is any year, month and day, and `*:00:00` is any hour at minute 00, second 00 (systemd.time(7)). `Next elapse` is the next time that matches.
- **`systemctl list-timers`.** One row per timer:

  | Column | Value | Means |
  |---|---|---|
  | `NEXT` | `Tue 2026-12-15 18:00:00 UTC` | when it fires next |
  | `LEFT` | `31min` | how long until then |
  | `LAST` | `-` | when it last fired; `-` means never |
  | `PASSED` | `-` | how long ago that was |
  | `UNIT` | `srvcheck.timer` | the timer |
  | `ACTIVATES` | `srvcheck.service` | the service it starts |

- **`systemctl status`.** The `Process:` line names the PID of the run (969), the command it ran, and how it ended. `code=exited` means the program ended by itself, and `status=0/SUCCESS` is its exit status.

`daemon-reload` made systemd read the new files; `enable --now` linked the timer into `timers.target.wants` and started it. `LAST` stayed `-`: it records when the *timer* fired, and starting the service by hand doesn't count. `systemctl status` also showed `TriggeredBy: ● srvcheck.timer`.

<details class="deeper"><summary>Going deeper: why a timer isn't exact to the second</summary>

If you watch the hour change, you may see the check start a little late. That is intended. By default systemd may start a timer at any point within one minute after its time. The manual gives the reason: grouping timers together lets the processor wake up less often, which saves power.

The place within that minute is chosen per host and stays the same, so your server is late by a steady amount ([systemd.timer(5)](https://man7.org/linux/man-pages/man5/systemd.timer.5.html)).

For an hourly check, a minute means nothing. If you do need precision, the AccuracySec= setting narrows the window. The random delay mentioned below has the opposite purpose: it spreads work out, so that a hundred servers don't all contact the same backup host in the same second.

</details>

One measured surprise: `journalctl -u srvcheck.service` showed only some of the script's own messages, while `journalctl -t srvcheck` showed all three every time. So look for a script's own messages by its tag, and for the run itself by the unit.

<details class="deeper"><summary>Going deeper: why journalctl -u missed some of the script's lines</summary>

`journalctl -u srvcheck.service` always showed systemd's own `Starting` and `Finished` lines. Of the script's three messages it showed one in one run and none in another. The script's lines arrive through `logger`, which reaches the journal as a separate short-lived process. Those lines did not always carry the `_SYSTEMD_UNIT=srvcheck.service` field that `-u` matches; `journalctl -o verbose` shows the fields of each line (systemd.journal-fields(7)). The tag, `SYSLOG_IDENTIFIER=srvcheck`, is set by `logger -t` itself, so `-t` finds every one.

</details>

<details class="deeper"><summary>Going deeper: a timer that counts from the last run</summary>

`OnCalendar=hourly` runs at the top of every hour, whenever the host booted. `OnBootSec=5min` plus `OnUnitActiveSec=1h` instead runs five minutes after boot and then an hour after each start; that spreads the load when many hosts boot together, but the runs drift with each restart. `RandomizedDelaySec=` adds a random delay for the same reason. systemd.timer(5) lists them all; module 27 teaches timers in depth.

</details>

```quiz
question: "srvcheck finds an empty backup when the timer runs it. Where does that show?"
choices:
  - text: "systemctl status srvcheck.service shows status=1/FAILURE, systemctl --failed lists it, and journalctl -t srvcheck has the warning"
    correct: true
    why: "systemd records a oneshot's exit status, and a non-zero one leaves the unit failed until the next good run."
  - text: "Only on the terminal of whoever is logged in"
    why: "A service has no terminal; with -q srvcheck prints nothing anyway."
  - text: "Nowhere: timers ignore exit statuses"
    why: "The timer only starts the service; the service unit records how it ended."
```

## Summary

- A script that runs unattended has no terminal, nobody to answer it and not your environment, so it must state everything it used to assume.
- You wrote a server check that tests the newest backup and the disk. It logs each result and exits 0 for good, 1 for a problem and 2 for wrong use.
- The logger command sends a message to the journal with a tag and a priority, so you can find a script's messages and show only the serious ones.
- The check counts problems and carries on, so one run reports everything that is wrong.
- ShellCheck reads a script without running it and names risky patterns by code. It finds patterns, not every bug, so still test the script.
- You repaired a script that printed success for files it never moved. Ending each name with a null byte keeps names with spaces whole.
- A service unit says what to run, and a timer unit says when. The exit status decides whether systemd marks the run as failed.
- You armed an hourly timer and tested its service by hand. The timer's last-run column records only the timer's own firings.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Journal | systemd's log, where unattended jobs leave their messages | logger and the journal |
| Tag | The name shown before a log message, by which you can search | logger and the journal |
| Facility | The kind of program that sent a log message | logger and the journal |
| Priority | How serious a log message is, from 0 to 7; lower is more serious | logger and the journal |
| Unit | A small text file that describes one job to systemd | Services and timers |
| Oneshot service | A service whose program does its job and exits | Services and timers |
| Timer | A unit that says when to start a service of the same name | Services and timers |
| Static analyzer | A tool that examines a program without running it | Part 2 |
| Null byte | The one safe separator for file names, because no name can contain it | Part 2 |
| Calendar expression | The text that says at which times a timer fires, such as hourly | Part 3 |

## Verify

```console
labctl check bash-scripts-automation
```

The **Checks** panel runs the same checks.

## Security lens

- A script that root runs from a timer is a privilege: whoever can write `/usr/local/bin/srvcheck` or the unit files gets root at the next hour. Notice it: `ls -l /usr/local/bin/srvcheck /etc/systemd/system/srvcheck.*` should show root as owner and no write bit for group or others.
- Attackers hide in timers and cron because nobody reads them: `systemctl list-timers --all` and `systemctl cat` on each unfamiliar timer are part of a routine check.
- `logger` lets any local user write any tag: a message tagged `srvcheck` proves nothing about who sent it. `journalctl -t srvcheck -o verbose` shows `_UID` and `_PID`, which the journal fills in itself.
- `srvcheck` runs as root but needs only to read `/srv/backup` and run `df`. `User=` in the service (and module 32's sandboxing settings) would shrink what a bug in it could do.

## Further consideration

1. `srvcheck` logs every hour even when everything is fine. What would you change so a person is told only when something goes wrong, and what would they lose?
2. The service runs as root. Which user should it run as, what would that user need to be allowed to read, and how would you test the change with `systemctl start` before trusting the timer?
3. `srvcheck` checks one server. The Automation course does the same kind of job in Python, on many devices at once (`py-net-scale`). At what point would you move a check like this from bash to Python, and what would you gain?

## Reference

- GNU Bash manual: [The Set Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Set-Builtin), [Bourne Shell Builtins: getopts](https://www.gnu.org/software/bash/manual/bash.html#index-getopts), [The Shopt Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Shopt-Builtin) (`nullglob`), [Filename Expansion](https://www.gnu.org/software/bash/manual/bash.html#Filename-Expansion) (matches sorted by name), [Bash Conditional Expressions](https://www.gnu.org/software/bash/manual/bash.html#Bash-Conditional-Expressions) (`-s`) and [Bash Builtins: read](https://www.gnu.org/software/bash/manual/bash.html#index-read) (`-r`, `-d`): strict mode, options and the pieces of `srvcheck` and `rotate-uploads` (Parts 1, 2)
- [logger(1)](https://man7.org/linux/man-pages/man1/logger.1.html): `-t`, `-p facility.level`, `--` (Concepts, Part 1)
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1): syslog facilities (`user`: user-level messages) and the severities 0 (Emergency) to 7 (Debug) (Concepts)
- [journalctl(1)](https://man7.org/linux/man-pages/man1/journalctl.1.html): `-t`, `-u`, `-p`, `-n`, `--no-pager`, `-o verbose` (Parts 1, 3)
- [systemd.journal-fields(7)](https://man7.org/linux/man-pages/man7/systemd.journal-fields.7.html): `SYSLOG_IDENTIFIER`, `_SYSTEMD_UNIT`, `_PID`, `_UID` filled in by the journal (Part 3, Security lens)
- GNU Coreutils manual: [df invocation](https://www.gnu.org/software/coreutils/manual/html_node/df-invocation.html), [stat invocation](https://www.gnu.org/software/coreutils/manual/html_node/stat-invocation.html), [date invocation](https://www.gnu.org/software/coreutils/manual/html_node/date-invocation.html) and [tr invocation](https://www.gnu.org/software/coreutils/manual/html_node/tr-invocation.html): `--output=pcent`, `%Y`, `+%s`, `-d` and `-c` (Part 1)
- [ShellCheck wiki: SC2086](https://www.shellcheck.net/wiki/SC2086), [SC2044](https://www.shellcheck.net/wiki/SC2044) and [SC2071](https://www.shellcheck.net/wiki/SC2071): the findings in `rotate-uploads` and the old `disk-alert` (Part 2)
- [shellcheck(1)](https://manpages.debian.org/trixie/shellcheck/shellcheck.1.en.html): severities, exit status 0 with no findings, 1 with findings (Part 2)
- [find(1)](https://man7.org/linux/man-pages/man1/find.1.html): `-mtime +30`, `-print0` (Part 2)
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): the kernel reading the `#!` line (Concepts)
- [systemd.exec(5)](https://man7.org/linux/man-pages/man5/systemd.exec.5.html): the default `PATH` of a service, `User=` (Concepts, Security lens)
- [systemd.unit(5)](https://man7.org/linux/man-pages/man5/systemd.unit.5.html): `Description=`, `[Install]`, `WantedBy=` (Part 3)
- [systemd.service(5)](https://man7.org/linux/man-pages/man5/systemd.service.5.html): `Type=oneshot`, `ExecStart=` (Concepts, Part 3)
- [systemd.timer(5)](https://man7.org/linux/man-pages/man5/systemd.timer.5.html): `OnCalendar=`, `OnUnitActiveSec=`, `OnBootSec=`, `Persistent=`, `RandomizedDelaySec=`, `timers.target` (Concepts, Part 3)
- [systemd.time(7)](https://man7.org/linux/man-pages/man7/systemd.time.7.html): calendar expressions, `hourly` as `*-*-* *:00:00` (Part 3)
- [systemctl(1)](https://man7.org/linux/man-pages/man1/systemctl.1.html): `daemon-reload`, `enable --now`, `list-timers`, `status`, `--failed` (Part 3)
- [POSIX logger, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/logger.html): why a way to alert the administrator from an unattended job was kept in the standard (Concepts)
- [Lennart Poettering, "Rethinking PID 1"](https://0pointer.de/blog/projects/systemd.html): timers planned from the beginning, for calendar times and for time since the last run (Introduction)
- [S. C. Johnson, "Lint, a C Program Checker"](https://wolfram.schneider.org/bsd/7thEdManVol2/lint/lint.pdf): the paper is dated July 26, 1978, and describes what lint detects (Part 2 fold)
- [Vidar Holen, "Lessons learned from writing ShellCheck"](https://www.vidarholen.net/contents/blog/?p=859): ShellCheck's start in 2012 as a chat bot (Part 2 fold)
- [POSIX find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html): null-separated names in the 2024 edition (Part 2)
- [Version 7 Unix, /etc/rc](https://minnie.tuhs.org/cgi-bin/utree.pl?file=V7/etc/rc): the Version 7 start-up script runs /etc/cron (Introduction)
- [cron(8), Debian](https://manpages.debian.org/bookworm/cron/cron.8.en.html): Debian's cron is Vixie Cron, written by Paul Vixie (Introduction)
