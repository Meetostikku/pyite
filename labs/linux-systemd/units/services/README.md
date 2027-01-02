# Start, stop and enable services

## Introduction

**What it is, and the problem it solves.** A **service** (a daemon) is a program that runs in the background with no terminal: a web server, a scheduler, a log collector. Someone has to start each one at boot, in the right order, as the right user. Someone has to notice when one dies, and stop them all at shutdown. On Debian that someone is **systemd**, the first process the kernel starts, with process identifier (PID) 1.

`systemctl` is the command you use to ask systemd to do those things: start and stop a service, say whether it starts at boot, and report how it is doing. Starting a program is the easy half of the job; Concepts explains why keeping track of it afterwards is the hard half.

**Where it came from.** Lennart Poettering, then at Red Hat, announced systemd in April 2010 ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)). The primer, `systemd-primer`, tells the longer story, from the single start-up script of early Unix to runlevels and then systemd. This lab picks up what that change meant for one service: short declarative files in place of a start-up script each, and one manager that starts, watches and stops them.

**Where this lab fits.** This is the first of five labs in the `systemd-units` series, after the `systemd-processes` labs on processes and signals. Here you start, enable and switch off services that are already installed. `systemd-units-unit-files` then writes a unit file of its own, `systemd-units-targets` groups services into system states, `systemd-units-timers` runs jobs on a schedule, and `systemd-units-resources` limits what a service may use.

## Before you start

- `systemd-primer`: process 1, what an init system is for, units and dependencies.
- `systemd-processes`: `ps`, signals and the process tree.

This lab is the first of five on services. In the text, "lab 3" is the lab on targets, "lab 4" the one on timers and "lab 5" the one on resource limits.

## Scenario

`srv1` is the office server. The office wants its intranet page on it. nginx, the web server, is already installed, but nobody has started it, so `ws1` gets nothing.

