# Write a service unit

## Introduction

**What it is, and the problem it solves.** A program on its own doesn't start at boot, doesn't come back when it crashes, and runs as whoever launched it. To make it a service, you describe it to systemd in a **unit file**: a short text file that says what to run, as which user, what it needs, and what to do when it dies. systemd reads those facts and does the rest. When a package already ships a unit file, a small **drop-in** file lets you change a few of its settings without touching the packaged one.

`systemd-primer` told how systemd replaced a start-up script per service with files like these, and `systemd-units-services` used unit files that packages had installed. This lab writes one.

**Where it came from.** systemd's unit files borrowed the syntax of desktop launcher files, for which parsers already existed, so that nobody had to learn a new one ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)). Those files were in turn inspired by Windows ones ([systemd.syntax(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.syntax.html)). Concepts explains what the move from scripts to files of facts gained, and what it cost.

**Where this lab fits.** This is the second of five labs in the `systemd-units` series. It follows `systemd-units-services`, where you started and enabled nginx. `systemd-units-targets` then groups the services you have into system states, and `systemd-units-timers` writes unit files that run on a schedule.

## Before you start

- `systemd-units-services`: `systemctl start`, `status`, `enable`, and where unit files live.
- `systemd-processes`: signals, and that `SIGKILL` can't be caught.

This lab is the second of five on services. In the text, "lab 4" is the lab on timers.

## Scenario

nginx now serves the intranet on `srv1`, and it starts at boot. Someone wrote a small program, `/usr/local/bin/statuspage`, that rewrites a status page in nginx's web folder every 5 seconds. But it has no unit file. So nothing starts it, nothing restarts it when it dies, and it would run as root.

In this lab you write its unit file, kill it and watch systemd bring it back. Then you give the packaged nginx unit the same safety net without editing Debian's file.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`.

**What's real here.** Both nodes are lab containers, but each runs systemd as process 1, so the unit files, restarts and drop-ins you work with are the real thing. Two parts are stand-ins:

- `statuspage` was made for this lab: a shell loop that writes `/var/www/html/status.txt`. The lab also made a system user, `statuspage`, with no home and no login shell, and gave it that one file.
- The lab never reboots `srv1`. Enabling a unit makes the same link a real boot reads; Part 3's "package upgrade" is shown only in a card.

## Concepts for this lab

### A unit file is text in sections

A unit file is plain text in sections. Each section starts with a name in brackets, `[Name]`, and holds `Key=value` lines, the way Windows `.ini` files look. Three sections matter for a service (systemd.unit(5), systemd.service(5)):

| Section | Answers | Keys in this lab |
|---|---|---|
| `[Unit]` | what is it, and how does it relate to other units? | `Description=`, `Wants=`, `After=` |
| `[Service]` | how is it run and watched? | `Type=`, `User=`, `ExecStart=`, `Restart=`, `RestartSec=` |
| `[Install]` | what should `systemctl enable` link it into? | `WantedBy=` |

The format looks dull, and that was the aim. Its predecessor was a shell script per service. The complaint of Lennart Poettering, who announced systemd in 2010, was that most of that scripting was trivial setup and teardown, repeated in every script, slow to run and easily upset by its environment ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)).

The deeper change is from "how" to "what". A script lists steps, and only running it shows what they do. A unit file states facts, so systemd can read all of them, compare them and plan before starting anything. The cost is freedom: a file of facts can only say what somebody made a key for. Unusual setup work still goes into a script that the unit runs.

Settings for how a process is run (its user, environment, working directory) are described in systemd.exec(5); `User=` is one of them.

### systemd reads unit files once

systemd parses unit files into memory and works from that copy. When you add or change a file, nothing happens until you run `systemctl daemon-reload`. That reloads every unit file and rebuilds the dependency tree (systemctl(1)).

It helps to picture why a half-finished edit is harmless. You can save a file with a typing mistake, go for coffee and come back, and the running system hasn't noticed. The catch is the opposite surprise: you fix the file, restart the service, and see the old behavior, because systemd is still working from its copy.

If you forget, `systemctl status` warns you: `The unit file, source configuration file or drop-ins of statuspage.service changed on disk. Run 'systemctl daemon-reload' to reload units.`

### Two kinds of dependency

The words sound alike, but systemd keeps two separate questions apart (systemd.unit(5)). The primer explains them in depth; this lab uses one of each.

