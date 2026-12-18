# Processes and the init system

## Before you start

This reading builds on `basics-linux-users-processes` (processes and signals) and `users-primer` (every process runs as a user). Nothing here needs a running lab. The labs in this module come back to each idea so you can watch it live.

## The big picture

A Linux machine runs dozens or hundreds of programs at the same time, from a brief file listing to a web server that stays up for months. Something has to start those programs in the right order, keep track of them while they run, and clean up after them when they stop.

Linux solves this with one family tree. Every running program is a **process**, and every process is created by an existing parent process. At the very top sits process 1, the **init system**. The kernel starts process 1 first, and process 1 starts, watches, and stops everything else. On the lab containers, and on most Linux distributions today, process 1 is **systemd**.

## Concepts for this lesson

- **Process**: a running instance of a program. Under the Portable Operating System Interface (POSIX) standard, a finished process waiting to be cleaned up still counts as a process.
- **Process identifier (PID)**: the positive whole number that names one process for as long as it lives.
- **Parent process identifier (PPID)**: the PID of the process that created this one.
- **Init system**: the first program the kernel runs, as PID 1. It brings up the rest of the system and adopts processes whose parents have exited.
- **Unit**: systemd's name for one thing it manages, such as a service, a mount, a timer, or a group of other units.
- **Target**: a unit that only groups other units, giving a whole system state (such as "ready for logins") one name.

## A process and its parent

**The plain idea.** Linux has no "start a brand-new program from scratch" operation. Instead, a process creates a copy of itself, and that copy replaces itself with the new program. It happens in two steps: copy yourself, then become something else.

**Step one: fork.** A program asks the kernel to create a new process through a **system call** (a request to the kernel) named `fork()`. The kernel duplicates the calling process. The new process, called the **child**, gets its own unique PID, and its PPID is set to the parent's PID.

Apart from a short list of exceptions in the `fork(2)` manual page, the child is an exact copy: same program, same memory contents, and same open files. Both copies carry on from the exact same line of code. Only the return value differs: `fork()` returns the child's PID to the parent, and `0` to the child. That is how each copy knows which role it plays.

**Step two: exec.** Usually the child does not want to stay a copy of its parent. It calls `execve()`, which replaces its running program with a new one. The old code, data, and stack are discarded, and the new program starts fresh.

The `execve(2)` manual page is explicit: no new process is created, so the PID and PPID stay the same. When `execve()` succeeds, it never returns, because the code that called it no longer exists. As the POSIX rationale for `fork()` explains, a `fork()` meant to run another program is soon followed by an exec call.

**Step three: wait.** When the child finishes, it does not vanish immediately. The kernel keeps a small record with its PID, its **exit status** (a number saying whether it succeeded or failed), and the resources it used. The kernel notifies the parent with a **signal** (an asynchronous message to a process) called the child-status signal (**SIGCHLD**), which means a child stopped, terminated, or continued.

The parent reads that exit status with a `wait()` system call, and only then does the kernel free the child's record. The GNU Bash manual describes this from the shell's point of view. Bash runs each external program in a separate child process. Unless you start the program in the background with `&` (the shell operator that runs a command without waiting), Bash waits for it to finish and collects its exit status. That exit status is stored in the shell variable `$?` (which holds the exit code of the last foreground command).

```mermaid
sequenceDiagram
  participant B as bash (PID 812)
  participant K as kernel
  participant C as child (PID 813)
  B->>K: fork()
  K-->>B: returns 813
  K-->>C: returns 0
  C->>K: execve("sleep")
  Note over C: still PID 813, now runs sleep
  C->>K: exit(0)
  K-->>B: SIGCHLD
  B->>K: wait() collects status 0
```

An everyday picture: a photocopier that can only copy the page already on the glass. To make a new form, you copy an existing page and write the new content over it. Where the picture stops being true: Linux does not actually duplicate all of the parent's memory at once. It shares the memory pages between parent and child until one of them writes to a page, so a fork followed right away by an exec is cheap.

You can inspect that parent-child link on any Linux system with `ps` (process status), which reads the process table from the kernel:

```text
ps -ef
```

- `ps` prints a snapshot of running processes.
- `-e` selects every process on the system, not just those in your current terminal.
- `-f` prints the full-format listing, which includes both the `PID` and `PPID` columns.