A file-sync agent from a product the office stopped using years ago still runs on `srv1` and listens on a port. In this lab you start nginx and read what systemd says about it, make it start at every boot, and switch the old agent off for good.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1` from the topology; you are `root`.

**What's real here.** Both nodes are lab containers, not separate computers, but each runs systemd as process 1, the way a real server does. Everything you do with `systemctl` here is the real thing. Two parts are stand-ins:

- `legacy-sync` was made for this lab. It is a two-line shell script that only listens on Transmission Control Protocol (TCP) port 8730; there is no real sync product behind it.
- The lab never reboots `srv1`. "Starts at boot" is shown by the link that enabling makes, which is what systemd reads at a real boot.

## Concepts for this lab

### Services and the manager that runs them

Before systemd, each service came with a shell script in `/etc/init.d` that knew how to start and stop it, and the scripts ran one after another at boot. systemd replaced the scripts with short declarative files. It starts at the same time whatever doesn't depend on something else. The primer tells this story in full.

Starting a program is the easy half of the job. The hard half is keeping track of it afterwards. A Unix program can fork, let the first copy exit, and carry on in a child that its old parent knows nothing about. Lennart Poettering, who announced systemd in 2010, gave a web server as the example: a misbehaving script that has forked twice isn't ended when you shut the server down, and nothing shows that the two ever belonged together ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)).

His answer was to have process 1 put each service in a control group, a kernel label that every child inherits and can't shake off without special rights. That is why one stop command in this lab reaches nginx's master and all its workers, and why the status can list every one of them.

### Units

systemd manages **units**. A unit is anything it can start, stop and watch. Each is described by a **unit file** whose name ends in its type:

| Type | What it stands for | Example on `srv1` |
|---|---|---|
| `.service` | a program to run and supervise | `nginx.service`, `cron.service` |
| `.target` | a named group of units, a point the boot can reach (lab 3) | `multi-user.target` |
| `.timer` | a time at which to start another unit (lab 4) | `apt-daily.timer` |
| `.socket`, `.mount`, `.slice` | a listening socket, a mounted file system, a group of processes for limits (lab 5) | `systemd-journald.socket`, `system.slice` |

Why one word, "unit", for things as different as a program and a mounted disk? Because they depend on each other. A database needs its disk mounted; a print service matters only once a printer is there.

In the 2010 design, units of different types can depend on each other (a device can start a service, and a mount depends on the device it lives on), so one manager can work out the order for the whole machine ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)). The cost is a new vocabulary, and one program that a great deal now relies on.

`systemctl` is how you talk to systemd. It doesn't start anything itself. It sends your request to process 1 over the system message bus and prints what process 1 answers. You may leave off `.service`: `systemctl start nginx` means `nginx.service`.

### Where unit files live

systemd reads unit files from several directories. When two hold the same name, the one earlier in this list wins (systemd.unit(5), "Unit File Load Path"):

| Directory | Written by |
|---|---|
| `/etc/systemd/system` | you, the administrator |
| `/usr/local/lib/systemd/system` | software installed by hand, outside the package manager (`legacy-sync` is here) |
| `/usr/lib/systemd/system` | Debian packages (`nginx.service` is here) |

Package upgrades overwrite `/usr/lib`, never `/etc`, so your own changes belong in `/etc`. Part 3 of this lab and the next two labs use this.

Two people write these files, and they never talk to each other: the package's maintainer and you. With one shared folder, each would overwrite the other's work. So each gets a territory. Poettering calls the first directory in the table the administrator's, and the packages' directory that of the package manager ([Poettering, 2011](https://0pointer.de/blog/projects/three-levels-of-off.html)). The price is that a service's settings may be spread over several places, so always ask systemd what it uses rather than trusting the one file you happened to open.

## Part 1 — Starting a service and reading its status

### The idea

"Is the web server up?" has more than one answer. The program might be running, crashed, starting, or never configured at all. So systemd keeps three separate states for every unit, each answering one question:

| State | Question it answers | Values you'll meet |
|---|---|---|
| **load** | did systemd find and read the unit file? | `loaded`, `not-found`, `masked` |
| **active** | is the unit up, in general terms? | `active`, `inactive`, `activating`, `failed` |
| **sub** | what exactly is it doing? (depends on the type) | for a service: `running`, `exited`, `dead`, `auto-restart` |

The last two look like the same thing said twice, but they serve different readers. A mounted disk is never "running" and a program is never "mounted", so the detailed state needs different words for each type. The active state is a generalization of it: a handful of words that fit every unit ([systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html)). A script or a monitoring system can ask "is it active?" about anything, and a person can read the detail.

Keeping load apart from active matters when something is broken. "The file is bad" and "the program is bad" send you to different places, and the first lines of the status already tell you which one you have.

### See it

First, from `ws1`, try the page. `curl` fetches a web address; `-s` hides its progress meter, `-S` still shows an error if there is one, and `-m 5` gives up after 5 seconds (curl(1)):

```bash on:ws1
curl -sS -m 5 http://192.168.1.10/
```

```text
curl: (7) Failed to connect to 192.168.1.10 port 80 after 0 ms: Could not connect to server
```

Error 7 is curl's "failed to connect": nothing listens on port 80, the web port. Ask systemd why, on `srv1`. `systemctl status` prints a unit's three states and its recent log:

```bash on:srv1
systemctl status nginx
```

```text
○ nginx.service - A high performance web server and a reverse proxy server
     Loaded: loaded (/usr/lib/systemd/system/nginx.service; disabled; preset: enabled)
     Active: inactive (dead)
       Docs: man:nginx(8)
```

Read the two key lines:

- **`Loaded:`** the unit file was found and read (`loaded`). It lives under `/usr/lib` because a package put it there. It is `disabled`: nothing starts it at boot (Part 2).
- **`Active:`** `inactive (dead)`: the active state is `inactive`, the sub-state in brackets is `dead`. It is not running.

The card shows what happens when you start it:

```show
title: "What systemctl start nginx does"
text: "Step through the request from systemctl to process 1, the two commands process 1 runs, and the first request from ws1."
simplifies: "The job queue and the D-Bus call are one message; nginx's twelve worker processes are left out. PIDs, states and the page are from this lab's run."
scene:
  type: ladder
  from: "systemd-units-services, systemctl status nginx and curl from ws1 (this lab's run)"
  parties: [{you: systemctl}, {pid1: "systemd, PID 1"}, {nginx: nginx}, {ws1: ws1}]
