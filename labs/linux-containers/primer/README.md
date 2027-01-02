# Containers, images and virtual machines

## Introduction

**The problem: sharing one server safely.** A modern server can easily run ten different applications at once. Put them all on the same operating system, though, and they quickly get in each other's way. One app wants an older library while another needs a newer version. One process leaks memory and crashes everything else. Two services try to listen on the same network port.

Linux gives you two main ways to keep workloads apart on one machine: **containers** and **virtual machines (VMs)**.

- **A container** is an ordinary Linux process. The server's kernel puts walls around what the process can see and puts a budget on what it can use. It starts from a read-only package of files called an **image**, fetched from a server called a **registry**.
- **A virtual machine** pretends to be a whole computer in software. It gets virtual processors, memory and disks, and it boots its own kernel.

**Where containers came from.** The wish to wall a program off on a shared machine is old. Unix has long had **chroot**, which gives a process a different directory as its root. Its manual page says it changes an ingredient in pathname resolution "and does nothing else" ([chroot(2)](https://man7.org/linux/man-pages/man2/chroot.2.html)). So the process still sees every other process and shares the network.

That wasn't enough for companies renting out web servers, who wanted each customer to manage their own software without touching anyone else's. Poul-Henning Kamp and Robert Watson described the answer built for the FreeBSD operating system, the **jail**: a chroot that also confines processes, networking and even the root user ([Kamp and Watson](http://phk.freebsd.dk/pubs/sane2000-jail.pdf)). Their paper dates from 2000 and describes the jail in FreeBSD 4.0. A Linux container answers the same question with separate parts, one kind of wall at a time.

The kernel features behind containers are older than the tools that made them popular. Docker, introduced in 2013, shipped an application together with all the files it needs as one image, and ran it as an ordinary process on those features. **Podman**, the container engine this module uses, runs such images the same way. The first section, "A container is a process", steps through how that came about.

**Where they're used today.** Kubernetes, which Google open-sourced in 2014, describes itself as a platform for managing containerized workloads and services ([Kubernetes overview](https://kubernetes.io/docs/concepts/overview/)). The two kinds of isolation are often combined. Amazon Web Services (AWS) runs its Lambda and Fargate services, where customers run functions and containers, inside Firecracker's small virtual machines; the Firecracker paper reports millions of production workloads on it ([Agache and others](https://www.usenix.org/conference/nsdi20/presentation/agache)). PYITE works that way too: its lab nodes are containers inside one virtual machine, as the section on virtual machines shows.

**Where this lesson fits.** This lesson explains the building blocks of a container, how images and registries work, how a normal user can run containers without root privileges, and how containers differ from virtual machines. It is the first lesson of the Containers and virtual machines module. The hands-on `containers-podman` series comes next (`containers-podman-run`, `containers-podman-images`, `containers-podman-volumes`, `containers-podman-services`), then the readings `containers-reading-vms` and `containers-reading-provisioning`, and last `containers-troubleshooting`.

## Before you start

- `systemd-primer`: what a Linux process and a systemd unit are.
- Basic networking: what an IP (Internet Protocol) address, a port and a hostname are. No container experience is needed.

Along the way you'll see real commands and what they printed, each one explained. You don't type them here; the hands-on Podman labs that follow are where you do. Every output block below was captured on a lab node (Debian 13, Podman 5.4.2). Numbers such as process identifiers and container IDs will differ on yours.

A line starting with `#` is typed as root on the server. A line starting with `$` is typed as a normal user. The lines below a command are what it printed.

## Concepts for this lesson

- **Namespace**: a kernel feature that gives a group of processes a private view of one global resource, such as the process list or the hostname.
- **Control group (cgroup)**: a kernel grouping of processes whose resource use—such as memory or processor time—can be measured and limited.
- **Container**: one or more processes running in their own namespaces and control group, using a root file system built from an image.
- **Image**: a read-only template for containers. It holds a stack of file system layers plus a small configuration file that says what to run.
- **Layer**: one set of file changes (files added, changed or deleted) stacked on top of the layers below it.
- **Registry**: a server that stores images and hands them out over the Hypertext Transfer Protocol (HTTP).
- **Rootless container**: a container started by a normal user, where "root" inside the container maps to that normal user outside.
- **Virtual machine (VM)**: a whole computer simulated in software, with virtual processors, memory and devices, that boots its own kernel.

## A container is a process

**The plain idea.** Picture a hotel. Every guest shares the same building, plumbing and electricity. Yet each room has its own door number, phone extension and minibar, and from inside a room you can't see the others. The Linux kernel is the building; a container is a room.

Where the analogy stops being true: hotel walls are physical. Container walls are just the kernel's bookkeeping. Because every container shares the same kernel, a serious flaw in that kernel can break through every wall at once.

**Namespaces are the walls.** The `namespaces(7)` manual page explains that a namespace wraps a global system resource so the processes inside appear to have their own private copy of it. Linux provides eight namespace types. The table uses the short names that the `lsns` command prints (you'll meet it below):

| Namespace | What the processes inside get their own copy of |
|---|---|
| `mnt` | the list of mounted file systems, giving the container its own root directory |
| `pid` | process identifiers (PIDs): the first process inside becomes PID 1 |
| `net` | network interfaces, addresses, routes, firewall rules and ports |
| `uts` | the hostname and domain name |
| `ipc` | objects processes use to talk to each other, such as shared memory and message queues |
| `user` | user and group IDs: root inside can map to a normal user outside |
| `cgroup` | the view of the control group tree, so the container sees its own group as the root |
| `time` | the boot-time clock and the monotonic clock (a clock that only ticks forward and never jumps) |

**Why the kernel grew them.** A process ID, a hostname or a port number is a *global name*: only one process on the machine can hold it. That hurts as soon as two applications want the same name. Eric Biederman, who worked on high-performance clusters, met it when moving a running application to another machine: the process IDs it was using might already be taken there. His 2006 paper proposed letting the kernel hold several copies of each set of names, so that two things can have the same name ([Biederman](https://www.kernel.org/doc/ols/2006/ols2006v1-pages-101-112.pdf)).

The alternative was one virtual machine per application, and the paper weighs that too. A hypervisor, the program that runs virtual machines, costs some performance, and virtual machines don't easily share resources with each other. Namespaces avoid both, because there is still only one kernel. The price is that every global name in that kernel has to be found and wrapped, one kind at a time.

**How a container starts.** Unlike Docker, Podman has no long-running daemon (a background service that stays running all the time). When you start a container with Podman, it hands the work to a **container runtime**.

The runtime follows the **Open Container Initiative (OCI)** runtime specification. That specification is the agreed contract for turning a root file system and a configuration file into a running container. On the lab nodes (Debian 13 with Podman 5.4.2), the runtime is `crun`. `crun` creates the namespaces and starts the container's program. Podman and `crun` then exit, leaving a small monitor process called `conmon` behind as the container's parent to record its exit status.

**Why so many small programs?** A standard contract lets the parts be swapped. Docker's own runtime, runc, and the crun runtime follow the same contract, so Podman can use either ([crun](https://github.com/containers/crun)).

<details class="deeper"><summary>Going deeper: where the common contract came from</summary>

**The Open Container Initiative.** Docker, CoreOS and others set up the OCI in June 2015, under the Linux Foundation, to agree on open standards for container formats and runtimes. Docker gave it the runtime it already had, runc ([OCI](https://opencontainers.org/about/overview/)). The author of crun wrote his in the C language because he considers C a better fit than Go for a low-level program that starts processes ([crun](https://github.com/containers/crun)).

</details>

The monitor exists because Podman doesn't stay. Something has to hold the container's output open, write its log and be there to collect the exit code. Keeping that job in one tiny process per container means the program that started the container can end, or be upgraded, while the container carries on ([conmon](https://github.com/containers/conmon)).

**Inside versus outside.** You can watch all of this from the server. Here root starts a container named `web1` from the Alpine Linux 3.25 image, running a program that just sleeps for an hour. Then it asks the container for its process list:

```console
# podman run -d --name web1 docker.io/library/alpine:3.25 sleep 3600
cb6d830b08d23a70e42936815887a6c51ab2659da8ea1563ae9f88f7ef0a58cc
# podman exec web1 ps
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 3600
    2 root      0:00 ps
```

| Part | What it means |
|---|---|
| `podman run` | create a new container from an image and start it |
| `-d` | "detached": run it in the background and give the prompt back |
| `--name web1` | the name you'll use for the container in later commands |
| `docker.io/library/alpine:3.25` | the image: registry `docker.io`, repository `library/alpine`, tag `3.25` |
| `sleep 3600` | the program to run inside: wait 3600 seconds, then exit |
| `podman exec web1 ps` | run one more program, `ps` (list processes), inside the running container `web1`, in its namespaces |

The long hexadecimal line is the new container's ID; Podman prints it when `-d` sends the container to the background. The `ps` output is the view from inside the walls. Only two processes exist there: `sleep` is PID 1, and `ps` itself is PID 2. `USER` is who runs each one, `TIME` is the processor time it has used so far, and `COMMAND` is the program. You run `podman run`, `podman exec` and `ps` yourself in `containers-podman-run`.

From the server's side, the same `sleep` is just an ordinary process with an ordinary PID:

```console
# ps -o pid,ppid,user,cmd -p 731
    PID    PPID USER     CMD
    731     729 root     sleep 3600
```

- `ps` lists processes; `-p 731` limits it to the process with PID 731.
- `-o pid,ppid,user,cmd` chooses the columns: the PID, the **parent** PID (`PPID`, the process that started it), the user, and the command line.

On the server, `sleep` is PID 731, not 1. Its parent, 729, is `conmon`, and `conmon`'s own parent is the server's PID 1, `systemd`.

**Telling namespaces apart.** Each namespace a process belongs to appears as a link under `/proc/PID/ns`, one link per type, with a number in brackets. `ls -l /proc/731/ns/net`, for example, shows where process 731's network namespace link points, number included. Two processes share a namespace if and only if those numbers match. The `lsns` tool (list namespaces) reads those links for you. `-p 731` asks for the namespaces of process 731:

```console
# lsns -p 731
        NS TYPE   NPROCS   PID USER COMMAND
4026531834 time       35     1 root /sbin/init
4026531837 user       35     1 root /sbin/init
4026535759 net         1   731 root sleep 3600
4026535868 mnt         1   731 root sleep 3600
4026535869 uts         1   731 root sleep 3600
4026535870 ipc         1   731 root sleep 3600
4026535871 pid         1   731 root sleep 3600
4026535872 cgroup      1   731 root sleep 3600
```

| Column | What it means |
|---|---|
| `NS` | the namespace's number, the one in brackets in `/proc/PID/ns` |
| `TYPE` | which of the eight namespace types it is |
| `NPROCS` | how many processes on the server are in this namespace |
| `PID`, `USER`, `COMMAND` | the first process in the namespace (the lowest PID), who runs it, and its command |

Read the `NPROCS` column first. Six namespaces, `net`, `mnt`, `uts`, `ipc`, `pid` and `cgroup`, hold just one process: they belong to the container alone. The other two, `time` and `user`, hold 35 processes, starting with the server's own `/sbin/init`. So the container shares them with `init` and 33 other processes on the host.

Because it shares the host's user namespace, root inside a root-started container is the server's real root. That is one reason the "Rootless containers" section below matters.

```mermaid
flowchart TD
  P["podman run"] -->|"asks"| R["crun, the container runtime"]
  R -->|"creates namespaces, starts"| S["sleep 3600<br/>host PID 731, PID 1 inside"]
  C["conmon, PID 729"] -->|"parent of"| S
  I["systemd, PID 1 of the server"] -->|"parent of"| C
```

```show
title: podman run turns a program into a container
text: You run podman run -d --name web1 alpine sleep 3600 as root on the server.
simplifies: Mounting the image's layers, the network setup and the control group are folded into single steps; the PIDs are the ones measured once and will differ on your node.
stage:
  nodes:
    podman: {at: [60, 40], icon: "⚙", label: "podman"}
    crun: {at: [420, 40], icon: "⚙", label: "crun · runtime"}
    conmon: {at: [60, 240], icon: "⚙", label: "conmon · PID 729"}
    sleep: {at: [420, 240], kind: server, label: "sleep · PID 731"}
  links: [podman-crun, podman-conmon, crun-sleep, conmon-sleep]
tables:
  "what the process sees":
    columns: [resource, value]
    rows: []
simulate:
  - caption: Podman reads the image, prepares its root file system and starts conmon, which will watch the container after Podman exits.
    send: [{from: podman, to: conmon, label: start, color: "#1c7ed6"}]
  - caption: Podman asks crun to create the container. crun makes new mnt, pid, net, uts, ipc and cgroup namespaces.
    send: [{from: podman, to: crun, label: create, color: "#1c7ed6"}]
    ports: {crun:sleep: {text: "6 new namespaces", tone: info}}
  - caption: crun starts sleep inside them. On the server it is PID 731; inside its PID namespace it is PID 1.
    send: [{from: crun, to: sleep, label: "execve(sleep)", color: "#1c7ed6"}]
    tables: {"what the process sees": {set: [[PID, "1"], [hostname, "cb6d830b08d2"], [root directory, "the alpine image"]]}}
  - caption: Podman and crun exit. conmon stays as the container's parent and records its exit status when sleep ends. What is left is an ordinary process on the server, PID 731 under conmon, kept apart from everything else only by its namespaces.
    ports: {conmon:sleep: {text: parent, tone: ok}, crun:sleep: null}
```

**One kernel.** Every container on a server runs on the server's own kernel. The container above holds Alpine Linux 3.25.1 files on a Debian 13 server. Yet asking for the kernel release gives the exact same answer inside and outside:

```console
# podman exec web1 uname -r
6.8.0-151-generic
# uname -r
6.8.0-151-generic
```

`uname` prints facts about the running kernel; `-r` asks for its release (version) string. The first line asks from inside `web1`, the second from the server. Both print `6.8.0-151-generic`, because there is only one kernel to ask.

**What sharing one kernel costs.** It is what makes a container light: there is no second system to boot and nothing to emulate. It is also the weak point.

Everything a container does goes through system calls to the kernel that every other container uses. You can block system calls to shrink that risk, but block too many and ordinary programs stop working.

The team behind Firecracker, Amazon's small virtual machine monitor, calls this a basic trade between security and compatibility. They built a lighter kind of virtual machine because they didn't want to make it ([Agache and others](https://www.usenix.org/system/files/nsdi20-paper-agache.pdf)).

The risk is real, and it isn't only in the kernel. In February 2019 a flaw in runc let a malicious container overwrite the runtime's own program file on the host, and so gain root there. The announcement notes that a correctly used user namespace blocked the attack, because the host's root wasn't mapped into the container ([Sarai](https://www.openwall.com/lists/oss-security/2019/02/11/2)). Keep that in mind for the "Rootless containers" section.

<details class="deeper"><summary>Going deeper: how the namespaces arrived</summary>

Linux never gained "containers" in one release. The parts arrived over more than ten years, as Michael Kerrisk's series on namespaces sets out ([LWN, 2013](https://lwn.net/Articles/531114/)):

- **Mount namespaces** came first, in Linux 2.4.19 (2002). The flag that asks for one is called simply "new namespace", because nobody expected that there would be other kinds.
- **Hostname and inter-process communication (IPC) namespaces** followed in 2.6.19. The odd short name uts goes back to "UNIX Time-sharing System", which named the kernel structure that holds the hostname.
- **PID namespaces** came in 2.6.24. A container can move to another machine and keep its process IDs, and it can have a PID 1 of its own.
- **Network namespaces** started in 2.6.24 and were mostly complete by 2.6.29. Two web servers can then each listen on port 80, one in each namespace.
- **User namespaces** started in 2.6.23 and were finished in 3.8, in February 2013. From 3.8 on, a process with no privileges can create one, and that is what rootless containers are built on.

The order explains something you saw above: a container picks its walls one by one. Nothing in the kernel says "this is a container". A process that has new namespaces for everything except users and clocks, like the one in the listing above, is an ordinary combination.

</details>

**How containers got here.** The walls and budgets were in the kernel long before most administrators used them. Linux 2.6.24 (24 January 2008) merged **control groups**, written by Paul Menage, along with process ID and basic network namespaces.

On 15 March 2013, at PyCon, Solomon Hykes gave a lightning talk called "The Future of Linux Containers" about the containers his company, dotCloud, ran. The talk introduced Docker. The decision was to **ship an application together with all the files it needs as one image, and run it as an ordinary process inside namespaces and a control group**. Hykes later called Docker "a packaging system of its own". Podman runs such images on the same kernel features.

```show
title: "From kernel features to containers"
text: "Step through how the kernel pieces this lesson uses became the containers you run with Podman."
simplifies: "Three moments; LXC, the Open Container Initiative's founding and the many container engines are left out."
stage:
  nodes:
    dotcloud: {at: [40, 60], kind: cloud, label: dotCloud's own setup}
    docker: {at: [250, 30], icon: "📦", label: a Docker image}
    podman: {at: [460, 60], kind: host, label: Podman on Debian 13}
    kernel: {at: [250, 240], kind: server, label: the Linux kernel}
  links: [dotcloud-kernel, docker-kernel, podman-kernel]
tables:
  "running one app apart from the others":
    columns: [when, what you had, what it took]
    rows: []
simulate:
  - caption: "January 2008, Linux 2.6.24: control groups, PID namespaces and basic network namespaces are in the kernel (kernelnewbies). No everyday tool uses them yet."
    ports: {kernel:docker: {text: no everyday tool, tone: warn}}
    tables: {"running one app apart from the others": {set: [[Jan 2008, "cgroups, PID and net namespaces", "(no everyday tool yet)"]]}}
  - caption: "dotCloud uses Linux containers, but its setup is complicated enough that it isn't discussed in public (Hykes, PyCon 2013)."
    send: [{from: dotcloud, to: kernel, label: its own containers}]
    ports: {dotcloud:kernel: {text: too complicated, tone: bad}}
    tables: {"running one app apart from the others": {set: [[before 2013, dotCloud's own setup, too complicated to talk about]]}}
  - caption: "March 2013, PyCon: Solomon Hykes introduces Docker. The app and its files ship as one image, run as a process inside namespaces and a cgroup."
    send: [{from: docker, to: kernel, label: run as a process, color: "#2b8a3e"}]
    ports: {kernel:docker: null, docker:kernel: {text: one image, tone: ok}}
    tables: {"running one app apart from the others": {set: [[Mar 2013, Docker, one image per app]]}}
  - caption: "In the end that is what this module runs: Podman starts images as ordinary processes, walled by namespaces and budgeted by a cgroup."
    send: [{from: podman, to: kernel, label: run as a process, color: "#2b8a3e"}]
    ports: {podman:kernel: {text: same features, tone: ok}}
    tables: {"running one app apart from the others": {set: [[today, Podman on Debian 13, the same kernel features]]}}
```

```quiz
question: "From the server, `ls -l /proc/731/ns/net` and `ls -l /proc/1/ns/net` show different numbers in brackets. What does that tell you?"
choices:
  - text: "Process 731 is in a different network namespace from PID 1, so it has its own interfaces and routes"
    correct: true
    why: "Two processes share a namespace exactly when those numbers match; different numbers mean separate copies of the network stack."
  - text: "Process 731 runs a different kernel"
    why: "Namespaces split one kernel's resources; every container uses the server's kernel, as uname -r shows."
  - text: "Process 731 has no network at all"
    why: "A separate network namespace has its own interfaces; the lab container's eth0 had the address 10.88.0.2."
```

## Control groups: how much it may use

**The plain idea.** Namespaces control what a container can *see*. Control groups control how much it can *use*. Back at the hotel, the room door is the namespace. The circuit breaker on each room's electricity is the control group: one guest plugging in five heaters can't black out the whole floor.

**Why the kernel needed groups.** A limit on one process is easy to escape: start a second process. The kernel needed a way to say "this job, and everything it ever starts". By 2007 several projects had each proposed their own way of grouping processes, for resource control and for isolation. Paul Menage, at Google, argued that merging them as they stood would put the same tracking code into the kernel several times over. He proposed one general grouping mechanism that any kind of limit could plug into ([Menage](https://www.kernel.org/doc/ols/2007/ols2007v2-pages-45-58.pdf)).

So a control group isn't a small container. It is the counting and limiting half of one, and it is useful without the other half: the kernel's group scheduler uses control groups too ([Corbet](https://lwn.net/Articles/256389/)).

<details class="deeper"><summary>Going deeper: the name "control group"</summary>

**The name "control group".** Paul Menage's name for the mechanism was "process containers". It was changed to "control groups" before it was merged, because the name "containers" was too generic: the code is an important part of a container solution but far from the whole thing ([Corbet](https://lwn.net/Articles/256389/)).

</details>

**One tree of limits.** The `cgroups(7)` manual page describes control groups as a hierarchy of groups whose resource use can be limited and monitored. Modern Linux systems, including the lab nodes, use **cgroup version 2**.

In cgroup version 2, there is one tree mounted at `/sys/fs/cgroup`. Each directory is a group, and each file inside it controls a specific resource **controller**—memory, processor time, process count or disk input and output. A process belongs to one group, and any child process it forks is born into the same group.

<details class="deeper"><summary>Going deeper: why there is a version 2</summary>

Version 1 let an administrator build as many separate trees as they liked, one per controller if they wanted. A process could then be in one place in the memory tree and in a different place in the processor tree. The kernel documentation explains what went wrong with that ([cgroup v2 documentation](https://docs.kernel.org/admin-guide/cgroup-v2.html)):

- The freedom was hardly useful in practice. Every controller on a tree had to see the same groups, so most setups gave each controller its own tree, and managing programs had to repeat the same steps in every one.
- A controller used in one tree couldn't be used in the others.
- Each controller had grown its own style of files and its own rules for child groups.

Version 2 has a single tree. Its file names follow one pattern, such as memory.max and cpu.max, and the tree was declared stable in Linux 4.5 ([kernelnewbies, Linux 4.5](https://kernelnewbies.org/Linux_4.5)).

It also adds a rule: apart from the root group, a group that hands controllers to its children can't hold processes itself. Processes live only at the ends of the branches. Otherwise the kernel would have to decide how a group's own processes compete with its child groups ([cgroups(7)](https://man7.org/linux/man-pages/man7/cgroups.7.html)).

</details>

**How Podman sets a limit.** `/proc/PID/cgroup` shows which group a process belongs to. Podman asks `systemd` to manage control groups for it. For a root-started container, `systemd` creates a **scope** (a unit for processes started by another program) inside `machine.slice`, the slice reserved for containers and virtual machines.

Here is `web1`'s group, read once from the server and once from inside the container:

```console
# cat /proc/731/cgroup
0::/machine.slice/libpod-cb6d830b08d23a70e42936815887a6c51ab2659da8ea1563ae9f88f7ef0a58cc.scope/container
# podman exec web1 cat /proc/self/cgroup
0::/
```

- `cat` prints a file. `/proc/731/cgroup` is the group of process 731, the container's `sleep`, as the server sees it.
- Inside the container, `/proc/self` always means "the process reading this", here `cat` itself.
- Each line reads `hierarchy-ID:controllers:path`. In cgroup version 2 there is only one tree, so the line always starts `0::`, and the part after it is the path in the tree.

From the server the path is `/machine.slice/libpod-<container ID>.scope/container`: the scope is named after the container ID you saw from `podman run`. From inside, the same group is just `/`. That is the `cgroup` namespace at work: it hides the rest of the tree, so the container sees its own group as the root.

**A limit is a value in a file.** Setting a limit just writes a number into the group's settings file. Podman's `--memory 64m` option becomes the `memory.max` file, in bytes:

```console
# podman run --rm --memory 64m docker.io/library/alpine:3.25 cat /sys/fs/cgroup/memory.max
67108864
```

| Part | What it means |
|---|---|
| `--rm` | remove the container as soon as its program exits |
| `--memory 64m` | limit the container to 64 MiB of memory |
| `cat /sys/fs/cgroup/memory.max` | the program to run: print the memory limit of the container's own group, which the `cgroup` namespace shows at the top of `/sys/fs/cgroup` |

The answer, `67108864`, is 64 × 1024 × 1024: 64 MiB written out in bytes. According to the Linux cgroup v2 documentation, `memory.max` is a hard limit. If the group hits it and can't free memory, the kernel's **out-of-memory (OOM)** killer stops a process inside that group rather than harming the rest of the server.

**A gentler limit exists too.** Hitting the hard limit can kill a process, which is a harsh way to learn that a number was too small. Version 2 also has memory.high. A group that goes above it is slowed down and pushed to give memory back, but it never triggers the OOM killer ([cgroup v2 documentation](https://docs.kernel.org/admin-guide/cgroup-v2.html)). The hard limit protects the rest of the server; the softer one gives you, or a monitoring program, time to act first.

```show
title: A memory limit lives in the container's control group
text: "Step through a container started with --memory 64m, and find its limit from both sides: from the server, as a folder in the control-group tree, and from inside the container."
simplifies: "Only the memory limit is shown. The container ID is cut to its first digits, and the conmon process and its own group are left out. The server here is a lab node, so its /sys/fs/cgroup is the top of the tree it can see."
scene:
  type: tree
  from: "throwaway run, srv1 of containers-podman-run: podman run --memory 64m, Podman 5.4.2"
  nodes:
    - {id: root, label: "top: /sys/fs/cgroup"}
    - {id: slice, parent: root, label: "machine.slice/", hidden: true}
    - {id: scope, parent: slice, label: "libpod-cf1dfd1c….scope", hidden: true}
    - {id: ctr, parent: scope, label: "container/", hidden: true}
    - {id: proc, parent: ctr, label: "sleep 600, PID 407", hidden: true}
    - {id: inside, label: "seen from inside: 0::/", hidden: true}
simulate:
  - caption: "Root runs podman run -d --name memtest --memory 64m reg1:5000/library/alpine:3.25 sleep 600 on the lab server. Every control group is a folder under /sys/fs/cgroup."
  - caption: "Podman asks systemd for a scope, a group for the container, inside machine.slice, the branch of the tree that holds containers and virtual machines. The scope is named after the container ID, cf1dfd1c…."
    add: [slice, scope]
    mark: {slice: {text: containers and VMs, tone: info}}
  - caption: "The container's process, sleep as PID 407, sits in the container/ group under the scope: cat /proc/407/cgroup prints 0::/machine.slice/libpod-cf1dfd1c….scope/container."
    add: [ctr, proc]
    mark: {proc: {text: in this group, tone: info}}
  - caption: "The limit is a number in a file: memory.max holds 67108864 in the scope and in container/. That is 64 × 1024 × 1024, 64 MiB in bytes."
    mark: {scope: {text: "memory.max 67108864", tone: warn}, ctr: {text: "memory.max 67108864", tone: warn}}
  - caption: "Inside, the cgroup namespace makes the container's group look like the top: podman exec memtest cat /proc/self/cgroup prints 0::/, and /sys/fs/cgroup/memory.max there prints the same 67108864."
    add: [inside]
    mark: {inside: {text: "memory.max 67108864", tone: ok}}
  - caption: "Any child the process forks is born into the same group and shares the limit. If the group reaches it and can't free memory, the kernel's out-of-memory (OOM) killer stops a process inside this group, and the rest of the server is not harmed."
    mark: {ctr: {text: "shared by every child", tone: ok}}
```

```quiz
question: "A process in a container forks ten children. Can the children together use more memory than the container's memory limit?"
choices:
  - text: "Yes, each child gets its own limit"
    why: "Children are born into their parent's control group, and memory.max limits the whole group, not each process."
  - text: "No, they all sit in the same group and share its memory.max"
    correct: true
    why: "The limit belongs to the group; forking doesn't take a process out of it."
  - text: "Only if they run as root"
    why: "Being root inside the container doesn't move a process to another group; the limit still applies."
```

## Images and layers

**The plain idea.** Think of an image as a recipe card plus a stack of transparent plastic sheets. Each sheet holds some files. Lay them on top of each other and you see one complete file system, where a file on a higher sheet covers the same file below it. The recipe card says which program to start.

Where the analogy stops being true: real plastic sheets can't erase a file drawn on a sheet underneath. A container layer can, by placing a special marker file called a **whiteout** that hides the file below.

**What an image is made of.** The OCI image specification breaks every image into three pieces. Each piece is stored and fetched by its **digest**, a Secure Hash Algorithm (`SHA-256`) checksum of its content:

- **Layers**: each layer is a tar archive (a single bundled file) of file changes compared to the layers below it.
- **Configuration**: a small JavaScript Object Notation (JSON) file listing the default command to run, environment variables, and the digests of the unpacked layers in order (`rootfs.diff_ids`). The image's ID is the digest of this configuration file.
- **Manifest**: an index that lists the configuration and the layers by their digests.

Naming every piece by its content checksum brings two big benefits. First, if ten images share the same base layer, the server stores that layer only once. Second, if a piece is altered in transit, its checksum won't match its name.

The cost of naming by content is that nothing can be edited in place. Change one byte and you have a new piece with a new name, so every "change" to an image really makes another image.

<details class="deeper"><summary>Going deeper: when image IDs began to name the content</summary>

**Image IDs.** Docker's image IDs didn't always name the content. Only since Docker Engine 1.10, in February 2016, does the ID represent what is inside the image. Docker compared it with the way the Git version control system names its commits, and called it a security improvement: ask for an ID and you know what you will run ([Docker](https://www.docker.com/blog/docker-1-10/)).

</details>

**Building on existing layers.** The Alpine 3.25 image baked into the lab nodes has a single 9.11 MB layer containing Alpine's minimal root file system, plus one configuration setting that sets the default command to `/bin/sh`. `podman history` shows this. It lists the steps that made an image, one per row, newest first:

```console
# podman history docker.io/library/alpine:3.25
ID            CREATED       CREATED BY                                     SIZE        COMMENT
ab3fe4defd29  8 months ago  CMD ["/bin/sh"]                                0B          buildkit.dockerfile.v0
<missing>     8 months ago  ADD alpine-minirootfs-3.25.1-aarch64.tar....  9.11MB      buildkit.dockerfile.v0
```

| Column | What it means |
|---|---|
| `ID` | the image ID. The top row's `ab3fe4defd29` is the start of the Alpine image's ID; the row below shows `<missing>` in its place. |
| `CREATED` | how long ago the step ran |
| `CREATED BY` | the command that created the layer, cut short with `...` when long |
| `SIZE` | the layer's size on disk. `ADD` unpacked Alpine's root file system (9.11 MB); `CMD` only changed the configuration, so it added 0 bytes. |
| `COMMENT` | a comment stored with the layer by whatever built it |

Read from the bottom up, the image is one real layer (the `ADD`) and one configuration setting (`CMD ["/bin/sh"]`) on top.

To build a custom image, you write a **Containerfile** (the same format as a Dockerfile). This one has three instructions and adds a single file:

```
FROM docker.io/library/alpine:3.25
COPY motd.txt /etc/motd
CMD ["cat", "/etc/motd"]
```

| Instruction | What it does here |
|---|---|
| `FROM docker.io/library/alpine:3.25` | start from the existing Alpine image and all its layers |
| `COPY motd.txt /etc/motd` | copy the file `motd.txt` from the build directory to `/etc/motd` in the image; this makes one small new layer |
| `CMD ["cat", "/etc/motd"]` | set the default program to `cat /etc/motd`; this changes only the configuration, not the files |

The result, `localhost/motd:1`, starts from Alpine's own layer, unchanged, and adds one small layer for the copied file. Two commands show it:

```console
# podman image inspect localhost/motd:1 --format '{{.RootFS.Layers}}'
[sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f sha256:66a60c94bbe02132221401ee96a9820cd06b98fe552c6f8750fc6c10d35cdc64]
# podman history localhost/motd:1
ID            CREATED                 CREATED BY                                     SIZE        COMMENT
c87c47a63d66  Less than a second ago  /bin/sh -c #(nop) CMD ["cat", "/etc/motd"]     0B          
<missing>     Less than a second ago  /bin/sh -c #(nop) COPY file:2f4076f7a289f6...  2.56kB      FROM localhost:5000/library/alpine:3.25
ab3fe4defd29  8 months ago            CMD ["/bin/sh"]                                0B          buildkit.dockerfile.v0
<missing>     8 months ago            ADD alpine-minirootfs-3.25.1-aarch64.tar....  9.11MB      buildkit.dockerfile.v0
```

- `podman image inspect` prints everything Podman knows about an image as JSON. `--format '{{.RootFS.Layers}}'` picks out one field: the image's layer list, by unpacked digest, bottom layer first.
- The list has two digests. The first, `sha256:88b4fb…`, is Alpine's layer, the very same one the Alpine image uses. The second, `sha256:66a60c…`, is the new layer holding the copied file.
- `podman history` tells the same story with sizes. The bottom two rows are Alpine's, unchanged. Above them, `COPY` added 2.56 kB and `CMD` added 0 bytes. The top row's ID, `c87c47a63d66`, is the new image's own ID.

(The `FROM localhost:5000/…` comment names the same Alpine image by another tag it had on that node.) You build and inspect an image like this yourself in `containers-podman-images`.

**The container's own writable layer.** Image layers are read-only, which lets many containers start from the same image at once. When a container starts, it gets one thin **writable layer** on top. Every file it creates, edits or deletes is recorded there. `podman diff` lists what is in that layer, with one letter per path:

- **Added (`A`)**: a brand-new file, such as `/tmp/note`, written into the writable layer.
- **Changed (`C`)**: an existing file or directory copied up and modified in the writable layer.
- **Deleted (`D`)**: a whiteout placed in the writable layer to hide an image file such as `/etc/motd`.

Here is `web1` after something inside it deleted `/etc/motd` and wrote `/tmp/note`:

```console
# podman diff web1
C /tmp
A /tmp/note
C /etc
D /etc/motd
```

`/tmp/note` is new (`A`) and `/etc/motd` is hidden by a whiteout (`D`). The directories that hold them, `/tmp` and `/etc`, show as changed (`C`): something inside each of them changed.

**Why hide a file instead of deleting it?** Because the layer below belongs to everyone. The kernel's overlay documentation says whiteouts exist so that files can be removed without changing the lower file system ([overlay documentation](https://docs.kernel.org/filesystems/overlayfs.html)).

As a result, which surprises people, deleting a file in a container, or in a later build step, never makes the image smaller. The bytes are still in the lower layer. It is also why a password that was copied into one layer and removed in the next is still in the image for anyone who unpacks it.

Start a second container from the same image and `/etc/motd` is still there, with no `/tmp/note`: the image never changed. Remove the container and its writable layer disappears with it. Data that must outlive a container belongs in a **volume**, which you'll build in `containers-podman`.

**Where Podman stores all of this.** The `containers-storage.conf(5)` configuration file controls storage paths and how layers merge:

- `graphroot` holds images and containers. Its default is `/var/lib/containers/storage` for root, and `$HOME/.local/share/containers/storage` for a normal user.
- `runroot` holds temporary runtime files that only last until the server reboots.
- `driver` chooses how layers are stacked. The usual driver, `overlay`, uses the Linux kernel's overlay file system to merge read-only lower directories with one writable upper directory.

<details class="deeper"><summary>Going deeper: how the overlay file system reads and writes</summary>

The idea of stacking file systems was requested for Linux for years, for example to run a system from read-only media while still being able to save changes. Several projects tried, among them unionfs and aufs, and none was merged. In 2010 Miklos Szeredi proposed a smaller, "hybrid" design ([Edge](https://lwn.net/Articles/403012/)). It was merged as overlayfs in Linux 3.18, in December 2014 ([kernelnewbies, Linux 3.18](https://kernelnewbies.org/Linux_3.18)).

It follows a few simple rules:

- **Reading a file** uses the topmost copy. If only a lower layer has it, the read goes straight to that layer.
- **Writing to a file that is only in a lower layer** first copies the whole file up into the writable layer. This is called **copy-up**. Changing one line of a large file therefore costs a copy of the entire file, once.
- **Deleting a file** that is in a lower layer leaves a whiteout in the writable layer.

In the kernel's own format a whiteout is a special device file with the numbers 0 and 0. A tar archive in an image needs something more portable, so the image specification uses an empty file whose name starts with .wh. followed by the hidden file's name ([OCI layers](https://github.com/opencontainers/image-spec/blob/main/layer.md)). That means no real file in an image layer may have a name that starts that way.

</details>

```show
title: A container reads through its layers and writes to its own
text: web1 runs from the alpine image. Something in it deletes /etc/motd and writes /tmp/note. Each row is a layer, top layer first; each column is one path.
simplifies: Only two of the image's paths are shown, and the image is its one layer; a real merge covers the whole tree.
scene:
  type: lanes
  from: "throwaway run on containers-podman-images' srv1: podman diff and podman history, Podman 5.4.2"
  lanes: [{web1: web1's own layer}, {fresh: new container}, {alpine: "image: alpine"}]
  slots: [{motd: /etc/motd}, {note: /tmp/note}]
start:
  mark: {alpine.motd: {text: 284 bytes, tone: muted}, alpine.note: {text: (none), tone: muted}}
simulate:
  - caption: "web1 reads /etc/motd. Its own layer has nothing for it, so the read falls through to the alpine layer, the image's one read-only layer (9.11MB in podman history)."
    send: [{from: web1.motd, to: alpine.motd, label: read}]
    mark: {alpine.motd: {text: 284 bytes, tone: info}}
  - caption: "web1 writes /tmp/note. New files go to its own layer; podman diff lists it as A /tmp/note."
    mark: {web1.note: {text: A (added), tone: ok}}
  - caption: "web1 deletes /etc/motd. A read-only layer can't change, so a whiteout in web1's layer hides the file: podman diff says D /etc/motd, and cat in web1 says can't open '/etc/motd'."
    mark: {web1.motd: {text: D (whiteout), tone: warn}}
  - caption: "A new container from the same image gets an empty layer of its own. ls -l there shows /etc/motd, 284 bytes, and /tmp is empty: the image never changed."
    send: [{from: fresh.motd, to: alpine.motd, label: read}]
    mark: {fresh.motd: {text: falls through, tone: info}, fresh.note: {text: (none), tone: muted}}
  - caption: "Remove web1 and its layer goes, with both changes in it. Anything a container should keep must live outside it, in a volume."
    mark: {web1.motd: {text: removed, tone: muted}, web1.note: {text: removed, tone: muted}}
```

```quiz
question: "Two containers run from the same image. One of them overwrites `/etc/hosts.allow`. What does the other one see?"
choices:
  - text: "The new file, because they share the image's layers"
    why: "They share the read-only image layers, but each write lands in the writing container's own writable layer."
  - text: "The original file from the image"
    correct: true
    why: "The change is in the first container's writable layer only; the image and every other container are unchanged."
  - text: "An error, because image layers are read-only"
    why: "The write succeeds: it goes to the container's writable layer, not the image layer."
```

## Registries: where images come from

**The plain idea.** A registry is a library for container images. Each **repository** is a shelf holding versions of one image (such as `library/alpine`). Each **tag** is a label stuck on one version (`3.25`), and the **digest** is that edition's exact barcode. A librarian can move a label to a newer printing, but a barcode always points to the exact same book.

**How a pull works.** The OCI distribution specification defines the HTTP paths a registry serves. To pull `name:reference`, where the name is the repository and the reference is a tag or a digest, a client first fetches the manifest, then each blob it doesn't have yet. The paths are:

- `/v2/<name>/tags/list` lists a repository's available tags.
- `/v2/<name>/manifests/<reference>` returns the image manifest for a tag or a digest.
- `/v2/<name>/blobs/<digest>` downloads each configuration or layer blob that the server doesn't already have locally.

Pulling by digest (`alpine@sha256:…`) guarantees you get the exact same image every time. That is how the lab image pins the Alpine base image it includes.

<details class="deeper"><summary>Going deeper: why the paths start with v2</summary>

The first version of the registry protocol had problems in its design, and its successor was written to fix them ([Registry API version 2](https://distribution.github.io/distribution/spec/api/)). The goals it lists are the things you see in this section:

- **A manifest that stands on its own**, so a client can learn everything about an image from one small file.
- **Checking what you got.** A client can verify an image even when it comes from a registry it doesn't trust.
- **Less traffic.** An upload or download that breaks off can continue, and a layer the registry already has isn't sent again.

A digest protects you only as far as you trust the place you got it from. The image specification puts it this way round: if the digest came to you securely, the content may come from anywhere ([OCI descriptors](https://github.com/opencontainers/image-spec/blob/main/descriptor.md)). Each reference also carries a size, so a client knows how much to expect before it reads and checks anything.

</details>

**What a manifest carries.** The lab nodes never pull from the internet. To see a registry's answers, Debian's `docker-registry` package served a registry on port 5000 on a throwaway node (with its password check taken out of the default configuration for the test), and Podman pushed the baked Alpine image to it. Because a registry speaks plain HTTP, `curl`, a command-line HTTP client, can ask it the same questions Podman asks:

```console
# curl -s http://localhost:5000/v2/library/alpine/tags/list
{"name":"library/alpine","tags":["3.25"]}
# curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' -D - http://localhost:5000/v2/library/alpine/manifests/3.25
HTTP/1.1 200 OK
Content-Length: 427
Content-Type: application/vnd.docker.distribution.manifest.v2+json
Docker-Content-Digest: sha256:1791459059141328ad9561cfd9318bce1c77c76352b784e76b56b81ef08f7dce
Docker-Distribution-Api-Version: registry/2.0
Etag: "sha256:1791459059141328ad9561cfd9318bce1c77c76352b784e76b56b81ef08f7dce"
X-Content-Type-Options: nosniff
Date: Wed, 16 Dec 2026 05:36:02 GMT

{"schemaVersion":2,"mediaType":"application/vnd.docker.distribution.manifest.v2+json","config":{"mediaType":"application/vnd.docker.container.image.v1+json","size":628,"digest":"sha256:ab3fe4defd29ba6231229a4d41440ac8bde8218e85870e53876277faa24b35c4"},"layers":[{"mediaType":"application/vnd.docker.image.rootfs.diff.tar.gzip","size":4214323,"digest":"sha256:b9d22f021e433758234d99c4053bf0d04d4b8fed9ec35118338088a3bb12f330"}]}
```

| Part | What it means |
|---|---|
| `-s` | "silent": print only the answer, with no progress meter |
| `http://localhost:5000/v2/library/alpine/tags/list` | the tag-list path from the list above, for the repository `library/alpine` |
| `-H 'Accept: …'` | add a request header saying which manifest formats the client understands: the OCI format and Docker's v2 format |
| `-D -` | also print the response headers, to `-` (the screen) |
| `…/manifests/3.25` | the manifest path, with the tag `3.25` as the reference |

The first answer is a small JSON object: the repository has one tag, `3.25`. The second answer starts with HTTP headers, then a blank line, then the manifest itself as one line of JSON. Inside that JSON, `config` names the configuration and `layers` lists the layers, each with its `mediaType` (what kind of file it is), `size` in bytes and `digest`. The configuration's digest, `ab3fe4…`, is the same as the image's ID. You query a registry with `curl` the same way in `containers-podman-images`.

The table pulls out the three details worth reading:

| Piece | Digest (shortened) | Size | Why it matters |
|---|---|---|---|
| Manifest (`Docker-Content-Digest` header) | `sha256:179145…` | 427 B | the barcode you would pull by to pin this exact image |
| Configuration | `sha256:ab3fe4…` | 628 B | matches the local image ID |
| Layer in manifest (gzipped) | `sha256:b9d22f…` | 4.2 MB | stored and transferred compressed; unpacks to `sha256:88b4fb…` (9.11 MB) in `diff_ids` |

Notice two things in that table. First, the layer's digest in the manifest (`b9d22f…`) differs from its unpacked digest in `diff_ids` (`88b4fb…`) because registries store layers compressed with gzip. Second, this manifest's media type is Docker's "manifest v2, schema 2", not the OCI format: the image came in Docker's format and kept it. When pushing, `podman push --format` chooses the format.

**Choosing which registry to ask.** The `containers-registries.conf(5)` configuration—in `/etc/containers/registries.conf` and the drop-in directory `registries.conf.d`—tells Podman two things. It lists which registries to search when you give a short name such as `alpine`, and which local registries may use plain HTTP without Transport Layer Security (TLS) (`insecure = true`). Writing the full name, `docker.io/library/alpine:3.25`, skips the search altogether.

```show
title: Podman pulls an image by tag
text: srv1 pulls reg1:5000/library/alpine:3.25 and has none of its pieces yet.
simplifies: Authentication, the TLS setting and the image index for several architectures are left out; the digests are shortened.
stage:
  nodes:
    srv1: {at: [60, 130], kind: server, label: "srv1 · podman"}
    reg1: {at: [440, 130], kind: server, label: "reg1:5000"}
  links: [srv1-reg1]
tables:
  "local storage":
    columns: [piece, "stored under digest"]
    rows: []
simulate:
  - caption: Podman asks for the manifest, the image's list of parts, by its tag 3.25. A tag is only a label; each part is named by its digest, a SHA256 checksum of its content.
    send: [{from: srv1, to: reg1, label: "GET manifests/3.25", color: "#1c7ed6"}]
  - caption: The registry answers with the manifest and its digest. The manifest lists one configuration and one layer, each by digest.
    send: [{from: reg1, to: srv1, label: "manifest", color: "#2b8a3e"}]
    ports: {srv1:reg1: {text: "needs 2 blobs", tone: info}}
  - caption: Podman fetches the configuration by its digest. The checksum of what arrives must match that digest, so a changed file can't pass for the one asked for.
    send: [{from: srv1, to: reg1, label: "GET blobs/ab3fe4…", color: "#1c7ed6"}]
    tables: {"local storage": {set: [[config, "ab3fe4…"]]}}
  - caption: Podman fetches the layer, compressed with gzip as b9d22f…, checks it, and unpacks it. The unpacked layer's digest, 88b4fb…, must match the one listed in the configuration's diff_ids.
    send: [{from: srv1, to: reg1, label: "GET blobs/b9d22f…", color: "#1c7ed6"}]
    tables: {"local storage": {set: [[layer, "88b4fb… (unpacked)"]]}}
    ports: {srv1:reg1: {text: "pulled", tone: ok}}
  - caption: Three requests, and every piece was checked against a digest before it was used. srv1 can now run alpine:3.25 without asking reg1 again. To get exactly this image every time, even if someone moves the tag, pull it by its manifest digest instead of the tag.
```

```quiz
question: "A colleague pushes a fixed build under the same tag, `app:1.4`. Your server pulls `app@sha256:…` with the digest from last week. Which build do you get?"
choices:
  - text: "The new build, because the tag moved"
    why: "Moving a tag doesn't change what a digest names; you asked by digest, not by tag."
  - text: "Last week's build"
    correct: true
    why: "A digest is a checksum of the manifest's content, so it always names exactly that image."
  - text: "An error, because the tag and the digest disagree"
    why: "A pull by digest doesn't look at the tag at all."
```

## Rootless containers

**The plain idea.** A rootless container lets a normal user act as "root" inside a container without being root on the server. Think of a stage play. The actor playing the king can command the guards on stage, yet off stage the actor has no authority over anyone. The **user namespace** is the stage.

**How user ID mapping works.** The `user_namespaces(7)` manual page explains that a process can hold an unprivileged **user identifier (UID)** on the server while holding UID 0 (root) inside its user namespace.

The kernel records this translation in `/proc/PID/uid_map`. Each line has three numbers: the first ID inside the container, the first ID outside on the server, and how many IDs the range covers.

A normal user is always allowed to map their own single UID. Most container images, however, contain files owned by several different users (such as `root`, `www-data`, or `nobody`). To map extra IDs, Podman relies on a helper program called `newuidmap`, which checks `/etc/subuid` (documented in `subuid(5)`). That file assigns each user a reserved block of **subordinate UIDs**.

The helper exists because of a kernel rule. A process without privileges may write a map of one line only, covering its own UID ([user_namespaces(7)](https://man7.org/linux/man-pages/man7/user_namespaces.7.html)). A bigger map needs a privileged program, and that program works from the ranges an administrator has reserved for the user in advance ([newuidmap(1)](https://man7.org/linux/man-pages/man1/newuidmap.1.html)). The reason is this lesson's own reading: if any user could map any ID, they could map the server's root into their container.

On the lab image, creating the user `deploy` (UID 1000) with `useradd` automatically added a line for it to `/etc/subuid`. `grep` prints the lines of a file that contain a word, here `deploy`:

```console
# grep deploy /etc/subuid
deploy:100000:65536
```

The line has three fields separated by colons: the user name, the first subordinate UID, and how many. So `deploy` owns a block of 65,536 spare IDs starting at 100000.

Next, `deploy` runs a container named `r1` and reads its map from inside. (Lingering was switched on first with `loginctl enable-linger deploy`, so the user's own systemd keeps running without a login; the end of this section explains why.)

```console
$ podman exec r1 cat /proc/self/uid_map
         0       1000          1
         1     100000      65536
```

The `$` prompt shows `deploy` typed this, not root. `/proc/self/uid_map` is the map of the process reading it, so this is the container's own map. Each line is one range:

| Inside the container | Outside on the server | Count | Meaning |
|---|---|---|---|
| `0` | `1000` | `1` | root inside is `deploy` (UID 1000) outside |
| `1` | `100000` | `65536` | UIDs 1 through 65536 inside map to 100000 through 165535 outside |

Let's trace an example. A process running as root (UID 0) inside `deploy`'s container appears on the server as `deploy` (UID 1000). A process running as UID 100 inside appears on the server as UID `100099` (`100000 + 100 − 1`), a number no real user on the server owns. The server's process list shows exactly that:

```console
# ps -o pid,uid,user,cmd -C sleep
    PID   UID USER     CMD
    731     0 root     sleep 3600
   1235  1000 deploy   sleep 3600
   1359 100099 100099  sleep 3601
```

- `-C sleep` selects every process whose command name is `sleep`.
- `-o pid,uid,user,cmd` shows the PID, the numeric user ID, the user name, and the command line.

The first line is the rootful `web1` from before: UID 0, real root. The second is the root process of `deploy`'s container, which on the server is `deploy` (UID 1000). The third ran as UID 100 inside and shows as 100099. Its `USER` column just repeats the number, because no account on the server has that UID.

If a process ever broke out of a rootless container, it would only have `deploy`'s permissions—or an unprivileged spare UID—never real root. You read `/etc/subuid` and a rootless `uid_map` yourself in `containers-podman-volumes`.

**What rootless costs.** More moving parts. The Rootless Containers project names complexity as the drawback, against two gains: it can soften a breakout, and it suits shared machines, such as high-performance computing clusters, where users aren't given root ([Rootless Containers](https://rootlesscontaine.rs/)). In practice you notice it as numbers. A file owned by 100099 looks strange in a listing until you know which map to read it with.

The same page warns about a common mix-up. Running a container's *program* as a normal user, while root still starts the container, isn't rootless: the runtime itself still has root's power. The two protect against different things, and you can use both.

**Where rootless files and control groups live.** A rootless user's images live in their own `graphroot`, and their containers' control groups sit under their own `systemd` user instance instead of `machine.slice`:

```console
$ podman info --format '{{.Store.GraphRoot}} {{.Host.Security.Rootless}} {{.Host.CgroupManager}}'
/home/deploy/.local/share/containers/storage true systemd
# cat /proc/1235/cgroup
0::/user.slice/user-1000.slice/user@1000.service/user.slice/libpod-00fab4cf023e24652f70de4283990c65da4304d88e25d1a43dbe4aa3a2b32ca0.scope/container
```

- `podman info` reports how Podman is set up for the user who runs it. `--format` picks three fields: the storage directory (`GraphRoot`), whether this Podman runs rootless (`Rootless`), and what manages control groups (`CgroupManager`).
- For `deploy`, storage is under its home directory, `true` confirms rootless, and `systemd` manages the groups.
- The second command, as root, reads the group of process 1235, the root process of `deploy`'s container. Its path runs through `user@1000.service`, `deploy`'s own systemd, not through `machine.slice`.

Two host settings make rootless containers work smoothly on a server:

- **Lingering**: normally a user's `systemd` instance stops when they log out. Enabling lingering (`loginctl enable-linger deploy` above) keeps it—and their containers—running in the background. You use it in `containers-podman-services`.
- **A user message bus**: on the lab image, the user's `systemd` needs the `dbus-user-session` package to manage control groups. Without it, Podman falls back to managing control groups itself and ignores memory limits on the lab nodes.

```show
title: Who a rootless container's processes really are
text: deploy (UID 1000) runs two containers. One process inside runs as root, the other as UID 100. The first table is the container's uid_map; the second is ps on the server.
simplifies: Only user IDs are shown; group IDs are mapped the same way from /etc/subgid. Other processes are left out of the ps table.
scene:
  type: table
  from: "throwaway run on containers-podman-volumes' srv1: /proc/PID/uid_map and ps, Podman 5.4.2"
tables:
  "uid_map":
    columns: [UID inside, UID on the server, how many]
    rows:
      - ["0", "1000", "1"]
      - ["1", "100000", "65536"]
  "ps -o pid,uid,user,cmd -C sleep":
    columns: [process (PID), UID, user, command]
    rows: []
simulate:
  - caption: "deploy's line in /etc/subuid is deploy:100000:65536, a block of 65,536 spare UIDs from 100000. /proc/PID/uid_map of the container's process shows the map built from it."
    mark: {"uid_map": {"1": info}}
  - caption: "In the first container id says uid=0(root). The first line maps 0 to 1000, so on the server the process is deploy."
    tables: {"ps -o pid,uid,user,cmd -C sleep": {set: [["992", "1000", deploy, sleep 3600]]}}
    mark: {"uid_map": {"0": ok, "1": null}, "ps -o pid,uid,user,cmd -C sleep": {"992": ok}}
  - caption: "In the second, started with --user 100, id says uid=100. The second line maps 1 to 100000, so 100 is 100099 outside; ps shows only the number, as no account has that UID."
    tables: {"ps -o pid,uid,user,cmd -C sleep": {set: [["1030", "100099", "100099", sleep 3601]]}}
    mark: {"uid_map": {"0": null, "1": ok}, "ps -o pid,uid,user,cmd -C sleep": {"1030": ok}}
  - caption: "Root inside was only deploy on the server, and any other user inside is a spare UID no real account owns. A process that broke out would have deploy's permissions or a spare UID's, never the server's root."
    mark: {"ps -o pid,uid,user,cmd -C sleep": {"992": info, "1030": info}}
```

```quiz
question: "In a rootless container, `id` (which prints who a process runs as) shows `uid=0(root)`. The process manages to write a file outside the container on the server. Who owns the new file there?"
choices:
  - text: "root, UID 0"
    why: "UID 0 inside a user namespace is only root inside it; the uid_map line 0 1000 1 makes it UID 1000 outside."
  - text: "The user who started the container"
    correct: true
    why: "Root inside maps to the user's own UID outside, so anything it does on the server, it does as that user."
  - text: "UID 100000"
    why: "100000 is where the second line starts, for UID 1 inside; UID 0 has its own line."
```

## A virtual machine has its own kernel

**The plain idea.** If a container is a room in a hotel, a virtual machine is a whole house built inside a warehouse. The house has its own plumbing and its own front door.

A VM gets virtual processors, memory, disks and network cards, and boots a complete operating system, kernel included. The **Quick Emulator (QEMU)** documentation calls this *system emulation*: a software model of an entire machine that runs a guest operating system. The program that creates and runs VMs is called a **hypervisor**.

That single difference—shared kernel versus own kernel—shows up in everyday administration:

| | Container | Virtual machine |
|---|---|---|
| Kernel | the server's own, shared by all containers | its own, booted inside the VM |
| Other operating systems | Linux programs only, on the server's kernel | any system the virtual hardware can boot |
| What it starts from | a file system built from an image | a disk image the guest boots from |
| Isolation | the kernel's namespaces and control groups | the hypervisor |

**Which one when?** The Firecracker authors describe the choice as hypervisor-based virtualization with its overhead, or Linux containers with their trade between compatibility and security ([Agache and others](https://www.usenix.org/system/files/nsdi20-paper-agache.pdf)). As this lesson's own rule of thumb, people tend to use containers to separate programs that belong to one owner, and virtual machines to separate owners who don't trust each other, or to run a different operating system. The two also stack. Containers inside a virtual machine are an everyday arrangement, as the diagram below shows.

```mermaid
flowchart TB
  subgraph Containers
    direction TB
    A1["app"] --- K1["the server's kernel"]
    A2["app"] --- K1
  end
  subgraph VMs["Virtual machines"]
    direction TB
    B1["app"] --- G1["guest kernel"]
    B2["app"] --- G2["guest kernel"]
    G1 --- H["hypervisor"]
    G2 --- H
  end
```

You are already using both layers in PYITE. Every lab node is a container, and all of them share one Ubuntu kernel (`6.8.0-151-generic`). That kernel belongs to the virtual machine PYITE runs on your computer, which has its own kernel separate from your computer's operating system.

Because that VM doesn't pass nested virtualization down to the containers inside it, a lab node can't start a VM of its own. `containers-reading-vms` covers virtual machines on Linux in depth: the **Kernel-based Virtual Machine (KVM)**, QEMU and `libvirt`.

## The module and the certifications

This module covers topics that Linux administrator certifications list, without teaching to an exam. For the **Linux Professional Institute Certification level 1 (LPIC-1)**, it maps to objective 102.6, Linux as a virtualization guest. For the **Linux Foundation Certified System Administrator (LFCS)**, it sits in the Operations Deployment domain, which covers managing both containers and virtual machines.

## Summary

- A container is an ordinary Linux process. Namespaces limit what it can see, and a control group limits what it can use.
- Linux has eight namespace types. Two processes share a namespace exactly when the numbers in their namespace links match.
- Every container on a server runs on the server's own kernel, which makes containers light and makes a flaw in that kernel everyone's problem.
- A resource limit is a number in a control group's file. It covers the whole group, and every child process is born into the same group.
- An image is a manifest, a configuration and a stack of read-only layers, each named by the digest of its content.
- Each container gets one writable layer of its own. The image never changes, and the layer disappears when the container is removed.
- A tag is a label that can move. A digest always names exactly the same image.
- In a rootless container, root inside is the user who started it outside. A virtual machine goes further and boots a kernel of its own.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Namespace | A kernel feature that gives a group of processes a private view of one global resource | A container is a process |
| Container runtime | The program, such as crun, that creates the namespaces and starts the container's program | A container is a process |
| conmon | The small monitor process that stays as the container's parent and records its exit status | A container is a process |
| Control group (cgroup) | A kernel grouping of processes whose resource use can be measured and limited | Control groups: how much it may use |
| Layer | One set of file changes stacked on the layers below it | Images and layers |
| Manifest | The list that names an image's configuration and layers by their digests | Images and layers |
| Digest | A SHA-256 checksum of a piece's content, used as its name | Images and layers |
| Whiteout | A marker in an upper layer that hides a file in a lower one | Images and layers |
| Registry | A server that stores images and hands them out over HTTP | Registries: where images come from |
| Tag | A movable label on one version of an image in a repository | Registries: where images come from |
| Subordinate UIDs | The block of spare user IDs reserved for one user, used to map the other users inside a rootless container | Rootless containers |
| Hypervisor | The program that creates and runs virtual machines | A virtual machine has its own kernel |

## Check your understanding

1. A colleague says "containers are lightweight virtual machines". Give the one fact from this reading that shows why that's wrong.

   <details class="deeper"><summary>Answer</summary>

   A container has no kernel of its own: it is a process on the server's kernel, isolated by namespaces and limited by a control group. Every container on a server reports the server's own kernel version (as `uname -r` showed), whereas a VM boots a kernel of its own.

   </details>

2. A container's process has its own `net`, `mnt` and `pid` namespaces, yet shares the `user` namespace with `/sbin/init`. Was the container started by root or by a normal user?

   <details class="deeper"><summary>Answer</summary>

   By root. A rootless container always gets its own user namespace, whose `uid_map` maps root inside to the user outside. Sharing `init`'s user namespace means root inside is the server's real root.

   </details>

3. You build an image from a Containerfile that starts `FROM alpine:3.25` and copies in one 3 kB file. Its layer list shows two layers. Where does the first layer come from, and does building the new image change the Alpine image?

   <details class="deeper"><summary>Answer</summary>

   The first layer is Alpine's own layer, with the same digest as in the Alpine image: the new image refers to it rather than modifying it. The build adds one new layer with the copied file on top, leaving the Alpine image unchanged.

   </details>

4. The user `deploy` has `deploy:100000:65536` in `/etc/subuid`. A file in a rootless container is owned by UID 33 inside. What numeric owner does `ls -ln` (a long listing that prints owners as numbers, not names) show for that file in `~/.local/share/containers/storage` on the server?

   <details class="deeper"><summary>Answer</summary>

   100032: the second line of `uid_map` maps inside UID 1 to 100000, so inside UID 33 is `100000 + 33 − 1`.

   </details>

## Where you'll see this

- `containers-podman`: the hands-on series that runs containers with Podman:
  - `containers-podman-run`: starting, listing, inspecting and stopping containers with `podman run`, `ps`, `logs` (what a container printed), `exec` and `stop`.
  - `containers-podman-images`: pulling from a lab registry and building from a Containerfile.
  - `containers-podman-volumes`: volumes and bind mounts, for data that outlives a container.
  - `containers-podman-services`: running a container as a systemd service with a Quadlet file, rootful and rootless.
- `containers-reading-vms`: virtual machines with KVM, QEMU and libvirt, and why the lab nodes can't run one.
- `containers-troubleshooting`: tickets with hidden faults involving containers, ports and volumes.
- `platform-docker`, in the Kubernetes and container networking area: what is underneath a container's network, as kernel objects, from the bridge to published ports. This module uses **Podman**, the container engine administrators commonly run on Linux servers; that area uses Docker and Kubernetes. Its map is `platform-reading-kubernetes`.

## Reference

- [Kernelnewbies, Linux 2.6.24](https://kernelnewbies.org/Linux_2_6_24): released 24 January 2008, task control groups merged, PID namespaces and basic network namespaces added
- Paul Menage, ["Control Groups"](https://docs.kernel.org/admin-guide/cgroup-v1/cgroups.html), Linux kernel documentation: cgroups written by Paul Menage based on cpusets, and what a control group is
- Solomon Hykes, ["Lightning Talk - The future of Linux Containers"](https://pyvideo.org/pycon-us-2013/the-future-of-linux-containers.html), PyCon US, 15 March 2013: the Linux containers used at dotCloud, complicated enough not to be discussed publicly before, introducing Docker
- Linux Foundation, ["What Is Docker, Really? Founder Solomon Hykes Explains"](https://www.linuxfoundation.org/blog/blog/what-is-docker-really-founder-solomon-hykes-explains), 21 August 2014: Docker as a packaging system of its own, its runtime built on cgroups and namespaces
- [namespaces(7)](https://man7.org/linux/man-pages/man7/namespaces.7.html): what a namespace is, the eight types and what each isolates, `/proc/PID/ns` links and how to tell two namespaces apart.
- [user_namespaces(7)](https://man7.org/linux/man-pages/man7/user_namespaces.7.html): UID 0 inside with an unprivileged UID outside; the three fields of `uid_map`.
- [cgroups(7)](https://man7.org/linux/man-pages/man7/cgroups.7.html): control groups, controllers, cgroup version 2, `/proc/PID/cgroup`.
- [cgroup_namespaces(7)](https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html): a process sees its own group as the root.
- [Linux cgroup v2](https://docs.kernel.org/admin-guide/cgroup-v2.html): `memory.max` is the hard limit and the OOM killer acts in the group; children start in their parent's group.
- [Overlay file system](https://docs.kernel.org/filesystems/overlayfs.html): merging lower read-only directories with an upper writable one, whiteouts.
- [subuid(5)](https://man7.org/linux/man-pages/man5/subuid.5.html) and [newuidmap(1)](https://man7.org/linux/man-pages/man1/newuidmap.1.html): subordinate UIDs per user, and the helper that writes a map within them.
- [lsns(8)](https://man7.org/linux/man-pages/man8/lsns.8.html): listing a process's namespaces.
- [podman(1)](https://docs.podman.io/en/latest/markdown/podman.1.html), [podman-run(1)](https://docs.podman.io/en/latest/markdown/podman-run.1.html), [podman-diff(1)](https://docs.podman.io/en/latest/markdown/podman-diff.1.html), [podman-history(1)](https://docs.podman.io/en/latest/markdown/podman-history.1.html), [podman-push(1)](https://docs.podman.io/en/latest/markdown/podman-push.1.html): running containers, `-d`, `--rm` and `--memory`, the `A`/`C`/`D` change letters, layer history, `--format` for pushes.
- [podman-exec(1)](https://docs.podman.io/en/latest/markdown/podman-exec.1.html), [podman-image-inspect(1)](https://docs.podman.io/en/latest/markdown/podman-image-inspect.1.html), [podman-info(1)](https://docs.podman.io/en/latest/markdown/podman-info.1.html): running a command in a container, an image's layer list with `--format`, the storage root, rootless flag and cgroup manager.
- [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html), [uname(1)](https://man7.org/linux/man-pages/man1/uname.1.html), [curl(1)](https://curl.se/docs/manpage.html), [loginctl(1)](https://www.freedesktop.org/software/systemd/man/latest/loginctl.html): `-p`, `-C` and `-o` columns; `-r` kernel release; `-s`, `-H` and `-D`; `enable-linger`.
- [Podman documentation: introduction](https://docs.podman.io/en/latest/Introduction.html) and [rootless tutorial](https://github.com/containers/podman/blob/main/docs/tutorials/rootless_tutorial.md): Podman runs without a daemon, rootful or rootless; `/etc/subuid` and `/etc/subgid` for rootless users.
- [containers-storage.conf(5)](https://github.com/containers/storage/blob/main/docs/containers-storage.conf.5.md): `driver`, `graphroot`, `runroot` and their rootful and rootless defaults.
- [containers-registries.conf(5)](https://github.com/containers/image/blob/main/docs/containers-registries.conf.5.md): short-name search, `[[registry]]` entries, `insecure`.
- [Open Container Initiative image specification](https://github.com/opencontainers/image-spec/blob/main/spec.md): [manifest](https://github.com/opencontainers/image-spec/blob/main/manifest.md), [configuration](https://github.com/opencontainers/image-spec/blob/main/config.md) (`diff_ids`, the image ID is the configuration's digest), [layers](https://github.com/opencontainers/image-spec/blob/main/layer.md) (changesets and whiteouts), [descriptors](https://github.com/opencontainers/image-spec/blob/main/descriptor.md) (digests).
- [Open Container Initiative distribution specification](https://github.com/opencontainers/distribution-spec/blob/main/spec.md): pulling a manifest by tag or digest, then blobs; listing tags.
- [Open Container Initiative runtime specification](https://github.com/opencontainers/runtime-spec/blob/main/spec.md): a runtime makes a container from a root file system and a configuration.
- [QEMU documentation: system emulation](https://www.qemu.org/docs/master/system/index.html): a model of a whole machine running a guest operating system.
- [Linux Professional Institute (LPI), exam 101 objectives](https://www.lpi.org/our-certifications/exam-101-objectives/) (102.6), [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the certification topics this module maps to.
- [chroot(2)](https://man7.org/linux/man-pages/man2/chroot.2.html), Linux manual page: what chroot changes and what it leaves alone.
- Poul-Henning Kamp and Robert N. M. Watson, ["Jails: Confining the omnipotent root"](http://phk.freebsd.dk/pubs/sane2000-jail.pdf), The FreeBSD Project: the web hosting problem, what a jail confines beyond chroot, and that the paper describes FreeBSD 4.0 in 2000.
- Eric W. Biederman, ["Multiple Instances of the Global Linux Namespaces"](https://www.kernel.org/doc/ols/2006/ols2006v1-pages-101-112.pdf), Linux Symposium, 2006: why global names get in the way, and the comparison with hypervisors.
- Michael Kerrisk, ["Namespaces in operation, part 1: namespaces overview"](https://lwn.net/Articles/531114/), LWN, 4 January 2013: which kernel release brought which namespace.
- [Kernelnewbies, Linux 3.8](https://kernelnewbies.org/Linux_3.8): released 18 February 2013.
- [Kubernetes documentation, Overview](https://kubernetes.io/docs/concepts/overview/): a platform for managing containerized workloads and services; Google open-sourced it in 2014 (Introduction)
- [About the Open Container Initiative](https://opencontainers.org/about/overview/): founded June 2015 by Docker, CoreOS and others; Docker donated runc.
- [crun](https://github.com/containers/crun) and [conmon](https://github.com/containers/conmon), project pages: why crun is written in C; what the monitor process does after its parent exits.
- Alexandru Agache and others, ["Firecracker: Lightweight Virtualization for Serverless Applications"](https://www.usenix.org/system/files/nsdi20-paper-agache.pdf), Symposium on Networked Systems Design and Implementation (NSDI), 2020: the trade between security and compatibility on a shared kernel; containers against virtual machines; with its [abstract](https://www.usenix.org/conference/nsdi20/presentation/agache): Firecracker deployed in AWS Lambda and Fargate, millions of production workloads (Introduction).
- Aleksa Sarai, ["CVE-2019-5736: runc container breakout"](https://www.openwall.com/lists/oss-security/2019/02/11/2), oss-security mailing list, 2019: the flaw, and that user namespaces blocked it.
- Paul B. Menage, ["Adding Generic Process Containers to the Linux Kernel"](https://www.kernel.org/doc/ols/2007/ols2007v2-pages-45-58.pdf), Linux Symposium, 2007: one grouping mechanism instead of several.
- Jonathan Corbet, ["Notes from a container"](https://lwn.net/Articles/256389/), LWN, 29 October 2007: why process containers became control groups.
- [Kernelnewbies, Linux 4.5](https://kernelnewbies.org/Linux_4.5): cgroup version 2 considered stable.
- ["Docker 1.10"](https://www.docker.com/blog/docker-1-10/), Docker blog: image identifiers calculated from content.
- Jake Edge, ["Another union filesystem approach"](https://lwn.net/Articles/403012/), LWN, 1 September 2010: earlier attempts, and Miklos Szeredi's hybrid design.
- [Kernelnewbies, Linux 3.18](https://kernelnewbies.org/Linux_3.18): released 7 December 2014, overlayfs added.
- [Registry HTTP API version 2](https://distribution.github.io/distribution/spec/api/), Cloud Native Computing Foundation (CNCF), Distribution project: what was wrong with version 1 and the goals of version 2.
- [Rootless Containers](https://rootlesscontaine.rs/): what rootless protects against, its costs, and what doesn't count as rootless.
- Measured on a lab node (Debian 13, Podman 5.4.2, crun, kernel 6.8.0-151-generic): the `ps`, `lsns`, `/proc/PID/cgroup`, `memory.max`, `podman history`, `podman image inspect`, `podman diff`, registry, `podman info` and `uid_map` outputs above; `useradd` fills `/etc/subuid` with 100000:65536.