Follow any process's `PPID` upward from parent to parent, and you always reach PID 1. You run `ps` and inspect live process states in `systemd-processes-ps-signals`.

```show
title: bash runs a command with fork, exec and wait
text: You type sleep 60 in bash. Watch the process table.
simplifies: The PIDs 812 and 813 are made up for the example; real PIDs are whatever the kernel hands out next.
stage:
  nodes:
    bash: {at: [80, 120], icon: "⚙", label: "bash · PID 812"}
    child: {at: [400, 120], icon: "⚙", label: "child · PID 813"}
  links: [bash-child]
tables:
  "process table":
    columns: [PID, PPID, program, state]
    rows:
      - [812, "…", bash, running]
simulate:
  - caption: bash calls fork(). The kernel makes a copy of bash with a new PID, 813, whose parent is 812.
    send: [{from: bash, to: child, label: "fork()", color: "#1c7ed6"}]
    tables: {"process table": {set: [[813, 812, bash (copy), running]]}}
  - caption: fork() returns twice. bash gets 813, the child's PID; the child gets 0, so it knows it is the copy.
    ports: {bash:child: {text: "got 813", tone: info}, child:bash: {text: "got 0", tone: info}}
  - caption: The child calls execve() with the sleep program. Its code is replaced; its PID and parent stay the same.
    ports: {bash:child: null, child:bash: {text: "now sleep", tone: ok}}
    tables: {"process table": {set: [[813, 812, sleep, running]]}}
  - caption: Sixty seconds later sleep exits with status 0. The kernel keeps its record and sends SIGCHLD to bash.
    send: [{from: child, to: bash, label: "SIGCHLD", color: "#2b8a3e"}]
    tables: {"process table": {set: [[813, 812, sleep, "exited, not reaped"]]}}
  - caption: bash calls wait(), reads the exit status 0 into $?, and the kernel frees the child's record. The table is back to bash alone and bash shows its prompt again. A parent that never calls wait() would leave the child's record behind, which the next section calls a zombie.
    ports: {child:bash: null}
    tables: {"process table": {del: [813]}}
```

```quiz
question: "A process with PID 813 calls `execve()` to run a different program, and the call succeeds. What is the process's PID afterwards?"
choices:
  - text: "A new PID, because a new program is a new process"
    why: "execve() replaces the program inside the existing process; no new process is created, so nothing gets a new PID."
  - text: "Still 813"
    correct: true
    why: "The code, data and stack are replaced, but the process, and with it the PID and the parent, stay the same."
  - text: "Its parent's PID"
    why: "Only fork() involves a second PID, the child's; execve() doesn't touch who is who."
```

## Orphans, zombies and process 1

**Zombies.** A child that has finished running, but whose parent has not called `wait()` yet, is a **zombie**. It runs no code and holds no memory beyond the kernel's small exit record. Still, it occupies a slot in the process table until the parent **reaps** it (collects its exit status with `wait()` so the kernel can free the record). `ps` marks a zombie with state `Z` and shows its command as `<defunct>`.

Seeing one zombie for a fraction of a second is normal: that is the brief gap between the child exiting and the parent collecting its status. Hundreds of zombies that never disappear point to a bug in the parent, which is failing to wait for its children.

**Orphans.** What if the parent exits before its child finishes? The child still needs someone to collect its exit status later, so the kernel re-parents it. Usually, the orphan is adopted by process 1 (init), which automatically waits for its adopted children so they never pile up as zombies.

There is one exception on Linux. A nearer living ancestor can mark itself as a **subreaper** (through the `PR_SET_CHILD_SUBREAPER` control), meaning it adopts orphaned descendants in its own subtree instead of letting them go all the way to PID 1. systemd itself uses subreapers for this reason. POSIX leaves the exact adopter implementation-defined; on Linux it is the nearest subreaper, or PID 1 if there is none.

A family analogy fits here, with one limit: when parents die, a guardian takes in the children. Unlike a real guardian, init does not raise them. It only waits for them to finish and signs the paperwork.