simulate:
  - caption: "Before: nginx.service is loaded but inactive (dead), and ws1's curl gets error 7: nothing listens on port 80."
    mark: {nginx: {text: inactive (dead), tone: muted}}
    send: [{from: ws1, to: nginx, label: "GET / (port 80)", drop: "(7) Could not connect"}]
  - caption: "systemctl sends process 1 a request to start nginx.service and waits for the answer. It starts nothing itself."
    send: [{from: you, to: pid1, label: "start nginx.service"}]
    mark: {nginx: {text: "starting (activating)", tone: info}}
  - caption: "First the check before the start (ExecStartPre=): process 194 tests the configuration (nginx -t -q) and exits with status 0."
    send: [{from: pid1, to: nginx, label: "config test: nginx -t -q (PID 194)"}, {from: nginx, to: pid1, label: "status=0/SUCCESS", at: 0.6}]
  - caption: "Then the start command (ExecStart=): process 195 starts nginx and exits 0, leaving its master process, PID 197. systemd now watches that one as the main process (Main PID)."
    send: [{from: pid1, to: nginx, label: "start: nginx (PID 195)"}, {from: nginx, to: pid1, label: "ok (status=0), main PID 197", at: 0.6}]
    mark: {nginx: {text: active (running), tone: ok}}
  - caption: "systemd logs Started nginx.service and systemctl returns. Now ws1's request gets the page."
    send: [{from: pid1, to: you, label: "done"}, {from: ws1, to: nginx, label: "GET /", at: 0.6}, {from: nginx, to: ws1, label: "<h1>srv1: the office intranet</h1>", at: 1.2}]
```

**Predict.** After `systemctl start nginx`, will `systemctl status` still say `disabled`?

**Task 1.** Start nginx on `srv1`, read its status, then fetch the page from `ws1`:

```bash on:srv1
systemctl start nginx
systemctl status nginx
```

```bash on:ws1
curl -sS -m 5 http://192.168.1.10/
```

### What happened

```text
● nginx.service - A high performance web server and a reverse proxy server
     Loaded: loaded (/usr/lib/systemd/system/nginx.service; disabled; preset: enabled)
     Active: active (running) since Tue 2026-12-15 16:33:40 UTC; 5ms ago
       Docs: man:nginx(8)
    Process: 194 ExecStartPre=/usr/sbin/nginx -t -q -g daemon on; master_process on; (code=exited, status=0/SUCCESS)
    Process: 195 ExecStart=/usr/sbin/nginx -g daemon on; master_process on; (code=exited, status=0/SUCCESS)
   Main PID: 197 (nginx)
      Tasks: 13 (limit: 4295)
     Memory: 9.6M (peak: 9.9M)
     CGroup: /system.slice/nginx.service
             ├─197 "nginx: master process /usr/sbin/nginx -g daemon on; master_process on;"
             ├─198 "nginx: worker process"
             ...
Dec 15 16:33:40 srv1 systemd[1]: Started nginx.service - A high performance web server and a reverse proxy server.
```

`ws1` now gets `<h1>srv1: the office intranet</h1>`. Read the status top to bottom:

| Line | What it says here |
|---|---|
| `●` and the first line | the unit's name and its `Description=`; a green dot means active, `○` inactive, `×` failed |
| `Loaded:` | the file systemd read, whether it starts at boot (`disabled`), and what the distribution's preset would choose |
| `Active:` | the active state, the sub-state in brackets, and since when |
| `Process:` | commands that ran and ended: the configuration test, then the start command, both with status 0 (success) |
| `Main PID:` | the process systemd watches; when it dies, the service has stopped |
| `Tasks:`, `Memory:` | counted by the kernel for the unit's control group (lab 5); the 13 tasks are the master process and its workers |
| `CGroup:` | every process of the service, the master and its workers |
| the last lines | the newest journal lines for this unit |

It is still `disabled`: starting is about now, enabling is about the next boot. `systemctl is-active nginx` prints only the active state (`active`), which is handy in scripts.

```quiz
question: "systemctl status shows Loaded: loaded and Active: failed. What do you know?"
choices:
  - text: "systemd read the unit file fine, but the program started and then went wrong"
    correct: true
    why: "Load state and active state are separate: the file is good, the last run ended badly."
  - text: "The unit file has a syntax error"
    why: "Then systemd would not have loaded it the way it should; the load state is the one about the file."
  - text: "The service is disabled"
    why: "Enabled or disabled is shown inside the Loaded: line, and says nothing about whether it runs now."
