# Hold a service to its resources

## Before you start

- `systemd-units-unit-files`: service units and drop-ins.
- `systemd-processes`: `ps`, `top`, `nice` and the process tree.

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

`report.service` was made for this lab: a oneshot that hashes zeros for 20 seconds and writes a time stamp. Open a terminal on `srv1`; you are `root`.

> **What's real here.** The limits in this lab are real. `srv1` is a container with systemd as process 1, and the groups, limits and kills you see are the lab virtual machine's (VM's) own kernel at work. Three things differ from a real server. First, `srv1` shares that kernel and the VM with the other lab nodes, so every hungry job here is short or limited. Second, the tree starts at `srv1`'s own root: the `/` row in `systemd-cgtop` counts only `srv1`'s 26 to 29 tasks, and default limits come from the container (you'll see one in Part 1). Third, your terminal enters the container from outside systemd, so it doesn't sit where a real login would (Part 1 shows where it does sit).

## Concepts for this lab

### Control groups

A **control group (cgroup)** is a set of processes that the kernel counts and limits together. A process belongs to exactly one cgroup, and its children start in the same one.

The everyday comparison is a household budget. Each envelope (a cgroup) holds money for one purpose. Whatever is spent out of an envelope counts against it, however many people (processes) dip into it. Where the picture stops being true: a cgroup can hold smaller cgroups, each with its own budget inside the parent's.

The groups form a tree, shown as directories under `/sys/fs/cgroup`. Each directory holds two kinds of file (kernel documentation, Control Group v2):

- files that report use, such as `memory.current` and `cpu.stat`;
- files that set limits, such as `memory.max`, `cpu.max` and `pids.max`.

Each kind of resource is handled by a **controller**: `memory`, `cpu`, `pids` and others. A group's controllers are switched on for its children by writing to its `cgroup.subtree_control` file.

### systemd's tree

systemd puts every unit it starts in a cgroup of its own. It builds the tree from three kinds of unit (systemd.resource-control(5), systemd.special(7)):

| Kind | What it is | On `srv1` |
|---|---|---|
| **slice** | a branch: a group of groups, for sharing out resources | `-.slice` (the root), `system.slice` (every system service) |
| **service** | the processes a service unit started | `system.slice/nginx.service` |
| **scope** | processes started by something else and handed to systemd to watch | `init.scope`: systemd itself |

On a machine people log in to, `user.slice` holds each user's sessions. Nobody logs in to `srv1`, so it has none.

### Limits are unit settings

You never write to `/sys/fs/cgroup` yourself. You set keys in the unit (systemd.resource-control(5)), and systemd writes the kernel files:

| Key | Means | Kernel file |
|---|---|---|
| `MemoryMax=64M` | a hard memory ceiling; past it the kernel's out-of-memory (OOM) killer ends processes in the unit | `memory.max` |
| `CPUQuota=20%` | processor time, as a share of one processor: 20% is 0.2 seconds per second; over 100% means more than one | `cpu.max` |
| `TasksMax=16` | at most 16 processes and threads | `pids.max` |

`systemctl set-property UNIT KEY=VALUE` changes a running unit at once, and saves the setting for future boots. With `--runtime` it lasts only until the next reboot (systemctl(1)).

## Part 1 — The tree, and a memory ceiling

### The idea

`top` shows processes. Usually you want to know which *service* is using the processor or the memory, and a service can be many processes: nginx is thirteen processes and statuspage two. A cgroup per service turns that into one number. A limit per service keeps one bad service from starving the rest.

The card follows one `set-property` command from your terminal to the kernel. Each line is a path the setting travels. Sizes here are in megabytes (MB), counted as 1024 × 1024 bytes.

```show
title: "set-property, from command to kernel"
text: "Step through what systemctl set-property statuspage MemoryMax=64M changes. Lines show where the setting travels. In the table, infinity and max both mean no limit."
simplifies: "Only the memory key is drawn; TasksMax=16 takes the same path into pids.max."
stage:
  nodes:
    you: {at: [40, 130], icon: "⌨", label: "set-property"}
    pid1: {at: [250, 130], kind: server, label: "systemd"}
    dropin: {at: [250, 20], icon: "📄", label: "system.control drop-in"}
    cg: {at: [460, 130], icon: "📁", label: "statuspage's cgroup"}
    proc: {at: [460, 260], kind: server, label: "statuspage"}
  links:
    - you-pid1
    - pid1-dropin
    - pid1-cg
    - cg-proc
tables:
  "statuspage.service":
    columns: [where, memory limit]
    rows:
      - [unit property MemoryMax, infinity]
      - [memory.max, max]
simulate:
  - caption: "systemctl asks systemd to change MemoryMax on the running unit. Before, the unit says infinity and the kernel file says max: no limit."
    send: [{from: you, to: pid1, label: "MemoryMax=64M", color: "#1c7ed6"}]
  - caption: "systemd saves the setting as a drop-in under /etc/systemd/system.control, so it applies at the next boot too. The unit now says 67108864 bytes: 64 × 1024 × 1024."
    send: [{from: pid1, to: dropin, label: "50-MemoryMax.conf", color: "#1c7ed6"}]
    tables: {"statuspage.service": {set: [[unit property MemoryMax, "67108864"]]}}
  - caption: "It writes the new limit into the unit's cgroup. The process isn't restarted; from now on the kernel enforces 64 MB."
    send: [{from: pid1, to: cg, label: "memory.max", color: "#2b8a3e"}]
    tables: {"statuspage.service": {set: [[memory.max, "67108864"]]}}
    ports: {cg:proc: {text: "max 64M", tone: ok}}
```

