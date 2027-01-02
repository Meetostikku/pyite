# Pods: one network namespace, many containers
## Introduction

**What a pod is, and the problem it solves.** A container crashes and restarts, and an application is often two or more containers that must work side by side, such as a web server and a helper that feeds it. If each container had its own network namespace, the replacement for a crashed container would arrive with a new namespace and a new address, and two partners would have to find each other over the network. Kubernetes solves both with the **pod**: the smallest thing it runs, one or more containers that share one network namespace, and so one address, that outlives any one of them.

**Where it came from.** The idea of the pod is older than Kubernetes: Google's Borg ran nested containers, and its outer one, the "alloc", became the pod ([Burns et al., 2016](https://research.google/pubs/borg-omega-and-kubernetes/)). `platform-reading-kubernetes`, "Job 1: an address for every pod", tells that story.

**Where this lab fits.** `platform-reading-kubernetes`, this module's first lesson, tells where Kubernetes came from and names the four jobs a cluster network does, and `platform-docker` took one host's container network apart. This is the first lab of the `platform-kubernetes` series, and it takes the first job apart: an address for every pod, on one node. The next lab, `platform-kubernetes-pod-network`, carries pod packets between nodes, and the rest of the series builds Services, policy, Border Gateway Protocol (BGP) routes into the fabric and ingress on the same cluster.

## Before you start

- **The map of this area** (Kubernetes networking: a map of the area): the four jobs of a cluster network. This lab takes the first one apart, an address for every pod.
- **Linux network namespaces, built by hand:** namespaces, veth pairs, bridges and default routes.
- **Docker networking** (recommended): the same kernel objects on one host, and reading them with ip and nsenter.

You don't need to know any Kubernetes commands; the lab explains each one.

## Scenario
Your team is moving its web shop onto Kubernetes, and the cluster lives in two racks of the data
center: the control plane `cp` and the worker `w1` in rack 1, the worker `w2` in rack 2. Before
anyone trusts it with real traffic, you want to know what a pod really is on the wire and in the
kernel. In this lab you start the smallest thing Kubernetes runs, a pod, and take it apart on w1.

| Node | Role | Address | Where |
|---|---|---|---|
| `spine1` | spine router, FRR, autonomous system (AS) 65001 | `10.255.0.1` (loopback) | links to both leaves |
| `leaf1` | rack 1 top-of-rack router, AS 65101 | `192.168.1.1/24` on `br0` (a bridge over eth2, eth3) | spine1 on eth1 (`10.0.1.0/31`) |
| `leaf2` | rack 2 top-of-rack router, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | spine1 on eth1 (`10.0.2.0/31`) |
| `cp` | Kubernetes control plane (k3s server) | `192.168.1.10/24` eth1 | leaf1 eth2 |
| `w1` | Kubernetes worker (k3s agent), rack 1 | `192.168.1.11/24` eth1 | leaf1 eth3 |
| `w2` | Kubernetes worker (k3s agent), rack 2 | `192.168.2.12/24` eth1 | leaf2 eth2 |
| `client` | a user's machine outside the cluster | `192.168.20.100/24` eth1 | leaf2 eth3 |

The pods get addresses in `10.42.0.0/16` (one `/24` per node) and Services in `10.43.0.0/16`.

