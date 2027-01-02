# Running containers

## Introduction

**What this lab is about.** A container is an ordinary program that the kernel walls off and budgets, started from an image: a packed set of files plus a note of what to run. `containers-primer` tells the full story, from chroot and FreeBSD jails to Docker's idea of shipping an application with all its files as one image. This lab puts that idea to work: you fetch an image, start containers from it, read what a finished one left behind, and clean up.

**The tool: Podman.** The Podman project describes Podman as a daemonless, open-source, Linux-native container engine for running Open Container Initiative (OCI) containers ([podman.io](https://podman.io/)). *Daemonless* is the big difference from Docker, and the Concepts below explain what it changes: each `podman` command does its job and exits, and small helpers look after the container afterwards.

**Where it's used today.** On Red Hat Enterprise Linux (RHEL), Podman takes Docker's place. Red Hat removed the Docker engine and the `docker` command from RHEL 8, and RHEL's container tools are Podman, Buildah and Skopeo ([RHEL 9, Building, running, and managing containers](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/building_running_and_managing_containers/assembly_starting-with-containers_building-running-and-managing-containers)). Debian packages it too: the lab's `srv1` runs Debian 13's Podman 5.4.

**Where this lab fits.** This is the first lab of the `containers-podman` series in the Containers and virtual machines module, right after `containers-primer`. `containers-podman-images` builds and pushes images next, `containers-podman-volumes` keeps data, and `containers-podman-services` runs containers as systemd services.

## Before you start

- `containers-primer`: what a container, an image and a registry are.
- `systemd-processes-ps-signals`: processes, process 1 and the signals `SIGTERM` and `SIGKILL`.

## Scenario

The team has started running its small jobs on `srv1` as containers, instead of installing each one on the server. Two things are waiting for you.

- A colleague ran last night's order import as a container called `nightly-import`. It stopped, nobody looked at why, and the dead container is still lying around.
- The team wants a small container that keeps running, `ticker`, which prints the time every two seconds. It is a first "service" to watch.

In this lab you fetch an image from the lab's registry and run containers in the foreground and in the background. You read what a stopped container left behind. Then you clean up without hurting the one that runs.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, Podman 5.4) | the server where you run containers | `eth1` `192.168.1.10/24` |
| `reg1` | Linux (Debian 13, docker-registry) | the lab's container registry, port 5000 | `eth1` `192.168.1.30/24` |

## Concepts for this lab

`containers-primer` explains these ideas in depth; this is the short version this lab needs.

### What's real here: containers inside a container

Everything you type in this lab is real Podman, a real image and a real registry. One thing is different from a real server: `srv1` is itself a container. PYITE runs every lab node as a container inside one virtual machine (VM) on your computer, and all the nodes share that VM's Linux kernel (`containers-primer` shows this with `uname -r`). So the containers you start on `srv1` are containers inside a container: the same trick twice, on one kernel.

Process numbering shows it: in Part 2 one shell has process identifier (PID) 1 inside its container and PID 802 on `srv1`.

<details class="deeper"><summary>Going deeper: how a container can run containers</summary>

- **Namespaces nest.** A namespace gives a group of processes a private view of one thing, such as the process list. A new one is made inside the namespace its creator lives in. `srv1` has its own process list, with systemd as PID 1. A container you start there gets a list of its own, starting at 1 again. pid_namespaces(7) says a process has one process ID in each layer of this nesting.
- **The lab node is allowed to.** Creating namespaces, mounts and control groups needs rights that an ordinary container doesn't get. PYITE starts its lab nodes as privileged containers, which gives them those rights.
- **Storage needs a detour.** `srv1`'s own files already sit on an overlay file system, the kind Podman uses to stack image layers, and the kernel can't stack a second one on it here. So Podman on these nodes mounts its layers with `fuse-overlayfs`, which does the same job outside the kernel. `containers-podman-volumes` looks at this.

</details>

**No internet.** PYITE runs without internet access, and `srv1` has no route out: the lab platform removes its default route. It reaches only its own local area network (LAN), `192.168.1.0/24`, and the lab's management network.

The one image in these labs, Alpine Linux 3.25, was downloaded once, when PYITE built its lab image, pinned by its digest and stored in that image as an archive. When `reg1` starts, it loads the archive and pushes it into its own registry. So every pull in this series comes from `reg1`. The one command that tries the internet, `podman pull alpine` in Part 1, is there to fail on purpose.

**On a real server** Podman runs straight on the machine's own kernel, and systemd is the machine's real PID 1: there is no outer container. Storage uses the kernel's own overlay driver, which stacks an image's layers into one file system and is the usual one (containers-storage.conf(5)). Images come from the internet or from a company mirror, normally over an encrypted connection with a login. The commands, and how to read their output, are the same.

### An image's full name

A container starts from an **image**: a packed set of files plus a note of what to run. An image's full name has three parts:

| Part | In `reg1:5000/library/alpine:3.25` | What it says |
|---|---|---|
| registry | `reg1:5000` | the server that stores it, and its port |
| repository | `library/alpine` | which image on that server |
| tag | `3.25` | which version of it |

On `srv1` this is the only image you use. Leave the tag out and Podman asks for the tag `latest`.

`reg1` runs Debian's `docker-registry` package, the Distribution registry of the Cloud Native Computing Foundation. Normally it asks for a login; the lab setup switched that off, so anyone on the LAN can pull and push.

### Short names, and why you spell the name out

Many guides type `podman pull alpine`. `alpine` alone is a **short name**: it doesn't say which registry. Podman has to work it out, and two settings decide (containers-registries.conf(5)):

- a list of registries to try, `unqualified-search-registries`;
- a table of **aliases**, each of which maps one short name to one full name.

On `srv1`, Debian's `/etc/containers/registries.conf` sets no search list at all. Its alias table, `/etc/containers/registries.conf.d/shortnames.conf`, maps `alpine` to `docker.io/library/alpine`, which is Docker Hub on the internet. So on `srv1` a short name goes to the internet, and fails. A full name always means one place. That is why this lab, and good practice, spell it out.

**Where the two settings come from.** Docker defaults to Docker Hub for a short name. Podman's developers didn't want to tie people to one company's registry, so they allowed a list of registries to search. That made a new problem. If your image lives on the second registry in the list, an attacker can create an image with the same name on the first.

The fix is the alias table: a known short name goes to exactly one place, without any searching. The advice is still to use full names, and aliases only soften the risk ([Rothberg](https://www.redhat.com/en/blog/container-image-short-names)).

One more setting makes `reg1` usable. `reg1` serves plain Hypertext Transfer Protocol (HTTP), without Transport Layer Security (TLS). Podman refuses that unless the registry is marked `insecure = true`. The lab put that line in `/etc/containers/registries.conf.d/50-reg1.conf`.

### Podman has no daemon

A **daemon** is a program that runs in the background all the time, waiting for work. Docker works that way: the `docker` command hands every request to its daemon. Podman doesn't. Each `podman` command does its job and exits (podman(1)).

So who looks after a container once `podman run` has returned? Two small helpers:

- `crun` starts the container. It is a **runtime**: a program that follows the OCI runtime specification, the standard for how to start a container.
- `conmon` is a small monitor that stays behind as the container's parent process. It collects what the container prints, and records its exit code when it ends.

**Why leave the daemon out?** This answer is the lesson's own reasoning, not a statement by Podman's authors. A daemon is convenient, because one program knows about everything. It also collects power. Docker's own security page says its daemon normally needs root, and that only trusted users should be allowed to control it: whoever may start a container can share a host directory with it, and the container can then change the host's files ([Docker security](https://docs.docker.com/engine/security/)).

With Podman there is no such shared daemon, and run as a normal user, a command has the rights of that user and nothing more.

It also fits the way Linux starts programs. A container is a child process of what started it, so a service manager such as systemd can follow it like any other program ([Walsh](https://www.redhat.com/en/blog/quadlet-podman)). The cost, by the same reasoning, is that nobody is on duty. Without a daemon, nothing restarts a container after a crash or a reboot unless you ask something else to do it. In this series that something is systemd, in containers-podman-services.

### A container's life

A container is created, runs, and exits when its main process exits. The main process is the first process inside it. It has PID 1 in the container's own process list.

An exited container still exists. Podman keeps its settings, its writable layer, its logs and its **exit code**: the number its process ended with. 0 means success; anything else is the program's own way of saying what went wrong. It all stays until you remove the container.

<details class="deeper"><summary>Going deeper: where the monitor comes from, and what it is for</summary>

Podman ends as soon as the container runs. That leaves three jobs with no owner: somebody must hold the container's output open, write it to a log, and collect the exit code when the container ends. On Linux only a process's parent is told how it ended (the lesson's own reasoning), so the job can't be handed to just any program later.

conmon is that parent. When Podman starts it, it detaches itself, so it no longer depends on the command that started it. Then it runs the runtime, and after that it waits. While the container runs, it copies the output to the log and offers a socket, which is how you can attach a terminal later. At the end it writes down the time and the exit code ([conmon](https://github.com/containers/conmon)).

There is one conmon for every container, so a failure of one conmon, in this lesson's reasoning, touches only one container. You will see the pair in Part 2, in the process list of srv1.

</details>

## Part 1 — Pull an image and run a container

### The idea

Before a container can start, its image must be on `srv1`. Two commands cover this (podman-pull(1), podman-run(1)):

- `podman pull NAME` copies an image from a registry into local storage on `srv1`.
- `podman run IMAGE COMMAND` creates a container from the image and starts `COMMAND` inside it as PID 1. If the image isn't there yet, it pulls it first.

By default `podman run` works in the **foreground**: the command's output comes to your terminal, and `podman run` returns when the command ends, with the command's exit code. Three options change that:

| Option | What it does |
|---|---|
| `--rm` | removes the container as soon as it exits |
| `-d` | detach: runs the container in the **background**, prints its ID and gives you the prompt back |
| `--name NAME` | gives the container a name you choose, instead of a random one |

```show
title: "From a name to a running process"
text: "Step through what podman run does with reg1:5000/library/alpine:3.25."
simplifies: "Each step is one hop; the manifest, configuration and layer requests to reg1 are one arrow, and the network namespace set-up is left out."
stage:
  nodes:
    you: {at: [60, 60], icon: "⌨", label: "podman run"}
    reg1: {at: [440, 60], kind: server, label: "reg1:5000"}
    store: {at: [60, 240], kind: server, label: "local storage"}
    ctr: {at: [440, 240], icon: "⚙", label: "container · PID 1"}
  links:
    - you-reg1
    - you-store
    - store-ctr
    - you-ctr
tables:
  "srv1's images":
    columns: [repository, tag]
    rows: []
simulate:
  - caption: "podman run looks in local storage first. The image isn't there yet."
    send: [{from: you, to: store, label: "alpine:3.25?", drop: "not here"}]
  - caption: "So it pulls it from reg1, over plain HTTP: first the manifest (the image's list of parts), then the configuration and the one layer."
    send: [{from: you, to: reg1, label: "GET /v2/…"}, {from: reg1, to: you, label: "layer + config", at: 0.5}]
    tables: {"srv1's images": {set: [[reg1:5000/library/alpine, "3.25"]]}}
  - caption: "It makes a container from the image: the image's read-only layer with a new writable one on top, plus namespaces (its private views) and a control group (its resource budget)."
    send: [{from: store, to: ctr, label: "root file system"}]
  - caption: "crun starts the command as PID 1. With -d, podman prints the new container's ID and returns at once, and conmon stays behind as the container's parent; without -d, podman shows the command's output and waits for it to end. Either way the image now sits in local storage, so the next run skips the pull."
    send: [{from: ctr, to: you, label: "container ID (-d)", color: "#2b8a3e"}]
```

First see why the short name fails here, then pull by the full name. `podman images` lists what is now in local storage.

```bash on:srv1
podman pull alpine
podman pull reg1:5000/library/alpine:3.25
podman images
```

```text
Resolved "alpine" as an alias (/etc/containers/registries.conf.d/shortnames.conf)
Trying to pull docker.io/library/alpine:latest...
Error: initializing source docker://alpine:latest: pinging container registry registry-1.docker.io: Get "https://registry-1.docker.io/v2/": dial tcp: lookup registry-1.docker.io: Temporary failure in name resolution
Trying to pull reg1:5000/library/alpine:3.25...
Getting image source signatures
Copying blob sha256:b9d22f021e433758234d99c4053bf0d04d4b8fed9ec35118338088a3bb12f330
Copying config sha256:ab3fe4defd29ba6231229a4d41440ac8bde8218e85870e53876277faa24b35c4
Writing manifest to image destination
ab3fe4defd29ba6231229a4d41440ac8bde8218e85870e53876277faa24b35c4
REPOSITORY                TAG         IMAGE ID      CREATED       SIZE
reg1:5000/library/alpine  3.25        ab3fe4defd29  8 months ago  9.11 MB
```

Read it in three pieces:

- **The short name (first three lines).** Podman found `alpine` in the alias table and tried `docker.io/library/alpine:latest`, Docker Hub. "Temporary failure in name resolution" means `srv1` couldn't even look up Docker Hub's address. It never got as far as connecting.
- **The full name (the next five lines).** Podman copied the image's one layer (a "blob", named by its digest), then its configuration, then wrote the manifest that ties them together. The last line is the new image's ID.
- **`podman images`.** One row per image: the repository and tag, the image ID (the first 12 characters of the configuration's digest, `ab3fe4…`, the same as above), when it was created and its size. "8 months ago" is when Alpine built the image, not when you pulled it.

Now run two short containers in the foreground, one kept and one with `--rm`. The commands use a few shell tools:

| Piece | Meaning |
|---|---|
| `sh -c '…'` | run the quoted text as a small shell script, inside the container |
| `$(hostname)` | replaced by the output of `hostname`; inside single quotes it runs in the container, not on `srv1` |
| `exit 5` | end the script with exit code 5 |
| `echo "exit code: $?"` | on `srv1`: `$?` is the exit code of the command just before, here `podman run` |
| `podman ps -a --format '{{.Names}} {{.Status}}'` | list every container, stopped ones too, as name and status only |

```bash on:srv1
podman run reg1:5000/library/alpine:3.25 sh -c 'echo hello from $(hostname); exit 5'; echo "exit code: $?"
podman run --rm reg1:5000/library/alpine:3.25 echo gone afterwards
podman ps -a --format '{{.Names}} {{.Status}}'
```

```text
hello from 9006ed00883d
exit code: 5
gone afterwards
nightly-import Exited (3) 6 minutes ago
optimistic_proskuriakova Exited (5) Less than a second ago
```

Line by line: the container's hostname is its short ID, `9006ed00883d`. `podman run` handed back the script's exit code, 5, so your shell saw it in `$?`. The `--rm` container printed its line and was removed. The list shows two stopped containers: the colleague's `nightly-import`, and your first container under a random name, with its code 5 in `Exited (5)`. The `--rm` one isn't there. Your IDs and names will differ.

<details class="deeper"><summary>Going deeper: exit codes that Podman makes up</summary>

Normally podman run passes on the code of your program. Sometimes the program never ran, and then Podman has to report that itself. It uses three numbers, and says that it follows the example of the chroot command ([podman-run(1)](https://docs.podman.io/en/latest/markdown/podman-run.1.html)):

- **125**: Podman itself failed, for example because of an option it doesn't know.
- **126**: the program was found but couldn't be run.
- **127**: the program wasn't found in the container.

The last two are older than containers. The standard for the Unix shell sets them for the same two cases, and asks other programs that start commands to use the same numbers ([Portable Operating System Interface (POSIX), shell](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html)). A script can therefore treat a failed start in a container like a failed start in a shell.

The weak point is that nothing stops your own program from ending with 125 or 127 as well. If you write one, choose small numbers, like the 3 and the 5 in this lab.

</details>

**Predict.** A container exits when its PID 1 exits. What must `ticker`'s command do so the container keeps running in the background?

**Task 1.** Start a container named `ticker` in the background, from `reg1:5000/library/alpine:3.25`, that prints the date every two seconds and never ends.

The command is a shell loop: `while :; do …; done` repeats forever, because `:` is a command that always succeeds. Each round runs `date` and then `sleep 2`. `-d` puts the container in the background and `--name ticker` names it. `podman ps` then lists the containers that are running.

```bash on:srv1
podman run -d --name ticker reg1:5000/library/alpine:3.25 sh -c 'while :; do date; sleep 2; done'
podman ps
```

### What happened

```text
88df3f2e1f7f84bd55134e240c1a052dc16965fe1f4f03e6f55a6dfce41ded6d
CONTAINER ID  IMAGE                          COMMAND               CREATED        STATUS        PORTS       NAMES
88df3f2e1f7f  reg1:5000/library/alpine:3.25  sh -c while :; do...  5 seconds ago  Up 5 seconds              ticker
```

`-d` printed the full container ID and gave you the prompt back. `podman ps` lists running containers only. Its columns are the short ID (the first 12 characters of the full one), the image, the command (cut short), when the container was created, its state (`Up 5 seconds`: running for five seconds), any published ports (none here) and the name.

The loop never ends, so PID 1 never exits, and the container keeps running. If you had given it `date` alone, it would print once and exit, and `podman ps` would show nothing.

```quiz
question: "You run podman run -d --name job reg1:5000/library/alpine:3.25 echo done. A minute later podman ps doesn't list job. Why?"
choices:
  - text: "echo ended at once, so PID 1 exited and the container stopped; podman ps -a still lists it"
    correct: true
    why: "A container runs exactly as long as its main process. -d only means podman doesn't wait for it."
  - text: "-d removes the container when it exits"
    why: "That is --rm. A detached container stays after it exits unless you add --rm."
  - text: "The image was pulled again and replaced it"
    why: "Pulling doesn't touch containers. The container exited on its own."
```

## Part 2 — What a stopped container left behind

### The idea

A stopped container is evidence: Podman kept its exit code and everything it printed. Four commands read that evidence, or look inside a running container:

| Command | What it shows |
|---|---|
| `podman ps -a` | every container, stopped ones too; a stopped one shows `Exited (N)`, where N is the exit code (podman-ps(1)) |
| `podman logs NAME` | what the container wrote to its standard output and standard error, even after it stopped (podman-logs(1)); `-f` follows new lines, `--tail N` shows the last N |
| `podman inspect NAME` | everything Podman knows about the container, as JavaScript Object Notation (JSON); `--format` picks single fields (podman-inspect(1)) |
| `podman exec NAME COMMAND` | runs one more command inside a running container, in its namespaces (podman-exec(1)) |

Standard output and standard error are a program's two output channels: normal messages go to the first, error messages to the second.

```show
title: "conmon keeps the record"
text: "Step through the processes on srv1, and what is left of nightly-import after its process ended."
simplifies: "Two containers; other processes and the random-named container from Part 1 are left out. Your PIDs will differ."
scene:
  type: tree
  from: "containers-podman-run, the README's run, Podman 5.4 on Debian 13"
  nodes:
    - {id: sysd, label: "srv1's systemd, PID 1"}
    - {id: conmon, parent: sysd, label: "monitor: conmon, PID 800"}
    - {id: sh, parent: conmon, label: "sh -c while…, PID 802"}
    - {id: sleep, parent: sh, label: sleep 2}
    - {id: state, label: podman's records}
    - {id: nstate, parent: state, label: nightly-import}
    - {id: logs, parent: nstate, label: "its output (podman logs)"}
    - {id: ecode, parent: nstate, label: "exit code (ExitCode)"}
simulate:
  - caption: "ticker is running. ps -ef on srv1 shows its shell as PID 802, a child of conmon, PID 800, whose parent is srv1's systemd."
    mark: {conmon: {text: parent, tone: info}, sh: {text: ticker, tone: ok}}
  - caption: "Inside the container, podman exec ticker ps sees the same shell as PID 1, and its sleep 2 as a child. One process, two numbers."
    mark: {sh: {text: "PID 1 inside", tone: info}, sleep: {text: "7 inside", tone: muted}}
  - caption: "nightly-import has no process left: podman ps -a shows it as Exited (3). conmon collected what it printed and how it ended."
    mark: {nstate: {text: Exited (3), tone: bad}}
  - caption: "podman logs reads the two stored lines: reading /data/orders.csv, then cannot open /data/orders.csv."
    mark: {logs: {text: 2 lines, tone: info}}
  - caption: "podman inspect --format '{{.State.ExitCode}}' reads the stored code, 3, which Task 2 writes to a file."
    mark: {ecode: {text: "3", tone: bad}}
```

List every container, then read what `nightly-import` printed:

```bash on:srv1
podman ps -a
podman logs nightly-import
```

```text
CONTAINER ID  IMAGE                          COMMAND               CREATED        STATUS                    PORTS       NAMES
48192df26a3e  reg1:5000/library/alpine:3.25  sh -c echo "impor...  5 minutes ago  Exited (3) 5 minutes ago              nightly-import
import: reading /data/orders.csv
import: cannot open /data/orders.csv: No such file or directory
```

The output above shows only `nightly-import`, as the node had before Part 1. By now your list also shows `ticker` and the random-named container from Part 1. The `STATUS` column says `Exited (3)`: the import ended with exit code 3.

The two log lines say why. The import tried to read `/data/orders.csv`, and the second line, its error message, says that file doesn't exist. The file may well exist on the server, but the container never had it. That is a common first failure: a container sees only its own files, not the server's, unless you give it some (`containers-podman-volumes`).

Now look inside the running `ticker`, from two sides. `podman exec ticker ps` runs `ps` inside the container, so it sees the container's own process list. The second command runs on `srv1` itself:

| Piece | Meaning |
|---|---|
| `ps -ef` | every process on `srv1`; the columns are user, PID, the parent's PID, processor use, start time, terminal, processor time used and the command |
| `grep -e '[c]onmon' -e '[w]hile'` | keep lines that contain `conmon` or `while`; the brackets stop `grep` from matching its own command line |
| `cut -c1-90` | keep the first 90 characters of each line |

```bash on:srv1
podman exec ticker ps
ps -ef | grep -e '[c]onmon' -e '[w]hile' | cut -c1-90
```

```text
PID   USER     TIME  COMMAND
    1 root      0:00 sh -c while :; do date; sleep 2; done
    7 root      0:00 sleep 2
    8 root      0:00 ps
root         800       1  0 06:42 ?        00:00:00 /usr/bin/conmon --api-version 1 -c 88d
root         802     800  0 06:42 ?        00:00:00 sh -c while :; do date; sleep 2; done
```

Inside, the loop's shell is PID 1, `sleep 2` is its current child, and `ps` itself is PID 8: `exec` added it to the container's namespaces. On `srv1` the same shell is PID 802. Its parent (the third column) is `conmon`, PID 800, and `conmon`'s parent is PID 1, `srv1`'s systemd. One process, two numbers: this is the nesting from "What's real here". Your numbers will differ.

**Predict.** Where will you read `nightly-import`'s exit code so a script could use it, without picking it out of the `STATUS` column?

**Task 2.** Write the exit code of `nightly-import` into `/root/answers/nightly-exit`.

`--format '{{.State.ExitCode}}'` picks one field out of the JSON: `ExitCode`, inside the `State` section. `>` writes the result into the file, and `cat` shows it.

```bash on:srv1
podman inspect nightly-import --format '{{.State.ExitCode}}' > /root/answers/nightly-exit
cat /root/answers/nightly-exit
```

### What happened

```text
3
```

The file holds `3`, the number the import's script ended with. The script chose 3 to mean "input missing"; Podman only keeps and passes on the number, the same way your shell's `$?` showed 5 after `podman run` in Part 1. A script can now act on it without parsing the `STATUS` column.

<details class="deeper"><summary>Going deeper: other fields</summary>

`--format` takes a template, in the Go language's template syntax, over the JSON that `podman inspect` prints. Other fields work the same way: `{{.State.Status}}` gives `exited`, and `{{.State.FinishedAt}}` the time it ended.

</details>

```quiz
question: "podman logs nightly-import works although the container stopped hours ago. Where did the lines come from?"
choices:
  - text: "conmon collected the container's output while it ran and stored it; podman logs reads what was stored"
    correct: true
    why: "podman-logs(1) reads the stored logs; nothing needs to run. Here they are in the journal."
  - text: "podman logs restarts the container and records it again"
    why: "That would run the import a second time. podman logs only reads."
  - text: "From the image, which stores every container's output"
    why: "Images are read-only and shared; output belongs to one container."
```

## Part 3 — Stop and remove, and why stopping can take ten seconds

### The idea

Stopping a container is a polite request first and a forced kill later. `podman stop` sends the container's stop signal to PID 1: `SIGTERM` by default, which asks a program to finish up and exit. It waits up to 10 seconds for the container to end, then sends `SIGKILL`, which ends it with no say in the matter (podman-stop(1)).

| Command | What it does |
|---|---|
| `podman stop NAME` | `SIGTERM`, a wait of up to 10 seconds (`-t SECONDS` changes it), then `SIGKILL` |
| `podman rm NAME` | removes a stopped container, with its writable layer and logs (podman-rm(1)); `-f` stops it first |
| `podman container prune` | removes every container that isn't running (podman-container-prune(1)) |

**Why the wait often takes the full ten seconds.** A program can set a **handler** for a signal: its own code that runs when the signal arrives. A normal process with no handler for `SIGTERM` dies of it.

PID 1 of a namespace is protected, though: the kernel delivers a signal to it only if it has set a handler for that signal. The exceptions are `SIGKILL` and `SIGSTOP` sent from outside the namespace (pid_namespaces(7)). `sh` as PID 1 sets no handler for `SIGTERM`, so the polite request is dropped, and the shell is killed at the deadline.

**Why protect PID 1 at all?** Because everything depends on it. When the first process of a PID namespace ends, the kernel kills every other process in it. The manual page gives the reason for the special rule: it stops members of the namespace from killing their init process by accident ([pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html)). The lesson's own reading: the rule suits a real init program, which sets up its signal handling. In a container, an ordinary program lands in that place, and it may never have been written for the job.

**The fix is a small init program.** `--init` puts a tiny init program at PID 1, and your command runs as its child. Debian ships `catatonit`, which Podman mounts as `/run/podman-init`. It handles `SIGTERM` by passing it on to your command, which is not PID 1 and so dies of it at once.

<details class="deeper"><summary>Going deeper: the other job of PID 1</summary>

Signals are half of the story. When a process ends, a small record with its exit code stays until its parent collects it. Until then the process shows up as a **zombie**. If the parent ends first, the orphan is given to PID 1, which is expected to collect such records. A real init does. An application that happens to be PID 1 usually doesn't, because it has no idea that these children exist. Hongli Lai described this in 2015 as a common fault in container images: zombies pile up, and each one keeps a place in the process table ([Lai](https://web.archive.org/web/2023/https://blog.phusion.nl/2015/01/20/docker-and-the-pid-1-zombie-reaping-problem/)).

A container init therefore does two things: it passes signals on, and it collects orphans. Tini and catatonit are two such programs. The page for catatonit calls it so simple that it is "effectively brain-dead" ([catatonit](https://github.com/openSUSE/catatonit)). The lesson's own reading of why that is useful: the most important process in the container should have as little in it as possible that can go wrong.

You don't always need one. A program that handles its own signals and starts no children is fine as PID 1.

</details>

```show
title: "podman stop, and an init that listens"
text: "Step through stopping t3, with sleep as PID 1, and t2, started with --init."
simplifies: "The 10-second wait is not drawn to scale, and the cleanup conmon does afterwards is left out. Timings are the real lines of time."
scene:
  type: ladder
  from: "containers-podman-run, the README's run, Podman 5.4 on Debian 13"
  parties: [{stop: podman stop}, {pid1: PID 1 (container)}, {child: its child}]
simulate:
  - caption: "t3 runs sleep 600 as PID 1, with no init. podman stop sends SIGTERM. sleep set no handler for it, and the kernel delivers a signal to a namespace's PID 1 only if it has one, so it is dropped."
    mark: {pid1: "sleep 600"}
    send: [{from: stop, to: pid1, label: SIGTERM, drop: no handler}]
  - caption: "After 10 seconds Podman warns that SIGTERM failed to stop t3, and sends SIGKILL, which can't be ignored."
    send: [{from: stop, to: pid1, label: SIGKILL, color: "#c92a2a"}]
  - caption: "t3 is gone; the stop took real 0m10.119s."
    mark: {pid1: "killed · 10.119 s"}
  - caption: "t2 runs with --init: /run/podman-init (catatonit) is PID 1, and the shell loop is PID 2, its child."
    mark: {pid1: /run/podman-init, child: "PID 2: sh -c while…"}
  - caption: "catatonit has a handler: it passes SIGTERM on to the shell. The shell is not PID 1, so the kernel delivers it and the shell dies of it."
    send: [{from: stop, to: pid1, label: SIGTERM, color: "#2b8a3e"}, {from: pid1, to: child, label: "catatonit passes SIGTERM on to sh", color: "#2b8a3e", at: 0.5}]
  - caption: "t2 stopped in real 0m0.083s, under a tenth of a second."
    mark: {pid1: "stopped · 0.083 s", child: exited}
```

Try both on throwaway containers, not on `ticker`. `t3` runs `sleep 600` as PID 1, with no init. `t2` runs a shell loop with `--init`. `time` in front of a command reports how long it took; the `real` line is the wall-clock time. At the end, `podman rm` removes both.

```bash on:srv1
podman run -d --name t3 reg1:5000/library/alpine:3.25 sleep 600
time podman stop t3
podman run -d --name t2 --init reg1:5000/library/alpine:3.25 sh -c 'while :; do sleep 1; done'
podman exec t2 ps
time podman stop t2
podman rm t2 t3
```

```text
time="2026-12-16T06:42:10Z" level=warning msg="StopSignal SIGTERM failed to stop container t3 in 10 seconds, resorting to SIGKILL"
t3

real	0m10.119s
PID   USER     TIME  COMMAND
    1 root      0:00 /run/podman-init -- sh -c while :; do sleep 1; done
    2 root      0:00 sh -c while :; do sleep 1; done
    3 root      0:00 sleep 1
    4 root      0:00 ps
t2

real	0m0.083s
```

(The `time` output is trimmed to the `real` lines.)

- **`t3`, no init.** `sleep` as PID 1 has no `SIGTERM` handler either. Podman waited the full ten seconds, printed a warning that it was "resorting to SIGKILL", and the stop took 10.119 seconds.
- **`t2`, with `--init`.** The `ps` list shows `/run/podman-init` as PID 1 and the shell as PID 2, its child. The stop took 0.083 seconds: under a tenth of a second.

Giving the container a terminal (`podman run -t`) instead did not help here: measured, it still waited the full ten seconds. For your own containers this means: if a stop always takes exactly the timeout, PID 1 is probably ignoring `SIGTERM`, and `--init` is the first thing to try.

**Predict.** `ticker` runs and `nightly-import` is stopped. What does `podman container prune` remove, and what does `podman rm ticker` do?

**Task 3.** Remove the finished `nightly-import`, and leave `ticker` running:

```bash on:srv1
podman rm nightly-import
podman ps -a
```

### What happened

```text
nightly-import
CONTAINER ID  IMAGE                          COMMAND               CREATED             STATUS             PORTS       NAMES
88df3f2e1f7f  reg1:5000/library/alpine:3.25  sh -c while :; do...  About a minute ago  Up About a minute              ticker
```

`podman rm` printed the name it removed, and `ticker` still runs. The output above shows only `ticker`, but unless you ran `podman container prune`, your list also still shows the random-named container from Part 1, `Exited (5)`.

`nightly-import`'s state and exit code went with it: `podman logs nightly-import` now answers "no such container".

<details class="deeper"><summary>Going deeper: the log lines outlive the container</summary>

On these nodes Podman hands container output to the journal, systemd's log store (`podman inspect ticker --format '{{.HostConfig.LogConfig.Type}}'` prints `journald`). So the lines stay in `srv1`'s journal after the container is gone: `journalctl CONTAINER_NAME=nightly-import -o cat` still prints both.

</details>

A running container is protected. `podman rm ticker` would refuse ("cannot remove container … as it is running … container state improper"). That guard is what makes `podman container prune -f` safe to run while containers are working: here it removed `nightly-import` and the random-named one from Part 1, and left `ticker` alone. If you stopped `ticker` to experiment, `podman start ticker` starts the same container again.

```quiz
question: "podman ps -a shows a container as Exited (137). What most likely happened?"
choices:
  - text: "It was killed with SIGKILL (128 + 9), for example by podman stop after the 10-second wait"
    correct: true
    why: "A shell reports death by signal N as 128 + N; SIGKILL is 9."
  - text: "The program returned 137 because the image is broken"
    why: "Possible in theory, but 137 is the classic sign of SIGKILL, as the warning from podman stop showed."
  - text: "It ran out of disk space"
    why: "Disk space errors show up in the logs with the program's own exit code."
```

## Summary

- A full image name gives the registry, the repository and the tag. You saw a short name go to Docker Hub and fail, and the full name come from the lab's registry.
- A container runs exactly as long as its main process. You kept one running with a loop that never ends.
- By default a run stays in the foreground and hands back the program's exit code. Detached, it returns at once and leaves the container in the background.
- A stopped container is evidence. You read its state, its output and its exit code after it had ended.
- The same process has two numbers: PID 1 inside the container, and an ordinary PID on the server, under conmon.
- Stopping sends SIGTERM, waits up to 10 seconds, then sends SIGKILL. A PID 1 without a handler never receives the first signal; an init program does, and passes it on.
- Removing a container deletes its state and its writable layer. A running container is protected from a plain remove and from prune.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Short name | An image name without a registry, which Podman has to resolve | Short names, and why you spell the name out |
| Alias | A table entry that maps one short name to one full name | Short names, and why you spell the name out |
| Daemon | A program that runs in the background all the time, waiting for work | Podman has no daemon |
| Runtime | The program, here crun, that starts the container to a common standard | Podman has no daemon |
| conmon | The monitor that stays as the container's parent, stores its output and records its exit code | Podman has no daemon |
| Exit code | The number a process ends with; 0 means success | A container's life |
| Foreground, detached | Waiting for the container's output and end, or getting the prompt back at once | Part 1 |
| Signal handler | A program's own code that runs when a signal arrives | Part 3 |
| Init program | A tiny PID 1 that passes signals on to your command | Part 3 |

## Verify

```console
labctl check containers-podman-run
```

The **Checks** panel runs the same checks.

## Security lens

- Spell out image names. A short name is resolved by a search list or alias table: on a server with a search list of several registries, `podman pull app` could take an image from whichever registry answers first, possibly one an attacker controls. containers-registries.conf(5) warns about exactly this.
- `insecure = true` turns off TLS for that registry: anyone on the path can read or change images in transit. It is fine for a lab LAN, not for a registry across an untrusted network.
- Everything a container prints is stored. With the journal as log driver, a job that prints passwords or tokens leaves them in the journal even after `podman rm`, readable by everyone who may read the system journal.
- Everything in this lab ran as root, so each container's root is root on `srv1`, held in only by namespaces. Lab 3 runs containers as a normal user.

## Further consideration

1. `nightly-import` failed because it couldn't see `/data/orders.csv`. Who should have noticed, and how: what would you set up so a failed container gets a person's attention?
2. Your team wants to keep stopped containers for a week for their logs. What does that cost, and since the journal keeps the lines anyway, what would you agree on instead (how long, and who may read them)?

## Reference

- [Podman project site](https://podman.io/): a daemonless, open-source, Linux-native engine for OCI containers (Introduction)
- [Red Hat Enterprise Linux 9, Building, running, and managing containers](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/building_running_and_managing_containers/assembly_starting-with-containers_building-running-and-managing-containers), chapter 1: Podman, Buildah and Skopeo; Docker removed from RHEL 8 (Introduction)
- [podman(1)](https://docs.podman.io/en/latest/markdown/podman.1.html): no daemon, `conmon`, the commands (Concepts)
- [podman-pull(1)](https://docs.podman.io/en/latest/markdown/podman-pull.1.html), [podman-run(1)](https://docs.podman.io/en/latest/markdown/podman-run.1.html): full and short names, `-d`, `--name`, `--rm`, `--init` (Part 1, Part 3)
- [containers-registries.conf(5)](https://github.com/containers/image/blob/main/docs/containers-registries.conf.5.md): `unqualified-search-registries`, aliases, `insecure`, the warning that short names can be "spoofed, squatted or otherwise made insecure" (Concepts, Security lens)
- [podman-ps(1)](https://docs.podman.io/en/latest/markdown/podman-ps.1.html), [podman-logs(1)](https://docs.podman.io/en/latest/markdown/podman-logs.1.html), [podman-inspect(1)](https://docs.podman.io/en/latest/markdown/podman-inspect.1.html), [podman-exec(1)](https://docs.podman.io/en/latest/markdown/podman-exec.1.html) (Part 2)
- [podman-stop(1)](https://docs.podman.io/en/latest/markdown/podman-stop.1.html), [podman-rm(1)](https://docs.podman.io/en/latest/markdown/podman-rm.1.html), [podman-container-prune(1)](https://docs.podman.io/en/latest/markdown/podman-container-prune.1.html): the stop signal, the 10-second wait, removal (Part 3)
- [pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html): nested PID namespaces, one process ID per layer (Concepts); signals to a namespace's PID 1 (Part 3)
- [containers-storage.conf(5)](https://github.com/containers/storage/blob/main/docs/containers-storage.conf.5.md): the overlay storage driver (Concepts)
- [OCI runtime specification](https://github.com/opencontainers/runtime-spec): what `crun` implements (Concepts)
- [Docker Engine security](https://docs.docker.com/engine/security/): the daemon needs root, and who should control it (Concepts)
- Dan Walsh, ["Make systemd better for Podman with Quadlet"](https://www.redhat.com/en/blog/quadlet-podman), Red Hat, 17 February 2023: containers as child processes that systemd can follow (Concepts)
- [conmon](https://github.com/containers/conmon), project page: detaching, holding the output open, the log and the exit code (Concepts)
- Valentin Rothberg, ["Container image short names in Podman"](https://www.redhat.com/en/blog/container-image-short-names), Red Hat, 24 November 2020: why a search list, its risk, and aliases (Concepts)
- [POSIX, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html), section 2.8.2: exit codes 126 and 127 (Part 1)
- Hongli Lai, ["Docker and the PID 1 zombie reaping problem"](https://web.archive.org/web/2023/https://blog.phusion.nl/2015/01/20/docker-and-the-pid-1-zombie-reaping-problem/), Phusion, 20 January 2015: orphans and zombies in containers (Part 3)
- [catatonit](https://github.com/openSUSE/catatonit), project page: a container init that is kept as simple as possible (Part 3)
