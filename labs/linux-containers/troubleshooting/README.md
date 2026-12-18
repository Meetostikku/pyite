# Container troubleshooting

## Before you start

- `containers-podman`: `podman run`, `ps`, `logs`, `exec` and `inspect`; images and registries; volumes and bind mounts, also rootless; Quadlet files and `systemctl --user`.
- `systemd-troubleshooting`: reading `systemctl status` and a unit's journal, one question at a time.

## Scenario

You look after `srv1`, the office's container server on the office's local area network (LAN). It runs three small apps in containers. Each comes from an image the office keeps in `reg1`, the lab registry. Three tickets are waiting:

1. **Ticket 1, the shop team:** "Orders stopped reaching the warehouse after last week's change on srv1. We restarted `orders-sync.service`; it didn't help."
2. **Ticket 2, everyone:** "Nobody can open the new status page at `http://192.168.1.10:8080` from their desks. The service on srv1 says it is running."
3. **Ticket 3, the finance team:** "The orders report export runs as the user `deploy`, rootless. Since its folder was moved to `/home/deploy/exports` on Monday, no report has shown up there. Its service is running."

Every app and image in this lab was made for the lab: short shell scripts on alpine 3.20. Their sources and Containerfiles are in `/opt/office`. The services are Quadlet files: two of root's in `/etc/containers/systemd`, and one of `deploy`'s in `/home/deploy/.config/containers/systemd`.

Your job: fix each ticket at its cause, in the file the service is built from, so that it stays fixed after a restart. Don't rebuild the images.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd, Podman 5.4) | the container server you administer | `eth1` `192.168.1.10/24` |
| `reg1` | Linux (Debian 13, docker-registry) | the lab registry on port 5000; also the host you test from, like a user's desk on the LAN | `eth1` `192.168.1.30/24` |

> **What's real here.** systemd, Podman, Quadlet and the registry are the real Debian 13 packages, and every command works as it would on a real server. What differs is where it all runs. PYITE runs every lab node as a container inside one virtual machine (VM) on your computer, and the nodes share that VM's Linux kernel. So `srv1` and `reg1` are containers themselves, and every container in this lab runs nested: a container inside a lab node, on the VM's kernel.
>
> - Namespaces nest. Root's containers on `srv1` use netavark's bridge `podman0` (10.88.0.0/16), which lives in `srv1`'s own network namespace, not the VM's. `deploy`'s rootless containers use pasta for their network instead.
> - Every PYITE lab node runs as a privileged container. That gives `srv1` the rights to make namespaces, mounts and control groups for the containers inside it.
> - `reg1` doubles as "a user's desk". It is the other host on the LAN, so a request from it travels the way a user's would.
>
> **No internet.** `srv1` has no route to the internet. Alpine 3.20, the base image, is stored as an archive inside PYITE's lab image, and `reg1` loads it into its registry at start. When the lab starts, `srv1` builds the office's images from the sources in `/opt/office`, pushes them to `reg1:5000/office`, and the services pull them from there. `reg1` serves plain Hypertext Transfer Protocol (HTTP), so `/etc/containers/registries.conf.d/50-reg1.conf` marks it `insecure`. No command in this lab pulls from the internet.
>
> **On a real server** Podman runs straight on the machine's own kernel, and systemd is the machine's real process 1. Images come from a public registry or a company mirror, normally over an encrypted connection. The tickets, the commands and how to read their output are the same.

## Concepts for this lab

**The plain idea.** A container that misbehaves is a process on the host, wrapped in a few extra layers:

- a **service** that starts it;
- the **options** Podman gave it;
- the **image** it came from;
- the **network namespace** it answers in;
- the **files** it can see.

Each layer has its own tool, and each tool shows only its own layer. The method below walks the layers in order. That way, the first odd thing you see isn't mistaken for the cause.

### A triage method for a container ticket

1. **Restate the ticket as a question about one layer.**
   - "It won't stay up" is a question about the container's start and its exit.
   - "Nobody can open it" is a question about the path of a request, from the user's host to the process.
   - "Its files never appear" is a question about storage: which folder, seen from where, by whom.
