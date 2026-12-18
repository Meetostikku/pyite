# Targets: the states a server runs in

## Before you start

- `systemd-units-unit-files`: `Wants=`, `Requires=`, `After=` and `WantedBy=`.
- `systemd-reading-boot`: the boot itself, and the rescue and emergency targets at a console.
- The primer, `systemd-primer`, explains targets and runlevels in more depth ("Targets against runlevels").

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

> **What's real here.** `srv1` is a container. systemd 257 really runs as process 1 inside it, so targets, `isolate` and the services stopping and starting are all real. What the container can't do is boot: it shares the lab virtual machine's (VM's) kernel and has no boot loader or console of its own (`systemd-primer`). So in Part 1 you change what the next boot would start, but you don't reboot to watch it; the first card animates that boot instead. The rescue and emergency targets need a console, so this lab only describes them; `systemd-reading-boot` covers them on a real machine.

## Concepts for this lab

### A target is a named state

A **target** is a unit that runs nothing itself. It groups other units under one name. That name marks a point in the boot: "the file systems are mounted", "the network is up", "the server is ready for users".

Starting a target starts everything it wants. A target is **reached** once those units are up (systemd.special(7), systemd.target(5)).

Think of a target as a stop on a train line. `basic.target` is an early station every boot passes. `multi-user.target` is the terminus for a server. `graphical.target` is one stop further, for machines with a desktop. Where the picture stops being true: a train is at one station at a time, while a booted system has several targets active at once.

| Target | Means | Pulls in |
|---|---|---|
| `sysinit.target`, `basic.target` | early boot: file systems, sockets, the basics | system services every other target needs |
| `multi-user.target` | a working multi-user server, no graphical interface | `basic.target`, and everything enabled `WantedBy=multi-user.target` |
| `graphical.target` | `multi-user.target` plus a graphical login | `multi-user.target` and a display manager |
| `rescue.target` | the base system with its file systems mounted, and a rescue shell | `sysinit.target` and `rescue.service` (`systemctl cat rescue.target`) |
| `emergency.target` | an emergency shell on the main console | no other services or mounts |

A **display manager** is the program that draws the graphical login screen.

### Runlevels, the old name

Before systemd, Linux booted with System V (SysV) init. It booted into numbered **runlevels**: one number per state of the system. systemd maps each runlevel to a target (runlevel(8)). It ships links named `runlevelN.target`, so old scripts and habits still work.

The mapping is only approximate. SysV init was in one runlevel at a time; under systemd, several targets are active at once.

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

### isolate: move a running system

`systemctl isolate X.target` moves the running system to another target, now (systemctl(1)). It does two things in one step:

1. It starts `X` and everything `X` needs.
2. It **stops every unit that `X` doesn't need**.

That is the old "switch runlevel" in one command. Because it is so drastic, systemd only isolates into a unit whose file says `AllowIsolate=yes` (systemd.unit(5)).

## Part 1 — The default target

### The idea

Debian's systemd package points `default.target` at `graphical.target`, the right choice for a laptop. `srv1` has no desktop installed. There, `graphical.target` adds nothing to `multi-user.target`, but it still causes two problems:

- `get-default` says something misleading about what the machine is.
- If someone later installs a desktop package, the server would start a graphical login at the next boot.

Setting `multi-user.target` states plainly what the machine is: a server.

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

### How isolate decides

`systemctl isolate maintenance.target` builds one job with two halves:

- **Start** `maintenance.target` and every unit it needs, directly or through dependencies. Your target will say `Requires=basic.target`, so `basic.target` and everything below it stay.
- **Stop** every other active unit. A unit enabled with `WantedBy=multi-user.target` isn't needed by `maintenance.target`, so it stops.

In the card, the lines on the top branch show what each unit needs. The line from `maintenance.target` to `multi-user.target` is not a dependency: it carries the stop that isolate sends.

