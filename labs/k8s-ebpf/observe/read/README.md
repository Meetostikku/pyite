# Read a Cilium node with bpftool

## Introduction

**Where this starts.** `ebpf-primer` told eBPF's story: a packet filter from 1992 that grew into a general machine inside the kernel, whose programs run at hooks and keep their state in maps. A network plugin such as Cilium builds a Kubernetes node's data plane from those programs. This lab reads one such node, with the tool the kernel provides for it.

**The problem bpftool solves.** Loaded programs have no files of their own and no process need show them, so something had to ask the kernel directly. The commit that added bpftool to the kernel tree describes it as a simple tool for querying and updating eBPF objects on the system ([Linux commit 71bb428fe2c1](https://github.com/torvalds/linux/commit/71bb428fe2c19512ac671d5ee16ef3e73e1b49a8)). The consequence for you: bpftool answers with what the kernel holds right now, whoever loaded it, and nothing about what anyone intended.

**Where it came from.** Jakub Kicinski proposed bpftool in September 2017 ([netdev patch series](https://www.spinics.net/lists/netdev/msg456849.html)). The commit adding it to the kernel tree is dated 4 October 2017 ([Linux commit 71bb428fe2c1](https://github.com/torvalds/linux/commit/71bb428fe2c19512ac671d5ee16ef3e73e1b49a8)).

**Where it's used today.** bpftool is still developed in the Linux source tree, and its GitHub mirror calls itself the official home for building and packaging it ([bpftool README](https://github.com/libbpf/bpftool/blob/v7.8.1/README.md)). Cilium's reference guide calls it "an essential tool around debugging and introspection" of programs and maps ([Cilium: development tools](https://docs.cilium.io/en/stable/reference-guides/bpf/toolchain/)).

**Where this lab fits.** This is the first of four labs in the series *eBPF on a Cilium node*, in the module that `ebpf-primer` opens. Here you read what Cilium loaded: the programs, the links that hold them, the cgroup hooks and the maps that hold a Service. The next labs use the same node: `ebpf-observe-pwru` traces one packet through those programs, `ebpf-observe-bpftrace` counts events with prepared scripts, and `ebpf-observe-xdp` has you attach a program yourself. `ebpf-troubleshooting` closes the module.

## Before you start

- `ebpf-primer` explains programs, maps, hooks and pins, and why a network plugin builds its data plane from them.
- `cni-primer` and `platform-kubernetes-services` showed a pod's veth pair and a Service done with iptables rules; here the same jobs are done by eBPF programs.

This lab explains again everything it uses.

## Scenario

`n1` is a one-node Kubernetes cluster (k3s) whose pod network is Cilium 1.20.6, installed when the lab started, with kube-proxy switched off: Cilium does the Services itself. In namespace `web`, a Service `web` sends port 80 to two web pods on port 8080, and a pod `client` stands by to use it. Nothing on this node shows up in `iptables` for the Service. Your job is to find where the work happens instead: the eBPF programs on a pod's interface and on the control group (cgroup, a kernel grouping of processes), and the maps that hold the Service.

| Node | Role | Address |
|---|---|---|
| `n1` | k3s server with Cilium (kube-proxy replacement, tcx) | `192.168.10.10/24` eth1 |
| `lab` | bare node, traffic source and tools | `192.168.10.20/24` eth1 |
| `reg` | lab registry holding Cilium's images | `192.168.10.5/24` eth1 |
| `sw1` | the lab's Local Area Network (LAN), one Linux bridge | — |

Pods get addresses from n1's pod range in `10.42.0.0/16`; Services from `10.43.0.0/16`.

## Concepts for this lab

**bpftool.** The kernel's own tool for eBPF objects, developed in the Linux source tree; this image carries v7.8.1 from its standalone mirror, libbpf/bpftool. It asks the kernel through the `bpf()` system call what is loaded and where, so it sees every program on the node whoever loaded it. Every command takes `-j` for JavaScript Object Notation (JSON) output and `-p` to pretty-print it.

| Command | What it lists |
|---|---|
| `bpftool prog show` | every loaded program: id, type, name, tag, load time, the ids of the maps it uses |
| `bpftool net show [dev <name>]` | programs attached to network devices: eXpress Data Path (XDP), then tcx, netkit and tc |
| `bpftool cgroup tree [<path>]` | programs attached to cgroups, such as the socket hooks |
| `bpftool map show`, `bpftool map dump …` | maps, and one map's entries |

**Ids and names.** A program's **id** is a number the kernel gives it at load time; it changes every time the program is loaded again, so you look it up rather than remember it.

Its **name** comes from the object file. The kernel stores at most 16 bytes of it with the final zero, so a long name is cut to 15 characters. For a program that carries its own type information, as Cilium's do, bpftool looks up the full name there and prints that ([bpftool source](https://github.com/libbpf/bpftool/blob/v7.8.1/src/common.c)). A map's name stays cut: `cilium_lb4_services_v2` shows as `cilium_lb4_serv`.

**tcx.** Linux 6.6 added a newer way to attach tc programs, tcx, which keeps a list of programs per direction on each interface without the `clsact` queuing discipline. Cilium 1.20 uses it where the kernel has it (Helm value `bpf.enableTCX`); `bpftool net` prints such attachments as `tcx/ingress` and `tcx/egress`.

**Why tcx.** The tcx patch, written by Daniel Borkmann and merged for Linux 6.6, names Cilium's own trouble as one motivation: in a user's staging cluster another application attached a tc program at the same priority and handle as Cilium's and wiped Cilium's programs from the pod interfaces ([Linux commit e420bed02507](https://github.com/torvalds/linux/commit/e420bed025071a623d2720a92bc2245c84757ecb)).

tcx attaches through Berkeley Packet Filter (BPF) links, which tools unaware of links can't replace, so a pod's programs can't be removed by accident from under the agent. What it costs you is a new place to look: bpftool labels these attachments tcx, not clsact, and each has a link of its own to read.

**A pod's veth, from both ends.** A pod's `eth0` is one end of a veth pair; the other end is on the node, named `lxc…` by Cilium. Inside the pod, `/sys/class/net/eth0/iflink` holds the interface index of the peer, so you can find the node's end without guessing. **Ingress** on the node's end is what the pod *sends*; egress is what the pod receives.

## Part 1 — What Cilium loaded

**Why.** Before reading one program, see the whole node: how many programs there are, of which types, and which maps they use.

```bash on:n1
bpftool prog show | head -20
bpftool -j prog show | jq -r '.[].type' | sort | uniq -c
```

`head -20` keeps the first programs; the second line asks for JSON, prints each program's `type`, and counts each type with `sort | uniq -c`.

For example, from one run:

```text
2: tracing  name hid_tail_call  tag 7cc47bbf07148bfe  gpl
	loaded_at 2026-12-24T17:20:33+0000  uid 0
	xlated 56B  jited 133B  memlock 4096B  map_ids 2
	btf_id 5
17: tracepoint  name lima_ticker  tag ad685e263de04f22
	loaded_at 2026-12-24T17:20:47+0000  uid 0
	xlated 104B  jited 78B  memlock 4096B  map_ids 5
24: cgroup_device  tag ab4bc4523b7fe6b4
	loaded_at 2026-12-24T17:20:53+0000  uid 0
	xlated 552B  jited 358B  memlock 4096B
27: cgroup_device  tag ab4bc4523b7fe6b4
	loaded_at 2026-12-24T17:20:53+0000  uid 0
	xlated 552B  jited 358B  memlock 4096B
28: cgroup_device  name sd_devices  tag fbee7646fdd03110  gpl
	loaded_at 2026-12-24T17:21:00+0000  uid 0
	xlated 184B  jited 103B  memlock 4096B
29: cgroup_device  name sd_devices  tag 5b66259bfca5c6d7  gpl
	loaded_at 2026-12-24T17:21:00+0000  uid 0
	xlated 472B  jited 296B  memlock 4096B
30: cgroup_device  name sd_devices  tag 5b66259bfca5c6d7  gpl
```

```text
     95 cgroup_device
     38 cgroup_skb
      3 cgroup_sock
      8 cgroup_sock_addr
     93 sched_cls
      1 tracepoint
      3 tracing
```

```show
title: The program types on a Cilium node, and where each runs
text: Step through the types you count in bpftool's list, and the hook each type belongs to.
simplifies: Two of the types, on three hooks; the names are from Cilium 1.20.6's sources, and your counts come from the run above.
scene:
  type: table
  from: "Cilium v1.20.6 sources (bpf_lxc.c, bpf_host.c, bpf_sock.c) and Linux 6.8 bpf.h program types"
tables:
  program types:
    columns: [type in bpftool, hook, Cilium's programs]
    rows:
      - [sched_cls, "tc / tcx on a device", "cil_from_container …"]
      - [cgroup_sock_addr, "cgroup socket calls", "cil_sock4_connect …"]
      - [sched_cls, "tc / tcx on eth1", "cil_from_netdev …"]
simulate:
  - caption: sched_cls is the tc program type, a scheduler classifier. Cilium puts cil_from_container on the ingress side of every pod's lxc interface.
    mark: {program types: {"cil_from_container …": ok}}
  - caption: cgroup_sock_addr programs run on socket calls such as connect(), not on packets. They do Cilium's Service translation.
    mark: {program types: {"cil_sock4_connect …": ok}}
  - caption: The node's own cluster interface, eth1 here, gets tc programs too, for traffic entering and leaving the node.
    mark: {program types: {"cil_from_netdev …": ok}}
```

### What happened

Each program has its own entry: `sched_cls` programs are tc programs (scheduler classifiers, the tc hook's program type), and `cgroup_sock_addr` programs run on socket calls such as `connect()`.

The first entries in the list are not Cilium's at all. Every node of the lab is a container on one virtual machine and shares its kernel, so bpftool on n1 lists every program in that kernel: in the run above, `hid_tail_call`, `lima_ticker` and `sd_devices` were loaded at 17:20 the day before, when the virtual machine booted, hours before the lab.

The 95 `cgroup_device` programs control device access for containers; Part 3 shows one on each pod container's cgroup. Each `map_ids` line lists the maps that program uses. Cilium splits its data plane into many small programs joined by tail calls, so expect more programs than interfaces: 93 `sched_cls` programs in this run.

```quiz
question: "You reload the same Cilium agent and run bpftool prog show again. The names are the same, but every id changed. Why?"
choices:
  - text: "The kernel gives each program a new id each time it is loaded; ids are not stored in the object"
    correct: true
    why: "An id is the kernel's handle for one loaded instance, so a reloaded program is a new instance with a new id; look it up each time."
  - text: "bpftool numbers the programs in the order it prints them"
    why: "bpftool prints the kernel's own ids; it doesn't number anything itself."
  - text: "The verifier renames programs it has checked before"
    why: "The verifier checks every load the same way and doesn't change ids or names."
```

## Part 2 — The program on a pod's veth

**Why.** Everything `client` sends passes the node's end of its veth first. Cilium's program there decides policy and where the packet goes next.

```show
title: client's packets meet Cilium at the host end of its veth
text: Step through what runs where for one packet client sends.
simplifies: One packet from one pod; tail calls inside Cilium's program are left out.
stage:
  nodes:
    cl: {at: [40, 140], kind: host, label: "client eth0"}
    lxc: {at: [300, 140], kind: host, label: "lxc… on n1"}
    web: {at: [560, 140], kind: host, label: "a web pod"}
  links: [cl-lxc, lxc-web]
simulate:
  - caption: client sends a packet out of eth0. Inside the pod, eth0's iflink says which interface index on n1 is its peer.
    send: [{from: cl, to: lxc, label: "packet from client"}]
    ports: {cl:lxc: {text: "iflink → lxc…", tone: info}}
  - caption: On n1 the packet arrives on the lxc… interface. Its tcx ingress hook runs cil_from_container, Cilium's program for traffic a pod sends.
    ports: {lxc:cl: {text: "tcx/ingress: cil_from_container", tone: ok}}
  - caption: The program checks policy and redirects the packet straight into the web pod's eth0. It never passes n1's routing; ebpf-observe-pwru traces this step.
    send: [{from: lxc, to: web, label: "to a web pod"}]
```

**Predict.** Which direction on `lxc…` will hold `cil_from_container`, ingress or egress?

**Task 1.** Find client's veth on n1, read the programs attached to it, and write the id of the program that handles what client sends to `/root/ebpf/veth-prog-id`.

```bash on:n1
kubectl -n web get pod client -o wide
i=$(kubectl -n web exec client -- cat /sys/class/net/eth0/iflink); echo "peer ifindex $i"
ip -o link | awk -F': ' -v i="$i" '$1==i {split($2, a, "@"); print a[1]}'
bpftool net show dev lxc12345678
```

| Piece | Does |
|---|---|
| `kubectl -n web exec client -- cat /sys/class/net/eth0/iflink` | runs `cat` inside client: the interface index of eth0's peer, on n1 |
| `ip -o link` | one line per interface on n1, starting with its index and `: ` |
| `awk -F': ' -v i="$i" '$1==i …'` | splits each line at `: `, keeps the line whose index is `$i`, and prints the name before `@` (veth names print as `lxc…@if2`) |
| `bpftool net show dev lxc12345678` | replace `lxc12345678` with the name you found: the programs on that interface |

For example, from one run, where client's peer index was 10 and the awk line printed `lxc01e0f82c54a1`:

```text
xdp:

tc:
lxc01e0f82c54a1(10) tcx/ingress cil_from_container prog_id 44323 link_id 2335 

flow_dissector:

netfilter:
```

Then write the id from the `tcx/ingress` line: `echo <id> > /root/ebpf/veth-prog-id`. Read the program itself with `bpftool prog show id <id>`; in the same run:

```text
44323: sched_cls  name cil_from_container  tag 7e8052a537465089  gpl
	loaded_at 2026-12-25T07:49:38+0000  uid 0
	xlated 1360B  jited 948B  memlock 4096B  map_ids 16983,16984,16982,16986,16820
	btf_id 35362
```

### What happened

The interface has one program: `cil_from_container` at `tcx/ingress`, which handles what client sends (from Cilium's `bpf_lxc.c`). Nothing is attached at `tcx/egress` in this run, so no program on this end handles what client receives. Each pod has its own `cil_from_container` on its own lxc interface, so what a pod sends is decided per pod at its own door, before any packet reaches the node's routing.

### What holds it there: a link

The `tcx/ingress` line ends with `link_id`: Cilium attached the program through a **BPF link** (BPF: Berkeley Packet Filter), a kernel object of its own that ties one program to one hook. A link is held like a program, by file descriptors and pins, and when its last holder goes the kernel releases it and takes the program off the hook. `bpftool link show` lists every link on the node; `-f` adds the file names of pinned ones.

```bash on:n1
bpftool link show
ls -R /sys/fs/bpf/cilium/devices /sys/fs/bpf/cilium/endpoints
```

For example, from a later run, where client's lxc interface was `lxcda04e9ca9396` and `bpftool net show` printed `tcx/ingress cil_from_container prog_id 233070 link_id 18247`, the links on eth1 and on client's lxc interface (the others left out):

```text
1: tracing  prog 2  
	prog_type tracing  attach_type modify_return  
	target_obj_id 1  target_btf_id 97353  
…
18186: tcx  prog 232093  
	ifindex cilium_vxlan(4)  attach_type tcx_ingress  
…
18245: tcx  prog 233151  
	ifindex eth1(34869)  attach_type tcx_ingress  
18246: tcx  prog 233157  
	ifindex eth1(34869)  attach_type tcx_egress  
18247: tcx  prog 233070  
	ifindex lxcda04e9ca9396(14)  attach_type tcx_ingress  
…
```

and part of Cilium's pins:

```text
/sys/fs/bpf/cilium/devices/eth1/links:
cil_from_netdev
cil_to_netdev
…
/sys/fs/bpf/cilium/endpoints/1171/links:
cil_from_container
…
```

`bpftool link show` lists the links of the whole kernel, every lab node's, since the nodes share it: in that run it printed 51 tcx links, and those of other nodes' interfaces show `ifindex (unknown)` or, like `cilium_vxlan`, a name from another namespace.

Find yours by the program id from `bpftool net show`: link 18247 holds program 233070, `cil_from_container`, on client's lxc interface at `tcx_ingress`. Cilium pins each link it makes, one file per program, under `/sys/fs/bpf/cilium/devices/<interface>/links` for the node's devices and `/sys/fs/bpf/cilium/endpoints/<endpoint id>/links` for each pod.

The pin holds the link, and the link holds the program on the hook, so while the pins remain, the programs stay on their hooks even when the Cilium agent, and with it every file descriptor it held, restarts.

## Part 3 — The cgroup root and socket load balancing

**Why.** Services don't need a program on every packet: Cilium translates a Service address when a socket connects. Those programs are on a cgroup, so `bpftool net` doesn't list them.

```bash on:n1
bpftool cgroup tree /sys/fs/cgroup
```

`/sys/fs/cgroup` inside n1 is the root of n1's own cgroup namespace, which on the virtual machine is n1's container scope: Cilium attaches there, so its socket programs act on n1's processes and pods and on no other lab.

For example, from one run (most of the pod cgroups left out):

```text
CgroupPath
ID       AttachType      AttachFlags       Name           
/sys/fs/cgroup
44256    cgroup_inet_sock_release multi             cil_sock_release                
44257    cgroup_inet4_post_bind multi             cil_sock4_post_bind                
44260    cgroup_inet6_post_bind multi             cil_sock6_post_bind                
44259    cgroup_inet4_connect multi             cil_sock4_connect                
44253    cgroup_inet6_connect multi             cil_sock6_connect                
44261    cgroup_inet4_getpeername multi             cil_sock4_getpeername                
44254    cgroup_inet6_getpeername multi             cil_sock6_getpeername                
44262    cgroup_udp4_sendmsg multi             cil_sock4_sendmsg                
44255    cgroup_udp6_sendmsg multi             cil_sock6_sendmsg                
44258    cgroup_udp4_recvmsg multi             cil_sock4_recvmsg                
44252    cgroup_udp6_recvmsg multi             cil_sock6_recvmsg                
43993    cgroup_device   multi                                            
/sys/fs/cgroup/kubepods/burstable/pod72872dd7-8e4d-4069-89d2-a49857b4c9d7/1387bf79021b5edb6a04198fa26b2b622ebe661291da1cebf9d39964240e9619
    44001    cgroup_device   multi                                            
/sys/fs/cgroup/kubepods/burstable/pod72872dd7-8e4d-4069-89d2-a49857b4c9d7/6be3c7c6dcec3f3e9a97f42d236c8ae874bc9c24940eb9a0cb4a0e35323fd333
    44021    cgroup_device   multi                                            
…
```

```show
title: client connects to Service web
text: Step through the socket call that the connect4 program answers, before any packet exists.
simplifies: TCP only; the backend choice and the map lookups are one step.
scene:
  type: ladder
  from: "Cilium v1.20.6 bpf/bpf_sock.c (cil_sock4_connect at cgroup/connect4)"
  parties: [{app: "wget in client"}, {k: "kernel socket"}, {prog: cil_sock4_connect}, {pod: "a web pod"}]
simulate:
  - caption: wget in client calls connect() to Service web's ClusterIP, port 80.
    send: [{from: app, to: k, label: "connect(ClusterIP:80)"}]
  - caption: The socket belongs to a process in n1's cgroup tree, so the kernel runs the program at the cgroup connect4 hook before it builds any packet.
    send: [{from: k, to: prog, label: "connect4 hook"}]
  - caption: The program finds the Service in Cilium's maps, picks a backend and rewrites the socket's destination to that pod, port 8080.
    send: [{from: prog, to: k, label: "destination: pod:8080"}]
    mark: {prog: {text: "rewritten", tone: ok}}
  - caption: The kernel's first packet, the TCP SYN, already carries the pod's address. Nothing on the wire ever carries the ClusterIP.
    send: [{from: k, to: pod, label: "SYN to pod:8080"}]
```

**Task 2.** Write the id of the program at the `connect4` hook to `/root/ebpf/connect4-prog-id`.

### What happened

The tree lists Cilium's socket programs at the root, by attach type: `cgroup_inet4_connect` and `cgroup_inet6_connect` for `connect()`, `cgroup_udp4_sendmsg` and `cgroup_udp4_recvmsg` (and their IPv6 pair) for unconnected User Datagram Protocol (UDP), `cgroup_inet4_getpeername` so a socket asked for its peer reports the Service address it asked for, plus `post_bind` and `sock_release` programs. `cil_sock4_connect`, id 44259 in this run, is the one that looks up a Service and rewrites a connection's destination. Below the root, each pod container's cgroup has only a `cgroup_device` program.

```quiz
question: "bpftool net show lists nothing that handles Services, yet client reaches Service web with no iptables rules on n1. Where is the translation?"
choices:
  - text: "In cgroup programs such as cil_sock4_connect, which bpftool cgroup tree lists"
    correct: true
    why: "Socket load balancing runs on the connect() call, at a cgroup hook; bpftool net only lists programs attached to network devices."
  - text: "In CoreDNS, which answers with a pod address"
    why: "DNS answers with the Service's ClusterIP; the change to a pod address happens in the kernel at connect()."
  - text: "In the reg node, which forwards Service traffic"
    why: "reg only serves container images; it never sees Service traffic."
```

## Part 4 — A Service in the maps

**Why.** The program at `connect4` decides nothing by itself: it reads the Service from maps that the Cilium agent fills from the Kubernetes application programming interface (API).

```show
title: Service web, from the API to the maps
text: Step through where Service web's backends come from and where the connect4 program finds them.
simplifies: IPv4 only; the reverse translation map and Maglev are left out.
scene:
  type: ladder
  from: "Cilium v1.20.6 bpf/lib/lb.h, bpf/bpf_sock.c; values from run 20261224-234704-build-k8s-w4"
  parties: [{api: Kubernetes API}, {agent: cilium-agent}, {svc: "lb4_services_v2"}, {be: "lb4_backends_v3"}, {prog: cil_sock4_connect}]
simulate:
  - caption: The agent watches Services and EndpointSlices. Service web has a ClusterIP on port 80 and two ready endpoints on port 8080.
    send: [{from: api, to: agent, label: "Service web, 2 endpoints"}]
  - caption: It writes each backend into the backends map under a backend id, and the Service into the services map, pointing at those ids.
    send: [{from: agent, to: be, label: "backend id → pod:8080"}, {from: agent, to: svc, label: "ClusterIP:80 → backend ids"}]
  - caption: When client connects to the ClusterIP, cil_sock4_connect looks up the Service, picks a backend, and reads its address from the backends map.
    send: [{from: prog, to: svc, label: "lookup ClusterIP:80"}, {from: prog, to: be, label: "lookup backend id"}]
    mark: {prog: {text: "destination → a pod", tone: ok}}
```

```bash on:n1
kubectl -n web get svc web
kubectl -n web get endpointslices -l kubernetes.io/service-name=web -o wide
bpftool map show | grep -E 'cilium_lb4_(serv|back)'
bpftool map dump pinned /sys/fs/bpf/tc/globals/cilium_lb4_services_v2 | head -40
bpftool map dump pinned /sys/fs/bpf/tc/globals/cilium_lb4_backends_v3
cilium-dbg bpf lb list
```

| Piece | Does |
|---|---|
| `bpftool map show` | every map with its id, type, name (cut to 15 characters), key and value size and `max_entries` |
| `bpftool map dump pinned <path>` | every entry of the map pinned at that path in n1's BPF file system; these maps carry no BPF Type Format (BTF) description, so keys and values print as raw bytes in hexadecimal |
| `cilium-dbg bpf lb list` | the agent's own reading of the same maps; on each node `cilium-dbg` is a PYITE wrapper that runs the agent container's `cilium-dbg` through crictl |

For example, from one run, the Service and its EndpointSlice:

```text
NAME   TYPE        CLUSTER-IP    EXTERNAL-IP   PORT(S)   AGE
web    ClusterIP   10.43.51.21   <none>        80/TCP    9m18s
```

```text
NAME        ADDRESSTYPE   PORTS   ENDPOINTS                AGE
web-sd9sm   IPv4          8080    10.42.0.199,10.42.0.58   9m38s
```

The services map, with the entries for Service web (the others left out), and the backends map:

```text
key: 0a 2b 33 15 00 50 02 00  06 00 00 00  value: 04 00 00 00 00 00 00 06  00 00 00 00
…
key: 0a 2b 33 15 00 50 01 00  06 00 00 00  value: 03 00 00 00 00 00 00 06  00 00 00 00
…
key: 0a 2b 33 15 00 50 00 00  06 00 00 00  value: 00 00 00 00 02 00 00 06  00 00 00 00
…
key: 0a 2b 33 15 00 00 00 00  00 00 00 00  value: 00 00 00 00 00 00 00 00  00 00 00 00
Found 17 elements
```

```text
key: 01 00 00 00  value: c0 a8 0a 0a 19 2b 06 00  00 00 00 00
key: 03 00 00 00  value: 0a 2a 00 3a 1f 90 06 00  00 00 00 00
key: 02 00 00 00  value: c0 a8 0a 0a 10 94 06 00  00 00 00 00
key: 07 00 00 00  value: 0a 2a 00 e7 23 c1 06 00  00 00 00 00
key: 05 00 00 00  value: 0a 2a 00 e7 00 35 06 00  00 00 00 00
key: 06 00 00 00  value: 0a 2a 00 e7 00 35 11 00  00 00 00 00
key: 04 00 00 00  value: 0a 2a 00 c7 1f 90 06 00  00 00 00 00
Found 7 elements
```

The agent's own reading of the same maps:

```text
SERVICE ADDRESS             BACKEND ADDRESS (REVNAT_ID) (SLOT)
10.43.0.10:9153/TCP (1)     10.42.0.231:9153/TCP (3) (1)                                  
10.43.0.10:9153/TCP (0)     0.0.0.0:0 (3) (0) [ClusterIP, non-routable]                   
10.43.0.1:443/TCP (0)       0.0.0.0:0 (4) (0) [ClusterIP, non-routable]                   
10.43.107.120:0/ANY (0)     0.0.0.0:0 (0) (0) [ClusterIP, non-routable]                   
10.43.0.10:0/ANY (0)        0.0.0.0:0 (0) (0) [ClusterIP, non-routable]                   
10.43.107.120:443/TCP (0)   0.0.0.0:0 (5) (0) [ClusterIP, InternalLocal, non-routable]    
10.43.0.1:443/TCP (1)       192.168.10.10:6443/TCP (4) (1)                                
10.43.0.10:53/UDP (1)       10.42.0.231:53/UDP (2) (1)                                    
10.43.51.21:80/TCP (2)      10.42.0.199:8080/TCP (6) (2)                                  
10.43.0.1:0/ANY (0)         0.0.0.0:0 (0) (0) [ClusterIP, non-routable]                   
10.43.51.21:80/TCP (1)      10.42.0.58:8080/TCP (6) (1)                                   
10.43.0.10:53/TCP (1)       10.42.0.231:53/TCP (1) (1)                                    
10.43.51.21:0/ANY (0)       0.0.0.0:0 (0) (0) [ClusterIP, non-routable]                   
10.43.0.10:53/UDP (0)       0.0.0.0:0 (2) (0) [ClusterIP, non-routable]                   
10.43.107.120:443/TCP (1)   192.168.10.10:4244/TCP (5) (1)                                
10.43.51.21:80/TCP (0)      0.0.0.0:0 (6) (0) [ClusterIP, non-routable]                   
10.43.0.10:53/TCP (0)       0.0.0.0:0 (1) (0) [ClusterIP, non-routable]                   
```

**Task 3.** Write the pod addresses the maps hold as Service web's backends, one per line, to `/root/ebpf/web-backends`. Compare them with the EndpointSlice.

### What happened

The layouts come from Cilium's source: `struct lb4_key` and `struct lb4_service` in `bpf/lib/lb.h`, v1.20.6, which the agent's Go code mirrors in `pkg/loadbalancer/maps/types.go`. Byte order differs by field: the agent writes the address, the port and `rev_nat_index` in network byte order (high byte first), and the slot and the count in the host's (low byte first on this machine).

| Map | Field | Bytes | In Service web's slot 0 entry |
|---|---|---|---|
| services, key (`lb4_key`) | `address` | 4 | `0a 2b 33 15`: 10.43.51.21 |
| | `dport` | 2 | `00 50`: 80 |
| | `backend_slot` | 2 | `00 00`: 0, the Service itself; 1 and up name its backends |
| | `proto` | 1 | `06`: the Transmission Control Protocol (TCP) |
| | `scope`, `pad` | 1 + 2 | `00 00 00` |
| services, value (`lb4_service`) | `backend_id` (in slot 0, the algorithm and affinity timeout instead) | 4 | `00 00 00 00` |
| | `count` | 2 | `02 00`: 2 backends |
| | `rev_nat_index` | 2 | `00 06`: 6, the id `cilium-dbg` prints as `(6)` |
| | `flags`, `flags2` | 1 + 1 | `00 00` |
| | `qcount` | 2 | `00 00`: no backends in quarantine |
| backends, value (`lb4_backend`) | `address`, `port`, `proto`, `flags` | 4 + 2 + 1 + 1 | `0a 2a 00 3a 1f 90 06 00`: 10.42.0.58, 8080, TCP |
| | `cluster_id`, `zone`, `pad` | 2 + 1 + 1 | `00 00 00 00` |

The Service's entries key on its ClusterIP, port, slot and protocol. Read the first four bytes of the key as the address and the next two as the port, in network byte order: `0a 2b 33 15` is 10.43.51.21 and `00 50` is 80; then the slot (`01 00` is slot 1) and the protocol (`06`, the Transmission Control Protocol, TCP).

One entry, slot 0, holds the count of backends (`02 00` in its value: 2), and each further slot names a backend id in its value's first four bytes: slot 1 holds backend 3, slot 2 backend 4.

The backends map turns each id into a pod address and port: backend 3 is `0a 2a 00 3a 1f 90`, 10.42.0.58 port 8080, and backend 4 is 10.42.0.199 port 8080, the two addresses of the EndpointSlice. `cilium-dbg bpf lb list` prints the same entries decoded: `10.43.51.21:80/TCP (1)` to `10.42.0.58:8080/TCP`, slot 2 to `10.42.0.199:8080/TCP`, and slot 0 as `0.0.0.0:0`.

When a web pod is replaced, the agent rewrites these entries from the EndpointSlice, and the next `connect()` sees the change: no rule chain is rebuilt.

```quiz
question: "You scale Deployment web from 2 to 3 replicas. What changes in n1's kernel?"
choices:
  - text: "The agent adds a backend to the backends map and a slot to Service web's entry; no program is reloaded"
    correct: true
    why: "Programs read the maps on every connect(); the agent keeps the maps in step with the EndpointSlice."
  - text: "Cilium recompiles cil_sock4_connect with the new address"
    why: "Addresses live in maps, so programs don't change when Services do."
  - text: "kube-proxy adds an iptables chain for the new pod"
    why: "kube-proxy is switched off on n1; Cilium replaces it."
```

## Security lens

- Anyone with `CAP_BPF` or root on a node can rewrite Cilium's maps and send a Service's traffic elsewhere. Notice it: compare `cilium-dbg bpf lb list` with `kubectl get endpointslices` for a Service. Stop it: keep root and privileged pods off nodes, and limit who can create privileged pods.
- A program attached by something other than Cilium sits on the same hooks. Notice it: `bpftool net show` and `bpftool cgroup tree` list every attachment, whoever made it; look for names that aren't `cil_…`. Stop it: admission policy that refuses pods outside `kube-system` that are privileged or add the `CAP_BPF` or `CAP_SYS_ADMIN` capability, which loading a program needs; host networking alone doesn't grant it.
- Pinned maps outlive the agent. Notice it: `ls /sys/fs/bpf/tc/globals` after an uninstall. Stop it: follow Cilium's uninstall steps, which remove its pins.

## Summary

- You found the eBPF programs, attachments and maps that do on this node what iptables rules do on a kube-proxy node.
- bpftool asks the kernel what it holds now, so it lists every program, whoever loaded it. The lab's nodes share one kernel, so it lists other nodes' programs too.
- A program's id changes at every load. Look it up each time by its name and its place.
- Ingress on the node's end of a pod's veth is what the pod sends, and that is where Cilium's program for the pod sits.
- Cilium attaches its interface programs through links and pins each link, so the programs stay on their hooks while the agent restarts.
- Services are translated by programs on the cgroup when a socket connects. The command that lists network attachments doesn't show them.
- The Service itself lives in two maps: one leads from its address and port to backend ids, the other from each id to a pod's address and port.
- When the backends change, the agent rewrites map entries. No program is reloaded and no rule chain is rebuilt.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Program id | The number the kernel gives a program at load time; a new load gets a new one | Concepts for this lab |
| tcx | The newer way to attach tc programs: a list of programs per direction on each interface | Concepts for this lab |
| Peer index | The interface index of a veth's other end, read from inside the pod | Concepts for this lab |
| Classifier program | The program type of the tc hook | Part 1 — What Cilium loaded |
| BPF link | A kernel object that ties one program to one hook, held by file descriptors and pins | What holds it there: a link |
| Socket load balancing | Rewriting a Service's address to a backend's when a socket connects, before any packet exists | Part 3 — The cgroup root and socket load balancing |
| Services map | Leads from a Service's address, port and slot to a backend id; slot 0 holds the count of backends | Part 4 — A Service in the maps |
| Backends map | Leads from a backend id to a pod's address and port | Part 4 — A Service in the maps |

## Verify

```console
labctl check ebpf-observe-read
```

## Further consideration

1. Cilium keeps a pod's policy in the program on its veth. What does that change when you look for why one pod can't reach another, compared with reading iptables on a kube-proxy node?
2. The connect4 program rewrites the destination before any packet exists. What does a packet capture on the pod's veth show for a Service connection, and what does that mean when you troubleshoot from captures?

## Reference

- [bpftool v7.8.1](https://github.com/libbpf/bpftool/tree/v7.8.1): the standalone mirror of the kernel's tools/bpf/bpftool (Concepts); its [src/common.c](https://github.com/libbpf/bpftool/blob/v7.8.1/src/common.c): the full program name, read from type information when the kernel's copy may be cut (Concepts)
- [bpftool-link(8)](https://github.com/libbpf/bpftool/blob/v7.8.1/docs/bpftool-link.rst): `link show`, `-f` for pinned links' names (Part 2); [Linux v6.8 `kernel/bpf/syscall.c`](https://github.com/torvalds/linux/blob/v6.8/kernel/bpf/syscall.c) and [`kernel/bpf/tcx.c`](https://github.com/torvalds/linux/blob/v6.8/kernel/bpf/tcx.c): `bpf_link_free` calls `tcx_link_release`, which detaches the program (Part 2)
- [bpftool-prog(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-prog.rst), [bpftool-net(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-net.rst), [bpftool-cgroup(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-cgroup.rst), [bpftool-map(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-map.rst): what each lists, `-j` and `-p`, tcx and the order of `net show` (Concepts, Parts 1–4)
- [Linux v6.8 `include/uapi/linux/bpf.h`](https://github.com/torvalds/linux/blob/v6.8/include/uapi/linux/bpf.h): `BPF_OBJ_NAME_LEN` 16, program types `BPF_PROG_TYPE_SCHED_CLS` and `BPF_PROG_TYPE_CGROUP_SOCK_ADDR`, attach types `BPF_TCX_INGRESS`, `BPF_CGROUP_INET4_CONNECT` (Concepts, Parts 1, 3)
- [Linux sysfs ABI: `/sys/class/net/<iface>/iflink`](https://www.kernel.org/doc/Documentation/ABI/testing/sysfs-class-net): the index of the interface a device is linked to (Concepts)
- [Linux v6.6 `include/uapi/linux/bpf.h`](https://github.com/torvalds/linux/blob/v6.6/include/uapi/linux/bpf.h): `BPF_TCX_INGRESS` and `BPF_TCX_EGRESS`, new in 6.6 (Concepts)
- [Linux commit 71bb428fe2c1, "tools: bpf: add bpftool"](https://github.com/torvalds/linux/commit/71bb428fe2c19512ac671d5ee16ef3e73e1b49a8), Jakub Kicinski, 4 October 2017, and his [patch series cover letter](https://www.spinics.net/lists/netdev/msg456849.html), 26 September 2017: bpftool added to the kernel tree as a tool for querying and updating BPF objects (Introduction)
- [Linux commit e420bed02507, "bpf: Add fd-based tcx multi-prog infra with link support"](https://github.com/torvalds/linux/commit/e420bed025071a623d2720a92bc2245c84757ecb), Daniel Borkmann, July 2023, merged for Linux 6.6: the Cilium staging incident, links that other attachments can't replace; Daniel Borkmann, Linux 6.6 (Concepts)
- [bpftool README (v7.8.1)](https://github.com/libbpf/bpftool/blob/v7.8.1/README.md): the mirror as the official home for building and packaging bpftool, developed in the kernel tree (Introduction)
- [Cilium: development tools (BPF reference guide)](https://docs.cilium.io/en/stable/reference-guides/bpf/toolchain/): bpftool "an essential tool around debugging and introspection" of programs and maps (Introduction)
- [Cilium: eBPF datapath introduction](https://docs.cilium.io/en/stable/network/ebpf/intro/): tc programs on the host side of each veth (Part 2)
- [Cilium: kube-proxy replacement](https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/): socket load balancing on `connect`, `sendmsg`, `recvmsg` and `getpeername` (Part 3)
- [Cilium v1.20.6 source](https://github.com/cilium/cilium/tree/v1.20.6/bpf): `bpf_lxc.c` (`cil_from_container`), `bpf_sock.c` (`cil_sock4_connect`), `lib/lb.h` (`cilium_lb4_services_v2`, `cilium_lb4_backends_v3`, `struct lb4_key`, `struct lb4_service`, `struct lb4_backend`) (Parts 2–4); [`pkg/loadbalancer/maps/types.go`](https://github.com/cilium/cilium/blob/v1.20.6/pkg/loadbalancer/maps/types.go): `Service4Key`, `Service4Value` and their `ToNetwork()` byte order (Part 4); [Helm values](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/values.yaml): `bpf.enableTCX` (Concepts)