2. **Take the first look, in about a minute.** Run the same commands every time: for root's containers, and, as the user, for a rootless one:

| Command | What it answers |
|---|---|
| `systemctl status UNIT` | is the service running, since when, how did its last run end, and its last journal lines |
| `journalctl -u UNIT --since -10min` | everything the service and its container wrote, with the start and stop messages around it |
| `podman ps -a` | every container, running or not, with its status (`Up`, `Exited (CODE)`) and its published ports |
| `podman logs NAME` | what the process in the container wrote to its standard output and standard error |
| `podman inspect NAME` | everything Podman gave the container: command, environment, user, mounts, ports, state and exit code |
| `ss -tlnp` | which programs listen on which Transmission Control Protocol (TCP) ports on the host |

3. **Narrow to one thing:** one container, one setting, one hop, one folder.
4. **Ask where that setting came from.** A container's command, environment, user, mounts and ports each come from one of three places: the image, the Quadlet file (which becomes a `podman run` command line), or a file it reads at start. `podman inspect` shows the result, not where it came from. So compare it with the image (`podman image inspect IMAGE`) and with the unit (`systemctl cat UNIT`).
5. **Compare with a known-good state.** Run the same test from the host itself and from another host. Look at the same folder from the host and from inside the container. Run the same image by hand.
6. **Change one thing, at the cause, in the place that persists.** A container started with `podman run` by hand is gone at the next restart; the Quadlet file isn't. After editing one, run `systemctl daemon-reload` (or `systemctl --user daemon-reload` as the user) and restart the service.
7. **Prove it from the user's side.** For anything that comes and goes, watch it for longer than one cycle.

```show
title: "Triage: from a ticket to one layer to one cause"
text: "Step through the method: restate, first look, narrow, ask where it came from, fix and prove."
simplifies: "One ticket, one cause, one layer. A real ticket can cross two layers; work them one at a time."
stage:
  nodes:
    ticket: {at: [40, 150], icon: "🎫", label: "the ticket"}
    svc: {at: [260, 30], icon: "⚙", label: "the service"}
    ctr: {at: [260, 90], icon: "📦", label: "the container"}
    img: {at: [260, 150], icon: "🗂", label: "the image"}
    net: {at: [260, 210], icon: "🔌", label: "the network path"}
    disk: {at: [260, 270], icon: "🖴", label: "the storage"}
    cause: {at: [500, 150], icon: "🔎", label: "one cause"}
  links:
    - ticket-svc
    - ticket-ctr
    - ticket-img
    - ticket-net
    - ticket-disk
    - svc-cause
    - ctr-cause
    - img-cause
    - net-cause
    - disk-cause
tables:
  "the steps":
    columns: [step, what you do]
    rows: []
simulate:
  - caption: "Restate the ticket as a question about one layer. The user's words hold the clue: 'won't stay up', 'can't open it', 'never appears'."
    tables: {"the steps": {set: [["restate", "which layer does the symptom point at?"]]}}
  - caption: "The first look checks every layer in about a minute, so a second problem can't hide behind the first."
    send: [{from: ticket, to: svc, label: "systemctl status"}, {from: ticket, to: ctr, label: "podman ps -a"}, {from: ticket, to: img, label: "image inspect"}, {from: ticket, to: net, label: "ss, curl"}, {from: ticket, to: disk, label: "ls -ln"}]
    tables: {"the steps": {set: [["first look", "systemctl status, journalctl -u, podman ps -a, podman logs, podman inspect, ss"]]}}
  - caption: "One layer stands out. Narrow it to one setting, and ask where it came from: the image, the Quadlet file, or a file read at start."
    send: [{from: ctr, to: cause, label: "narrow down", color: "#1c7ed6"}]
    tables: {"the steps": {set: [["narrow, ask where from", "podman inspect against image inspect and systemctl cat"]]}}
  - caption: "Change one thing in the Quadlet file, reload, restart, and prove it the way the user sees it."
    tables: {"the steps": {set: [["fix and prove", "edit, daemon-reload, restart; the user's own test"]]}}
```