```show
title: An orphan is adopted by process 1
text: A script starts a long job in the background and then exits before the job does.
simplifies: The PIDs are made up, and there is no subreaper between the job and PID 1, as on the lab containers.
stage:
  nodes:
    init: {at: [240, 30], kind: server, label: "systemd · PID 1"}
    script: {at: [60, 230], icon: "⚙", label: "script · PID 300"}
    job: {at: [420, 230], icon: "⚙", label: "job · PID 301"}
  links: [script-job, init-job]
start:
  links: {job:init: down}
tables:
  "process table":
    columns: [PID, PPID, program]
    rows:
      - [300, "…", script]
      - [301, 300, job]
simulate:
  - caption: The script forked the job and left it running in the background. The job's parent is the script, PID 300.
    ports: {job:script: {text: "PPID 300", tone: info}}
  - caption: The script exits. Its parent reaps it, and the job is now an orphan with no living parent.
    links: {job:script: down}
    ports: {job:script: {text: orphan, tone: warn}}
    tables: {"process table": {del: [300]}}
  - caption: The kernel re-parents the job to PID 1. It keeps running exactly as before; only its PPID changed.
    links: {job:init: up}
    ports: {job:script: null, job:init: {text: "PPID 1", tone: ok}}
    tables: {"process table": {set: [[301, 1, job]]}}
  - caption: When the job exits, the kernel sends SIGCHLD to its new parent. systemd waits for it, so no zombie is left behind.
    send: [{from: job, to: init, label: "SIGCHLD", color: "#2b8a3e"}]
    tables: {"process table": {del: [301]}}
```

**Why process 1 is special.** Every orphan ends up at PID 1, so PID 1 must never disappear. The kernel protects it from stray signals. According to the `kill(2)` manual page, PID 1 only receives signals for which it has explicitly installed a handler, to prevent the system from being brought down by accident. Even root cannot force-kill PID 1 with the unconditional kill signal (**SIGKILL**):

```text
kill -9 1
```

- `kill` sends a signal to a process.
- `-9` chooses signal number 9 (`SIGKILL`), which normally terminates a process immediately without letting it clean up.
- `1` is the target PID (the init system). Because the kernel shields PID 1, this command does nothing to it.

You practice sending signals with `kill` in `systemd-processes-ps-signals`.

**PID 1 inside a container.** Each container gets its own **PID namespace**, which is a separate process-numbering table. The `pid_namespaces(7)` manual page explains that the first process in a new PID namespace becomes PID 1 and acts as that namespace's init. It adopts orphans inside the container, and if it exits, the kernel immediately kills every other process in the namespace with SIGKILL.

That is why `ps -ef` in a lab container shows `/sbin/init` (systemd) as PID 1, even though the virtual machine (VM) hosting the container has its own separate PID 1. Inside a lab container, PID 1's first children are:

- `systemd-journald`, which collects and stores log data;
- `dbus-daemon`, the Desktop Bus (D-Bus) message bus that programs use to talk to one another;
- `systemd-logind`, which tracks user logins and sessions.

You will notice one unusual number in the labs. A shell you open into a lab container from outside with `docker exec` (the command that runs a program inside a running container from the host) shows a PPID of `0`. Its real parent lives in the host VM, outside the container's PID namespace, and `pid_namespaces(7)` specifies that `getppid()` returns `0` in that case. Measured on the lab image, an orphan created inside the container still gets PPID `1`, the container's systemd.

```quiz
question: "In a lab container, a script started from your `docker exec` shell runs `sleep 300 &` and then exits. What does `ps -ef` show as the PPID of the sleep?"
choices:
  - text: "0, like the shell it came from"
    why: "The shell has PPID 0 because its parent is outside the container. The sleep's parent was the script, inside; once the script is gone the sleep is re-parented inside its own namespace."
  - text: "1, the container's systemd"
    correct: true
    why: "The orphan is adopted by the init of its PID namespace, which is systemd, PID 1 in the container."
  - text: "The sleep is killed when its parent exits"
    why: "A parent exiting doesn't kill its children; they are re-parented and keep running."
```

## What an init system is for

**The plain idea.** When the Linux kernel finishes starting itself, nothing else is running yet: no network, no login prompt, and no background services. The kernel starts one program and hands over the rest of the boot. That program is the init system.

By default, the kernel runs `/sbin/init`, unless the `init=` boot parameter names a different program. On Debian, `/sbin/init` is a symbolic link to systemd.

An init system has four main jobs:

- **Bring the system up.** Mount file systems, set the hostname, and start core services (logging, the message bus, the login manager) in a working order.
- **Supervise services.** Track which processes belong to each service, notice when one dies, and restart it when configured to do so.
- **Adopt orphans.** Wait for every orphaned process so zombies do not accumulate.
- **Change state on request.** Start or stop services, switch to rescue mode, or shut down and reboot cleanly by stopping services in order.