```

## Part 2 — Enabled is not running

### The idea

A server reboots: for a kernel update, after a power cut. Every service you started by hand is gone afterwards, unless systemd knows to start it at boot. That knowledge is **enabling**, and it is separate from starting.

### How enable works

nginx's unit file ends with an `[Install]` section:

```text
[Install]
WantedBy=multi-user.target
```

`multi-user.target` is the state a server boots into (lab 3). Here is what each command does with that line (systemctl(1), `enable`):

1. `systemctl enable` reads `WantedBy=` and makes a symbolic link to the unit file in that target's `.wants` directory.
2. At boot, systemd starts every unit linked in the `.wants` directory of the target it is heading for.
3. `disable` removes the link.

Neither `enable` nor `disable` touches the running process. Think of two separate switches: one for "running now", one for "started at boot".

Why not one switch? Because you often want just one of them. You may want to try a new service today without committing to it for every boot, or prepare a server so that everything starts at the next restart and nothing starts in the middle of the working day. The manual page is explicit that enabling doesn't also start the unit, and offers the combined form for when you want both ([systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html)).

The cost is a classic outage. Someone starts a service by hand, it works, and nobody enables it. Months later the server reboots and the service is missing. The clue is in the status you read in Part 1: running, yet not enabled, on the same screen.

```show
title: "Two independent switches: running now, and started at boot"
text: "Step through Tasks 1 and 2: start moves one switch, enable the other. The second table is the target's .wants folder."
simplifies: "Three of the four links ls -l printed, with their paths shortened; presets and Debian's SysV script lines are left out."
scene:
  type: table
  from: "systemd-units-services, systemctl status, enable, is-enabled and ls -l on srv1 (this lab's run)"
tables:
  "nginx.service":
    columns: [switch, state]
    rows:
      - [running now (Active), inactive (dead)]
      - [started at boot (Loaded), disabled]
  "multi-user.target.wants":
    columns: [link, points to]
    rows:
      - [cron.service, /usr/lib/…/cron.service]
      - [legacy-sync.service, /usr/local/lib/…]
simulate:
  - caption: "Before: systemctl status nginx says Loaded: … disabled and Active: inactive (dead). Both switches are off."
    mark: {"nginx.service": {running now (Active): muted, started at boot (Loaded): muted}}
  - caption: "systemctl start nginx: the process runs, active (running). Nothing on disk changed, so the boot switch still says disabled, and a reboot would leave nginx stopped."
    tables: {"nginx.service": {set: [[running now (Active), active (running)]]}}
    mark: {"nginx.service": {running now (Active): ok, started at boot (Loaded): warn}}
  - caption: "systemctl enable nginx makes one link in multi-user.target.wants, in /etc, pointing at the packaged file in /usr/lib. is-enabled now says enabled. The running process doesn't notice."
    tables: {"nginx.service": {set: [[started at boot (Loaded), enabled]]}, "multi-user.target.wants": {set: [[nginx.service, /usr/lib/…/nginx.service]]}}
    mark: {"nginx.service": {running now (Active): null, started at boot (Loaded): ok}, "multi-user.target.wants": {nginx.service: ok}}
  - caption: "stop would move only the first switch, and disable only the second. The listing holds a surprise: legacy-sync has a link too, so it comes back after every reboot. Part 3 deals with it."
    mark: {"nginx.service": {started at boot (Loaded): null}, "multi-user.target.wants": {nginx.service: null, legacy-sync.service: warn}}