- **Requirement**: if I start, should that unit start too? `Wants=` says "start it as well, but carry on if it fails". `Requires=` is stronger. This unit is also stopped if the required unit is explicitly stopped. And if the required unit fails to start and this unit is ordered after it, this unit isn't started.
- **Ordering**: if both are starting, which goes first? `After=nginx.service` means "wait until nginx is up before starting me". `Before=` is the mirror image.

Neither implies the other. `Wants=` without `After=` starts both at the same moment. `After=` without `Wants=` only orders the two if something else starts nginx. A page writer that needs a web server says both:

```mermaid
flowchart LR
  S["statuspage.service"] -- "Wants=: start nginx too" --> N["nginx.service"]
  N -. "After=: nginx first" .-> S
```

Why make you say it twice? Poettering's post says only that the two are independent. The reasoning that follows is this lesson's own: each is useful alone, and guessing would cost something either way.

If every requirement also meant "wait", services that could start side by side would queue up, which is the slow boot systemd was built to end. If every ordering also meant "start it", then naming a service you'd merely like to come after would drag it in, even on machines that don't use it. The design keeps the two completely independent ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)), and the manual page calls naming a unit in both a common pattern ([systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html)).

The weaker of the two requirements is the recommended one. The manual page says it often gives a system that is more robust when a service fails. A strong requirement spreads trouble: one unit stops, and the units that insist on it stop too.

## Part 1 — A unit file for statuspage

### The idea

A program run by hand stops when you log out, runs as whoever started it, and starts in whatever order you happened to type. A unit file states those choices once: who runs it, after what, and what to do when it ends.

### How the keys work

`Type=` tells systemd when the service counts as started. That matters to every unit ordered `After=` it, because they wait for that moment (systemd.service(5)):

| Type | Started when | Fits |
|---|---|---|
| `simple` | the process has been forked, before the program even runs | programs that stay in the foreground |
| `exec` | the program file has actually been run; a missing or broken `ExecStart=` makes the start fail | the same, with honest errors; this lab uses it |
| `forking` | the first process has exited, leaving a child running in the background (nginx works this way) | old-style daemons |
| `oneshot` | the process has finished | jobs that run and end (lab 4) |

Behind the table is one awkward question: how can systemd know that a program is ready? From outside, it only sees processes start and end. Each type picks a different visible event to stand for "ready":

- The simplest type picks the earliest event, so it never delays the boot. But starting it reports success even if the program file is missing.
- The type this lab uses waits one step longer, until the program file really runs. The manual page calls it typically the better choice than the simplest type. It still can't tell you that the program finished its own preparations ([systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html)).
- The forking type trusts an old Unix custom: the first process exits when the service is ready. The manual page now discourages it.

The best answer is for the program to say so itself, and systemd has types for that, but the program must be written to send the message. A shell loop like statuspage has nothing to announce.

The other keys in Task 1's file:

| Key | What it says here |
|---|---|
| `Description=` | the name `systemctl status` shows on its first line |
| `Wants=`, `After=` | start nginx too, and start after it (Concepts) |
| `User=statuspage` | switch to that user before running the program, so a bug in `statuspage` can only damage what that user may write |
| `ExecStart=` | the program to run, with its full path |
| `Restart=on-failure`, `RestartSec=2` | what to do when it dies, and how long to wait first (Part 2) |
| `WantedBy=multi-user.target` | what `enable` reads to make its link |