### What a container's exit code says

A container's main process ends with an exit code, like any program, and Podman keeps it. `podman ps -a` shows it as `Exited (CODE)`, and `podman inspect NAME --format '{{.State.ExitCode}}'` prints it.

A few codes come from Podman itself, not from the program (podman-run(1), "Exit Status"):

| Code | Who chose it | Meaning |
|---|---|---|
| 125 | Podman | Podman itself failed: a bad option, an image it couldn't pull |
| 126 | Podman | the command was found but couldn't be run (not executable, for example) |
| 127 | Podman | the command wasn't found in the container |
| anything else | the program | the program's own exit code: its messages, in `podman logs`, say why |

These two runs, captured on `srv1` with the plain alpine image, show the difference. In each, `echo "exit code: $?"` prints the exit code of the `podman run` before it. The first program exits with its own code, 3. The second command doesn't exist in the image:

```console
$ podman run --rm reg1:5000/library/alpine:3.20 sh -c "echo the program ends with its own code; exit 3"; echo "exit code: $?"
the program ends with its own code
exit code: 3
$ podman run --rm reg1:5000/library/alpine:3.20 no-such-command; echo "exit code: $?"
Error: crun: executable file `no-such-command` not found in $PATH: No such file or directory: OCI runtime attempted to invoke a command that was not found
exit code: 127
```

The first run printed the program's own line, and its code 3 came through unchanged. In the second, the error comes from `crun`, the runtime that starts containers for Podman, before any program ran. Podman reported that with its own code, 127.

A Quadlet service usually runs its container with `--rm`, so the container is removed when it ends, and `podman ps -a` may show nothing. Its output still went to the journal: `journalctl -u UNIT` has it, between systemd's start and stop lines.

### Restart=, and a service that gives up

`Restart=on-failure` in a `[Service]` section tells systemd to start the service again when its main process ends with a code other than 0 (systemd.service(5)).

It doesn't do that forever. By default, a unit may start at most 5 times in 10 seconds (`DefaultStartLimitBurst=5`, `DefaultStartLimitIntervalSec=10s`, systemd-system.conf(5)). After that, systemd logs "Start request repeated too quickly" and leaves the unit `failed`. Until the interval has passed, a `systemctl start` is refused too (systemd.unit(5), `StartLimitIntervalSec=`). `systemctl reset-failed UNIT` clears the count.

### Where a container's settings come from

An image carries defaults for its containers:

- the command (`Cmd`, `Entrypoint`);
- the environment (`Env`);
- the user (`User`);
- the working directory;
- the ports it uses (`ExposedPorts`, which is documentation only).

The `podman run` options override or add to those defaults. A Quadlet file is a short way to write those options: the Quadlet generator turns each `.container` file into a `.service` unit with a `podman run` line in `ExecStart=` (podman-systemd.unit(5)). So for any setting, three places can hold it:

| Where | How you read it |
|---|---|
| the image | `podman image inspect IMAGE` (the `Config` part), and the Containerfile if you have it |
| the Quadlet file, and the unit it became | the file itself, and `systemctl cat UNIT` for the generated `podman run` line |
| a file or folder the container reads at start | the paths in the unit, and `podman inspect NAME` for the mounts |

`podman inspect NAME` shows what the running container actually got, with all three merged. When the container is gone, the unit's `ExecStart=` line and the image are what's left to read.

### Ports: one request, four places it can stop

**The plain idea.** A process in a container listens inside the container's own network namespace, on the container's own addresses. Nobody on the LAN can reach those directly. To let them in, Podman **publishes** the port: it maps a port on the host to the port in the container.

**How you write it.** `-p`, or Quadlet's `PublishPort=`, takes `[[ip:][hostPort]:]containerPort` (podman-run(1), `--publish`). The parts in square brackets are optional:

| Part | What it sets |
|---|---|
| `ip` | which of the host's addresses the mapping answers on; with no address, it answers on all of them |
| `hostPort` | the port on the host that users connect to |
| `containerPort` | the port the process listens on inside the container |