**Predict.** Your terminal's shell is a process too. In which cgroup will `systemd-cgls` show it?

**Task 1.** Look at the tree, then cap statuspage at 64 megabytes (MB) of memory and 16 tasks, and find where the setting went:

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

### How CPUQuota= works

The kernel shares out processor time in short **periods**. `CPUQuota=20%` becomes `cpu.max` = `20000 100000` (kernel documentation, `cpu.max`):

- in every period of 100 000 microseconds (0.1 seconds),
- the cgroup may run for 20 000 microseconds,
- then it waits for the next period.

The job still finishes, more slowly. Here `report` always takes 20 seconds of wall time, so the difference shows as processor time used, not as a longer run.

You watch it with `systemd-cgtop`, which shows each cgroup's processor use. It needs two samples to compute a rate, so its first sample prints `-` in the `%CPU` column (CPU: central processing unit, the processor).

The card zooms in on one period. The line is the processor `report` runs on.

```show
title: "Inside one 100 ms period of cpu.max"
text: "Step through how the kernel holds report.service to 20000 microseconds in each 100000. The line is the processor report runs on."
simplifies: "One processor and one period are drawn; the kernel accounts in smaller slices and over every processor."
stage:
  nodes:
    report: {at: [40, 130], kind: server, label: "report.service"}
    cpu: {at: [300, 130], icon: "🔲", label: "a processor"}
  links:
    - report-cpu
tables:
  "this period":
    columns: [time, report]
    rows: []
simulate:
  - caption: "The period starts. report's cgroup has 20 ms of processor time to spend in this 100 ms."
    tables: {"this period": {set: [["0 ms", "runs"]]}}
    ports: {report:cpu: {text: "running", tone: ok}}
  - caption: "After 20 ms of running, the budget is spent. The kernel throttles the whole cgroup: every process in it waits."
    tables: {"this period": {set: [["20 ms", "throttled"]]}}
    ports: {report:cpu: {text: "throttled", tone: warn}}
  - caption: "At 100 ms a new period starts and the budget is back. Over a second, report gets 0.2 s: 20%."
    tables: {"this period": {set: [["100 ms", "runs again"]]}}
    ports: {report:cpu: {text: "running", tone: ok}}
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

When a cgroup reaches `memory.max`, the kernel first tries to free some of its memory: by dropping cached file data, or by swapping (moving memory out to disk). If it can't free enough, the kernel's OOM killer ends a process in that cgroup, and only there (kernel documentation, `memory.max`). The rest of the server carries on.

### How systemd-run helps

`systemd-run` starts any command as a **transient** unit: a unit made on the spot, with no file in `/etc`, and forgotten when it ends. Its properties are set with `-p` (systemd-run(1)). It is the quickest way to try a limit on a command.

The job is a pipe of two programs. `head -c 200M /dev/zero` writes 200 MB of zero bytes. `tail` reads them and keeps the last ten lines, so it has to hold everything since the last new line. In the card, the line from `head` to `tail` is the pipe, and the other lines carry requests and news to the kernel and systemd.

```show
title: "A 50 MB ceiling and a job that needs 200 MB"
text: "Step through mem.service growing into its memory.max. The head–tail line is the pipe; the others carry requests and news."
simplifies: "Memory use is shown in three steps; really it grows a page at a time."
stage:
  nodes:
    head: {at: [40, 130], kind: server, label: "head -c 200M"}
    tail: {at: [260, 130], kind: server, label: "tail"}
    kernel: {at: [480, 130], icon: "🐧", label: "kernel"}
    pid1: {at: [480, 260], kind: server, label: "systemd"}
  links:
    - head-tail
    - tail-kernel
    - kernel-pid1
tables:
  "mem.service":
    columns: [memory.current, memory.max]
    rows:
      - ["0", 50M]
simulate:
  - caption: "head writes 200 MB of zero bytes into the pipe. tail keeps the last ten lines, and zeros contain no new line, so it keeps all of it. Its memory climbs."
    send: [{from: head, to: tail, label: "zeros", color: "#e8590c"}]
    tables: {"mem.service": {set: [["rising", 50M]]}}
  - caption: "tail's memory reaches 50 MB. What it holds is data it read, not cached file data the kernel could drop, and the lab VM has no swap (measured), so the kernel can't get the cgroup back under memory.max."
    send: [{from: tail, to: kernel, label: "more memory", color: "#e8590c"}]
    tables: {"mem.service": {set: [["50M", 50M]]}}
  - caption: "The OOM killer ends a process in this cgroup only. systemd sees the kill and marks the unit failed, Result: oom-kill. The job never finished; nginx and the rest of srv1 carried on untouched."
    send: [{from: kernel, to: tail, label: "SIGKILL", color: "#c92a2a"}, {from: kernel, to: pid1, label: "oom event", color: "#c92a2a", at: 0.8}]
    ports: {tail:kernel: {text: "killed", tone: bad}}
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
- Measured on this lab's `srv1` (systemd 257.13, cgroup v2): every output above, including `-` in the first sample of `systemd-cgtop`, the controllers switched on for `system.slice`, and `systemctl revert` removing a drop-in made by `systemctl edit`