```show
title: "From a new file to a running service"
text: "Step through what systemd knows at each command of Task 1."
simplifies: "systemd's in-memory unit table is shown as one row; the D-Bus messages between systemctl and systemd are left out."
stage:
  nodes:
    file: {at: [40, 40], icon: "📄", label: "statuspage.service"}
    you: {at: [40, 220], icon: "⌨", label: "systemctl"}
    pid1: {at: [260, 130], kind: server, label: "systemd"}
    nginx: {at: [480, 40], kind: server, label: "nginx"}
    sp: {at: [480, 220], kind: server, label: "statuspage"}
  links:
    - file-pid1
    - you-pid1
    - pid1-nginx
    - pid1-sp
tables:
  "systemd's copy":
    columns: [unit, known as]
    rows:
      - [statuspage.service, "not read yet"]
simulate:
  - caption: "You write the file. systemd hasn't looked: its in-memory copy is whatever it read before, if anything."
  - caption: "daemon-reload: systemd reads every unit file again and rebuilds its tree of dependencies."
    send: [{from: file, to: pid1, label: "daemon-reload", color: "#1c7ed6"}]
    tables: {"systemd's copy": {set: [[statuspage.service, "Wants nginx, After nginx, User statuspage"]]}}
  - caption: "enable --now: the link for multi-user.target.wants, then a start. Wants= pulls nginx into the same job; it is already running, so nothing changes there."
    send: [{from: you, to: pid1, label: "enable --now", color: "#1c7ed6"}, {from: pid1, to: nginx, label: "running?", color: "#1c7ed6", at: 0.8}]
  - caption: "After= holds statuspage until nginx is up, then systemd switches to user statuspage and runs the script. statuspage now runs as its own user, enabled for every boot: what Task 1 leaves you with."
    send: [{from: pid1, to: sp, label: "fork, setuid, exec", color: "#2b8a3e"}]
    ports: {sp:pid1: {text: "user statuspage", tone: ok}}
```

**Predict.** If you leave out `User=`, will the page still be written? Who would write it?

**Task 1.** Write the unit file, load it, enable and start it, then fetch the page from `ws1`.

The block does five things:

| Line | What it does |
|---|---|
| `cat > … <<'EOF'` … `EOF` | a "here document": writes every line up to `EOF` into the file. The quotes around `'EOF'` stop the shell from changing anything inside (bash(1), "Here Documents") |
| `systemctl daemon-reload` | makes systemd read the new file |
| `systemctl enable --now statuspage` | makes the boot link and starts the service in one step |
| `systemctl status statuspage` | shows its states, main process and control group |
| `ps -o user,pid,ppid,cmd -C statuspage` | lists processes whose command name is `statuspage` (`-C`), with only (`-o`) the user, process identifier (PID), parent process identifier (PPID) and command line (ps(1)) |

```bash on:srv1
cat > /etc/systemd/system/statuspage.service <<'EOF'
[Unit]
Description=srv1 status page writer
Wants=nginx.service
After=nginx.service

[Service]
Type=exec
User=statuspage
ExecStart=/usr/local/bin/statuspage
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now statuspage
systemctl status statuspage
ps -o user,pid,ppid,cmd -C statuspage
```

```bash on:ws1
curl -sS http://192.168.1.10/status.txt
```

### What happened

```text
● statuspage.service - srv1 status page writer
     Loaded: loaded (/etc/systemd/system/statuspage.service; enabled; preset: enabled)
     Active: active (running) since Tue 2026-12-15 16:34:01 UTC; 4ms ago
   Main PID: 482 (statuspage)
      Tasks: 2 (limit: 4295)
     CGroup: /system.slice/statuspage.service
             ├─482 /bin/sh /usr/local/bin/statuspage
             └─486 sleep 5
```

```text
USER         PID    PPID CMD
statusp+     482       1 /bin/sh /usr/local/bin/statuspage
```

```text
srv1 status page
update 1 at 16:34:01
written by user statuspage, process 482
```

Read the three outputs in turn:

- **Status:** the unit was loaded from your file in `/etc`, it is `enabled`, and it is `active (running)`. Its control group holds 2 tasks: the script (482) and the `sleep 5` it is waiting on.
- **`ps`:** the parent process (`PPID`) is 1. systemd started it, not your shell, so it doesn't care that your terminal closes. `ps` cuts user names longer than eight characters, so `statuspage` shows as `statusp+`.
- **The page on `ws1`:** it names its writer, user `statuspage`, and process 482, the same main PID.

So without `User=`, the page would have said `root`, and the script would have worked. A missing `User=` never fails loudly, which is why it is easy to forget.

Root is the default for system services ([systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html)), so safety is something you have to ask for. The habit worth building is to ask, for every unit you write, what is the least this program needs. statuspage needs to write one file, and its user owns exactly that file.

`systemctl show statuspage -p After` lists `nginx.service` along with `basic.target` and others: systemd adds some ordering of its own to every service.

