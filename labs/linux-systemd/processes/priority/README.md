# Who gets the processor: nice and renice

## Before you start

- `systemd-processes-ps-signals`: `ps`, `pgrep`, `top` and the state letters.

## Scenario

Since this morning `srv1` has felt slow. In lab 1 you saw why: `encoder`, the program that converts the office's videos, takes a whole processor all day. Anything else that needs that processor has to share it. The videos can wait; people can't.

In this lab you see how Linux shares a busy processor. Then you push `encoder` to the back of the queue without stopping it, start the nightly backup politely, and calm down every program one user runs.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a container. It has no kernel of its own: its processes are scheduled by the real kernel of the lab's shared virtual machine (VM), so the shares you measure are real. The programs are stand-ins. `encoder` is really `sha1sum` under another name, reading an endless stream of zeros: a stand-in for any program that computes without pause. The lab pinned it to processor 0 with `taskset`, so it never uses more than one processor of the VM, and anything you pin to processor 0 competes with it. `nightly-backup`, `bob-sync` and `bob-index` are short scripts that mostly sleep. Because `srv1` is a container, nice values compete directly here; a desktop may group processes first (see the fold under "The nice value").

## Concepts for this lab

### The scheduler shares processors by weight

A processor, or central processing unit (CPU), runs one thing at a time. Often more processes are ready to run than there are processors. Then the kernel's **scheduler** decides who goes next. It switches between them many times a second, so that each seems to run all the time.

For ordinary processes Linux uses its fair scheduler. Each runnable process gets a share of the processor in proportion to its **weight** (sched(7)).

Think of a pizza shared by weight: everyone at the table gets a slice sized by their weight, not an equal slice. The analogy stops where it matters most. A process that isn't hungry (sleeping) takes no slice at all, and its share goes to the others. So priorities only change anything when processes compete.

### The nice value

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

`top` and `ps` show the nice value as `NI`. They also show a priority (`PR` in top, `PRI` in ps), which is the same setting counted another way. top prints 20 + nice, so nice 0 is `PR 20` and nice 19 is `PR 39`. Read `NI`; it is the number you set.

**Who may change it.** Any user may make their own processes nicer. Only root may lower a nice value, even one the user raised themselves. The reason is `RLIMIT_NICE`, the limit on how far a process may lower its nice value, which is 0 by default (setpriority(2), getrlimit(2)).

**Children inherit it.** A new process starts with its parent's nice value.

`renice` changes the value of processes that are already running. It picks them by process identifier (PID) with `-p`, or by user with `-u`.

<details class="deeper"><summary>Going deeper: autogroups, and why nice works here</summary>

On a desktop, the kernel can group processes by session ("autogroup") and share the processor between groups first, so a nice value only competes with processes in the same terminal. sched(7) describes it and says that placing processes in a control group other than the root one, as every container is, overrides autogrouping. `srv1` is a container, so nice values compete directly here; on your laptop the same experiment may behave differently.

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
text: "Step through the scheduler's shares before and after renice 19."
simplifies: "The scheduler hands out short time slices thousands of times a second; here each step shows only the resulting share."
stage:
  nodes:
    encoder: {at: [60, 60], icon: "⚙", label: "encoder"}
    job: {at: [60, 220], icon: "⚙", label: "your sha1sum"}
    cpu0: {at: [320, 140], icon: "▦", label: "processor 0"}
  links:
    - encoder-cpu0
    - job-cpu0
start:
  ports:
    encoder:cpu0: {text: "nice 0 · 1024", tone: info}
    job:cpu0: {text: "nice 0 · 1024", tone: info}
tables:
  "processor 0":
    columns: [process, nice, weight, share of processor 0]
    rows:
      - [encoder, "0", "1024", "50 %"]
      - [sha1sum, "0", "1024", "50 %"]