**SysV init, the older way.** Before Debian 8 made systemd the default, Debian booted with `sysvinit`, modelled on Unix System V (SysV). Debian still packages it. SysV init reads `/etc/inittab` to find the default **runlevel**: a numbered system state that allows only a chosen set of processes, such as "single user" or "reboot".

For each runlevel, a directory of symbolic links (`/etc/rcN.d` in Debian's `sysv-rc`) decides which shell scripts in `/etc/init.d` run at boot and in what order. Each script accepts actions like `start` and `stop` and runs whatever commands its author wrote for that service.

**systemd, the current way.** systemd calls itself a "system and service manager". Instead of imperative shell scripts, it reads declarative **unit files**: short text files that state what to run and what it depends on. Anything that does not need to wait starts in parallel.

systemd also places each service's processes inside a Linux **control group (cgroup)**, a kernel grouping of processes. Every child process inherits its parent's cgroup, so a service cannot escape tracking by forking. That lets systemd find and stop every process belonging to a service. Without a custom stop command, it sends the polite termination signal (**SIGTERM**) first, and follows up with SIGKILL after a timeout.

Debian Policy requires packages that provide services to ship systemd units. The lab containers run Debian 13 with systemd 257 as PID 1. Because containers share the VM's Ubuntu kernel and have no boot loader of their own, `systemd-reading-boot` covers what happens before process 1 on a real machine.

## Units and dependencies

**The plain idea.** systemd manages **units**. A unit is one resource systemd can start, stop, or monitor, described by a unit file whose name ends in its type.

The type you will work with most is the **service** (such as `cron.service`, a program to run). In total, systemd has eleven unit types: `service`, `socket`, `target`, `device`, `mount`, `automount`, `timer`, `swap`, `path`, `slice`, and `scope`. For example, a `.timer` starts a service on a schedule, a `.mount` mounts a file system, and a `.target` groups other units.

Unit files live in two main directories. Installed packages place their unit files in `/usr/lib/systemd/system`. Your own units and local overrides go in `/etc/systemd/system`. systemd searches `/etc/systemd/system` first, so a file there with the same name wins. You will write and override unit files in `systemd-units-unit-files`.

**Two questions per dependency.** A unit file answers two separate questions about every other unit it references, and systemd keeps them completely independent:

1. **Should that unit run too?** These are **requirement dependencies**. `Wants=other.service` asks systemd to start the other unit as well; if the other unit fails, this unit still starts. `Requires=` is stricter. If the required unit is explicitly stopped, this unit is stopped too. If the required unit fails to start and this unit is ordered after it, this unit does not start.
2. **Which one starts first?** These are **ordering dependencies**. `After=other.service` means: if both units are starting, wait until the other unit finishes starting first. `Before=` states the same rule from the other side.

The `systemd.unit(5)` manual stresses that requirement and ordering are independent. If two units have a requirement dependency but no ordering rule, systemd starts them at the same time. Likewise, `After=` alone never starts the other unit; it only delays startup if something else is already starting that unit.

```mermaid
flowchart TD
  APP["app.service"] -->|"Requires= + After="| DB["db.service"]
  APP -->|"Wants= only"| CACHE["cache.service"]
  DB -.->|"starts first"| APP
  CACHE -.->|"starts at the same time"| APP
```

An analogy for the split: a dinner party. The guest list (who is invited) and the seating plan (who sits down first) are two separate lists. Inviting someone does not say when they arrive, and a seating plan does not invite anyone. Where the analogy stops being true: at a party a missing guest is only awkward, whereas in systemd a failed `Requires=` unit can prevent this unit from starting at all.

When you ask systemd to start a unit, it gathers every unit that the request pulls in and checks that the set is consistent. It then creates a **job** for each unit in its job queue. The ordering rules decide which jobs run immediately and which ones wait.

```show
title: systemd starts app.service and what it depends on
text: app.service has Requires= and After= on db.service, and only Wants= on cache.service. You start app.service.
simplifies: The three services are examples, not units on the lab image. Each start is drawn as one message from systemd; "finished starting" depends on the service's type.
stage:
  nodes:
    systemd: {at: [60, 130], kind: server, label: "systemd · PID 1"}
    db: {at: [380, 20], kind: server, label: db.service}
    app: {at: [380, 140], kind: server, label: app.service}
    cache: {at: [380, 260], kind: server, label: cache.service}
  links: [systemd-db, systemd-app, systemd-cache]
tables:
  "job queue":
    columns: [unit, pulled in by, "job (systemd's to-do item)"]
    rows: []
simulate:
  - caption: You start app.service. systemd reads its dependencies and queues a job, its to-do item for one unit, for app.service and for both units it pulls in.
    tables: {"job queue": {set: [[app.service, you, queued], [db.service, "Requires=", queued], [cache.service, "Wants=", queued]]}}
  - caption: db.service and cache.service have nothing to wait for, so systemd starts both at once. app.service's job waits, because it is ordered After=db.service.
    send:
      - {from: systemd, to: db, label: start, color: "#1c7ed6"}
      - {from: systemd, to: cache, label: start, color: "#1c7ed6"}
    ports: {systemd:app: {text: "wait: After=db", tone: warn}}
    tables: {"job queue": {set: [[app.service, you, "waiting for db"], [db.service, "Requires=", running], [cache.service, "Wants=", running]]}}
  - caption: db.service finishes starting. Nothing is ordered on cache.service, so systemd doesn't wait for it.
    send: [{from: db, to: systemd, label: started, color: "#2b8a3e"}]
    ports: {systemd:db: {text: active, tone: ok}}
    tables: {"job queue": {del: [db.service]}}
  - caption: Now app.service's start job runs.
    send: [{from: systemd, to: app, label: start, color: "#1c7ed6"}]
    ports: {systemd:app: {text: active, tone: ok}}
    tables: {"job queue": {del: [app.service]}}
  - caption: cache.service finishes in its own time, and the queue is empty. The two lists did different jobs. Requires= and Wants= decided which units start; After= decided that app waits for db. Had cache.service failed, app.service would still run. Had db.service failed, app.service's start job would have failed too.
    send: [{from: cache, to: systemd, label: started, color: "#2b8a3e"}]
    ports: {systemd:cache: {text: active, tone: ok}}
    tables: {"job queue": {del: [cache.service]}}
```

```quiz
question: "app.service has `Wants=cache.service` and no ordering on it. cache.service fails to start. What happens to app.service?"
choices:
  - text: "It isn't started, because a dependency failed"
    why: "That is what Requires= plus After= would do. Wants= is the weak form: a failure of the wanted unit doesn't stop this one."
  - text: "It starts anyway"
    correct: true
    why: "With Wants=, systemd starts the other unit too but carries on if it fails, and with no ordering the two start side by side."
  - text: "It waits until cache.service starts successfully"
    why: "Waiting is ordering, which only After= or Before= sets. Wants= says nothing about order."
```

## Targets against runlevels

**The plain idea.** A **target** is a unit that runs no program of its own. It groups other units under one name and marks a milestone during boot. For example, `multi-user.target` represents a non-graphical system ready for users to log in. Starting a target starts everything it pulls in.

**How a target gets its members.** Most targets gather their members through `.wants/` directories. A service's unit file includes an `[Install]` section, such as `WantedBy=multi-user.target`. That line does nothing at run time.

When you enable the service with `systemctl` (systemd's control command), systemd reads `[Install]` and creates a symbolic link to the service inside `multi-user.target.wants/`:

```text
systemctl enable web.service
systemctl enable --now web.service
```

- `systemctl enable web.service` creates the `.wants/` link so the target pulls `web.service` in on future starts, without starting it right now.
- `--now` tells `systemctl` to both create the link and start the service immediately.

Every unit linked in that directory becomes a `Wants=` dependency of the target. So "enabled" simply means "a target wants this unit". You enable and start services in `systemd-units-services`.

**The default target.** At boot, systemd activates `default.target`. That name is not a standalone unit; it is an alias (a symbolic link) pointing to another target, usually `graphical.target` or `multi-user.target`.

On the lab containers, `systemctl get-default` prints `graphical.target`. Because `graphical.target` pulls in `multi-user.target`, activating one name brings up the whole chain. Three `systemctl` subcommands let you inspect and change what boots by default:

```text
systemctl get-default
systemctl set-default multi-user.target
systemctl list-dependencies
```

| Command | What it does |
|---|---|
| `systemctl get-default` | Prints the target that `default.target` currently points to (such as `graphical.target`) |
| `systemctl set-default multi-user.target` | Points the `default.target` alias at `multi-user.target` for future boots |
| `systemctl list-dependencies` | Shows the tree of units pulled in by a unit; with no unit named, it starts from `default.target` |

You run these commands on a live host in `systemd-units-targets`.

```mermaid
flowchart TD
  SI["sysinit.target<br/>mounts, udev, sysctl"] --> BA["basic.target"]
  BA --> MU["multi-user.target"]
  BA --> DM["display-manager.service"]
  MU --> GR["graphical.target"]
  DM --> GR
  DEF["default.target<br/>(an alias)"] -.-> GR
```

This is a shortened version of the boot chart from `bootup(7)`. The manual stresses that boot is highly parallel. Each target is a synchronization point that earlier units must reach, not a rigid one-by-one list. Ordinary services are ordered after `basic.target` by default, so they wait until the basic system is ready.

```show
title: The default target pulls in an enabled service
text: web.service has been enabled with WantedBy=multi-user.target, and the default target is graphical.target. The system boots.
simplifies: web.service is an example name. Every line means "wants". basic.target, which web.service is ordered after, is shown only as a chip, and sysinit.target and everything else multi-user.target wants are left out.
stage:
  nodes:
    gr: {at: [60, 130], kind: server, label: graphical.target}
    mu: {at: [320, 130], kind: server, label: multi-user.target}
    web: {at: [580, 130], kind: server, label: web.service}
  links:
    - {gr-mu: wants}
    - {mu-web: wants}
simulate:
  - caption: systemd activates default.target, which is only an alias (a link) for graphical.target here.
    ports: {gr:mu: {text: starting, tone: info}}
  - caption: graphical.target pulls in multi-user.target.
    send: [{from: gr, to: mu, label: "pulls in", color: "#1c7ed6"}]
    ports: {mu:web: {text: starting, tone: info}}
  - caption: multi-user.target.wants/ holds a link to web.service, made by systemctl enable, so the target wants it and web.service gets a start job.
    send: [{from: mu, to: web, label: "Wants=", color: "#1c7ed6"}]
    ports: {web:mu: {text: "wait: basic", tone: warn}}
  - caption: Wanting says nothing about order. As an ordinary service, web.service is ordered after basic.target, the point where the basic system is ready, so its job waits. Once basic.target is reached, web.service starts.
    ports: {web:mu: {text: active, tone: ok}}
  - caption: With everything it pulls in started, multi-user.target is reached, and then graphical.target. Both stay active together. "Enabled" meant only that a target wants web.service, and that is why it starts at every boot. You try this in systemd-units-targets.
    ports: {mu:web: {text: reached, tone: ok}, gr:mu: {text: reached, tone: ok}}
```

**Runlevels, and how targets replace them.** SysV init used seven numbered runlevels. systemd keeps them only for backwards compatibility. The `runlevel(8)` manual maps them onto targets:

| Runlevel | What it meant | systemd target |
|---|---|---|
| 0 | halt, power off | `poweroff.target` |
| 1 | single user, maintenance | `rescue.target` |
| 2, 3, 4 | multi-user, no graphical login | `multi-user.target` |
| 5 | multi-user with graphical login | `graphical.target` |
| 6 | reboot | `reboot.target` |

Three differences matter:

- **Named and extensible.** Runlevels were a fixed set of numbers; targets have descriptive names, and you can create your own.
- **Multiple targets at once.** SysV init was always in exactly one runlevel. Under systemd, several targets stay active together — for example, both `multi-user.target` and `graphical.target` are active once boot finishes.
- **Runlevels are obsolete.** The `runlevel(8)` manual calls runlevels an obsolete way to start and stop groups of services and advises against using them in new code. The legacy `runlevel` command still exists: it takes no arguments and prints the previous and current runlevel if they are known, or the word `unknown` if neither can be worked out. On the lab containers it prints `unknown`.

Switching system state works through targets as well. **Isolating** a target starts that target and immediately stops every running unit that it does not pull in:

```text
systemctl isolate rescue.target
```

- `isolate` switches the running system to the named target right now and stops every unit not wanted or required by it.
- `rescue.target` is the target to switch to (single-user maintenance mode).

The `systemctl(1)` manual warns that `isolate` is dangerous because processes stop at once.

For SysV compatibility on the kernel command line, systemd still accepts the short numbers `1`, `3`, and `5` to mean `rescue.target`, `multi-user.target`, and `graphical.target`. You run `get-default`, `set-default`, and `isolate` on a lab host in `systemd-units-targets`.

```quiz
question: "You run `systemctl enable web.service`, whose unit has `WantedBy=multi-user.target`. Is web.service running now?"
choices:
  - text: "Yes, enable starts it"
    why: "enable only creates the link in multi-user.target.wants/. Starting needs `systemctl start`, or `enable --now`."
  - text: "No, but it will start whenever multi-user.target is started, for example at the next boot"
    correct: true
    why: "The link makes the target want the service, so starting the target, as boot does, starts it."
  - text: "No, and it won't start at boot unless you also add After=multi-user.target"
    why: "After= only sets order. The Wants= link from the target is what pulls the service in."
```

## The module and the certifications

This module covers topics listed by three Linux certifications, without using exam content:

- **Linux Professional Institute Certification level 1 (LPIC-1), exam 101-500:** objectives 101.3 (change runlevels and boot targets, shut down and reboot), 103.5 (create, monitor, and kill processes; foreground and background jobs), and 103.6 (process priorities). The curriculum mapping also lists 101.2 and 107.2.
- **Red Hat Certified System Administrator (RHCSA), exam EX200 on Red Hat Enterprise Linux (RHEL) 10:** booting into targets, finding and killing busy processes, and process scheduling. It also covers services that start at boot and tasks scheduled with `at`, `cron`, and systemd timers.
- **Linux Foundation Certified System Administrator (LFCS):** Operations Deployment domain — processes and services, scheduled jobs, and kernel parameters.

## Check your understanding

1. You run `ls` from bash. Name the three system calls involved in getting `ls` to run and bash to see its exit status, and say which process makes each one.

   <details class="deeper"><summary>Answer</summary>

   bash calls `fork()` to make a child; the child calls `execve()` to replace itself with `ls`; when `ls` exits, bash calls `wait()` to collect the exit status, which frees the child's record.

   </details>

2. `ps` on a server shows hundreds of `<defunct>` processes, all with the same PPID. Is killing them the fix?

   <details class="deeper"><summary>Answer</summary>

   No: they have already finished; they are zombies waiting for their parent to call `wait()`. The fault is in the parent. If the parent exits (or is restarted), the zombies are re-parented to PID 1 (or a subreaper), which waits for them, and they disappear.

   </details>

3. A service has `After=network-online.target` and nothing else about it. Does that make the network come up?

   <details class="deeper"><summary>Answer</summary>

   No. `After=` is only ordering: it delays this unit if the other one is also being started. To pull it in as well, the unit needs a requirement dependency such as `Wants=network-online.target`, usually together with the `After=`.

   </details>

4. A colleague says the lab container "is in runlevel 5", because `systemctl get-default` shows `graphical.target`. What would `runlevel` print there, and why is "runlevel" the wrong question?

   <details class="deeper"><summary>Answer</summary>

   It prints `unknown`. systemd tracks targets, several of which are active at once, not one numbered runlevel; the runlevel table is only a compatibility mapping, and `graphical.target` would be the closest equivalent of runlevel 5.

   </details>

## Where you'll see this

- `systemd-reading-boot`: from power on to a login prompt — firmware, the boot loader, the kernel, and the initial random access memory (RAM) file system. It finishes with systemd, the default target, and booting into rescue mode.
- `systemd-processes`: the series on processes and signals:
  - `systemd-processes-ps-signals`: `ps`, `top`, process states, and the signals that stop, pause, and end a process.
  - `systemd-processes-priority`: `nice` and `renice` on a process that wants all the processor time it can get.
  - `systemd-processes-jobs`: shell jobs, `&`, `bg`, `fg`, and `nohup`, and what happens to them when the shell exits.
  - `systemd-processes-proc-sysctl`: `/proc/<pid>` and live kernel parameters with `sysctl`.
- `systemd-units`: the series on services with systemd:
  - `systemd-units-services`: starting, stopping, enabling, and checking services.
  - `systemd-units-unit-files`: writing a service unit with `Wants=`, `After=`, and `Restart=`, and overriding one.
  - `systemd-units-targets`: `get-default`, `set-default`, and `isolate`.
  - `systemd-units-timers`: `cron`, `at`, and systemd timers side by side.
  - `systemd-units-resources`: control groups and resource limits for a service.
- `systemd-troubleshooting`: tickets with hidden faults: a service that won't start, one that dies at night, a timer that never fires.

## Reference

- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html): a child is a duplicate of its caller, has its own unique PID and the caller's PID as PPID; the two return values; fork is implemented with copy-on-write pages.
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): the program is replaced, no new process, the PID stays; no return on success.
- [wait(2)](https://man7.org/linux/man-pages/man2/wait.2.html): zombies, orphans adopted by init or the nearest subreaper, init waits for them.
- [PR_SET_CHILD_SUBREAPER(2const)](https://man7.org/linux/man-pages/man2/PR_SET_CHILD_SUBREAPER.2const.html): what a subreaper is; systemd uses subreapers.
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): SIGCHLD, "child stopped, terminated, or continued".
- [kill(2)](https://man7.org/linux/man-pages/man2/kill.2.html): only signals with a handler installed can be sent to PID 1.
- [pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html): PID 1 of a namespace is its init and adopts orphans; SIGKILL to all when it exits; `getppid()` returns 0 when the parent is in another namespace.
- [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html): `-e`, `-f`, the `PID` and `PPID` columns, state `Z` and `<defunct>`.
- [POSIX Base Definitions, chapter 3](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html): definitions of process, process ID, parent process ID and child process.
- [POSIX fork() rationale](https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html): fork is "soon followed" by exec to run a new program.
- [GNU Bash manual, Command Search and Execution](https://www.gnu.org/software/bash/manual/html_node/Command-Search-and-Execution.html): bash runs a program in a separate execution environment and waits for its exit status.
- [Linux kernel parameters](https://www.kernel.org/doc/html/latest/admin-guide/kernel-parameters.html): `init=` runs a given binary instead of `/sbin/init`.
- [Linux cgroup v2](https://docs.kernel.org/admin-guide/cgroup-v2.html): what a control group is; a forked child is born into its parent's cgroup.
- [systemd(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd.html): system and service manager, PID 1, installed as `/sbin/init`, the eleven unit types, cgroups per unit, jobs and transactions, kernel command line short names `1`, `3`, `5`.
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): `Wants=`, `Requires=`, `After=`, `Before=`, their independence, `.wants/` directories, `WantedBy=`, aliases, unit search paths.
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): default dependencies (After= basic.target), stopping with SIGTERM then SIGKILL.
- [systemd.target(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html): targets only group units and mark synchronisation points.
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `default.target`, `multi-user.target`, `graphical.target`, `rescue.target`, `poweroff.target`, `reboot.target`.
- [bootup(7)](https://www.freedesktop.org/software/systemd/man/latest/bootup.html): the boot chart from `sysinit.target` to `graphical.target`; boot is highly parallel.
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `get-default`, `set-default`, `isolate` ("dangerous"), `list-dependencies`, `enable` and `--now`.
- [runlevel(8)](https://man7.org/linux/man-pages/man8/runlevel.8.html): the runlevel-to-target table, runlevels obsolete, `unknown` output.
- [systemd-journald.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html), [systemd-logind.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-logind.service.html), [dbus-daemon(1)](https://dbus.freedesktop.org/doc/dbus-daemon.1.html): what PID 1's first children in a lab container do.
- [Debian sysvinit init(8)](https://manpages.debian.org/trixie/sysvinit-core/init.8.en.html): SysV init reads `/etc/inittab` and the default runlevel; what a runlevel is.
- [Debian Policy §9.3](https://www.debian.org/doc/debian-policy/ch-opersys.html): `/etc/init.d` scripts, `/etc/rcN.d` links, systemd as Debian's default and service units required.
- [Debian wiki: systemd](https://wiki.debian.org/systemd): systemd default since Debian 8.
- [LPI exam 101 objectives](https://www.lpi.org/our-certifications/exam-101-objectives/), [Red Hat EX200](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam), [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the certification topics this module maps to.
- Measured on the lab image (Debian 13, systemd 257.13): PID 1 is `/sbin/init` with `systemd-journald`, `dbus-daemon` and `systemd-logind` as children; `systemctl get-default` prints `graphical.target`; `runlevel` prints `unknown`; an orphan gets PPID 1; a `docker exec` shell has PPID 0.