```quiz
question: "statuspage.service has After=nginx.service but no Wants=. nginx is stopped. You start statuspage. What happens?"
choices:
  - text: "statuspage starts, and nginx stays stopped"
    correct: true
    why: "After= only orders two units that are both starting; it never starts nginx itself."
  - text: "nginx starts first, then statuspage"
    why: "That needs Wants= or Requires= as well as After=."
  - text: "statuspage refuses to start"
    why: "Only a failed Requires= dependency stops it from starting; After= never does."
```

## Part 2 — When the service dies

### The idea

Programs crash: a bug, a full disk, an administrator's careless `kill`. Without supervision a crashed daemon stays dead until a person notices. systemd is the parent of every service, so the kernel tells it the moment the main process ends. `Restart=` says what to do then.

systemd also keeps what is known about a crash for the administrator. The status and journal lines you read below are that record.

<details class="deeper"><summary>Going deeper: "process babysitting"</summary>

Restarting services was part of the plan from the start. The post that announced systemd called it "process babysitting": watch services, restart them when they stop, and keep what is known about a crash for the administrator ([Poettering, 2010](https://0pointer.de/blog/projects/systemd.html)).

</details>

### How Restart= decides

systemd sorts every ending into clean and unclean. A clean ending is exit code 0, or one of the signals `SIGHUP`, `SIGINT`, `SIGTERM` and `SIGPIPE`; for most services that is what a normal stop looks like. Anything else is a failure (systemd.service(5), `Restart=`):

| The main process… | `no` (the default) | `on-failure` | `always` |
|---|---|---|---|
| exits with code 0 | – | – | restart |
| exits with another code | – | restart | restart |
| is killed by an unclean signal such as `SIGKILL` | – | restart | restart |
| hits a start or stop timeout | – | restart | restart |

`RestartSec=` is the pause before the restart (default 100 ms). systemd counts restarts in the unit's `NRestarts` property. A `systemctl stop` is never a failure, so the service stays stopped when you mean it.

Read the table as a question about intent. A program that ends cleanly was probably finished or was told to go; one that ends any other way probably wasn't. The middle column restarts only the second kind, and the manual page recommends it for long-running services, to recover from errors automatically ([systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html)).

What does it cost? A restart treats the symptom. A service that crashes every few hours and comes back in two seconds looks healthy to anyone who only checks whether it is up, and whatever it held in memory is lost each time. So treat the restart counter as a warning light, and look in the journal for why it moved.

```show
title: "kill -9, and Restart=on-failure"
text: "Step through Task 2: statuspage's main process killed, systemd waiting RestartSec=2, and the restart. The grid is the unit over time; the terminal is what you saw."
simplifies: "Output from this lab's run, trimmed to the Active and Main PID lines and the journal's four lines, which lose their date. The sleep child systemd also ends is left out."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-units-unit-files, systemctl and journalctl on srv1 (this lab's run)"}
  - type: lanes
    lanes: [{active: "state (Active)"}, {pid: main process}]
    slots: [{before: before}, {kill: "16:34:06 kill -9"}, {wait: "wait 2 s (RestartSec)"}, {back: "16:34:08 started"}]
start:
  pins: {now: before}
  mark: {active.before: {text: active (running), tone: ok}, pid.before: {text: "482", tone: info}}
simulate:
  - caption: "You send the kill signal (SIGKILL) to the main process, 482. A process can't catch it: the kernel ends it at once and tells its parent, systemd."
    run:
      cmd: kill -9 $(systemctl show -p MainPID --value statuspage)
      out: ""
    pins: {now: kill}
    mark: {pid.kill: {text: "482 killed (KILL)", tone: bad}}
  - caption: "Half a second later: signal 9 is an unclean ending, so Restart=on-failure says restart. systemd is waiting out RestartSec=2."
    run:
      cmd: systemctl status statuspage | head -5
      out: |2
             Active: activating (auto-restart) (Result: signal) since Tue 2026-12-15 16:34:06 UTC; 505ms ago
           Main PID: 482 (code=killed, signal=KILL)
      hl: {"activating (auto-restart)": warn, "signal=KILL": bad}
    pins: {now: wait}
    mark: {active.wait: {text: "waiting to restart", tone: warn}}
  - caption: "Two seconds after the kill, systemd starts the unit again with a new process, 525."
    run:
      cmd: sleep 3; systemctl status statuspage | head -5
      out: |2
             Active: active (running) since Tue 2026-12-15 16:34:08 UTC; 1s ago
           Main PID: 525 (statuspage)
      hl: {"active (running)": ok, "525": ok}
    pins: {now: back}
    mark: {active.back: {text: active (running), tone: ok}, pid.back: {text: "525", tone: ok}}
  - caption: "The journal tells it in order, with the restart counter at 1. With plain kill, the end request (SIGTERM, a clean ending), on-failure would have left it stopped."
    run:
      cmd: journalctl -u statuspage -n 5
      out: |
        16:34:06 srv1 systemd[1]: statuspage.service: Main process exited, code=killed, status=9/KILL
        16:34:06 srv1 systemd[1]: statuspage.service: Failed with result 'signal'.
        16:34:08 srv1 systemd[1]: statuspage.service: Scheduled restart job, restart counter is at 1.
        16:34:08 srv1 systemd[1]: Started statuspage.service - srv1 status page writer.
      hl: {"restart counter is at 1": ok}
```

**Predict.** Within a second of the `kill -9`, what will the `Active:` line say?

**Task 2.** Kill statuspage's main process with `SIGKILL`, look at once, then again after it has had time to come back:

| Line | What it does |
|---|---|
| `kill -9 $(systemctl show -p MainPID --value statuspage)` | asks systemd for the main PID (`-p MainPID`, value only with `--value`) and sends that process signal 9, `SIGKILL` |
| `systemctl status statuspage \| head -5` | the status, cut to its first 5 lines |
| `sleep 3` | waits 3 seconds, longer than `RestartSec=2` |
| `systemctl show statuspage -p NRestarts -p MainPID` | prints those two properties |
| `journalctl -u statuspage -n 5` | the last 5 (`-n 5`) journal lines of this unit (`-u`) (journalctl(1)) |

```bash on:srv1
kill -9 $(systemctl show -p MainPID --value statuspage)
systemctl status statuspage | head -5
sleep 3
systemctl status statuspage | head -5
systemctl show statuspage -p NRestarts -p MainPID
journalctl -u statuspage -n 5
```

### What happened

```text
     Active: activating (auto-restart) (Result: signal) since Tue 2026-12-15 16:34:06 UTC; 505ms ago
   Main PID: 482 (code=killed, signal=KILL)
```

```text
     Active: active (running) since Tue 2026-12-15 16:34:08 UTC; 1s ago
   Main PID: 525 (statuspage)
```

```text
Dec 15 16:34:06 srv1 systemd[1]: statuspage.service: Main process exited, code=killed, status=9/KILL
Dec 15 16:34:06 srv1 systemd[1]: statuspage.service: Failed with result 'signal'.
Dec 15 16:34:08 srv1 systemd[1]: statuspage.service: Scheduled restart job, restart counter is at 1.
Dec 15 16:34:08 srv1 systemd[1]: Started statuspage.service - srv1 status page writer.
```

The first look, half a second after the kill, shows `activating (auto-restart)`, with the result `signal`, and the old main PID 482 marked as killed by `KILL`. systemd had already decided to restart it and was waiting out `RestartSec=`.

You killed only the script, not the sleep command it had started. Left alone, that child would have been adopted by process 1, still running and hard to trace. systemd ends it too, because both sit in the service's control group. Poettering made a point of this in his administrators' series: earlier tools depended on each daemon to clean up after itself, and a daemon you have to kill is usually one that isn't cooperating ([Poettering, November 2010](https://0pointer.de/blog/projects/systemd-for-admins-4.html)).

The journal times tell the same story: killed at 16:34:06, started again at 16:34:08, two seconds later, as `RestartSec=2` asked. The second look shows a new main process, 525, and `NRestarts=1`. The page on `ws1` now names that new process.

With `kill` alone (`SIGTERM`, a clean signal), `on-failure` would have left it stopped.

### Try it in the Experiments tab

In the **Viewer**'s **Experiments** tab, each **▶ Run** starts a small service on `srv1` as its own unit, `pyite-flaky`, whose main process ends one second after it starts. You set **Restart=**, how the process ends and **RestartSec=**; the chart shows its active state and `NRestarts` each second. Run it as Task 2 left statuspage (`on-failure`, `SIGKILL`, 2 s) and pin the run. Then let it exit with code 0, first with `on-failure`, then with `always`. Last, set **RestartSec=** to 0. Why does systemd stop restarting it? Look up `StartLimitBurst=` in systemd.unit(5).

```quiz
question: "statuspage has Restart=on-failure. You run systemctl stop statuspage. What happens next?"
choices:
  - text: "It stays stopped"
    correct: true
    why: "A stop you ask for is never a failure, so Restart= doesn't act."
  - text: "systemd restarts it after RestartSec="
    why: "Restart= reacts to the process ending on its own, not to a requested stop."
  - text: "It restarts only with Restart=always"
    why: "Not even always restarts a unit you stopped with systemctl."
```

## Part 3 — Changing a packaged unit with a drop-in

### The idea

nginx's unit file has no `Restart=`, so a crashed nginx stays down. You could edit `/usr/lib/systemd/system/nginx.service`, but the next nginx package upgrade would overwrite it and silently undo your fix. You could copy the whole file to `/etc`, but then you'd miss every improvement Debian makes to it later.

This is an old tug-of-war: the distribution wants to improve its files, and you want to keep your changes. A drop-in settles it: the packaged file stays the main one, and your lines are laid over it.

<details class="deeper"><summary>Going deeper: before drop-ins</summary>

In October 2012 the recipe for changing a packaged unit was still to write a file of your own in the administrator's directory whose first line pulled in the packaged one, followed by the settings you wanted to change ([Poettering, 2012](https://0pointer.de/blog/projects/resources.html)).

</details>

### How drop-ins work

A **drop-in** is a small file that adds to or overrides a few keys of a unit. For a unit `nginx.service`, systemd reads every `*.conf` file in a directory named `nginx.service.d`. It reads them in alphabetical order, after the unit file itself, and a later value wins (systemd.unit(5)). The packaged file stays untouched; yours lives in `/etc/systemd/system/nginx.service.d/`.

The manual page is honest about the trade. With a full copy you control everything and get none of the vendor's later improvements. With a drop-in you get the improvements automatically, but a future one might not fit with your change ([systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html), Example 2). Small drop-ins keep that risk small, because there is less for an update to clash with.

`systemctl edit nginx` makes that directory for you (systemctl(1), `edit`):

- It opens a text editor (the one `$EDITOR` names, if it is set) on a file called `override.conf`.
- It runs a daemon reload when you save.
- `--drop-in=restart` names the file `restart.conf` instead.
- `--stdin` reads the content from standard input instead of an editor, so you can paste it.

```show
title: "How systemd builds nginx's settings from two files"
text: "Step through Task 3: Restart before and after the drop-in, and how status and systemd-delta show the two files."
simplifies: "Output from this lab's run, trimmed: the three lines systemctl edit reads are in Task 3; systemctl cat's output and systemd-delta's other lines are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-units-unit-files, Task 3 on srv1 (this lab's run)"}
simulate:
  - caption: "Debian's file in /usr/lib has no Restart= key, so systemd uses the default, no: a crashed nginx stays down."
    run:
      cmd: systemctl show nginx -p Restart
      out: "Restart=no"
      hl: {"Restart=no": warn}
  - caption: "systemctl edit writes your three lines into a small extra file of your own, a drop-in, in /etc. It reloads systemd for you."
    run:
      cmd: systemctl edit --stdin --drop-in=restart nginx
      out: "Successfully installed edited file '/etc/systemd/system/nginx.service.d/restart.conf'."
      hl: {"restart.conf": ok}
  - caption: "systemd reads the unit file first, then each .conf file in nginx.service.d. A later value wins: Restart is now on-failure, and DropInPaths names your file."
    run:
      cmd: systemctl show nginx -p Restart -p DropInPaths
      out: |
        Restart=on-failure
        DropInPaths=/etc/systemd/system/nginx.service.d/restart.conf
      hl: {"Restart=on-failure": ok}
  - caption: "status gets a Drop-In: line. Loaded: still names Debian's file: it is untouched, so a package upgrade can replace it, and your drop-in still applies on top."
    run:
      cmd: systemctl status nginx | head -5
      out: |
        ● nginx.service - A high performance web server and a reverse proxy server
             Loaded: loaded (/usr/lib/systemd/system/nginx.service; enabled; preset: enabled)
            Drop-In: /etc/systemd/system/nginx.service.d
                     └─restart.conf
      hl: {"restart.conf": ok}
  - caption: "systemd-delta lists every unit that a drop-in extends. Debian extends rc-local.service the same way."
    run:
      cmd: systemd-delta --type=extended
      out: |
        [EXTENDED]   /etc/systemd/system/nginx.service → /etc/systemd/system/nginx.service.d/restart.conf
      hl: {"nginx.service.d/restart.conf": ok}
```

**Predict.** After the drop-in, `systemctl status nginx` gets one more line. What will it show?

**Task 3.** Give nginx `Restart=on-failure` with a drop-in named `restart`, and look at the result three ways:

| Line | What it does |
|---|---|
| `systemctl show nginx -p Restart` | the value before: what systemd uses now |
| `systemctl edit --stdin --drop-in=restart nginx <<'EOF'` … `EOF` | writes the three lines into `restart.conf` and reloads |
| `systemctl show nginx -p Restart -p DropInPaths` | the value after, and the drop-in files systemd read |
| `systemctl status nginx \| head -5` | the first 5 lines of the status |
| `systemctl cat nginx \| tail -6` | the end of the unit as systemd assembles it: the file, then each drop-in |
| `systemd-delta --type=extended` | every unit on the system that a drop-in extends (systemd-delta(1)) |

```bash on:srv1
systemctl show nginx -p Restart
systemctl edit --stdin --drop-in=restart nginx <<'EOF'
[Service]
Restart=on-failure
RestartSec=2
EOF
systemctl show nginx -p Restart -p DropInPaths
systemctl status nginx | head -5
systemctl cat nginx | tail -6
systemd-delta --type=extended
```

### What happened

```text
Restart=no
Successfully installed edited file '/etc/systemd/system/nginx.service.d/restart.conf'.
Restart=on-failure
DropInPaths=/etc/systemd/system/nginx.service.d/restart.conf
```

```text
● nginx.service - A high performance web server and a reverse proxy server
     Loaded: loaded (/usr/lib/systemd/system/nginx.service; enabled; preset: enabled)
    Drop-In: /etc/systemd/system/nginx.service.d
             └─restart.conf
```

```text
# /etc/systemd/system/nginx.service.d/restart.conf
[Service]
Restart=on-failure
RestartSec=2
```

```text
[EXTENDED]   /etc/systemd/system/nginx.service → /etc/systemd/system/nginx.service.d/restart.conf
[EXTENDED]   /usr/lib/systemd/system/rc-local.service → /usr/lib/systemd/system/rc-local.service.d/debian.conf
...
```

`Restart` went from `no` to `on-failure`, and `DropInPaths` names your file. No daemon reload was needed: `systemctl edit` did it.

The status has the new `Drop-In:` line, with your file under it. `Loaded:` still names the packaged file in `/usr/lib`: Debian's file is untouched.

`systemctl cat` prints the unit file and then each drop-in, each under a comment with its path. That is the quickest way to see what systemd really uses.

`systemd-delta` lists every place a file overrides or extends another across the whole system. Debian itself extends a few units the same way, such as `rc-local.service`.

If you `kill -9` nginx's main process now, it comes back after two seconds, as statuspage did.

```quiz
question: "Why put Restart=on-failure in a drop-in instead of editing /usr/lib/systemd/system/nginx.service?"
choices:
  - text: "The next nginx package upgrade would overwrite the edited file and lose the change"
    correct: true
    why: "Packages own /usr/lib; the drop-in in /etc belongs to you and is merged on top."
  - text: "systemd ignores changes to files in /usr/lib"
    why: "It reads them fine after a daemon reload; the problem is the package replacing them."
  - text: "A drop-in takes effect without a daemon reload"
    why: "Every change needs a reload; systemctl edit just runs it for you."
```

## Summary

- A unit file states facts in sections: what the unit is, how its program runs, and what enabling links it into.
- systemd works from its own copy of the unit files. A change has no effect until you run a daemon reload.
- A requirement says which other unit should run too; an ordering says which one goes first. Neither implies the other.
- The service type decides when a service counts as started, and units ordered after it wait for that moment.
- You wrote a unit for the status page program that runs it as its own user. Without that line it would have run as root, and nothing would have warned you.
- You killed the program with SIGKILL, and systemd started it again two seconds later with a new process number.
- With on-failure, a service restarts after an unclean end only. A clean exit, or a stop you asked for, leaves it stopped.
- A drop-in lays a few settings over a packaged unit, so nginx got a restart policy and Debian's file stayed as it was.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Section | A named part of a unit file, holding lines of key and value | A unit file is text in sections |
| Daemon reload | The step that makes systemd read all unit files again | systemd reads unit files once |
| Requirement dependency | A rule that starts another unit along with this one (Wants=, Requires=) | Two kinds of dependency |
| Ordering dependency | A rule about which unit starts first (After=, Before=) | Two kinds of dependency |
| Service type | The event that counts as "started" for a service (Type=) | Part 1 |
| Clean ending | Exit code 0, or one of four ordinary ending signals | Part 2 |
| Restart policy | What systemd does when the main process ends (Restart=) | Part 2 |
| Drop-in | A small file that adds to or overrides a few keys of a unit | Part 3 |

## Verify

```console
labctl check systemd-units-unit-files
```

The **Checks** panel runs the same checks.

## Security lens

- A service without `User=` runs as root. If it has a bug an attacker can reach, they get root. `systemctl show -p User nginx statuspage` and `ps -eo user,cmd` show who runs what.
- Drop-ins change a unit without changing its file, so a quick look at the file misses them. An attacker can add `ExecStartPre=` with their own command in a drop-in. `systemd-delta` and `systemctl cat` show every one.
- `Restart=` keeps a service up, and keeps an attacker's planted service up too. A unit you didn't write that restarts itself after every kill is a reason to look closer.
- The defense: only root may write `/etc/systemd/system`. systemd.exec(5) has many more sandboxing keys (`ProtectSystem=`, `NoNewPrivileges=`); `systemd-analyze security statuspage` rates a unit's exposure.

## Further consideration

1. statuspage writes a page nginx serves. Should it say `Requires=nginx.service` instead of `Wants=`? What would happen to the page writer when someone restarts nginx?
2. `Restart=always` with `RestartSec=100ms` on a program that crashes at once would restart it many times a second. What does systemd do about that, and where in systemd.unit(5) is it set?

## Reference

- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): sections, `Description=`, `Wants=`, `Requires=`, `After=`, ordering against requirement dependencies, drop-in directories, `WantedBy=` (Concepts, Parts 1 and 3)
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): `Type=` (simple, exec, forking, oneshot), `ExecStart=`, `Restart=` and its table, clean signals, `RestartSec=` (Parts 1 and 2)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `User=` and the sandboxing keys (Part 1, Security lens)
- [systemd-system.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd-system.conf.html): `DefaultStartLimitIntervalSec=` 10 s and `DefaultStartLimitBurst=` 5, the start limit restarts count against (Experiments tab)
- [systemd.kill(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html): `KillMode=control-group`, the default, ends every process of the unit (Part 2 card)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `daemon-reload`, `edit` with `--drop-in=` and `--stdin`, `cat`, `show` with `-p` and `--value` (Concepts, Parts 2 and 3)
- [systemd-delta(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-delta.html): overridden and extended files (Part 3)
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-u` one unit's lines, `-n` the last lines (Part 2)
- [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html): `-C` select by command name, `-o` choose columns (Part 1)
- [bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html): "Here Documents", and a quoted delimiter turning off expansion (Part 1)
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): `SIGKILL` can't be caught or ignored; `SIGCHLD` tells a parent its child ended (Part 2)
- Lennart Poettering, ["Rethinking PID 1"](https://0pointer.de/blog/projects/systemd.html), blog post, 30 April 2010: what was wrong with shell scripts at boot, why the unit file syntax was borrowed, independent ordering and requirement, "process babysitting" (Introduction, Concepts, Part 2)
- Lennart Poettering, ["systemd for Administrators, Part IV: Killing Services"](https://0pointer.de/blog/projects/systemd-for-admins-4.html), blog post, 19 November 2010: child processes left behind when only the main process is killed (Part 2)
- Lennart Poettering, ["systemd for Administrators, Part XVIII: Managing Resources"](https://0pointer.de/blog/projects/resources.html), blog post, 24 October 2012: the older way to change a packaged unit, a file that includes it (Part 3)
- [systemd.syntax(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.syntax.html): where the file format comes from (Introduction)
- Measured on this lab's `srv1` (systemd 257.13): every output above, including the daemon-reload warning and `systemctl edit --stdin`
