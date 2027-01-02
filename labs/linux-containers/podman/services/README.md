# Containers as services with Quadlet

## Introduction

**What this lab is about.** Podman has no daemon, as `containers-podman-run` showed: each `podman` command does its job and exits. The cost is that nothing restarts a container after a crash or a reboot unless something else is asked to. On a Linux server that something is systemd, the service manager that already starts and watches every other service. This lab makes containers into systemd services.

**Where Quadlet came from.** Podman's way to do it is **Quadlet**: you describe the container in a small file, and systemd turns it into a service. Alexander Larsson described Quadlet in October 2021 ([Larsson](https://blogs.gnome.org/alexl/2021/10/12/quadlet-an-easier-way-to-run-system-containers/)). It became part of Podman in version 4.4 ([Walsh](https://www.redhat.com/en/blog/quadlet-podman)).

**Where this lab fits.** It is the last lab of the `containers-podman` series in the Containers and virtual machines module, after `containers-podman-run`, `containers-podman-images` and `containers-podman-volumes`. `containers-troubleshooting` later works on Quadlet services like these.

## Before you start

- `containers-podman-volumes`: rootless containers and the user `deploy`.
- `systemd-units-unit-files`: unit files, `[Service]`, `Restart=` and `[Install]`.
- Lab 1 of this series (Running containers): the monitor conmon, exit codes, and why a shell running as process identifier (PID) 1 ignores the polite stop signal. This lab says "lab 1" for it, and "lab 3" for the volumes lab.

## Scenario

`ticker`, the container you started by hand in lab 1, has a weakness the team has just noticed. Nothing would start it again if it died, or after `srv1` restarts.

A container that matters should be a **service**: watched by systemd like every other service on the server, with its logs in the journal and a unit you can start, stop and read. Podman's way to do that is **Quadlet**. You describe the container in a small file, and systemd turns it into a service.

In this lab you:

1. write a Quadlet file for a clock container and run it as a service;
2. make it restart when it fails, and start at boot;
3. let the user `deploy` run a container of their own as a user service, without root.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, Podman 5.4) | the server where you run containers | `eth1` `192.168.1.10/24` |
| `reg1` | Linux (Debian 13, docker-registry) | the lab's container registry, port 5000 | `eth1` `192.168.1.30/24` |

> **What's real here.** systemd, Quadlet and Podman are the real Debian 13 packages, and the files you write are the files you would write on a real server. What differs is where it all runs. PYITE runs every lab node as a container inside one virtual machine (VM) on your computer, and all the nodes share that VM's Linux kernel. So `srv1` is itself a container, and its systemd is process 1 of that container, not of a machine. The containers you start on `srv1` are containers inside a container. That works for three reasons:
>
> - **Namespaces nest.** A container you start on `srv1` gets its own process list and network, made inside `srv1`'s own. Lab 1 showed one shell with two process numbers, one in each layer.
> - **The lab node is allowed to.** Every PYITE lab node runs as a privileged container, which gives `srv1` the rights to make namespaces, mounts and control groups of its own.
> - **Storage takes a detour.** `srv1`'s own files already sit on an overlay file system, and the kernel's overlay can't be stacked on top of it. So Podman here mounts its image layers with `fuse-overlayfs`, which does the same job outside the kernel (`containers-podman-volumes`).
>
> "At boot" in this lab means when `srv1`'s container starts and its systemd comes up.
>
> **No internet.** `srv1` has no route to the internet. The one image in these labs, Alpine Linux 3.25, is stored as an archive inside PYITE's lab image. When `reg1` starts, it loads that archive into its own registry. Every `Image=` in this lab names `reg1:5000/…`, so no command here pulls from the internet.
>
> **On a real server** systemd is the machine's own process 1, and "boot" is a power-on. Podman uses the kernel's overlay driver directly. Images come from a public registry or a company mirror, normally over Transport Layer Security (TLS). `reg1` serves plain Hypertext Transfer Protocol (HTTP), which Podman accepts only because the lab marks it `insecure` in `/etc/containers/registries.conf.d/50-reg1.conf`. The Quadlet files, the commands and how to read their output are the same.

## Concepts for this lab

### A generator writes the service for you

**The plain idea.** You could write a `.service` file by hand, with a long `podman run` command in it. Quadlet saves you that work. You write a short `.container` file that says *what* to run, and a helper program writes the `.service` file for you.

**Why a generator, and not a file you write once?** Podman has an older command that prints a finished service file for a container. You save that file and from then on it is yours: Alexander Larsson calls the result a unit with a very long run command that you have to maintain.

