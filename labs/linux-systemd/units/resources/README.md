# Hold a service to its resources

## Introduction

**What it is, and the problem it solves.** One runaway service can eat all the memory or all the processor time and take the rest of the server down with it. Limits on a single process don't stop it: a program held to a certain amount can start children, and each child gets the same amount again. Linux solves this with **control groups (cgroups)**: sets of processes that the kernel counts and limits together, so forking doesn't help ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)). On a systemd machine every service already has a group of its own, and a limit is one more line in its unit.

`systemd-primer` told how systemd came to use control groups to find every process of a service. This lab uses the same groups to hold a service to its resources.

**Where it came from.** The work on limits for whole groups came from engineers who posted from Google addresses. In September 2006, Rohit Seth posted patches for running different workloads on one machine, each with limits of its own ([Seth, 2006](https://lwn.net/Articles/199643/)). Paul Menage, who also posted from a Google address, carried the idea on ([Corbet, May 2007](https://lwn.net/Articles/236038/)). It was first called "containers", but that name was judged too general for what is only one part of a container, so it was renamed and merged for Linux 2.6.24 ([Corbet, October 2007](https://lwn.net/Articles/256389/)).

**Where this lab fits.** This is the last of five labs in the `systemd-units` series. It caps the status page writer from `systemd-units-unit-files` and uses `nice` from `systemd-processes-priority` as a point of comparison. After it, `systemd-troubleshooting` puts the whole module to work on three tickets.

## Before you start

- `systemd-units-unit-files`: service units and drop-ins.
- `systemd-processes`: `ps`, `top`, `nice` and the process tree.

This lab is the last of five on services. The status page writer, statuspage, is the service you wrote in the second one, and the two scheduled copies come from the fourth.

## Scenario

`srv1` runs nginx, the status page writer and two scheduled copies. Once a month someone runs `report`, a job that keeps a processor busy for 20 seconds. The office worries that one day a runaway service will eat all the memory and take nginx down with it.

In this lab you:

- look at how systemd groups every process;
- cap the page writer's memory and processes;
- hold `report` to a fifth of one processor;
- watch the kernel stop a job that goes over its memory limit.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

`report.service` was made for this lab: a oneshot service (it runs once and ends) that hashes zeros for 20 seconds and writes a time stamp. Open a terminal on `srv1`; you are `root`.

> **What's real here.** The limits in this lab are real. `srv1` is a container with systemd as process 1, and the groups, limits and kills you see are the lab virtual machine's (VM's) own kernel at work.
>
> Three things differ from a real server:
>
> - `srv1` shares that kernel and the VM with the other lab nodes, so every hungry job here is short or limited.
> - The tree starts at `srv1`'s own root: the `/` row in `systemd-cgtop` counts only `srv1`'s 26 to 29 tasks, and default limits come from the container (you'll see one in Part 1).
> - Your terminal enters the container from outside systemd, so it doesn't sit where a real login would (Part 1 shows where it does sit).

## Concepts for this lab

### Control groups

A **control group (cgroup)** is a set of processes that the kernel counts and limits together. A process belongs to exactly one cgroup, and its children start in the same one.

The everyday comparison is a household budget. Each envelope (a cgroup) holds money for one purpose. Whatever is spent out of an envelope counts against it, however many people (processes) dip into it. Where the picture stops being true: a cgroup can hold smaller cgroups, each with its own budget inside the parent's.

Why did the kernel need this? It already had limits, but they counted each process on its own. A program held to a certain amount could start ten children and have eleven times as much. Limits on a group close that hole: forking doesn't help, because the children are in the same group ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)).

The groups form a tree, shown as directories under `/sys/fs/cgroup`. Each directory holds two kinds of file (kernel documentation, Control Group v2):

- files that report use, such as `memory.current` and `cpu.stat`;
- files that set limits, such as `memory.max`, `cpu.max` and `pids.max`.

Each kind of resource is handled by a **controller**: `memory`, `cpu`, `pids` and others. A group's controllers are switched on for its children by writing to its `cgroup.subtree_control` file.

<details class="deeper"><summary>Going deeper: why there is a version 2</summary>

The first version let you build as many separate trees as you liked, one for memory, another for the processor, and so on. It sounds flexible. In practice, the kernel documentation says, it wasn't useful: most setups ended up with one tree per controller, all nearly alike, and had to repeat every step in each. Controllers couldn't cooperate either, because none could assume anything about where a process sat in another one's tree.

Version 2 has a single tree for everything ([Control Group v2, "Issues with v1 and Rationales for v2"](https://docs.kernel.org/admin-guide/cgroup-v2.html#issues-with-v1-and-rationales-for-v2)). You give up the freedom to group processes one way for memory and another way for the processor. In return, "which group is this process in?" has one answer, and that is what lets one status screen show a service's memory, tasks and processor time together. Linux 4.5 is where Kernel Newbies lists the single tree as considered stable ([Kernel Newbies, Linux 4.5](https://kernelnewbies.org/Linux_4.5)).

</details>

### systemd's tree

systemd puts every unit it starts in a cgroup of its own. It builds the tree from three kinds of unit (systemd.resource-control(5), systemd.special(7)):

| Kind | What it is | On `srv1` |
|---|---|---|
| **slice** | a branch: a group of groups, for sharing out resources | `-.slice` (the root), `system.slice` (every system service) |
| **service** | the processes a service unit started | `system.slice/nginx.service` |
| **scope** | processes started by something else and handed to systemd to watch | `init.scope`: systemd itself |

On a machine people log in to, `user.slice` holds each user's sessions. Nobody logs in to `srv1`, so it has none.

The three kinds answer three needs. A service is something systemd starts itself, so it knows everything about it. A scope covers processes that some other program started, such as a login session, which still have to be counted. A slice holds no processes of its own; it exists so that a limit can cover several services at once ([systemd, New Control Group Interfaces](https://systemd.io/CONTROL_GROUP_INTERFACE/)).

Even without any limits, the grouping changes who gets what. Poettering's example is a web server with a thousand script processes next to a database with a few. Counted by process, the web server takes far more. Counted by service, the two get roughly equal shares of a busy processor ([Poettering, 2012](https://0pointer.de/blog/projects/resources.html)). That sharing needs the processor controller to be switched on for the group, which you'll see happen in Part 2.

### Limits are unit settings

You never write to `/sys/fs/cgroup` yourself. You set keys in the unit (systemd.resource-control(5)), and systemd writes the kernel files:

| Key | Means | Kernel file |
|---|---|---|
| `MemoryMax=64M` | a hard memory ceiling; past it the kernel's out-of-memory (OOM) killer ends processes in the unit | `memory.max` |
| `CPUQuota=20%` | processor time, as a share of one processor: 20% is 0.2 seconds per second; over 100% means more than one | `cpu.max` |
| `TasksMax=16` | at most 16 processes and threads | `pids.max` |

`systemctl set-property UNIT KEY=VALUE` changes a running unit at once, and saves the setting for future boots. With `--runtime` it lasts only until the next reboot (systemctl(1)).

Why go through systemd, when the files are right there? In version 2, each group is to be managed by a single writer, and on a systemd machine that writer is process 1 ([systemd, New Control Group Interfaces](https://systemd.io/CONTROL_GROUP_INTERFACE/)). If you changed a file behind its back, two managers would hold different ideas of the same limit. Going through the unit also means the setting has a home on disk, so it survives a restart and a colleague can find it.

## Part 1 — The tree, and a memory ceiling

### The idea

`top` shows processes. Usually you want to know which *service* is using the processor or the memory, and a service can be many processes: nginx is thirteen processes and statuspage two. A cgroup per service turns that into one number. A limit per service keeps one bad service from starving the rest.

That was a design decision, not a side effect. When the systemd developers looked at resource limits, they concluded that these must be ordinary settings of a service, and "per-service and not per-process" as the older tools were ([Poettering, 2012](https://0pointer.de/blog/projects/resources.html)).

The card follows one `set-property` command from your terminal to the kernel. Each line is a path the setting travels. Sizes here are in megabytes (MB), counted as 1024 × 1024 bytes.

```show
title: "set-property, from command to kernel"
text: "Step through systemctl set-property statuspage MemoryMax=64M TasksMax=16: where systemd writes the setting, and the cgroup file the kernel enforces."
simplifies: "The tree is cut to the paths this card names; srv1's other services and their files are left out. Output from this lab's run, trimmed."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-units-resources, set-property and systemd-cgls on srv1 (this lab's run)"}
  - type: tree
    nodes:
      - {id: root, label: "all of srv1 (cgroup /)"}
      - {id: init, parent: root, label: init.scope}
      - {id: bash, parent: init, label: "1287 bash (your shell)"}
      - {id: sys, parent: root, label: system.slice}
      - {id: nginx, parent: sys, label: nginx.service}
      - {id: sp, parent: sys, label: statuspage.service}
      - {id: sp800, parent: sp, label: "800 /bin/sh …/statuspage"}
      - {id: memmax, parent: sp, label: "mem limit: memory.max"}
      - {id: etc, label: "/etc/…/system.control"}
      - {id: dropd, parent: etc, label: statuspage.service.d/, hidden: true}
      - {id: dmem, parent: dropd, label: 50-MemoryMax.conf, hidden: true}
      - {id: dtasks, parent: dropd, label: 50-TasksMax.conf, hidden: true}
simulate:
  - caption: "systemd-cgls draws the tree of control groups (cgroups): each service is a branch under system.slice. Your shell sits in init.scope, because the lab's terminal enters the container from outside systemd."
    run:
      cmd: systemd-cgls --no-pager | head -24
      out: |
        CGroup /:
        -.slice
        ├─init.scope
        │ ├─   1 /sbin/init
        │ ├─1287 bash
        └─system.slice
          ├─statuspage.service
          │ ├─ 800 /bin/sh /usr/local/bin/statuspage
          │ └─1286 sleep 5
      hl: {"statuspage.service": info}
    mark: {bash: {text: here, tone: info}, sp: {text: no limit, tone: muted}}
  - caption: "set-property asks systemd to change two limits on the running unit. It prints nothing."
    run: {cmd: systemctl set-property statuspage.service MemoryMax=64M TasksMax=16, out: ""}
  - caption: "systemd saved each key as its own drop-in under /etc/systemd/system.control, so it applies at the next boot too."
    run:
      cmd: ls /etc/systemd/system.control/statuspage.service.d/
      out: "50-MemoryMax.conf  50-TasksMax.conf"
      hl: {"50-MemoryMax.conf": ok}
    add: [dropd, dmem, dtasks]
    mark: {dmem: {text: new, tone: ok}, dtasks: {text: new, tone: ok}}
  - caption: "systemd also wrote the limit into the kernel's file for statuspage's cgroup: 67108864 bytes, 64 × 1024 × 1024. From now on the kernel enforces it."
    run:
      cmd: cat /sys/fs/cgroup/system.slice/statuspage.service/memory.max
      out: "67108864"
      hl: {"67108864": ok}
    mark: {memmax: {text: "67108864", tone: ok}, sp: {text: "max 64M", tone: ok}}
  - caption: "The status shows both drop-ins, two tasks under a limit of 16, and the memory ceiling. The service was not restarted."
    run:
      cmd: systemctl status statuspage | head -9
      out: |
            Drop-In: /etc/systemd/system.control/statuspage.service.d
                     └─50-MemoryMax.conf, 50-TasksMax.conf
              Tasks: 2 (limit: 16)
             Memory: 560K (max: 64M, available: 63.4M, peak: 1.7M)
      hl: {"(limit: 16)": ok, "max: 64M": ok}
```

**Predict.** Your terminal's shell is a process too. In which cgroup will `systemd-cgls` show it?

**Task 1.** Look at the tree and write the process number of statuspage's own script into `/root/answers/statuspage-pid`. Then cap statuspage at 64 megabytes (MB) of memory and 16 tasks, and find where the setting went:

```bash on:srv1
systemd-cgls --no-pager | head -24
systemctl set-property statuspage.service MemoryMax=64M TasksMax=16
ls /etc/systemd/system.control/statuspage.service.d/
cat /sys/fs/cgroup/system.slice/statuspage.service/memory.max
systemctl status statuspage | head -9
```

Line by line:

- `systemd-cgls` draws the cgroup tree with the processes in each group. `--no-pager` prints straight out, and `| head -24` keeps the first 24 lines.
- `systemctl set-property statuspage.service MemoryMax=64M TasksMax=16` sets two limits on the running service at once.
- `ls` lists the drop-in folder `set-property` writes to.
- `cat …/memory.max` reads the limit straight from the kernel's file for statuspage's cgroup.
- `systemctl status statuspage | head -9` shows the first 9 lines of the service's status.

### What happened

```text
CGroup /:
-.slice
├─init.scope
│ ├─   1 /sbin/init
│ ├─1287 bash
│ ├─1297 systemd-cgls --no-pager
│ └─1298 head -24
└─system.slice
  ├─cron.service
  │ └─769 /usr/sbin/cron -f
  ├─nginx.service
  │ ├─785 nginx: master process /usr/sbin/nginx -g daemon on; master_process on…
  │ ├─786 nginx: worker process
  ...
  ├─statuspage.service
  │ ├─ 800 /bin/sh /usr/local/bin/statuspage
  │ └─1286 sleep 5
```

Each branch is a cgroup, and under it are its processes: the process number, then the command. Each service is one branch under `system.slice`. statuspage's two processes are its shell script and the `sleep 5` it waits in.

The script, `/bin/sh /usr/local/bin/statuspage`, is the one systemd started: the service's main process. The `sleep` is a child it starts every five seconds, so its number changes each time. Find the script's line in your own tree (here it was `800`; if statuspage's branch falls past the first 24 lines, `systemd-cgls --no-pager -u statuspage.service` draws that branch alone) and type your answer line yourself, with your number in place of `PID`:

```text
mkdir -p /root/answers; echo PID > /root/answers/statuspage-pid
```

`mkdir -p` makes the folder if it isn't there yet. The check asks systemd for statuspage's main process (`systemctl show -p MainPID`) and compares it with your number. `set-property` doesn't restart the service, so the number stays the same through the rest of the task.

Your shell, `bash`, sits in `init.scope`, next to systemd, not in a service. The lab's terminal enters the container from outside systemd, and `cat /proc/self/cgroup` in it prints `0::/init.scope`.

```text
50-MemoryMax.conf  50-TasksMax.conf
67108864
```

`set-property` wrote one drop-in per key under `/etc/systemd/system.control`, the first directory in systemd's unit search path (systemd.unit(5)). `memory.max` reads 67108864 bytes: 64 × 1024 × 1024.

```text
    Drop-In: /etc/systemd/system.control/statuspage.service.d
             └─50-MemoryMax.conf, 50-TasksMax.conf
     Active: active (running) since Tue 2026-12-15 16:37:13 UTC; 20ms ago
   Main PID: 1342 (statuspage)
      Tasks: 2 (limit: 16)
     Memory: 560K (max: 64M, available: 63.4M, peak: 1.7M)
```

The status lines, one by one:

- `Drop-In:` lists the two new files.
- `Active:` and `Main PID:` are unchanged by `set-property`: it doesn't restart the service. Measured on `srv1`, the main process identifier (PID) was the same just before and just after the command. (This capture's "20ms ago" and PID come from a run where the service had only just started.)
- `Tasks: 2 (limit: 16)`: two tasks, now capped at 16.
- `Memory: 560K (max: 64M, available: 63.4M, peak: 1.7M)`: in use now, the ceiling, what is left under it, and the most it has used.

Before, `Tasks:` said `limit: 4295`. That is systemd's default: 15% of the smallest of three numbers, `kernel.pid_max`, `kernel.threads-max` and the root cgroup's `pids.max` (systemd-system.conf(5), `DefaultTasksMax=`). In this container the last is 28638.

Why count tasks at all, if memory is already limited? Because a program can run the machine out of process numbers long before it runs out of memory. A **fork bomb**, a program that does nothing but start copies of itself, is the kernel documentation's own example ([Control Group v2, PID](https://docs.kernel.org/admin-guide/cgroup-v2.html#pid)). Without a limit, the harm is wider than one service: when no new process can be started, you can't even start the command to fix it. With a limit, only the unit that ran wild is refused, and your shell still works.

```quiz
question: "You run systemctl set-property --runtime nginx.service MemoryMax=200M and reboot. What is nginx's limit after the reboot?"
choices:
  - text: "No limit: a runtime setting is kept under /run, which is empty after a reboot"
    correct: true
    why: "--runtime writes the drop-in under /run instead of /etc, so it lasts until the next boot."
  - text: "200M, because set-property always saves to disk"
    why: "It does by default; --runtime is exactly the exception."
  - text: "200M, until someone runs daemon-reload"
    why: "A daemon reload rereads the same files; the /run file is only lost at reboot."
```

## Part 2 — A processor quota

### The idea

A processor-hungry job can't use more than all of the machine, but that is plenty to slow everyone else down. You met `nice` in `systemd-processes`: it only changes who goes first when the processors are busy. A quota is a hard share, and it holds even when nothing else wants the processor.

Holding a job back while the processor sits idle sounds wasteful, and the kernel's scheduler normally refuses to do it: spare time goes to whoever can use it. LWN gave two reasons why an administrator might still want such a limit. A customer may have paid for only a certain amount of processor time, or workloads may need strict isolation from each other ([Corbet, 2011](https://lwn.net/Articles/428230/)).

<details class="deeper"><summary>Going deeper: who wrote the processor limit</summary>

Paul Turner's patches for the limit used in this Part were under discussion in 2011 ([Corbet, 2011](https://lwn.net/Articles/428230/)).

</details>

There is a third use close to home: predictability. On a quiet night a job without a quota finishes early, and people come to depend on that speed. With a quota, the quiet night teaches nobody to expect more than the job is meant to get.

### How CPUQuota= works

The kernel shares out processor time in short **periods**. `CPUQuota=20%` becomes `cpu.max` = `20000 100000` (kernel documentation, `cpu.max`):

- in every period of 100 000 microseconds (0.1 seconds),
- the cgroup may run for 20 000 microseconds,
- then it waits for the next period.

The job still finishes, more slowly. Here `report` always takes 20 seconds of wall time (time on the clock), so the difference shows as processor time used, not as a longer run.

The period is the part people forget. The limit isn't "run at a fifth of the speed". It is "run at full speed, then stop until the next period".

For a report nobody is waiting for, that makes no difference. For a service that answers requests, a request that arrives just after the budget is spent has to wait for the next period, even on an idle server. So a quota suits batch work, and on an interactive service it can show up as odd, short delays. The default period is a tenth of a second ([systemd.resource-control(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html)).

You watch it with `systemd-cgtop`, which shows each cgroup's processor use. It needs two samples to compute a rate, so its first sample prints `-` in the `%CPU` column (CPU: central processing unit, the processor).

The card zooms in on one period. The line is the processor `report` runs on.

```show
title: "Inside one 100 ms period of cpu.max"
text: "Step through report's two runs: without a limit, and with CPUQuota=20%, which the kernel's cpu.max file holds as 20000 out of every 100000 microseconds."
simplifies: "One period is drawn as two columns, 0–20 ms and 20–100 ms; the kernel accounts in smaller slices. The rates are systemd-cgtop's second sample."
scene:
  type: lanes
  from: "systemd-units-resources, Task 2: systemd-cgtop, cpu.max and journalctl on srv1 (this lab's run)"
  lanes: [{free: no limit}, {quota: "CPUQuota=20%"}]
  slots: [{first: "0–20 ms"}, {rest: "20–100 ms"}, {rate: "share (cgtop %CPU)"}, {total: "after 20 s"}]
simulate:
  - caption: "The kernel shares out processor time in periods of 100 000 microseconds, 0.1 s. In the first 20 ms the two runs look the same: report is running."
    pins: {now: first}
    mark: {free.first: {text: runs, tone: ok}, quota.first: {text: runs, tone: ok}}
  - caption: "With the quota, cpu.max reads 20000 100000. After 20 000 microseconds the budget is spent, and the kernel holds back (throttles) the whole cgroup until the next period. Without a limit, report runs on."
    pins: {now: rest}
    mark: {free.rest: {text: runs, tone: ok}, quota.rest: {text: "held back (throttled)", tone: warn}}
  - caption: "systemd-cgtop's second sample shows the share: 99.5% of a processor without the limit, 20.0% with it."
    pins: {now: rate}
    mark: {free.rate: {text: "99.5", tone: info}, quota.rate: {text: "20.0", tone: ok}}
  - caption: "report always takes 20 seconds of wall time. The journal's Consumed line gives the processor time it used: 20.004 s without the limit, 4.020 s with it, a fifth."
    pins: {now: total}
    mark: {free.total: {text: "Consumed 20.004s", tone: info}, quota.total: {text: "Consumed 4.020s", tone: ok}}
```

**Predict.** Without a limit, `report` used about 20 seconds of processor time in its 20 seconds. How much will it use with `CPUQuota=20%`?

**Task 2.** Run `report` once without a limit and watch it, then give it `CPUQuota=20%` and run it again:

```bash on:srv1
systemctl start --no-block report
systemd-cgtop -b -n2 -d2 | grep -E '^(/|system.slice/report)'
sleep 20; journalctl -u report -n 1
systemctl set-property report.service CPUQuota=20%
cat /etc/systemd/system.control/report.service.d/50-CPUQuota.conf
systemctl start --no-block report
systemd-cgtop -b -n2 -d2 | grep -E '^(/|system.slice/report)'
cat /sys/fs/cgroup/system.slice/report.service/cpu.max
sleep 20; journalctl -u report -n 1
```

The options:

| Part | Means |
|---|---|
| `start --no-block` | start the job and return at once, without waiting for the oneshot to finish |
| `systemd-cgtop -b` | batch mode: print plain lines instead of a full-screen display |
| `-n2` | take two samples, then stop |
| `-d2` | two seconds between samples |
| `sleep 20; journalctl -u report -n 1` | wait for the run to end, then show its last journal line |

The `grep -E` after each `systemd-cgtop` keeps two kinds of line: those that start with `/` (the whole of `srv1`) and those that start with `system.slice/report`.

### What happened

```text
/                                          26      -    32.6M        -        -
system.slice/report.service                 1      -     1.7M        -        -
/                                          28   99.7    30.6M       0B     3.9K
system.slice/report.service                 3   99.5     1.1M        -        -
```

In a terminal, `systemd-cgtop` heads its columns `CGroup`, `Tasks`, `%CPU`, `Memory`, `Input/s` and `Output/s` (disk reads and writes). In batch mode (`-b`) it leaves the heading out. Each `grep` printed both samples: the first has `-` for `%CPU`, and the second one has the rate. Unlimited, `report` held one processor at about 100%.

```text
Dec 15 16:53:44 srv1 systemd[1]: report.service: Consumed 20.004s CPU time, 1.7M memory peak.
```

systemd writes this "Consumed" line at the end of every run. Unlimited: 20 seconds of processor time in 20 seconds.

```text
# This is a drop-in unit file extension, created via "systemctl set-property"
# or an equivalent operation. Do not edit.
[Service]
CPUQuota=20.00%
```

The drop-in `set-property` wrote for the quota: two comment lines saying where it came from, then the setting under `[Service]`.

```text
/                                            29      -    32.2M        -        -
system.slice/report.service                   3      -     1.1M        -        -
/                                            29   20.4    32.2M       0B   568.8K
system.slice/report.service                   3   20.0     1.1M        -        -
20000 100000
Dec 15 16:38:09 srv1 systemd[1]: report.service: Consumed 4.020s CPU time, 1.7M memory peak.
```

With the quota, `report` got 20.0%. `cpu.max` reads `20000 100000`, the quota per period. The journal says 4.020 seconds of processor time: a fifth of the 20.004 seconds it used unlimited.

systemd switched the `cpu` controller on for `system.slice` only when a unit asked for it. `cat /sys/fs/cgroup/system.slice/cgroup.subtree_control` now lists `cpu memory pids`.

```quiz
question: "report.service has CPUQuota=20% and the server is otherwise idle. How much processor does report get?"
choices:
  - text: "20% of one processor, even though the rest is idle"
    correct: true
    why: "A quota is a hard ceiling per period; it doesn't grow when others are idle."
  - text: "As much as it wants, because nothing else is running"
    why: "That is how nice behaves; CPUQuota throttles the cgroup regardless."
  - text: "20% of all the processors together"
    why: "CPUQuota= counts in units of one processor; 100% is one whole processor."
```

## Part 3 — Over the memory limit

### The idea

Memory is different from processor time. A program can be made to wait for the processor, but not for memory it already holds.

Processor time is like a turn at a machine: if you miss one, another comes. Memory is like floor space: the boxes you've put down stay there until you move them. So when the space is full and nothing can be moved, somebody has to leave.

When a cgroup reaches `memory.max`, the kernel first tries to free some of its memory: by dropping cached file data, or by swapping (moving memory out to disk). If it can't free enough, the kernel's OOM killer ends a process in that cgroup, and only there (kernel documentation, `memory.max`). The rest of the server carries on.

Killing sounds brutal, but compare the alternative. On a server without limits, the shortage belongs to everybody, and the process that is ended may not be the one that caused it. A ceiling settles in advance who pays.

The cost is that you must choose the number. The kernel documentation is frank about this: a strict limit needs an accurate guess of what a program uses, such guesses are hard, and a wrong one ends in a kill, so most people set the limit too loose and waste memory ([Control Group v2, Memory](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory)). systemd's manual page recommends this ceiling as a last line of defense ([systemd.resource-control(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html)). The first question at the end of this lab follows that thread.

### How systemd-run helps

`systemd-run` starts any command as a **transient** unit: a unit made on the spot, with no file in `/etc`, and forgotten when it ends. Its properties are set with `-p` (systemd-run(1)). It is the quickest way to try a limit on a command.

It is more than a shortcut. A command you type in a shell inherits that shell's directory, variables and control group. One started this way gets a clean environment with systemd as its parent, like any other service ([systemd-run(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html)). So a trial run tells you how the real service would behave, and its limits can't touch your own session.

The job is a pipe of two programs. `head -c 200M /dev/zero` writes 200 MB of zero bytes. `tail` reads them and keeps the last ten lines, so it has to hold everything since the last new line. In the card, the line from `head` to `tail` is the pipe, and the other lines carry requests and news to the kernel and systemd.

```show
title: "A 50 MB ceiling and a job that needs 200 MB"
text: "Step through the transient unit mem.service: its start, its status and its journal."
simplifies: "Output from this lab's run, trimmed to the lines that matter; the status's CGroup and log lines are left out, and the journal lines lose their date."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-units-resources, systemd-run and journalctl on srv1 (this lab's run)"}
simulate:
  - caption: "systemd-run makes a temporary (transient) unit, mem.service, with MemoryMax=50M, and returns. head writes 200 MB of zero bytes, and tail has to hold all of it: zeros contain no new line."
    run:
      cmd: "systemd-run --unit=mem -p MemoryMax=50M sh -c \"head -c 200M /dev/zero | tail\""
      out: "Running as unit: mem.service; invocation ID: 8fe6f9d654c5463ca218436d2dfbe273"
      hl: {"mem.service": info}
  - caption: "tail reached the ceiling. What it holds can't be dropped or swapped (the lab VM has no swap), so the kernel's out-of-memory killer (OOM killer) ended a process in this cgroup only. Exit status 137 is 128 + 9, the kill signal (SIGKILL)."
    run:
      cmd: systemctl status mem
      out: |
        × mem.service - [systemd-run] /usr/bin/sh -c "head -c 200M /dev/zero | tail"
             Loaded: loaded (/run/systemd/transient/mem.service; transient)
             Active: failed (Result: oom-kill) since Tue 2026-12-15 16:38:14 UTC; 2s ago
           Main PID: 1530 (code=exited, status=137)
           Mem peak: 50M
      hl: {"Result: oom-kill": bad, "Mem peak: 50M": warn}
  - caption: "The journal tells it in order: the shell reports that tail was killed, then systemd records the out-of-memory kill and the result. nginx and the rest of srv1 noticed nothing."
    run:
      cmd: journalctl -u mem
      out: |
        16:38:14 srv1 sh[1530]: Killed
        16:38:14 srv1 systemd[1]: mem.service: A process of this unit has been killed by the OOM killer.
        16:38:14 srv1 systemd[1]: mem.service: Failed with result 'oom-kill'.
      hl: {"killed by the OOM killer": bad}
```

**Predict.** Will nginx notice anything when `mem.service` is killed?

**Task 3.** Run the job as a transient unit with a 50 MB ceiling, and read what happened to it:

```bash on:srv1
systemd-run --unit=mem -p MemoryMax=50M sh -c "head -c 200M /dev/zero | tail"
sleep 3
systemctl status mem
journalctl -u mem
```

| Part | Means |
|---|---|
| `--unit=mem` | name the transient unit `mem.service` |
| `-p MemoryMax=50M` | set a property on it, here the 50 MB ceiling |
| `sh -c "…"` | run the quoted pipe in a shell, so both programs are in the unit |
| `sleep 3` | give the job time to hit the limit |

### What happened

```text
Running as unit: mem.service; invocation ID: 8fe6f9d654c5463ca218436d2dfbe273
```

`systemd-run` made the unit and returned. The invocation ID is a unique number for this one run.

```text
× mem.service - [systemd-run] /usr/bin/sh -c "head -c 200M /dev/zero | tail"
     Loaded: loaded (/run/systemd/transient/mem.service; transient)
  Transient: yes
     Active: failed (Result: oom-kill) since Tue 2026-12-15 16:38:14 UTC; 2s ago
   Main PID: 1530 (code=exited, status=137)
   Mem peak: 50M
```

Field by field:

- `Loaded:` the unit file was made under `/run/systemd/transient`, not in `/etc`.
- `Active: failed (Result: oom-kill)`: the OOM killer ended it.
- `Main PID: 1530 (code=exited, status=137)`: the shell exited with 137, which is 128 plus signal 9, `SIGKILL`.
- `Mem peak: 50M`: memory peaked at exactly the ceiling.

```text
Dec 15 16:38:14 srv1 sh[1530]: Killed
Dec 15 16:38:14 srv1 systemd[1]: mem.service: A process of this unit has been killed by the OOM killer.
Dec 15 16:38:14 srv1 systemd[1]: mem.service: Failed with result 'oom-kill'.
```

The journal tells it in order: the shell reports that `tail` was killed, then systemd records the OOM kill and the result.

nginx noticed nothing. The OOM killer only looked inside `mem.service`'s cgroup.

A failed transient unit stays listed so you can read its result. `systemctl reset-failed mem` forgets it, and then the name can be used again.

```quiz
question: "statuspage has MemoryMax=64M and a bug makes it grow past 64 MB. What happens?"
choices:
  - text: "The kernel's OOM killer ends a process in statuspage's cgroup, and Restart=on-failure starts it again"
    correct: true
    why: "The limit is per cgroup; the kill is an unclean ending, which on-failure restarts."
  - text: "The whole server runs out of memory and the kernel kills the biggest process anywhere"
    why: "That happens without a limit; with MemoryMax= the kill stays inside the unit's cgroup."
  - text: "statuspage is slowed down until it frees memory, like CPUQuota="
    why: "Memory can't be throttled like processor time; reaching the ceiling means reclaim, then a kill."
```

## Summary

- A control group is a set of processes that the kernel counts and limits together. Children start in their parent's group, so forking doesn't escape a limit.
- systemd gives every service a control group of its own and arranges the groups in a tree of slices, services and scopes.
- Limits are unit settings. systemd is the one writer of the kernel's files, and it saves the setting so that it survives a reboot.
- You capped the status page writer at 64 MB and 16 tasks while it ran, and read the new limit back from the kernel's own file.
- A processor quota is a hard share. It holds even when nothing else wants the processor.
- You held the report to a fifth of one processor, and the journal showed about 4 seconds of processor time instead of 20.
- A program can wait for the processor, but not for memory it already holds. When a group reaches its ceiling and can't free enough, the kernel ends a process in that group only.
- You ran a job that needed 200 MB under a 50 MB ceiling. It was killed, and nginx noticed nothing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Control group (cgroup) | A set of processes the kernel counts and limits together | Control groups |
| Controller | The part that handles one kind of resource, such as memory | Control groups |
| Slice | A branch of the tree: a group of groups, for sharing out resources | systemd's tree |
| Scope | Processes started by something else and handed to systemd to watch | systemd's tree |
| Memory ceiling | The hard limit on a unit's memory (MemoryMax=) | Limits are unit settings |
| Out-of-memory (OOM) killer | The part of the kernel that ends a process when memory runs out | Limits are unit settings; Part 3 |
| Fork bomb | A program that does nothing but start copies of itself | Part 1 |
| Processor quota | A hard share of processor time (CPUQuota=) | Part 2 |
| Period | The short slice of time in which a quota is spent, 0.1 seconds by default | Part 2 |
| Transient unit | A unit made on the spot, with no file in /etc, and forgotten when it ends | Part 3 |

## Verify

```console
labctl check systemd-units-resources
```

The **Checks** panel runs the same checks.

## Security lens

- An attacker or a bug can exhaust a server without breaking in: a fork bomb, a request that eats memory. `TasksMax=` and `MemoryMax=` keep the damage inside one unit.
- Notice it: `systemd-cgtop` sorts by processor or memory use per service; `journalctl -k` and the unit's journal show OOM kills; `systemctl show -p NRestarts` shows a service that keeps dying.
- Limits are only as good as the file that sets them. `systemctl cat` shows the drop-ins under `/etc/systemd/system.control`, and `systemctl revert UNIT` removes every drop-in a unit has, including any you wrote yourself (it removed nginx's `restart.conf` too, when we tried it).
- Stop it: give every service that faces the network a memory and task limit, chosen from its measured peak (`Mem peak:` in `systemctl status`).

## Further consideration

1. `MemoryMax=` kills when the ceiling is reached. systemd.resource-control(5) also has `MemoryHigh=`. How does it behave differently, and when would you want both?
2. You could put nginx, statuspage and report into one slice of their own with one shared limit. When is a limit per slice better than a limit per service?

## Reference

- [Control Group v2, kernel documentation](https://docs.kernel.org/admin-guide/cgroup-v2.html): the tree, controllers and `cgroup.subtree_control`, `cpu.max`, `memory.max` and the OOM killer, `pids.max` (Concepts, Parts 2 and 3)
- [systemd.resource-control(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html): `CPUQuota=`, `MemoryMax=`, `MemoryHigh=`, `TasksMax=`, `Slice=` (Concepts, Parts 1 to 3)
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `-.slice`, `system.slice`, `user.slice`, `init.scope` (Concepts)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `set-property`, `--runtime`, `--no-block`, `revert`, `reset-failed` (Parts 1 to 3)
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): `/etc/systemd/system.control` first in the unit search path (Part 1)
- [systemd-system.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd-system.conf.html): `DefaultTasksMax=`, 15% (Part 1)
- [systemd-cgls(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-cgls.html) and [systemd-cgtop(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-cgtop.html): the tree, and `-b`, `-n`, `-d` (Parts 1 and 2)
- [systemd-run(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html): transient units, `--unit=`, `-p`, `--wait` (Part 3)
- Lennart Poettering, ["Rethinking PID 1"](https://0pointer.de/blog/projects/systemd.html), blog post, 30 April 2010: limits per process and how forking escapes them (Introduction, Concepts)
- Lennart Poettering, ["systemd for Administrators, Part XVIII: Managing Resources"](https://0pointer.de/blog/projects/resources.html), blog post, 24 October 2012: per service, not per process; the web server and database example (Concepts, Part 1)
- [New Control Group Interfaces](https://systemd.io/CONTROL_GROUP_INTERFACE/), systemd.io: a single writer for each group; services, scopes and slices (Concepts)
- Rohit Seth, ["Containers: Introduction"](https://lwn.net/Articles/199643/), patch posting, 14 September 2006, on LWN.net: the first patches and their purpose (Introduction)
- Jonathan Corbet, ["Notes from a container"](https://lwn.net/Articles/256389/), LWN.net, 29 October 2007: the new name, and the merge for Linux 2.6.24 (Introduction)
- Jonathan Corbet, ["Process containers"](https://lwn.net/Articles/236038/), LWN.net, 29 May 2007: the work moving from Rohit Seth to Paul Menage, both at Google (Introduction)
- [Linux 4.5](https://kernelnewbies.org/Linux_4.5), Kernel Newbies: the single tree declared stable (Concepts)
- Jonathan Corbet, ["CFS bandwidth control"](https://lwn.net/Articles/428230/), LWN.net, 16 February 2011: why limit a job when the processor is idle, Paul Turner's patches (Part 2)
- Measured on this lab's `srv1` (systemd 257.13, cgroup v2): every output above, including `-` in the first sample of `systemd-cgtop`, the controllers switched on for `system.slice`, and `systemctl revert` removing a drop-in made by `systemctl edit`