```

**Predict.** `ls -l /etc/systemd/system/multi-user.target.wants/` already lists links such as `atd.service` and `cron.service`. What will a new line for nginx point at?

**Task 2.** Enable nginx, list the links in the target's `.wants` directory (`ls -l` shows where each link points, after `->`), and ask systemd for the boot state:

```bash on:srv1
systemctl enable nginx
ls -l /etc/systemd/system/multi-user.target.wants/
systemctl is-enabled nginx
```

### What happened

```text
Synchronizing state of nginx.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable nginx
Created symlink '/etc/systemd/system/multi-user.target.wants/nginx.service' → '/usr/lib/systemd/system/nginx.service'.
```

```text
lrwxrwxrwx 1 root root 35 Dec 15 16:32 atd.service -> /usr/lib/systemd/system/atd.service
lrwxrwxrwx 1 root root 36 Dec 15 16:32 cron.service -> /usr/lib/systemd/system/cron.service
lrwxrwxrwx 1 root root 39 Dec 15 16:33 legacy-sync.service -> /usr/local/lib/systemd/system/legacy-sync.service
lrwxrwxrwx 1 root root 37 Dec 15 16:33 nginx.service -> /usr/lib/systemd/system/nginx.service
```

The last line of the first block is the whole of enabling: one link, in `/etc`, where your choices live. It points at the packaged unit file in `/usr/lib`. `systemctl is-enabled nginx` now says `enabled`.

Notice who decided what. The package's install section only suggests where the link should go. The link itself is yours, and you are free to add or remove such links by hand ([systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html)). Because the choice lives in a link and not inside the packaged file, an upgrade can replace that file without forgetting that you wanted nginx at boot.

The first two lines come from Debian. nginx also ships an old-style `/etc/init.d` script (a System V, or SysV, init script), so `systemctl` asks Debian's `systemd-sysv-install` to enable that script's start links too.

The listing holds a surprise: `legacy-sync` has a link too, so it will come back after every reboot. Part 3 deals with it.

`systemctl list-unit-files --type=service` shows every service's boot state. Besides `enabled` and `disabled` you will see `static` (no `[Install]` section: it only starts when another unit needs it) and `masked` (Part 3).

<details class="deeper"><summary>Going deeper: presets, or who decides the default</summary>

Should a freshly installed service start at boot? Distributions disagree, and so do different editions of the same one. If each package answered for itself, changing the policy would mean changing every package.

A preset file moves that decision to one place: a short list of rules saying which units to enable or disable by default. The manual page recommends that packages don't ship presets for their own units, and that the distribution keeps them centrally, where an administrator can add to them. With no preset files at all, the default is to enable ([systemd.preset(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.preset.html)).

That explains the last word on the status line you read in Part 1. The preset is what policy would choose; the word before it is what is true on this server now.

</details>

```quiz
question: "You run systemctl enable nginx on a server where nginx is stopped. What changes right now?"
choices:
  - text: "A symbolic link appears; nginx stays stopped until you start it or the server boots"
    correct: true
    why: "enable only edits links on disk; enable --now would also start it."
  - text: "nginx starts"
    why: "That would be enable --now, or a separate start."
  - text: "Nothing until systemctl daemon-reload"
    why: "enable writes the link at once and tells systemd itself."
