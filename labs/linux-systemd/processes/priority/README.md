# Who gets the processor: nice and renice

## Introduction

**What it is, and the problem it solves.** A processor runs one thing at a time, and often more programs are ready to run than there are processors. The kernel's **scheduler** decides who goes next, switching between them so quickly that each seems to run all the time. But the scheduler can't know that the office's videos may wait while the web server may not. Only a person knows that, so there has to be a way to say it: the **nice value**, a number that asks the kernel to give a program a smaller or a bigger share.

**Where it came from.** The idea is old: the 1979 manual for Unix Version 7 already has the `nice` command, with today's default step of 10, and already lets only the super-user ask for more than the normal share ([nice(1), Version 7](http://man.cat-v.org/unix_7th/1/nice)). The manual doesn't explain the name.

For many years Linux's fair scheduler was the Completely Fair Scheduler (CFS), which Ingo Molnar wrote and which joined Linux in version 2.6.23 ([kernel documentation, "CFS Scheduler"](https://docs.kernel.org/scheduler/sched-design-CFS.html)). Newer kernels are moving to a successor; a fold under Concepts covers it.

**Where this lab fits.** This is the second of four labs in the `systemd-processes` series. In `systemd-processes-ps-signals` you found `encoder` taking a whole processor; here you see how Linux shares a busy processor and push `encoder` to the back without stopping it. Next, `systemd-processes-jobs` looks at the programs a shell starts and what happens to them when the terminal goes away.

## Before you start

- `systemd-processes-ps-signals`: `ps`, `pgrep`, `top` and the state letters.

This lab is the second of four on processes. In the text, "lab 1" is the one named above, and "lab 3" is the one on the shell's jobs.

## Scenario

Since this morning `srv1` has felt slow. In lab 1 you saw why: `encoder`, the program that converts the office's videos, takes a whole processor all day. Anything else that needs that processor has to share it. The videos can wait; people can't.

In this lab you see how Linux shares a busy processor. Then you push `encoder` to the back of the queue without stopping it, start the nightly backup politely, and calm down every program one user runs.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a container. It has no kernel of its own: its processes are scheduled by the real kernel of the lab's shared virtual machine (VM), so the shares you measure are real.
>
> The programs are stand-ins. `encoder` is really `sha1sum` under another name, reading an endless stream of zeros: a stand-in for any program that computes without pause. The lab pinned it to processor 0 with `taskset`, so it never uses more than one processor of the VM, and anything you pin to processor 0 competes with it. `nightly-backup`, `bob-sync` and `bob-index` are short scripts that mostly sleep. Because `srv1` is a container, nice values compete directly here; a desktop may group processes first (see the fold under "The nice value").

## Concepts for this lab

### The scheduler shares processors by weight

A processor, or central processing unit (CPU), runs one thing at a time. Often more processes are ready to run than there are processors. Then the kernel's **scheduler** decides who goes next. It switches between them many times a second, so that each seems to run all the time.

For ordinary processes Linux uses its fair scheduler. Each runnable process gets a share of the processor in proportion to its **weight** (sched(7)).

**Why shares, and not a strict queue?** A strict rule, "the most important program always goes first", sounds simpler. But one busy important program would then stop everything else completely. Sharing by weight means that every runnable program keeps moving, only at different speeds. The cost is that a share is relative: nobody can tell you how much processor a nice value buys until you know who else is running.

The aim of CFS, long Linux's fair scheduler, fits in one sentence: imitate an ideal processor that could run every task at once, each at an equal speed. Real hardware runs one at a time, so the scheduler keeps track of how much time each has had, and picks the one that has had the least ([kernel documentation, "CFS Scheduler"](https://docs.kernel.org/scheduler/sched-design-CFS.html)). Newer kernels are moving to a successor that also shares time equally (the first fold below covers it).

Think of a pizza shared by weight: everyone at the table gets a slice sized by their weight, not an equal slice. The analogy stops where it matters most. A process that isn't hungry (sleeping) takes no slice at all, and its share goes to the others. So priorities only change anything when processes compete.

### The nice value

The scheduler can't know that the videos may wait and the web server may not. Only a person knows that, so there has to be a way to say it. The name fits the idea: a process with a high value is being nice to the others, because it asks for less.