For a web page served over the Hypertext Transfer Protocol (HTTP), `hostPort` is the number in the user's address, like `:8080`.

**What does the work.** For root's containers, netavark writes each mapping as Network Address Translation (NAT) rules in the nftables table `inet netavark`. NAT here means rewriting a packet's destination from the host's address and port to the container's. `EXPOSE` in a Containerfile publishes nothing by itself.

A request from a user's desk can stop at any of four places, and each has its own test:

| Place | Test |
|---|---|
| the network between the user and the host | `ping` and `curl -v` from the user's host |
| the host's address and port | `ss -tlnp` on the host, `podman port NAME`, the `PORTS` column of `podman ps` |
| the mapping into the container | `podman inspect NAME` (`HostConfig.PortBindings`), `nft list table inet netavark` |
| the process in the container | `podman exec NAME netstat -tln` (busybox), and a request from inside the container |

Run the same request from the user's host and from the server itself, and compare. A request that works from one place and not the other has stopped somewhere between the two.

### Rootless containers: two numbers for one user

**The plain idea.** A rootless container gives a normal user their own set of user identifiers (UIDs), like a stage on which the actor can play the king. Inside, a process may be "root" or any other user. Outside, on the host, each of those is some other, harmless UID.

**The map.** The container runs in a *user namespace*. UIDs inside it are mapped to other UIDs on the host, through `/proc/PID/uid_map`. Each line reads "first UID inside, first UID outside, how many" (user_namespaces(7)).

For `deploy` on `srv1`, UID 1000 has the range 100000–165535 in `/etc/subuid`. Here is the map, read inside a test container `demo` that `deploy` started from alpine with `sleep 300`:

```console
$ podman exec demo cat /proc/self/uid_map
         0       1000          1
         1     100000      65536
```

Read it line by line:

- Root (0) inside is `deploy` (1000) outside: one UID.
- UID 1 inside is 100000 outside, and so on for 65536 UIDs. In general, UID *N* inside, from 1 up, is 100000 + *N* − 1 outside.

**One file, two owners.** The kernel checks file permissions with the host's UIDs. So a file has one owner on disk, but shows two owners depending on who looks. `ls -ln` on the host shows the host's UID. Inside the container, the same file shows the mapped one, or 65534 (`nobody`) for a UID outside the map.

`podman top NAME user huser` prints both for a running container's processes: `USER` inside, `HUSER` on the host. Captured on `srv1`, for the same `demo` container, which runs as root inside:

```console
$ podman top demo user huser pid args
USER        HUSER       PID         COMMAND
root        1000        1           sleep 300
```

`sleep 300` is process 1 in the container. It is `root` inside and UID 1000, `deploy`, on the host: the first line of the map.

A write to a mounted folder can fail for several reasons, and each leaves a different trace:

| Cause | Where you see it |
|---|---|
| the mount is read-only | `ro` in the mount's options: `podman inspect NAME --format '{{json .Mounts}}'` |
| the folder's permission bits don't allow it | `ls -ld FOLDER` on the host |
| the process isn't the owner, as the kernel sees it | the process's host UID (`podman top NAME huser`) against the folder's owner (`ls -ln`) |
| the path inside isn't the mounted folder at all | the mount's `Destination` against the path the app writes |

## How to work a ticket

<!-- leak-ok: reset-failed -->

For each ticket:

1. write the symptom down as a question;
2. take the first look;
3. narrow down;
4. find where the setting came from;
5. fix it in the Quadlet file, reload, restart;
6. confirm it the way the users will see it.

Keep a note of each command and what it told you. It is the start of the ticket's answer.

**Working as `deploy`.** `deploy`'s containers and user services are only visible as `deploy`. From a root shell, `runuser -u deploy -- env XDG_RUNTIME_DIR=/run/user/1000 bash` gives you a shell as `deploy`:

| Part | What it does |
|---|---|
| `runuser -u deploy` | runs a command as `deploy`, without a login (root only, runuser(1)) |
| `--` | ends `runuser`'s own options; everything after it is the command |
| `env XDG_RUNTIME_DIR=/run/user/1000` | sets the variable that tells `systemctl --user` and Podman where `deploy`'s user manager and runtime files are |
| `bash` | the shell to start; `exit` takes you back to root |

