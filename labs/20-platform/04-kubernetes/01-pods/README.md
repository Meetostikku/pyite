# Pods: one network namespace, many containers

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
node IP address management range allocator), so the order the nodes join decides who gets which.
This lab turns that allocator off and gives each node its `/24` by name as soon as it registers
(the loop at the end of `cp`'s startup script): `cp` `10.42.0.0/24`, `w1` `10.42.1.0/24`, `w2`
`10.42.2.0/24`, in every run, so the sample outputs match yours. Check with
`kubectl get nodes -o custom-columns=NAME:.metadata.name,PODCIDR:.spec.podCIDR` on `cp`. The
leaves and the spine already route the three server subnets to each other with external Border
Gateway Protocol (eBGP) sessions, the leaf-spine design of `dc-leaf-spine-underlay`.

## Concepts for this lab

**Kubernetes in one paragraph.** You never start a container on a node yourself. You write down
what you want (a pod named `duo` with two containers) and hand it to the Application Programming
Interface (API) server on `cp`, which stores it. The scheduler picks a node for it, and the
**kubelet**, an agent on every node, notices a pod assigned to its node and makes it real. Every
piece talks only to the API server, on Transmission Control Protocol (TCP) port 6443. This cluster
runs **k3s**, a small Kubernetes distribution that packs all of these into one binary; the
mechanisms are the same as in any other Kubernetes.

**A pod is a shared network namespace.** A pod is one or more containers that share one network
namespace: one set of interfaces, one Internet Protocol (IP) address, one routing table, one port
space, one `127.0.0.1`. Think of a flat shared by roommates: each has a private room (their own
files and processes), but there is one front door and one street address. Two containers in a pod
reach each other on `127.0.0.1`, and two of them can't both listen on port 80. `platform-linux-namespaces`
built network namespaces by hand with `ip netns`; Kubernetes builds the same thing.

**The pause container holds the namespace.** Containers crash and restart; a pod's address must
not change when they do. So before any of your containers exist, the runtime starts a tiny
**pause** container whose only job is to own the namespaces and sleep. Your containers then join
its network namespace. If `web` restarts, the namespace, its interface and its address stay,
because pause still holds them. Kubernetes calls pause plus its namespace the pod **sandbox**.

**The Container Runtime Interface (CRI).** The kubelet doesn't create containers itself. It asks a
container runtime over the CRI, a small remote procedure call (gRPC) API. Here the runtime is
containerd. The calls for one pod, in order:

| CRI call | What containerd does |
|---|---|
| `RunPodSandbox` | creates a network namespace, calls the CNI plugin, starts pause in it |
| `CreateContainer`, `StartContainer` | starts each of your containers inside the sandbox's namespaces |
| `StopPodSandbox`, `RemovePodSandbox` | when the pod is deleted: the CNI plugin tears the network down |

`crictl` is a command-line client for the same API, so you can ask containerd what the kubelet
asked for.

**The Container Network Interface (CNI).** containerd doesn't know how your network is built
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
    C->>C: new netns, start /pause
    C->>N: ADD netns, ifname eth0
    N->>N: veth pair, eth0 in netns, peer on cni0
    N->>N: host-local IPAM: next free in 10.42.x.0/24
    N-->>C: address, gateway
    C-->>K: sandbox id
    K->>C: CreateContainer + StartContainer (web, sidecar)
```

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
| `CNI_NETNS` | `/run/netns/cni-c964…` | The namespace to wire up |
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

### What happened

The sidecar got `duo`: the pod's host name, written by `web`. And `netstat` in the **sidecar**
lists the listener on port 80 that belongs to `web`'s `httpd`. The two containers see the same
sockets because they are in the same network namespace; `127.0.0.1` is one loopback shared by both.
Both containers also report the same host name (`duo`), because a pod shares its Unix Time-Sharing (UTS), or host name,
namespace too.

Now look at it from w1, through containerd's eyes:

```bash on:w1
crictl pods --name duo
crictl ps --pod $(crictl pods --name duo -q)
crictl inspectp $(crictl pods --name duo -q) | jq '.info.pid, .info.image, .info.runtimeSpec.process.args, .status.network'
```

```text
POD ID              CREATED             STATE     NAME   NAMESPACE   ATTEMPT   RUNTIME
a6645325e83f6       49 seconds ago      Ready     duo    default     0         (default)
CONTAINER           IMAGE               CREATED          STATE     NAME      ATTEMPT   POD ID          POD
d9caee68c9931       b7c873bd97bdc       49 seconds ago   Running   sidecar   0         a6645325e83f6   duo
15e9ec7c7103a       b7c873bd97bdc       49 seconds ago   Running   web       0         a6645325e83f6   duo
556
"docker.io/rancher/mirrored-pause:3.6"
[
  "/pause"
]
{
  "additionalIps": [],
  "ip": "10.42.1.2"
}
```

One **pod** (the sandbox) and two **containers**. The sandbox is process 556 running `/pause` from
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
text: Simulated. The calls happen inside w1; only the watch crosses the network.
tables:
  "w1: pod duo":
    columns: [piece, state]
    rows:
      - [pod object, not on w1 yet]
      - [netns + pause, none]
      - [eth0 + veth, none]
      - [address, none]
      - ["web, sidecar", none]
simulate:
  - caption: You apply pod duo on cp. The API server stores it with nodeName w1; nothing has happened on w1 yet.
    send:
      - {path: [cp, leaf1, w1], label: "watch event: duo", color: "#1c7ed6"}
    tables: {"w1: pod duo": {set: [[pod object, assigned to w1]]}}
  - caption: The kubelet calls RunPodSandbox. containerd creates a new network namespace and starts /pause inside it.
    tables: {"w1: pod duo": {set: [[netns + pause, "cni-c964… / PID 556"]]}}
  - caption: containerd runs the CNI chain with ADD. The bridge plugin makes a veth pair, puts one end in the namespace as eth0 and plugs the other into cni0.
    tables: {"w1: pod duo": {set: [[eth0 + veth, "eth0 ⇄ vethc263c570 on cni0"]]}}
  - caption: host-local IPAM hands out the next free address in w1's subnet and writes a lease file for it.
    tables: {"w1: pod duo": {set: [[address, "10.42.1.2/24, gw 10.42.1.1"]]}}
  - caption: The kubelet creates and starts web and sidecar inside the sandbox's namespaces, then reports the pod Running and its address to the API server.
    send:
      - {path: [w1, leaf1, cp], label: "status: Running 10.42.1.2", color: "#2b8a3e"}
    tables: {"w1: pod duo": {set: [["web, sidecar", running]]}}
```

**Predict.** If you list the network namespaces on w1, how many processes will share the pod's
namespace, and which?

```bash on:w1
lsns -t net
P=$(crictl inspectp $(crictl pods --name duo -q) | jq .info.pid)
for p in $P $(pgrep httpd) $(pgrep -f 'sleep infinity'); do echo "$p $(readlink /proc/$p/ns/net) $(cat /proc/$p/comm)"; done
```

```text
        NS TYPE NPROCS   PID USER     NETNSID NSFS                                                COMMAND
4026536425 net       3   556 65535          2 /run/netns/cni-c964afd4-c694-68a0-70ea-db3a11df6d82 /pause
4026537358 net      18     1 root  unassigned                                                     /sbin/tini -- /usr/local/bin/nf-services
556 net:[4026536425] pause
581 net:[4026536425] httpd
607 net:[4026536425] sleep
```

Three processes (pause, httpd and sleep) share namespace `4026536425`, which containerd mounted at
`/run/netns/cni-…` so the CNI plugin could find it. Everything else, k3s included, is in w1's own
namespace. (The loop also prints a few processes in w1's own namespace, trimmed above: w1's own `sleep infinity` that keeps the node container alive, the shell that runs `pgrep -f`, whose command line matches too, and after Task 2 the `hostnet` pod's `sleep`.)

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
    link/ether 92:b8:10:03:23:7d brd ff:ff:ff:ff:ff:ff link-netnsid 0
    inet 10.42.1.2/24 brd 10.42.1.255 scope global eth0
default via 10.42.1.1 dev eth0
10.42.0.0/16 via 10.42.1.1 dev eth0
10.42.1.0/24 dev eth0 proto kernel scope link src 10.42.1.2
4: vethc263c570@if2: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9450 qdisc noqueue master cni0 state UP …
    link/ether 06:23:66:48:17:1a brd ff:ff:ff:ff:ff:ff link-netns cni-c964afd4-c694-68a0-70ea-db3a11df6d82
```

Read the two ends against each other: the pod's `eth0@if4` says "my peer is interface 4 in the
other namespace", and w1's interface 4, `vethc263c570@if2`, says "my peer is interface 2", with
`master cni0` and `link-netns cni-c964…`. That is the veth pair. The pod's default route points at
`10.42.1.1`, the address of `cni0`, so `cni0` is the pod's gateway, exactly as a router port is for
a server. (The Maximum Transmission Unit (MTU) of 9450 is explained in `platform-kubernetes-pod-network`.)

Finally the configuration containerd read, and the IPAM lease:

```bash on:w1
cat /var/lib/rancher/k3s/agent/etc/cni/net.d/10-flannel.conflist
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
a6645325e83f6483b1188ffd2ae76ae6ff4b8df0b73649abb3e5903471d5a478
eth0
```

<details class="deeper"><summary>Going deeper: from kubectl apply to Running</summary>

Each component reacts to a change it sees through the API server. Nobody calls the next component directly.

1. `kubectl` sends the pod object to the API server (`POST /api/v1/namespaces/default/pods`), which validates it, runs admission checks and stores it in the cluster database (SQLite in this k3s, etcd in most clusters). The pod's phase is `Pending`.
2. The scheduler, which watches for pods with no `spec.nodeName`, picks a node and writes it back. `duo` already has `nodeName: w1`, so this step is skipped.
3. The kubelet on w1 watches for pods bound to w1. It calls `RunPodSandbox` (the namespace, CNI `ADD`, pause), then pulls each image, then `CreateContainer` and `StartContainer` for each container.
4. The kubelet reports status: the condition `PodReadyToStartContainers` once the sandbox has an address, then `ContainersReady` and `Ready` once every container runs and passes its readiness probe. The phase becomes `Running`.

`kubectl describe pod duo` lists the same steps as events (`Scheduled`, `Pulled`, `Created`, `Started`), which is the first place to look when a pod hangs.

</details>

### What happened

The conflist names the chain (`flannel`, then `portmap`, `bandwidth`) under the network name
`cbr0`. flannel read `subnet.env`, which says this node owns `10.42.1.0/24`, and passed that range
to the bridge and host-local plugins. host-local wrote one file per address, `10.42.1.2`, holding
the sandbox's ID and interface name: that file is the whole lease database. When the pod is deleted,
containerd calls the chain with `CNI_COMMAND=DEL`, the file goes and the address is free again. If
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

## Implementation notes

- k3s runs the kubelet, kube-proxy, flannel and containerd inside the one `k3s` process (kubelet
  logs go to `/var/log/k3s.log` here); upstream Kubernetes runs the kubelet and containerd as
  separate services. The CRI and CNI calls are the same.
- The pause image is `rancher/mirrored-pause:3.6`, a copy of the upstream `registry.k8s.io/pause`.
  The process uses about 384 KiB of memory (`ps -o rss`).
- k3s keeps its CNI config in `/var/lib/rancher/k3s/agent/etc/cni/net.d`, not the usual
  `/etc/cni/net.d`, and its plugin binaries inside the k3s data folder.

## Verify

```console
labctl check platform-kubernetes-pods
```

## Security lens

- A container in a pod can see and connect to every port its neighbours open on `127.0.0.1`. A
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

## Reference

- [Kubernetes `pkg/controller/nodeipam/ipam/range_allocator.go`](https://github.com/kubernetes/kubernetes/blob/master/pkg/controller/nodeipam/ipam/range_allocator.go): a node with no `podCIDR` gets the next free range from `--cluster-cidr` when it is added (Scenario)
- [Kubernetes: Pods](https://kubernetes.io/docs/concepts/workloads/pods/): shared network namespace, localhost between containers (Part 1)
- [CNI specification](https://www.cni.dev/docs/spec/): `CNI_COMMAND` values (`GC` and `STATUS` added in 1.1.0), chaining order, `prevResult`, idempotent `DEL`, result fields (Going deeper).
- [k3s: Cluster datastore](https://docs.k3s.io/datastore): embedded SQLite by default for a single server (Going deeper).
- [Kubernetes: Container Runtime Interface](https://kubernetes.io/docs/concepts/architecture/cri/): the kubelet's runtime API (Concepts, Part 2)
- [CNI specification](https://www.cni.dev/docs/spec/): ADD/DEL, `CNI_NETNS`, `CNI_IFNAME`, plugin chains (Part 2)
- [CNI bridge plugin](https://www.cni.dev/plugins/current/main/bridge/) and [host-local IPAM](https://www.cni.dev/plugins/current/ipam/host-local/): veth, bridge, lease files (Part 2)
- [crictl user guide](https://kubernetes.io/docs/tasks/debug/debug-cluster/crictl/): `crictl pods`, `ps`, `inspectp` (Part 1)
- [Kubernetes: Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/): hostNetwork in the baseline policy (Security lens)
- [k3s documentation](https://docs.k3s.io/): the single-binary distribution used here