In a default cluster a node gets the next free `/24` when it registers (the controller manager's
node Internet Protocol (IP) address management range allocator), so the order the nodes join decides who gets which.
This lab turns that allocator off and gives each node its `/24` by name as soon as it registers
(the loop at the end of `cp`'s startup script): `cp` `10.42.0.0/24`, `w1` `10.42.1.0/24`, `w2`
`10.42.2.0/24`, in every run, so the sample outputs match yours. Check with
`kubectl get nodes -o custom-columns=NAME:.metadata.name,PODCIDR:.spec.podCIDR` on `cp`.

The
leaves and the spine already route the three server subnets to each other with external Border
Gateway Protocol (eBGP) sessions, the leaf-spine design of `dc-leaf-spine-underlay`.

## Concepts for this lab

**Kubernetes in one paragraph.** You never start a container on a node yourself. You write down
what you want (a pod named `duo` with two containers) and hand it to the Application Programming
Interface (API) server on `cp`, which stores it. The scheduler picks a node for it, and the
**kubelet**, an agent on every node, notices a pod assigned to its node and makes it real.

Every
piece talks only to the API server, on Transmission Control Protocol (TCP) port 6443. This cluster
runs **k3s**, a small Kubernetes distribution that packs all of these into one binary; the
mechanisms are the same as in any other Kubernetes.

**A pod is a shared network namespace.** A pod is one or more containers that share one network
namespace: one set of interfaces, one IP address, one routing table, one port
space, one `127.0.0.1`. Think of a flat shared by roommates: each has a private room (their own
files and processes), but there is one front door and one street address. Two containers in a pod
reach each other on `127.0.0.1`, and two of them can't both listen on port 80. `hostnet-linux-namespaces`
built network namespaces by hand with `ip netns`; Kubernetes builds the same thing.

**Why share one namespace.** The idea came from Google's earlier system, Borg (Introduction). The
original Kubernetes networking design note gives the reasons for the shared loopback: static ports
known in advance, ports bound to localhost visible inside the pod but never outside it, and speed.

It names the cost too: the containers can't have private ports, and two of them can conflict over
one ([Kubernetes design proposal: Networking, "Container to container"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)).
It is also why, in Part 1, the sidecar reaches web's server on 127.0.0.1 without either container
knowing the other's address.

**The pause container holds the namespace.** Containers crash and restart; a pod's address must
not change when they do. So before any of your containers exist, the runtime builds the pod's
network namespace and starts a tiny **pause** container in it, whose only job is to keep the pod's
shared namespaces alive and sleep. Your containers then join its network namespace. If `web`
restarts, the namespace, its interface and its address stay, because they never belonged to `web`.
Kubernetes calls pause plus its namespaces the pod **sandbox**.

**The Container Runtime Interface (CRI).** The kubelet doesn't create containers itself. It asks a
container runtime over the CRI, a small remote procedure call API (it uses gRPC). Here the runtime is
containerd. The calls for one pod, in order:

| CRI call | What containerd does |
|---|---|
| `RunPodSandbox` | creates a network namespace, calls the Container Network Interface (CNI) plugin to wire it up, then starts pause in it |
| `CreateContainer`, `StartContainer` | starts each of your containers inside the sandbox's namespaces |
| `StopPodSandbox`, `RemovePodSandbox` | when the pod is deleted: the CNI plugin tears the network down |

`crictl` is a command-line client for the same API, so you can ask containerd what the kubelet asked for.

**A sandbox, whatever the runtime.** When the CRI was introduced, its designers called the pod's environment a PodSandbox and deliberately left it to each runtime to decide what that is: Linux namespaces for a runtime such as Docker, perhaps a whole virtual machine for a hypervisor-based runtime ([Hong, "Introducing Container Runtime Interface (CRI) in Kubernetes"](https://kubernetes.io/blog/2016/12/container-runtime-interface-cri-in-kubernetes/)). Setting up the pod's network, allocating its address included, is part of creating the sandbox, before any container starts.

**Why an interface between the kubelet and the runtime.** The CRI lets the kubelet use any runtime "without the need to recompile" ([Hong, 2016](https://kubernetes.io/blog/2016/12/container-runtime-interface-cri-in-kubernetes/)). Before it, each runtime was built into the kubelet's own source code (see the fold below).

<details class="deeper"><summary>Going deeper: how the CRI came about</summary>

Before the CRI, Docker and, from Kubernetes 1.3, rkt were built "directly and deeply" into the kubelet's source code through an internal, changing interface. Every new runtime needed a deep understanding of the kubelet and cost the community maintenance. Kubernetes 1.5 (December 2016) introduced the CRI as an alpha plugin interface, a protocol buffers and gRPC API, so the kubelet can use any runtime "without the need to recompile" ([Hong, 2016](https://kubernetes.io/blog/2016/12/container-runtime-interface-cri-in-kubernetes/)).

</details>

The price is one more hop to debug: when a pod is stuck, the error may come from the kubelet, from
containerd, or from the CNI plugin containerd called, which is why this lab reads all three.

**The CNI.** containerd doesn't know how your network is built
either. It runs a **CNI plugin**: an ordinary program, chosen by a JavaScript Object Notation (JSON)
file in a config folder, which it calls with `CNI_COMMAND=ADD`, the path of the new namespace and
the interface name (`eth0`). The plugin wires the namespace up and prints the address it gave. In
k3s the chain is `flannel` (which hands the real work to the `bridge` plugin), then `portmap` and
`bandwidth`. The bridge plugin:

1. creates a **veth pair** (two virtual interfaces joined like a cable), moves one end into the
   pod's namespace and names it `eth0`;
2. plugs the other end into the node's bridge `cni0`;
3. asks the **host-local** IP Address Management (IPAM) plugin for an address from this node's
   subnet; host-local records each lease as a file named after the address.

```mermaid
sequenceDiagram
    participant K as kubelet (w1)
    participant C as containerd
    participant N as CNI plugins
    K->>C: RunPodSandbox(duo)
    C->>C: new netns, mounted at /run/netns/cni-…
    C->>N: ADD netns, ifname eth0
    N->>N: veth pair, eth0 in netns, peer on cni0
    N->>N: host-local IPAM: next free in 10.42.x.0/24
    N-->>C: address, gateway
    C->>C: start /pause in the wired netns
    C-->>K: sandbox id
    K->>C: CreateContainer + StartContainer (web, sidecar)
```

The order inside `RunPodSandbox` is containerd's: it creates the namespace and pins it with a mount
under `/run/netns`, runs the CNI chain on it, and only then creates and starts the pause container,
handing it the namespace's path. So by the time `/pause` runs, its namespace already has `eth0` and an
address. A `hostNetwork` pod (below) skips both the new namespace and the CNI call.

**Why the plugin is a program you run, not a service you call.** CNI needs no daemon, and Kubernetes chose it partly for that simplicity (`platform-reading-kubernetes`, "Going deeper: why Kubernetes didn't use Docker's plugin model", gives the reasons). That is what you see on disk in Part 2: a folder of executables and a JSON file that chains them.
Having no daemon also means a plugin keeps whatever state it needs in files, such as the
host-local lease files you read in this lab.

**hostNetwork pods.** A pod can skip all of this and run in the node's own network namespace
(`hostNetwork: true`). It then has the node's interfaces and address, and its ports are the node's
ports. Network agents (kube-proxy, the MetalLB speaker you meet in `platform-kubernetes-bgp-fabric`)
run this way because they must change the node's own networking.

<details class="deeper"><summary>Going deeper: the CNI contract, call by call</summary>

A CNI plugin is a program, not a daemon. The runtime runs it once per operation, passes parameters in environment variables and the network config as JSON on standard input, and reads a JSON result from standard output.

| Variable | Example here | Meaning |
|---|---|---|
| `CNI_COMMAND` | `ADD` | `ADD`, `DEL`, `CHECK` or `VERSION`; spec 1.1 adds `GC` and `STATUS` |
| `CNI_CONTAINERID` | the sandbox ID | Identifies this attachment; host-local writes it into the lease file |
| `CNI_NETNS` | `/run/netns/cni-7561…` | The namespace to wire up |
| `CNI_IFNAME` | `eth0` | The interface name to create inside it |
| `CNI_PATH` | k3s's plugin folder | Where to find the plugin binaries |

**Chaining.** In a `.conflist`, the runtime calls each plugin in order for `ADD` and in reverse order for `DEL`. Each plugin after the first gets the previous plugin's result as `prevResult` inside its config, so `portmap` knows which address to forward to without asking anyone.

**The result.** A successful `ADD` prints `cniVersion`, `interfaces` (name, Media Access Control (MAC) address, sandbox path), `ips` (address with prefix length, gateway, which interface) and `routes`. containerd stores the address and reports it to the kubelet, which writes it into the pod's `status.podIP`.

**Rules that matter in production.** `DEL` must succeed even when the thing it deletes is already gone, so a retried delete never blocks a pod. A plugin that exits with an error on `ADD` leaves the pod at `ContainerCreating`, and the error text appears in `kubectl describe pod` as `FailedCreatePodSandBox`.

</details>

## Part 1 — Two containers, one network namespace

The shop's web container needs a helper beside it, a **sidecar** (in real life a log shipper or a
proxy). The sidecar must reach the web server without going through the network. Pod `duo` has
both: `web` runs a tiny Hypertext Transfer Protocol (HTTP) server on port 80 that answers with its host name, and `sidecar` only
sleeps.

**Predict.** The sidecar runs `wget http://127.0.0.1/`. Nothing listens on port 80 in the sidecar
container itself. Will it get an answer, and whose host name will it print?

**Task 1.** Create pod `duo` on w1 with the two containers.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: duo
spec:
  nodeName: w1
  containers:
    - name: web
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 80 -h /www"]
    - name: sidecar
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl wait --for=condition=Ready pod/duo --timeout=90s
kubectl exec duo -c sidecar -- wget -qO- http://127.0.0.1/
kubectl exec duo -c sidecar -- netstat -tln
```

`nodeName: w1` skips the scheduler and pins the pod, so every run of this lab looks the same.
`kubectl apply -f -` reads the object from standard input, here the lines up to `YAML`.
`kubectl wait --for=condition=Ready pod/duo --timeout=90s` returns as soon as the pod's `Ready`
condition is true, or fails after 90 seconds.

`kubectl exec duo -c sidecar -- …` runs the command
after `--` inside pod `duo`'s container `sidecar` (`-c` picks the container). BusyBox `wget -qO-`
fetches quietly (`-q`) and writes the page to standard output (`-O-`) instead of a file. `netstat -tln`
lists listening (`-l`) TCP (`-t`) sockets with numeric addresses (`-n`).

While it starts, watch the kubelet on w1 fetch the pod from the API server:

```show
title: w1's kubelet talks to the API server
text: Every node's kubelet keeps a watch open on cp's API server, TCP port 6443, encrypted with Transport Layer Security (TLS). Creating a pod sends a burst on it.
live:
  link: w1:eth1
  filter: tcp port 6443
  label: kubelet ↔ API
  color: "#1c7ed6"
```

```text
duo
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 :::80                   :::*                    LISTEN
```

```show
title: One sandbox, two containers, one loopback
text: Pod duo as kubectl and crictl show it after Task 1, next to the commands that prove the shared namespace.
simplifies: crictl ps is cut to five of its columns (IMAGE, CREATED and ATTEMPT are left out), and $P stands for $(crictl pods --name duo -q), the pod ID.
scene:
  - type: tree
    nodes:
      - {id: pod, label: "pod duo, 10.42.1.2"}
      - {id: pause, parent: pod, label: "sandbox /pause, PID 390", hidden: true}
      - {id: web, parent: pod, label: "web b24c7727c23a0", hidden: true}
      - {id: sidecar, parent: pod, label: "sidecar 10ce58b089bb5", hidden: true}
  - {type: terminal, host: "root@cp / root@w1", prompt: "#", from: "platform-kubernetes-pods, kubectl exec on cp, crictl on w1 (Part 1)"}
simulate:
  - caption: The sidecar fetches http://127.0.0.1/ and gets duo, the host name web wrote, though nothing in the sidecar listens on port 80.
    run:
      cmd: kubectl exec duo -c sidecar -- wget -qO- http://127.0.0.1/
      out: duo
      hl: {duo: ok}
  - caption: netstat in the sidecar lists web's listener. One network namespace means one set of sockets.
    run:
      cmd: kubectl exec duo -c sidecar -- netstat -tln
      out: |
        Proto Recv-Q Send-Q Local Address           Foreign Address         State
        tcp        0      0 :::80                   :::*                    LISTEN
      hl: {":::80": ok}
    mark: {web: {text: "listens :80", tone: ok}, sidecar: {text: "sees :80", tone: ok}}
    add: [web, sidecar]
  - caption: On w1, crictl lists one pod sandbox and two containers in it, both with the same POD ID.
    run:
      cmd: crictl ps --pod $(crictl pods --name duo -q)
      out: |
        CONTAINER           STATE     NAME      POD ID          POD
        10ce58b089bb5       Running   sidecar   f0432c6a7fd62   duo
        b24c7727c23a0       Running   web       f0432c6a7fd62   duo
      hl: {f0432c6a7fd62: info}
  - caption: The sandbox itself is process 390 running /pause, and the pod's address belongs to it, not to either container.
    run:
      cmd: "crictl inspectp $P | jq '.info.pid, .info.image, .info.runtimeSpec.process.args, .status.network'"
      out: |
        390
        "docker.io/rancher/mirrored-pause:3.10.2"
        [
          "/pause"
        ]
        {
          "additionalIps": [],
          "ip": "10.42.1.2"
        }
      hl: {"390": info, "10.42.1.2": ok}
    add: [pause]
    mark: {pause: {text: holds the netns, tone: info}}
```

### What happened

The sidecar got `duo`: the pod's host name, written by `web`. And `netstat` in the **sidecar**
lists the listener on port 80 that belongs to `web`'s `httpd`. The two containers see the same
sockets because they are in the same network namespace; `127.0.0.1` is one loopback shared by both.
Both containers also report the same host name (`duo`), because a pod shares its Unix Time-Sharing (UTS), or host name,
namespace too.

Now look at it from w1, through containerd's eyes:

`crictl pods --name duo` lists the pod sandboxes whose name matches `duo`; `-q` prints only their
IDs. `crictl ps --pod <ID>` lists the containers in that sandbox, and `crictl inspectp <ID>` prints
the sandbox's full state as JSON, from which `jq` picks four fields: the sandbox process ID
(`.info.pid`), its image, its command line and its network status.

```bash on:w1
crictl pods --name duo
crictl ps --pod $(crictl pods --name duo -q)
crictl inspectp $(crictl pods --name duo -q) | jq '.info.pid, .info.image, .info.runtimeSpec.process.args, .status.network'
```

```text
POD ID              CREATED             STATE     NAME   NAMESPACE   ATTEMPT   RUNTIME
f0432c6a7fd62       1 second ago        Ready     duo    default     0         (default)
CONTAINER           IMAGE               CREATED          STATE     NAME      ATTEMPT   POD ID          POD   NAMESPACE
10ce58b089bb5       b7c873bd97bdc       1 second ago     Running   sidecar   0         f0432c6a7fd62   duo   default
b24c7727c23a0       b7c873bd97bdc       1 second ago     Running   web       0         f0432c6a7fd62   duo   default
390
"docker.io/rancher/mirrored-pause:3.10.2"
[
  "/pause"
]
{
  "additionalIps": [],
  "ip": "10.42.1.2"
}
```

One **pod** (the sandbox) and two **containers**. The sandbox is process 390 running `/pause` from
the pause image, and the pod's address belongs to the sandbox, not to either container. Your IDs,
process numbers and address will differ.

```quiz
question: "web listens on port 80 in pod duo. Why does sidecar get an answer from 127.0.0.1:80?"
choices:
  - text: "kube-proxy forwards the pod's loopback port to the web container"
    why: "kube-proxy only handles Service addresses; it never touches a pod's 127.0.0.1."
  - text: "Both containers are in one network namespace, so they share the loopback interface and its sockets"
    correct: true
    why: "A pod's containers join the pause container's network namespace: one lo, one port space, one address."
  - text: "The kubelet copies web's listening socket into the sidecar"
    why: "Sockets aren't copied; the sidecar sees web's listener because the namespace is the same one."
```

## Part 2 — Who built it: the kubelet, containerd and the CNI plugin

Something created that namespace, an interface in it and an address. The sequence in Concepts says
who; now find the evidence of each step.

```show
title: Building pod duo, one call at a time
text: The calls that turned pod duo into a namespace, an interface and an address on w1, with the names and numbers this lab's Part 2 commands found.
simplifies: The image pulls, the portmap and bandwidth plugins in the chain, and the status conditions are left out. The call names are the Container Runtime Interface's (CRI); every value is from this lab's run.
scene:
  type: ladder
  parties: [{api: "API server (cp)"}, {kubelet: "kubelet (w1)"}, {ctrd: "containerd (w1)"}, {cni: "CNI plugins (w1)"}]
  from: "platform-kubernetes-pods, lsns, nsenter ip addr, ip link and the IPAM lease file on w1 (Part 2)"
simulate:
  - caption: You apply pod duo on cp. The API server stores it with nodeName w1, and w1's kubelet, which watches for pods bound to w1, hears about it.
    send:
      - {from: api, to: kubelet, label: "new pod for w1: duo (watch event)"}
    mark: {api: {text: "stored for w1", tone: info}}
  - caption: The kubelet asks containerd for the pod's sandbox (RunPodSandbox). containerd makes a new, empty network namespace and mounts it at /run/netns/cni-7561…. No process runs in it yet.
    send:
      - {from: kubelet, to: ctrd, label: "make a sandbox (RunPodSandbox)"}
    mark: {ctrd: {text: "empty netns cni-7561…", tone: info}}
  - caption: containerd runs the CNI chain with ADD, naming the namespace and the interface name eth0. The bridge plugin makes a veth pair, eth0 inside, veth9f8b440d on cni0.
    send:
      - {from: ctrd, to: cni, label: "wire it up (CNI ADD, ifname eth0)", pdu: {proto: CNI ADD, CNI_NETNS: "/run/netns/cni-7561…", CNI_IFNAME: eth0}}
    mark: {cni: {text: "veth on cni0", tone: info}}
  - caption: host-local picks the next free address in w1's subnet, 10.42.1.0/24, and writes a lease file named 10.42.1.2. The result goes back with the address and the gateway, cni0's 10.42.1.1.
    send:
      - {from: cni, to: ctrd, label: "result: 10.42.1.2/24, gw 10.42.1.1", pdu: {proto: CNI result, ips: 10.42.1.2/24, gateway: 10.42.1.1, interface: eth0}}
    mark: {cni: {text: "lease file 10.42.1.2", tone: ok}}
  - caption: Only now does containerd create and start the pause container, inside the namespace that already has eth0 and 10.42.1.2. /pause is PID 390.
    mark: {ctrd: {text: "/pause starts, PID 390", tone: info}}
  - caption: containerd answers the kubelet with the sandbox ID, f0432c6a7fd62…, the same ID host-local wrote into the lease file.
    send:
      - {from: ctrd, to: kubelet, label: "sandbox f0432c6a7fd62…"}
  - caption: The kubelet creates and starts web and sidecar inside the sandbox's namespaces. httpd is PID 416, sleep PID 439; lsns shows both in the pause's namespace.
    send:
      - {from: kubelet, to: ctrd, label: "start web (Create/StartContainer)"}
      - {from: kubelet, to: ctrd, label: "start sidecar (Create/StartContainer)", at: 0.6}
    mark: {ctrd: {text: "3 processes, 1 netns", tone: ok}}
  - caption: The kubelet reports the pod Running, with podIP 10.42.1.2, back to the API server.
    send:
      - {from: kubelet, to: api, label: "status: Running, podIP 10.42.1.2"}
    mark: {api: {text: "duo Running", tone: ok}}
```

**Predict.** If you list the network namespaces on w1, how many processes will share the pod's
namespace, and which?

`lsns -t net` lists the network namespaces (`-t net`) with how many processes are in each and the
lowest process ID. The loop then prints, for the sandbox and for each `httpd` and `sleep infinity`
process (`pgrep` finds processes by name, `-f` by their whole command line), the namespace its
`/proc/<pid>/ns/net` link points at and its command name from `/proc/<pid>/comm`.

```bash on:w1
lsns -t net
P=$(crictl inspectp $(crictl pods --name duo -q) | jq .info.pid)
for p in $P $(pgrep httpd) $(pgrep -f 'sleep infinity'); do echo "$p $(readlink /proc/$p/ns/net) $(cat /proc/$p/comm)"; done
```

```text
        NS TYPE NPROCS   PID USER     NETNSID NSFS                                                COMMAND
4026534192 net      15     1 root  unassigned                                                     /sbin/tini -- /usr/local/bin/nf-services
4026535266 net       3   390 65535          2 /run/netns/cni-75619b82-0871-5efe-f33e-f699974f9899 /pause
390 net:[4026535266] pause
416 net:[4026535266] httpd
439 net:[4026535266] sleep
```

Three processes (pause, httpd and sleep) share namespace `4026535266`, which containerd mounted at
`/run/netns/cni-…` before pause existed, so the CNI plugin could find it by path.

Everything else, k3s included, is in w1's own
namespace. (The loop also prints a few processes in w1's own namespace, trimmed above: w1's own `sleep infinity` that keeps the node container alive, the shell that runs `pgrep -f`, whose command line matches too, and after Tasks 2 and 3 the `sleep` of the `hostnet` and `hostdns` pods.)

Now the wiring the CNI plugin did. Step inside the namespace with `nsenter` (enter the namespaces of
a process, here only the network one, `-n`) and compare with w1's side:

```bash on:w1
P=$(crictl inspectp $(crictl pods --name duo -q) | jq .info.pid)
nsenter -t $P -n ip addr show eth0
nsenter -t $P -n ip route
ip link show master cni0
ip addr show cni0
```

```text
2: eth0@if4: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9450 qdisc noqueue state UP group default qlen 1000
    link/ether c2:23:80:f8:75:be brd ff:ff:ff:ff:ff:ff link-netnsid 0
    inet 10.42.1.2/24 brd 10.42.1.255 scope global eth0
default via 10.42.1.1 dev eth0
10.42.0.0/16 via 10.42.1.1 dev eth0
10.42.1.0/24 dev eth0 proto kernel scope link src 10.42.1.2
4: veth9f8b440d@if2: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9450 qdisc noqueue master cni0 state UP …
    link/ether 0a:18:09:c1:01:b6 brd ff:ff:ff:ff:ff:ff link-netns cni-75619b82-0871-5efe-f33e-f699974f9899
```

Read the two ends against each other: the pod's `eth0@if4` says "my peer is interface 4 in the
other namespace", and w1's interface 4, `veth9f8b440d@if2`, says "my peer is interface 2", with
`master cni0` and `link-netns cni-7561…`. That is the veth pair. The pod's default route points at
`10.42.1.1`, the address of `cni0`, so `cni0` is the pod's gateway, exactly as a router port is for
a server. (The Maximum Transmission Unit (MTU) of 9450 is explained in `platform-kubernetes-pod-network`.)

`ip link show master cni0` lists only the interfaces plugged into the bridge `cni0`, one veth per pod
on w1.

Finally the configuration containerd read. The `.conflist` file is the CNI network configuration:
its name, its CNI version and the chain of plugins with their settings.

```bash on:w1
cat /var/lib/rancher/k3s/agent/etc/cni/net.d/10-flannel.conflist
```

```text
{
  "name":"cbr0",
  "cniVersion":"1.0.0",
  "plugins":[
    {
      "type":"flannel",
      "delegate":{
        "hairpinMode":true,
        "forceAddress":true,
        "isDefaultGateway":true
      }
    },
    {
      "type":"portmap",
      "capabilities":{
        "portMappings":true
      }
    },
    {
      "type":"bandwidth",
      "capabilities":{
        "bandwidth":true
      }
    }
  ]
}
```

The network is `cbr0`, CNI version `1.0.0`, and the chain has three plugins in order.

<details class="deeper"><summary>Going deeper: the settings in flannel's conflist</summary>

`flannel`'s
`delegate` block holds settings it passes on to the bridge plugin: `isDefaultGateway` makes `cni0`'s
address the pod's default route, `hairpinMode` turns on hairpin mode on the bridge ports (a frame may
leave by the port it came in on, which a pod needs to reach itself through a Service address), and
`forceAddress` tells the bridge plugin to set a new address on `cni0` if the old one has changed. `portmap` and
`bandwidth` only act when a pod asks, through the `capabilities` they list (host ports, traffic
shaping).

</details>

Then the subnet flannel was given for w1, and the IPAM lease:

```bash on:w1
cat /run/flannel/subnet.env
ls /var/lib/cni/networks/cbr0/
cat /var/lib/cni/networks/cbr0/10.42.*; echo
```

```text
FLANNEL_NETWORK=10.42.0.0/16
FLANNEL_SUBNET=10.42.1.1/24
FLANNEL_MTU=9450
FLANNEL_IPMASQ=true
10.42.1.2
last_reserved_ip.0
lock
f0432c6a7fd62dfb333f2b39dfca0245740f9cd05e452c1f6659749c65f5455c
eth0
```

<details class="deeper"><summary>Going deeper: from kubectl apply to Running</summary>

Each component reacts to a change it sees through the API server. Nobody calls the next component directly.

1. `kubectl` sends the pod object to the API server (`POST /api/v1/namespaces/default/pods`), which validates it, runs admission checks (rules that may refuse or change an object) and stores it in the cluster database (SQLite in this k3s, etcd in most clusters). The pod's phase is `Pending`.
2. The scheduler, which watches for pods with no `spec.nodeName`, picks a node and writes it back. `duo` already has `nodeName: w1`, so this step is skipped.
3. The kubelet on w1 watches for pods bound to w1. It calls `RunPodSandbox` (the namespace, CNI `ADD`, pause), then pulls each image, then `CreateContainer` and `StartContainer` for each container.
4. The kubelet reports status: the condition `PodReadyToStartContainers` once the sandbox has an address, then `ContainersReady` and `Ready` once every container runs and passes its readiness probe (a check the kubelet runs, if the pod defines one). The phase becomes `Running`.

`kubectl describe pod duo` lists the same steps as events (`Scheduled`, `Pulled`, `Created`, `Started`), which is the first place to look when a pod hangs.

</details>

### What happened

The conflist names the chain (`flannel`, then `portmap`, `bandwidth`) under the network name
`cbr0`. flannel read `subnet.env`, which says this node owns `10.42.1.0/24`, and passed that range
to the bridge and host-local plugins. `FLANNEL_MTU` is the pod MTU, and `FLANNEL_IPMASQ=true` says
flannel also writes Network Address Translation (NAT) rules for pod traffic that leaves the cluster;
`platform-kubernetes-pod-network` explains both.

host-local wrote one file per address, `10.42.1.2`, holding
the sandbox's ID and interface name: that file is the whole lease database. When the pod is deleted,
containerd calls the chain with `CNI_COMMAND=DEL`, the file goes and the address is free again.

If
a node crashes mid-delete, stale files can exhaust a node's range; checking this folder is a real
troubleshooting step for pods stuck at `ContainerCreating` with "no IP addresses available".

```quiz
question: "The web container crashes and restarts. What happens to pod duo's address 10.42.1.2?"
choices:
  - text: "It stays, because the pause container still holds the network namespace and its eth0"
    correct: true
    why: "The namespace belongs to the sandbox (pause), not to web, so the veth and the address survive."
  - text: "host-local IPAM gives the restarted container a new address"
    why: "The CNI plugin only runs when the sandbox is created or deleted, not when a container restarts."
  - text: "The pod loses its address until the kubelet re-creates the veth"
    why: "Nothing about the network is torn down on a container restart; only deleting the pod removes it."
```

## Part 3 — A pod in the node's own namespace

Some pods must change the node's own network: a routing agent, a load balancer speaker, a packet
capture tool. They use `hostNetwork: true`, and then none of Part 2 happens.

**Predict.** Pod `hostnet` runs on w1 with `hostNetwork: true`. What will `kubectl get pod -o wide`
show as its IP address, and will w1 gain a new veth?

**Task 2.** Create pod `hostnet` on w1.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: hostnet
spec:
  nodeName: w1
  hostNetwork: true
  containers:
    - name: shell
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl wait --for=condition=Ready pod/hostnet --timeout=90s
kubectl get pods -o wide
kubectl exec hostnet -- ip addr show eth1
```

```text
NAME      READY   STATUS    RESTARTS   AGE   IP             NODE   NOMINATED NODE   READINESS GATES
duo       2/2     Running   0          5s    10.42.1.2      w1     <none>           <none>
hostnet   1/1     Running   0          4s    192.168.1.11   w1     <none>           <none>
```

`-o wide` adds the pod's address and node columns. Then the interfaces inside `hostnet`:

```text
36797: eth1@if36798: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9500 qdisc noqueue 
    link/ether aa:c1:ab:e9:c4:ee brd ff:ff:ff:ff:ff:ff
    inet 192.168.1.11/24 scope global eth1
       valid_lft forever preferred_lft forever
    …
```

```show
title: Two pods on w1, two kinds of networking
text: Simulated. duo answers on its own address behind cni0; hostnet is w1 itself.
start:
  ports:
    w1:eth1: "192.168.1.11"
tables:
  "w1: network namespaces":
    columns: [namespace, interfaces, address]
    rows:
      - [w1 (host), "eth1, cni0, flannel.1", "192.168.1.11"]
      - [duo, eth0, "10.42.1.2"]
simulate:
  - caption: hostnet is scheduled. The kubelet still asks containerd for a sandbox, but with the node's network namespace, so the CNI plugin is never called.
    tables: {"w1: network namespaces": {set: [["w1 (host)", "eth1, cni0, flannel.1 (+ hostnet)", "192.168.1.11"]]}}
  - caption: A request for 192.168.1.11 reaches w1's eth1, where hostnet's processes share every socket with k3s and the node's other services.
    send:
      - {path: [cp, leaf1, w1], label: "→ 192.168.1.11", color: "#e8590c"}
  - caption: A request for 10.42.1.2 is routed by w1 out of cni0 and down duo's veth into its own namespace.
    send:
      - {path: [cp, leaf1, w1], label: "→ 10.42.1.2", color: "#2b8a3e"}
```

### What happened

`hostnet`'s IP is `192.168.1.11`, w1's own address, and `ip addr` inside it shows w1's `eth1`. No
veth was added and no lease file was written: the sandbox reuses the node's namespace, so the CNI
plugin had nothing to do. The pod sees every interface and socket on w1, and anything it listens
on is a port on w1. That's why hostNetwork is a privilege: such a pod can capture the node's
traffic and collide with the node's own listeners.

```quiz
question: "Why did creating pod hostnet leave no new veth and no new lease file on w1?"
choices:
  - text: "The CNI plugin failed, so the pod fell back to the node's network"
    why: "Nothing failed: with hostNetwork the runtime never calls the CNI plugin at all."
  - text: "hostNetwork pods use the node's own network namespace, so there is nothing to wire up"
    correct: true
    why: "The pod sees w1's eth1 and address 192.168.1.11 directly; no namespace, veth or address is created."
  - text: "host-local reused duo's veth for the second pod"
    why: "A veth pair joins exactly one pod namespace to the bridge; it is never shared between pods."
```

## Part 4 — Names for a pod in the node's namespace

A pod finds other pods and Services by name through the cluster's Domain Name System (DNS) server,
CoreDNS, which answers for names such as `kubernetes.default.svc.cluster.local` (the Service in front
of the API server). Where a pod sends its DNS questions is decided by one file in it,
`/etc/resolv.conf`, and the kubelet writes that file when it starts the pod. A routing agent or a
load balancer speaker that runs with `hostNetwork: true` often needs to call a Service by name too,
and Part 3 left it in the node's own namespace. Does it still get the cluster's DNS?

**How the kubelet picks the file.** Each pod has a `dnsPolicy`. Left out, it is `ClusterFirst`:

| `dnsPolicy` | `/etc/resolv.conf` the kubelet writes |
|---|---|
| `ClusterFirst` (the default) | `nameserver` the cluster DNS Service, a `search` list of the pod's namespace (`default.svc.cluster.local svc.cluster.local cluster.local`) and `options ndots:5`; CoreDNS forwards names outside the cluster domain to an upstream server |
| `Default` (not the default, despite its name) | the node's own resolver configuration, the file the kubelet was given with `--resolv-conf` |
| `ClusterFirstWithHostNet` | the same as `ClusterFirst`, for a `hostNetwork` pod |
| `None` | only what the pod's `dnsConfig` field says |

The rule that matters here: a `hostNetwork` pod with `ClusterFirst` **falls back to `Default`**. To
use the cluster DNS, it must say `dnsPolicy: ClusterFirstWithHostNet`. In k3s the cluster DNS Service
is `10.43.0.10` (the `--cluster-dns` default) and the domain `cluster.local`. `ndots:5` means a name
with fewer than five dots is tried with each `search` suffix first, so `web` alone finds
`web.default.svc.cluster.local`.

**Predict.** `duo` (a normal pod), `hostnet` (Part 3, no `dnsPolicy`) and a new pod `hostdns`
(hostNetwork, `ClusterFirstWithHostNet`) all run on w1. Which of the three files will name
`10.43.0.10`, and what will `hostnet`'s name instead?

**Task 3.** Create pod `hostdns` on w1 in the node's namespace with `dnsPolicy: ClusterFirstWithHostNet`,
and resolve the API server's Service name from it.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: hostdns
spec:
  nodeName: w1
  hostNetwork: true
  dnsPolicy: ClusterFirstWithHostNet
  containers:
    - name: shell
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl wait --for=condition=Ready pod/hostdns --timeout=90s
kubectl exec duo -c sidecar -- cat /etc/resolv.conf
kubectl exec hostnet -- cat /etc/resolv.conf
kubectl exec hostdns -- cat /etc/resolv.conf
kubectl exec hostdns -- nslookup kubernetes.default.svc.cluster.local
```

BusyBox `nslookup <name>` sends the question to the first `nameserver` in `/etc/resolv.conf` and
prints the server it asked, then the answer.

```show
title: Three pods on w1, three resolv.conf files
text: Simulated. What the kubelet on w1 decides for each pod's /etc/resolv.conf, from the pod's hostNetwork and dnsPolicy fields.
tables:
  "w1: pods and their DNS":
    columns: [pod, hostNetwork, dnsPolicy, resolv.conf]
    rows:
      - [duo, "false", "ClusterFirst (default)", "?"]
      - [hostnet, "true", "ClusterFirst (default)", "?"]
      - [hostdns, "true", ClusterFirstWithHostNet, "?"]
simulate:
  - caption: duo has its own network namespace and the default policy, so the kubelet writes the cluster DNS Service and the search list.
    tables: {"w1: pods and their DNS": {set: [[duo, "false", "ClusterFirst (default)", "nameserver 10.43.0.10 + search list"]]}}
  - caption: hostnet is in w1's namespace with the default policy. ClusterFirst falls back to Default, so it gets the node's resolver file, k3s's stub with 8.8.8.8.
    tables: {"w1: pods and their DNS": {set: [[hostnet, "true", "ClusterFirst (default)", "nameserver 8.8.8.8 (node's, Default)"]]}}
  - caption: hostdns asks for ClusterFirstWithHostNet, so it gets the cluster DNS file although it shares w1's network.
    tables: {"w1: pods and their DNS": {set: [[hostdns, "true", ClusterFirstWithHostNet, "nameserver 10.43.0.10 + search list"]]}}
  - caption: hostdns asks 10.43.0.10 for kubernetes.default.svc.cluster.local. The query leaves from w1's own namespace, and kube-proxy's rules on w1 send it to a CoreDNS pod.
```

`duo`, then `hostnet`, then `hostdns`, then the lookup:

```text
search default.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.43.0.10
options ndots:5

nameserver 8.8.8.8
nameserver 2001:4860:4860::8888

search default.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.43.0.10
options ndots:5

Server:		10.43.0.10
Address:	10.43.0.10:53

Name:	kubernetes.default.svc.cluster.local
Address: 10.43.0.1
```

### What happened

`duo` and `hostdns` got the same file: `nameserver 10.43.0.10`, the search list and `ndots:5`.
`hostnet` got the node's resolver file the kubelet was given: here `nameserver 8.8.8.8` and
`2001:4860:4860::8888`, public resolvers that know nothing about `cluster.local` and that this lab,
with no internet access, can't even reach. A `hostNetwork` agent that leaves `dnsPolicy` out can't find a Service by name, though it can still reach the same Service by its
ClusterIP.

`hostdns`'s lookup went from w1's own namespace to the Service
address `10.43.0.10` and came back with `10.43.0.1`, the ClusterIP of the `kubernetes` Service: the
cluster DNS works from the node's namespace once the pod asks for it.

`dnsPolicy` is one of the pod fields
that can't be changed once the pod exists, so fixing it means re-creating the pod.

<details class="deeper"><summary>Going deeper: where 8.8.8.8 comes from</summary>

That is k3s's stub file. At start k3s checks the node's `/etc/resolv.conf` and systemd-resolved's
`/run/systemd/resolve/resolv.conf` for loopback, multicast or link-local servers. When neither file is
usable, it logs a warning and writes a stub with `8.8.8.8` and `2001:4860:4860::8888` for the kubelet.
`--resolv-conf` points the kubelet at a file of your choice instead.

</details>

> **Think about it:** a `hostNetwork` network agent may have to start before CoreDNS can run at all.
> What would happen to its name lookups if it pointed at the cluster DNS by default?

```quiz
question: "A hostNetwork routing agent on w1 has no dnsPolicy and looks up kubernetes.default.svc.cluster.local. What happens?"
choices:
  - text: "CoreDNS answers, because every pod's default policy is ClusterFirst"
    why: "ClusterFirst is the default, but a hostNetwork pod with ClusterFirst falls back to Default, the node's own resolver."
  - text: "The question goes to the node's resolver, 8.8.8.8 here, which doesn't know cluster.local names, so the lookup fails"
    correct: true
    why: "The kubelet gave it the node's resolver file; it needs dnsPolicy ClusterFirstWithHostNet to use 10.43.0.10."
  - text: "It fails because a pod in the node's namespace can't reach the ClusterIP 10.43.0.10"
    why: "hostdns reached 10.43.0.10 from the same namespace; the problem is only which server the file names."
```

```quiz
question: "You need a hostNetwork pod that resolves Service names. Which dnsPolicy do you set?"
choices:
  - text: "Default"
    why: "Despite its name, Default is the node's own resolver configuration, exactly what a hostNetwork pod already gets."
  - text: "ClusterFirstWithHostNet"
    correct: true
    why: "It gives the hostNetwork pod the cluster DNS file: nameserver 10.43.0.10, the search list and ndots:5."
  - text: "Leave dnsPolicy out: the default, ClusterFirst, already means the cluster DNS"
    why: "For a hostNetwork pod ClusterFirst falls back to Default, as hostnet's file showed."
```

## Implementation notes

- k3s runs the kubelet, kube-proxy, flannel and containerd inside the one `k3s` process (kubelet
  logs go to `/var/log/k3s.log` here); upstream Kubernetes runs the kubelet and containerd as
  separate services. The CRI and CNI calls are the same.
- The pause image is `rancher/mirrored-pause:3.10.2`, a copy of the upstream `registry.k8s.io/pause`.
- k3s keeps its CNI config in `/var/lib/rancher/k3s/agent/etc/cni/net.d`, not the usual
  `/etc/cni/net.d`, and its plugin binaries inside the k3s data folder.
## Summary

- A pod is one or more containers in one network namespace: one address, one port space, one loopback. You saw the sidecar reach the web server on 127.0.0.1 and list its listening socket.
- The namespace belongs to the sandbox, held by the pause process, so a container can crash and restart without changing the pod's address.
- The kubelet asks containerd for a sandbox over the CRI. containerd creates the namespace, calls the CNI plugin to wire it up, and only then starts pause. Your containers join last.
- The CNI plugin is a program run once per operation. Here it made a veth pair from the pod to the bridge on the node and took the pod's address from the node's own range.
- Each address lease is one file on the node, holding the sandbox's ID. Deleting the pod removes the file and frees the address.
- A pod with host networking uses the node's own namespace and address. No veth and no lease are made, and its ports are the node's ports.
- Such a pod also gets the node's own resolver file by default, so it can't look up Service names until its DNS policy asks for the cluster's DNS.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Kubelet | The agent on every node that makes the pods assigned to it real | Concepts for this lab |
| CRI | The API through which the kubelet asks a container runtime for sandboxes and containers | Concepts for this lab |
| Sandbox | A pod's namespaces plus the pause process that holds them | Concepts for this lab |
| Pause container | A tiny container that keeps the pod's shared namespaces alive and sleeps | Concepts for this lab |
| Sidecar | A helper container beside the main one in the same pod | Part 1 — Two containers, one network namespace |
| CNI plugin | A program the runtime calls to wire a pod's namespace up, or to tear it down | Concepts for this lab |
| Conflist | The file that names the CNI network and its chain of plugins | Part 2 — Who built it: the kubelet, containerd and the CNI plugin |
| host-local | The address management plugin that records each lease as a file named after the address | Concepts for this lab |
| Host network pod | A pod that runs in the node's own network namespace | Part 3 — A pod in the node's own namespace |
| DNS policy | The pod field that decides which resolver file the kubelet writes | Part 4 — Names for a pod in the node's namespace |

## Verify
```console
labctl check platform-kubernetes-pods
```

## Security lens

- A container in a pod can see and connect to every port its neighbors open on `127.0.0.1`. A
  compromised sidecar reaches an admin port the web container thought was private.
- A `hostNetwork` pod sees all the node's traffic and can bind the node's ports. List them:
  `kubectl get pods -A -o jsonpath='{range .items[?(@.spec.hostNetwork==true)]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}'`.
- Stop it with an admission policy: the Kubernetes Pod Security Standards' `baseline` level refuses
  `hostNetwork` pods in namespaces that enforce it.

## Further consideration

1. The pause container holds the namespace so containers can restart without losing the address.
   What would break for a client if each container restart gave the pod a new IP address?
2. host-local IPAM keeps leases as files on each node. What does that mean for a pod that is
   deleted and recreated on another node, and why does every node need its own subnet?
3. A cluster's network agents run with `hostNetwork` and some of them need the API server. Should
   they find it by name through the cluster DNS, or by an address given to them at start, and what
   does each choice depend on?
## Reference
- [Kubernetes `pkg/controller/nodeipam/ipam/range_allocator.go`](https://github.com/kubernetes/kubernetes/blob/master/pkg/controller/nodeipam/ipam/range_allocator.go): a node with no `podCIDR` gets the next free range from `--cluster-cidr` when it is added (Scenario)
- [Kubernetes: Pods](https://kubernetes.io/docs/concepts/workloads/pods/): shared network namespace, localhost between containers (Part 1); which pod fields an update may change, `dnsPolicy` not among them (Part 4)
- [containerd `internal/cri/server/sandbox_run.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_run.go): `RunPodSandbox` creates the network namespace, runs the CNI setup (`setupPodNetwork`), then creates and starts the sandbox with the namespace's path; no namespace or CNI call for host networking (Concepts, Part 2)
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): the `dnsPolicy` values, `ClusterFirst` as the default, a `hostNetwork` pod with `ClusterFirst` falling back to `Default` unless it sets `ClusterFirstWithHostNet`, the search list and `ndots:5` in a pod's `resolv.conf` (Part 4)
- [k3s advanced options: nameserver viability checks](https://docs.k3s.io/advanced): k3s checks the node's `/etc/resolv.conf` and `/run/systemd/resolve/resolv.conf` for loopback, multicast or link-local servers and, when neither is usable, writes a stub file with `8.8.8.8` and `2001:4860:4860::8888` (Part 4)
- [k3s server options](https://docs.k3s.io/cli/server): `--cluster-dns` default `10.43.0.10`, `--cluster-domain` default `cluster.local`, the kubelet's `--resolv-conf` (Part 4)
- [CNI specification](https://www.cni.dev/docs/spec/): `CNI_COMMAND` values (`GC` and `STATUS` added in 1.1.0), chaining order, `prevResult`, idempotent `DEL`, result fields (Going deeper).
- [k3s: Cluster datastore](https://docs.k3s.io/datastore): embedded SQLite by default for a single server (Going deeper).
- [Kubernetes: Container Runtime Interface](https://kubernetes.io/docs/concepts/architecture/cri/): the kubelet's runtime API (Concepts, Part 2)
- [CNI specification](https://www.cni.dev/docs/spec/): ADD/DEL, `CNI_NETNS`, `CNI_IFNAME`, plugin chains (Part 2)
- [CNI bridge plugin](https://www.cni.dev/plugins/current/main/bridge/) (`isDefaultGateway`, `hairpinMode`, `forceAddress`) and [host-local IPAM](https://www.cni.dev/plugins/current/ipam/host-local/): veth, bridge, lease files (Part 2)
- [crictl user guide](https://kubernetes.io/docs/tasks/debug/debug-cluster/crictl/): `crictl pods`, `ps`, `inspectp` (Part 1)
- [Kubernetes: Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/): hostNetwork in the baseline policy (Security lens)
- [k3s documentation](https://docs.k3s.io/): the single-binary distribution used here
- Brendan Burns, Brian Grant, David Oppenheimer, Eric Brewer and John Wilkes, [Borg, Omega, and Kubernetes](https://research.google/pubs/borg-omega-and-kubernetes/), ACM Queue, January–February 2016: Borg's alloc as the model for the pod (Introduction)
- [Kubernetes design proposal: Networking](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md) (kubernetes/design-proposals-archive), "Container to container": shared localhost, its simplicity, security and performance, and its reduced isolation (Concepts)
- Yu-Ju Hong, [Introducing Container Runtime Interface (CRI) in Kubernetes](https://kubernetes.io/blog/2016/12/container-runtime-interface-cri-in-kubernetes/), Kubernetes blog, December 19, 2016: Docker and rkt built into the kubelet before; the CRI as an alpha gRPC plugin API in 1.5; the PodSandbox left to each runtime; networking set up in RunPodSandbox (Concepts)