You don't set the weight directly. You set a **nice value**, from -20 to 19, and the kernel turns it into a weight (sched(7), setpriority(2)):

- 0 is the default;
- a higher number is "nicer" to others: a smaller share;
- a lower number is greedier: a bigger share.

Each step is about a 10 % change in share, so the gap grows fast. In the kernel's table nice 0 weighs 1024 and nice 19 weighs 15.

| Nice | Weight (kernel table) | Share against one nice-0 competitor |
|---|---|---|
| -20 | 88761 | almost all of it |
| 0 | 1024 | half |
| 10 | 110 | about a tenth |
| 19 | 15 | about one and a half percent |

A share is your weight divided by the total weight of everyone runnable. Nice 10 against nice 0 is 110 / (110 + 1024), about a tenth.

**Why the weights grow by multiplying.** Every step changes the weight by the same factor, about 1.25, instead of adding a fixed amount (sched(7) gives the factor as 1.25 per step). The kernel developers wrote down why.

Under the old scheduler, two programs one step apart could split the processor differently depending on where on the scale they stood. With a fixed factor, only the difference counts: 10 against 11 gives the same split as -5 against -4, about 45 % to 55 % ([kernel documentation, "Scheduler Nice Design"](https://docs.kernel.org/scheduler/sched-nice-design.html)). So you can reason about any pair of programs just by subtracting.

The same page explains the bottom of the scale. People kept complaining that nice 19 still took too much processor time, between 3 % and 9 % depending on how the kernel was built. The new design gave it a steady 1.5 %, which is the figure in the table.

<details class="deeper"><summary>Going deeper: from CFS to a deadline-based scheduler, and what nice can't say</summary>

A nice value says how much processor a program should get. It can't say how soon. A music player needs very little time, but it needs it promptly; a backup needs a lot and doesn't care when. The Completely Fair Scheduler had no way to express that difference ([LWN, 2023](https://lwn.net/Articles/925371/)).

From version 6.6, Linux began moving to a scheduler called Earliest Eligible Virtual Deadline First (EEVDF), proposed for the kernel by Peter Zijlstra in 2023 from an algorithm published in 1995.

It still shares time equally among tasks of the same priority. It also gives each task a deadline, and a task that asks for shorter turns gets earlier deadlines, so it's served sooner without getting more in total ([kernel documentation, "EEVDF Scheduler"](https://docs.kernel.org/scheduler/sched-eevdf.html)). The same page says EEVDF, like CFS, aims to share time equally among tasks of the same priority, so the idea of shares in this lab carries over.

</details>

`top` and `ps` show the nice value as `NI`. They also show a priority (`PR` in top, `PRI` in ps), which is the same setting counted another way. top prints 20 + nice, so nice 0 is `PR 20` and nice 19 is `PR 39`. Read `NI`; it is the number you set.

**Who may change it.** Any user may make their own processes nicer. Only root may lower a nice value, even one the user raised themselves. The reason is `RLIMIT_NICE`, the limit on how far a process may lower its nice value, which is 0 by default (setpriority(2), getrlimit(2)).

The lesson's own reading of the one-way rule is that it makes being nice safe to rely on. Traditionally only a privileged process could lower the value at all. The adjustable limit came with Linux 2.6.12, which lets an administrator allow a chosen user to go a little lower without handing out full root powers (setpriority(2)). The sched(7) page names audio applications as one use of high priority.

The cost is a small trap: try nice 19 on your own long job, change your mind, and as an ordinary user you can't go back.

**Children inherit it.** A new process starts with its parent's nice value.

`renice` changes the value of processes that are already running. It picks them by process identifier (PID) with `-p`, or by user with `-u`.

<details class="deeper"><summary>Going deeper: autogroups, and why nice works here</summary>

On a desktop, the kernel can group processes by session ("autogroup") and share the processor between groups first, so a nice value only competes with processes in the same terminal. sched(7) describes it and says that placing processes in a control group (a kernel grouping of processes) other than the root one, as every container is, overrides autogrouping. `srv1` is a container, so nice values compete directly here; on your laptop the same experiment may behave differently.

The manual page gives the reason with an example. You build a kernel with ten busy processes in one terminal while watching a video in another window. Shared process by process, the player gets about 9 % of the processor, and the picture would probably suffer. Shared group by group, it gets half. The feature came with Linux 2.6.38 to make desktops feel quicker. The side effect surprises people: a nice value set inside one terminal no longer changes anything in another (sched(7), "The autogroup feature").

</details>

## Part 1 — Pushing a running program to the back: renice

### The idea

You can't ask `encoder` to work less, and stopping it would lose the videos. You can tell the scheduler that, when anything else wants processor 0, `encoder` comes last. `renice` changes a running process's nice value in place.

### See the competition

First make a competitor. Start a short job of your own on processor 0, so it competes with `encoder`, and look at the shares with `top`:

```bash on:srv1
taskset -c 0 timeout 40 sha1sum /dev/zero &
sleep 3; top -b -n2 -d2 -o %CPU | grep -E 'PID|encoder|sha1sum' | tail -3
```

| Part | Meaning |
|---|---|
| `taskset -c 0` | run the command on processor 0 only |
| `timeout 40` | end the command after 40 seconds |
| `sha1sum /dev/zero` | the same busy work `encoder` does |
| `&` | run it in the background, so you get your prompt back (lab 3) |
| `top -b` | batch mode: print plain text instead of a live screen |
| `-n2 -d2` | two snapshots, two seconds apart; the second is measured over those two seconds |
| `-o %CPU` | sort by processor use, busiest first |
| `grep -E` with `PID`, `encoder`, `sha1sum` | keep the header lines and the two busy processes |
| `tail -3` | keep the last three lines: the second snapshot's header and its two lines |

Your job lasts 40 seconds, and Task 1 needs it still running. If you take longer than that over the card below, start it again with the first line.

```text
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    146 root      20   0    9940   3756   3096 R  49.0   0.0   0:09.80 encoder
    219 root      20   0    9940   3752   3096 R  48.0   0.0   0:02.53 sha1sum
```

The columns that matter here:

- `PR` and `NI`: priority and nice value. Both processes are at nice 0, so `PR` is 20.
- `S`: the state letter; `R` is running.
- `%CPU`: the share of one processor over the last two seconds.
- `TIME+`: total processor time used so far, in minutes, seconds and hundredths.

`VIRT`, `RES` and `SHR` are memory sizes, which this lab doesn't use (top(1) explains them).

Two processes at the same nice value on one processor: 49.0 and 48.0, about half each. Your job gets half as much work done as it would on an idle processor.

```show
title: "Two runnable processes on processor 0, shared by weight"
text: "Step through top's lines for the two busy processes, before and after renice 19."
simplifies: "Only top's PID, PR, NI, %CPU and COMMAND columns for the two busy processes are shown; %CPU is measured over two seconds, so it wobbles from run to run."
scene:
  type: table
  from: "systemd-processes-priority, top -b -n2 -d2 on srv1 (this lab's run)"
tables:
  "top, processor 0":
    columns: [PID, COMMAND, PR, NI, "%CPU"]
    rows:
      - ["146", encoder, "20", "0", "49.0"]
      - ["219", sha1sum, "20", "0", "48.0"]
simulate:
  - caption: "Both processes are runnable at nice 0, so both get the same weight, 1024, in the kernel's table. Each gets 1024 / 2048 of processor 0: about half, 49.0 and 48.0 here."
    mark: {"top, processor 0": {"146": {"%CPU": info}, "219": {"%CPU": info}}}
  - caption: "renice -n 19 changes encoder's nice value in place: renice prints old priority 0, new priority 19. Nothing restarts. top's priority column, PR, is 20 + nice, so it reads 39."
    tables: {"top, processor 0": {set: [["146", encoder, "39", "19", "49.0"]]}}
    mark: {"top, processor 0": {"146": {NI: warn, PR: warn}}}
  - caption: "Nice 19 weighs 15, so encoder's share against one nice-0 process is 15 / 1039, about 1.4 %. top measures 95.0 for sha1sum and 1.5 for encoder."
    tables: {"top, processor 0": {set: [["219", sha1sum, "20", "0", "95.0"], ["146", encoder, "39", "19", "1.5"]]}}
    mark: {"top, processor 0": {"219": {"%CPU": ok}, "146": {"%CPU": warn}}}
  - caption: "The result: encoder still runs, at a sliver. When sha1sum's timeout 40 ends it, encoder is alone on processor 0 and gets all of it again."
```

**Predict.** After `renice -n 19`, what share of processor 0 do you expect each process to get, and will `encoder` still run at all?

**Task 1.** Give `encoder` the nicest value there is, 19, while your job is still running, and watch the shares change:

```bash on:srv1
renice -n 19 -p $(pgrep -x encoder)
sleep 1; top -b -n2 -d2 -o %CPU | grep -E 'PID|encoder|sha1sum' | tail -3
ps -o pid,ni,pri,stat,cmd -C encoder,sha1sum
```

- `renice -n 19 -p PID` sets the nice value of that one process to 19.
- The `top` line is the same as before.
- `ps -o pid,ni,pri,stat,cmd` prints PID, nice value, `ps`'s priority, state and command line. `-C encoder,sha1sum` selects both programs by name.

### What happened

```text
146 (process ID) old priority 0, new priority 19
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    219 root      20   0    9940   3752   3096 R  95.0   0.0   0:05.63 sha1sum
    146 root      39  19    9940   3756   3096 R   1.5   0.0   0:09.84 encoder
    PID  NI PRI STAT CMD
    146  19   0 RNs  /usr/local/bin/encoder /dev/zero
    219   0  19 R    sha1sum /dev/zero
```

Read it in three pieces.

1. **renice's line.** It says "priority", but means the nice value: PID 146 went from 0 to 19.
2. **top.** Your `sha1sum` jumped to almost the whole processor and `encoder` fell to a sliver: 95.0 to 1.5 here. That is near the 98.6 to 1.4 split the weights predict. top measures over two seconds, so its numbers wobble a little from run to run, and your PIDs will differ. `encoder`'s `PR` is now 39, which is 20 + 19.
3. **ps.** `NI` is 19 for `encoder`. The `N` in `RNs` marks the lowered priority. `ps` prints its own `PRI` scale, where nice 19 shows as 0 and nice 0 as 19: another reason to read `NI`.

`encoder` still runs. Once your job ends (`timeout 40` stops it), `encoder` has processor 0 to itself and runs at full speed again. That is the point of nice: idle capacity is never wasted, it just goes to whoever is less nice.

```quiz
question: "encoder runs at nice 19 and nothing else wants processor 0. How much of processor 0 does it get?"
choices:
  - text: "All of it, because weights only matter when processes compete"
    correct: true
    why: "Shares are split among runnable processes; with no competitor, encoder's small weight is the whole total."
  - text: "About 1.4 %, the share for nice 19"
    why: "1.4 % was its share against one nice-0 competitor; alone, it gets everything."
  - text: "None until the next reboot"
    why: "nice never starves a process for good; it only changes the split."
```

## Part 2 — Starting a job politely: nice

### The idea

A backup is the classic "run it, but don't let anyone notice" job. Instead of starting it and lowering it afterwards, start it at the right value. The `nice` command runs another command at a given nice value. With no command, it prints the current value:

```bash on:srv1
nice
nice -n 10 nice
```

```text
0
10
```

The first line is your shell's own value, 0. The second line shows `nice` running `nice`: the outer one raises the value by 10 (`-n 10`) and starts the inner one, which reports the value it inherited.

```show
title: "A nice value passes from parent to child"
text: "Step through nice starting nightly-backup and the backup starting its own commands."
simplifies: "nice and nightly-backup are drawn as two nodes, but they are one process: exec swaps the program and keeps the PID and the nice value. Only one child of nightly-backup is drawn."
stage:
  nodes:
    shell: {at: [40, 130], icon: "⌨", label: "your shell (nice 0)"}
    nice: {at: [240, 130], icon: "⚙", label: "nice -n 10"}
    backup: {at: [440, 130], icon: "⚙", label: "nightly-backup"}
    tar: {at: [440, 250], icon: "⚙", label: "tar"}
  links:
    - shell-nice
    - nice-backup
    - backup-tar
simulate:
  - caption: "Your shell starts nice as a new process (fork, then exec). Like every child, it inherits the shell's nice value, 0."
    send: [{from: shell, to: nice, label: "fork + exec"}]
    ports: {nice:shell: {text: "nice 0", tone: info}}
  - caption: "nice raises its own value by 10, then replaces its program with nightly-backup (exec). It is the same process, so the value stays 10."
    send: [{from: nice, to: backup, label: "exec"}]
    ports: {nice:shell: {text: "nice 10", tone: warn}, backup:nice: {text: "nice 10", tone: warn}}
  - caption: "Every 30 seconds nightly-backup starts tar as its child. tar inherits nice 10 too. The result: the whole job stays polite without anyone setting it again."
    send: [{from: backup, to: tar, label: "fork + exec"}]
    ports: {tar:backup: {text: "nice 10", tone: warn}}
```

**Predict.** If `nightly-backup` starts `tar` every 30 seconds, what nice value will each `tar` have?

**Task 2.** Start `nightly-backup` at nice 10, in the background, with its output in a log file:

```bash on:srv1
nice -n 10 nightly-backup > /var/log/nightly-backup.log 2>&1 &
ps -o pid,ni,cmd -C nightly-backup
```

| Part | Meaning |
|---|---|
| `nice -n 10 nightly-backup` | start `nightly-backup` with a nice value 10 higher than your shell's 0 |
| `> /var/log/nightly-backup.log` | send its normal output to that file |
| `2>&1` | send its error output to the same place |
| `&` | run it in the background, so you get your prompt back (lab 3 is about exactly that) |
| `ps -o pid,ni,cmd -C nightly-backup` | show its PID, nice value and command line |

`tar` itself is too quick to catch: `/srv` is only a few kilobytes, so each `tar` finishes in a few milliseconds (measured: 9 ms). `nightly-backup`'s other child, the `sleep 30` it waits in, shows the same thing and is there almost all the time:

```bash on:srv1
ps -o pid,ppid,ni,cmd --ppid $(pgrep -x nightly-backup)
```

`--ppid` lists the processes whose parent is the PID that `$(pgrep -x nightly-backup)` puts there. Measured: `sleep 30` at `NI 10`, its parent's value.

### What happened

`ps` showed `nightly-backup` at `NI 10`, and its `sleep 30` child at `NI 10` too. Every `tar` it starts inherits that value the same way, because a new process copies its parent's nice value (setpriority(2)). Started this way, a job is polite from its first instruction, including any work it does right at start-up, which a later `renice` would miss.

`srv1`'s own maintenance jobs are set up the same way. `systemctl cat man-db.service plocate-updatedb.service` prints both unit files. Both contain `Nice=19`, and `IOSchedulingClass=idle`, its disk-time cousin, so systemd starts them nice (series `systemd-units`).

```quiz
question: "You start a script with nice -n 10, and it starts five helper programs. What nice value do the helpers have?"
choices:
  - text: "10, inherited from the script"
    correct: true
    why: "A child starts with its parent's nice value."
  - text: "0, because only the program nice started directly is changed"
    why: "The value is copied into every child the script starts."
  - text: "20, because each generation adds 10"
    why: "Children copy the value; they don't add to it. The top is 19 anyway."
```

## Part 3 — Everyone at once, and who may undo it

### The idea

bob runs a file sync and a search indexer, and between them they start new processes all day. Chasing PIDs is hopeless. `renice` can select by user (`-u`), changing every process that user runs right now; their future children inherit the new value. First, list what bob runs (`-u bob` selects processes by user):

```bash on:srv1
ps -o pid,user,ni,cmd -u bob
```

```show
title: "renice -u changes every process bob runs, and only root can take it back"
text: "Step through renice by user, then bob trying to lower his own value."
simplifies: "Output as printed in this lab's run; the PIDs on your srv1 will differ."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-processes-priority, renice and ps on srv1 (this lab's run)"}
simulate:
  - caption: "root sets every process of user bob to nice 5. renice names bob by his user ID, 1000."
    run:
      cmd: renice -n 5 -u bob
      out: "1000 (user ID) old priority 0, new priority 5"
      hl: {"new priority 5": warn}
  - caption: "All four of bob's processes changed: his two programs and the sleep 20 each was running."
    run:
      cmd: ps -o pid,user,ni,cmd -u bob
      out: |
            PID USER      NI CMD
            152 bob        5 /bin/bash /usr/local/bin/bob-sync
            156 bob        5 /bin/bash /usr/local/bin/bob-index
            315 bob        5 sleep 20
            316 bob        5 sleep 20
      hl: {"bob-sync": info}
  - caption: "bob tries to set bob-sync back to 0. Lowering a nice value needs a special right, the capability CAP_SYS_NICE, or a raised nice limit (RLIMIT_NICE). bob's limit is 0, so the kernel refuses. Only root can bring it back down."
    run:
      cmd: "su bob -c 'renice -n 0 -p $(pgrep -x bob-sync)'"
      out: "renice: failed to set priority for 152 (process ID): Permission denied"
      hl: {"Permission denied": bad}
```

**Predict.** After root sets bob's processes to nice 5, can bob set one of them back to 0?

**Task 3.** Set every process bob runs to nice 5, then try, as bob, to undo it:

```bash on:srv1
renice -n 5 -u bob
ps -o pid,user,ni,cmd -u bob
su bob -c 'renice -n 0 -p $(pgrep -x bob-sync)'
```

- `renice -n 5 -u bob` sets every process of user bob to nice 5.
- `ps ... -u bob` lists them again to check.
- `su bob -c '...'` runs the quoted command as bob. As root you need no password for that. The single quotes keep `$(pgrep ...)` for bob's shell to run.

### What happened

```text
1000 (user ID) old priority 0, new priority 5
    PID USER      NI CMD
    152 bob        5 /bin/bash /usr/local/bin/bob-sync
    156 bob        5 /bin/bash /usr/local/bin/bob-index
    315 bob        5 sleep 20
    316 bob        5 sleep 20
renice: failed to set priority for 152 (process ID): Permission denied
```

`renice -u` named bob by his user identifier (UID), 1000, and changed all four processes: the two programs and the `sleep 20` each was running. bob's attempt to go back to 0 failed with "Permission denied". Lowering a nice value needs root (strictly, a raised `RLIMIT_NICE` or the `CAP_SYS_NICE` capability, one of the separate units that root's powers are divided into), so a user can never win back priority an administrator took. Without that rule, every user would renice everything to -20 and nice would mean nothing.

For a lasting per-user setting, `/etc/security/limits.conf` has a `priority` item, which applies at each login.

```quiz
question: "Why may an ordinary user raise a nice value but not lower it?"
choices:
  - text: "Lowering takes processor time from other users, so it needs privilege; raising only gives time away"
    correct: true
    why: "A lower nice value means a bigger share at everyone else's expense, so the kernel requires CAP_SYS_NICE or a raised RLIMIT_NICE."
  - text: "Nice values can only go up during a process's life"
    why: "root can lower a value as well as raise it; the limit is on who may lower, not on direction."
  - text: "Because the user doesn't own their own processes"
    why: "bob owns them, which is why he may make them nicer. What the card shows him refused is lowering the value."
```

## Summary

- When more processes are ready than there are processors, the scheduler gives each a share in proportion to its weight.
- You choose a nice value from -20 to 19, and the kernel turns it into a weight. A higher number means a smaller share.
- Each step changes the weight by the same factor, so only the difference between two nice values matters.
- You moved the video encoder from nice 0 to nice 19. Its share of the busy processor fell from about half to about one and a half percent.
- Nice caps nothing. With no competitor, a process at nice 19 still gets the whole processor.
- You started the backup at nice 10, and the programs it started inherited that value.
- You lowered every process of one user in one command, and that user couldn't undo it.
- Anyone may make their own processes nicer; only root may go back down.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Scheduler | The part of the kernel that decides which process runs next | The scheduler shares processors by weight |
| Weight | The number that sets a process's share of a busy processor | The scheduler shares processors by weight |
| Share | A process's weight divided by the weight of everyone runnable | The nice value |
| Nice value | The setting from -20 to 19 that the kernel turns into a weight | The nice value |
| Nice and priority columns | The nice value, and the same setting counted another way, in top and ps | The nice value |
| Nice limit (RLIMIT_NICE) | How far a process may lower its nice value; 0 by default | The nice value |
| Autogroup | The kernel's grouping of processes by session on a desktop | The nice value (fold) |
| nice | The command that starts a program at a chosen nice value | Part 2 |
| renice | The command that changes the nice value of running processes | Part 1 |

## Verify

```console
labctl check systemd-processes-priority
```

The **Checks** panel runs the same checks.

## Security lens

- A user who can't get root can still slow everyone down with a busy loop; nice only limits a process when someone sets it. `top -o %CPU` and `ps -eo user,pcpu --sort=-pcpu` show who is taking the processor.
- Negative nice values are a privilege: an attacker who gains `CAP_SYS_NICE` can starve monitoring tools. `grep Cap /proc/PID/status` and `capsh --decode` show who holds it.
- Nice doesn't cap anything: a nice-19 process still takes every idle cycle. A hard ceiling needs control groups, such as systemd's `CPUQuota=` (series `systemd-units`).
- `/etc/security/limits.conf` can stop users raising their own priority at all; a change there applies at next login.

## Further consideration

1. Nice divides processor time but not disk time. Why might a nice-19 backup still make the server feel slow, and what would you look at to find out?
2. Two teams share one database server. Would you rather give their programs different nice values, or give each team a hard processor limit? What does each choice do when the other team is idle?

## Reference

- [sched(7)](https://man7.org/linux/man-pages/man7/sched.7.html): the fair scheduler, nice values -20 to 19 and their effect on shares, autogroups and how a control group other than the root overrides them (Concepts, Parts 1 and 3)
- [setpriority(2)](https://man7.org/linux/man-pages/man2/setpriority.2.html): who may raise and lower a nice value, `CAP_SYS_NICE`, inheritance by children (Parts 2 and 3)
- [getrlimit(2)](https://man7.org/linux/man-pages/man2/getrlimit.2.html): `RLIMIT_NICE` (Part 3)
- [Linux kernel source, `sched_prio_to_weight`](https://github.com/torvalds/linux/blob/master/kernel/sched/core.c): the weight of each nice value, 1024 for 0, 15 for 19, 88761 for -20 (Concepts)
- [nice(1)](https://man7.org/linux/man-pages/man1/nice.1.html) and [renice(1)](https://man7.org/linux/man-pages/man1/renice.1.html): starting a command at a nice value, changing one by process or user (Parts 1–3)
- [top(1)](https://man7.org/linux/man-pages/man1/top.1.html) and [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html): the `NI` and `PR`/`PRI` columns, `-b -n -d -o`, the `N` state flag, the memory columns (Part 1)
- [taskset(1)](https://man7.org/linux/man-pages/man1/taskset.1.html): pinning a process to processor 0 (Scenario, Part 1)
- [timeout(1)](https://man7.org/linux/man-pages/man1/timeout.1.html) and [su(1)](https://man7.org/linux/man-pages/man1/su.1.html): ending a command after a time limit, running a command as another user (Parts 1 and 3)
- [limits.conf(5)](https://man7.org/linux/man-pages/man5/limits.conf.5.html): the `priority` item (Part 3)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `Nice=` and `IOSchedulingClass=` in a unit; `man-db.service` and `plocate-updatedb.service` on `srv1` set both (measured, Part 2)
- [Linux kernel documentation, "CFS Scheduler"](https://docs.kernel.org/scheduler/sched-design-CFS.html): Ingo Molnar, version 2.6.23, the ideal multi-tasking processor (Introduction, Concepts)
- [Linux kernel documentation, "Scheduler Nice Design"](https://docs.kernel.org/scheduler/sched-nice-design.html): why nice levels multiply, and why nice 19 gets 1.5 % (Concepts)
- [Linux kernel documentation, "EEVDF Scheduler"](https://docs.kernel.org/scheduler/sched-eevdf.html) and [LWN, "An EEVDF CPU scheduler for Linux"](https://lwn.net/Articles/925371/), 2023: the newer scheduler and what nice values can't express (Concepts)
- [sched(7)](https://man7.org/linux/man-pages/man7/sched.7.html): the factor of 1.25 per nice step (Concepts)
- [nice(1), Unix Version 7 manual](http://man.cat-v.org/unix_7th/1/nice): the command, its default of 10 and the super-user rule in 1979 (Introduction)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): root's powers divided into separate units (Part 3)