simulate:
  - caption: "Both processes are runnable and weigh 1024. The total is 2048, so each gets 1024 / 2048 of processor 0: half."
    send: [{from: cpu0, to: encoder, label: "slice"}, {from: cpu0, to: job, label: "slice", at: 0.4}]
  - caption: "renice 19 drops encoder's weight to 15. Nothing restarts; the scheduler simply sees a lighter process. The total is now 1024 + 15 = 1039."
    ports: {encoder:cpu0: {text: "nice 19 · 15", tone: warn}}
    tables: {"processor 0": {set: [[encoder, "19", "15", "1.4 %"], [sha1sum, "0", "1024", "98.6 %"]]}}
  - caption: "So sha1sum gets 1024 / 1039 of the processor and encoder the rest, a sliver. The result: encoder still runs, and when sha1sum ends (timeout 40), encoder has the processor to itself again."
    send: [{from: cpu0, to: job, label: "slice"}, {from: cpu0, to: job, label: "slice", at: 0.4}, {from: cpu0, to: encoder, label: "sliver", at: 0.8, color: "#868e96"}]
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
text: "Step through renice by user, then bob raising and trying to lower his own value."
simplifies: "Only bob's two programs are drawn; the sleep each is running changes too (Task 3 shows four processes). The kernel's permission check is one step."
stage:
  nodes:
    root: {at: [40, 130], icon: "⌨", label: "root"}
    kernel: {at: [230, 130], kind: server, label: "kernel"}
    sync: {at: [430, 50], icon: "⚙", label: "bob-sync"}
    index: {at: [430, 210], icon: "⚙", label: "bob-index"}
    bob: {at: [230, 260], icon: "👤", label: "bob"}
  links:
    - root-kernel
    - kernel-sync
    - kernel-index
    - bob-kernel
simulate:
  - caption: "root runs renice -n 5 -u bob. The kernel changes every process whose user is bob."
    send: [{from: root, to: kernel, label: "renice -u bob"}, {from: kernel, to: sync, label: "nice 5", at: 0.7}, {from: kernel, to: index, label: "nice 5", at: 0.7}]
    ports: {sync:kernel: {text: "nice 5", tone: warn}, index:kernel: {text: "nice 5", tone: warn}}
  - caption: "bob may make his own processes nicer still: 5 to 8 is allowed, because it only gives processor time away."
    send: [{from: bob, to: kernel, label: "renice 8 bob-sync"}, {from: kernel, to: sync, label: "nice 8", at: 0.7}]
    ports: {sync:kernel: {text: "nice 8", tone: warn}}
  - caption: "But lowering it, even back to 0, needs privilege. bob's RLIMIT_NICE is 0, so the kernel refuses."
    send: [{from: bob, to: kernel, label: "renice 0 bob-sync", color: "#c92a2a", drop: "Permission denied"}]
  - caption: "The result: bob can only move his values up. Only root can bring them back down. In Task 3 you try only the refused request, so bob-sync stays at 5."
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

`renice -u` named bob by his user identifier (UID), 1000, and changed all four processes: the two programs and the `sleep 20` each was running. bob's attempt to go back to 0 failed with "Permission denied". Lowering a nice value needs root (strictly, the `CAP_SYS_NICE` capability or a raised `RLIMIT_NICE`), so a user can never win back priority an administrator took. Without that rule, every user would renice everything to -20 and nice would mean nothing.

For a lasting per-user setting, `/etc/security/limits.conf` has a `priority` item, which applies at each login.

```quiz
question: "Why may an ordinary user raise a nice value but not lower it?"
choices:
  - text: "Lowering takes processor time from other users, so it needs privilege; raising only gives time away"
    correct: true
    why: "A lower nice value means a bigger share at everyone else's expense, so the kernel requires CAP_SYS_NICE or a raised RLIMIT_NICE."
  - text: "Nice values can only go up during a process's life"
    why: "root lowered encoder in no time; the limit is on who may lower, not on direction."
  - text: "Because the user doesn't own their own processes"
    why: "bob owns them, which is why he may raise bob-sync to 8, as the card shows."
```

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
