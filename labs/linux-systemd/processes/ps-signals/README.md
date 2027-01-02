# Processes, states and signals

## Introduction

**What it is, and the problem it solves.** Every program running on a Linux machine is a process, and the kernel keeps a table of them: who started each one, which user it runs as, and what it is doing at this moment. `ps` and its relatives read that table, so it is where you look first when a server misbehaves. Looking isn't always enough, though. A program stuck in a long calculation, or waiting for something that never comes, reads nothing you send it. You need a way to reach it that doesn't depend on its cooperation.

That way is a **signal**: a short, numbered message the kernel delivers to a process, interrupting whatever it is doing. A signal can ask a program to read its settings again, freeze it, wake it, or end it, and for the last two jobs there is a version the program can't refuse.

**Where it came from.** Unix had signals from its first version, in pieces. The First Edition manual, dated November 1971, has separate system calls to catch an interrupt, a quit and an illegal-instruction trap ([intr(2)](http://man.cat-v.org/unix-1st/2/sys-intr), [quit(2)](http://man.cat-v.org/unix-1st/2/sys-quit), [ilgins(2)](http://man.cat-v.org/unix-1st/2/sys-ilgins), Unix First Edition). By 1979 the Version 7 manual had one call, signal, and listed three sources: the person at the terminal, an error in the program itself, or a request from another program ([signal(2), Version 7](http://man.cat-v.org/unix_7th/2/signal)).

**Where it's used today.** Signals are still how administrators and service managers talk to running programs. nginx, the web server, reads its configuration again when its master process gets `SIGHUP` ([Controlling nginx](https://nginx.org/en/docs/control.html)). And `systemctl stop` ends a service by sending it `SIGTERM`, then `SIGKILL` if it is still there after a timeout ([systemd.kill(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html)).

**Where this lab fits.** This is the module's first hands-on lab, and the first of four in the `systemd-processes` series. The reading `systemd-primer` explained how processes are born and adopted; here you watch them on a live server and send them signals. The series goes on with `systemd-processes-priority` (who gets the processor), `systemd-processes-jobs` (the shell's jobs and hangups) and `systemd-processes-proc-sysctl` (`/proc` and kernel settings).

## Before you start

- `basics-linux-users-processes`: `ps`, `pgrep` and `kill` for the first time.
- `systemd-primer`: what a process, its parent and process 1 are. The primer explains fork, exec, wait, orphans and zombies in depth; this lab gives the short version and lets you watch each one.

This lab is the first of four on processes. In the text, "the next lab" is the one on priorities and "lab 3" the one on the shell's jobs.

## Scenario

`srv1`, the office server, runs a handful of small programs, and three of them need attention:

- `tallyd`, the visitor counter, should greet people with a new message, but nobody wants to stop it to change one line.
- `exporter` has written nothing for a while.
- `reportgen` has hung and won't go away when asked.

In this lab you list what is running and read what state each program is in. Then you talk to the programs the way the kernel lets you: with signals.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1` from the topology; you are `root`. The programs in this lab are small scripts the lab wrote into `/usr/local/bin`, so you can read every one of them with `cat`.

> **What's real here.** `srv1` is a container, not a whole machine. It shares the kernel of the lab's virtual machine (VM), but it has its own numbering of processes, with its own systemd as process 1. Everything this lab does is real: `ps` reads the real process table, and every signal is delivered by the real kernel.
>
> What is made up is the programs. `tallyd`, `exporter` and `reportgen` are short bash scripts standing in for real daemons (a **daemon** is a program that runs in the background with no terminal, such as a web server). `tallyd` reloads its settings on `SIGHUP` the way nginx does, but it is not nginx. The lab started each script with `setsid`, which gives it a session of its own (a session is a group of processes that share one session number), and then left it running.

## Concepts for this lab

### A process is a running program

A program is a file on disk; a **process** is that program running. It has its own memory, its open files and a place in the queue for the processor. The kernel gives every process a number, its **process identifier (PID)**. It also remembers which process started it: the **parent process identifier (PPID)**. Start the same program twice and you get two processes with two PIDs.

Every process except the first has a parent, so the processes on a machine form a tree. At the root sits PID 1, which on `srv1` is systemd. Sometimes a parent dies before its children. Then the kernel hands the children to PID 1, so no process is ever left without a parent. The _exit(2) manual page calls this being "inherited by init".

### Reading the list: ps, pgrep, pstree and top

`ps` prints a snapshot of the processes, like a photograph of the process table:

```bash on:srv1
ps -eo pid,ppid,user,stat,comm --forest
```

| Part | Meaning |
|---|---|
| `-e` | every process, not only the ones in your terminal |
| `-o pid,ppid,user,stat,comm` | the columns to print, in this order |
| `pid`, `ppid` | the process's own number and its parent's number |
| `user` | the user the process runs as |
| `stat` | its state letter (next section) |
| `comm` | the command name, without its arguments |
| `--forest` | indent each child under its parent and draw the `\_` lines |

```text
    PID    PPID USER     STAT COMMAND
      1       0 root     Ss   systemd
     47       1 root     Ss   systemd-journal
    102       1 root     Ss   tallyd
    170     102 root     S     \_ sleep
    106       1 root     Ts   exporter
    140     106 root     Z     \_ sleep
    124       1 root     Ss   cron
    143       1 root     Ss   reportgen
    147       1 root     Rs   encoder
```

(Trimmed; your PIDs will differ.) Read one line at a time. `tallyd` is PID 102, its parent is 1, it runs as `root` and its state is `Ss`. The line under it, `\_ sleep`, is PID 170 with PPID 102: `tallyd`'s child, the `sleep` it uses to wait between log lines.

Every lab program has PPID 1. The lab's start-up script launched them and then ended, so systemd adopted them. Your own shell shows PPID 0, because the terminal reached into the container from outside its process tree.

The other tools look at the same table in other ways:

- `pgrep` finds PIDs by name, so you never copy numbers by hand. `-x` means the name must match exactly: `pgrep -x tallyd` prints `102`. `-a` adds the full command line.
- `pstree -p` draws the same tree as a picture; `-p` adds each PID.
- `top` shows a list that refreshes every few seconds, busiest process first (press `q` to leave). In `top`, `encoder` sits at the top at about 100 % of one central processing unit (CPU). It is the next lab's subject, so leave it alone for now.

### The state letter

The `STAT` column says what each process is doing right now (ps(1), "Process state codes"). Most processes, most of the time, are waiting for something:

| Letter | State | What it means | On `srv1` |
|---|---|---|---|
| `R` | running or runnable | on a processor, or waiting for its turn | `encoder` |
| `S` | interruptible sleep | waiting for something (a timer, input) and will wake for a signal | `tallyd`, most processes |
| `D` | uninterruptible sleep | waiting on the kernel, usually disk input/output, and won't even wake for a signal | rarely seen for long |
| `T` | stopped | frozen by a signal until told to continue | `exporter` |
| `Z` | zombie | finished, but its parent hasn't collected its exit status yet | `exporter`'s child |

Extra letters can follow the first one:

- `s` marks a **session leader**, the first process of a session. Each lab program is one, because the lab started it with `setsid`.
- `N` marks a lowered priority (next lab).
- `+` marks a process in the terminal's foreground.

So `Ts` reads "stopped, and a session leader".

### Signals: small messages from the kernel

A **signal** is a short, numbered message the kernel delivers to a process. Think of a tap on the shoulder with one word: "hang up", "please stop", "carry on". You send one with `kill`, or with `pkill` to pick the process by name. (The name `kill` is historical: it sends any signal.)

**Why programs need a tap on the shoulder.** A program usually learns things by reading: a file, the keyboard, a network connection. That only works when it's looking. A program stuck in a long calculation, or waiting for something that never comes, reads nothing, so how do you tell it to stop? A signal needs no cooperation from the program's main code. The kernel interrupts whatever the program is doing and makes it deal with the message.

A signal can come from three places: the person at the terminal, an error in the program itself, or a request from another program. The Unix manual of 1979 already listed the same three ([signal(2), Version 7](http://man.cat-v.org/unix_7th/2/signal)).

The price of being so simple is that a signal carries almost nothing: a number, not a sentence. "Hang up" can't say why, or which file to read again. The sender and the program have to agree on the meaning beforehand, which is why so much of this lab is about finding out what a given program does with a given number.

The process decides what each signal means to it, within limits (signal(7)). For each signal it has three choices, and its choice is called its **disposition**:

- leave the **default action** in place. For most signals the default is to end the process; for `SIGSTOP` it is to stop, for `SIGCONT` to continue;
- **catch** the signal with a **handler**, a piece of its own code that runs when the signal arrives;
- **ignore** it, so the signal is thrown away on arrival.

Two signals are exceptions: `SIGKILL` and `SIGSTOP` can't be caught, blocked or ignored. The kernel acts on them itself.

| Signal | Number | Default | Used for |
|---|---|---|---|
| `SIGHUP` | 1 | end | "your terminal hung up"; daemons with no terminal use it as "read your settings again" |
| `SIGINT` | 2 | end | Ctrl+C in a terminal |
| `SIGKILL` | 9 | end, can't be refused | the last resort |
| `SIGTERM` | 15 | end | the polite "please exit": the default of `kill` and of `systemctl stop` |
| `SIGCONT` | 18 | continue | wake a stopped process |
| `SIGSTOP` | 19 | stop, can't be refused | freeze a process |
| `SIGTSTP` | 20 | stop | Ctrl+Z in a terminal (lab 3) |

The table has three ways to say "stop" and two ways to say "freeze", and that isn't an accident. The GNU C Library manual explains that the ending signals have different names because they're used for slightly different purposes, so a program may want to treat them differently ([Termination Signals](https://sourceware.org/glibc/manual/latest/html_node/Termination-Signals.html)). Ctrl+C comes from a person at the keyboard, a hangup means the terminal has gone, and the polite request can come from anyone.

The pair that can't be refused is there for you, the administrator. If every signal could be ignored, one buggy or hostile program could make itself impossible to remove. The cost is that a program ended this way gets no warning. So each job has a polite version and a forced one, and good practice is to use the polite one first.

<details class="deeper"><summary>Going deeper: how early signals could get lost</summary>

In Version 7, catching a signal also switched the handler off: the next signal of that kind got the default action again, unless the handler had set itself up once more. The manual admits the flaw under "Bugs": if the same signal arrives again before the handler is back in place, there's no chance to catch it ([signal(2), Version 7](http://man.cat-v.org/unix_7th/2/signal)). Two quick taps, and the second one could end the program.

Linux follows the later POSIX (Portable Operating System Interface) standard, whose signals the manual page calls "reliable". There, a signal can be **blocked**: held back until the program is ready. While a handler runs, its own signal is normally blocked, so a second one that arrives in the middle waits and is delivered afterward. The limit is that standard signals don't queue: several of the same kind that arrive while it is blocked count as one (signal(7), "Signal mask and pending signals" and "Standard signals").

The odd name of the command is old too. The POSIX standard's own notes record a belief that it's misleading, since a signal often isn't meant to end anything. It stayed because every historical system used it, and a change would have broken existing programs ([POSIX, kill(), Rationale](https://pubs.opengroup.org/onlinepubs/9699919799/functions/kill.html)).

</details>

`kill -l` lists them all with their numbers. Write the name (`kill -HUP 102` or `kill -s HUP 102`) rather than the number. The names are the same everywhere, and a few numbers differ between processor architectures.

## Part 1 — SIGHUP: read your settings again

### The idea

`tallyd` reads `/etc/tallyd.conf` when it starts. Change the file and nothing happens: the program read it once and keeps its own copy in memory. Restarting would work, but it loses whatever the program holds (its counter, its open connections). Many daemons offer a third way: send them `SIGHUP` and they read their settings again without stopping. nginx documents exactly this for its master process, and `tallyd` does the same.

**Why the hangup signal, of all things?** Its first job was what its name says. The GNU C Library manual says it reports that the user's terminal is disconnected, perhaps because a network or telephone connection was broken ([Termination Signals](https://sourceware.org/glibc/manual/latest/html_node/Termination-Signals.html)). A daemon has no terminal, so it has no line to lose, and for it the signal has no work to do.

The lesson's reading is that daemon authors therefore gave the spare signal a second job, and some programs document it as "re-read the configuration" (nginx does, as the next paragraph shows). That's a convention between programs and administrators. The kernel knows nothing about it, and that is why you have to check each program's documentation.

A reload can also be safer than a restart. nginx checks the new file's syntax first and then tries to apply it. If that fails, it goes back to the old configuration and carries on serving ([Controlling nginx](https://nginx.org/en/docs/control.html)). A restart with the same mistake in the file could leave you with no web server at all. The trade-off is that a reload only covers what the author wrote code for: some settings of some programs still need a full restart.

### How a handler works

When `kill` sends a signal, the kernel marks it as **pending** on the target process: generated, but not yet delivered (signal(7), "Signal mask and pending signals"). The next time that process runs, the kernel checks the disposition the process set up for that signal. `tallyd` is a bash script, and bash's `trap` command installs a handler (Bash Reference Manual, "Signals"). In the script you will find `trap load HUP`: "on `SIGHUP`, run my function `load`".

You can read the script, and you can also ask the kernel what `tallyd` set up:

```bash on:srv1
cat /usr/local/bin/tallyd
grep -E '^Sig(Ign|Cgt)' /proc/$(pgrep -x tallyd)/status
```

- `/proc/PID/status` is a small text file the kernel keeps for every process, with one fact per line.
- `$(pgrep -x tallyd)` runs `pgrep` first and pastes its answer, `tallyd`'s PID, into the path.
- `grep -E '^Sig(Ign|Cgt)'` keeps only the lines that start with `SigIgn` or `SigCgt`.

```text
SigIgn:	0000000000000006
SigCgt:	0000000000014001
```

`SigIgn` lists the signals the process ignores and `SigCgt` the ones it catches (proc_pid_status(5)). Each is a **bit mask** written in hexadecimal. Picture a row of switches, one per signal: bit 0 is signal 1, bit 1 is signal 2, and in general bit N−1 stands for signal N. A bit that is on means "yes, this signal". To read a mask, split the hexadecimal number into its parts:

| Mask | Made of | Bits on | Signals | Names |
|---|---|---|---|---|
| `SigCgt` 0x14001 | 0x10000 + 0x4000 + 0x1 | 16, 14, 0 | 17, 15, 1 | `SIGCHLD`, `SIGTERM`, `SIGHUP` |
| `SigIgn` 0x6 | 0x4 + 0x2 | 2, 1 | 3, 2 | `SIGQUIT`, `SIGINT` |

So `tallyd` catches `SIGHUP` (the `trap load HUP` you read) and `SIGTERM` (its "saving counts" handler). It also catches `SIGCHLD`, which bash uses to notice its children ending. It ignores `SIGINT` and `SIGQUIT`: bash ignores those in programs started in the background by a script.

```show
title: "The hang-up signal (SIGHUP) runs tallyd's reload handler"
text: "Step through one signal from your shell to tallyd and what tallyd does with it."
simplifies: "The kernel's pending-signal bookkeeping is one step; the log lines are from this lab's run, trimmed to time, PID and message."
scene:
  type: ladder
  from: "systemd-processes-ps-signals, kill -HUP and /var/log/tallyd.log on srv1 (this lab's run)"
  parties: [{you: your shell}, {kernel: kernel}, {tallyd: tallyd (PID 102)}, {conf: /etc/tallyd.conf}]
simulate:
  - caption: "You edit the file with sed. tallyd doesn't notice: it read the file when it started, and its log still says Welcome to the office, visitor 3."
    send: [{from: you, to: conf, label: "sed -i greeting=\"Good morning\""}]
    mark: {tallyd: {text: "Welcome… visitor 3", tone: muted}}
  - caption: "kill -HUP asks the kernel to deliver signal 1, hang-up (SIGHUP), to PID 102. The kernel marks it pending: generated, but not yet delivered."
    send: [{from: you, to: kernel, label: "hang-up: kill(102, SIGHUP)", pdu: {proto: kill(2), pid: "102", sig: "1 (SIGHUP)"}}]
    mark: {kernel: {text: "hang-up pending", tone: info}}
  - caption: "tallyd catches the hang-up: bit 0 of its caught-signals mask (SigCgt) is on. So the kernel runs its handler instead of ending it. The handler is the script's load function, set by trap load HUP."
    send: [{from: kernel, to: tallyd, label: "hang-up (SIGHUP)"}]
    mark: {kernel: null, tallyd: {text: "handler: trap load HUP", tone: info}}
  - caption: "load reads the file again and logs it: read /etc/tallyd.conf: greeting is \"Good morning\". Same PID 102, and the count goes on from 3 to 4: nothing restarted."
    send: [{from: tallyd, to: conf, label: "read"}, {from: conf, to: tallyd, label: "greeting=\"Good morning\"", at: 0.6}]
    mark: {tallyd: {text: "Good morning, visitor 4", tone: ok}}
```

**Predict.** If you only edit the file, what will the next lines of `/var/log/tallyd.log` say? And if a program had no handler for `SIGHUP`, what would `kill -HUP` do to it?

**Task 1.** Change `tallyd`'s greeting to `Good morning` without restarting it: edit the file, then send `SIGHUP` and read the log.

```bash on:srv1
sed -i 's/^greeting=.*/greeting="Good morning"/' /etc/tallyd.conf
tail -2 /var/log/tallyd.log
kill -HUP $(pgrep -x tallyd)
sleep 1; tail -3 /var/log/tallyd.log
pgrep -a tallyd
```

Line by line:

1. `sed -i 's/^greeting=.*/greeting="Good morning"/'` edits the file in place (`-i`). It replaces the whole line that starts with `greeting=` with the new one.
2. `tail -2` shows the last two log lines: what `tallyd` says after the file changed, but before the signal.
3. `kill -HUP` sends signal 1 to the PID that `pgrep` found.
4. `sleep 1` gives the handler a moment; `tail -3` then shows the newest lines.
5. `pgrep -a tallyd` shows the PID and full command line, so you can compare the PID with the one in the log.

### What happened

```text
16:34:37 tallyd[102]: Welcome to the office, visitor 3
16:34:38 tallyd[102]: read /etc/tallyd.conf: greeting is "Good morning"
16:34:38 tallyd[102]: Good morning, visitor 4
```

Each log line is a time, the program name with its PID in brackets, and a message. Until the signal, the log kept the old greeting: the file had changed but the process hadn't. Then the handler's line appeared, "read /etc/tallyd.conf", with the same PID as before. The visitor count went on from 3 to 4 rather than starting again, so `tallyd` never restarted.

A program without a handler would have taken the default action for `SIGHUP`, which is to end. That is why you check a program's documentation before sending it `SIGHUP`: for nginx it means reload, for a plain script it means exit.

```quiz
question: "You send SIGHUP to a program whose SigCgt and SigIgn masks both have bit 0 clear. What happens?"
choices:
  - text: "It ends, because SIGHUP's default action is to terminate"
    correct: true
    why: "With no handler and not ignored, the kernel applies the default action, which for SIGHUP is to end the process."
  - text: "It reads its settings again"
    why: "Reloading is something a program's own handler does; the kernel knows nothing about settings files."
  - text: "Nothing, because SIGHUP only matters to processes with a terminal"
    why: "Any process can receive SIGHUP; without a terminal it simply never gets one unless someone sends it."
```

## Part 2 — Stopped is not dead: SIGSTOP and SIGCONT

### The idea

A stopped process is frozen in place, like a paused video. It keeps its memory, its open files and its PID, but the scheduler never gives it the processor. Someone stopped `exporter`: the lab did, with `SIGSTOP`, three seconds after starting it. It has written nothing since. It looks hung, but nothing is wrong with it.

### How you tell

```bash on:srv1
ps -o pid,stat,cmd -C exporter
tail -2 /var/lib/exporter/metrics; date +%T
ps -o pid,ppid,stat,cmd --ppid $(pgrep -x exporter)
```

- `ps -C exporter` selects processes by command name; `cmd` prints the full command line.
- `tail -2` shows the last two lines `exporter` wrote, and `date +%T` prints the time now, so you can see how old they are.
- `ps --ppid PID` selects the children of that PID: here, `exporter`'s children.

```text
    PID STAT CMD
    106 Ts   /bin/bash /usr/local/bin/exporter
16:34:22 load 2.41 2.02 2.29
16:34:24 load 2.41 2.02 2.29
16:34:39
    PID    PPID STAT CMD
    140     106 Z    [sleep] <defunct>
```

`exporter` is in state `T`, stopped. Its last line was written at 16:34:24, and the clock says 16:34:39: fifteen seconds of silence from a program that writes every two seconds.

Its child shows something else: a **zombie** (`Z`, `<defunct>`). The child, a `sleep 2`, finished on time. But a finished process keeps a small entry in the process table until its parent collects its exit status with a `wait` call (wait(2)). A stopped parent can't call anything, so the entry waits too. A zombie uses no memory or processor, only its table entry. It can't be killed either: it has already ended.

Why keep the entry at all? Because the parent may still ask how its child ended: did the backup succeed, or fail with an error? If the kernel threw the answer away the moment the child ended, a parent that asked one second later would never know. So the kernel keeps a minimum: the PID, how the process ended and what resources it used ([wait(2), Notes](https://man7.org/linux/man-pages/man2/wait.2.html)). The design gives parents a dependable answer, and the cost falls on the machine when a parent never asks: each uncollected child holds a slot in the process table.

```show
title: "exporter stopped, its child a zombie, then both cleared by the continue signal"
text: "Step through ps's lines for exporter and its child, before and after SIGCONT."
simplifies: "Only exporter and its sleep child are shown, from this lab's ps output, with the script path shortened; the two-second loop is reduced to the moments that matter."
scene:
  type: table
  from: "systemd-processes-ps-signals, ps -o pid,ppid,stat,cmd on srv1 (this lab's run)"
tables:
  "ps":
    columns: [PID, PPID, STAT, CMD]
    rows:
      - ["106", "1", Ts, "/bin/bash …/exporter"]
      - ["140", "106", Z, "[sleep] <defunct>"]
simulate:
  - caption: "exporter is stopped (T, and s for session leader). Its last line was written at 16:34:24 and the clock says 16:34:39: fifteen seconds of silence from a program that writes every two."
    mark: {ps: {"106": {STAT: warn}}}
  - caption: "Its child, a sleep 2, finished on time, but a stopped parent can't call wait to collect its exit status. So the child stays a zombie, ended but not collected: Z, <defunct>. It holds only its table entry."
    mark: {ps: {"140": {STAT: muted}}}
  - caption: "kill -CONT sends the continue signal (SIGCONT), which wakes a stopped process whatever handlers it has. exporter goes from T to S: an ordinary waiting process."
    tables: {ps: {set: [["106", "1", Ss, "/bin/bash …/exporter"]]}}
    mark: {ps: {"106": {STAT: ok}}}
  - caption: "The first thing exporter's shell does on waking is collect its finished child (wait). The kernel then frees the zombie's entry. New lines arrive from 16:34:39, with no kill at all."
    tables: {ps: {del: ["140"]}}
```

**Predict.** When `exporter` continues, will the zombie disappear by itself, or will you need to kill it?

**Task 2.** Resume `exporter` and confirm it writes again:

```bash on:srv1
kill -CONT $(pgrep -x exporter)
sleep 3
ps -o pid,stat,cmd -C exporter
tail -2 /var/lib/exporter/metrics; date +%T
```

`kill -CONT` sends `SIGCONT`. The `sleep 3` gives `exporter` time to write a line or two before you look.

### What happened

```text
    PID STAT CMD
    106 Ss   /bin/bash /usr/local/bin/exporter
16:34:39 load 2.37 2.04 2.29
16:34:41 load 2.37 2.04 2.29
```

The state went from `T` to `S`: an ordinary process waiting for its next turn. New lines arrived two seconds apart, starting the moment it woke (16:34:39). The log has a gap for the whole time it was stopped. The first thing `exporter`'s shell did on waking was collect its finished child, so the zombie went away without you touching it.

That is the rule for zombies in general: you never kill a zombie. Either you get its parent to wait for it, or you end the parent, so that process 1 adopts the zombie and collects it.

Freezing has a side effect worth knowing. While a process is stopped, other signals aren't delivered to it. They wait, pending, until it continues. Only the forced kill and the continue signal get through ([GNU C Library manual, "Job Control Signals"](https://sourceware.org/glibc/manual/latest/html_node/Job-Control-Signals.html)). So a polite "please exit" sent to a frozen program seems to be ignored, then takes effect the moment someone wakes it. systemd allows for this: when it stops a service, it sends the continue signal right after the polite one, so that even a suspended process can end cleanly ([systemd.kill(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html)).

```quiz
question: "ps shows 30 zombie children under one long-running parent. What clears them?"
choices:
  - text: "The parent calling wait for them, or the parent ending so that process 1 adopts and collects them"
    correct: true
    why: "A zombie is only an exit status waiting to be collected; whoever is its parent has to collect it."
  - text: "kill -KILL on each zombie"
    why: "A zombie has already ended; there is nothing left to receive a signal."
  - text: "Nothing: zombies use memory and processor time until the machine restarts"
    why: "A zombie uses only its process table entry, and it goes as soon as its status is collected."
```

## Part 3 — When SIGTERM isn't enough

### The idea

`SIGTERM` is a request: "please save what you're doing and exit". A well-behaved program catches it, tidies up and exits, as `tallyd` would (its handler logs "saving counts"). Some programs ignore it, by design or by bug, and then the request goes nowhere.

`SIGKILL` is not a request. The process never sees it: the kernel removes the process itself, with no chance to save anything. That is why it comes last.

What does a program lose without that chance? The GNU C Library manual gives the usual reasons to catch an ending signal: to save the program's state, delete its temporary files, or put the terminal back as it was ([Termination Signals](https://sourceware.org/glibc/manual/latest/html_node/Termination-Signals.html)).

Picture a program halfway through writing a file. Asked politely, it can finish the line and close the file. Removed by the kernel, it leaves half a file behind, and the next program to read it finds the damage. That's why reaching for signal 9 first is a bad habit: it works every time, and the bill arrives later.

### Look before you kill

```bash on:srv1
cat /usr/local/bin/reportgen
grep SigIgn /proc/$(pgrep -x reportgen)/status
```

```text
SigIgn:	0000000000004006
```

Read the mask as in Part 1: 0x4006 is 0x4000 + 0x4 + 0x2, so bits 14, 2 and 1 are on. That is signals 15, 3 and 2: `SIGTERM`, `SIGQUIT` and `SIGINT` are ignored. The last two come from being started in the background, like `tallyd`'s. `SIGTERM` comes from the script itself: `trap '' TERM` sets an empty handler, and an empty trap means "ignore".

```show
title: "The end request (SIGTERM) is thrown away; the kill signal (SIGKILL) never reaches the process"
text: "Step through both signals to reportgen, and what happens to its child, sleep 60."
simplifies: "PIDs and states are from a fresh run of this lab, so they differ from the outputs above; the kernel's checks are one step each."
scene:
  type: ladder
  from: "systemd-processes-ps-signals, kill, pgrep and ps on srv1 (fresh run, Dec 19)"
  parties: [{you: your shell}, {kernel: kernel}, {rg: reportgen (194)}, {sleep: sleep 60 (196)}, {init: systemd (PID 1)}]
start:
  mark: {rg: {text: "ignores 15 (SigIgn 4006)", tone: info}, sleep: {text: parent 194, tone: info}}
simulate:
  - caption: "kill sends its default, the end request (SIGTERM). reportgen's ignored-signals mask (SigIgn) 0x4006 has bit 14 on, signal 15, so the kernel throws SIGTERM away on arrival. A second later ps still shows 194 in state Ss."
    send: [{from: you, to: kernel, label: "please end: kill(194, SIGTERM)"}, {from: kernel, to: rg, label: "end request (SIGTERM)", drop: "ignored", at: 0.6}]
  - caption: "kill -KILL sends signal 9, the kill signal (SIGKILL). No process can catch, block or ignore it, so nothing is delivered to reportgen: the kernel ends it itself."
    send: [{from: you, to: kernel, label: "force end: kill(194, SIGKILL)"}]
    mark: {kernel: {text: ends 194, tone: bad}, rg: {text: killed, tone: bad}}
  - caption: "For a moment 194 is a zombie, ended but not collected: pgrep -a printed 194 [reportgen] <defunct> in this run. Its parent is PID 1, which the kernel tells with the child-ended signal (SIGCHLD); systemd collects the status and the entry goes."
    send: [{from: kernel, to: init, label: "child ended: 194 (SIGCHLD)"}]
    mark: {kernel: null, rg: {text: "<defunct>", tone: muted}, init: {text: "collects 194 (reaps)", tone: ok}}
  - caption: "Ending a parent doesn't end its children. sleep 60 runs on, and the kernel made process 1 its parent: ps shows 196 with parent (PPID) 1."
    mark: {rg: {text: gone, tone: muted}, sleep: {text: parent now 1, tone: warn}}
```

**Predict.** After `SIGKILL`, will `reportgen`'s `sleep 60` die with it?

**Task 3.** Ask `reportgen` politely, check whether it listened, then end it:

```bash on:srv1
kill $(pgrep -x reportgen)
sleep 1; ps -o pid,stat,cmd -C reportgen
kill -KILL $(pgrep -x reportgen)
pgrep -a reportgen || echo gone
ps -o pid,ppid,cmd -C sleep
```

1. `kill` with no signal named sends `SIGTERM`.
2. After a second, `ps` shows whether `reportgen` is still there.
3. `kill -KILL` sends signal 9.
4. `pgrep -a reportgen || echo gone`: `||` runs the second command only if the first fails, so you see `gone` when `pgrep` finds nothing.
5. `ps -C sleep` lists every `sleep` on the server, with its parent. Other programs run `sleep` too; look for the one whose command is `sleep 60`.

### What happened

The plain `kill` returned without an error. That only means the signal was sent: `ps` still showed `reportgen` in state `S`, because it threw `SIGTERM` away. `SIGKILL` ended it at once, and `pgrep` printed `gone`. In the last list, the `sleep 60` line shows PPID 1: adopted by systemd, it lives on until its 60 seconds are up. Ending a parent doesn't end its children.

Use the order you just did in real life: `SIGTERM` first, a few seconds' wait, then `SIGKILL`. `systemctl stop` does the same for services, `SIGTERM` then `SIGKILL` after a timeout (series `systemd-units`).

```quiz
question: "Why does kill -KILL work on reportgen when kill (SIGTERM) didn't?"
choices:
  - text: "SIGKILL can't be caught, blocked or ignored; the kernel ends the process without asking it"
    correct: true
    why: "signal(7) makes SIGKILL and SIGSTOP the two exceptions to a process's own choices."
  - text: "SIGKILL is a stronger version of SIGTERM that reportgen forgot to ignore"
    why: "Even if reportgen tried, it couldn't ignore SIGKILL; the kernel refuses that setting."
  - text: "kill -KILL also kills all of the process's children"
    why: "The child sleep kept running and was adopted by process 1."
```

## Summary

- Every process has a number and a parent, so the processes on a machine form a tree with process 1 at its root.
- The state letter says what a process is doing now: running, sleeping, stopped, or finished but not yet collected.
- A signal is a number and nothing more. For each one, a program takes the default action, catches it with a handler or ignores it.
- The kernel shows which signals a process catches and ignores, as bit masks in its status file.
- You changed the visitor counter's greeting with SIGHUP. Its process number stayed the same, so it never restarted.
- A program with no handler for SIGHUP ends when it gets one, so check its documentation first.
- You resumed the stopped exporter with SIGCONT, and its zombie child went away by itself once the parent could collect it.
- You ended a program that ignored SIGTERM with SIGKILL, which no program can refuse. Its child lived on under process 1.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Process | A program that is running, with its own memory, open files and number | A process is a running program |
| Parent process identifier (PPID) | The number of the process that started this one | A process is a running program |
| State letter | One letter that says what a process is doing now | The state letter |
| Zombie | A finished process whose parent hasn't collected its exit status | The state letter; Part 2 |
| Signal | A short, numbered message the kernel delivers to a process | Signals: small messages from the kernel |
| Disposition | What a process has chosen to do with a signal: default, catch or ignore | Signals: small messages from the kernel |
| Handler | A program's own code that runs when a signal arrives | Signals: small messages from the kernel |
| Pending signal | A signal that has been generated but not yet delivered | Part 1 |
| Bit mask | A number whose bits each stand for one signal | Part 1 |
| Daemon | A program that runs in the background with no terminal | Scenario |

## Verify

```console
labctl check systemd-processes-ps-signals
```

The **Checks** panel runs the same checks.

## Security lens

- An attacker who gets a shell often hides a process behind a harmless name. `pgrep -a` shows the full command line, and `ls -l /proc/PID/exe` shows which file it really runs.
- Signals go only where permissions allow: an ordinary user can signal only their own processes (kill(2)), so one user's program can't kill another's. Root can signal anything.
- A process that ignores `SIGTERM`, like `reportgen`, can't be stopped politely: `grep Sig /proc/PID/status` shows that before you rely on it.
- Many zombies under one parent mean that parent has a bug. If they pile up past the PID limit, no new process can start. `ps -eo stat,ppid | grep '^Z'` finds the parent to fix.

## Further consideration

1. `systemctl stop` sends `SIGTERM`, waits, then sends `SIGKILL`. What could a program lose if the wait is too short, and what does a too-long wait cost when you need to stop many services at once?
2. `SIGHUP` means "reload" to nginx but "exit" to a plain script. How would you find out what a signal means to a program before sending it on a production server?

## Reference

- [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html): `-e`, `-o`, `--forest`, `-C`, `--ppid`, and the process state codes and their extra letters (Concepts, Parts 2 and 3)
- [pgrep(1)](https://man7.org/linux/man-pages/man1/pgrep.1.html), [pstree(1)](https://man7.org/linux/man-pages/man1/pstree.1.html) and [top(1)](https://man7.org/linux/man-pages/man1/top.1.html): finding and listing processes (Concepts)
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): dispositions (default, catch, ignore), the standard signals and their numbers and actions, SIGKILL and SIGSTOP can't be caught, blocked or ignored (Concepts, Part 3)
- [kill(1)](https://man7.org/linux/man-pages/man1/kill.1.html) and [kill(2)](https://man7.org/linux/man-pages/man2/kill.2.html): sending signals, `kill -l`, the permission rule for ordinary users (Parts 1–3, Security lens)
- [proc_pid_status(5)](https://man7.org/linux/man-pages/man5/proc_pid_status.5.html): `SigIgn` and `SigCgt` masks (Parts 1 and 3)
- [Bash Reference Manual, "Signals"](https://www.gnu.org/software/bash/manual/html_node/Signals.html) and [Bourne Shell Builtins, `trap`](https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html): handlers, `trap ''` to ignore, background commands ignoring SIGINT and SIGQUIT (Parts 1 and 3)
- [wait(2)](https://man7.org/linux/man-pages/man2/wait.2.html): zombies and how a parent collects a child's status (Part 2)
- [_exit(2)](https://man7.org/linux/man-pages/man2/_exit.2.html): a dead process's children are inherited by init (Concepts, Part 3)
- [setsid(1)](https://man7.org/linux/man-pages/man1/setsid.1.html): running a program in a new session (Scenario)
- [sed(1)](https://man7.org/linux/man-pages/man1/sed.1.html): `-i` and the `s` command (Part 1)
- [nginx: Controlling nginx](https://nginx.org/en/docs/control.html): SIGHUP as "reload the configuration" (Introduction, Part 1)
- [systemd.kill(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html): `systemctl stop` sends SIGTERM, then SIGKILL after a timeout (Introduction, Part 3)
- Unix First Edition manual, [intr(2)](http://man.cat-v.org/unix-1st/2/sys-intr), [quit(2)](http://man.cat-v.org/unix-1st/2/sys-quit), [ilgins(2)](http://man.cat-v.org/unix-1st/2/sys-ilgins): separate calls to catch interrupts, quits and illegal-instruction traps, 11/3/71 (Introduction)
- [signal(2), Unix Version 7 manual](http://man.cat-v.org/unix_7th/2/signal): where signals come from, and handlers that were reset after each signal (Introduction, Concepts)
- GNU C Library manual, [Termination Signals](https://sourceware.org/glibc/manual/latest/html_node/Termination-Signals.html) and [Job Control Signals](https://sourceware.org/glibc/manual/latest/html_node/Job-Control-Signals.html): why there are several ending signals, why programs catch them, and signals sent to a stopped process (Concepts, Parts 2 and 3)
- [POSIX.1-2017, kill()](https://pubs.opengroup.org/onlinepubs/9699919799/functions/kill.html), Rationale: why the name was kept (Concepts)
- [credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html): what a session is (Scenario)