```

## Part 3 — Stop, disable, mask

### The idea

Every service that runs is a program an attacker can try, and `legacy-sync` listens on a port for a product nobody uses. Switching it off has three strengths, and a careful administrator uses all three:

| Command | What it does | What it doesn't stop |
|---|---|---|
| `systemctl stop` | ends the processes now | a reboot, or another unit that wants it, starting it again |
| `systemctl disable` | removes the `[Install]` links | another unit, a timer or a person starting it |
| `systemctl mask` | links the unit name to `/dev/null` in `/etc/systemd/system`, so it can't be started at all | nothing: `unmask` is the only way back |

The three strengths answer three different questions. Stopping is about this moment: Poettering calls it a temporary and superficial operation, because the next request simply starts the service again. Disabling unhooks it from what would start it automatically. Masking blocks every start, even by hand ([Poettering, 2011](https://0pointer.de/blog/projects/three-levels-of-off.html)).

Why bother with the third? He describes what people did on older systems: they put an early exit at the top of the init script, or took away its execute permission. Both edits touch a file the package owns, so they got in the package manager's way. A mask leaves the packaged file alone. He also calls it a "hidden feature" that might confuse people, and that is its cost: a colleague who doesn't know about the mask sees a service that refuses to start, though its files look fine. The status names the reason.

Why does a link to `/dev/null` work? `/dev/null` is an empty file. `/etc` wins over `/usr/local/lib` (Concepts), so systemd finds the empty "unit file" first, and sees no unit to start (systemd.unit(5)).

```show
title: "Why mask beats disable"
text: "Step through Task 3: legacy-sync stopped and disabled in one command, masked, then refused."
simplifies: "Output from this lab's run; ss's line before the change is left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-units-services, systemctl on srv1 (this lab's run)"}
simulate:
  - caption: "disable --now removes the boot link and stops the process. But disable alone leaves the unit file in place, so a person, a timer or another unit could still start it."
    run:
      cmd: systemctl disable --now legacy-sync
      out: "Removed '/etc/systemd/system/multi-user.target.wants/legacy-sync.service'."
      hl: {"Removed": warn}
  - caption: "mask links the unit name in /etc/systemd/system to /dev/null, an empty file. /etc wins over /usr/local/lib, so systemd finds no unit to start."
    run:
      cmd: systemctl mask legacy-sync
      out: "Created symlink '/etc/systemd/system/legacy-sync.service' → '/dev/null'."
      hl: {"'/dev/null'": bad}
  - caption: "Every start is now refused, yours or any other unit's, with the reason."
    run:
      cmd: systemctl start legacy-sync
      out: "Failed to start legacy-sync.service: Unit legacy-sync.service is masked."
      hl: {"is masked": bad}
  - caption: "The load state itself is masked, and there is no description after the name: there is no file to read it from. Only unmask brings it back."
    run:
      cmd: systemctl status legacy-sync
      out: |
        ○ legacy-sync.service
             Loaded: masked (Reason: Unit legacy-sync.service is masked.)
             Active: inactive (dead)
      hl: {"Loaded: masked": bad, "inactive (dead)": muted}
```

**Predict.** After masking, what will `systemctl start legacy-sync` print?

**Task 3.** Stop and disable `legacy-sync` in one command, mask it, and try to start it.

The first line shows the agent listening before you begin. `ss` lists sockets; `-l` shows only listening ones, `-t` only TCP, `-n` prints port numbers instead of names, and `-p` names the process that owns each (ss(8)). `grep 8730` keeps the agent's line.

```bash on:srv1
ss -ltnp | grep 8730
systemctl disable --now legacy-sync
systemctl mask legacy-sync
systemctl start legacy-sync
systemctl status legacy-sync
```

### What happened

```text
Removed '/etc/systemd/system/multi-user.target.wants/legacy-sync.service'.
Created symlink '/etc/systemd/system/legacy-sync.service' → '/dev/null'.
Failed to start legacy-sync.service: Unit legacy-sync.service is masked.
```

```text
○ legacy-sync.service
     Loaded: masked (Reason: Unit legacy-sync.service is masked.)
     Active: inactive (dead)
```

Line by line:

1. `disable --now` removed the boot link and stopped the process.
2. `mask` made the `/dev/null` link in `/etc/systemd/system`.
3. The start was refused, with the reason.
4. In the status, the load state itself is now `masked`. There is no description after the name, because there is no file to read it from.

`ss -ltnp | grep 8730` now prints nothing: the port is closed. The real file under `/usr/local/lib` is untouched, so `systemctl unmask legacy-sync` would bring it back exactly as it was.

One limit, measured on `srv1`: mask only works when the real unit file is somewhere other than `/etc/systemd/system`. A unit you wrote straight into `/etc/systemd/system` gets `Failed to mask unit: File … already exists`, because the `/dev/null` link would have to take the file's own place.

The manual page confirms it: masking is mainly for units shipped by the vendor, and typically doesn't work for units created locally ([systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html)). For a unit of your own there is little to protect. You can disable it and delete the file.

```quiz
question: "legacy-sync is disabled but not masked. Can it still run after a reboot?"
choices:
  - text: "Yes, if another unit, a timer or a person starts it"
    correct: true
    why: "disable only removes the [Install] links; any other start request still works."
  - text: "No, disabled units can never start"
    why: "That is what mask is for; disabled only means nothing starts it at boot by default."
  - text: "Only if the unit file is in /etc"
    why: "Where the file lives doesn't change what disable does."