```show
title: "isolate maintenance.target"
text: "Step through which units isolate keeps and which it stops. Lines from a target to its services show what it needs or wants; the line from maintenance.target to multi-user.target carries isolate's stop."
simplifies: "Only a handful of srv1's units are drawn, and the stops happen in parallel, in reverse dependency order."
stage:
  nodes:
    maint: {at: [40, 130], icon: "🎯", label: "maintenance.target"}
    basic: {at: [250, 40], icon: "🎯", label: "basic.target"}
    journal: {at: [460, 40], kind: server, label: "journald, dbus"}
    multi: {at: [250, 230], icon: "🎯", label: "multi-user.target"}
    nginx: {at: [460, 160], kind: server, label: "nginx"}
    sp: {at: [460, 300], kind: server, label: "statuspage, cron, atd"}
  links:
    - maint-basic
    - basic-journal
    - multi-nginx
    - multi-sp
    - maint-multi
simulate:
  - caption: "isolate starts maintenance.target, which Requires=basic.target. basic.target and everything below it are needed, so they stay."
    ports: {basic:maint: {text: "needed", tone: ok}, journal:basic: {text: "needed", tone: ok}}
  - caption: "multi-user.target is not needed by maintenance.target, so it is stopped, and so is everything only it wanted."
    send: [{from: maint, to: multi, label: "stop", color: "#c92a2a"}]
    links: {maint:multi: down}
    ports: {multi:maint: {text: "stopped", tone: muted}}
  - caption: "nginx, statuspage, cron, atd and systemd-logind stop. ws1's request on port 80 now finds nothing listening."
    send: [{from: multi, to: nginx, label: "stop", color: "#c92a2a"}, {from: multi, to: sp, label: "stop", color: "#c92a2a"}]
    ports: {nginx:multi: {text: "stopped", tone: muted}, sp:multi: {text: "stopped", tone: muted}}
  - caption: "The end state: only the services the basic system needs still run (journald, dbus and udevd in the output below). The office's web page is down until Part 3 brings everything back."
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

Isolating into `maintenance.target` stopped every service that only `multi-user.target` wanted: measured, five of them (`atd`, `cron`, `nginx`, `statuspage` and `systemd-logind`), nginx among them. Only the few that `basic.target` needs kept running. The journal tells the story in order (`journalctl -n 30`): `Stopping statuspage.service`, `Stopped cron.service`, `Stopped target remote-fs.target`, and `Reached target maintenance.target`. Your terminal stayed open because it isn't one of systemd's units.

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

In the card, lines from `multi-user.target` show what it wants. The line from nginx to statuspage is different: it is statuspage's `After=nginx.service`, an ordering.

```show
title: "isolate multi-user.target"
text: "Step through the way back: one command, the same dependency tree. Lines from multi-user.target show what it wants; the nginx–statuspage line is an After= ordering."
simplifies: "Ordering is shown as two steps; in reality systemd starts every unit whose After= units are up at the same time."
stage:
  nodes:
    multi: {at: [40, 130], icon: "🎯", label: "multi-user.target"}
    nginx: {at: [260, 40], kind: server, label: "nginx"}
    sp: {at: [480, 40], kind: server, label: "statuspage"}
    cron: {at: [260, 230], kind: server, label: "cron, atd, logind"}
    sync: {at: [480, 230], kind: server, label: "legacy-sync"}
    maint: {at: [40, 300], icon: "🎯", label: "maintenance.target"}
  links:
    - multi-nginx
    - nginx-sp
    - multi-cron
    - multi-sync
    - multi-maint
simulate:
  - caption: "isolate multi-user.target stops maintenance.target, which nothing needs any more, and starts everything multi-user.target wants."
    send: [{from: multi, to: maint, label: "stop", color: "#c92a2a"}, {from: multi, to: nginx, label: "start", color: "#2b8a3e"}, {from: multi, to: cron, label: "start", color: "#2b8a3e"}]
    ports: {nginx:multi: {text: "running", tone: ok}, cron:multi: {text: "running", tone: ok}}
  - caption: "statuspage is ordered After=nginx.service, so it waits until nginx is up."
    send: [{from: nginx, to: sp, label: "After=", color: "#2b8a3e"}]
    ports: {sp:nginx: {text: "running", tone: ok}}
  - caption: "legacy-sync is masked, and has no link in multi-user.target.wants, so multi-user.target doesn't start it and it stays off."
    links: {multi:sync: down}
    ports: {sync:multi: {text: "masked", tone: muted}}
  - caption: "The end state: the eight services in the output below run again, the page is back for ws1, and maintenance.target is stopped."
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
- [systemd.target(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html): what a target unit is (Concepts)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `get-default`, `set-default`, `isolate`, `list-dependencies`, `list-units` and its columns (Parts 1 to 3)
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): `AllowIsolate=`, `Requires=`, `After=` (Part 2)
- [runlevel(8), Debian 13](https://manpages.debian.org/trixie/systemd/runlevel.8.en.html): the runlevel-to-target table, `/run/utmp`, and `unknown` (Concepts, Part 1)
- [curl(1)](https://curl.se/docs/manpage.html): `-s`, `-S`, `-m`, and exit code 7 (Parts 2 and 3)
- Measured on this lab's `srv1` (systemd 257.13): the `runlevelN.target` links, every output above, which services isolate stopped and the refusal to isolate `basic.target`