Quadlet is the way around that. Your file says only what you want to run, and the unit is generated from it, so all you maintain is the container file ([Larsson](https://blogs.gnome.org/alexl/2021/10/12/quadlet-an-easier-way-to-run-system-containers/)). The older command is now marked as deprecated, with the advice to use Quadlet ([podman-generate-systemd(1)](https://docs.podman.io/en/latest/markdown/podman-generate-systemd.1.html)).

What you give up is a little directness. The file you edit isn't the unit that runs, so when something is odd you have to read both. Part 1 shows how.

**Generators.** That helper is a systemd **generator**: a small program systemd runs early at boot and again at every `systemctl daemon-reload`. A generator may write unit files into `/run/systemd/generator` (systemd.generator(7)).

<details class="deeper"><summary>Going deeper: what a generator may and may not do</summary>

Generators exist so that systemd can use settings that weren't written as units. They turn other formats into units, and a container file is one more such format. Because everything else depends on units, generators have to run before almost anything else has started. The manual page draws the consequences ([systemd.generator(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.generator.html)):

- **They can't ask anyone.** No other service is up yet, so a generator can't talk to one. By the lesson's own inference, Quadlet therefore can't check whether an image exists or a registry answers, so a wrong image name shows up when the service starts, not at the reload.
- **They run side by side.** One generator can't count on the result of another.
- **Their output doesn't last.** It is thrown away and written again at each reload, so never edit it.
- **Your own files win.** Units in the folder for generated ones rank below those in the administrator's folder in /etc, and above those that packages install. A unit with the same name in /etc therefore hides the generated one.

</details>

**Quadlet's generator.** Podman installs one generator, Quadlet's. It reads every file ending in `.container` in `/etc/containers/systemd/`. For each, it writes a `.service` unit with the same name (podman-systemd.unit(5)). So `clock.container` becomes `clock.service`.

**What goes in the file.** A `.container` file looks like a unit file:

| Section | What happens to it |
|---|---|
| `[Unit]`, `[Service]`, `[Install]` | copied into the service as they are |
| `[Container]` | Quadlet's own section, turned into one `podman run` command line in the service's `ExecStart=` |

The `[Container]` keys map to `podman run` options. `Image=` is the image to run and `Exec=` the command. Others, such as `Volume=`, `PublishPort=`, `Environment=` or `RunInit=`, each become one option.

### Generated units aren't enabled

**Enabling, normally.** `systemctl enable` makes a service start at boot by creating a link in `/etc/systemd/system`. The link goes in a target's "wants" folder, such as `multi-user.target.wants/`, and says "when this target starts, start this service too".

**Why that doesn't work here.** A generated unit lives in `/run` and is written again at every reload. So `systemctl enable` refuses it.

**What Quadlet does instead.** It reads the `[Install]` section itself. `WantedBy=multi-user.target` makes the generator put the wants link into `/run/systemd/generator/multi-user.target.wants/`. The service then starts at every boot (podman-systemd.unit(5)).

### Users have a systemd of their own

Each logged-in user gets a service manager of their own, `systemd --user`. You control it with `systemctl --user` (systemd(1), user@.service(5)).

Quadlet runs in a user's manager too, from `~/.config/containers/systemd/`. That turns a user's rootless containers into user services.

A user manager normally stops when the user's last session ends. **Linger** keeps it running from boot, without anyone logged in (`loginctl enable-linger`, loginctl(1)). `deploy` has linger on in this lab.

**Why isn't lingering the default?** The manual page says what it is for: users who aren't logged in can run long-running services ([loginctl(1)](https://www.freedesktop.org/software/systemd/man/latest/loginctl.html)).

It does not say why it is off by default; the rest is the lesson's own reasoning. Most accounts don't need that. For a person who logs in and out, it is reasonable that everything they started ends with them, and a server where any account can leave programs behind is harder to look after. So an administrator turns it on, one account at a time.

## Part 1 — A container as a service

### The idea

Three steps turn a container into a service:

1. Write `/etc/containers/systemd/clock.container`.
2. Run `systemctl daemon-reload`, so the generator reads it and writes `clock.service`.
3. Use the service like any other: `systemctl start`, `stop`, `status` and `journalctl -u` all work on it.

`systemctl cat clock.service` shows what the generator wrote. Unless you set `ContainerName=`, the container is called `systemd-clock`.

```show
title: "From clock.container to a running service"
text: "Step through writing the Quadlet file, daemon-reload and systemctl start, with the files and groups they make."
simplifies: "Output trimmed to the lines that matter; the generated unit's network and stop lines are left out of the tree, and the container ID is shortened."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "containers-podman-services, the README's run, Podman 5.4 on Debian 13"}
  - type: tree
    nodes:
      - {id: etcq, label: /etc/containers/systemd/}
      - {id: cfile, parent: etcq, label: clock.container, hidden: true}
      - {id: gen, label: /run/systemd/generator/}
      - {id: unit, parent: gen, label: clock.service, hidden: true}
      - {id: cg, label: "services: /system.slice/", hidden: true}
      - {id: cgsvc, parent: cg, label: clock.service, hidden: true}
      - {id: conmon, parent: cgsvc, label: 5609 conmon, hidden: true}
      - {id: payload, parent: cgsvc, label: "payload group (libpod-…)", hidden: true}
      - {id: sh, parent: payload, label: 5611 sh -c "while…", hidden: true}
      - {id: sleep, parent: payload, label: 5618 sleep 10, hidden: true}
simulate:
  - caption: "Before the file exists, systemd has no unit called clock.service anywhere it looks."
    run: {cmd: systemctl status clock.service --no-pager, out: "Unit clock.service could not be found.", hl: {"could not be found": bad}}
  - caption: "You write clock.container in /etc/containers/systemd, with an Image= and an Exec= line, and run daemon-reload. Quadlet, one of the generators, reads the file."
    run: {cmd: systemctl daemon-reload}
    add: [cfile]
    mark: {cfile: {text: you wrote it, tone: info}}
  - caption: "The generator wrote clock.service in /run/systemd/generator. Its ExecStart= is the podman run command Quadlet built from your two lines."
    run:
      cmd: systemctl cat clock.service
      out: |
        # /run/systemd/generator/clock.service
        # Automatically generated by /usr/lib/systemd/system-generators/podman-system-generator
        SourcePath=/etc/containers/systemd/clock.container
        ExecStart=/usr/bin/podman run --name systemd-%N --cidfile=%t/%N.cid --replace --rm --cgroups=split
      hl: {"/run/systemd/generator/clock.service": ok}
    add: [unit]
    mark: {unit: {text: generated, tone: ok}}
  - caption: "systemctl start runs ExecStart=. The service's control group holds conmon as the main process and, in a sub-group, the container's own sh and sleep."
    run:
      cmd: systemctl start clock.service; systemctl status clock.service --no-pager
      out: |
        ● clock.service - The clock container: prints the time every 10 seconds
             Loaded: loaded (/etc/containers/systemd/clock.container; generated)
             Active: active (running) since Wed 2026-12-16 06:51:26 UTC; 7ms ago
           Main PID: 5609 (conmon)
             CGroup: /system.slice/clock.service
                     ├─libpod-payload-1bd387bcfe3534a7b1727e780da4fb2ad756552edcc0d7ef984c4e404d56ff75
                     │ ├─5611 sh -c "while :; do date; sleep 10; done"
                     │ └─5618 sleep 10
      hl: {"active (running)": ok, "generated": info}
    add: [cg, cgsvc, conmon, payload, sh, sleep]
    mark: {conmon: {text: Main PID, tone: info}}
```

Before you write the file, the service doesn't exist. `--no-pager` prints the status straight to the terminal instead of opening it in a scrollable viewer:

```bash on:srv1
systemctl status clock.service --no-pager
```

```text
Unit clock.service could not be found.
```

systemd has no unit of that name anywhere it looks, and `systemctl` exits with status 4, "no such unit" (measured; systemctl(1), "Exit status").

**Predict.** You write the file and run `systemctl start clock.service` straight away, without `daemon-reload`. What happens?

**Task 1.** Write the Quadlet file for `clock`, let the generator read it, start the service and look at it:

```bash on:srv1
cat > /etc/containers/systemd/clock.container <<'EOF'
[Unit]
Description=The clock container: prints the time every 10 seconds

[Container]
Image=reg1:5000/library/alpine:3.25
Exec=sh -c 'while :; do date; sleep 10; done'
EOF
systemctl daemon-reload
systemctl start clock.service
systemctl status clock.service --no-pager | head -12
podman ps --format '{{.Names}} {{.Status}}'
```

| Part of the block | What it does |
|---|---|
| `cat > FILE <<'EOF'` … `EOF` | writes every line up to `EOF` into the file. The quotes around `'EOF'` stop the shell from changing anything in those lines |
| `Image=reg1:5000/library/alpine:3.25` | the image, by its full name in the lab registry |
| `Exec=sh -c '…'` | the command: a shell loop that prints the date every 10 seconds, forever |
| `systemctl daemon-reload` | re-reads all units and runs the generators, Quadlet's included |
| `systemctl start clock.service` | starts the new service now |
| `\| head -12` | keeps the first 12 lines of the status |
| `podman ps --format '{{.Names}} {{.Status}}'` | lists running containers, one line each: the name, then the status |

### What happened

```text
● clock.service - The clock container: prints the time every 10 seconds
     Loaded: loaded (/etc/containers/systemd/clock.container; generated)
     Active: active (running) since Wed 2026-12-16 06:51:26 UTC; 7ms ago
 Invocation: 3f38f74e98a2403eaa10da267a7427e6
   Main PID: 5609 (conmon)
      Tasks: 4 (limit: 4295)
     Memory: 4.9M (peak: 15.9M)
        CPU: 90ms
     CGroup: /system.slice/clock.service
             ├─libpod-payload-1bd387bcfe3534a7b1727e780da4fb2ad756552edcc0d7ef984c4e404d56ff75
             │ ├─5611 sh -c "while :; do date; sleep 10; done"
             │ └─5618 sleep 10
ticker Up 9 minutes
web Up 2 minutes
systemd-clock Up Less than a second
```

The service exists now, and it is running. Read the status line by line:

| Line | Here | What it tells you |
|---|---|---|
| `Loaded:` | `/etc/containers/systemd/clock.container; generated` | the file the unit came from, and that a generator wrote it |
| `Active:` | `active (running)` since 06:51:26 | the service is up, and since when |
| `Invocation:` | `3f38f7…` | a unique ID systemd gives this one run of the unit; the next restart gets a new one (systemd.exec(5), `$INVOCATION_ID`) |
| `Main PID:` | `5609 (conmon)` | the main process, by its process identifier (PID) |
| `Tasks:`, `Memory:`, `CPU:` | 4, 4.9M, 90ms | what the service's processes use right now, counted by its control group |
| `CGroup:` | `/system.slice/clock.service` | the service's control group, and the processes in it |

The main process is `conmon`, Podman's small monitor from lab 1: it stays as the container's parent, collects its output and records how it ended. The container's own processes, `sh` and its `sleep 10`, sit in a sub-group (`libpod-payload-…`) inside the service's control group. That is why systemd's resource settings and `systemctl stop` reach them.

<details class="deeper"><summary>Going deeper: how systemd knows which processes belong to the container</summary>

systemd doesn't follow a service by its process numbers. A program can start others and end, and the link between them is lost. Control groups don't have that problem. A child is always born into the group of its parent and can't leave it without special rights. When Lennart Poettering introduced systemd in 2010, he described control groups as the answer to double-forking daemons escaping their parent ([Poettering](https://0pointer.net/blog/projects/systemd.html)).

Podman could have spoiled this by putting the container in a group elsewhere. The split option in the generated command avoids it. Podman stays inside the service's own group and divides it in two, one part for conmon and one for the container's processes ([podman-run(1)](https://docs.podman.io/en/latest/markdown/podman-run.1.html)).

Why two parts, and not one group for all? The lesson's own inference from this rule: in version 2 of control groups, a group that hands out resources to child groups can't also hold processes itself. Processes live only at the ends of the tree ([cgroups(7)](https://man7.org/linux/man-pages/man7/cgroups.7.html)).

</details>

`podman ps` lists three containers. `systemd-clock` is the new one; `ticker` and `web` are from labs 1 and 3, if you did them in this series.

And the Predict? Without `daemon-reload`, there would have been no unit yet. `start` would have answered "Failed to start clock.service: Unit clock.service not found."

Now read what the generator made (trimmed):

```bash on:srv1
systemctl cat clock.service
```

```text
# /run/systemd/generator/clock.service
# Automatically generated by /usr/lib/systemd/system-generators/podman-system-generator
[Unit]
Wants=network-online.target
After=network-online.target
Description=The clock container: prints the time every 10 seconds
SourcePath=/etc/containers/systemd/clock.container
[Service]
KillMode=mixed
ExecStop=/usr/bin/podman rm -v -f -i --cidfile=%t/%N.cid
Type=notify
ExecStart=/usr/bin/podman run --name systemd-%N --cidfile=%t/%N.cid --replace --rm --cgroups=split --sdnotify=conmon -d reg1:5000/library/alpine:3.25 sh -c "while :; do date; sleep 10; done"
```

The first line is where the unit lives: in `/run`, not in `/etc`. Your four lines became a full service. The key part is the `ExecStart=` line, the `podman run` command the generator built:

| Option | What it does |
|---|---|
| `--name systemd-%N` | names the container. `%N` is the unit's name without `.service`, so here `systemd-clock` |
| `--cidfile=%t/%N.cid` | writes the container's ID into a file, so `ExecStop=` knows which container to remove. `%t` is systemd's runtime folder, `/run` for the system manager (systemd.unit(5), "Specifiers") |
| `--replace` | if a leftover container of the same name exists, replace it, so it never blocks a start |
| `--rm` | remove the container when it stops |
| `--cgroups=split` | put the container's processes in a sub-group of the service's own control group: the `libpod-payload-…` line above |
| `--sdnotify=conmon` | `conmon` tells systemd when the container is up, which is what `Type=notify` waits for |
| `-d` | run in the background; `conmon` stays behind as the main process |
| `reg1:5000/…` `sh -c "…"` | your `Image=` and `Exec=` |

Together, `--rm` and `--replace` mean that the service, not the container, is what lasts. Each start makes a fresh container.

This is a deliberate break with the habit from lab 1, where a stopped container was kept as evidence. The lesson's own reasoning: a service needs no evidence in the container, because the output is already in the journal. In return, every start is the same: no leftovers from the last run can change how the next one behaves. The other side of it is that anything the container wrote into its own layer is gone after a restart, so data belongs in a volume.

The container's output goes to the journal. `journalctl -u clock.service` shows the dates, next to Podman's own lines about creating and starting it.

<details class="deeper"><summary>Going deeper: the other lines the generator wrote</summary>

- `Wants=` and `After=network-online.target` ask systemd to start the service once the network is up.
- `SourcePath=` records the `.container` file the unit was made from. That is what `Loaded:` shows in the status.
- `KillMode=mixed` sends `SIGTERM` to the main process only, then `SIGKILL` to whatever is left in the control group (systemd.kill(5)).
- `ExecStop=` removes the container by the ID in the cid file. `-f` forces it, `-v` removes its anonymous volumes too, and `-i` ignores a container that is already gone (podman-rm(1)).

</details>

```quiz
question: "You change Exec= in clock.container. What must you run for the service to use it?"
choices:
  - text: "systemctl daemon-reload, then systemctl restart clock.service"
    correct: true
    why: "The generator only runs at boot and daemon-reload; the running service keeps its old container until it restarts."
  - text: "podman restart systemd-clock"
    why: "That restarts the old container with its old command; the unit hasn't been regenerated."
  - text: "Nothing: systemd watches the file"
    why: "systemd doesn't watch unit sources. Generators run at daemon-reload."
```

## Part 2 — Restart on failure, and start at boot

### The idea

`clock.service` has two gaps:

- It has no `Restart=` setting, so if its container dies, it stays dead.
- Nothing starts it at boot.

Both are plain systemd settings. `Restart=always` goes in `[Service]`, and `WantedBy=multi-user.target` goes in `[Install]` (systemd.service(5), systemd.unit(5)). In a `.container` file you write them in the same sections. The generator copies `[Service]` into the unit and turns `[Install]` into a link.

**Always, or only on failure?** systemd's manual recommends the on-failure setting for long-running services, because it recovers from errors without a person ([systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html)). With "always", the service also comes back when its program ends without an error. That suits a clock that should never end. It is wrong for a job that finishes, because it would run again and again. Neither setting undoes a stop that you asked for: after systemctl stop, the service stays stopped.

Restarting is also not repairing. If the cause is still there, the next run fails as well. By default systemd waits only 100 milliseconds between attempts, and it stops starting a unit that starts too often in a short time ([systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html), [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html)).

```show
title: "A dead container, with and without Restart="
text: "Step through killing systemd-clock twice: before the change and after it. Each row is one case, read left to right in time."
simplifies: "Four moments per case; the restart delay (100 ms by default) and the stop and cleanup commands are left out. IDs are cut to 8 digits."
scene:
  type: lanes
  from: "containers-podman-services, the README's run, Podman 5.4 on Debian 13"
  lanes: [{none: "Restart=no"}, {always: "Restart=always"}]
  slots: [{before: container before}, {kill: podman kill}, {after: "service, 2-3 s later"}, {next: container after}]
simulate:
  - caption: "First case, the unit as Quadlet first wrote it, with no Restart= line. The container runs."
    pins: {now: before}
    mark: {none.before: {text: systemd-clock, tone: info}}
  - caption: "podman kill sends SIGKILL to the container's main process, and prints the name of the container it killed."
    pins: {now: kill}
    mark: {none.kill: {text: SIGKILL, tone: bad}}
  - caption: "Two seconds later systemctl is-active says failed. Nothing starts it again."
    pins: {now: after}
    mark: {none.after: {text: failed, tone: bad}, none.next: {text: none, tone: muted}}
  - caption: "Second case, after Restart=always and a restart. The container's PID is 5750 and its ID starts dd534a86."
    pins: {now: before}
    mark: {always.before: {text: PID 5750 · dd534a86, tone: info}}
  - caption: "The same podman kill."
    pins: {now: kill}
    mark: {always.kill: {text: SIGKILL, tone: bad}}
  - caption: "Three seconds later the service is active again: systemd ran ExecStart= once more."
    pins: {now: after}
    mark: {always.after: {text: active, tone: ok}}
  - caption: "The container is new: PID 5845, ID 53569bec, the same name. --replace and --rm in the generated podman run make each start a fresh container; the service is what lasts."
    pins: {now: next}
    mark: {always.next: {text: PID 5845 · 53569bec, tone: ok}}
```

First see the gap for yourself, and try the command you might reach for. `podman kill` sends the container's main process `SIGKILL`, a signal that can't be caught. `sleep 2` gives systemd a moment to notice. `systemctl is-active` prints the service's state in one word.

```bash on:srv1
podman kill systemd-clock; sleep 2; systemctl is-active clock.service
systemctl enable clock.service
```

```text
systemd-clock
failed
Failed to enable unit: Unit /run/systemd/generator/clock.service is transient or generated
```

Line by line: `podman kill` printed the name of the container it killed. The service is `failed`, and nothing started it again. `systemctl enable` refused, because the unit is generated, as Concepts explained.

**Predict.** After the change, will `systemctl is-enabled clock.service` say `enabled`?

**Task 2.** Add `Restart=always` and `WantedBy=multi-user.target`, regenerate, restart the service, and check both:

```bash on:srv1
cat >> /etc/containers/systemd/clock.container <<'EOF'

[Service]
Restart=always

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl restart clock.service
systemctl show clock.service -p Restart --value
ls -l /run/systemd/generator/multi-user.target.wants/
systemctl is-enabled clock.service
```

| Part of the block | What it does |
|---|---|
| `cat >> FILE <<'EOF'` | `>>` adds the lines to the end of the file, instead of replacing it |
| `systemctl restart` | stops the failed service and starts it with the new unit |
| `systemctl show clock.service -p Restart --value` | prints one property of the unit, `Restart`; `--value` prints only its value, without `Restart=` in front |
| `ls -l …/multi-user.target.wants/` | lists the wants links the generator made for `multi-user.target` |
| `systemctl is-enabled` | says how the unit is set to start at boot |

### What happened

```text
always
total 0
lrwxrwxrwx 1 root root 16 Dec 16 06:51 clock.service -> ../clock.service
generated
```

- `always`: the `[Service]` section reached the unit.
- The `ls` line is the wants link: `clock.service -> ../clock.service` points from the wants folder to the generated unit next to it. The `l` at the start of `lrwxrwxrwx` marks a link.
- `generated`, not `enabled`. The link is in `/run`, made by the generator at every boot and reload. Remove `[Install]` and the next reload drops it.

Now kill the container again. This time, compare its process number and container ID before and after. `podman inspect --format` prints the fields named in `{{ }}`: the container's main PID and its ID. `cut -c1-20` keeps the first 20 characters, enough to tell two IDs apart.

```bash on:srv1
podman inspect systemd-clock --format '{{.State.Pid}} {{.ID}}' | cut -c1-20
podman kill systemd-clock; sleep 3; systemctl is-active clock.service
podman inspect systemd-clock --format '{{.State.Pid}} {{.ID}}' | cut -c1-20
```

```text
5750 dd534a86ad324ef
systemd-clock
active
5845 53569bec01007cc
```

Before the kill, the container's process was 5750, with an ID starting `dd534a86`. Three seconds after it, the service is `active` again, and the container has a new process, 5845, and a new ID, `53569bec`. systemd ran `ExecStart=` again and got a fresh container with the same name.

One more thing, from lab 1. `time systemctl stop clock.service` took 10.1 seconds here, because `sh` runs as PID 1 in the container, and as PID 1 it ignores the polite stop signal, `SIGTERM`. `RunInit=true` in `[Container]` adds `--init` to the generated `podman run`: a small init program (catatonit, on this image) becomes PID 1 and passes signals on to your command (podman-run(1)). A test service running the same kind of loop with it stopped in 0.1 seconds.

```quiz
question: "Why does Quadlet read [Install] itself instead of letting you run systemctl enable?"
choices:
  - text: "The unit is generated into /run at every boot and reload, so enable links in /etc would point at something systemd treats as transient"
    correct: true
    why: "systemctl refused it as 'transient or generated'; the generator makes the wants link itself (podman-systemd.unit(5))."
  - text: "Containers can't be started at boot by systemd"
    why: "They can: the wants link does exactly that."
  - text: "systemctl enable only works for user services"
    why: "It works for system services with a unit file of their own in /etc or /usr."
```

## Part 3 — A user's container as a user service

### The idea

`deploy` can do the same without root. Two things change:

- The file goes in `~/.config/containers/systemd/`, in `deploy`'s home.
- Every command is `systemctl --user`, which talks to `deploy`'s own manager.

The service runs in `deploy`'s manager, in its `app.slice` (a slice is systemd's unit for a group of processes that share resource settings, systemd.slice(5)). The container is rootless: it lives in `deploy`'s own storage and uses the user ID mapping from lab 3.

Linger keeps `deploy`'s manager running when nobody is logged in, so the service keeps running too. For a start at boot, the target is `default.target`, the user manager's own. (Measured: `WantedBy=default.target` makes a link in `/run/user/1000/systemd/generator/default.target.wants/`.)

<details class="deeper"><summary>Going deeper: a user service can't wait for a system service</summary>

A container may have to be pulled when it starts, so Quadlet makes every service wait until the network is up. For root's containers that is one line in the unit. For a user's containers it can't work the same way. The user's manager is a separate systemd with units of its own, and it can't wait for a unit that belongs to the system's manager.

The Podman project says that this caused a significant number of problems, so it added a helper of its own. It is a small user service that only checks whether the system's network is up, and Quadlet lets the user's containers wait for that one instead ([podman-systemd.unit(5)](https://docs.podman.io/en/latest/markdown/podman-systemd.unit.5.html)). Remember the limit for your own units: naming a system service in a user unit doesn't make it wait.

</details>

```show
title: "Two managers, two Quadlet directories"
text: "Step through where root's and deploy's Quadlet files are, and where each service's processes end up."
simplifies: "One file per manager; the generated units, conmon and the container IDs are left out, and deploy's control group path is shortened."
scene:
  type: tree
  from: "containers-podman-services, the README's run, Podman 5.4 on Debian 13"
  nodes:
    - {id: pid1, label: systemd (PID 1)}
    - {id: etcq, parent: pid1, label: /etc/containers/systemd/}
    - {id: clock, parent: etcq, label: clock.container}
    - {id: sys, parent: pid1, label: system.slice/}
    - {id: csvc, parent: sys, label: clock.service}
    - {id: user, parent: pid1, label: "deploy: user@1000", hidden: true}
    - {id: uq, parent: user, label: ~/.config/containers/…, hidden: true}
    - {id: notes, parent: uq, label: notes.container, hidden: true}
    - {id: app, parent: user, label: app.slice/, hidden: true}
    - {id: nsvc, parent: app, label: notes.service, hidden: true}
    - {id: nsleep, parent: nsvc, label: 6065 sleep infinity, hidden: true}
simulate:
  - caption: "The system manager, PID 1, runs Quadlet over /etc/containers/systemd. clock.container became clock.service, in system.slice."
    mark: {clock: {text: root, tone: info}, csvc: {text: active, tone: ok}}
  - caption: "deploy's manager keeps running with nobody logged in, because linger is on for deploy: PID 1 runs it as user@1000.service."
    add: [user]
    mark: {user: {text: "stays on (linger)", tone: info}}
  - caption: "deploy writes notes.container in ~/.config/containers/systemd and runs systemctl --user daemon-reload and start. Quadlet runs in deploy's manager too."
    add: [uq, notes]
    mark: {notes: {text: deploy, tone: info}}
  - caption: "notes.service sits in deploy's app.slice, not in system.slice. Its sleep infinity is PID 6065, owned by deploy on srv1, and root's podman ps doesn't list it."
    add: [app, nsvc, nsleep]
    mark: {nsvc: {text: active, tone: ok}, nsleep: {text: user deploy, tone: ok}}
```

**Predict.** Root runs `podman ps` after `deploy` starts `notes.service`. Will root see `systemd-notes`?

**Task 3.** Become `deploy` first. `runuser -l deploy` opens a login shell as `deploy`, as if they had logged in; it needs no password because you run it as root:

```bash on:srv1
runuser -l deploy
```

The prompt now belongs to `deploy`. In that shell, write `notes.container` in `deploy`'s own Quadlet folder, reload `deploy`'s manager and start the user service. The last line, `exit`, takes you back to root's shell:

```bash on:srv1
mkdir -p ~/.config/containers/systemd
cat > ~/.config/containers/systemd/notes.container <<'EOF'
[Unit]
Description=deploy's notes container

[Container]
Image=reg1:5000/library/alpine:3.25
Exec=sleep infinity
EOF
systemctl --user daemon-reload
systemctl --user start notes.service
systemctl --user status notes.service --no-pager | head -12
exit
```

| Part of the block | What it does |
|---|---|
| `mkdir -p ~/.config/containers/systemd` | makes the folder, and any missing parent folders; `~` is `deploy`'s home, `/home/deploy` |
| `Exec=sleep infinity` | a command that never ends, so the container keeps running |
| `systemctl --user …` | the same commands as before, sent to `deploy`'s manager instead of the system's |

### What happened

```text
● notes.service - deploy's notes container
     Loaded: loaded (/home/deploy/.config/containers/systemd/notes.container; generated)
     Active: active (running) since Wed 2026-12-16 06:51:50 UTC; 5ms ago
 Invocation: 439452d30d25477cadbc00c3db8addb2
   Main PID: 6063 (conmon)
      Tasks: 6 (limit: 4295)
     Memory: 28M (peak: 29.4M)
        CPU: 84ms
     CGroup: /user.slice/user-1000.slice/user@1000.service/app.slice/notes.service
             ├─libpod-payload-5f0fd9a10e3d245cbc1e26e687ce3cb0dbb81daf27ba000c9ac9acab71ee0559
             │ └─6065 sleep infinity
             └─runtime
```

It reads like Part 1's status, with two differences:

- `Loaded:` names the file in `deploy`'s home.
- `CGroup:` sits under `user@1000.service/app.slice`: inside `deploy`'s manager, not in `system.slice`.

`runuser -l deploy` opened a login shell as `deploy`, which sets `XDG_RUNTIME_DIR=/run/user/1000`. That variable is the address `systemctl --user` uses to find `deploy`'s manager.

Back as root, compare what root's Podman sees with what the server runs. `ps -o pid,user,cmd -C sleep` lists every process named `sleep`, with its PID, owner and command line. `grep -e PID -e infinity` keeps the header and the `sleep infinity` lines, and drops the clock's `sleep 10`.

```bash on:srv1
podman ps --format '{{.Names}}'
ps -o pid,user,cmd -C sleep | grep -e PID -e infinity
```

```text
ticker
web
systemd-clock
PID USER     CMD
   4811 root     sleep infinity
   6065 deploy   sleep infinity
```

Root's `podman ps` doesn't list `systemd-notes`. Each user's Podman has its own storage and its own containers, and root's Podman only sees root's.

The server's `ps` shows the truth. There are two `sleep infinity` processes. `web`'s runs as root. `notes`'s, PID 6065 (the same PID as in the status above), runs as `deploy`.

Root can still manage `deploy`'s service from outside: `systemctl --user -M deploy@ status notes.service`. `-M deploy@` means "connect to `deploy`'s user manager on this machine" (systemctl(1)).

```quiz
question: "deploy has linger off, starts notes.service over SSH (Secure Shell) and logs out. What happens to the container?"
choices:
  - text: "When deploy's last session ends, deploy's user manager stops, and notes.service with it"
    correct: true
    why: "Without linger the user manager only runs while the user has a session (loginctl(1))."
  - text: "It keeps running, because containers are independent of logins"
    why: "It is a user service: it lives and dies with the user's manager."
  - text: "systemd moves it to the system manager"
    why: "Units never move between managers."
```

## Summary

- A Quadlet file says what to run. A systemd generator turns it into a service whose start command is a full podman run line.
- The generator runs at boot and at every daemon-reload, so a changed file does nothing until you reload and restart. You ran the clock container as a service this way.
- The service lasts, the container doesn't: each start makes a fresh container, and its output goes to the journal.
- With no restart setting, the killed container left a failed service. With Restart=always, systemd started a new container in its place.
- A generated unit can't be enabled. The Install section makes the generator write the boot link itself.
- A user's containers become user services in that user's own manager, with no root needed.
- Linger keeps a user's manager, and the services in it, running with nobody logged in.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Quadlet | Podman's generator, which turns container files into systemd services | A generator writes the service for you |
| Generator | A small program systemd runs at boot and at each reload to write unit files | A generator writes the service for you |
| Container file | The short file, ending in .container, that says what the service runs | A generator writes the service for you |
| Wants link | A link in a target's folder that says: when this target starts, start this service too | Generated units aren't enabled |
| User manager | A user's own systemd, controlled with systemctl --user | Users have a systemd of their own |
| Linger | The setting that keeps a user's manager running from boot without a login | Users have a systemd of their own |
| conmon | The container's monitor, and the main process of its service | Part 1 |
| Slice | systemd's unit for a group of processes that share resource settings | Part 3 |

## Verify

```console
labctl check containers-podman-services
```

The **Checks** panel runs the same checks.

## Security lens

- Prefer rootless services where the container needs no root on the server. A flaw in `notes` gives an attacker `deploy`'s rights, not root's.
- Linger lets a user keep processes running with nobody logged in. That is the point for services, and it is also something to review: `ls /var/lib/systemd/linger` lists who has it.
- `Restart=always` hides crashes from people. Pair it with something that notices restarts: `systemctl show clock.service -p NRestarts` counts them, and the journal records each one.
- A Quadlet file in `/etc/containers/systemd` runs as root at every boot. Treat write access to that folder like write access to `/etc/systemd/system`.

## Further consideration

1. `clock.service` pulls `reg1:5000/library/alpine:3.25` if it isn't there. What happens at boot if `reg1` is down, and what does Quadlet's `Pull=` key, or a pinned digest in `Image=`, change about that?
2. The team now has `ticker`, started by hand in lab 1, and `clock`, a Quadlet service. Write down the three differences you would give a colleague as reasons to move `ticker` to Quadlet.

## Reference

- [podman-systemd.unit(5)](https://docs.podman.io/en/latest/markdown/podman-systemd.unit.5.html): Quadlet's file locations, `[Container]` keys (`Image=`, `Exec=`, `ContainerName=`, `RunInit=`, `Pull=`), `[Install]` handling, user units (Concepts, Parts 1–3)
- [podman-run(1)](https://docs.podman.io/en/latest/markdown/podman-run.1.html) and [podman-rm(1)](https://docs.podman.io/en/latest/markdown/podman-rm.1.html): the options in the generated `ExecStart=` and `ExecStop=` lines (Part 1)
- [systemd.generator(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.generator.html): generators, `/run/systemd/generator`, why generated units aren't enabled (Concepts)
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): specifiers such as `%N` and `%t` (Part 1)
- [systemd.kill(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html): `KillMode=mixed` (Part 1)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `$INVOCATION_ID`, the ID behind `Invocation:` (Part 1)
- [systemd.slice(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.slice.html): slices such as `system.slice` and `app.slice` (Part 3)
- [runuser(1)](https://man7.org/linux/man-pages/man1/runuser.1.html): `-l`, a login shell as another user, for root only (Part 3)
- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): `Restart=`, `Type=notify` (Part 2)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `daemon-reload`, `cat`, `enable`, `is-enabled`, `show -p --value`, `--user`, `-M` (Parts 1–3)
- [user@.service(5)](https://www.freedesktop.org/software/systemd/man/latest/user@.service.html): the user manager (Concepts, Part 3)
- [loginctl(1)](https://www.freedesktop.org/software/systemd/man/latest/loginctl.html): `enable-linger` (Concepts, Part 3)
- Alexander Larsson, ["Quadlet, an easier way to run system containers"](https://blogs.gnome.org/alexl/2021/10/12/quadlet-an-easier-way-to-run-system-containers/), 12 October 2021: the problem with long hand-kept units, and a file that says only what to run (Concepts, Introduction)
- [podman-generate-systemd(1)](https://docs.podman.io/en/latest/markdown/podman-generate-systemd.1.html): the older command, deprecated in favor of Quadlet (Concepts)
- Dan Walsh, ["Make systemd better for Podman with Quadlet"](https://www.redhat.com/en/blog/quadlet-podman), Red Hat, 17 February 2023: Quadlet merged into Podman 4.4 (Introduction)
- Lennart Poettering, ["Rethinking PID 1"](https://0pointer.net/blog/projects/systemd.html), 30 April 2010: keeping track of a service's processes with control groups (Part 1)
- [cgroups(7)](https://man7.org/linux/man-pages/man7/cgroups.7.html): processes only at the ends of the tree in version 2 (Part 1)