From root, without switching, `systemctl --user -M deploy@ status UNIT` also works.

**The Tests panel** has four helpers: **srv1's containers**, **deploy's containers**, **Open the status page from reg1** and **What is in the export folder**.

## Part 1 — Ticket 1: the orders don't reach the warehouse

Start where the users point: the service they restarted. `--no-pager` prints the status straight to the terminal:

```bash on:srv1
systemctl status orders-sync.service --no-pager
```

Questions to answer before you change anything:

- Is the service running, and how did its last run end: an exit code, a signal, a start request repeated too quickly?
- Does a container named `orders-sync` exist (`podman ps -a`)? If it is gone, where did its output go? `journalctl -u orders-sync.service` holds it, between systemd's lines.
- Did Podman fail to start the container (codes 125–127), or did the program start and stop on its own? What did the program say last?
- What does the program need to run? Its source and its Containerfile are in `/opt/office/orders-sync`; `podman image inspect reg1:5000/office/orders-sync:1.0` shows what the image itself sets.
- What does the service give the container? Read the Quadlet file, and the `podman run` line it became (`systemctl cat orders-sync.service`).
- Does the image behave the same when you run it by hand? `podman run -d --name try IMAGE`, then `podman logs try` and `podman rm -f try`. Try your idea of the cause the same way before you change the service.

```show
title: "Following a container that won't stay up"
text: "Step through the questions that lead from a failed service to the setting behind it."
simplifies: "One container, one start; the pull, the network setup and conmon, which watches the container, are left out."
stage:
  nodes:
    unit: {at: [40, 130], icon: "⚙", label: "the service"}
    run: {at: [230, 130], icon: "▶", label: "podman run"}
    proc: {at: [420, 130], icon: "📦", label: "the process"}
    img: {at: [230, 20], icon: "🗂", label: "the image"}
    qfile: {at: [40, 20], icon: "📄", label: "the Quadlet file"}
    journal: {at: [420, 250], icon: "📜", label: "the journal"}
  links:
    - qfile-unit
    - unit-run
    - img-run
    - run-proc
    - proc-journal
tables:
  "evidence":
    columns: [question, command]
    rows: []
simulate:
  - caption: "systemd starts the service. Its ExecStart= is a podman run line the Quadlet generator wrote from the .container file."
    send: [{from: qfile, to: unit, label: "generator"}, {from: unit, to: run, label: "ExecStart"}]
    tables: {"evidence": {set: [["what does it run?", "systemctl cat UNIT"]]}}
  - caption: "Podman merges the image's defaults with the run line's options, and starts the process with the result."
    send: [{from: img, to: run, label: "Cmd, Env, User"}, {from: run, to: proc, label: "start"}]
    tables: {"evidence": {set: [["what did it get?", "podman inspect NAME, podman image inspect IMAGE"]]}}
  - caption: "The process writes to standard output and error, and the journal keeps it, even after the container is removed."
    send: [{from: proc, to: journal, label: "its messages"}]
    tables: {"evidence": {set: [["what did it say?", "journalctl -u UNIT, podman logs NAME"]]}}
  - caption: "The process ends. Its exit code says who stopped it: 125-127 is Podman, anything else is the program. With Restart=on-failure, systemd tries again, up to its start limit."
    send: [{path: [proc, run, unit], label: "exit code", color: "#c92a2a"}]
    tables: {"evidence": {set: [["how did it end?", "systemctl status UNIT, podman ps -a"]]}}
  - caption: "With the four answers in the table, you know what the service ran, what the container got, what it said and how it ended. That is enough to pick the one layer, and the one setting in it, to look at next."
```

**Task 1.** Make `orders-sync.service` start its container and keep it running, so that it sends its batches again and keeps doing so after a restart of the service, without changing the image.

Confirm as the shop team would see it: the container stays up for longer than a few seconds, and its log shows the batches.