```

## Summary

- systemd is process 1. It starts, watches and stops every service, and keeps each service in a control group, so one stop command reaches all of its processes.
- A unit file describes each thing systemd manages. Yours live in /etc/systemd/system and win over a package's file with the same name.
- Every unit has three states: load (was the file read?), active (is it up?) and sub (what exactly is it doing?).
- Starting is about now; enabling is about the next boot. You started nginx and saw it running while still disabled.
- Enabling makes one symbolic link in the wants directory of the target the server boots into. It doesn't start the service.
- Stopping ends the processes now, disabling removes the boot link, and masking blocks every start until someone unmasks the unit.
- You stopped, disabled and masked the old file-sync agent, and its port closed. Its real unit file was left untouched.
- Masking is mainly for units a vendor ships. It fails for a unit file you wrote straight into /etc/systemd/system.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service | A program that runs in the background with no terminal | Services and the manager that runs them |
| systemd | The first process the kernel starts (process 1), which manages all services | Services and the manager that runs them |
| Unit | Anything systemd can start, stop and watch | Units |
| Unit file | The file that describes a unit; its name ends in the unit's type | Units |
| Load state | Whether systemd found and read the unit file | Part 1 |
| Active state | Whether the unit is up, in words that fit every type of unit | Part 1 |
| Sub-state | The detailed state, in words that depend on the type | Part 1 |
| Enabled | Linked into a target, so that it starts at boot | Part 2 |
| Preset | The distribution's rule for whether a unit is enabled by default | Part 2 |
| Masked | Linked to an empty file, so that it can't be started at all | Part 3 |

## Verify

```console
labctl check systemd-units-services
```

The **Checks** panel runs the same checks.

## Security lens

- Every running service is attack surface. `ss -ltnp` lists what listens and which process owns it; `systemctl list-units --type=service --state=running` lists what runs.
- An attacker who gets root often adds a unit and enables it, so their program comes back after a reboot. `systemctl list-unit-files --state=enabled` and `ls -l /etc/systemd/system/*.wants/` show every boot link. A name you can't explain is worth reading with `systemctl cat`.
- Disabling isn't removal: a disabled unit can still be started by another unit. Mask what must never run, and remove the package when you can.
- Only root may start, stop or enable system services, so keep root's password and `sudo` rights few.

## Further consideration

1. A unit is `enabled` but `inactive (dead)` right after boot. What could have happened, and which line of `systemctl status` would you read first?
2. Why might a distribution ship a service `disabled` by default, as this image does with nginx, when its preset says `enabled`?

## Reference

- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `start`, `stop`, `status`, `is-active`, `is-enabled` and its values, `enable`, `disable`, `--now`, `mask`, `unmask`, `list-units`, `list-unit-files` (Parts 1 to 3)
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): unit types, the unit file load path and its order, `[Install]` and `WantedBy=`, masking by a link to `/dev/null` (Concepts, Parts 2 and 3)
- [systemd(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd.html): systemd as the system and service manager, process 1 (Concepts)
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `multi-user.target` (Part 2)
- [curl(1)](https://curl.se/docs/manpage.html): `-s`, `-S`, `-m`, and exit code 7, "failed to connect" (Part 1)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-l`, `-t`, `-n`, `-p` (Part 3)
- Lennart Poettering, ["Rethinking PID 1"](https://0pointer.de/blog/projects/systemd.html), blog post, 30 April 2010: processes that escape by forking twice, control groups as the answer, unit types that depend on each other (Introduction, Concepts)
- Lennart Poettering, ["systemd for Administrators, Part V: The Three Levels of 'Off'"](https://0pointer.de/blog/projects/three-levels-of-off.html), blog post, 2 March 2011: stop, disable and mask compared, the older workarounds, whose directory is whose (Concepts, Part 3)
- [systemd.preset(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.preset.html): what presets are for, who should ship them, the default with none (Part 2)
- Measured on this lab's `srv1` (systemd 257.13, nginx 1.26.3): every output above, and the refusal to mask a unit whose file is in `/etc/systemd/system`
