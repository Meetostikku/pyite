# Docker networking

## Introduction

**What Docker is, and the problem it solves on the network.** Docker runs applications as containers on one host. A container is a process the kernel gives a private view of the system, and for networking that view is its own network namespace: its own interfaces, addresses, routes and firewall rules. A fresh namespace has nothing but loopback, so an application inside it can't reach anything, and nothing can reach it. Docker's job on the network is to give every new namespace a way out, and to let chosen traffic back in, without anyone typing the commands. It does that with the same Linux pieces you built by hand in `hostnet-linux-namespaces`: `veth` pairs, bridges and Network Address Translation (NAT) rules.

**Where it came from.** Solomon Hykes started Docker as an internal project at dotCloud, a platform-as-a-service company. It was shown publicly at PyCon in 2013 and released as open source in March 2013, at first running containers through the Linux Containers project and, from version 0.9 a year later, through its own libcontainer. Since version 1.11, released in April 2016, Docker Engine has been built on containerd and runc ([Wikipedia: Docker (software), History](https://en.wikipedia.org/wiki/Docker_(software)#History)).

**Where it's used today.** In Stack Overflow's 2025 developer survey, 71.1% of all respondents had done extensive development work with Docker in the past year, the highest share of any tool in a question that also covers cloud platforms, package managers and build tools. That was a 17-point jump from 2024, the largest of any technology in the survey, which the survey partly puts down to regrouping its categories ([Stack Overflow Developer Survey 2025, Technology](https://survey.stackoverflow.co/2025/technology)).

**Where this lab fits.** `platform-reading-kubernetes`, the first lesson of this module, tells the Kubernetes story and names the four jobs a cluster network does: an address for every pod, pod to pod across nodes, Services, and policy. This is the module's first hands-on lab. It takes apart one host's container network: the same kernel objects a cluster builds on every node, small enough that you can read every one Docker makes. Then the `platform-kubernetes` series, starting with `platform-kubernetes-pods`, does the four jobs across three nodes in two racks.

## Before you start

- `platform-reading-kubernetes`: the map of this area. It says where this lab sits.
- `hostnet-linux-namespaces` (finish it first): network namespaces, virtual Ethernet (`veth`) pairs, Linux bridges and `nftables` Network Address Translation (NAT), assembled by hand. Docker builds every network in this lab out of those pieces.
- `containers-primer` (recommended): a container is a process in its own namespaces and control group.

This lab shows which of those pieces Docker picks, how it names them, and the rules it writes for you. It assumes you can read a routing table and know what a port number, a subnet and a default gateway are.

## Scenario

Docker is the most common way applications ship today, and most of the "the container can't reach X" tickets a network engineer sees are really questions about four Linux mechanisms Docker drives for you. In this lab you run a real Docker Engine inside the lab node `dockerhost` and take its networking apart.

`dockerhost` runs `dockerd`, the Docker daemon, with an empty set of containers. It has one tiny image, `pyite/tiny` (2 megabytes of BusyBox, one small program that stands in for the usual Unix commands, built inside the node when the lab starts, so nothing is pulled from a registry). By default a `pyite/tiny` container writes its own hostname into a web page and serves it on Transmission Control Protocol (TCP) port 80. `client` is another machine on the same Local Area Network (LAN), standing in for "the rest of the network".

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `dockerhost` | Linux host running Docker Engine 27.5 | `eth1` `192.168.50.10/24` → `client` | `docker0` exists at start; no containers |
| `client` | Another host on the LAN | `eth1` `192.168.50.100/24`, `eth1.60` `192.168.60.100/24` (Virtual LAN (VLAN) 60) → `dockerhost` | No routes to any container subnet |

Every Docker command runs on `dockerhost`. Containers are named after their job: `web1`, `web`, `app`, `probe`, `shop`, `mv`, `iv` and `hostweb`.

## Concepts for this lab

A container is just a process that the kernel shows a private view of the system. For networking, that private view is a **network namespace**: its own interfaces, addresses, routes, neighbor table, sockets and firewall rules. Docker's job is to give each new namespace a way out, and it does that with a **network driver**. Each Docker network you create picks one driver:

- **`bridge`** (the default): a Linux bridge on the host, and a `veth` pair per container with one end in the container (`eth0`) and the other end plugged into the bridge. Containers get private addresses; Docker writes NAT rules so they can reach the outside, and you "publish" a port to let the outside reach them.
- **`macvlan`**: no bridge and no NAT. The container's `eth0` is a child of a host interface with its own Media Access Control (MAC) address, so the container appears on the physical LAN like another machine.
- **`ipvlan`**: like `macvlan`, but every child shares the parent interface's MAC address; the kernel tells them apart by Internet Protocol (IP) address.
- **`host`**: no new network namespace at all. The container uses the host's interfaces and ports directly.
- **`none`**: a namespace with only loopback.

Docker also runs a small Domain Name System (DNS) server inside `dockerd`, reachable from containers at `127.0.0.11`, so containers on the same user-defined network find each other by name.

Docker Engine is itself built on two smaller programs, containerd and runc (the Introduction tells how that came about). That is why, in Part 1, a container's parent process is a containerd shim, and why the Kubernetes nodes later in this area can run containerd without Docker at all.

**One host, by design.** Every driver above works on one host. Docker's own documentation says a bridge network applies to containers on the same Docker daemon host; containers on different hosts need routing managed at the operating system level, or an overlay network ([Docker: Bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/)).

Kubernetes, built for many nodes, chose a different model, an address per pod and no NAT between pods, and its original design note explains it against Docker's: a container that sees only its private address, while its peers see another, can "never self-register" ([Kubernetes design proposal: Networking, "Pod to pod"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)). This lab's mechanisms are still the ones a Kubernetes node uses; what changes is who arranges them.

```mermaid
flowchart TB
  subgraph DH["dockerhost (root network namespace)"]
    D0["docker0 172.17.0.1/16"]
    BR["br-… appnet 10.88.0.1/24"]
    NF["iptables / nftables: NAT + filter"]
    E1["eth1 192.168.50.10"]
  end
  W1["web1 eth0"] ---|veth| D0
  WEB["web eth0"] ---|veth| BR
  APP["app eth0"] ---|veth| BR
  MV["mv eth0 (macvlan child of eth1)"] -.- E1
  D0 --> NF
  BR --> NF
  NF --> E1
  E1 --- CL["client 192.168.50.100"]
```

Two things matter all the way through. The first is the **`ifindex`**, an interface's number inside its namespace. A `veth` or `macvlan` interface also stores its peer's or parent's number as **`iflink`**; `ip link` prints it as `eth0@if4`. That pair is how you find which host-side interface belongs to which container.

The second is the **connection tracking (`conntrack`)** entry: every NAT rule Docker writes only rewrites the first packet of a flow, and `conntrack` remembers the translation for the rest, in both directions.

### Recap: a container is a process

`containers-primer` (Linux area) teaches what a container is; here is the one idea this lab leans on. A container is an ordinary Linux process in its own **namespaces** (what it can *see*: `net`, `pid`, `mnt`, `uts`, `ipc`, `cgroup`) and its own **control group** (how much it can *use*: memory, Central Processing Unit (CPU) time), on the host's one shared kernel.

A virtual machine (VM), by contrast, boots a kernel of its own and gets a virtual Network Interface Card (NIC) (`containers-reading-vms`).

For this lab only the `net` namespace matters, and the card below shows who makes it when you type `docker run`: `dockerd` asks `containerd`, `containerd` starts a `containerd-shim` per container, and the shim calls `runc`, which makes the namespaces and turns into the container's first process: Process Identifier (PID) 1 inside the container.

```show
title: "docker run, step by step: dockerd, containerd, shim, runc"
text: What dockerd logged while you ran web1, with debug logging on, and the process tree it left behind. Part 1 shows the same processes again.
simplifies: dockerd's log, trimmed to one line per step and timed from the first call; containerd's own call to the shim isn't in that log, so it is drawn from the process tree. The PIDs are this run's; Part 1's run got others.
scene:
  - type: ladder
    parties: [{cli: docker CLI}, {dockerd: dockerd}, {ctrd: containerd}, {shim: "shim + runc"}]
    from: "platform-docker, dockerd 27.5.1 debug log on dockerhost (docker run web1)"
  - type: tree
    nodes:
      - {id: ptini, label: "tini, PID 1"}
      - {id: pdockerd, parent: ptini, label: "dockerd, PID 81"}
      - {id: pctrd, parent: pdockerd, label: "containerd, PID 107"}
      - {id: pshim, parent: ptini, label: "shim-runc-v2, PID 685", hidden: true}
      - {id: phttpd, parent: pshim, label: "httpd, PID 705", hidden: true}
    from: "platform-docker, ps -o pid,ppid,args on dockerhost after docker run web1"
simulate:
  - caption: Before the run, dockerhost's PID 1 (tini) has started dockerd, and dockerd has started its own containerd.
    mark: {pctrd: {text: "child of dockerd", tone: info}}
  - caption: You press Enter. The CLI asks dockerd's API to create the container web1, then, 6 ms later, to start it.
    send:
      - {from: cli, to: dockerd, label: "create web1 (POST /containers/create)", time: "+0 ms"}
      - {from: cli, to: dockerd, label: "start it (POST …/start)", time: "+6 ms"}
  - caption: dockerd picks web1's address. Its IPAM module takes the next free one from the default bridge's pool, 172.17.0.0/16.
    mark: {dockerd: {text: "172.17.0.2 for web1", tone: info}}
  - caption: dockerd writes the container's bundle (its spec and root filesystem) and hands it to containerd as a task to create.
    send:
      - {from: dockerd, to: ctrd, label: "create task (bundle dir)", time: "+11 ms"}
  - caption: containerd starts one containerd-shim-runc-v2 for web1, which runs runc. The shim detaches, so its parent becomes tini, PID 1, and it stays web1's parent for life.
    send:
      - {from: ctrd, to: shim, label: "start shim, runc create"}
    add: [pshim]
    mark: {pshim: {text: "parent: PID 1", tone: info}}
  - caption: Before the program starts, runc's hook calls back into dockerd with the new network namespace. dockerd plugs a veth into docker0 and moves its other end in as eth0; that took 21 ms.
    send:
      - {from: shim, to: dockerd, label: "netns ready: set sandbox key", time: "+113 ms"}
    mark: {dockerd: {text: "veth + eth0 plugged", tone: ok}}
  - caption: runc starts httpd, PID 705 on dockerhost and PID 1 inside web1. containerd reports the task created, then started; runc is gone and the shim stays httpd's parent.
    send:
      - {from: ctrd, to: dockerd, label: "event: /tasks/create", time: "+121 ms"}
      - {from: ctrd, to: dockerd, label: "event: /tasks/start", time: "+126 ms"}
    add: [phttpd]
    mark: {pshim: null, phttpd: {text: "web1's PID 1", tone: ok}}
```

This lab is three layers deep: your Mac runs the PYITE VM, the VM's Docker runs `dockerhost` as a container, and `dockerhost`'s Docker runs the containers you create.

## Part 1 — The default bridge: docker0 and a veth per container

**Why it exists.** A fresh container has a network namespace with only `lo` in it: it can't talk to anything. Docker needs to give every container an interface and a path out without asking you to plan addresses. The default answer, since Docker's first release, is one bridge per host called `docker0`, a private subnet on it (`172.17.0.0/16`) and a `veth` pair per container.

**How it works.** When `dockerd` starts it creates `docker0` and gives it the first address of its subnet, `172.17.0.1/16`, which becomes every container's default gateway. When you run a container without `--network`, Docker:

1. creates a new network namespace for it (Docker keeps them under `/var/run/docker/netns/`, not `/var/run/netns/`, so `ip netns list` doesn't show them);
2. creates a `veth` pair, attaches the host end (named `veth` plus seven hex characters) to `docker0`, moves the other end into the namespace and renames it `eth0`;
3. picks the next free address from the subnet with its IP Address Management (IPAM) module, and on Docker 27 derives the MAC address from it: `02:42` followed by the four bytes of the IP address, so `172.17.0.2` becomes `02:42:ac:11:00:02`;
4. adds a default route via `172.17.0.1`.

> **Docker 28 and later:** step 3's MAC rule is Docker 27's, the version this lab runs (27.5.1). Docker Engine 28.0.0 changed it: "Container interfaces in bridge and macvlan networks now use randomly generated MAC addresses" (moby pull request 48808, in the Docker 28 release notes). On a newer Docker you can't read `web1`'s IP address out of its MAC. Everything else in this Part (the `veth`, `ifindex`/`iflink`, the bridge's forwarding table) works the same.

Look at `docker0` before you start anything. `docker network ls` lists Docker's networks; `ip -br addr show docker0` prints one brief line (`-br`) per interface, here only `docker0`: its name, state and addresses.

```bash on:dockerhost
docker network ls
ip -br addr show docker0
```

```text
NETWORK ID     NAME      DRIVER    SCOPE
509cf38f23ae   bridge    bridge    local
b57bac2a183b   host      host      local
60d78baf7c80   none      null      local
docker0          DOWN           172.17.0.1/16
```

`docker0` is `DOWN` (`NO-CARRIER`) because no port is attached yet: a Linux bridge has carrier only while at least one of its ports does.

**Predict.** After you start `web1`, how many interfaces will `ip -br link show master docker0` list, and what will `web1`'s `eth0` show as its peer index (`eth0@ifN`)?

**Task 1.** Run a container named `web1` (hostname `web1`) from `pyite/tiny` on the default bridge.

```bash on:dockerhost
docker run -d --name web1 --hostname web1 pyite/tiny
```

`-d` (detach) starts the container in the background and prints its ID; `--name web1` is the name every later `docker` command uses for it; `--hostname web1` sets the name the container sees as its own (and writes into its page); `pyite/tiny` is the image. With no `--network` option, Docker puts it on the default bridge.

The image has only BusyBox `ip`, which can't do `-br`. You don't need tools inside a container to inspect its network: enter its namespace from the host with `nsenter` and use the host's own `ip`.

`docker inspect -f '{{.State.Pid}}' web1` prints one field of the container's description, chosen with a Go template (`-f`): the host PID of its first process. `nsenter -t $pid -n` then runs a command in the network namespace (`-n`) of that target process (`-t`). `ip -br link show master docker0` lists only the interfaces whose master is the bridge `docker0`, that is, its ports, and the `SandboxKey` field is the path of the container's namespace file:

```bash on:dockerhost
pid=$(docker inspect -f '{{.State.Pid}}' web1)
nsenter -t $pid -n ip -br addr
nsenter -t $pid -n ip route
ip -br link show master docker0
docker inspect -f '{{.NetworkSettings.SandboxKey}}' web1
```

```text
lo               UNKNOWN        127.0.0.1/8 ::1/128
eth0@if4         UP             172.17.0.2/16
default via 172.17.0.1 dev eth0
172.17.0.0/16 dev eth0 proto kernel scope link src 172.17.0.2
veth7c6166d@if3  UP             02:3b:3c:70:d5:14 <BROADCAST,MULTICAST,UP,LOWER_UP>
/var/run/docker/netns/094d3d1537e0
```

Now let the bridge learn the container's MAC address and read its forwarding database (FDB). `ping -c 2 -W 1` sends two echo requests (`-c`, count) and waits at most one second for each reply (`-W`). `bridge fdb show br docker0` lists the FDB entries of the bridge `docker0`, and `grep -v permanent` drops (`-v` inverts the match) the permanent entries the bridge holds for its own ports' MACs, leaving the ones it learned. `ip neigh show dev docker0` prints `dockerhost`'s Address Resolution Protocol (ARP) table for that interface:

```bash on:dockerhost
ping -c 2 -W 1 172.17.0.2
bridge fdb show br docker0 | grep -v permanent
ip neigh show dev docker0
```

```text
2 packets transmitted, 2 received, 0% packet loss, time 1010ms
02:42:ac:11:00:02 dev veth7c6166d master docker0
172.17.0.2 lladdr 02:42:ac:11:00:02 REACHABLE
```

```show
title: How docker0 learns web1
text: Simulated. The steps behind the outputs above; all of it happens inside dockerhost, so no frame crosses a lab link.
tables:
  "docker0 ports":
    columns: [port, state]
    rows: []
  "docker0 FDB":
    columns: [MAC, port]
    rows: []
simulate:
  - caption: docker0 has no ports, so it has no carrier and shows DOWN even though it is administratively up.
  - caption: Docker plugs veth7c6166d into docker0. The bridge gets carrier and the port goes to forwarding.
    tables: {"docker0 ports": {set: [[veth7c6166d, forwarding]]}}
  - caption: dockerhost pings 172.17.0.2. Its ARP request, a broadcast, enters docker0 and is flooded out every port, here just veth7c6166d.
  - caption: web1 answers with source MAC 02:42:ac:11:00:02. The bridge records that MAC on the ingress port, so the next frames go straight there.
    tables: {"docker0 FDB": {set: [["02:42:ac:11:00:02", veth7c6166d]]}}
```

### What happened

`web1`'s `eth0` is interface 3 in its namespace and says its peer is interface 4 (`@if4`); on `dockerhost`, `veth7c6166d` is interface 4 and says its peer is 3 (`@if3`). Your `veth` name will differ; what matters is that the two numbers point at each other. That is the same `ifindex`/`iflink` match you traced in `hostnet-linux-namespaces`, and it is the reliable way to tie a `vethXXXX` to a container when a host has hundreds.

The bridge learned `02:42:ac:11:00:02` on that port, and the MAC is the IP address `172.17.0.2` in hexadecimal (`ac.11.00.02`). The namespace file lives under `/var/run/docker/netns/`, which is why `ip netns list` can't see Docker's containers but `nsenter` can.

### A container is a process

Before going further, prove that `web1` is just a process. Find its PID on `dockerhost`, its parent, its namespaces, and the kernel it runs on. The commands, line by line:

- `ps -o pid,ppid,args` prints three columns for every process: its PID, its Parent Process ID (PPID) and its command line.
  - The `grep -E` pattern keeps only two lines: the one that starts with `web1`'s PID and the one that starts with its parent's.
  - The parent's PID comes from `/proc/$pid/stat`, the kernel's one-line status of the process, whose space-separated fields are (1) the PID, (2) the program name in parentheses, (3) the state letter and (4) the PPID; `cut -d' ' -f4` cuts that line at spaces (`-d' '`) and keeps field 4 (`-f4`). (Field 2 has no spaces here, `(httpd)`; a program name with a space in it would shift the count.)
- `readlink /proc/$pid/ns/net` prints what the namespace link points at, `net:[inode]`; the loop prints each of the six namespaces for `web1` and, next to it, for `dockerhost`'s PID 1. Two processes share a namespace exactly when the inode numbers match.
- `uname -r` prints the kernel release; `docker exec web1 …` runs a command inside the running container, so the line prints the release the container sees.
- `/proc/$pid/cgroup` names the control group the process belongs to.

```bash on:dockerhost
pid=$(docker inspect -f '{{.State.Pid}}' web1)
ps -o pid,ppid,args | grep -E "^ *($pid|$(cut -d' ' -f4 /proc/$pid/stat)) "
for n in net pid mnt uts ipc cgroup; do echo $n $(readlink /proc/$pid/ns/$n) $(readlink /proc/1/ns/$n); done
uname -r; docker exec web1 uname -r
docker exec web1 ps
cat /proc/$pid/cgroup
```

```text
  655     1 /usr/local/bin/containerd-shim-runc-v2 -namespace moby -id d10503716c8b... -address /var/run/docker/containerd/containerd.sock
  675   655 httpd -f -p 80 -h /www
net net:[4026532771] net:[4026532691]
pid pid:[4026532769] pid:[4026532689]
mnt mnt:[4026532766] mnt:[4026532686]
uts uts:[4026532767] uts:[4026532687]
ipc ipc:[4026532768] ipc:[4026532688]
cgroup cgroup:[4026532770] cgroup:[4026532690]
6.8.0-151-generic
6.8.0-151-generic
PID   USER     TIME  COMMAND
    1 root      0:00 httpd -f -p 80 -h /www
   14 root      0:00 ps
0::/docker/d10503716c8bd1166c0007d0d74f37f254c36c99a781435ccca7b1b11d58551e
```

Now give a container a limit, and list every network namespace on the node. `--memory 32m` caps the container's memory at 32 mebibytes and `--cpus 0.5` at half of one CPU.

The second line builds the path of the container's cgroup directory: `/proc/<pid>/cgroup` holds one line `0::/docker/<id>`, and `cut -d: -f3` keeps the third colon-separated field, the path below `/sys/fs/cgroup`. `memory.max`, `cpu.max` and `memory.current` are the cgroup's files for the memory limit, the CPU quota and the memory in use now.

`lsns -t net` lists the namespaces of one type (`-t`), here network namespaces, with how many processes use each. `docker rm -f` removes the container, stopping it first if it is running (`-f`, force):

```bash on:dockerhost
docker run -d --name capped --memory 32m --cpus 0.5 pyite/tiny
d=/sys/fs/cgroup$(cut -d: -f3 /proc/$(docker inspect -f '{{.State.Pid}}' capped)/cgroup)
cat $d/memory.max $d/cpu.max $d/memory.current
lsns -t net
docker rm -f capped
```

```text
33554432
50000 100000
344064
        NS TYPE NPROCS   PID USER    NETNSID NSFS                           COMMAND
4026532691 net      16     1 root unassigned                                /sbin/tini -- /usr/local/bin/nf-services
4026532771 net       1   675 root          2 /run/docker/netns/f1d6e3f8491a httpd -f -p 80 -h /www
4026532845 net       1   755 root          3 /run/docker/netns/20d1c958e6a5 httpd -f -p 80 -h /www
```

`web1`'s `httpd` is PID 675 on `dockerhost` and PID 1 inside its own `pid` namespace; its parent is the `containerd-shim`. Every namespace link differs from PID 1's on `dockerhost`, and both report kernel `6.8.0-151-generic`, the PYITE VM's kernel: there is no second kernel. `--memory 32m` became `memory.max` 33554432 bytes (32 × 1,048,576) and `--cpus 0.5` became `cpu.max` "50000 100000", meaning 50,000 microseconds of CPU in every 100,000. `lsns` lists the node's own namespace (16 processes) and one per container.

Compare the VM under the lab. These run on the PYITE VM itself (`limactl shell pyite`), read-only. `ethtool -i eth0` prints the driver behind `eth0`, and `head -1` keeps its first line, the driver name; `systemd-detect-virt` names the hypervisor the VM runs under; `ps -o pid,args -C dockerd` lists PID and command line for every process whose command name is `dockerd` (`-C`):

```console
uname -r
ethtool -i eth0 | head -1
systemd-detect-virt
ps -o pid,args -C dockerd
```

```text
6.8.0-151-generic
driver: virtio_net
apple
    PID COMMAND
    919 /usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock
2472170 dockerd --host unix:///var/run/docker.sock
```

The VM's `eth0` is a `virtio_net` device that Apple's Virtualization framework provides, because the VM has its own kernel and needs a (virtual) NIC. And the VM's process list shows **two** `dockerd`s: its own (PID 919) and the one inside `dockerhost`, which is just another process to the VM's kernel.

```quiz
question: "After docker run starts web1 on the default bridge, what connects web1 to docker0?"
choices:
  - text: "A veth pair: eth0 inside web1's namespace and a vethXXXX end enslaved to docker0"
    correct: true
    why: "Each container on a bridge network gets its own veth pair, one end per side."
  - text: "web1 shares dockerhost's eth1"
    why: "That's host networking (Part 6); bridge networking gives the container its own interface."
  - text: "A VXLAN tunnel"
    why: "On one host Docker uses plain veth pairs; overlays are for multi-host networks."
```

```quiz
question: "web1's eth0 shows as eth0@ifN. What is N?"
choices:
  - text: "The ifindex of the veth peer on dockerhost, the end attached to docker0"
    correct: true
    why: "@ifN names the peer's index in its own namespace."
  - text: "web1's container number"
    why: "Container IDs are hex strings; N is an interface index."
  - text: "The VLAN docker0 puts web1 in"
    why: "The default bridge has no VLANs; N is the peer's ifindex."
```

## Part 2 — User-defined bridges and the embedded DNS server

**Why it exists.** Containers come and go, and their addresses change every time. Applications need to find each other by name. On the default bridge, Docker's only old answer was `--link`, which wrote `/etc/hosts` entries and is now deprecated. A user-defined bridge network fixes this: Docker answers DNS queries for the names of the containers on that network.

**Why not just improve the default bridge?** Docker's documentation calls the default bridge "a legacy detail of Docker", not recommended for production, and says user-defined bridges are superior to it for three reasons: automatic DNS resolution between containers, better isolation (every container started without a network option lands on the default bridge, so unrelated applications can talk to each other there), and containers that can be attached and detached on the fly ([Docker: Bridge network driver, "Differences between user-defined bridges and the default bridge"](https://docs.docker.com/engine/network/drivers/bridge/)). The documentation doesn't say why the default bridge itself never gained name resolution.

**How it works.** `docker network create appnet` makes a second Linux bridge, named `br-` plus the first 12 characters of the network's ID, with its own subnet. Each container on it gets `nameserver 127.0.0.11` in `/etc/resolv.conf`. Nothing listens on port 53 there, though. Docker's resolver runs as one thread of work (a goroutine, in the Go language) inside `dockerd`. It opens a User Datagram Protocol (UDP) socket and a TCP socket on random ports at `127.0.0.11` **inside the container's namespace** and adds two NAT rules in that namespace's `nat` table:

- `DOCKER_OUTPUT`: a destination NAT (DNAT) of `127.0.0.11:53` to the random port, for packets the container sends;
- `DOCKER_POSTROUTING`: a source NAT (SNAT) of the reply's source port back to `53`, so the application sees a reply with source port 53, the port it queried.

The resolver answers names of containers (and their `--network-alias`es) on the networks this container shares, and forwards every other name to the host's DNS servers.

```mermaid
sequenceDiagram
  participant A as app (nslookup)
  participant N as app netns nat table
  participant R as dockerd resolver<br/>127.0.0.11:54399
  A->>N: UDP dst 127.0.0.11:53 "web?"
  N->>R: DNAT dst port 53 → 54399
  R-->>N: "web = 10.88.0.2" src port 54399
  N-->>A: SNAT src port → 53
```

The default bridge gets none of this. A container there gets a copy of the host's `/etc/resolv.conf`, minus any loopback servers, which would mean the container's own loopback. If no server is left (as on `dockerhost`, whose file names none: PYITE removes the outer Docker's `127.0.0.11` from every lab node), Docker 27 fills in Google's public servers `8.8.8.8` and `8.8.4.4`: they are the `defaultIPv4NSs` in moby's `resolvconf` package. In this lab, with no internet behind `dockerhost`, such a lookup would simply time out.

**Predict.** After Task 2, `app` and `web` sit on `appnet` and `web1` stays on the default bridge. Which of these will work: `app` resolving `web`, `web1` resolving `web`, `web1` pinging `web`'s address `10.88.0.2` directly?

**Task 2.** Create a user-defined bridge network `appnet` with subnet `10.88.0.0/24`, and run two containers `web` and `app` (hostnames to match) on it.

```bash on:dockerhost
docker network create --subnet 10.88.0.0/24 appnet
docker run -d --name web --hostname web --network appnet pyite/tiny
docker run -d --name app --hostname app --network appnet pyite/tiny
```

`--subnet 10.88.0.0/24` tells Docker's IPAM which range to hand out on the new network (without it, Docker picks a free range of its own), and the last word, `appnet`, is the network's name. `--network appnet` attaches each container to it instead of the default bridge.

Verify the new bridge, the name lookup, and the resolver's sockets and NAT rules inside `app`'s namespace. `ip -br addr show type bridge` lists every interface of type bridge. `nslookup web 127.0.0.11` asks for the name `web` and sends the query to the server given as its second argument.

`iptables -t nat -S DOCKER_OUTPUT` prints the rules of one chain in the `nat` table (`-t nat`; without `-t` it reads the `filter` table) in the form of the commands that would create them (`-S`); the first line of that form, `-N <chain>` ("new chain"), or `-P <chain> ACCEPT` (its policy) for a built-in chain, is left out of the outputs in this lab and marked `…`.

`ss -lntup` lists sockets that are listening (`-l`), with numeric ports (`-n`), for TCP (`-t`) and UDP (`-u`), and the process that owns each (`-p`):

```bash on:dockerhost
ip -br addr show type bridge
docker exec app cat /etc/resolv.conf
docker exec app nslookup web 127.0.0.11
pid=$(docker inspect -f '{{.State.Pid}}' app)
nsenter -t $pid -n iptables -t nat -S DOCKER_OUTPUT
nsenter -t $pid -n ss -lntup
```

```text
docker0          UP             172.17.0.1/16 fe80::42:e1ff:fe22:11ae/64
br-0971908831d8  UP             10.88.0.1/24 fe80::42:7dff:fea8:1084/64
nameserver 127.0.0.11
search .
options edns0 trust-ad ndots:0
Server:		127.0.0.11
Address:	127.0.0.11:53
Name:	web
Address: 10.88.0.2
…
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:45313
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:54399
Netid State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess
udp   UNCONN 0      0         127.0.0.11:54399      0.0.0.0:*    users:(("dockerd",pid=45,fd=48))
tcp   LISTEN 0      4096      127.0.0.11:45313      0.0.0.0:*    users:(("dockerd",pid=45,fd=49))
tcp   LISTEN 0      9                  *:80               *:*    users:(("httpd",pid=1482,fd=3))
```

Step through `app`'s lookup, using the ports from the output above:

```show
title: "app asks 127.0.0.11 for web"
text: Simulated. The two NAT rules and the resolver inside app's network namespace, using the ports from the output above.
tables:
  "packet":
    columns: [field, value]
    rows:
      - [source, "127.0.0.1:random"]
      - [destination, "127.0.0.11:53"]
      - [question, "web?"]
simulate:
  - caption: nslookup in app sends a UDP query with destination 127.0.0.11 port 53. Nothing listens on port 53 in app's namespace.
  - caption: The OUTPUT hook runs DOCKER_OUTPUT, which rewrites the destination port to 54399, where dockerd's resolver socket listens inside app's namespace.
    tables: {"packet": {set: [[destination, "127.0.0.11:54399 (DNAT)"]]}}
  - caption: The resolver knows every container on appnet. It answers web = 10.88.0.2 with source port 54399.
    tables: {"packet": {set: [[source, "127.0.0.11:54399"], [destination, "127.0.0.1:random"], [question, "answer 10.88.0.2"]]}}
  - caption: DOCKER_POSTROUTING rewrites the source port back to 53, so nslookup sees a reply with source port 53, the port it queried.
    tables: {"packet": {set: [[source, "127.0.0.11:53 (SNAT)"]]}}
```

Now the "what if": try the same lookup and a direct ping from `web1` on the default bridge. BusyBox `nslookup -timeout=2` gives up after two seconds. The two `iptables -S` lines read Docker's isolation chains in the `filter` table.

```bash on:dockerhost
docker exec web1 nslookup -timeout=2 web 127.0.0.11
docker exec web1 ping -c 1 -W 1 10.88.0.2
iptables -S DOCKER-ISOLATION-STAGE-1
iptables -S DOCKER-ISOLATION-STAGE-2
```

```text
nslookup: write to '127.0.0.11': Connection refused
;; connection timed out; no servers could be reached
1 packets transmitted, 0 packets received, 100% packet loss
…
-A DOCKER-ISOLATION-STAGE-1 -i br-0971908831d8 ! -o br-0971908831d8 -j DOCKER-ISOLATION-STAGE-2
-A DOCKER-ISOLATION-STAGE-1 -i docker0 ! -o docker0 -j DOCKER-ISOLATION-STAGE-2
-A DOCKER-ISOLATION-STAGE-1 -j RETURN
…
-A DOCKER-ISOLATION-STAGE-2 -o br-0971908831d8 -j DROP
-A DOCKER-ISOLATION-STAGE-2 -o docker0 -j DROP
-A DOCKER-ISOLATION-STAGE-2 -j RETURN
```

### What happened

The socket `ss` shows belongs to process `dockerd`, yet it sits inside `app`'s namespace: `dockerd` entered the namespace to open it. Only the NAT rules make `127.0.0.11:53` reach it. In `web1`, nothing listens at `127.0.0.11`, so the query was refused. The ping failed for a different reason: routing would carry it (`dockerhost` has both bridges connected), but the two isolation chains drop any packet whose ingress interface is one Docker bridge and whose egress interface is another. Docker networks are separate segments by design; a container joins a second network with `docker network connect` when it must talk across.

```quiz
question: "After Task 2, which works: app resolving web, web1 resolving web, or web1 pinging 10.88.0.2?"
choices:
  - text: "Only app resolving web; the default bridge has no embedded DNS for appnet names, and Docker isolates the two bridges"
    correct: true
    why: "Names are served by 127.0.0.11 to containers on the same user-defined network, and Docker's rules drop traffic between bridge networks."
  - text: "All three, because they're on one host"
    why: "Docker deliberately isolates networks from each other, even on one host."
  - text: "Only web1 pinging 10.88.0.2, because addresses always work"
    why: "Docker's isolation rules drop traffic between different bridge networks."
```

```quiz
question: "app queries 127.0.0.11 on UDP port 53, but the embedded server listens on another port. Why does app see a reply with source port 53?"
choices:
  - text: "Docker's NAT rules redirect the query to the real port and rewrite the reply's source port back to 53"
    correct: true
    why: "DOCKER_OUTPUT redirects the query, and DOCKER_POSTROUTING undoes the port change on the reply."
  - text: "The resolver ignores the source port"
    why: "Resolvers check it; a reply from an unexpected port would be discarded."
  - text: "dockerd listens on port 53 directly"
    why: "It listens on a random high port inside the container's namespace; NAT hides that."
```

<details class="deeper"><summary>Going deeper: what the embedded resolver answers, and what it forwards</summary>

The embedded resolver answers only names it owns and passes everything else on, so a broken lookup can fail in two different places.

**Names it owns.** For a container on a user-defined network, the resolver answers IPv4 address (A) and IPv6 address (AAAA) queries for: each container's name and its `--network-alias`es, but only for containers that share a network with the asker. Several containers with one alias get several answers, which is a crude load balancer. Reverse lookups (pointer, PTR, queries) for those addresses are answered too.

**Everything else.** Other names go to the "external" servers that Docker copied from the host's `/etc/resolv.conf` when the container started. Docker's documentation says requests to servers given with `--dns` are forwarded from the container's network namespace, so `--dns=127.0.0.1` means the container's own loopback. If the host uses a local stub such as `127.0.0.53` (systemd-resolved), Docker reads the real upstream servers from `/run/systemd/resolve/resolv.conf` instead, because a loopback address would mean the container's own loopback.

**`ndots:0`.** The `options ... ndots:0` line in `app`'s `resolv.conf` tells the stub resolver to try every name as written first, before adding a search domain. That avoids several wasted queries for each external name.

**Failure signs.** `Connection refused` at `127.0.0.11` (as in `web1`) means no embedded resolver for that network. A timeout for an external name while container names resolve means the forwarding path is broken: the host's upstream servers, or a firewall rule between the container and them.

</details>

## Part 3 — Getting out: masquerade, and what happens without it

**Why it exists.** Container subnets are private and are invented on each host, so the rest of the network has no route to them. For a container to reach anything outside, Docker hides it behind the host's own address, exactly like the home router you built with `masquerade` in `hostnet-linux-namespaces`.

**How it works.** For every bridge network, Docker adds one rule to the `nat` table's `POSTROUTING` chain: source in the network's subnet, egress interface not the network's own bridge, `MASQUERADE`. The packet leaves `eth1` with source address `192.168.50.10`, and `conntrack` records the original and the reply tuple. Docker 27 writes these rules with the `iptables` command; on this Alpine node `iptables` is `iptables-nft`, so the same rules also appear in `nft list ruleset`, marked "managed by iptables-nft".

```figure
type: stack
title: app's ICMP echo request, before and after masquerade on dockerhost
layers:
  - {name: Ethernet, bytes: 14}
  - {name: IPv4 src, bytes: 4, highlight: true}
  - {name: IPv4 dst, bytes: 4}
  - {name: ICMP, bytes: 8}
hops:
  - {at: "app eth0 → br-0971908831d8", values: {Ethernet: "app MAC → bridge MAC", IPv4 src: "10.88.0.3", IPv4 dst: "192.168.50.100", ICMP: "Echo req"}}
  - {at: "dockerhost eth1 → client", values: {Ethernet: "dockerhost → client", IPv4 src: "192.168.50.10", IPv4 dst: "192.168.50.100", ICMP: "Echo req"}}
```

Watch it: capture on `client` while `app` pings it, then read the rule and the `conntrack` entry on `dockerhost`. In the capture, `timeout 8` stops `tcpdump` after eight seconds at most; `-l` prints each line as soon as it is decoded, `-n` shows addresses as numbers, `-i eth1` captures on `eth1`, `-c 2` stops after two packets, and `icmp` is the capture filter. On `dockerhost`, `conntrack -L -p icmp` lists the connection tracking table (`-L`), only entries for protocol ICMP, the Internet Control Message Protocol (`-p`).

```bash on:client
timeout 8 tcpdump -lni eth1 -c 2 icmp
```

```bash on:dockerhost
docker exec app ping -c 2 -W 1 192.168.50.100
iptables -t nat -S POSTROUTING
conntrack -L -p icmp
```

```text
IP 192.168.50.10 > 192.168.50.100: ICMP echo request, id 32, seq 0, length 64
IP 192.168.50.100 > 192.168.50.10: ICMP echo reply, id 32, seq 0, length 64
…
-A POSTROUTING -s 10.88.0.0/24 ! -o br-0971908831d8 -j MASQUERADE
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
icmp     1 29 src=10.88.0.3 dst=192.168.50.100 type=8 code=0 id=32 src=192.168.50.100 dst=192.168.50.10 type=0 code=0 id=32 mark=0 use=1
```

Some networks don't want NAT: a data-center fabric that routes container subnets, or a monitoring tool that must see real source addresses. Docker lets you turn masquerade off per network with the driver option `com.docker.network.bridge.enable_ip_masquerade=false`. Then the rest of the network must know a route to the container subnet.

```show
title: "app's ping leaves through MASQUERADE and comes back through conntrack"
text: Simulated. Live animates the real ICMP on the dockerhost–client link; run the ping above while the card is active.
live:
  link: client:eth1
  filter: icmp
  label: ICMP
  color: "#e8590c"
tables:
  "dockerhost: conntrack":
    columns: [original, expected reply]
    rows: []
simulate:
  - caption: app sends an echo request with source address 10.88.0.3 and destination 192.168.50.100. It leaves app's eth0, crosses the veth into br-0971908831d8, and dockerhost routes it toward egress interface eth1.
  - caption: In POSTROUTING, the MASQUERADE rule matches (source 10.88.0.0/24, egress interface not the bridge) and rewrites the source address to eth1's 192.168.50.10. conntrack records both directions.
    ports: {dockerhost:eth1: {text: "SNAT", tone: info}}
    tables: {"dockerhost: conntrack": {set: [["10.88.0.3 → 192.168.50.100", "192.168.50.100 → 192.168.50.10"]]}}
    send:
      - {from: dockerhost, to: client, label: "src 192.168.50.10", color: "#e8590c"}
  - caption: client knows 192.168.50.10, so it replies with destination address 192.168.50.10.
    send:
      - {from: client, to: dockerhost, label: "dst 192.168.50.10", color: "#c2255c"}
  - caption: The reply matches the conntrack entry, so dockerhost restores destination address 10.88.0.3 before routing it into br-0971908831d8 and app's veth.
    ports: {dockerhost:eth1: {text: "un-NAT", tone: ok}}
```

```show
title: The MASQUERADE rule and the conntrack entry it leaves
text: What dockerhost's NAT table and connection tracker hold for app's ping, as Part 3's commands print them.
simplifies: The DOCKER_POSTROUTING rule, the ICMP type and code fields and the conntrack timeout are left out.
scene:
  type: table
  from: "platform-docker, iptables -t nat -S POSTROUTING and conntrack -L -p icmp on dockerhost"
tables:
  "dockerhost: source NAT (POSTROUTING)":
    columns: [source, out interface, target]
    rows:
      - [10.88.0.0/24, "! br-0971908831d8", MASQUERADE]
      - [172.17.0.0/16, "! docker0", MASQUERADE]
  "dockerhost: tracked pings (conntrack)":
    columns: [direction, src, dst]
    rows: []
simulate:
  - caption: app pings client from 10.88.0.3. The packet leaves the bridge for eth1, so it matches the appnet rule; the docker0 rule is for the default bridge.
    mark: {"dockerhost: source NAT (POSTROUTING)": {10.88.0.0/24: info}}
  - caption: MASQUERADE puts eth1's address in as the source. conntrack records the original tuple, and the reply it now expects, to 192.168.50.10.
    tables: {"dockerhost: tracked pings (conntrack)": {set: [[original, 10.88.0.3, 192.168.50.100], [expected reply, 192.168.50.100, 192.168.50.10]]}}
    mark: {"dockerhost: source NAT (POSTROUTING)": {10.88.0.0/24: ok}, "dockerhost: tracked pings (conntrack)": {expected reply: {dst: info}}}
  - caption: client's capture shows the echo request from 192.168.50.10, and its reply goes to 192.168.50.10.
    mark: {"dockerhost: source NAT (POSTROUTING)": {10.88.0.0/24: null}}
  - caption: The reply matches the expected-reply tuple (ICMP id 32), so conntrack writes 10.88.0.3 back as the destination. No rule is read on the way in.
    mark: {"dockerhost: tracked pings (conntrack)": {expected reply: ok}}
```

**Predict.** You will create network `direct` (`10.99.0.0/24`) with masquerade off and run `probe` (`10.99.0.2`) on it. `client` has no route to `10.99.0.0/24`. When `probe` pings `client`, will `client` see the echo request, and where will its echo reply go?

**Task 3.** Create bridge network `direct` with subnet `10.99.0.0/24` and masquerade disabled, run container `probe` on it with address `10.99.0.2`, and give `client` the route it needs so that `probe` reaches `client`.

```bash on:dockerhost
docker network create --subnet 10.99.0.0/24 \
  -o com.docker.network.bridge.enable_ip_masquerade=false direct
docker run -d --name probe --hostname probe --network direct --ip 10.99.0.2 pyite/tiny
docker exec probe ping -c 2 -W 1 192.168.50.100
```

`-o com.docker.network.bridge.enable_ip_masquerade=false` passes one option (`-o`) to the bridge driver, here "no MASQUERADE rule for this network"; `--ip 10.99.0.2` asks for that exact address instead of the next free one.

```text
2 packets transmitted, 0 packets received, 100% packet loss
```

`client` received the request with source address `10.99.0.2`, but it has no route back: its table holds only its own LANs and the management network on `eth0`, with no default route, so the kernel couldn't send the reply at all (`ip route get 10.99.0.2` on `client` answers `Network unreachable`). Add the return route on `client`: packets for `10.99.0.0/24` go to the next hop (`via`) `192.168.50.10`, out of interface (`dev`) `eth1`:

```bash on:client
ip route add 10.99.0.0/24 via 192.168.50.10 dev eth1
```

```bash on:dockerhost
docker exec probe ping -c 2 -W 1 192.168.50.100
conntrack -L -p icmp
```

```text
2 packets transmitted, 2 packets received, 0% packet loss
icmp     1 17 src=10.99.0.2 dst=192.168.50.100 type=8 code=0 id=14 [UNREPLIED] src=192.168.50.100 dst=10.99.0.2 type=0 code=0 id=14 mark=0 use=1
icmp     1 29 src=10.99.0.2 dst=192.168.50.100 type=8 code=0 id=20 src=192.168.50.100 dst=10.99.0.2 type=0 code=0 id=20 mark=0 use=1
icmp     1 10 src=10.88.0.3 dst=192.168.50.100 type=8 code=0 id=32 src=192.168.50.100 dst=192.168.50.10 type=0 code=0 id=32 mark=0 use=1
```

```show
title: "probe without masquerade: the reply needs a route"
text: Simulated. The two attempts in Task 3, before and after client's route.
simulate:
  - caption: probe sends an echo request with source address 10.99.0.2. No MASQUERADE rule matches, so it leaves eth1 unchanged.
    send:
      - {from: dockerhost, to: client, label: "src 10.99.0.2", color: "#e8590c"}
  - caption: client has no route to 10.99.0.2 and no default route, so it can't send the reply at all. conntrack on dockerhost marks the entry UNREPLIED.
    ports: {client:eth1: {text: "no route", tone: bad}}
    send:
      - {from: client, to: dockerhost, label: "dst 10.99.0.2", color: "#c2255c", drop: "no route"}
  - caption: You add 10.99.0.0/24 via 192.168.50.10 on client. The next reply goes out eth1 to dockerhost, which routes it to probe untouched.
    ports: {client:eth1: {text: "route added", tone: ok}}
    send:
      - {from: dockerhost, to: client, label: "src 10.99.0.2", color: "#e8590c"}
      - {from: client, to: dockerhost, label: "dst 10.99.0.2", color: "#c2255c", at: 1}
```

### What happened

`iptables -t nat -S POSTROUTING` gained no rule for `10.99.0.0/24`: that is all "masquerade off" means. Compare the `conntrack` entries. For `app`, the expected reply has destination address `192.168.50.10` (translated); for `probe`, it has destination `10.99.0.2` (untouched). The first `probe` attempt sits `[UNREPLIED]`, because the reply never came back through `dockerhost`. Once `client` had a route, the packets crossed unchanged, and `client`'s `tcpdump` would show source address `10.99.0.2`.

Docker 27 also lets `client` open connections straight to `probe`'s own address now that the route exists, although `probe` publishes no port. `curl -s -m 3` fetches the page quietly (`-s`, no progress meter) and gives up after three seconds (`-m 3`):

```bash on:client
curl -s -m 3 http://10.99.0.2/
```

```text
probe
```

> **Docker 28 and later:** this direct connection is exactly what Docker Engine 28.0.0 stopped. Its release notes say direct routed access to container ports that aren't published with `-p` is now blocked (moby pull request 48724), and the current [port publishing](https://docs.docker.com/engine/network/port-publishing/) page says remote hosts aren't allowed direct access to container IP addresses by default.
>
> To get Docker 27's behavior on a newer Docker, a network opts in with the gateway mode `com.docker.network.bridge.gateway_mode_ipv4=routed` (no NAT, and the firewall admits only published ports) or `nat-unprotected` (the legacy behavior, every port reachable); the daemon option `allow-direct-routing` (added in 28.2.0) or the network option `com.docker.network.bridge.trusted_host_interfaces` lets routed packets reach published ports.

```quiz
question: "probe (10.99.0.2) on network direct, with masquerade off, pings client. What does client see?"
choices:
  - text: "The echo request with source 10.99.0.2; its reply needs a route back to 10.99.0.0/24"
    correct: true
    why: "Without masquerade the source isn't rewritten, so client must know how to reach the container's subnet."
  - text: "Nothing, because Docker blocks traffic without masquerade"
    why: "Disabling masquerade only stops the rewrite; the packet still leaves."
  - text: "The echo request with source 192.168.50.10"
    why: "That would be after masquerade, which is off on this network."
```

```quiz
question: "How does the reply to app's masqueraded ping find its way back to app?"
choices:
  - text: "conntrack remembers the translation and reverses it on the reply"
    correct: true
    why: "The reply arrives for dockerhost's address and conntrack rewrites the destination back to app's."
  - text: "client has a route to appnet"
    why: "client never learns appnet; it replies to dockerhost's address."
  - text: "Docker sends the reply over the embedded DNS server"
    why: "DNS isn't involved in forwarding replies."
```

## Part 4 — Published ports: DNAT and docker-proxy

**Why it exists.** Masquerade only lets containers start connections. A web server in a container needs the opposite: `client` must reach it, and `client` only knows `dockerhost`'s address. Publishing a port (`-p 8080:80`) says "connections to the host's port 8080 belong to this container's port 80".

**Why NAT and not routes.** Docker's documentation describes the situation port mapping works in: a published port is reachable on the host's own addresses, which are likely to be routable for any external client, whereas no routes are normally set up in the host's network for the container addresses that exist inside a host.

Routing to container addresses directly ("direct routing") is possible, with static routes or the Border Gateway Protocol (BGP), and the documentation suggests it particularly for IPv6, where you may prefer to avoid NAT ([Docker: Port publishing and mapping, "Direct routing"](https://docs.docker.com/engine/network/port-publishing/)).

The trade-off is the one this Part shows: NAT works with no help from the network, at the price of a translation on every connection and a host port per published service.

**How it works.** Docker writes two rules and starts one helper per published port and address family:

- a DNAT rule in the `nat` table's `DOCKER` chain, which `PREROUTING` jumps to for every packet addressed to a local address: destination port 8080 becomes `10.88.0.4:80`;
- an `ACCEPT` rule in the `filter` table's `DOCKER` chain, which `FORWARD` jumps to for packets whose egress interface is the network's bridge, so the rewritten packet may enter the bridge;
- a `docker-proxy` process listening on `0.0.0.0:8080`. It catches what the DNAT rule can't see, chiefly connections that `dockerhost` itself opens to `127.0.0.1:8080`, because locally generated packets addressed to loopback never pass `PREROUTING`.

```mermaid
flowchart LR
  C["client SYN<br/>dst 192.168.50.10:8080"] --> PRE["nat PREROUTING<br/>→ DOCKER: DNAT 10.88.0.4:80"]
  PRE --> RT{"route"}
  RT --> FWD["filter FORWARD<br/>→ DOCKER: ACCEPT dst 10.88.0.4:80"]
  FWD --> BR["br-0971908831d8"] --> S["shop eth0:80"]
  L["dockerhost curl 127.0.0.1:8080"] --> PX["docker-proxy :8080"] --> BR
```

Your firewall rules belong in `DOCKER-USER`, which `FORWARD` runs first and Docker never rewrites; rules you add to `DOCKER` can be overwritten whenever Docker reconciles its rules.

**Predict.** When `client` connects to `192.168.50.10:8080`, which source address will `shop` see in the packets that reach it: `192.168.50.10` or `192.168.50.100`?

**Task 4.** Run container `shop` (hostname `shop`) on `appnet`, publishing `dockerhost` TCP port 8080 to its port 80, and fetch its page from `client`.

```bash on:dockerhost
docker run -d --name shop --hostname shop --network appnet -p 8080:80 pyite/tiny
docker ps --format '{{.Names}} {{.Ports}}'
iptables -t nat -S DOCKER
iptables -S DOCKER
ss -lntp | grep 8080
```

`-p 8080:80` publishes the container's TCP port 80 (the number after the colon) on port 8080 of every host address (the number before it). `docker ps --format '{{.Names}} {{.Ports}}'` lists running containers with a Go template that prints only each one's name and published ports. The first `iptables` line reads the `nat` table's `DOCKER` chain, the second the `filter` table's chain of the same name. `ss -lntp` lists listening TCP sockets with their processes, as in Part 2.

```text
shop 0.0.0.0:8080->80/tcp, [::]:8080->80/tcp
…
-A DOCKER -i br-0971908831d8 -j RETURN
-A DOCKER -i docker0 -j RETURN
-A DOCKER ! -i br-0971908831d8 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 10.88.0.4:80
…
-A DOCKER -d 10.88.0.4/32 ! -i br-0971908831d8 -o br-0971908831d8 -p tcp -m tcp --dport 80 -j ACCEPT
LISTEN 0      4096         0.0.0.0:8080       0.0.0.0:*    users:(("docker-proxy",pid=2241,fd=4))
LISTEN 0      4096            [::]:8080          [::]:*    users:(("docker-proxy",pid=2247,fd=4))
```

```bash on:client
curl -s -m 3 http://192.168.50.10:8080/
```

```text
shop
```

Read the translation on `dockerhost`; `-p tcp --dport 8080` keeps only TCP entries whose original destination port is 8080:

```bash on:dockerhost
conntrack -L -p tcp --dport 8080
```

```text
tcp      6 119 TIME_WAIT src=192.168.50.100 dst=192.168.50.10 sport=34814 dport=8080 src=10.88.0.4 dst=192.168.50.100 sport=80 dport=34814 [ASSURED] mark=0 use=1
```

Watch the connection on `client`'s link first, then follow the same packets inside `dockerhost`:

```show
title: client's HTTP request to the published port
text: Simulate shows the DNAT on dockerhost; Live captures real TCP on client:eth1 after Task 4.
live:
  link: client:eth1
  filter: tcp port 8080
  label: TCP 8080
  color: "#1971c2"
simulate:
  - caption: "client opens a connection to the published port: a TCP SYN with source address 192.168.50.100, port 34814, and destination address 192.168.50.10, port 8080. On this link the destination is still dockerhost's own address; the DNAT to shop happens inside dockerhost."
    send:
      - path: [client, dockerhost]
        label: "SYN dst=192.168.50.10:8080"
        color: "#1971c2"
        pdu: {proto: TCP SYN, Src IP: 192.168.50.100, Dst IP: 192.168.50.10, Src port: "34814", Dst port: "8080"}
        tag: [Dst IP, Dst port]
  - caption: shop answers from 10.88.0.4 port 80. On the way out, conntrack on dockerhost reverses the DNAT, so the SYN-ACK client sees has source 192.168.50.10, port 8080, the address it called. The next card follows the same packets inside dockerhost.
    send:
      - path: [dockerhost, client]
        label: "SYN-ACK src=192.168.50.10:8080"
        color: "#2f9e44"
        pdu: {proto: TCP SYN-ACK, Src IP: 192.168.50.10, Dst IP: 192.168.50.100, Src port: "8080", Dst port: "34814"}
        tag: [Src IP, Src port]
```

```show
title: "A published port, one packet at a time"
text: Simulated. client's connection to dockerhost port 8080 and the DNAT that carries it to shop.
tables:
  "packet":
    columns: [field, value]
    rows:
      - [source, "192.168.50.100:34814"]
      - [destination, "192.168.50.10:8080"]
  "dockerhost: conntrack":
    columns: [original, expected reply]
    rows: []
simulate:
  - caption: client sends a TCP SYN with destination address 192.168.50.10, port 8080.
    send:
      - {from: client, to: dockerhost, label: "SYN dst :8080", color: "#1971c2"}
  - caption: In PREROUTING, the DOCKER chain's DNAT rule rewrites the destination to 10.88.0.4:80. The source address stays 192.168.50.100, so shop sees the real client.
    ports: {dockerhost:eth1: {text: "DNAT", tone: info}}
    tables: {"packet": {set: [[destination, "10.88.0.4:80"]]}, "dockerhost: conntrack": {set: [["192.168.50.100 → 192.168.50.10:8080", "10.88.0.4:80 → 192.168.50.100"]]}}
  - caption: The routing decision picks egress interface br-0971908831d8; FORWARD jumps to the filter DOCKER chain, whose ACCEPT rule lets the SYN into the bridge and shop's veth.
  - caption: shop answers SYN-ACK with source 10.88.0.4:80. conntrack matches the reply tuple and rewrites the source back to 192.168.50.10:8080 before it leaves eth1.
    tables: {"packet": {set: [[source, "192.168.50.10:8080 (un-DNAT)"], [destination, "192.168.50.100:34814"]]}}
    send:
      - {from: dockerhost, to: client, label: "SYN-ACK src :8080", color: "#2f9e44"}
```

```show
title: The DNAT rule and the conntrack entry, side by side
text: dockerhost's DOCKER chains and the connection client made to port 8080, as Task 4's commands print them.
simplifies: The RETURN rules for traffic from the bridges are left out; the conntrack entry is shown as one row, without its TIME_WAIT timer.
scene:
  type: table
  from: "platform-docker, iptables -t nat -S DOCKER, iptables -S DOCKER, conntrack -L on dockerhost"
tables:
  "dockerhost: port rules (DOCKER chains)":
    columns: [table, match, action]
    rows:
      - [nat, "! -i br-… tcp dport 8080", "DNAT 10.88.0.4:80"]
      - [filter, "-d 10.88.0.4 tcp dport 80", ACCEPT]
  "dockerhost: tracked connection (TCP 8080)":
    columns: [direction, src, dst]
    rows: []
simulate:
  - caption: client's SYN arrives on eth1 for 192.168.50.10:8080. In PREROUTING, as the packet arrives, the nat DOCKER chain's DNAT rule (destination NAT) matches.
    mark: {"dockerhost: port rules (DOCKER chains)": {nat: info}}
  - caption: The destination becomes 10.88.0.4:80, shop. The source stays 192.168.50.100:34814, so shop sees the real client.
    tables: {"dockerhost: tracked connection (TCP 8080)": {set: [[original, "192.168.50.100:34814", "192.168.50.10:8080"], [reply, "10.88.0.4:80", "192.168.50.100:34814"]]}}
    mark: {"dockerhost: port rules (DOCKER chains)": {nat: ok}, "dockerhost: tracked connection (TCP 8080)": {reply: {src: info}}}
  - caption: Routed toward br-0971908831d8, the packet meets FORWARD, which jumps to the filter DOCKER chain; its ACCEPT rule lets it in.
    mark: {"dockerhost: port rules (DOCKER chains)": {nat: null, filter: ok}}
  - caption: shop answers from 10.88.0.4:80. That matches the reply tuple, so conntrack puts 192.168.50.10:8080 back as the source before the SYN-ACK leaves eth1.
    mark: {"dockerhost: port rules (DOCKER chains)": {filter: null}, "dockerhost: tracked connection (TCP 8080)": {reply: ok}}
```

```figure
type: stack
title: client's SYN to the published port, before and after DNAT on dockerhost
layers:
  - {name: Ethernet, bytes: 14}
  - {name: IPv4 src, bytes: 4}
  - {name: IPv4 dst, bytes: 4, highlight: true}
  - {name: TCP dst port, bytes: 2, highlight: true}
hops:
  - {at: "client eth1 → dockerhost eth1", values: {Ethernet: "client → dockerhost", IPv4 src: "192.168.50.100", IPv4 dst: "192.168.50.10", TCP dst port: "8080"}}
  - {at: "br-0971908831d8 → shop eth0", values: {Ethernet: "bridge → shop", IPv4 src: "192.168.50.100", IPv4 dst: "10.88.0.4", TCP dst port: "80"}}
```

### What happened

The `conntrack` entry's first half is what `client` sent (destination `192.168.50.10:8080`), and its second half is the reply `dockerhost` expects: source `10.88.0.4:80`, destination `192.168.50.100`. So `shop` saw the real client address `192.168.50.100`: only the destination was rewritten, which is why web servers behind published ports can log real client addresses. The `! -i br-0971908831d8` in both rules excludes traffic that starts on the same bridge; containers on `appnet` talk to `shop` directly at `10.88.0.4:80`. The `docker-proxy` listeners are why `curl http://127.0.0.1:8080/` also works on `dockerhost`.

```quiz
question: "client connects to 192.168.50.10:8080, published to shop. Which source address does shop see?"
choices:
  - text: "192.168.50.100, the real client, because only the destination is rewritten (DNAT)"
    correct: true
    why: "The DNAT rule in PREROUTING changes the destination to 10.88.0.4:80 and leaves the source alone."
  - text: "192.168.50.10, dockerhost's address"
    why: "That would need source NAT too, which published ports don't apply to outside clients."
  - text: "10.88.0.1, the bridge gateway"
    why: "The bridge only forwards; it doesn't rewrite the source."
```

```quiz
question: "Why does Docker also run docker-proxy on port 8080?"
choices:
  - text: "To catch connections dockerhost makes to 127.0.0.1:8080, which never pass PREROUTING where the DNAT rule lives"
    correct: true
    why: "Locally generated packets to loopback skip that hook, so a userland process handles them."
  - text: "To serve the page when shop is down"
    why: "docker-proxy only forwards; it has no page of its own."
  - text: "Because iptables can't handle TCP"
    why: "DNAT handles TCP fine for outside clients; the proxy covers a gap for local ones."
```

<details class="deeper"><summary>Going deeper: Docker's whole forward path, and docker-proxy versus hairpin NAT</summary>

Every packet Docker forwards between a bridge and the outside walks the `filter` table's forward chain (`FORWARD`). On Docker 27 with the `iptables` backend, that chain starts with these jumps, in this order:

| Order | Rule | Purpose |
|---|---|---|
| 1 | `-j DOCKER-USER` | Your rules. Docker creates the chain empty and never touches it |
| 2 | `-j DOCKER-ISOLATION-STAGE-1` | Drops packets between two different Docker bridges (Part 2) |
| 3 | `-o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT` | Replies to connections a container started |
| 4 | `-o docker0 -j DOCKER` | New connections into the bridge: allowed only for published ports |
| 5 | `-i docker0 ! -o docker0 -j ACCEPT` | Containers may start connections out |
| 6 | `-i docker0 -o docker0 -j ACCEPT` | Containers on the same bridge may talk |

Rules 3 to 6 repeat for every bridge network. A `DOCKER-USER` rule must match on the **original** destination if it filters published ports, because DNAT has already rewritten the destination by the time `FORWARD` runs: `-m conntrack --ctorigdstport 8080` matches what the client asked for.

> **Docker 28 and later:** this table is Docker 27's layout. Docker Engine 28.0.0 "extensively modified" the rules behind port publishing and network isolation, and 28.0.1 moved most of them out of `FORWARD` itself (moby pull request 49518), so other software can append its own rules there.
>
> In the current [iptables page](https://docs.docker.com/engine/network/firewall-iptables/), `FORWARD` jumps unconditionally to `DOCKER-USER`, then `DOCKER-FORWARD` ("the first stage of processing for Docker's networks") and `DOCKER-INGRESS` (Swarm); below `DOCKER-FORWARD`, `DOCKER-CT` holds the per-bridge connection tracking rules, and `DOCKER`, `DOCKER-BRIDGE` and `DOCKER-INTERNAL` decide whether a new connection may enter.
>
> Packets sent from outside straight to a container's address are dropped earlier, in the `raw` table's `PREROUTING` chain, so a `DOCKER-USER` rule can't let them through (Part 3's callout).
>
> Docker Engine 29.0.0 adds an experimental native `nftables` backend (`--firewall-backend=nftables`, or `"firewall-backend": "nftables"` in `daemon.json`); it writes its own tables, `ip docker-bridges` and `ip6 docker-bridges`, instead of these `iptables` chains ([nftables page](https://docs.docker.com/engine/network/firewall-nftables/)).
>
> The ideas in this Part (DNAT, an accept rule per published port, conntrack, a place for your own rules) stay the same; the chain names and their order don't.

**docker-proxy versus hairpin NAT.** `dockerd --userland-proxy=false` removes `docker-proxy`. Docker then handles the loopback and same-host cases in the kernel: it adds the DNAT rule to the `nat` table's `OUTPUT` chain too, sets `route_localnet=1` on the bridge so `127.0.0.1` may be routed, and adds a masquerade rule for the hairpin case where a container reaches its own published port. The trade: `docker-proxy` costs a process and a copy of every byte, and the container sees the proxy's address as the source; hairpin NAT is faster but relies on more kernel settings.

</details>

## Part 5 — macvlan and ipvlan: containers straight on the LAN

**Why it exists.** Some applications must sit on the physical network with their own address: a legacy app whose license is tied to an IP, a monitoring probe, a Dynamic Host Configuration Protocol (DHCP) server. NAT and a host-only bridge get in the way. `macvlan` and `ipvlan` skip the bridge and the NAT and give the container a sub-interface of a real host interface (its **parent**).

**How it works.** A `macvlan` child has its own MAC address. The parent hands each incoming frame to the child whose MAC matches its destination MAC, so to the LAN switch each container looks like one more machine on the port (switches with port security limits will notice).

An `ipvlan` child in Layer 2 (L2) mode shares the parent's MAC; the kernel picks the child by destination IP address instead. That suits ports that allow one MAC and clouds that drop unknown MACs, but every container shares one MAC in the neighbors' Address Resolution Protocol (ARP) tables.

Docker builds both with no `veth` and no bridge, and if the parent you name looks like `eth1.60` and doesn't exist, Docker creates that Institute of Electrical and Electronics Engineers (IEEE) 802.1Q VLAN sub-interface for you.

One rule surprises everyone: in `macvlan` bridge mode the **host itself can't reach its own children**. Frames the host sends out the parent go to the wire, not back up into a sibling, and the kernel never loops them.

```mermaid
flowchart TB
  subgraph DH["dockerhost"]
    E1["eth1 aa:c1:ab:80:bc:3f"]
    E160["eth1.60 (made by Docker)"]
    MV["mv eth0 192.168.50.20<br/>own MAC 02:42:c0:a8:32:14"]
    IV["iv eth0 192.168.60.20<br/>shares eth1's MAC"]
    E1 --- MV
    E1 --- E160 --- IV
  end
  E1 ---|link| CL["client eth1 / eth1.60"]
```

**Predict.** After Task 5, `client` pings `192.168.50.10` (`dockerhost`), `192.168.50.20` (`mv`) and `192.168.60.20` (`iv`). Which of the three entries in `client`'s neighbor table will carry the same MAC address? And will `dockerhost` itself be able to ping `mv`?

**Task 5.** Create a `macvlan` network `lan50` on parent `eth1` (subnet `192.168.50.0/24`, gateway `192.168.50.100`) with container `mv` at `192.168.50.20`, and an `ipvlan` L2 network `vlan60` on parent `eth1.60` (subnet `192.168.60.0/24`, gateway `192.168.60.100`) with container `iv` at `192.168.60.20`.

```bash on:dockerhost
docker network create -d macvlan --subnet 192.168.50.0/24 --gateway 192.168.50.100 \
  -o parent=eth1 lan50
docker run -d --name mv --hostname mv --network lan50 --ip 192.168.50.20 pyite/tiny
docker network create -d ipvlan --subnet 192.168.60.0/24 --gateway 192.168.60.100 \
  -o parent=eth1.60 -o ipvlan_mode=l2 vlan60
docker run -d --name iv --hostname iv --network vlan60 --ip 192.168.60.20 pyite/tiny
```

`-d macvlan` and `-d ipvlan` choose the network driver (`-d`, without it Docker uses `bridge`). `--gateway` sets the default route Docker gives the containers: here `client`, because no Docker bridge sits in between to be the gateway. `-o parent=eth1` names the host interface the children hang off, and `-o ipvlan_mode=l2` picks ipvlan's layer-2 mode.

Look at what Docker built, and try the host-to-child ping. `ip -d link show eth1.60` prints the interface with its details (`-d`), and `sed -n 3p` prints only line 3 (`-n` suppresses every other line, `3p` prints line 3), the VLAN line. `/sys/class/net/eth1/ifindex` holds `eth1`'s interface index. The loop runs `ip -d link show eth0` in each container's namespace and keeps lines 1 to 3 (`sed -n 1,3p`): the link line, the MAC line and the driver line:

```bash on:dockerhost
ip -d link show eth1.60 | sed -n 3p
cat /sys/class/net/eth1/ifindex
for c in mv iv; do nsenter -t $(docker inspect -f '{{.State.Pid}}' $c) -n ip -d link show eth0 | sed -n 1,3p; done
ping -c 1 -W 1 192.168.50.20
```

```text
    vlan protocol 802.1Q id 60 <REORDER_HDR> addrgenmode eui64 ...
17966
15: eth0@if17966: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:c0:a8:32:14 brd ff:ff:ff:ff:ff:ff link-netnsid 0 ...
    macvlan mode bridge bcqueuelen 1000 usedbcqueuelen 1000 ...
17: eth0@if16: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UNKNOWN mode DEFAULT group default
    link/ether aa:c1:ab:80:bc:3f brd ff:ff:ff:ff:ff:ff link-netnsid 0 ...
    ipvlan  mode l2 bridge ...
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

Now run these on `client` (`ip neigh show dev eth1` prints `client`'s ARP table for one interface), or click **Ping the macvlan container from client (Part 5)** in **Tests**:

```bash on:client
ping -c 2 -W 1 192.168.50.10
ping -c 2 -W 1 192.168.50.20
ping -c 2 -W 1 192.168.60.20
ip neigh show dev eth1
ip neigh show dev eth1.60
```

```text
192.168.50.10 lladdr aa:c1:ab:80:bc:3f REACHABLE
192.168.50.20 lladdr 02:42:c0:a8:32:14 REACHABLE
192.168.60.20 lladdr aa:c1:ab:80:bc:3f REACHABLE
```

```show
title: "Who answers ARP: macvlan and ipvlan on the wire"
text: Simulated, with the MACs from the output above. Live animates the real ARP and ICMP on client's link; ping from client while the card is active.
live:
  link: client:eth1
  filter: arp or icmp
  label: ARP/ICMP
tables:
  "client: neighbors":
    columns: [address, MAC]
    rows:
      - [192.168.50.10, "aa:c1:ab:80:bc:3f"]
simulate:
  - caption: client pings mv at 192.168.50.20 and first broadcasts an ARP request. On dockerhost, eth1 passes the broadcast to its macvlan child mv; no bridge, veth or NAT is involved.
    send:
      - {from: client, to: dockerhost, label: "ARP who-has .50.20", color: "#1c7ed6"}
  - caption: mv answers from its own MAC, 02:42:c0:a8:32:14. To client it is one more machine on the LAN.
    tables: {"client: neighbors": {set: [[192.168.50.20, "02:42:c0:a8:32:14"]]}}
    send:
      - {from: dockerhost, to: client, label: "ARP reply mv MAC", color: "#2b8a3e"}
  - caption: client pings iv at 192.168.60.20 through eth1.60, so the ARP request carries an 802.1Q tag with VLAN 60. Docker's eth1.60 strips the tag and hands the request to its ipvlan child iv.
    send:
      - {from: client, to: dockerhost, label: "ARP who-has .60.20 VLAN 60", color: "#1c7ed6"}
  - caption: iv has no MAC of its own. It answers with eth1's MAC, so two addresses in client's table share one MAC.
    tables: {"client: neighbors": {set: [[192.168.60.20, "aa:c1:ab:80:bc:3f"]]}}
    send:
      - {from: dockerhost, to: client, label: "ARP reply eth1 MAC", color: "#2b8a3e"}
  - caption: dockerhost itself pings mv. The request leaves the parent eth1 toward the wire and is never looped back up into the macvlan child, so dockerhost gets no reply.
    ports: {dockerhost:eth1: {text: "no host↔mv", tone: warn}}
```

```figure
type: stack
title: The echo replies client receives from mv and from iv
layers:
  - {name: Ethernet src MAC, bytes: 6, highlight: true}
  - {name: 802.1Q tag, bytes: 4}
  - {name: IPv4 src, bytes: 4}
  - {name: ICMP, bytes: 8}
hops:
  - {at: "mv → client (macvlan)", values: {Ethernet src MAC: "02:42:c0:a8:32:14", IPv4 src: "192.168.50.20", ICMP: "Echo reply"}, drop: [802.1Q tag]}
  - {at: "iv → client (ipvlan)", values: {Ethernet src MAC: "aa:c1:ab:80:bc:3f", 802.1Q tag: "VID 60", IPv4 src: "192.168.60.20", ICMP: "Echo reply"}}
```

### What happened

`mv`'s `eth0@if17966` names its parent by index: 17966 is `dockerhost`'s `eth1` (the numbers and the MAC address of `eth1` change with every start of the lab). Its MAC `02:42:c0:a8:32:14` is `192.168.50.20` in hexadecimal, a new station on the LAN (Docker 27's rule from Part 1; Docker 28 and later give macvlan children random MACs too).

`iv`'s `eth0` carries `aa:c1:ab:80:bc:3f`, the same MAC as `dockerhost`'s `eth1`, and its parent is interface 16, the `eth1.60` that Docker created. So `client`'s neighbor table maps two different IP addresses, `192.168.50.10` and `192.168.60.20`, to one MAC.

Both containers inherit `eth1`'s Maximum Transmission Unit (MTU) of 9500. And `dockerhost` could not ping `mv` even though `client` could: the parent never delivers its own transmitted frames to a `macvlan` child.

```quiz
question: "In client's neighbor table, which two entries share a MAC address?"
choices:
  - text: "dockerhost (192.168.50.10) and iv (192.168.60.20), because ipvlan uses the parent's MAC"
    correct: true
    why: "ipvlan children share the parent interface's MAC; macvlan gives each child its own."
  - text: "dockerhost and mv"
    why: "macvlan gives mv its own MAC, 02:42:c0:a8:32:14."
  - text: "None; every container has its own MAC"
    why: "That's true for macvlan only; ipvlan shares the parent's MAC."
```

```quiz
question: "Why can't dockerhost ping its own macvlan child mv?"
choices:
  - text: "Frames the host sends out the parent go to the wire, and the kernel never loops them back up into a child"
    correct: true
    why: "macvlan bridge mode connects children to each other and to the wire, not to the parent."
  - text: "mv's MAC is filtered by the switch"
    why: "client reaches mv fine through the same LAN."
  - text: "mv is in a different subnet"
    why: "mv is in 192.168.50.0/24, the same as dockerhost's eth1."
```

<details class="deeper"><summary>Going deeper: macvlan and ipvlan modes, and what the LAN must allow</summary>

Both drivers have several modes. Docker uses `macvlan` **bridge** mode and `ipvlan` **L2** mode unless you set `macvlan_mode` or `ipvlan_mode`.

| Driver and mode | Children talk to each other | What the LAN sees |
|---|---|---|
| `macvlan` bridge | Directly, inside the parent | One MAC address per child |
| `macvlan` private | Never | One MAC per child |
| `macvlan` vepa | Only through the external switch, which must send frames back out the port they came in on (802.1Qbg "reflective relay") | One MAC per child |
| `macvlan` passthru | One child only, which owns the parent | The child's MAC |
| `ipvlan` L2 | Directly; ARP and broadcasts are handled per child | The parent's MAC for every child |
| `ipvlan` L3 | Routed by the parent; no broadcast or ARP between children | The parent's MAC; the upstream router needs a route to the child subnet |

**What the physical network must allow.** A `macvlan` parent must accept frames for many MAC addresses, so the NIC adds them to its unicast filter or turns on promiscuous mode. Virtual switches often refuse that: VMware's standard vSwitch drops them unless "MAC address changes" and "forged transmits" (or "promiscuous mode") are allowed, and most public clouds drop frames from unknown MACs entirely. That is where `ipvlan` fits.

**Costs of sharing one MAC.** With `ipvlan`, every child uses the parent's MAC address, so a Dynamic Host Configuration Protocol (DHCP) server that tells clients apart by MAC address can't tell the children apart, and port security that counts MACs sees only one (the kernel's ipvlan documentation names a one-MAC-per-port policy as a reason to choose ipvlan).

**Reaching your own children.** The common fix for the host-to-child rule is a **shim**: a `macvlan` interface for the host itself on the same parent (`ip link add mv-shim link eth1 type macvlan mode bridge`), with an address and a route to the containers. Sibling `macvlan` interfaces in bridge mode can reach each other, so the host talks to its containers through the shim.

</details>

## Part 6 — Host networking, and the Docker network under every PYITE lab

**Why it exists.** Every layer so far (`veth`, bridge, NAT, `conntrack`) costs a little CPU time and adds a hop to debug. Some workloads (a routing daemon, a packet capture tool, a high-rate proxy) want the host's network exactly as it is. `--network host` skips the namespace entirely.

**How it works.** With `--network host`, Docker doesn't create a network namespace; the container's processes join the host's. They see `eth0`, `eth1` and every bridge, bind ports on the host's addresses, and compete for those ports with everything else on the host. Docker writes no NAT rule, and `-p` is meaningless. Other namespaces (process, mount, hostname) stay separate, though Docker sets the container's hostname to the host's.

```mermaid
flowchart LR
  subgraph B["bridge network (shop)"]
    S1["shop netns :80"] --- V["veth"] --- BR["bridge + DNAT"] --- H1["dockerhost eth1 :8080"]
  end
  subgraph H["host network (hostweb)"]
    S2["hostweb process :8081"] --- H2["dockerhost netns, eth1 :8081"]
  end
```

**Predict.** `dockerhost` already runs a web server on TCP port 80 (the lab's own listener). What happens if a host-network container tries to serve on port 80? On port 8081?

**Task 6.** Run container `hostweb` with host networking, serving its page with `httpd` on port 8081, and fetch it from `client`.

```bash on:dockerhost
docker run -d --name hostweb --network host pyite/tiny \
  sh -c 'hostname > /www/index.html; exec httpd -f -p 8081 -h /www'
docker run --rm --network host pyite/tiny httpd -f -p 80 -h /www
pid=$(docker inspect -f '{{.State.Pid}}' hostweb)
for n in net uts; do echo $n $(readlink /proc/$pid/ns/$n) $(readlink /proc/1/ns/$n); done
ss -lntp | grep -E ':(80|8081) '
```

Words after the image name replace its default command: `sh -c '…'` runs the quoted script, which writes the hostname into the page and then replaces the shell with `httpd` (`exec`). BusyBox `httpd -f -p 8081 -h /www` stays in the foreground (`-f`, so the container keeps running), listens on port 8081 (`-p`) and serves files from `/www` (`-h`, home directory).

The second `docker run` tries the same on port 80; `--rm` removes that container as soon as it exits. The loop compares the `net` and `uts` (hostname) namespaces of `hostweb` and of `dockerhost`'s PID 1, and `grep -E ':(80|8081) '` keeps the listeners on those two ports.

```text
httpd: bind: Address in use
net net:[4026532771] net:[4026532771]
uts uts:[4026533378] uts:[4026532765]
LISTEN 0      5            0.0.0.0:80         0.0.0.0:*    users:(("python3",pid=22,fd=3))
LISTEN 0      9                  *:8081             *:*    users:(("httpd",pid=2743,fd=3))
```

```bash on:client
curl -s -m 3 http://192.168.50.10:8081/
```

```text
dockerhost
```

```show
title: "Host networking: no veth, no NAT, one set of ports"
text: Simulated. Live animates the real TCP to port 8081 on client's link; run the curl above while the card is active.
live:
  link: client:eth1
  filter: tcp port 8081
  label: TCP 8081
  color: "#1971c2"
tables:
  "dockerhost: TCP listeners":
    columns: [port, process]
    rows:
      - ["80", python3 (lab listener)]
      - ["8080", docker-proxy (shop)]
simulate:
  - caption: hostweb starts httpd on port 8081. Its socket is opened in dockerhost's own network namespace, so it appears in dockerhost's listener table.
    tables: {"dockerhost: TCP listeners": {set: [["8081", httpd (hostweb)]]}}
  - caption: A second host-network container asks for port 80. The port is already taken in this shared namespace, so bind fails with Address in use.
  - caption: client sends a SYN with destination 192.168.50.10:8081. No DNAT rule matches; the kernel hands it straight to hostweb's socket.
    send:
      - {from: client, to: dockerhost, label: "SYN dst :8081", color: "#1971c2"}
  - caption: hostweb answers from 192.168.50.10:8081 and serves the hostname it shares with dockerhost.
    send:
      - {from: dockerhost, to: client, label: "page: dockerhost", color: "#2f9e44"}
```

### What happened

`hostweb`'s network namespace is the same inode as `dockerhost`'s own (`4026532771` in that run; namespace inode numbers change with every start of the lab, which is why Part 1's sample, from another run, shows `dockerhost` at `4026532691`), while its hostname namespace is its own, which is why its page says `dockerhost`: Docker copied the host's name in. The second container hit `Address in use` on port 80, because there's only one port 80 when you share a stack. `client` reached port 8081 with no DNAT rule, no `conntrack` translation and no `docker-proxy`.

Now look at the Docker that runs this lab. Containerlab starts every PYITE node as a Docker container attached to a user-defined bridge network called `clab`, the management network behind every node's `eth0`. These commands run on the PYITE VM itself, not in a lab node: open a shell there (`limactl shell pyite` on macOS and Linux) and run them read-only, changing nothing.

`docker network inspect clab` prints the network's description as a JavaScript Object Notation (JSON) list, and `jq -c '.[0] | {Name, Driver, IPAM: .IPAM.Config}'` takes its first element and keeps three fields, printed on one compact line (`-c`). The second command's template loops (`range`) over the container's networks and prints each network's name and the container's address on it:

```console
sudo docker network inspect clab | jq -c '.[0] | {Name, Driver, IPAM: .IPAM.Config}'
sudo docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}}{{end}}' nf-platform-docker-dockerhost
```

```text
{"Name":"clab","Driver":"bridge","IPAM":[{"Subnet":"172.20.20.0/24"},{"Subnet":"3fff:172:20:20::/64"}]}
clab 172.20.20.9
```

Because `clab` is a user-defined bridge, the outer Docker gave `dockerhost` itself an embedded DNS server, and its rules were in `dockerhost`'s `nat` table before your Docker started a single container:

```bash on:dockerhost
iptables -t nat -S DOCKER_OUTPUT
```

```text
…
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:45819
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:33996
```

> **Think about it:** two Docker daemons, nested, have written into the same `nat` table here: the outer one (for `dockerhost` as a container on `clab`) and yours (for the containers inside). What keeps them from undoing each other's rules, and what would happen if your `dockerd` also tried to use `172.20.20.0/24`?

```quiz
question: "A host-network container tries to serve on port 80, which dockerhost already uses. What happens?"
choices:
  - text: "bind fails with Address in use, because it shares dockerhost's single set of ports"
    correct: true
    why: "Host networking means no separate namespace, so no separate ports."
  - text: "Docker remaps it to another port"
    why: "Remapping needs a published port and DNAT; host networking has neither."
  - text: "Both listen, and the kernel load-balances"
    why: "Without SO_REUSEPORT in both, the second bind simply fails."
```

```quiz
question: "hostweb's page says its hostname is dockerhost. Why?"
choices:
  - text: "It shares dockerhost's network namespace, and Docker copied the host's name into its own hostname namespace"
    correct: true
    why: "Only the network namespace is shared; the hostname namespace is separate but filled with the host's name."
  - text: "It shares every namespace with dockerhost"
    why: "Its hostname namespace is its own; only networking is shared."
  - text: "httpd always prints the host's name"
    why: "httpd prints whatever hostname the container has."
```

## Part 7 — MTU: the bridge doesn't copy the uplink

**Why it exists.** Part 5 ended with a number nobody asked for: `mv` and `iv` inherited `eth1`'s Maximum Transmission Unit (MTU), 9500 bytes, because a `macvlan` or `ipvlan` child is a sub-interface of its parent. Bridge networks don't work that way. `docker0`, `appnet` and every container on them have stayed at 1500 next to that 9500 uplink all along.

A storage or backup network built for jumbo frames gains nothing from it if its containers still send 1500-byte packets.

The opposite case hurts more: on an uplink *smaller* than 1500 (a tunnel, a cloud network with a reduced MTU), the containers' full-size packets don't fit the path, and they get through only if the sender learns the smaller size from an ICMP "fragmentation needed" message (Path MTU Discovery, Request for Comments (RFC) 1191) that a firewall on the way may drop.

**How it works.** The MTU of a bridge network is a setting, not something Docker measures:

- **The default bridge** (`docker0`) uses the daemon's `mtu` setting: the `dockerd --mtu` option, or `"mtu"` in `/etc/docker/daemon.json`, documented as "Set the MTU for the default "bridge" network (default 1500)". Changing it means restarting `dockerd`.
- **A user-defined bridge network** takes the driver option `com.docker.network.driver.mtu`, given when the network is created: `docker network create -o com.docker.network.driver.mtu=9000 …`. Its default is `0`, meaning Docker sets no MTU, so each new `veth` keeps 1500, the size the kernel gives a new Ethernet-type interface.
- When the option is set, Docker 27's bridge driver sets that MTU on **both ends of every `veth`** it creates for the network, and on the **bridge** itself. The source says the bridge part is cosmetic: a Linux bridge works at the smallest MTU of its ports anyway, but without it a new bridge would show the wrong number until the first container is plugged in.

Docker never compares the value with the uplink. Pick it from the link: no larger than the uplink's MTU (here `eth1`'s 9500), or no larger than the smallest MTU on the path when the uplink is a tunnel.

A ping can test a size exactly. `ping -M do` sets the IPv4 "Don't Fragment" bit and forbids the sender to fragment (`-M` chooses the Path MTU Discovery mode, `do` means "prohibit fragmentation"), and `-s 8972` sends 8,972 bytes of ICMP data. Add the 8-byte ICMP header and the 20-byte IPv4 header, and the packet is exactly 9,000 bytes. BusyBox `ping` inside the containers has no `-M`, so the commands run the host's `ping` in the container's namespace with `nsenter`, as in Part 1.

```show
title: "MTU on dockerhost: what each interface was given"
text: Where each MTU on dockerhost comes from, before and after Task 7, as this Part's ip link commands print them.
simplifies: Only one interface per kind is shown; the other bridges and veths keep 1500 like docker0 and app's eth0.
scene:
  type: table
  from: "platform-docker, ip link show on dockerhost and in app's and big's namespaces (Part 7)"
tables:
  "dockerhost: MTU per interface":
    columns: [interface, MTU, set by]
    rows:
      - [eth1 (uplink), "9500", "the lab link"]
      - [docker0, "1500", "dockerd mtu (default 1500)"]
      - [app eth0 (appnet), "1500", "no driver.mtu: veth default"]
simulate:
  - caption: Before Task 7, the uplink carries 9500-byte packets, but docker0 and appnet's veths stay at 1500. Docker never read eth1's MTU.
  - caption: app pings client with a 9000-byte packet and Don't Fragment set. Its own eth0 is 1500, so its kernel refuses to send it at all; the packet never reaches the bridge.
    mark: {"dockerhost: MTU per interface": {"app eth0 (appnet)": bad}}
  - caption: You create jumbo with com.docker.network.driver.mtu=9000. Docker sets the new bridge to 9000 straight away.
    mark: {"dockerhost: MTU per interface": {"app eth0 (appnet)": null}}
    tables: {"dockerhost: MTU per interface": {set: [["br-… (jumbo)", "9000", "-o com.docker.network.driver.mtu"]]}}
  - caption: big starts on jumbo. Docker sets both ends of big's veth to 9000 before the container's program runs.
    tables: {"dockerhost: MTU per interface": {set: [["big eth0 (jumbo)", "9000", "veth set by Docker"]]}}
  - caption: big sends the same 9000-byte ping. It fits big's eth0, the bridge and eth1 (9000 is no more than 9500), and MASQUERADE sends it to client as in Part 3.
    mark: {"dockerhost: MTU per interface": {"big eth0 (jumbo)": ok, "eth1 (uplink)": ok}}
```

Look at the MTUs before you change anything. `ip link show eth1` prints the uplink with its `mtu` field; `ip link show type bridge` prints every interface of type bridge; the third line prints `app`'s `eth0` from inside its namespace, and the fourth sends the 9,000-byte test ping from `app` to `client`, one packet (`-c 1`) with a one-second wait (`-W 1`):

```bash on:dockerhost
ip link show eth1
ip link show type bridge
nsenter -t $(docker inspect -f '{{.State.Pid}}' app) -n ip link show eth0
nsenter -t $(docker inspect -f '{{.State.Pid}}' app) -n ping -c 1 -W 1 -M do -s 8972 192.168.50.100
```

```text
14758: eth1@if14759: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default
    link/ether aa:c1:ab:79:37:34 brd ff:ff:ff:ff:ff:ff link-netnsid 1
    altname clab-o-677318ab68f5657a
2: docker0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:06:94:5f:0e brd ff:ff:ff:ff:ff:ff
5: br-cbf4547d41b2: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:72:80:d2:05 brd ff:ff:ff:ff:ff:ff
10: br-ccc22a32b162: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:02:5c:51:06 brd ff:ff:ff:ff:ff:ff
8: eth0@if9: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:0a:58:00:03 brd ff:ff:ff:ff:ff:ff link-netnsid 0
ping: local error: message too long, mtu=1500
PING 192.168.50.100 (192.168.50.100) 8972(9000) bytes of data.

--- 192.168.50.100 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

This run's bridge names differ from the earlier samples: `br-cbf4547d41b2` is `appnet` and `br-ccc22a32b162` is `direct`.

**Predict.** You create a bridge network `jumbo` with `com.docker.network.driver.mtu=9000` and start `big` on it. What MTU will `big`'s `eth0`, the host end of its `veth` and `jumbo`'s bridge show? Will `docker0` and `app` change? And will the 9,000-byte ping that `app` couldn't send get from `big` to `client` and back?

**Task 7.** Create a bridge network `jumbo` with subnet `10.77.0.0/24` and MTU 9000, run container `big` (hostname `big`) on it, and send a 9,000-byte ping with fragmentation forbidden from `big` to `client`.

```bash on:dockerhost
docker network create --subnet 10.77.0.0/24 -o com.docker.network.driver.mtu=9000 jumbo
docker run -d --name big --hostname big --network jumbo pyite/tiny
```

Now read the MTUs again, inside `big` and on the host. `ip link show type veth` prints every `veth` host end on `dockerhost`, and `docker network inspect -f '{{json .Options}}' jumbo` prints the network's driver options as JSON:

```bash on:dockerhost
ip link show type bridge
ip link show type veth
nsenter -t $(docker inspect -f '{{.State.Pid}}' big) -n ip link show eth0
nsenter -t $(docker inspect -f '{{.State.Pid}}' big) -n ping -c 1 -W 1 -M do -s 8972 192.168.50.100
docker network inspect -f '{{json .Options}}' jumbo
```

```text
2: docker0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
…
10: br-ccc22a32b162: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:02:5c:51:06 brd ff:ff:ff:ff:ff:ff
18: br-7fa0d19451de: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9000 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:26:76:cf:0f brd ff:ff:ff:ff:ff:ff
4: veth231d19c@if3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master docker0 state UP mode DEFAULT group default
…
14: vetha93f437@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master br-cbf4547d41b2 state UP mode DEFAULT group default
    link/ether 16:43:06:03:28:9f brd ff:ff:ff:ff:ff:ff link-netnsid 6
20: veth834130b@if19: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9000 qdisc noqueue master br-7fa0d19451de state UP mode DEFAULT group default
    link/ether 1a:b2:63:a4:8c:10 brd ff:ff:ff:ff:ff:ff link-netnsid 9
14756: eth0@if14757: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
…
14758: eth1@if14759: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default
…
19: eth0@if20: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9000 qdisc noqueue state UP mode DEFAULT group default
    link/ether 02:42:0a:4d:00:02 brd ff:ff:ff:ff:ff:ff link-netnsid 0
PING 192.168.50.100 (192.168.50.100) 8972(9000) bytes of data.
8980 bytes from 192.168.50.100: icmp_seq=1 ttl=63 time=0.155 ms

--- 192.168.50.100 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
…
{"com.docker.network.driver.mtu":"9000"}
```

### What happened

Before the task, `eth1` showed `mtu 9500` while `docker0`, `appnet`'s bridge and `app`'s `eth0` showed `mtu 1500`: Docker had never looked at the uplink. `app`'s 9,000-byte ping with Don't Fragment set never left `app`: its own kernel knew `eth0` takes 1,500 bytes and refused to send a bigger packet it wasn't allowed to fragment.

After the task, `jumbo`'s bridge `br-7fa0d19451de`, the host end of `big`'s `veth` (`veth834130b`, interface 20, whose peer is `if19`) and its other end, `big`'s `eth0` (interface 19, peer `if20`), all show `mtu 9000`, because Docker set each of them from the one driver option, while every other bridge and `veth` kept the size it had.

The same 9,000-byte ping from `big` crossed the bridge and `eth1`, since 9,000 is no more than 9,500, and came back: "8980 bytes" is the reply's ICMP message (8,972 bytes of data plus its 8-byte header), and `ttl=63` shows the reply was routed once, by `dockerhost`.

The lesson for any host: a bridge network's MTU is whatever you configured, by default 1500, never "whatever the uplink is"; set it per network with `com.docker.network.driver.mtu` (or the daemon's `mtu` for `docker0`), no larger than the path.

```quiz
question: "dockerhost's eth1 has MTU 9500. You create a bridge network with no MTU option and run a container on it. What MTU does the container's eth0 get?"
choices:
  - text: "1500, because Docker sets no MTU unless the network has com.docker.network.driver.mtu, and a new veth starts at 1500"
    correct: true
    why: "The option's default is 0 (unset); Docker never reads the uplink's MTU, which is why docker0 and appnet stayed at 1500."
  - text: "9500, because the container's traffic leaves through eth1"
    why: "That is how macvlan and ipvlan children behave (Part 5), since they are sub-interfaces of eth1; a bridge network's veth is a separate interface."
  - text: "The smallest MTU on the path, found by Path MTU Discovery"
    why: "Path MTU Discovery adjusts what a sender uses per destination; it never changes an interface's configured MTU."
```

```quiz
question: "A host's uplink is a tunnel with MTU 1400, and its containers keep the default 1500. What goes wrong first?"
choices:
  - text: "Full-size packets from the containers don't fit the tunnel; they get through only if the ICMP 'fragmentation needed' messages reach the sender"
    correct: true
    why: "The container sends 1,500-byte packets the 1,400-byte link can't carry; with Don't Fragment set, the sender needs the ICMP message to learn the smaller size, and a filtered ICMP leaves large transfers stuck."
  - text: "Nothing, because Docker lowers the bridge MTU to match the uplink"
    why: "Docker never compares the bridge with the uplink; you set com.docker.network.driver.mtu (or the daemon's mtu) yourself."
  - text: "The containers can't send any packets at all"
    why: "Small packets (DNS queries, pings, TCP handshakes) fit; only packets bigger than 1,400 bytes are affected, which is why the problem looks like 'connects, then hangs'."
```

## Implementation notes

- **Docker inside a lab node.** `dockerhost` uses the image `pyite/docker`, the PYITE host image plus Docker Engine 27.5.1's static binaries and the `iptables` command. Containerlab runs lab nodes privileged, which `dockerd` needs to create namespaces, bridges and Netfilter rules.
  - `/var/lib/docker` is a 256-megabyte in-memory file system (`tmpfs`), because the overlay storage driver can't stack on the node's own overlay root.
  - Before starting `dockerd`, the node's startup script moves its own processes into a child cgroup `init` and enables the cgroup v2 controllers below the root, as the official `docker:dind` image does; without that, `docker run --memory` fails with "cannot enter cgroupv2 … in threaded mode".
- **`iptables` versus `nftables`.** Docker 27 writes rules with the `iptables` command. On Alpine that is `iptables-nft`, so the rules live in `nftables` tables `ip nat` and `ip filter`, and `nft list ruleset` shows them with `xt target` translations and the warning "managed by iptables-nft, do not touch". Docker Engine 29.0.0 adds an experimental native `nftables` backend (`--firewall-backend=nftables`), which writes its own `ip docker-bridges` and `ip6 docker-bridges` tables (Docker's nftables page).
- **Docker 28 and later block direct routing.** On Docker 27, `client` can open connections straight to `probe` at `10.99.0.2` once it has a route (Part 3). Docker 28.0.0 blocks direct routed access to ports that aren't published; a network opts back in with the gateway modes `routed` or `nat-unprotected`, and the daemon's `allow-direct-routing` (28.2.0) or a network's `trusted_host_interfaces` admits routed packets to published ports (Part 3's callout).
- **Docker 28 restructured the forward chains.** 28.0.0 rewrote the port publishing and isolation rules, and 28.0.1 moved most of them out of `FORWARD` into `DOCKER-FORWARD` and the chains below it (Part 4's callout).
- **MAC addresses.** Docker 27 derives a bridge or macvlan container's MAC from its IPv4 address (`02:42:` plus the address). Docker 28.0.0 switched both drivers to random MACs (Part 1's callout).
- **MTU.** Docker 27 sets a bridge network's MTU only from `com.docker.network.driver.mtu` (user-defined networks) or the daemon's `mtu` (`docker0`, default 1500), never from the uplink (Part 7).
- **`ip netns` can't see Docker containers.** Docker keeps network namespace files in `/var/run/docker/netns/`. Use `nsenter -t <pid> -n`, or `nsenter --net=/var/run/docker/netns/<id>` (the container's `SandboxKey`).
## Summary

- A container is a process in its own namespaces and control group on the host's one kernel. You saw the same program as PID 675 on the host and PID 1 inside the container.
- On a bridge network each container has a veth pair, one end inside it and the other plugged into a Linux bridge. Each end names the other's interface index, which ties a host-side veth to its container.
- A user-defined bridge gives its containers name resolution through a server at 127.0.0.11. The server listens on random ports inside the container's namespace, and two NAT rules hide that. The default bridge has none of this.
- For traffic leaving a bridge network, Docker writes one masquerade rule, and conntrack reverses the translation on the reply. With masquerade off, the rest of the network needs a route to the container subnet.
- A published port is a destination NAT rule plus an accept rule. The client's own address reaches the container unchanged, and docker-proxy covers connections the host makes to its own loopback address.
- macvlan and ipvlan put containers straight on the LAN. A macvlan child has its own MAC address, an ipvlan child shares its parent's, and a host can't reach its own macvlan children.
- Host networking has no namespace, no NAT and no ports of its own, so two programs can't both serve on port 80.
- A bridge network's MTU is what you configured, 1500 by default, and never copied from the uplink.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network driver | The part of Docker that gives a network its kind: bridge, macvlan, ipvlan, host or none | Concepts for this lab |
| docker0 | The default bridge, one per host, for containers started without a network option | Part 1 — The default bridge: docker0 and a veth per container |
| User-defined bridge | A bridge network you create, with its own subnet, name resolution and isolation | Part 2 — User-defined bridges and the embedded DNS server |
| Embedded DNS server | Docker's resolver at 127.0.0.11, which answers container names and forwards the rest | Part 2 — User-defined bridges and the embedded DNS server |
| Isolation chains | Filter rules that drop packets going from one Docker bridge to another | Part 2 — User-defined bridges and the embedded DNS server |
| Masquerade | Source NAT to the address of the interface a packet leaves by | Part 3 — Getting out: masquerade, and what happens without it |
| Conntrack entry | The kernel's record of one flow and its translation, in both directions | Concepts for this lab |
| Published port | A host port whose connections are sent on to a container's port | Part 4 — Published ports: DNAT and docker-proxy |
| docker-proxy | A helper process that catches connections the DNAT rule can't see | Part 4 — Published ports: DNAT and docker-proxy |
| macvlan | A child of a host interface with its own MAC address | Part 5 — macvlan and ipvlan: containers straight on the LAN |
| ipvlan | A child of a host interface that shares the parent's MAC address | Part 5 — macvlan and ipvlan: containers straight on the LAN |
| Host networking | A container that uses the host's own network namespace | Part 6 — Host networking, and the Docker network under every PYITE lab |

## Verify
Run all checks from the **Checks** panel, or in a terminal:

```console
labctl check platform-docker
```

## Further consideration

1. **`DOCKER-USER`:** write one rule that stops `client` reaching `shop` through the published port while `app` still can. Which chain must it go in, and which match tells you the original destination port after DNAT has already rewritten it (`conntrack --ctorigdstport`)?
2. **`docker-proxy` and source addresses:** published ports keep the client's source address because only DNAT is applied. When `docker-proxy` handles the connection instead (`--userland-proxy` on, connection from the host itself), what source address does the container see, and why does that matter for access logs?
3. **Overlay networks:** Docker Swarm's `overlay` driver joins bridges on different hosts with Virtual Extensible LAN (VXLAN) tunnels. Which of the pieces in this lab stay the same, and what has to be added so that `web` on host A resolves and reaches `app` on host B?
4. **Toward Kubernetes:** Kubernetes gives every pod its own IP address and requires pods to reach each other without NAT. Which Docker networking mode in this lab is closest to that model, and which of Docker's defaults would break it?
## Reference
- [Stack Overflow Developer Survey 2025, Technology](https://survey.stackoverflow.co/2025/technology): 71.1% of all respondents did extensive development work with Docker in the past year, the top share in that question; the 17-point jump from 2024, the largest of any technology, partly from consolidated categories (Introduction).
- [Docker networking overview](https://docs.docker.com/engine/network/): drivers, user-defined networks and the embedded DNS server (Parts 1, 2, 6).
- [Docker: Macvlan network driver](https://docs.docker.com/engine/network/drivers/macvlan/) and [IPvlan network driver](https://docs.docker.com/engine/network/drivers/ipvlan/): default modes (`bridge`, `l2`), L3 mode drops broadcast and multicast and needs routes upstream, host can't reach its macvlan containers directly (Going deeper).
- [Linux kernel documentation: IPVLAN driver](https://docs.kernel.org/networking/ipvlan.html): children share the parent's MAC address; when to choose ipvlan over macvlan (Going deeper).
- [Docker: Networking overview, DNS services](https://docs.docker.com/engine/network/): embedded server at `127.0.0.11`, names and aliases on user-defined networks, forwarding to the host's servers, `--dns` forwarded from the container's namespace (Going deeper).
- [moby `daemon/libnetwork/internal/resolvconf`](https://github.com/moby/moby/tree/master/daemon/libnetwork/internal/resolvconf): a sole `127.0.0.53` nameserver means systemd-resolved, so `/run/systemd/resolve/resolv.conf` is read instead (Going deeper).
- [moby v27.5.1 `setup_ip_tables_linux.go`](https://github.com/moby/moby/blob/v27.5.1/libnetwork/drivers/bridge/setup_ip_tables_linux.go): per-bridge FORWARD rules; with the userland proxy disabled, the `--src-type LOCAL -o <bridge> -j MASQUERADE` hairpin rule ([moby issue 45610](https://github.com/moby/moby/issues/45610): `route_localnet=1` on Docker's bridges) (Going deeper).
- [Docker bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/): default versus user-defined bridges, `enable_ip_masquerade` and the other driver options (Parts 1–3).
- [Docker packet filtering and firewalls](https://docs.docker.com/engine/network/packet-filtering-firewalls/): the `DOCKER`, `DOCKER-USER` and isolation chains, and direct routing changes in Docker 28 (Parts 2–4).
- [Docker port publishing](https://docs.docker.com/engine/network/port-publishing/): `-p`, DNAT and `docker-proxy` (Part 4).
- [Docker macvlan](https://docs.docker.com/engine/network/drivers/macvlan/) and [ipvlan](https://docs.docker.com/engine/network/drivers/ipvlan/) drivers: parents, 802.1Q sub-interfaces and modes (Part 5).
- [Docker host network driver](https://docs.docker.com/engine/network/drivers/host/): sharing the host's network namespace (Part 6).
- [Linux kernel macvlan and ipvlan documentation](https://docs.kernel.org/networking/ipvlan.html): how ipvlan selects a child by address and why it shares the parent's MAC (Part 5).
- [nsenter(1)](https://man7.org/linux/man-pages/man1/nsenter.1.html) and [conntrack(8)](https://manpages.debian.org/stable/conntrack/conntrack.8.en.html): entering container namespaces and reading NAT translations (Parts 1, 3, 4).
- [Containerlab management network](https://containerlab.dev/manual/network/#management-network): the `clab` Docker network behind every node's `eth0` (Part 6).
- [moby v27.5.1 `libnetwork/internal/resolvconf/resolvconf.go`](https://github.com/moby/moby/blob/v27.5.1/libnetwork/internal/resolvconf/resolvconf.go): for the default bridge, `TransformForLegacyNw` drops loopback nameservers and adds `defaultIPv4NSs`, `8.8.8.8` and `8.8.4.4`, when none are left (Part 2).
- [Docker Engine 28 release notes](https://docs.docker.com/engine/release-notes/28/): 28.0.0 random MAC addresses for bridge and macvlan (moby #48808), direct routed access to unpublished ports blocked (moby #48724), the reworked iptables rules and gateway mode `nat-unprotected`; 28.0.1 most rules moved out of `FORWARD` (moby #49518); 28.2.0 `allow-direct-routing` (Parts 1, 3, 4, Implementation notes).
- [Docker with iptables](https://docs.docker.com/engine/network/firewall-iptables/): the current `DOCKER-USER`, `DOCKER-FORWARD`, `DOCKER-CT`, `DOCKER-BRIDGE` and `DOCKER-INTERNAL` chains, and direct routed packets dropped in the `raw` table (Part 4 callout).
- [Docker with nftables](https://docs.docker.com/engine/network/firewall-nftables/): the experimental nftables backend introduced in Docker 29.0.0, `firewall-backend`, the `docker-bridges` tables (Part 4 callout, Implementation notes).
- [Docker port publishing, gateway modes](https://docs.docker.com/engine/network/port-publishing/): no direct access to container addresses by default, `nat`, `nat-unprotected`, `routed`, `allow-direct-routing` and `trusted_host_interfaces` (Part 3 callout).
- [Docker bridge network driver, options](https://docs.docker.com/engine/network/drivers/bridge/#options): `com.docker.network.driver.mtu`, default `0` (Part 7).
- [dockerd reference](https://docs.docker.com/reference/cli/dockerd/): `--mtu`, "Set the MTU for the default "bridge" network (default 1500)", and the `mtu` key in `daemon.json` (Part 7).
- [moby v27.5.1 `libnetwork/drivers/bridge/bridge_linux.go`](https://github.com/moby/moby/blob/v27.5.1/libnetwork/drivers/bridge/bridge_linux.go): with an MTU option, the driver sets it on the bridge ("purely cosmetic", the bridge runs at its ports' smallest MTU) and on both ends of each `veth` (Part 7).
- [Linux v6.8 `net/ethernet/eth.c`, `ether_setup`](https://github.com/torvalds/linux/blob/v6.8/net/ethernet/eth.c): a new Ethernet-type device such as a `veth` starts with MTU `ETH_DATA_LEN`, 1500 (Part 7).
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU Discovery, the Don't Fragment bit and the ICMP message that reports a smaller next-hop MTU (Part 7).
- [ping(8), iputils](https://man7.org/linux/man-pages/man8/ping.8.html): `-M do` (prohibit fragmentation), `-s` (data size), `-c`, `-W` (Parts 1, 7).
- [Wikipedia: Docker (software), History](https://en.wikipedia.org/wiki/Docker_(software)#History): started by Solomon Hykes inside dotCloud; shown at PyCon and released as open source in March 2013; the Linux Containers project, then libcontainer from 0.9; built on containerd and runc since 1.11 (April 2016) (Introduction).
- [Docker: Bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/): bridge networks apply to one Docker host; "Differences between user-defined bridges and the default bridge" (DNS, isolation, attach on the fly); the default bridge "a legacy detail" (Concepts, Part 2).
- [Kubernetes design proposal: Networking, "Pod to pod"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md) (kubernetes/design-proposals-archive): the Kubernetes model contrasted with Docker's private container addresses (Concepts).
- [Docker: Port publishing and mapping, "Direct routing"](https://docs.docker.com/engine/network/port-publishing/): published ports on routable host addresses, no routes normally set up for container addresses, direct routing with static routes or BGP (Part 4).