```bash on:srv1
systemctl status orders-sync.service --no-pager
sleep 12; podman ps --filter name=orders-sync; podman logs --tail 3 orders-sync
```

| Part | What it does |
|---|---|
| `sleep 12` | waits 12 seconds, longer than one cycle of the app, so a container that keeps stopping would show it |
| `podman ps --filter name=orders-sync` | lists only running containers whose name matches `orders-sync` |
| `podman logs --tail 3 orders-sync` | prints the last 3 lines the container wrote |

**When it is fixed:** `systemctl status` says `active (running)`. `podman ps` lists `orders-sync` with a status of `Up` for longer than the 12 seconds you waited. The last log lines are `batch N sent` lines, one per cycle, with the number counting up.

## Part 2 — Ticket 2: nobody can open the status page

Start where the users sit. `reg1` is on the same LAN as their desks. `curl -v` prints every step of the request, and `-m 5` gives up after 5 seconds:

```bash on:reg1
curl -v -m 5 http://192.168.1.10:8080/
```

Questions to answer, one hop at a time, from the user inward:

- What does `curl` say: a timeout (nothing answered), "connection refused" (the host answered that nothing listens there), or an answer that isn't the page?
- Is the service running, and its container up (`systemctl status status-page.service`, `podman ps`)? What does its log say about requests?
- What is published, and where? Look at the `PORTS` column of `podman ps`, `podman port status-page`, and `ss -tlnp` on `srv1`.
- What does the same request give from `srv1` itself? `ip -br addr` lists the addresses `srv1` has.
- Does the process in the container listen, and on which port (`podman exec status-page netstat -tln`)?
- Where does the mapping come from? Read the Quadlet file and the `podman run` line it became.

```show
title: "A request's path from a desk into a container"
text: "Step through one HTTP request from reg1 to the process in the container, with the test for each hop."
simplifies: "Root's containers only (netavark's bridge and NAT rules); a rootless container's port goes through pasta instead. The TCP handshake is one arrow."
stage:
  nodes:
    desk: {at: [30, 120], icon: "💻", label: "reg1, a desk"}
    nic: {at: [210, 120], icon: "🔌", label: "srv1 eth1"}
    nat: {at: [380, 120], icon: "↪", label: "netavark NAT"}
    ctr: {at: [550, 120], icon: "📦", label: "the container"}
  links:
    - desk-nic
    - nic-nat
    - nat-ctr
tables:
  "check this hop":
    columns: [hop, how you check it]
    rows: []
simulate:
  - caption: "The user's browser connects to srv1's address and port. curl -v from the user's host shows how far it gets."
    send: [{from: desk, to: nic, label: "TCP to :8080"}]
    tables: {"check this hop": {set: [["the LAN", "ping, curl -v from the user's host"]]}}
  - caption: "srv1 answers on that port only if something is published there. ss and podman port show what is."
    tables: {"check this hop": {set: [["srv1's address and port", "ss -tlnp, podman port NAME, podman ps"]]}}
  - caption: "netavark's NAT rules rewrite the destination to the container's own address and port."
    send: [{from: nic, to: nat, label: "match a rule"}, {from: nat, to: ctr, label: "to 10.88.x.x"}]
    tables: {"check this hop": {set: [["the mapping", "podman inspect NAME (PortBindings), nft list table inet netavark"]]}}
  - caption: "The process in the container answers only if it listens on that port. Test it from inside, and from srv1, and compare with the desk."
    send: [{path: [ctr, nat, nic, desk], label: "HTTP 200", color: "#2b8a3e"}]
    tables: {"check this hop": {set: [["the process", "podman exec NAME netstat -tln; the same request from srv1"]]}}
```

**Task 2.** Make the status page open from the users' desks at `http://192.168.1.10:8080/`, so that it keeps working after a restart of the service.

Confirm from the user's side, with the **Open the status page from reg1** test or by hand. `-s` hides `curl`'s progress meter, so only the page is printed:

```bash on:reg1
curl -s -m 5 http://192.168.1.10:8080/
```

**When it is fixed:** `curl` prints the page at once, with the heading `Office status` in it, instead of an error or a wait.

