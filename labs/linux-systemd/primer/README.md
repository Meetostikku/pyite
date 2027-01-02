# Processes and the init system

## Introduction

**What it is, and the problem it solves.** A Linux machine runs dozens or hundreds of programs at the same time, from a brief file listing to a web server that stays up for months. Something has to start those programs in the right order, keep track of them while they run, and clean up after them when they stop.

Linux solves this with one family tree. Every running program is a **process**, and every process is created by an existing parent process. At the very top sits process 1, the **init system**. The kernel starts process 1 first, and process 1 starts, watches, and stops everything else. On the lab containers, and on most Linux distributions today, process 1 is **systemd**.

**Where it came from.** Research Unix, the original line, had the simplest init of all: it ran one start-up script, and that script decided what else ran. It was easy to read and edit, but adding a piece of software could mean editing the one file the machine needs in order to boot, and a slip there could leave it unbootable. AT&T's Unix System III introduced the runlevel style, a numbered state for the whole system with its own list of what runs in it. System V kept it, and the name "SysV init" stuck ([Wikipedia, "init"](https://en.wikipedia.org/wiki/Init)). "What an init system is for" shows how it works and why it came to feel slow.

systemd came much later, as a replacement for it. Lennart Poettering announced it in April 2010, in a blog post called "Rethinking PID 1". Poettering, at Red Hat, wrote most of the first code. He describes the design as the result of close cooperation with Kay Sievers, then at Novell, with help from people at several other companies ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)). Fedora planned it as the default for its release 15, replacing Upstart, the init system it used until then ([Fedora Project, "Features/systemd"](https://fedoraproject.org/wiki/Features/systemd)).

Changing process 1 touches every service on a machine, so distributions argued about it at length. In Debian, the Technical Committee's vote ended without an outright winner, and its chairman, Bdale Garbee, settled it with his casting vote on 11 February 2014 ([LWN, 2014](https://lwn.net/Articles/585363/)). systemd has been Debian's default init system since Debian 8 ([Debian wiki: systemd](https://wiki.debian.org/systemd)).

**Where it's used today.** systemd is the process 1 of the servers you will meet in this module. Debian Policy requires packages that provide services to ship systemd units ([Debian Policy §9.3](https://www.debian.org/doc/debian-policy/ch-opersys.html)), and the lab containers run Debian 13 with systemd 257 as process 1. Red Hat's administrator exam, EX200, asks you to boot systems into different targets and to schedule tasks with systemd timer units as well as `at` and `cron` ([Red Hat EX200](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam)).

**Where this lesson fits.** This reading opens the module on processes, services and systemd. It explains how a process is born and dies, what process 1 does, and systemd's units, dependencies and targets. `systemd-reading-boot` then covers everything before process 1, the `systemd-processes-*` labs let you watch processes and signals live, starting with `systemd-processes-ps-signals`, and the `systemd-units-*` labs, starting with `systemd-units-services`, put systemd to work. "Where you'll see this" at the end lists every lesson.

## Before you start

This reading builds on `shell-first-steps-users-processes` (processes and signals) and `users-primer` (every process runs as a user). Nothing here needs a running lab. The labs in this module come back to each idea so you can watch it live.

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

**Why two steps instead of one?** The obvious design is a single request: "start this program for me". Most systems did it that way. Dennis Ritchie, one of the creators of Unix, gives a practical reason for the split. The machinery to swap a process out to disk already existed, so "copy the current process" was a small addition, while a combined fork-and-exec would have been considerably more complicated ([Ritchie, 1984](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf)).

<details class="deeper"><summary>Going deeper: fork on the first Unix machine</summary>

Unix on its first machine, the PDP-7, had just two processes, one for each terminal, and no fork at all. Adding "copy the current process" took precisely 27 lines of assembly code. Ritchie also notes that the split wasn't a Unix invention: the Berkeley time-sharing system had it, and his colleague Ken Thompson knew that system well ([Ritchie, 1984](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf)).

</details>

**What the split buys us.** Between the copy and the exec there is a short moment when the child is still running the shell's own code. That is where the shell can rearrange things for the new program, such as pointing its output at a file, without the new program knowing anything about it. Ritchie lists what came almost for free once fork existed: background commands with an ampersand, and a shell that can run another shell as an ordinary command.

**What it costs.** Copying a whole process only to throw the copy away is wasteful, and early systems really did copy it. The Berkeley Unix developers added a shortcut call, vfork, for exactly that reason; Linux solves it with the page sharing described above ([vfork(2)](https://man7.org/linux/man-pages/man2/vfork.2.html)).

Not everyone is still convinced. A 2019 paper by Andrew Baumann and three colleagues calls fork "a clever hack for machines and programs of the 1970s that has long outlived its usefulness", because it isn't safe in programs with several threads and doesn't scale well ([Baumann et al., 2019](https://www.bu.edu/rhcollab/files/2019/04/fork-in-the-road.pdf)).

<details class="deeper"><summary>Going deeper: the day changing directory stopped working</summary>

Ritchie tells a story that makes the parent-and-child rule stick. Soon after fork went in, the command that changes the current directory stopped working. People read a lot of code before they saw why. Until then, that command had run inside the only process the terminal had. Now it ran in a child: the child changed its own directory, exited, and left the parent shell exactly where it was ([Ritchie, 1984](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf)).

The fix was to build the command into the shell itself, and that's still how it works. The same rule explains a common surprise today: a script that changes directory or sets a variable doesn't change the shell you started it from. The script was a child, and a child can't reach back into its parent.

</details>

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
text: A bash runs sleep 4 and waits for it. The PIDs and the exit status are from a real run; the calls are named as their manual pages name them.
simplifies: "The calls themselves were not traced (the lab image has no strace); ps showed the two processes and their parent link, and $? the status."
scene:
  type: ladder
  from: "throwaway run of systemd-processes-ps-signals: ps and $? on srv1, Dec 19"
  parties: [{bash: bash (PID 266)}, {kernel: kernel}, {child: child (PID 268)}]
simulate:
  - caption: bash calls fork(). The kernel makes a copy of bash with a new PID, 268, whose parent is 266.
    send: [{from: bash, to: kernel, label: "make a copy: fork()"}]
    mark: {child: {text: "copy, parent 266", tone: info}}
  - caption: fork() returns twice. bash gets 268, the child's PID; the child gets 0, so it knows it is the copy.
    send: [{from: kernel, to: bash, label: "returns 268, the child"}, {from: kernel, to: child, label: "returns 0: you are the copy", at: 0.3}]
  - caption: The child calls execve() with the sleep program. Its code is replaced; its PID and parent stay. ps shows 268 with PPID 266, running sleep 4.
    send: [{from: child, to: kernel, label: "run sleep 4: execve()"}]
    mark: {child: {text: "sleep 4, asleep (S)", tone: ok}}
  - caption: Four seconds later sleep exits with status 0. The kernel keeps its small exit record and tells its parent with the child-ended signal, SIGCHLD.
    send: [{from: child, to: kernel, label: "done, status 0: exit(0)"}, {from: kernel, to: bash, label: "child ended (SIGCHLD)", at: 0.6}]
    mark: {child: {text: "ended, not freed", tone: warn}}
  - caption: "bash collects it with wait(): the kernel hands over status 0 and frees the record. bash puts it in $?, which printed exit status 0. A parent that never collects leaves a zombie: a process that ended but is still listed."
    send: [{from: bash, to: kernel, label: "collect it: wait()"}, {from: kernel, to: bash, label: "status 0", at: 0.6}]
    mark: {child: null, bash: {text: "$? = 0", tone: ok}}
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

**Why keep a dead process around?** The wait(2) manual page says the kernel keeps a minimal set of information about the zombie (PID, termination status, resource usage) so that the parent can later perform a wait and obtain it. The lesson's own reasoning for why that matters: the parent may be busy when its child ends, and the exit status is the only proof of whether the work succeeded.

The cost is that each uncollected record takes a slot in the process table, and if the table fills up, nobody can start a new process ([wait(2)](https://man7.org/linux/man-pages/man2/wait.2.html)).

Seeing one zombie for a fraction of a second is normal: that is the brief gap between the child exiting and the parent collecting its status. Hundreds of zombies that never disappear point to a bug in the parent, which is failing to wait for its children.

**Orphans.** What if the parent exits before its child finishes? The child still needs someone to collect its exit status later, so the kernel re-parents it. Usually, the orphan is adopted by process 1 (init), which automatically waits for its adopted children so they never pile up as zombies.

There is one exception on Linux. A nearer living ancestor can mark itself as a **subreaper** (through the `PR_SET_CHILD_SUBREAPER` control), meaning it adopts orphaned descendants in its own subtree instead of letting them go all the way to PID 1. systemd itself uses subreapers for this reason. POSIX leaves the exact adopter implementation-defined; on Linux it is the nearest subreaper, or PID 1 if there is none.

**Why subreapers were added.** Many traditional background services detach themselves on purpose: they fork twice and let the middle process exit, so the service ends up as an orphan under PID 1. That's handy for the service and terrible for whoever is supposed to watch it, because the news of its death now goes to PID 1 instead. Lennart Poettering's 2012 kernel change describes that loss, and lets a service manager mark itself as "a sort of 'sub-init'" that stays the parent of everything its services start ([Linux commit ebec18a6](https://github.com/torvalds/linux/commit/ebec18a6d3aa1e7d84aab16225e87fd25170ec2b)).

<details class="deeper"><summary>Going deeper: who asked for subreapers</summary>

The users Poettering had in mind in 2012 were the copy of systemd that runs for each logged-in user, and the Desktop Bus (D-Bus), which starts services on demand ([Linux commit ebec18a6](https://github.com/torvalds/linux/commit/ebec18a6d3aa1e7d84aab16225e87fd25170ec2b)).

</details>

A family analogy fits here, with one limit: when parents die, a guardian takes in the children. Unlike a real guardian, init does not raise them. It only waits for them to finish and signs the paperwork.

```show
title: An orphan is adopted by process 1
text: A script starts a long job in the background and then exits before the job does.
simplifies: "The real script was bash -c, whose last command was ps, so ps listed PID 283 as ps; there is no subreaper between the job and PID 1 on the lab containers."
scene:
  type: tree
  from: "throwaway run of systemd-processes-ps-signals: ps -o pid,ppid --forest on srv1, Dec 19"
  nodes:
    - {id: init, label: "1 systemd"}
    - {id: job1, parent: init, label: "284 sleep 30, parent 1", hidden: true}
    - {id: sh, label: "277 bash (your shell)"}
    - {id: script, parent: sh, label: "283 the script", hidden: true}
    - {id: job, parent: script, label: "284 sleep 30, parent 283", hidden: true}
simulate:
  - caption: The script forked the job and left it running in the background. ps --forest draws it under its parent, the script, PID 283.
    add: [script, job]
    mark: {job: {text: "sleeping (S)", tone: info}}
  - caption: The script exits, and its own parent, your shell, collects its status. The job is now an orphan with no living parent.
    del: [script, job]
    add: [job1]
    mark: {job1: {text: "orphan: parent gone", tone: warn}}
  - caption: The kernel gave the job to PID 1. Half a second later ps shows 284 with parent (PPID) 1, still sleeping (state S), running exactly as before.
    mark: {job1: {text: "adopted", tone: ok}, init: {text: new parent, tone: info}}
  - caption: When the job exits, the kernel tells its new parent with the child-ended signal (SIGCHLD). systemd collects it, so no zombie is left behind.
    mark: {init: {text: "collects it (reaps)", tone: ok}}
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

Killing everything sounds harsh, but the manual page says why in one line: the init process is essential for the correct operation of the namespace. (Our own guess at one part of that: with it gone, nobody is left to adopt orphans.) The practical consequence is worth remembering: a container lives exactly as long as its PID 1. If the program you made PID 1 crashes, everything else in the container goes with it.

That is why `ps -ef` in a lab container shows `/sbin/init` (systemd) as PID 1, even though the virtual machine (VM) hosting the container has its own separate PID 1. Inside a lab container, PID 1's first children are:

- `systemd-journald`, which collects and stores log data;
- `dbus-daemon`, the D-Bus message bus that programs use to talk to one another;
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

**SysV init, the older way.** Before Debian 8 made systemd the default, Debian booted with `sysvinit`, modeled on Unix System V (SysV). Debian still packages it. SysV init reads `/etc/inittab` to find the default **runlevel**: a numbered system state that allows only a chosen set of processes, such as "single user" or "reboot".

For each runlevel, a directory of symbolic links (`/etc/rcN.d` in Debian's `sysv-rc`) decides which shell scripts in `/etc/init.d` run at boot and in what order. Each script accepts actions like `start` and `stop` and runs whatever commands its author wrote for that service.

**Why one script per service.** With one script per service and one folder of links per state, a package can add its own service without touching anybody else's file. A systemd unit is likewise one file per thing. (The point about packages not touching each other's files is this lesson's own reasoning.)

**Why anyone replaced it.** Picture a boot as a queue at one counter. Avahi, the service that finds printers and other devices on the local network, needs the message bus D-Bus, so D-Bus starts first, and Avahi only starts once D-Bus says it is ready. All of them need the logging service, syslog, so they all wait until syslog is up. Each script finishes before the next one begins, while the processor and the disk sit mostly idle.

Lennart Poettering described exactly this in "Rethinking PID 1", the April 2010 blog post that announced systemd. He also counted the cost of scripts: on his machine, the scripts in `/etc/init.d` called `grep` at least 77 times and `awk` 92 times during one boot, each one a new process.

His observation was that most waiting is unnecessary. A service waiting for syslog doesn't need syslog *running*: it needs a **socket** (a communication endpoint) it can write its messages to. So the decision was to **create every service's listening socket first, start all the services at once, and let the kernel hold the messages in the socket's buffer until the receiver is ready** (socket activation, the way Apple's launchd already worked).

The same trick works for D-Bus names. Ordering didn't vanish (the next section's `After=` still exists), but most of the boot no longer queues at one counter, and the boot became parallel.

```show
title: "One counter, or all at once"
text: "Step through the same three services booted the SysV way, then the way systemd's announcement proposed."
simplifies: "Three services from Poettering's own example; real boots start dozens, and the steps show order only, not measured seconds."
stage:
  nodes:
    init: {at: [40, 130], kind: server, label: init (process 1)}
    syslog: {at: [300, 30], kind: server, label: syslog}
    dbus: {at: [300, 230], kind: server, label: D-Bus}
    avahi: {at: [560, 230], kind: server, label: Avahi}
  links: [init-syslog, init-dbus, init-avahi, {dbus-syslog: needs}, {avahi-dbus: needs}]
simulate:
  - caption: "SysV: syslog starts first, because everything logs to it. D-Bus and Avahi wait their turn (Poettering, Rethinking PID 1, 2010)."
    send: [{from: init, to: syslog, label: start}]
    ports: {syslog:init: {text: starting, tone: info}, dbus:init: {text: waiting, tone: muted}, avahi:init: {text: waiting, tone: muted}}
  - caption: "Only when syslog is up does D-Bus start, and Avahi, which needs D-Bus, still waits."
    send: [{from: init, to: dbus, label: start}]
    ports: {syslog:init: {text: ready, tone: ok}, dbus:init: {text: starting, tone: info}}
  - caption: "Avahi starts last. Three steps for three services, one after another, while the processor and the disk sit mostly idle."
    send: [{from: init, to: avahi, label: start}]
    ports: {dbus:init: {text: ready, tone: ok}, avahi:init: {text: starting, tone: warn}}
  - caption: "systemd's idea: create all three sockets first. Now every service starts in the first step; early messages wait in the kernel's socket buffers."
    send:
      - {from: init, to: syslog, label: start, color: "#2b8a3e"}
      - {from: init, to: dbus, label: start, color: "#2b8a3e"}
      - {from: init, to: avahi, label: start, color: "#2b8a3e"}
    ports: {syslog:init: {text: starting, tone: ok}, dbus:init: {text: starting, tone: ok}, avahi:init: {text: starting, tone: ok}, syslog:dbus: {text: socket ready, tone: ok}}
  - caption: "In the end the same three services are up after one step instead of three. That is why systemd's boot is parallel, as bootup(7) says."
    ports: {syslog:init: {text: ready, tone: ok}, dbus:init: {text: ready, tone: ok}, avahi:init: {text: ready, tone: ok}}
```

**systemd, the current way.** systemd calls itself a "system and service manager". Instead of imperative shell scripts, it reads declarative **unit files**: short text files that state what to run and what it depends on. Anything that does not need to wait starts in parallel.

systemd also places each service's processes inside a Linux **control group (cgroup)**, a kernel grouping of processes. Every child process inherits its parent's cgroup, so a service cannot escape tracking by forking. That lets systemd find and stop every process belonging to a service. Without a custom stop command, it sends the polite termination signal (**SIGTERM**) first, and follows up with SIGKILL after a timeout.

**Why tracking needed the kernel's help.** Watching "the process I started" isn't enough, because of the double fork you met above. Poettering's example is a web server whose helper script forks twice: stop the web server, and the helper keeps running, with nothing left to show where it came from. Following every fork on the system had been tried and criticized as ugly and hard to scale.

Control groups already existed, added to the kernel to limit the resources of whole groups of processes, and they had just the right property: a child is born into its parent's group, and an unprivileged process can't leave it ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)). Think of a wristband at a festival: it doesn't matter who you wander off with, the band still says which group you came in with.

Debian Policy requires packages that provide services to ship systemd units. The lab containers run Debian 13 with systemd 257 as PID 1. Because containers share the VM's Ubuntu kernel and have no boot loader of their own, `systemd-reading-boot` covers what happens before process 1 on a real machine.

## Units and dependencies

**The plain idea.** systemd manages **units**. A unit is one resource systemd can start, stop, or monitor, described by a unit file whose name ends in its type.

The type you will work with most is the **service** (such as `cron.service`, a program to run). In total, systemd has eleven unit types: `service`, `socket`, `target`, `device`, `mount`, `automount`, `timer`, `swap`, `path`, `slice`, and `scope`. For example, a `.timer` starts a service on a schedule, a `.mount` mounts a file system, and a `.target` groups other units.

Unit files live in two main directories. Installed packages place their unit files in `/usr/lib/systemd/system`. Your own units and local overrides go in `/etc/systemd/system`. systemd searches `/etc/systemd/system` first, so a file there with the same name wins. You will write and override unit files in `systemd-units-unit-files`.

**Two questions per dependency.** A unit file answers two separate questions about every other unit it references, and systemd keeps them completely independent:

1. **Should that unit run too?** These are **requirement dependencies**. `Wants=other.service` asks systemd to start the other unit as well; if the other unit fails, this unit still starts. `Requires=` is stricter. If the required unit is explicitly stopped, this unit is stopped too. If the required unit fails to start and this unit is ordered after it, this unit does not start.
2. **Which one starts first?** These are **ordering dependencies**. `After=other.service` means: if both units are starting, wait until the other unit finishes starting first. `Before=` states the same rule from the other side.

The `systemd.unit(5)` manual stresses that requirement and ordering are independent. If two units have a requirement dependency but no ordering rule, systemd starts them at the same time. Likewise, `After=` alone never starts the other unit; it only delays startup if something else is already starting that unit.

**Why keep the two apart?** This is the lesson's own reasoning, not a quote from the manual: each is useful alone. Two services may need each other to be present, yet start perfectly well at the same moment; forcing an order on them would bring back the queue at the counter. And a service may want to start after another one only on machines where both happen to run.

The price is a classic mistake: writing one line and expecting both effects. If a service starts too early now and then, look first for a requirement with no ordering beside it.

**Why say what you need, not when to start?** Upstart, the one SysV replacement that Poettering says had really taken off by 2010, worked with events: "when D-Bus has started, start NetworkManager". Poettering argued that this turns the logic upside down. That D-Bus started is no sign that anyone wants NetworkManager, while asking for NetworkManager is a clear sign that D-Bus is needed.

In Upstart's event rules, he adds, the dependency itself was never written down, so an administrator could not find out later why one thing was started when another started; stating the need keeps that information ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)).

**Which requirement should you pick?** The manual recommends the weaker "wants" form in many cases, because the system then copes better when one service fails ([systemd.unit(5)](https://man7.org/linux/man-pages/man5/systemd.unit.5.html)). A web server that can run without its statistics collector shouldn't go down with it. Keep the strict form for a partner the service can't do anything useful without.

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
text: "Step through the targets a boot starts on srv1 in systemd-units-targets, and how an enabled service is pulled in. Each line is wanted by the line it hangs under."
simplifies: "Only a few of the units list-dependencies printed for multi-user.target are drawn; basic.target pulls in many more. That graphical.target wants multi-user.target is from bootup(7)."
scene:
  type: tree
  from: "systemd-units-targets, get-default and list-dependencies on srv1 (that lab's run)"
  nodes:
    - {id: def, label: "default.target (a link)"}
    - {id: gr, parent: def, label: graphical.target}
    - {id: mu, parent: gr, label: multi-user.target}
    - {id: cron, parent: mu, label: cron.service}
    - {id: nginx, parent: mu, label: nginx.service}
    - {id: sp, parent: mu, label: statuspage.service}
    - {id: basic, parent: mu, label: basic.target}
    - {id: tmp, parent: basic, label: tmp.mount}
    - {id: paths, parent: basic, label: paths.target}
simulate:
  - caption: "At boot, systemd starts default.target. That is only a link to a real target: on srv1, get-default printed graphical.target, Debian's choice."
    mark: {def: {text: "→ graphical.target", tone: info}}
  - caption: "graphical.target pulls in multi-user.target, the plain server state. srv1 has no desktop, so graphical.target adds nothing else."
    mark: {def: null, gr: {text: starting, tone: info}, mu: {text: wanted, tone: info}}
  - caption: "multi-user.target wants every service that has a link in its multi-user.target.wants folder. systemctl enable made those links for nginx and statuspage in earlier labs, so both get a start job."
    mark: {nginx: {text: "enabled: has a link", tone: ok}, sp: {text: "enabled: has a link", tone: ok}}
  - caption: "Wanting says nothing about order. An ordinary service waits until basic.target is reached, the point where the basic system is ready: tmp.mount, paths.target and the rest."
    mark: {basic: {text: ready first, tone: info}, nginx: {text: waits for basic, tone: warn}, sp: {text: waits for basic, tone: warn}}
  - caption: "Once everything it wants is up, multi-user.target is reached, then graphical.target. Both stay active together. Enabled only meant that a target wants the service; that is why it starts at every boot."
    mark: {basic: {text: reached, tone: ok}, nginx: {text: active, tone: ok}, sp: {text: active, tone: ok}, mu: {text: reached, tone: ok}, gr: {text: reached, tone: ok}}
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

## Summary

- A process starts a new program in two steps: it makes a copy of itself (fork), and the copy replaces itself with the new program (exec).
- When a child ends, the kernel keeps a small record until the parent collects its exit status. Until then the child is a zombie.
- A child whose parent exits first is adopted by the nearest subreaper, or by process 1 if there is none.
- Process 1 must never disappear, so the kernel only passes it signals it has asked for. A container lives exactly as long as its own process 1.
- An init system brings the machine up, watches services, adopts orphans and changes the system's state on request.
- systemd creates the listening sockets first and starts services at once, and it uses control groups to find every process of a service.
- "Should that unit run too?" and "which one starts first?" are separate questions, with separate settings.
- A target groups units under one name. Enabling a service links it into a target, and the default target decides where the boot goes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Process | A running instance of a program | Concepts for this lesson |
| Fork | The request that makes a copy of the calling process | A process and its parent |
| Exec | The request that replaces a process's program with a new one | A process and its parent |
| Zombie | A finished child whose parent hasn't collected its exit status | Orphans, zombies and process 1 |
| Orphan | A child whose parent has exited | Orphans, zombies and process 1 |
| Subreaper | A process that adopts the orphans among its own descendants | Orphans, zombies and process 1 |
| Init system | The first program the kernel runs, as process 1 | What an init system is for |
| Socket activation | Creating a service's listening socket before the service is ready | What an init system is for |
| Control group (cgroup) | A kernel grouping of processes, which children inherit | What an init system is for |
| Requirement dependency | A rule about which other units should run too | Units and dependencies |
| Ordering dependency | A rule about which unit starts first | Units and dependencies |
| Target | A unit that groups other units and marks a system state | Targets against runlevels |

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
- [systemd.target(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html): targets only group units and mark synchronization points.
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `default.target`, `multi-user.target`, `graphical.target`, `rescue.target`, `poweroff.target`, `reboot.target`.
- [bootup(7)](https://www.freedesktop.org/software/systemd/man/latest/bootup.html): the boot chart from `sysinit.target` to `graphical.target`; boot is highly parallel.
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `get-default`, `set-default`, `isolate` ("dangerous"), `list-dependencies`, `enable` and `--now`.
- [runlevel(8)](https://man7.org/linux/man-pages/man8/runlevel.8.html): the runlevel-to-target table, runlevels obsolete, `unknown` output.
- [systemd-journald.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html), [systemd-logind.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-logind.service.html), [dbus-daemon(1)](https://dbus.freedesktop.org/doc/dbus-daemon.1.html): what PID 1's first children in a lab container do.
- Lennart Poettering, ["Rethinking PID 1"](https://0pointer.de/blog/projects/systemd.html), blog post, 30 April 2010: SysV init's serial start (Avahi waits for D-Bus, everything waits for syslog), the `grep` (77) and `awk` (92) calls in `/etc/init.d`, socket and bus activation to start all daemons in parallel, launchd as a system that already worked this way (sections Hardware and Software Change Dynamically, Parallelizing Socket Services, Parallelizing Bus Services, Keeping the First User PID Small)
- [Debian sysvinit init(8)](https://manpages.debian.org/trixie/sysvinit-core/init.8.en.html): SysV init reads `/etc/inittab` and the default runlevel; what a runlevel is.
- [Debian Policy §9.3](https://www.debian.org/doc/debian-policy/ch-opersys.html): `/etc/init.d` scripts, `/etc/rcN.d` links, systemd as Debian's default and service units required.
- [Debian wiki: systemd](https://wiki.debian.org/systemd): systemd default since Debian 8 (Introduction).
- [Fedora Project, "Features/systemd"](https://fedoraproject.org/wiki/Features/systemd): the plan to make systemd the default for Fedora 15, replacing Upstart (Introduction)
- [LPI exam 101 objectives](https://www.lpi.org/our-certifications/exam-101-objectives/), [Red Hat EX200](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam), [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the certification topics this module maps to.
- Dennis M. Ritchie, ["The Evolution of the Unix Time-sharing System"](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf), 1984: fork and exec kept apart, the 27 lines of assembly code, the Berkeley time-sharing system, background commands and nested shells, the broken change-directory command (section Process control)
- [vfork(2)](https://man7.org/linux/man-pages/man2/vfork.2.html): early fork made a complete copy, BSD added vfork, Linux shares pages until they are written (Historic description)
- Andrew Baumann, Jonathan Appavoo, Orran Krieger and Timothy Roscoe, ["A fork() in the road"](https://www.bu.edu/rhcollab/files/2019/04/fork-in-the-road.pdf), HotOS 2019: the case against fork (abstract, section 1)
- Lennart Poettering, [Linux commit ebec18a6, "prctl: add PR_{SET,GET}_CHILD_SUBREAPER to allow simple process supervision"](https://github.com/torvalds/linux/commit/ebec18a6d3aa1e7d84aab16225e87fd25170ec2b), March 2012: why subreapers exist and who uses them
- [Wikipedia, "init"](https://en.wikipedia.org/wiki/Init): the single start-up script of Research Unix, System III introducing the runlevel style
- [Version 7 Unix init(8)](https://man.cat-v.org/unix_7th/8/init) and [UNIX System III init(8)](https://minnie.tuhs.org/cgi-bin/utree.pl?file=SysIII%2Fusr%2Fsrc%2Fman%2Fman8%2Finit.8): the pages Wikipedia cites for Research Unix running one start-up script and System III introducing the state-based style (Introduction)
- [LWN.net, "The Debian technical committee vote concludes"](https://lwn.net/Articles/585363/), 11 February 2014: the casting vote and the resolution text (Introduction)
- Measured on the lab image (Debian 13, systemd 257.13): PID 1 is `/sbin/init` with `systemd-journald`, `dbus-daemon` and `systemd-logind` as children; `systemctl get-default` prints `graphical.target`; `runlevel` prints `unknown`; an orphan gets PPID 1; a `docker exec` shell has PPID 0.
- [socket(2)](https://man7.org/linux/man-pages/man2/socket.2.html): a socket is an endpoint for communication (What an init system is for)
