# Processor and memory

## Introduction

**Where we are.** The primer, `logs-primer`, ends with a method for a slow or failing host: read the logs for the time window, then check each resource for utilization, saturation and errors, Brendan Gregg's USE method. This series puts the method to work on one resource at a time, and this lab takes the first two: the processor and memory.

**The problem.** "The server is slow" names no resource. Linux keeps its own figures for both: the **load average**, a count of work waiting for the processors, and the kernel's estimate of **available memory**. Read correctly, they tell you which resource to look at next, and which process to follow to whoever keeps starting it.

**Where the load average came from.** Load averages are older than Linux. A paper of August 1973, number 546 in the Request for Comments (RFC) series, plots them for machines running an early time-sharing system: the load dips at the coffee break and at dinner. It defines the figure as the average number of processes that could run, *not* counting those waiting for input or output. A load of 10 on one processor meant one running and nine waiting ([RFC 546](https://www.rfc-editor.org/rfc/rfc546.html)).

Linux first did the same. Then, on 29 October 1993, Matthias Urlichs complained that the load went *down* when he replaced a fast swap disk with a slow one, although the machine felt worse. His patch added tasks that wait on the disk ([Gregg, "Linux Load Averages: Solving the Mystery"](https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html)).

**Where this lab fits.** This is lab 1 of the `logs-performance` series of three, on one server. The next labs keep the same server: `logs-performance-disk-space` finds what fills a file system, and `logs-performance-io` finds who keeps the disk busy.

## Before you start

- `logs-journal-journalctl`: `journalctl -u`, `-k`, `-p` and `--since`.
- `systemd-units-resources`: control groups, `MemoryMax=` and `systemctl set-property`.

## Scenario

Since this morning people say `srv1`, the office server, is slow. The web shop also keeps forgetting its prices. Nobody changed anything, they say.

In this lab you do three things. You read the numbers Linux keeps about its processors and its memory. You follow a busy process back to whoever keeps starting it. And you catch a service that eats memory until the kernel steps in and ends it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`. The lab put its programs in `/usr/local/bin`. `cachesvc` is a small script, so `cat /usr/local/bin/cachesvc` shows you what it does. `indexer` is a copy of the `sha1sum` program under another name, so `cat` would only print binary.

## Concepts for this lab

The module's primer, `logs-primer`, explains the method behind this lab: check the logs, then each resource's use, queue and errors. This lab uses that method on two resources, the processor and memory.

### The load average

**The plain idea.** The load average is a count of how much work is waiting for the processors. It is not a percentage.

`uptime` and the first line of `top` end with three numbers. Each is an average count of tasks that were running, waiting to run, or waiting on the disk. A task waiting on the disk is in state `D`, "uninterruptible sleep" (ps(1)). The three numbers cover the last 1, 5 and 15 minutes (proc_loadavg(5)).

Always read the load next to the number of processors, which `nproc` prints. A load of 4 is light for a machine with 12 processors. It is an overload for one with 2. Read the three numbers as a trend: a 1-minute figure well above the 15-minute one means the trouble started recently.

**Why disk waits count.** Linux at first counted only tasks that could run. A patch of 1993 added the tasks that wait on the disk, because the load went down when a slower swap disk made the machine feel worse ([Gregg, "Linux Load Averages: Solving the Mystery"](https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html)). What it buys is a number closer to how slow the machine feels. What it costs is precision: a high load no longer tells you whether to look at the processors or at the disk. So the load is the start of an investigation, never its result.

Think of the checkouts in a supermarket. The load is the number of people being served or standing in a queue. Ten people is fine with twelve tills open, and a long wait with two. Where it stops being true: a task waiting for the disk counts too, even though no till can help it.

### Where the processor time goes

`top`'s `%Cpu(s)` line and the last columns of `vmstat` split the processors' time into shares. Each share answers "what was the processor doing?" (top(1), vmstat(8)):

| Field | Means |
|---|---|
| `us` | running programs' own code (user space) |
| `sy` | running the kernel on their behalf (system calls) |
| `ni` | running user code of programs whose **nice value** was raised, which lowers their priority |
| `id` | idle |
| `wa` | waiting for input/output (I/O) to complete |
| `st` | stolen: time the hypervisor, the software that runs virtual machines, gave to another VM |

**Be careful with the waiting share.** It sounds like a measure of how slow the disk is, but it isn't one. A processor doesn't stand still while a task waits; it runs some other task if there is one. So the figure only counts time when a processor had *nothing else* to do. Start a busy program on the same machine and the waiting share falls, while the disk is just as slow. The kernel's own documentation calls the value unreliable ([kernel documentation, proc file system](https://docs.kernel.org/filesystems/proc.html)). Use it as a hint to look at the disk, as the third lab of this series does.

### Memory words

`free` and `top` use a few words that people often misread (free(1)). The kernel hands out memory in small fixed blocks called **pages**.

| Word | Means |
|---|---|
| `total` | memory the kernel can use |
| `free` | not used for anything at all |
| `buff/cache` | file data the kernel keeps in memory to save disk reads; it gives it back when programs need it |
| `available` | the kernel's estimate of what new programs could get without swapping (moving memory pages out to disk): free memory plus most of the cache |
| `used` | `total` minus `available` |
| `RES` (top), `RSS` (ps) | a process's **resident set**: its pages that are in memory right now |

A server with little `free` and plenty of `available` is healthy. Linux uses spare memory as cache on purpose. Watch `available`.

**Why the kernel does the estimate for you.** People used to add free memory and cache and call the sum available. That sum is no longer right. Part of the cache can't be given back, such as files in a memory file system, and other memory that *can* be given back wasn't in the sum. Programs also shouldn't have to know the kernel's inside to answer the question. If the rules change, only the kernel's estimate has to change ([the commit](https://github.com/torvalds/linux/commit/34e431b0ae398fc54ea69ff85ec700722c9da773)).

<details class="deeper"><summary>Going deeper: who added the available figure</summary>

**Available memory.** People used to add free memory and cache and call the sum available. Rik van Riel, who added the ready-made figure in January 2014, wrote that this had been fine ten years earlier and was almost sure to be wrong by then. He also argued that programs shouldn't have to know the kernel's inside to answer the question ([the commit](https://github.com/torvalds/linux/commit/34e431b0ae398fc54ea69ff85ec700722c9da773)).

</details>

### Control groups, in one paragraph

A **control group** (cgroup) is a set of processes the kernel accounts for, and limits, together. systemd puts every unit it starts into a cgroup of its own, named after the unit. That gives you two things in this lab. You can ask which unit a process belongs to. And you can put a memory ceiling on one service with `MemoryMax=`. The prerequisite lab `systemd-units-resources` teaches cgroups in full.

### What's real here

`srv1` is a container, not a whole computer. It shares the kernel, processors and memory of the virtual machine (VM) that runs every lab. So some numbers you read describe the whole VM, with every other lab on it, and some describe `srv1` alone. Measured on this lab:

| Number | Whose |
|---|---|
| load average, `%Cpu(s)`, `uptime`'s "up" time | the VM's: every lab on it counts |
| `MiB Mem`, `free`, `vmstat`'s memory and input/output columns | the VM's (from `/proc/meminfo` and `/proc/stat`) |
| process list, process identifiers (PIDs), `Tasks:` in `top` | the container's own |
| a unit's `Memory:` in `systemctl status` | that unit's control group |
| `journalctl -k` | the VM's kernel messages, from every lab |

In practice: the load average and `free` here can't tell you about `srv1`, because other labs move them. The per-process numbers (`top`'s list, `ps`) and the per-unit numbers (`systemctl status`, `systemctl show`) are the ones that describe `srv1`. On a real server all of these are the same machine, and the machine-wide numbers are yours.

What is fully real: the memory ceiling and the out-of-memory kill in Parts 2 and 3. They are the VM's real kernel acting on `srv1`'s own cgroup, exactly as on a real server. Two things are made small so they can't hurt the shared VM. `indexer` is pinned to one processor. `cachesvc` stops growing at 100 megabytes (MB), where a real leak would keep going. The VM also has no swap, so the kernel can't move memory to disk; on a server with swap, it would try that first.

## Part 1 — A processor hog that keeps coming back

### The idea

When a server is slow, the first question is whether it is short of processor time. `top` answers in two seconds: the process at the top of its list is using the most.

Killing that process is easy. The useful question is who started it. If something starts it again, killing it is only a pause.

**Why killing feels like a fix.** The machine is fast again at once, and the ticket can be closed. But you've removed the effect and kept the cause, and the next person starts from nothing. Worse, you've ended the evidence: the process list, the parent and the open files are gone. So look first and kill second. The four commands below take seconds.

### How you trace a process to its starter

Every process belongs to a control group, and systemd names the group after the unit that started it. `ps -o unit` prints that name for a process (ps(1)). `systemctl status PID` shows the whole unit the process belongs to, with every process in it (systemctl(1)).

For a program started by cron, the unit is `cron.service`. cron is the service that runs commands on a schedule. Its own journal lines say which command it ran, and when.

Look first. These four lines answer, in order: how loaded is the machine, what is busiest, who started it, and what else belongs to that starter.

```bash on:srv1
uptime; nproc
top -b -n1 -w 100 | head -9
ps -o pid,ppid,psr,pcpu,unit,cmd -C indexer
systemctl status $(pgrep -x indexer) | head -12
```

| Piece | What it does |
|---|---|
| `uptime` | the time, how long the machine has been up, and the load average |
| `nproc` | the number of processors |
| `top -b` | batch mode: print plain text instead of the full-screen view, so it can be piped (top(1)) |
| `-n1` | produce one screen ("frame") and stop |
| `-w 100` | make each line 100 characters wide |
| `head -9` | keep the first 9 lines: the summary and the top of the process list |
| `ps -C indexer` | select processes whose program name is `indexer` (ps(1)) |
| `-o pid,ppid,psr,pcpu,unit,cmd` | print these columns: process ID, parent's process ID, the processor it last ran on, its processor share, its systemd unit, its full command |
| `pgrep -x indexer` | print the PID of the process named exactly `indexer` |
| `systemctl status PID` | show the unit that process belongs to; `head -12` keeps the top of it |

```text
 17:17:28 up 5 days, 14:00,  0 users,  load average: 2.47, 3.30, 3.80
12
top - 17:17:29 up 5 days, 14:00,  0 users,  load average: 2.47, 3.30, 3.80
Tasks:  18 total,   2 running,  16 sleeping,   0 stopped,   0 zombie
%Cpu(s): 16.4 us,  5.7 sy,  0.0 ni, 77.9 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st
MiB Mem :  23980.4 total,   8992.4 free,   3331.8 used,  12046.1 buff/cache
MiB Swap:      0.0 total,      0.0 free,      0.0 used.  20648.7 avail Mem

    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    444 root      20   0    9508   3480   2832 R 100.0   0.0   0:26.57 indexer
    PID    PPID PSR %CPU UNIT                            CMD
    444     441   0 97.1 cron.service                    /usr/local/bin/indexer /dev/zero
● cron.service - Regular background program processing daemon
...
     CGroup: /system.slice/cron.service
             ├─133 /usr/sbin/cron -f
             ├─437 /usr/sbin/CRON -f
             ├─441 /bin/sh -c "pgrep -x indexer >/dev/null || taskset -c 0 /usr/local/bin/indexer /dev/zero >/dev/null 2>&1"
             └─444 /usr/local/bin/indexer /dev/zero
```

Your PIDs, times and load will differ. Within a minute of the lab starting, cron has started `indexer`. Read the output top to bottom:

- **The load.** 2.47 on 12 processors is light. Remember this is the whole VM, other labs included; `indexer` adds about one to it.
- **The task list.** `top` lists only `srv1`'s 18 tasks. `indexer` is in state `R` (running) at 100 % of one processor.
- **`%Cpu(s)`.** This line is averaged over all 12 processors, so one full processor shows as about 8 % of it (100 ÷ 12).
- **`PSR` 0.** `indexer` runs on processor 0.
- **`UNIT` and `PPID`.** `UNIT` says `cron.service`. Its parent, PID 441, is a shell (`sh -c`).
- **The `CGroup:` tree.** It shows the whole chain: cron (133), the copy of cron running this job (437), the job's shell (441) with the exact cron line, and `indexer` (444). The line starts `indexer` only when `pgrep` finds none running, and `taskset -c 0` pins it to processor 0.

**Predict.** If you only kill `indexer`, what will `ps -C indexer` show two minutes later?

**Task 1.** Kill `indexer`, see it return, then stop it for good. First kill it, note the time, and look at what cron has been doing:

```bash on:srv1
pkill -x indexer; date +%T
cat /etc/cron.d/indexer
journalctl -u cron -n 3 --no-pager
```

- `pkill -x indexer` sends the signal `SIGTERM`, "please end", to every process named exactly `indexer`.
- `date +%T` prints the time as hours:minutes:seconds, so you can tell later whether a new `indexer` started after your kill.
- `journalctl -u cron -n 3 --no-pager` prints cron's last 3 journal lines without opening a pager.

Wait for the next minute, look again, then remove the job and end the process:

```bash on:srv1
ps -o pid,etime,cmd -C indexer
rm /etc/cron.d/indexer
pkill -x indexer
```

`etime` is the time since the process started. If `indexer` is listed with an `etime` shorter than the time since your kill, it is a new copy.

### What happened

```text
17:17:41
...
# Rebuild the search index every night (added by the previous administrator).
* * * * * root pgrep -x indexer >/dev/null || taskset -c 0 /usr/local/bin/indexer /dev/zero >/dev/null 2>&1
Dec 15 17:18:01 srv1 CRON[803]: (root) CMD (pgrep -x indexer >/dev/null || taskset -c 0 /usr/local/bin/indexer /dev/zero >/dev/null 2>&1)
```

You killed `indexer` at 17:17:41. At 17:18:01, cron logged a `CMD` line: it ran the job again, and a new `indexer` started.

The comment in the file says "every night", but the schedule says otherwise. The five time fields are minute, hour, day of month, month and day of week. `* * * * *` means every minute of every hour of every day (crontab(5)); "at 02:00" would be `0 2 * * *`. The `pgrep` guard kept just one copy running, so killing it bought a minute at most.

The order of the fix matters. Remove the line first, then end the process. Do it the other way round and cron can start a new copy before you finish. Debian's cron reads `/etc/cron.d` itself, so no restart is needed (cron(8)).

**How cron notices.** cron wakes up every minute, checks whether its spool folder or the file /etc/crontab has changed, and reads the changed crontabs again. Then it runs whatever is due in that minute ([cron(8)](https://manpages.debian.org/trixie/cron/cron.8.en.html)). That is convenient for you and just as convenient for a mistake: a wrong line is live within a minute, with nothing to restart and nobody asked to confirm. A minute is also the shortest interval cron can keep, which is why the hog always came back on the minute.

```show
title: "indexer comes back every minute"
text: "Step through three minutes on srv1: indexer killed, cron starting it again, then the job removed first. One column is one moment, as ps and cron's journal timed it."
simplifies: "From a run of this lab; cron's other job that minute (debian-sa1) and its pam session lines are left out."
scene:
  type: lanes
  from: "logs-performance-cpu-memory srv1: ps -C indexer, pkill, journalctl -u cron (lab run)"
  lanes: [{cron: cron}, {idx: indexer}, {you: your shell}]
  slots: [{t1: "04:54:00"}, {t2: "04:54:02"}, {t3: "04:55:01"}, {t4: "04:55:05"}, {t5: "04:56:03"}]
  items:
    - {id: run1, lane: idx, at: t1, text: "PID 407, 95% CPU"}
    - {id: kill1, lane: you, at: t2, text: pkill -x indexer, hidden: true}
    - {id: cron2, lane: cron, at: t3, text: "pgrep fails: start it", hidden: true}
    - {id: run2, lane: idx, at: t3, text: "PID 732, 97% CPU", hidden: true}
    - {id: fix, lane: you, at: t4, text: "rm the job, pkill", hidden: true}
    - {id: none, lane: idx, at: t5, text: no indexer, hidden: true}
simulate:
  - caption: "indexer runs as PID 407, started at 04:54:00 by cron's job, at 95% of a processor."
    pins: {now: t1}
    mark: {run1: bad}
  - caption: "You kill it at 04:54:02. ps -C indexer a second later lists nothing."
    pins: {now: t2}
    add: [kill1]
  - caption: "At the next minute cron runs /etc/cron.d/indexer again: pgrep -x indexer finds nothing, so the job starts it. indexer is back as PID 732, at 97%."
    pins: {now: t3}
    add: [cron2, run2]
    mark: {run2: bad}
  - caption: "This time you remove the job from /etc/cron.d first, then kill indexer."
    pins: {now: t4}
    add: [fix]
    mark: {fix: ok}
  - caption: "A minute later there is still no indexer: nothing starts it any more. Kill a process and its starter brings it back; remove the starter, and it stays gone."
    pins: {now: t5}
    add: [none]
    mark: {none: ok}
```

```quiz
question: "srv1 has 12 processors and a load average of 2.5, but users say it is slow. What does that load tell you?"
choices:
  - text: "The machine as a whole has processors to spare; look at what one process or service is doing"
    correct: true
    why: "2.5 runnable tasks against 12 processors leaves most of them idle; a slow service is then usually waiting on something of its own."
  - text: "The server is 250 % overloaded"
    why: "The load average is a count of tasks, not a percentage; read it against nproc."
  - text: "Nothing, because the load only counts disk waits"
    why: "It counts tasks running or waiting to run, and those in disk wait (state D)."
```

## Part 2 — Memory that only grows

### The idea

A **memory leak** is a program that keeps taking memory and never gives any back. It works for hours or days. Then the machine runs short, and the kernel has to end something to survive.

It may end the wrong thing: the database instead of the leaking program. A ceiling on the leaking service changes that. A machine-wide crisis becomes a problem of one service.

**Why the kernel lets it get that far.** By default Linux refuses only the obvious overcommits of address space (requests for far more memory than there is), and so lets programs ask for more than the machine has. The kernel's strict mode is the contrast: it gives errors at allocation time, so that a process is not killed later while using its pages ([kernel documentation, overcommit accounting](https://docs.kernel.org/mm/overcommit-accounting.html)).

The rest is the lesson's own reasoning. Programs often ask for more than they use, so the default lets more of them fit. The price is that a promise can come due when there is nothing left to pay with, and a program that is only using what it was given can't be told "sorry, no". So something has to end.

**Why this has always been argued about.** Mel Gorman's book on the kernel's memory management calls the out-of-memory killer controversial, and notes that its removal has been suggested many times ([Gorman, ch. 13](https://www.kernel.org/doc/gorman/html/understand/understand016.html)). It has one job: make sure that memory is truly gone, then pick one process. Nobody likes its choice. The other outcome is a machine where nothing can continue.

### How you find it

`free` and `vmstat` describe the whole machine. `top` sorted by memory and `ps -o rss` describe each process. On this VM, with about 23 gigabytes (GB), a 100 MB leak is lost in the noise of the other labs. So look per process:

```bash on:srv1
free -m
vmstat -S M 2 3
top -b -n1 -o %MEM -w 100 | sed -n 7,9p
cat /etc/cachesvc.conf
journalctl -u cachesvc -n 2 --no-pager
```

| Piece | What it does |
|---|---|
| `free -m` | memory in mebibytes (MiB, units of 1,048,576 bytes) (free(1)) |
| `vmstat -S M 2 3` | memory figures in units of 1,048,576 bytes (`-S M`), one line every 2 seconds, 3 lines in all (vmstat(8)) |
| `top -o %MEM` | sort the process list by share of memory (inside the full-screen `top`, press `M`) |
| `sed -n 7,9p` | print only lines 7 to 9: the column headings and the two biggest processes |
| `cat /etc/cachesvc.conf` | the service's settings file |
| `journalctl -u cachesvc -n 2` | the service's last two journal lines |

```text
               total        used        free      shared  buff/cache   available
Mem:           23980        2789        9633          41       11919       21191
Swap:              0           0           0
procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------
 r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu
 2  2      0   9633    650  11269    0    0    20   864 18183   24  2  3 95  0  0  0
 2  0      0   9629    650  11257    0    0     0 30800 31350 42740 22  8 67  3  0  0
 1  0      0   9628    650  11269    0    0     0  8292 29301 44953 13 10 77  0  0  0
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    192 root      20   0  103748 102532   2924 S   0.0   0.4   0:01.10 cachesvc
      1 root      20   0   24176  13668  10424 S   0.0   0.1   0:00.24 systemd
```

**`free`.** `used` is exactly `total` minus `available` (23980 − 21191 = 2789). There is no swap.

**`vmstat`.** The first line is the average since the VM started, so read the lines after it. `r` is tasks runnable, `b` tasks blocked on I/O, and `si`/`so` (swapping) are 0.

<details class="deeper"><summary>Going deeper: every vmstat column</summary>

Left to right (vmstat(8)):

- `r`: tasks runnable (running or waiting to run). `b`: tasks blocked waiting for I/O.
- `swpd`, `free`, `buff`, `cache`: memory in the `-S M` units, the VM's.
- `si`, `so`: memory swapped in from and out to disk each second. Both are 0 here.
- `bi`, `bo`: data read from and written to block devices (disks), in kibibytes a second.
- `in`, `cs`: interrupts and context switches (the processor moving from one task to another) per second.
- `us` to `st`: the processor shares from Concepts. `gu` is time spent running guest virtual machines, 0 here.

</details>

**`top`.** `cachesvc` holds 102532 kilobytes (KB) resident (`RES`), about 100 MB. That is far more than the next process.

**The settings file.** `cache_mb=0` means "keep every price list". `cachesvc` stops at 100 only because the lab's copy has a safety limit; a real leak keeps going.

**Predict.** `cachesvc` already holds 100 MB. What happens the moment its ceiling becomes 64 MB?

**Task 2.** Put a ceiling of 64 megabytes (MB) on `cachesvc`, saved for future boots, and look at it straight away:

```bash on:srv1
systemctl set-property cachesvc.service MemoryMax=64M
sleep 2
systemctl status cachesvc --no-pager | head -10
```

`systemctl set-property` changes a setting on a running unit. Without `--runtime`, the change is also stored on disk for future boots (systemctl(1)). `MemoryMax=64M` is the ceiling for the unit's cgroup (systemd.resource-control(5)). `sleep 2` waits two seconds, and `--no-pager` prints the status straight to the terminal.

### What happened

```text
● cachesvc.service - Price list cache for the web shop
     Loaded: loaded (/etc/systemd/system/cachesvc.service; enabled; preset: enabled)
    Drop-In: /etc/systemd/system.control/cachesvc.service.d
             └─50-MemoryMax.conf
     Active: activating (auto-restart) (Result: oom-kill) since Tue 2026-12-15 17:21:21 UTC; 2s ago
    Process: 192 ExecStart=/usr/local/bin/cachesvc (code=killed, signal=KILL)
   Main PID: 192 (code=killed, signal=KILL)
   Mem peak: 112.5M
```

Read it line by line:

- **`Drop-In:`** is where `set-property` saved the ceiling: `50-MemoryMax.conf` under `/etc/systemd/system.control/`. That file is what makes it last across boots.
- **`Result: oom-kill`** says how the last run ended: the out-of-memory (OOM) killer ended it.
- **`code=killed, signal=KILL`** says the process didn't exit by itself; it got `SIGKILL`.
- **`Mem peak: 112.5M`** is the most memory the unit held before the kill.
- **`activating (auto-restart)`** is the 5 seconds of `RestartSec=` before systemd starts it again.

The kill came at once, for two reasons. The limit applies to memory a group already holds, not only to new memory.

And the kernel can shrink a group only by dropping cache or swapping. `cachesvc`'s pages are its own data, and the VM has no swap. So the kernel had nothing it could take back, and the OOM killer ended `cachesvc` (kernel documentation, Control Group v2, `memory.max`). Only `cachesvc` died: the kill stayed inside its cgroup.

**A wall or a brake.** This ceiling is a wall: reach it with nothing to give back, and something in the group is killed. The kernel also offers a softer limit. Above that one, the group's processes are slowed down and made to give memory back, and the killer is never called because of it ([kernel documentation, Control Group v2](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory-interface-files)). For a service that can shrink its cache, the brake is kinder. For a true leak it only stretches the end, because there is nothing to give back. The documentation expects someone outside to be watching when the brake is used.

```show
title: "A memory ceiling on a leaking service"
text: "Step through MemoryMax=64M on cachesvc while it holds 105 MiB, then Task 3's fix, as systemctl show reported each second."
simplifies: "From a run of this lab; MemoryCurrent is in bytes, converted to MiB here. The kernel's reclaim attempts before the kill are not shown."
scene: {type: table, from: "logs-performance-cpu-memory srv1: systemctl show -p MemoryCurrent,MemoryMax,… cachesvc (lab run)"}
tables:
  "systemctl show cachesvc":
    columns: [property, value]
    rows:
      - [MemoryCurrent, "104.7 MiB"]
      - [MemoryMax, infinity]
      - [state, "active (running)"]
      - [NRestarts, "0"]
simulate:
  - caption: "Before: cachesvc's cgroup holds 109834240 bytes, 104.7 MiB, and has no ceiling: MemoryMax=infinity, memory.max says max."
    mark: {"systemctl show cachesvc": {MemoryCurrent: warn}}
  - caption: "systemctl set-property cachesvc.service MemoryMax=64M. One second later the service is already dead: Result=oom-kill, waiting to restart. The group was over its new limit, the kernel couldn't reclaim the program's own data, and its out-of-memory killer ended cachesvc."
    tables: {"systemctl show cachesvc": {set: [[MemoryMax, "67108864 (64 MiB)"], [MemoryCurrent, "[not set]"], [state, "activating (auto-restart)"]]}}
    mark: {"systemctl show cachesvc": {MemoryCurrent: null, state: bad}}
  - caption: "Five seconds later systemd restarts it (Restart=on-failure): NRestarts=1. It starts almost empty and grows: 0.25, then 3.6, then 6.6 MiB in two seconds. It will reach 64 MiB again."
    tables: {"systemctl show cachesvc": {set: [[MemoryCurrent, "0.25 → 3.6 → 6.6 MiB"], [state, "active (running)"], [NRestarts, "1"]]}}
    mark: {"systemctl show cachesvc": {state: null, MemoryCurrent: warn, NRestarts: warn}}
  - caption: "Task 3 fixes the cause, cache_mb=16, and restarts it. Over 30 seconds it grows to 26.9 MiB and stays there, its peak 29.8 MiB: under the ceiling, and NRestarts stays 0."
    tables: {"systemctl show cachesvc": {set: [[MemoryCurrent, "18.6 → 26.9 → 26.6 MiB"], [NRestarts, "0"]]}}
    mark: {"systemctl show cachesvc": {MemoryCurrent: ok, NRestarts: ok}}
```

```quiz
question: "Without the ceiling, cachesvc would grow until the whole server ran out of memory. Why is the cgroup kill better?"
choices:
  - text: "The out-of-memory killer then only chooses among cachesvc's processes, so nothing else on the server is ended"
    correct: true
    why: "A cgroup over its own memory.max is handled inside that cgroup; the rest of the server keeps its memory."
  - text: "It isn't: the kernel kills the same process either way"
    why: "A machine-wide shortage lets the kernel pick from every process on the machine, which may be a healthy service."
  - text: "With a ceiling the kernel moves cachesvc's memory to disk instead of killing anything"
    why: "Only with swap, and srv1's VM has none; its own data can't simply be dropped like cache."
```

## Part 3 — The out-of-memory killer in the journal

### The idea

A process killed by the OOM killer doesn't get to write a last word: `SIGKILL` can't be caught. So the evidence is in two other places.

- **The kernel** writes what it did to its ring buffer, its own small log in memory. journald copies those lines into the journal, and `journalctl -k` shows them.
- **systemd** logs what it saw happen to the unit, and `journalctl -u` shows that.

**Why no last word.** A normal request to end can be handled: a program saves its work and logs a goodbye. The killer can't wait for that. Saving takes memory, and memory is what has run out. (This is the lesson's own reasoning.) So a program that vanished without a line in its own log isn't a mystery. It is a hint, and it tells you to read what the kernel and systemd wrote.

```show
title: "Three writers, one journal"
text: "Step through Part 3's journalctl commands on srv1: the lines about the kill come from systemd, from cachesvc itself and from the kernel."
simplifies: "Output from this lab's run, trimmed to the lines about the first kill and restart; the kernel's report is cut at its first fields (…)."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-performance-cpu-memory Part 3 on srv1 (this lab's run)"}
simulate:
  - caption: "journalctl -u cachesvc shows the unit's lines. systemd[1] writes about the unit: an OOM kill, the main process killed by signal 9, the result oom-kill and the restart 5 seconds later."
    run:
      cmd: journalctl -u cachesvc --no-pager | tail -8
      out: |
        Dec 15 17:21:21 srv1 systemd[1]: cachesvc.service: A process of this unit has been killed by the O …
        Dec 15 17:21:21 srv1 systemd[1]: cachesvc.service: Main process exited, code=killed, status=9/KILL
        Dec 15 17:21:21 srv1 systemd[1]: cachesvc.service: Failed with result 'oom-kill'.
        Dec 15 17:21:26 srv1 systemd[1]: cachesvc.service: Scheduled restart job, restart counter is at 1.
      hl: {"systemd[1]:": info, "Failed with result 'oom-kill'": bad}
  - caption: "The same unit's journal also holds cachesvc's own output: what it read at start. The service writes to its standard output, and journald files it under the unit."
    run:
      cmd: ""
      out: "Dec 15 17:21:26 srv1 cachesvc[834]: cachesvc starting: cache_mb=0"
      hl: {"cachesvc[834]:": info}
  - caption: "The kill itself comes from the kernel: -k shows only kernel messages, which journald read from the kernel's buffer. It names the process, its memory, and the cgroup's limit of 65536 kB, the 64M set in Part 2."
    run:
      cmd: "journalctl -k --since -10min --no-pager | grep -E 'Killed process|memory: usage'"
      out: |
        Dec 15 17:21:21 srv1 kernel: Memory cgroup out of memory: Killed process 3445853 (cachesvc) total- …
        Dec 15 17:21:21 srv1 kernel: memory: usage 106252kB, limit 65536kB, failcnt 0
      hl: {"kernel:": info, "limit 65536kB": warn}
  - caption: "Three writers, one journal: systemd tells what it did, the service what it read, the kernel what it killed and why. Together they tell the whole story. NRestarts counts systemd's restarts so far: 2."
    run:
      cmd: systemctl show -p NRestarts cachesvc
      out: NRestarts=2
      hl: {"NRestarts=2": warn}
```

Read both sides after one or two kills:

```bash on:srv1
journalctl -u cachesvc --no-pager | tail -8
systemctl show -p NRestarts cachesvc
journalctl -k -p err --since -10min --no-pager
journalctl -k --since -10min --no-pager | grep -E 'invoked oom-killer|memory: usage'
```

| Piece | What it does |
|---|---|
| `journalctl -u cachesvc \| tail -8` | the unit's journal, last 8 lines: systemd's lines about it and its own output |
| `systemctl show -p NRestarts` | how many times systemd restarted it automatically |
| `journalctl -k` | only the kernel's messages |
| `-p err` | only priority "error" and worse |
| `--since -10min` | only the last 10 minutes |
| `grep -E '…\|…'` | keep lines matching either pattern: the line that names who triggered the killer, and the cgroup's memory figures |

```text
Dec 15 17:21:21 srv1 systemd[1]: cachesvc.service: A process of this unit has been killed by the OOM killer.
Dec 15 17:21:21 srv1 systemd[1]: cachesvc.service: Main process exited, code=killed, status=9/KILL
Dec 15 17:21:21 srv1 systemd[1]: cachesvc.service: Failed with result 'oom-kill'.
Dec 15 17:21:26 srv1 systemd[1]: cachesvc.service: Scheduled restart job, restart counter is at 1.
Dec 15 17:21:26 srv1 cachesvc[834]: cachesvc starting: cache_mb=0
Dec 15 17:22:12 srv1 systemd[1]: cachesvc.service: A process of this unit has been killed by the OOM killer.
Dec 15 17:22:17 srv1 systemd[1]: cachesvc.service: Scheduled restart job, restart counter is at 2.
NRestarts=2
Dec 15 17:21:21 srv1 kernel: Memory cgroup out of memory: Killed process 3445853 (cachesvc) total-vm:109892kB, anon-rss:105624kB, file-rss:2816kB, shmem-rss:0kB, UID:0 pgtables:256kB oom_score_adj:0
Dec 15 17:21:21 srv1 kernel: systemd invoked oom-killer: gfp_mask=0xcc0(GFP_KERNEL), order=0, oom_score_adj=0
Dec 15 17:21:21 srv1 kernel: memory: usage 106252kB, limit 65536kB, failcnt 0
```

(Trimmed; your times and numbers will differ.) The systemd lines tell a story in time order. At 17:21:21 the kill, the exit by signal 9 (`KILL`) and the result `oom-kill`. At 17:21:26, 5 seconds later, the restart, and `cachesvc` logging that it read `cache_mb=0` again.

The restarted copy lived 46 seconds (17:21:26 to 17:22:12), the time it takes to grow past 64 MB, and died again. That is a loop that will go on all day, and it is the shop "forgetting its prices": every kill throws away the cache.

**Predict.** The kernel says it killed process 3445853, but `cachesvc` was PID 192 in `srv1`. Which one is wrong?

**Task 3.** Fix the cause: give `cachesvc` a cache of 16 price lists and restart it, then check it stays up:

```bash on:srv1
sed -i 's/^cache_mb=.*/cache_mb=16/' /etc/cachesvc.conf
systemctl restart cachesvc
sleep 60
systemctl show -p NRestarts,MemoryCurrent,MemoryPeak cachesvc
```

- `sed -i 's/^cache_mb=.*/cache_mb=16/'` edits the file in place: the line that starts with `cache_mb=` becomes `cache_mb=16`.
- `systemctl restart cachesvc` starts a new copy, which reads the file again.
- `sleep 60` waits a minute: longer than the 46 seconds the leaking copy lasted.
- `systemctl show -p` prints three properties: the restart counter, the memory the unit holds now, and the most it has held. Both memory figures are in bytes.

### What happened

```text
NRestarts=0
MemoryCurrent=26968064
MemoryPeak=31408128
```

**The fix held.** With 16 lists, `cachesvc` levels off near 27 MB (26968064 bytes), with a peak of 31 MB (31408128 bytes). That is well under its 64 MB ceiling. `NRestarts=0` means no automatic restart since yours; a manual restart sets the counter back to 0. The ceiling stays, as a guard against the next leak.

**Neither PID was wrong.** A container has its own PID namespace: its own numbering of processes. A process has a PID in each namespace it lives in: 192 inside `srv1`'s container, 3445853 in the VM's own namespace (pid_namespaces(7)). The kernel writes its messages with the VM's numbers, and it doesn't know about your container's.

**The rest of the kernel report** is useful too:

- `memory: usage 106252kB, limit 65536kB` is the cgroup over its ceiling (65536 KB is 64 × 1024).
- `anon-rss:105624kB` is the victim's own data, memory not backed by any file, which had nowhere to go.
- "systemd invoked oom-killer" names the process whose request for memory made the kernel act. Here that was systemd, writing the new limit; in another run it was `head`, building a price list. The victim is chosen by size, so the process that asks isn't always the one that dies (proc_pid_oom_score_adj(5)).

**How size is judged.** Each candidate gets a score from 0 to 1000, roughly the share of the *allowed* memory that it uses. When a group's limit was hit, "allowed" means that limit and not the whole machine. An administrator can add to the score or subtract from it, and the lowest setting takes a process off the list entirely ([proc_pid_oom_score_adj(5)](https://man7.org/linux/man-pages/man5/proc_pid_oom_score_adj.5.html)). Use that sparingly. Every process you protect makes somebody else the victim.

<details class="deeper"><summary>Going deeper: how the choice used to be made</summary>

Older kernels weighed memory against age: a process that used a lot of memory and had started recently was the favorite. The thinking was that something that has run well for weeks is unlikely to be the sudden problem. Processes belonging to root scored only a quarter, because they were assumed to be well behaved ([Gorman, ch. 13](https://www.kernel.org/doc/gorman/html/understand/understand016.html)).

Look at this lab's leak with that rule in mind. A service that leaks slowly for days would have looked more and more respectable the longer it ran. The present rule asks a simpler question, who holds the most, and can be steered by the administrator.

</details>

One more thing from inside a container: `journalctl -k` holds the VM's kernel messages from every lab. Those logged before the container started are all stamped with its start time. `-o short-monotonic` shows their real age, in seconds since the VM booted.

```quiz
question: "journalctl -k on srv1 shows an OOM kill of process 7102 (python3) that nothing on srv1 matches. What is the likeliest explanation?"
choices:
  - text: "It happened in another container on the same VM: the kernel ring buffer is shared by everything the VM runs"
    correct: true
    why: "journald in the container reads the VM's /dev/kmsg, so every lab's kernel messages show up."
  - text: "A python3 process on srv1 was killed and its PID was reused"
    why: "Possible on a real server, but here the kernel writes the VM's PIDs, which never match srv1's own."
  - text: "journald invented the line when the container started"
    why: "journald only stamps old kernel lines with its start time; the text is the kernel's."
```

```quiz
question: "Task 3 kept MemoryMax=64M after fixing cache_mb. Why keep the ceiling?"
choices:
  - text: "If a future change or bug makes cachesvc grow again, the kill stays inside cachesvc instead of the whole server running short"
    correct: true
    why: "The fix removes today's leak; the ceiling contains the next one."
  - text: "Removing it would make cachesvc leak again"
    why: "The leak came from cache_mb=0; the ceiling only limits what happens when there is a leak."
  - text: "systemd needs a ceiling to show Memory: in systemctl status"
    why: "On a normal server systemd shows a unit's memory with or without a ceiling."
```

### Measure it

In the **Viewer**'s **Experiments** tab, each **▶ Run** starts a ten-second load on `srv1` as its own
unit, `pyite-load`, with the **MemoryMax=** and **CPUQuota=** you set. Run with no limits and pin it.
Then try **CPUQuota=** at 30%, then **MemoryMax=** under the memory it holds. What does
`journalctl -u pyite-load` say after the last run?

## Summary

- The load average counts tasks that run, wait to run or wait on the disk. Read it next to the number of processors, and as the start of an investigation.
- A server with little free memory and plenty of available memory is healthy, because Linux uses spare memory as cache.
- In a container, the machine-wide numbers belong to the whole virtual machine. The numbers per process and per unit describe srv1.
- You traced a busy process to the cron job that kept starting it. Remove the starter first and end the process second, or it comes back.
- You put a memory ceiling on a leaking service. The kernel couldn't take back the service's own data, so it killed the service, and only that service.
- A killed process can't log its own end. You read the kill in the kernel's lines and in systemd's lines about the unit.
- The ceiling contained the leak, and the cache setting fixed it. You kept the ceiling as a guard against the next leak.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Load average | The average number of tasks running, waiting to run or waiting on the disk | The load average |
| Uninterruptible sleep (state D) | The state of a task that waits on the disk | The load average |
| Available memory | The kernel's estimate of what new programs could get without swapping | Memory words |
| Resident set | A process's pages that are in memory right now | Memory words |
| Control group (cgroup) | A set of processes the kernel accounts for, and limits, together | Control groups, in one paragraph |
| cron job | A command that cron runs on a schedule | Part 1 |
| Memory leak | A program that keeps taking memory and never gives any back | Part 2 |
| Memory ceiling | The most memory a unit's control group may hold | Part 2 |
| Out-of-memory (OOM) killer | The part of the kernel that ends a process when memory has run out | Parts 2 and 3 |
| Restart counter | How many times systemd has restarted a unit automatically | Part 3 |
| PID namespace | A container's own numbering of processes | Part 3 |

## Verify

```console
labctl check logs-performance-cpu-memory
```

The **Checks** panel runs the same checks.

## Security lens

- A cron line is a way to keep a program alive. An attacker who can write to `/etc/cron.d` gets a process that comes back every minute, as `indexer` did. `ls -l /etc/cron.d` and `journalctl -u cron | grep CMD` show what cron runs, and only `root` should be able to write there.
- A program that hogs a processor and hides its name is a classic sign of a cryptocurrency miner. `ps -o unit` shows which unit started it, and `ls -l /proc/PID/exe` shows what file it really runs.
- A service with no memory ceiling lets one bug, or one attacker sending it large requests, starve everything else. `systemctl show -p MemoryMax` on your important services shows which have one.
- `journalctl -k -p err` is a quick check after any outage: an OOM kill leaves its report there even when the program itself logged nothing.

## Further consideration

1. `cachesvc` was killed again and again for hours, and every restart "worked". What would you watch (a journal line, a counter) to be told about a restart loop like this before the users notice?
2. A ceiling turns a server-wide shortage into one service's failure. How would you choose the number for a service whose normal use you've never measured?

## Reference

- [proc_loadavg(5)](https://man7.org/linux/man-pages/man5/proc_loadavg.5.html): the load average counts tasks running, runnable or in disk wait, over 1, 5 and 15 minutes (Concepts, Part 1)
- [uptime(1)](https://man7.org/linux/man-pages/man1/uptime.1.html) and [top(1)](https://man7.org/linux/man-pages/man1/top.1.html): the summary lines, the `%Cpu(s)` fields, `-b`, `-n`, `-w`, `-o` (Concepts, Parts 1 and 2)
- [vmstat(8)](https://man7.org/linux/man-pages/man8/vmstat.8.html): `r`, `b`, `si`, `so`, `bi`, `bo`, `in`, `cs`, `us`, `sy`, `id`, `wa`, `st`, `gu`, the first line averaged since boot, `-S M` (Concepts, Part 2)
- [free(1)](https://man7.org/linux/man-pages/man1/free.1.html) and [proc_meminfo(5)](https://man7.org/linux/man-pages/man5/proc_meminfo.5.html): `used`, `free`, `buff/cache`, `available`, which counts reclaimable cache, `-m` (Concepts, Part 2)
- [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html): `-C`, `-o` with `unit`, `psr`, `rss`, `etime`; process states `R` and `D` (Concepts, Parts 1 and 2)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `status PID` shows the unit a process belongs to; `set-property` stored for future boots unless `--runtime`; `show` (Parts 1 to 3)
- [crontab(5)](https://man7.org/linux/man-pages/man5/crontab.5.html) and [cron(8)](https://manpages.debian.org/trixie/cron/cron.8.en.html): the five time fields, `/etc/cron.d` files with a user field, read without a restart (Part 1)
- [Control Group v2, memory](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory-interface-files): `memory.max` and the OOM killer inside a cgroup (Parts 2 and 3)
- [systemd.resource-control(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html): `MemoryMax=` (Part 2)
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): `Restart=on-failure`, `RestartSec=`, the `oom-kill` result (Parts 2 and 3)
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-u`, `-k`, `-p`, `--since`, `-o short-monotonic` (Part 3)
- [systemd-journald.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html): journald collects kernel messages from `/dev/kmsg` and the standard output of services (Part 3)
- [pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html): one process, one PID in each namespace it is visible in (Part 3)
- [proc_pid_oom_score_adj(5)](https://man7.org/linux/man-pages/man5/proc_pid_oom_score_adj.5.html): how the OOM killer chooses its victim (Part 3)
- B. Thomas, [RFC 546, "TENEX Load Averages for July 1973"](https://www.rfc-editor.org/rfc/rfc546.html), August 1973: load as runnable processes only (Introduction)
- [Brendan Gregg, "Linux Load Averages: Solving the Mystery"](https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html), 8 August 2017: Matthias Urlichs's 1993 patch that added tasks waiting on the disk (Introduction, Concepts)
- [Kernel documentation, the proc file system](https://docs.kernel.org/filesystems/proc.html): why the waiting share is unreliable (Concepts)
- R. van Riel, [Linux commit 34e431b0ae39](https://github.com/torvalds/linux/commit/34e431b0ae398fc54ea69ff85ec700722c9da773), January 2014: why the kernel estimates available memory itself (Concepts)
- [Kernel documentation, overcommit accounting](https://docs.kernel.org/mm/overcommit-accounting.html): saying yes to more memory than exists (Part 2)
- M. Gorman, [*Understanding the Linux Virtual Memory Manager*, chapter 13](https://www.kernel.org/doc/gorman/html/understand/understand016.html): the out-of-memory manager, its critics and its older rule (Parts 2 and 3)
