# Targets: the states a server runs in

## Introduction

**What it is, and the problem it solves.** A server is in one of a few broad states: starting up, ready for users, down for repairs, shutting down. Each state means a different set of services running, and somebody has to be able to say "boot into this one" or "switch to that one now". In systemd a state has a name: a **target**, a unit that runs nothing itself but groups other units. Starting a target starts everything it wants, and a link called `default.target` decides which one a boot heads for.

**Where it came from.** Before systemd, Linux booted with System V (SysV) init into numbered runlevels, one number per state; `systemd-primer` tells that story. systemd maps each runlevel to a target (runlevel(8)), and the manual page calls targets a more flexible replacement for runlevels ([systemd.target(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html)). "Runlevels, the old name" under Concepts shows what the numbers couldn't say.

**Where this lab fits.** This is the third of five labs in the `systemd-units` series. `systemd-units-unit-files` linked services into a target with `WantedBy=`; here you choose the default target, build a maintenance target of your own and move the running server into it and out again. The reading `systemd-reading-boot` covers the rescue and emergency targets on a real machine, and the next lab, `systemd-units-timers`, schedules jobs.

## Before you start

- `systemd-units-unit-files`: how one unit asks for another (`Wants=`, `Requires=`), which one starts first (`After=`), and what enabling links a unit into (`WantedBy=`).
- `systemd-reading-boot`: the boot itself, and the rescue and emergency targets at a console.
- The primer, `systemd-primer`, explains targets and runlevels in more depth ("Targets against runlevels").

You also meet three services from the earlier labs of this series: nginx, the status page writer, and the old file-sync agent, legacy-sync, which was masked so that it can't start.

## Scenario

`srv1` now runs nginx and the status page writer. Both are enabled, and both are restarted when they die. The office wants two more things:

- The server should boot straight into the plain server state, with no graphical desktop.
- The administrator wants a quick way to take every user-facing service down for maintenance, and to bring them all back afterwards.

In this lab you set the default target, build a maintenance target of your own, and move the running server into it and out again.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`. The terminal is a shell the lab starts from outside the container's service tree, so moving `srv1` between targets doesn't close it.

> **What's real here.** `srv1` is a container. systemd 257 really runs as process 1 inside it, so targets, `isolate` and the services stopping and starting are all real. What the container can't do is boot: it shares the lab virtual machine's (VM's) kernel and has no boot loader or console of its own (`systemd-primer`).
>
> So in Part 1 you change what the next boot would start, but you don't reboot to watch it; the first card animates that boot instead. The rescue and emergency targets need a console, so this lab only describes them; `systemd-reading-boot` covers them on a real machine.

## Concepts for this lab

### A target is a named state

A **target** is a unit that runs nothing itself. It groups other units under one name. That name marks a point in the boot: "the file systems are mounted", "the network is up", "the server is ready for users".

Starting a target starts everything it wants. A target is **reached** once those units are up (systemd.special(7), systemd.target(5)).

Why have a unit that does nothing? Because other units need something stable to point at. Suppose a backup service must wait for the disks. Without a shared name, its author would have to list every disk on every machine it might ever run on. With one, the author names the point in the boot, and each machine fills in what that means. The manual page calls targets standardized names for synchronization points ([systemd.target(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html)).

The cost is that the name says only as much as the units behind it. A target is as reliable as the list of things people remembered to attach to it.

Think of a target as a stop on a train line. `basic.target` is an early station every boot passes. `multi-user.target` is the terminus for a server. `graphical.target` is one stop further, for machines with a desktop. Where the picture stops being true: a train is at one station at a time, while a booted system has several targets active at once.

| Target | Means | Pulls in |
|---|---|---|
| `sysinit.target`, `basic.target` | early boot: file systems, sockets, the basics | system services every other target needs |
| `multi-user.target` | a working multi-user server, no graphical interface | `basic.target`, and everything enabled `WantedBy=multi-user.target` |
| `graphical.target` | `multi-user.target` plus a graphical login | `multi-user.target` and a display manager |
| `rescue.target` | the base system with its file systems mounted, and a rescue shell | `sysinit.target` and `rescue.service` (`systemctl cat rescue.target`) |
| `emergency.target` | an emergency shell on the main console | no other services or mounts |

A **display manager** is the program that draws the graphical login screen.

The two repair targets at the bottom differ in how much they trust the machine. Rescue assumes the disks are fine and something above them is broken. Emergency is the most minimal way to get a shell: it doesn't pull in other services or mount the file systems. Boot also falls back to it when a check of a required file system fails ([systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html)).

Why not just start a bare shell as process 1, the old last resort? Because in emergency mode the service manager is still there. You can start units one at a time and walk the boot forward until you find the one that breaks it.

### Runlevels, the old name

Before systemd, Linux booted with SysV init. It booted into numbered **runlevels**: one number per state of the system. systemd maps each runlevel to a target (runlevel(8)). It ships links named `runlevelN.target`, so old scripts and habits still work.

The mapping is only approximate. SysV init was in one runlevel at a time; under systemd, several targets are active at once.

A row of numbers has two weak points. It is short, and the numbers don't explain themselves: the table below sends three of the seven to the same place. And a machine can be in only one of them, so there is no way to say "the server state, plus Bluetooth".

That second case is in the original design. The post that announced systemd describes a Bluetooth target, requested when a Bluetooth adapter is plugged in, that brings up the services which otherwise needn't run ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)). The manual page calls targets a more flexible replacement for runlevels ([systemd.target(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html)).

| Runlevel | Target on `srv1` (`ls -l /usr/lib/systemd/system/runlevel*.target`) |
|---|---|
| 0 | `poweroff.target` |
| 1 | `rescue.target` |
| 2, 3, 4 | `multi-user.target` |
| 5 | `graphical.target` |
| 6 | `reboot.target` |

### default.target: where the boot goes

At boot, systemd starts `default.target`. That isn't a real target: it is a symbolic link to one (systemd.special(7)).

- `systemctl get-default` reads the link and prints the target it points at.
- `systemctl set-default X.target` writes a new link in `/etc/systemd/system`.

A link is a small idea with a useful effect. The boot code never has to know which kind of machine it is on: it always starts the same name. Changing the machine's purpose means changing one link, and looking at the link tells you what was chosen.

It also has a way around it for bad days. The kernel's command line can name another target for a single boot, so a wrong link doesn't lock you out. If the default target can't be started at all, systemd starts the rescue target instead ([systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html)).

### isolate: move a running system

`systemctl isolate X.target` moves the running system to another target, now (systemctl(1)). It does two things in one step:

1. It starts `X` and everything `X` needs.
2. It **stops every unit that `X` doesn't need**.

That is the old "switch runlevel" in one command. Because it is so drastic, systemd only isolates into a unit whose file says `AllowIsolate=yes` (systemd.unit(5)).

Here the reason is written down. The setting is off by default as a precaution, to avoid unusable system states ([systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html)). Imagine isolating into a single service by mistake: systemd would start it and stop nearly everything else, perhaps including the login you were typing in. The manual page for the command says plainly that it is dangerous for this reason ([systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html)). The marker makes the author of a unit confirm that a machine can live in that state.

## Part 1 — The default target

### The idea

Debian's systemd package points `default.target` at `graphical.target`, the right choice for a laptop. `srv1` has no desktop installed. There, `graphical.target` adds nothing to `multi-user.target`, but it still causes two problems:

- `get-default` says something misleading about what the machine is.
- If someone later installs a desktop package, the server would start a graphical login at the next boot.

Setting `multi-user.target` states plainly what the machine is: a server.

It is a small change with a real benefit. Whoever looks after this server next, perhaps at three in the morning, can ask it one question and get a true answer.

The card shows the boot you can't run here: systemd following the link at start-up. Each line is a step the boot takes.

```show
title: "Booting toward default.target"
text: "Step through systemd following the default.target link at boot. Each line is a step on the way."
simplifies: "Only the targets on the way are drawn; each one starts dozens of units, and independent units start at the same time."
stage:
  nodes:
    boot: {at: [40, 130], icon: "⏻", label: "systemd starts"}
    def: {at: [220, 30], icon: "🔗", label: "default.target"}
    basic: {at: [220, 230], icon: "🎯", label: "basic.target"}
    multi: {at: [420, 230], icon: "🎯", label: "multi-user.target"}
    graph: {at: [620, 230], icon: "🎯", label: "graphical.target"}
  links:
    - boot-def
    - boot-basic
    - basic-multi
    - multi-graph
simulate:
  - caption: "As process 1 starts, it begins a job for default.target: whatever that link names."
    send: [{from: boot, to: def, label: "default.target?", color: "#1c7ed6"}]
    ports: {def:boot: {text: "→ graphical", tone: info}}
  - caption: "Every target needs basic.target first: mounts, sockets, the journal."
    send: [{from: boot, to: basic, label: "start", color: "#2b8a3e"}]
    ports: {basic:boot: {text: "reached", tone: ok}}
  - caption: "multi-user.target: every service enabled with WantedBy=multi-user.target, nginx and statuspage among them."
    send: [{from: basic, to: multi, label: "start", color: "#2b8a3e"}]
    ports: {multi:basic: {text: "reached", tone: ok}}
  - caption: "graphical.target wants a display manager. srv1 has none, so it adds nothing here, but it is where the boot ends today. After Task 1 the link names multi-user.target, and the boot will stop one step earlier."
    send: [{from: multi, to: graph, label: "start", color: "#2b8a3e"}]
    ports: {graph:multi: {text: "reached", tone: ok}}
```

**Predict.** Is there a file called `/etc/systemd/system/default.target` on `srv1` right now?

**Task 1.** Read the default target and the link behind it, make it `multi-user.target`, and look at what that target pulls in:

```bash on:srv1
systemctl get-default
ls -l /etc/systemd/system/default.target /usr/lib/systemd/system/default.target
systemctl set-default multi-user.target
systemctl get-default
systemctl list-dependencies multi-user.target | head -12
runlevel
```

Line by line:

- `systemctl get-default` prints the target `default.target` points at.
- `ls -l` lists both places the link can live: `/etc/systemd/system` (yours) and `/usr/lib/systemd/system` (the package's). `-l` shows where a link points.
- `systemctl set-default multi-user.target` writes your link, then `get-default` reads it again.
- `systemctl list-dependencies multi-user.target` draws, as a tree, every unit the target wants. `| head -12` keeps the first 12 lines.
- `runlevel` asks the old SysV question: which runlevel are we in?

### What happened

```text
graphical.target
ls: cannot access '/etc/systemd/system/default.target': No such file or directory
lrwxrwxrwx 1 root root 16 Apr 13  2026 /usr/lib/systemd/system/default.target -> graphical.target
Created symlink '/etc/systemd/system/default.target' → '/usr/lib/systemd/system/multi-user.target'.
multi-user.target
```

Read it from the top:

- `graphical.target`: the boot ends at the desktop target, Debian's default.
- `cannot access '/etc/...'`: there was no link of yours yet.
- The `ls -l` line for `/usr/lib/...`: the `l` at the start means a symbolic link, `16` is its length in bytes (the 16 letters of `graphical.target`), and `->` shows where it points.
- `Created symlink`: `set-default` made a new link in `/etc`, and `get-default` now prints `multi-user.target`.

The package's link is in `/usr/lib`. Yours is in `/etc`, which wins: the same rule as for unit files.

```text
multi-user.target
● ├─atd.service
● ├─cron.service
● ├─dbus.service
● ├─nginx.service
● ├─statuspage.service
● ├─systemd-ask-password-wall.path
● ├─systemd-logind.service
● ├─systemd-user-sessions.service
● ├─basic.target
● │ ├─tmp.mount
● │ ├─paths.target
```

The tree shows what `multi-user.target` wants. Each indent is one level deeper: `basic.target` is wanted by `multi-user.target`, and `tmp.mount` and `paths.target` are wanted by `basic.target`. Your two enabled services, `nginx.service` and `statuspage.service`, are there because of the links `enable` made in earlier labs.

`runlevel` prints `unknown`. It looks for runlevel changes in the login records in `/run/utmp`. A lab container has none, and when `runlevel` can determine neither the previous nor the current runlevel it prints that word (runlevel(8)).

Nothing else changed. `srv1` is still running exactly what it ran before: the new link only matters at the next boot.

That gap is worth remembering in practice. A wrong default target does nothing on the day you set it. It shows up at the next restart, which may be weeks later and in the middle of some other work, when nobody connects the two. After changing it, read it back, as this task does.

```quiz
question: "You run systemctl set-default multi-user.target on a running desktop machine. When does the graphical login go away?"
choices:
  - text: "At the next boot; right now nothing changes"
    correct: true
    why: "set-default only changes the default.target link, which systemd reads at boot."
  - text: "At once, because multi-user.target doesn't include it"
    why: "Changing the running system is what isolate does; set-default only changes a link."
  - text: "Never, because graphical.target still pulls in multi-user.target"
    why: "That is true of graphical.target, but the boot no longer starts it."
```

## Part 2 — A maintenance target and isolate

### The idea

During maintenance you want the web site, the page writer and the schedulers stopped. Then nothing changes files under you, and nothing half-started answers users.

Stopping each service by hand is easy to get wrong: you miss one, or start them back in the wrong order. A target that wants only the basic system, plus `isolate`, does it in one step and undoes it in one step.

Notice that you describe the state you want, not the steps to get there. A script of stop commands is right on the day it is written and wrong as soon as someone adds a service. The target stays right, because systemd works out what to stop at the moment you ask.

### How isolate decides

`systemctl isolate maintenance.target` builds one job with two halves:

- **Start** `maintenance.target` and every unit it needs, directly or through dependencies. Your target will say `Requires=basic.target`, so `basic.target` and everything below it stay.
- **Stop** every other active unit. A unit enabled with `WantedBy=multi-user.target` isn't needed by `maintenance.target`, so it stops.

The second half is the one that surprises people. Nobody listed nginx anywhere in the new target, and that is exactly why it stops. With isolate, silence means "stop it".

In the card, the lines on the top branch show what each unit needs. The line from `maintenance.target` to `multi-user.target` is not a dependency: it carries the stop that isolate sends.

```show
title: "isolate maintenance.target"
text: "Step through which running services isolate keeps and which it stops. Each row is one service from list-units; the last column is which target needs it."
simplifies: "Only the services are shown, not the targets, sockets and mounts isolate also keeps or stops; the stops really happen in parallel."
scene:
  type: table
  from: "systemd-units-targets, list-units --type=service --state=running on srv1 (this lab's run)"
tables:
  "running services":
    columns: [service, "state (SUB)", needed by]
    rows:
      - [atd.service, running, multi-user.target only]
      - [cron.service, running, multi-user.target only]
      - [nginx.service, running, multi-user.target only]
      - [statuspage.service, running, multi-user.target only]
      - [systemd-logind.service, running, multi-user.target only]
      - [dbus.service, running, basic.target too]
      - [systemd-journald.service, running, basic.target too]
      - [systemd-udevd.service, running, basic.target too]
simulate:
  - caption: "Before: eight services run. Five are there because multi-user.target wants them; three belong to the basic system that every target needs."
  - caption: "isolate starts maintenance.target, which Requires=basic.target. So basic.target and everything below it are needed: dbus, journald and udevd stay."
    mark: {"running services": {dbus.service: ok, systemd-journald.service: ok, systemd-udevd.service: ok}}
  - caption: "Everything else is stopped: multi-user.target, and the five services only it wanted. The journal shows Stopping statuspage.service, Stopped cron.service, then Reached target maintenance.target."
    tables: {"running services": {del: [atd.service, cron.service, nginx.service, statuspage.service, systemd-logind.service]}}
  - caption: "The end state: list-units shows three running services. ws1's curl gets error 7, because nothing listens on port 80 until Part 3."
```

**Predict.** The task first tries to isolate a unit without `AllowIsolate=yes`: `basic.target`. What will systemctl say?

**Task 2.** Try `basic.target`, then write `maintenance.target`, load it, and isolate `srv1` into it. Then look at what still runs, and try the page from `ws1`:

```bash on:srv1
systemctl isolate basic.target
cat > /etc/systemd/system/maintenance.target <<'EOF'
[Unit]
Description=Maintenance: the basic system, no services for users
Requires=basic.target
After=basic.target
AllowIsolate=yes
EOF
systemctl daemon-reload
systemctl isolate maintenance.target
systemctl list-units --type=service --state=running
```

What each part does:

- `cat > FILE <<'EOF' … EOF` writes the lines between the two `EOF` markers into the file. The quotes around the first `EOF` stop the shell from changing anything inside.
- The unit file itself, line by line:

| Line | Means |
|---|---|
| `Description=` | the text `systemctl` shows next to the name |
| `Requires=basic.target` | `basic.target` must run too; to isolate, this marks it as needed |
| `After=basic.target` | start this target only once `basic.target` is up |
| `AllowIsolate=yes` | `systemctl isolate` may move the system into this target |

- `systemctl daemon-reload` makes systemd read unit files again, so it knows the new one.
- `systemctl list-units --type=service --state=running` lists only services, and only those running now.

```bash on:ws1
curl -sS -m 3 http://192.168.1.10/
```

`curl` fetches the page. `-s` hides the progress meter, `-S` still shows an error if there is one, and `-m 3` gives up after 3 seconds (curl(1)).

### What happened

```text
Failed to start basic.target: Operation refused, unit may not be isolated.
```

`basic.target` has no `AllowIsolate=yes`, so systemd refused. Nothing stopped.

```text
  dbus.service             loaded active running D-Bus System Message Bus
  systemd-journald.service loaded active running Journal Service
  systemd-udevd.service    loaded active running Rule-based Manager for Device Events and Files
```

Each row is one unit. The columns are the unit's name, then `LOAD` (`loaded`: systemd read its file), `ACTIVE` (`active`: the general state), `SUB` (`running`: the detailed state for a service) and its description (systemctl(1)).

```text
curl: (7) Failed to connect to 192.168.1.10 port 80 after 0 ms: Could not connect to server
```

`(7)` is curl's exit code for "failed to connect" (curl(1)). Nothing on `srv1` was listening on port 80 any more.

Isolating into `maintenance.target` stopped every service that only `multi-user.target` wanted: measured, five of them (`atd`, `cron`, `nginx`, `statuspage` and `systemd-logind`), nginx among them. Only the few that `basic.target` needs kept running.

The journal tells the story in order (`journalctl -n 30`): `Stopping statuspage.service`, `Stopped cron.service`, `Stopped target remote-fs.target`, and `Reached target maintenance.target`. Your terminal stayed open because it isn't one of systemd's units.

`rescue.target` works the same way, plus a root shell on the console. `emergency.target` keeps even less. Both need a console, which a lab container doesn't have (`systemd-reading-boot` explains them).

```quiz
question: "Why does maintenance.target say Requires=basic.target?"
choices:
  - text: "Without it, isolate would stop basic.target too, and with it the journal and the system message bus"
    correct: true
    why: "isolate stops every unit the new target doesn't need; Requires= marks basic.target as needed."
  - text: "Every target must require basic.target to be loaded"
    why: "Loading has no such rule; the requirement matters only to what isolate keeps."
  - text: "So that maintenance.target starts before basic.target"
    why: "Requires= doesn't order anything; After=basic.target says basic.target goes first."
```

## Part 3 — Back to multi-user.target

### The idea

Maintenance is done. Every service that was running should come back, in the right order, and the ones you disabled or masked should stay off.

You don't need a list of them. `multi-user.target` already knows what it wants, from the links in its `.wants` directory that `systemctl enable` made.

This is where the earlier lab's distinction pays off. A service that somebody started by hand and never enabled won't come back, because nothing on disk says it should. If a maintenance window ends with one service missing, compare what was running before with what is enabled.

In the card, lines from `multi-user.target` show what it wants. The line from nginx to statuspage is different: it is statuspage's `After=nginx.service`, an ordering.

```show
title: "isolate multi-user.target"
text: "Step through the way back: the same table of running services, refilled by one command."
simplifies: "Only the services are shown; the start order (statuspage After=nginx.service) and the parallel starts are left out."
scene:
  type: table
  from: "systemd-units-targets, list-units --type=service --state=running on srv1 (this lab's run)"
tables:
  "running services":
    columns: [service, "state (SUB)", needed by]
    rows:
      - [dbus.service, running, basic.target too]
      - [systemd-journald.service, running, basic.target too]
      - [systemd-udevd.service, running, basic.target too]
simulate:
  - caption: "In maintenance: three running services, the ones the basic system needs."
  - caption: "isolate multi-user.target starts everything multi-user.target wants, from the links enable made in its .wants directory. You need no list of your own."
    tables: {"running services": {set: [[atd.service, running, multi-user.target only], [cron.service, running, multi-user.target only], [nginx.service, running, multi-user.target only], [statuspage.service, running, multi-user.target only], [systemd-logind.service, running, multi-user.target only]]}}
    mark: {"running services": {nginx.service: ok, statuspage.service: ok, atd.service: ok, cron.service: ok, systemd-logind.service: ok}}
  - caption: "legacy-sync is masked and has no link in multi-user.target.wants, so it doesn't come back. maintenance.target is stopped: nothing needs it any more."
  - caption: "The end state: eight running services again, and only multi-user.target among the targets you searched for. graphical.target is not active: nothing needs it. ws1 gets the page."
```

**Predict.** Will `graphical.target` be active afterwards?

**Task 3.** Isolate back to `multi-user.target` and check that the services are back, then fetch the page from `ws1`:

```bash on:srv1
systemctl isolate multi-user.target
systemctl list-units --type=service --state=running
systemctl list-units --type=target | grep -E 'multi|graphical|maintenance'
```

The last line lists the active targets and keeps only lines that contain `multi`, `graphical` or `maintenance` (`grep -E` takes the `|` as "or").

```bash on:ws1
curl -sS -m 3 http://192.168.1.10/
```

### What happened

```text
  atd.service              loaded active running Deferred execution scheduler
  cron.service             loaded active running Regular background program processing daemon
  dbus.service             loaded active running D-Bus System Message Bus
  nginx.service            loaded active running A high performance web server and a reverse proxy server
  statuspage.service       loaded active running srv1 status page writer
  systemd-journald.service loaded active running Journal Service
  systemd-logind.service   loaded active running User Login Management
  systemd-udevd.service    loaded active running Rule-based Manager for Device Events and Files
```

```text
  multi-user.target     loaded active active Multi-User System
```

Eight services run again: the three the basic system needs, plus the five `multi-user.target` wants. Everything enabled is back, `legacy-sync` isn't, and `ws1` gets the intranet page again.

Of the three targets you searched for, only `multi-user.target` is listed:

- `graphical.target` is not active. Isolating `multi-user.target` stops every unit it doesn't need, and nothing needs `graphical.target`.
- `maintenance.target` is gone too. `journalctl -u maintenance.target` keeps its record: `Reached target maintenance.target` and then `Stopped target maintenance.target`.

```quiz
question: "After isolate multi-user.target, which services run?"
choices:
  - text: "Those multi-user.target and basic.target want, directly or through dependencies"
    correct: true
    why: "isolate starts the target's whole dependency tree and stops the rest."
  - text: "Exactly the ones that ran before maintenance"
    why: "systemd keeps no list of what ran before; a service you had started by hand without enabling it stays stopped."
  - text: "Every installed service"
    why: "Only the ones some needed unit wants; disabled and masked ones stay off."
```

## Summary

- A target runs nothing itself. It groups other units under one name and marks a point the boot can reach.
- The default target is a symbolic link. systemd always starts that one name, and the link says what kind of machine this is.
- You pointed the link at the multi-user target. Nothing else changed, because the link only matters at the next boot.
- The seven old runlevels map onto five targets. A SysV system was in one runlevel at a time; under systemd, several targets are active at once.
- Isolating a target starts it with everything it needs, and stops every unit it doesn't need.
- systemd refuses to isolate a unit whose file doesn't allow it, as you saw with the basic target.
- You built a maintenance target, isolated the server into it and watched five services stop, nginx among them.
- Isolating back brought all five back from the boot links alone. A service that was started by hand and never enabled would have stayed off.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Target | A unit that only groups other units under one name | A target is a named state |
| Synchronization point | A named point in the boot that other units can wait for | A target is a named state |
| Display manager | The program that draws the graphical login screen | A target is a named state |
| Rescue target | The base system with its file systems mounted, and a rescue shell | A target is a named state |
| Emergency target | A shell on the main console, with no other services or mounts | A target is a named state |
| Runlevel | SysV init's numbered system state, now mapped to a target | Runlevels, the old name |
| Default target | The link that names where the boot goes | default.target: where the boot goes |
| Isolate | Move the running system to a target and stop what it doesn't need | isolate: move a running system |

## Verify

```console
labctl check systemd-units-targets
```

The **Checks** panel runs the same checks.

## Security lens

- Whoever can write `/etc/systemd/system` can change the default target, or add a target that starts their own program at every boot. `systemctl get-default` and `ls -l /etc/systemd/system/default.target` show the link; `systemd-delta` shows what else changed.
- A target with `AllowIsolate=yes` is a switch for every service on the server. `systemctl isolate` needs root, but a careless isolate is an outage: ws1 lost the page at once.
- `rescue.target` and `emergency.target` give a root shell on the console. On a real server, anyone at the console can boot into them, so the boot loader and the console need protecting too (`systemd-reading-boot`).

## Further consideration

1. Your maintenance target stops cron, so no scheduled job runs during maintenance. Which jobs would you still want, and how would you make `maintenance.target` keep them?
2. `systemctl isolate` stopped systemd-logind too. What would a user logged in over the network notice on a real server?

## Reference

- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `default.target`, `basic.target`, `multi-user.target`, `graphical.target`, `rescue.target`, `emergency.target` (Concepts, Parts 1 and 3)
- [systemd.target(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html): what a target unit is, a more flexible replacement for runlevels (Introduction, Concepts)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `get-default`, `set-default`, `isolate`, `list-dependencies`, `list-units` and its columns (Parts 1 to 3)
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): `AllowIsolate=`, `Requires=`, `After=` (Part 2)
- [runlevel(8), Debian 13](https://manpages.debian.org/trixie/systemd/runlevel.8.en.html): the runlevel-to-target table, `/run/utmp`, and `unknown` (Introduction, Concepts, Part 1)
- [curl(1)](https://curl.se/docs/manpage.html): `-s`, `-S`, `-m`, and exit code 7 (Parts 2 and 3)
- Lennart Poettering, ["Rethinking PID 1"](https://0pointer.de/blog/projects/systemd.html), blog post, 30 April 2010: targets as a grouping of units, and the Bluetooth target (Concepts)
- Measured on this lab's `srv1` (systemd 257.13): the `runlevelN.target` links, every output above, which services isolate stopped and the refusal to isolate `basic.target`