## Part 3 — Ticket 3: the reports never show up

Start where the users look: the folder. `ls -ln` lists it in long form, with owners as numbers (UIDs) instead of names:

```bash on:srv1
ls -ln /home/deploy/exports
```

Then look at the app as `deploy`, its owner. From the root shell, open a shell as `deploy` (explained under "How to work a ticket"):

```bash on:srv1
runuser -u deploy -- env XDG_RUNTIME_DIR=/run/user/1000 bash
```

In that shell, read the user service and the app's last messages:

```bash on:srv1
systemctl --user status report-export.service --no-pager
podman logs --tail 5 report-export
```

Questions to answer before you change anything:

- Is the app running? What does it say about each report it tries to write?
- Which folder on the host is mounted into the container, at which path, and with which options (`podman inspect report-export --format '{{json .Mounts}}'`)? Is that the path the app writes to?
- Who is the app's process inside the container, and who is it on the host (`podman top report-export user huser`)? Where does that user come from: the image (`podman image inspect`, the Containerfile in `/opt/office/report-export`) or the Quadlet file?
- Who owns the folder on the host, and with which permission bits (`ls -ldn /home/deploy/exports`)? How does the same folder look from inside the container (`podman exec report-export ls -ldn /exports`)?
- Does a write work from the host, as `deploy`? From inside the container? Compare.
- Will your change still hold after a restart of the user service, and the next time the folder is moved or recreated?

```show
title: "One write, two user identifiers"
text: "Step through a write from a rootless container to a host folder, and the identifiers the kernel compares."
simplifies: "Only UIDs are shown; group identifiers are mapped the same way through gid_map. Access control lists and Linux security modules are left out."
stage:
  nodes:
    proc: {at: [40, 130], icon: "📦", label: "the process, UID inside"}
    map: {at: [250, 130], icon: "⇄", label: "uid_map"}
    kernel: {at: [460, 130], icon: "⚙", label: "the kernel's check"}
    dir: {at: [460, 260], icon: "📁", label: "the host folder"}
  links:
    - proc-map
    - map-kernel
    - kernel-dir
tables:
  "what each side sees":
    columns: [question, command]
    rows: []
simulate:
  - caption: "The process runs as some UID inside the container: from the image's USER, or the Quadlet file's User=, or root by default."
    tables: {"what each side sees": {set: [["who is it inside?", "podman top NAME user, podman image inspect IMAGE"]]}}
  - caption: "The user namespace maps it to a host UID through uid_map: 0 inside is deploy, 1 and up is deploy's subordinate range."
    send: [{from: proc, to: map, label: "UID inside"}, {from: map, to: kernel, label: "UID on the host"}]
    tables: {"what each side sees": {set: [["who is it on the host?", "podman top NAME huser"]]}}
  - caption: "The kernel compares the host UID with the folder's owner and permission bits, and the mount's read-only flag."
    send: [{from: kernel, to: dir, label: "open for writing"}]
    tables: {"what each side sees": {set: [["who owns the folder?", "ls -ldn FOLDER on the host; the mount's options in podman inspect"]]}}
  - caption: "The same folder seen from inside shows its owner through the same map, or as 65534 (nobody) when the owner is outside it."
    tables: {"what each side sees": {set: [["how does it look inside?", "podman exec NAME ls -ldn PATH"]]}}
  - caption: "Put the answers side by side: the process's host UID, the folder's owner and permission bits, and the mount's options and path. A write succeeds only when the kernel's check passes for that host UID, through that mount."
```

**Task 3.** Make the report export write its reports into `/home/deploy/exports` again, without running it as root and without opening the folder to every user on `srv1`, so that it keeps working after a restart of the user service.

Confirm as the finance team would see it: a report, a few seconds old, in the folder. `date` prints the time now, so you can compare it with the file's time:

```bash on:srv1
date; ls -ln /home/deploy/exports; cat /home/deploy/exports/orders-report.txt
```

**When it is fixed:** `ls -ln` lists `orders-report.txt` with a time a few seconds before the `date` line. The app writes it every 10 seconds, so run the block again and the time moves on. `cat` prints `orders report` and the date the report was written.

## Implementation notes

- `srv1` and `reg1` are containers themselves, so every container in this lab runs nested, inside a lab node that shares the virtual machine's kernel ("What's real here"). Root's containers use netavark's bridge `podman0` (10.88.0.0/16) in `srv1`'s own network namespace; `deploy`'s containers use pasta.
- `srv1` has no route to the internet. The images are built when the lab starts, from the sources in `/opt/office`, pushed to `reg1:5000/office`, and pulled from there by the services. `reg1` serves plain HTTP, so `/etc/containers/registries.conf.d/50-reg1.conf` marks it `insecure`.
- The status page is busybox `nc` answering one request at a time: alpine's busybox has no web server.
- `deploy` has linger enabled, so their systemd user manager, and the report export with it, runs without anyone logged in.

## Verify

```console
labctl check containers-troubleshooting
```

The **Checks** panel runs the same checks. The Ticket 1 check watches the container for 6 seconds, so it takes a moment.

## Further consideration

1. Ticket 1's users restarted the service, and it couldn't help. What could `orders-sync` itself do at start so that the next person reading the journal sees the cause in one line? When a service can't do its job at start, should it exit, or wait and try again?
2. Ticket 2's service said it was running, and it was. What check, run regularly, would have told the team about the problem before the users did?
3. For any of these tickets, a quick change made by hand outside the Quadlet file might make the symptom go away for now. What could such a change expose, what would undo it, and how does it compare with your fix?

## Reference

- [podman-run(1)](https://docs.podman.io/en/latest/markdown/podman-run.1.html): `--publish` and its `[[ip:][hostPort]:]containerPort` form, `--rm`, "Exit Status" for codes 125–127 (Concepts, Parts 1–2)
- [podman-systemd.unit(5)](https://docs.podman.io/en/latest/markdown/podman-systemd.unit.5.html): Quadlet `.container` files, their folders for root and for users, and the `podman run` options each key becomes (Concepts, Parts 1–3)
- [podman-ps(1)](https://docs.podman.io/en/latest/markdown/podman-ps.1.html), [podman-logs(1)](https://docs.podman.io/en/latest/markdown/podman-logs.1.html), [podman-inspect(1)](https://docs.podman.io/en/latest/markdown/podman-inspect.1.html), [podman-image-inspect(1)](https://docs.podman.io/en/latest/markdown/podman-image-inspect.1.html): state, exit code, output, and the merged settings of a container and an image (Concepts, Part 1)
- [podman-port(1)](https://docs.podman.io/en/latest/markdown/podman-port.1.html) and [podman-exec(1)](https://docs.podman.io/en/latest/markdown/podman-exec.1.html): published ports, and running a command in a container (Part 2)
- [podman-top(1)](https://docs.podman.io/en/latest/markdown/podman-top.1.html): the `user` and `huser` descriptors (Concepts, Part 3)
- [user_namespaces(7)](https://man7.org/linux/man-pages/man7/user_namespaces.7.html) and [subuid(5)](https://man7.org/linux/man-pages/man5/subuid.5.html): `uid_map` lines, and a user's subordinate UID range (Concepts, Part 3)
- [runuser(1)](https://man7.org/linux/man-pages/man1/runuser.1.html): `-u`, running a command as another user without a login (Part 3)
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html), [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html) and [systemd-system.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd-system.conf.html): `Restart=on-failure`, `StartLimitIntervalSec=`, `DefaultStartLimitBurst=` and `DefaultStartLimitIntervalSec=` (Concepts)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html) and [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `status`, `cat`, `reset-failed`, `--user`, `-M user@`; `-u`, `--since` (Concepts, Parts 1–3)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html) and [curl(1)](https://curl.se/docs/manpage.html): listening sockets, and a request with `-v`, `-m` and `-s` (Concepts, Part 2)
- [netavark](https://github.com/containers/netavark): Podman's network stack for root's containers, its bridge and its nftables rules (Concepts, Part 2)
