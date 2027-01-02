# Install Calico from a lab registry

## Introduction

**Where this module started.** `calico-primer`, the module's first lesson, tells Calico's story. Its frequently asked questions (FAQ) sum up the idea: make each host the gateway router for its own workloads, with the Border Gateway Protocol (BGP) telling every node how to reach every endpoint ([Calico FAQ](https://docs.tigera.io/calico/latest/reference/faq)). This lab is where that idea meets a real cluster for the first time.

**The problem it solves.** Kubernetes promises every pod its own Internet Protocol (IP) address, reachable from every other pod without address translation, but it leaves the how to a Container Network Interface (CNI) plugin.

**Why Kubernetes asks for a flat pod network.** The Kubernetes documentation explains the promise by what came before it: in older container systems, containers on different hosts had no automatic connectivity, so people linked containers by hand or mapped container ports to host ports. Kubernetes' model is that pods can be treated much like virtual machines (VMs) or physical hosts for port allocation, naming, service discovery, load balancing and migration ([Kubernetes: Services, Load Balancing, and Networking](https://kubernetes.io/docs/concepts/services-networking/)).

The price of that promise is that something must route every pod address, and Kubernetes itself doesn't: on Linux most container runtimes reach the pod network through CNI plugins. Calico is the plugin this series installs, and how it routes the addresses is what the rest of the series takes apart.

**Where it's used today.** The project describes Calico Open Source as the most widely adopted solution for container networking and security, running on more than 8 million nodes a day in 166 countries; those figures are the project's own ([Project Calico on GitHub](https://github.com/projectcalico/calico)). Managed services offer it too: Microsoft's Azure Kubernetes Service runs Calico as its network policy engine when a cluster is created with `--network-policy calico` ([Microsoft Learn: network policies in Azure Kubernetes Service](https://learn.microsoft.com/en-us/azure/aks/use-network-policies)).

**Where this lab fits.** This is the first hands-on lab of the module and the first of four in the `calico-fabric` series, all on one three-node k3s cluster in two racks of an FRR leaf-spine fabric. Here you install Calico and read what it builds with its default IP-in-IP envelope. `calico-fabric-encap` then compares the other envelopes and none at all, `calico-fabric-route-reflector` replaces the nodes' full mesh of BGP sessions, and `calico-fabric-bgp-tor` peers each node with its own rack's leaf.

## Before you start

- `calico-primer` explains Calico's parts, its blocks and its encapsulation modes in plain words.
- `platform-kubernetes-pod-network` showed flannel's overlay on this same fabric; this series replaces flannel with Calico.
- `dc-leaf-spine-underlay` built the leaf-spine fabric with external Border Gateway Protocol (eBGP) sessions.

This lab explains again everything it uses from those lessons. It assumes that you have used kubectl to list nodes and pods, and that you can read a routing table.

## Scenario

Your cluster has three nodes in two racks and no network plugin at all: k3s was started with flannel
switched off, so every node reports `NotReady` and no ordinary pod can start. The data center has no
internet access, so Calico's container images wait on a registry node in rack 1. In this lab you
install Calico from there, then read what it built: the Internet Protocol (IP) addresses each node owns, the routes to
them, and the tunnel that carries pod packets between the racks.

| Node | Role | Address | Autonomous system (AS) |
|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | 65001 |
| `leaf1` | rack 1 leaf; one bridge `br0` for cp (eth2), w1 (eth3) and reg (eth4) | `192.168.1.1/24` br0, `10.0.1.0/31` eth1 | 65101 |
| `leaf2` | rack 2 leaf | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3, `10.0.2.0/31` eth1 | 65102 |
| `cp` | Kubernetes control plane, rack 1 | `192.168.1.10/24` eth1 | 64512 (Calico) |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | 64512 (Calico) |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | 64512 (Calico) |
| `reg` | lab registry: Calico's images, port 5000 | `192.168.1.5/24` eth1 | — |
| `client` | a user's machine outside the cluster | `192.168.20.100/24` eth1 | — |

| Range | Use |
|---|---|
| `10.42.0.0/16` | pod addresses: the IP pool you give Calico, cut into `/26` blocks |
| `10.43.0.0/16` | Service addresses (ClusterIPs), k3s's default |
| `192.168.1.0/24`, `192.168.2.0/24` | the racks' server Local Area Networks (LANs) |

## Concepts for this lab

**Why the nodes are NotReady.** Kubernetes promises every pod its own IP address,
reachable from every other pod without address translation, but it leaves the how to a Container
Network Interface (CNI) plugin. Until a plugin has written its configuration into `/etc/cni/net.d`
on a node, the container runtime reports that the node's network isn't ready, and the kubelet, Kubernetes' agent on the node, marks the node `NotReady`. Each node here runs k3s with `--flannel-backend=none` (no flannel) and
`--disable-network-policy` (no k3s policy controller), as the k3s documentation advises when you
bring your own plugin.

**Calico's parts.** Calico is installed as Kubernetes objects from one manifest, and each part has a
job:

| Part | Runs as | Job |
|---|---|---|
| Felix | in `calico-node`, a DaemonSet (one pod per node, host network) | programs the node: routes, interfaces, policy rules |
| BIRD Internet Routing Daemon (BIRD) | in `calico-node` | the BGP daemon: shares each node's pod routes with its peers |
| confd | in `calico-node` | watches Calico's settings and writes BIRD's configuration from them |
| CNI plugin `calico` and IP Address Management (IPAM) plugin `calico-ipam` | files on each node, run by containerd per pod | wire a new pod's interface and give it an address |
| `calico-kube-controllers` | one Deployment | tidies Calico's data when Kubernetes objects (such as nodes) go away |

**Three images.** The manifest names three, all version v3.33.1, under `quay.io/calico/`. An *init container* in the table is one that runs to completion before a pod's main container starts:

| Image | Used by |
|---|---|
| `node` | the `calico-node` container (Felix, BIRD, confd) and its `ebpf-bootstrap` init container |
| `calico` | the `install-cni` and `upgrade-ipam` init containers, `calico-kube-controllers`, and `calicoctl` |
| `third-party-cni-plugins` | an init container that stages the standard plugins (`portmap`, `host-local`, `loopback`, `tuning`, `flannel`) for `install-cni` to copy |

**Pulling images with no internet.** Each node's `/etc/rancher/k3s/registries.yaml` makes containerd
fetch anything named `quay.io/...` from a *mirror* at `http://192.168.1.5:5000`, the node `reg`. reg
runs Distribution, the open-source registry server, filled with exactly those three images when the
lab image was built. The k3s flag `--disable-default-registry-endpoint` stops containerd from falling
back to `quay.io` itself, so no pull ever leaves the lab.

**IP pools and blocks.** An *IP pool* is the range Calico hands pod addresses from, here
`10.42.0.0/16`. Calico doesn't give each node a fixed subnet. It cuts the pool into *blocks* of 64
addresses (`/26`, the default block size) and gives a node a block the first time it needs one; that
ownership is a *block affinity*.

A node fills its own block first and claims another one when it
runs out. Routing pods across the cluster then means routing a few `/26`s, one or more per node.

Calico's IPAM guide gives that as the reason for blocks: they aggregate the addresses of pods on one
node and so reduce the size of the routing table ([Calico: get started with IP address
management](https://docs.tigera.io/calico/latest/networking/ipam/get-started-ip-addresses)). The
cost is that a node with one pod still holds 64 addresses.

**Three kinds of route on every node.** Picture a block as a street the node owns:

| Route on the node | Example (w1) | Meaning |
|---|---|---|
| one `/32` per local pod | `10.42.190.65 dev caliacd53aa4120 scope link` | this house is down this driveway: the host end of the pod's veth pair (a virtual cable between pod and node), named `cali…` |
| a blackhole for its own block | `blackhole 10.42.190.64/26 proto 80` | any other number on my street has no house: drop it here |
| other nodes' blocks | `10.42.80.192/26 via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480` | that street belongs to w2: send it there |

The examples come from one run of this lab, where pod a got `10.42.190.65`; your interface names,
addresses and blocks differ. The number after "proto" marks which program wrote the route (Part 2 explains it).

The longest matching
prefix wins, so a live pod's `/32` beats the blackhole, and an unused address in the node's own block
hits the blackhole instead of following some wider route back out into the network.

**Each node is a router.** A pod's default route points at `169.254.1.1`, a link-local address no
interface really has. The host end of the veth answers Address Resolution Protocol (ARP) requests for
it (proxy ARP), so every packet a pod sends goes up to the node, and the node routes it. There is no
bridge between pods.

Calico's frequently asked questions (FAQ) say why it uses a link-local address for the gateway: it saves
pool addresses and spares you from configuring one, and explicit routes in place of a gateway on the
local subnet are, it notes, fairly common in wide area network (WAN) networking ([Calico
FAQ](https://docs.tigera.io/calico/latest/reference/faq)).

**IP-in-IP.** The manifest's default pool uses IP-in-IP encapsulation (Request for Comments (RFC)
2003): the node puts the pod's whole packet behind one more IPv4 header, from its own address to the
other node's, with protocol number 4. The fabric routes the outer header like any server traffic and
never sees a pod address. That outer header costs 20 bytes, so on 1500-byte links the tunnel and the
pods get a Maximum Transmission Unit (MTU) of 1480.

**Why an envelope fits.** RFC 2003 was written for Mobile IP (`calico-primer`, "Going deeper: where the two envelopes came from", tells that story). Its general idea, delivering a packet to an intermediate node that the normal routing of its own
destination address would never pick, is exactly Calico's problem: the fabric can't route
the pod range, but it can route the other node's address.

What the overlay costs here, besides the
20 bytes, is visibility: the fabric sees only node addresses, as Part 2's capture shows.

<details class="deeper"><summary>Going deeper: why every node runs mount --make-rshared /</summary>

The `ebpf-bootstrap` init container in `calico-node` mounts the host's `/sys/fs` with `mountPropagation: Bidirectional`, so the Berkeley Packet Filter (BPF) file system it mounts under `/sys/fs/bpf` stays on the host after the init container exits. Bidirectional propagation only works if the host's mount is a *shared* mount (Linux shared subtrees).

Our "hosts" are containerlab containers, whose root mount isn't shared by default. Without the fix the init container fails with the message `path "/sys/fs/" is mounted on "/sys" but it is not a shared mount`, and calico-node never starts. So each node's start script (`configs/cp.sh`, `w1.sh`, `w2.sh`) runs `mount --make-rshared /` before k3s starts: `--make-rshared` marks the root mount and every mount below it shared. A real server's systemd makes `/` shared at boot, so you only meet this on nodes that are containers.

</details>

## Part 1 — Install Calico from the lab registry

**Why.** With no network plugin, the scheduler won't place ordinary pods and the nodes stay
`NotReady`. Look at that state before you change it:

```bash on:cp
kubectl get nodes -o wide
kubectl get node w1 -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}'; echo
kubectl get pods -A
```

`-o wide` adds each node's internal address; k3s was told to use the eth1 address with `--node-ip`.
The `jsonpath` expression picks the `Ready` condition from the node's status and prints only its
message.

```text
NAME   STATUS     ROLES           AGE   VERSION        INTERNAL-IP    EXTERNAL-IP   OS-IMAGE             KERNEL-VERSION              CONTAINER-RUNTIME
cp     NotReady   control-plane   15s   v1.37.4+k3s1   192.168.1.10   <none>        Alpine Linux v3.20   6.8.0-155-generic (arm64)   containerd://2.3.8-k3s1
w1     NotReady   <none>          9s    v1.37.4+k3s1   192.168.1.11   <none>        Alpine Linux v3.20   6.8.0-155-generic (arm64)   containerd://2.3.8-k3s1
w2     NotReady   <none>          7s    v1.37.4+k3s1   192.168.2.12   <none>        Alpine Linux v3.20   6.8.0-155-generic (arm64)   containerd://2.3.8-k3s1
```

```text
[container runtime network not ready: NetworkReady=false reason:NetworkPluginNotReady message:Network plugin returns error: cni plugin not initialized, CSINode is not yet initialized]
```

**How.** `/opt/pyite/calico.yaml` on every node is Calico's upstream v3.33.1 manifest, unchanged. Two
of its defaults would break this fabric:

| Setting in `calico-node`'s environment | Manifest default | Problem here | You set |
|---|---|---|---|
| `CALICO_IPV4POOL_CIDR` (commented out) | `192.168.0.0/16` | that is this fabric's server LANs: pods would collide with cp, w1, w2 and reg | `10.42.0.0/16`, k3s's cluster range |
| `IP_AUTODETECTION_METHOD` (not set) | `first-found`: the first valid address on the first interface | eth0 is containerlab's management network, not the fabric | `interface=eth1` |

The node address matters twice: BIRD peers from it, and IP-in-IP packets carry it as their outer
source. The pool setting matters only once: calico-node creates the default pool at its first start
if none exists, and the manifest's own comment says that changing the value later has no effect.

```show
title: Calico arrives on w1
text: How one node goes from NotReady to Ready, on the lab's own links.
simulate:
  - caption: Before you start, w1 has no CNI configuration in /etc/cni/net.d, so its kubelet reports the node NotReady.
    ports:
      w1:eth1: {text: NotReady, tone: warn}
      cp:eth1: {text: NotReady, tone: warn}
  - caption: You apply the manifest on cp. The API server stores the DaemonSet, and Kubernetes places one calico-node pod on every node, w1 included.
    send:
      - {from: cp, to: leaf1, label: "calico-node pod for w1", color: "#1c7ed6"}
  - caption: "containerd on w1 needs quay.io/calico/node:v3.33.1. registries.yaml sends the pull to the mirror on reg, port 5000; quay.io itself is never asked."
    send:
      - {path: [w1, leaf1, reg], label: "pull calico/node:v3.33.1", color: "#e8590c"}
      - {path: [reg, leaf1, w1], label: image layers, color: "#c2255c", at: 1.6}
    ports:
      reg:eth1: {text: "mirror :5000", tone: info}
  - caption: The init containers copy the CNI plugins and 10-calico.conflist onto w1. The calico-node container starts Felix, BIRD and confd, with w1's address found on eth1.
    ports:
      w1:eth1: {text: "192.168.1.11 · eth1", tone: info}
  - caption: With a network configuration in place, the runtime reports the network ready, and the kubelet marks w1 Ready. The same happens on cp and w2.
    ports:
      w1:eth1: {text: Ready, tone: ok}
      cp:eth1: {text: Ready, tone: ok}
```

**Predict.** Once Calico runs, how many pod address blocks will exist, and which node will own each?

**Task 1.** Make a copy of the manifest with the two settings changed, apply it, and wait for
calico-node on all three nodes.

```bash on:cp
sed -e 's|# - name: CALICO_IPV4POOL_CIDR|- name: CALICO_IPV4POOL_CIDR|' \
    -e 's|#   value: "192.168.0.0/16"|  value: "10.42.0.0/16"|' /opt/pyite/calico.yaml |
  awk '/^            - name: IP$/ { print "            - name: IP_AUTODETECTION_METHOD"
                                      print "              value: interface=eth1" } { print }' >/root/calico.yaml
grep -n -A1 -E 'name: (CALICO_IPV4POOL_CIDR|IP_AUTODETECTION_METHOD)' /root/calico.yaml
kubectl apply --server-side -f /root/calico.yaml
kubectl -n kube-system rollout status daemonset/calico-node --timeout=240s
```

Read it piece by piece:

| Piece | Does |
|---|---|
| `sed -e 's\|A\|B\|'` (twice) | replaces text A with B on each line: the first uncomments the `- name: CALICO_IPV4POOL_CIDR` line, the second uncomments its value and changes it to `10.42.0.0/16`; `\|` is the separator, so the slashes in the prefix need no escaping |
| `awk '/^            - name: IP$/ {…} { print }'` | prints every line unchanged, and just before the line `- name: IP` (indented 12 spaces, in calico-node's `env:` list) prints two more: the `IP_AUTODETECTION_METHOD` entry with value `interface=eth1`, a regular expression on interface names |
| `>/root/calico.yaml` | writes the edited copy; the original in `/opt/pyite` stays as it was |
| `grep -n -A1 -E '…'` | shows both changed entries with line numbers and the line after each (`-A1`), so you can check the edit before applying |
| `kubectl apply --server-side -f` | creates or updates every object in the file; with `--server-side` the Kubernetes application programming interface (API) server works out the changes (server-side apply) instead of kubectl, and no copy of each object is kept in an annotation |
| `rollout status daemonset/calico-node --timeout=240s` | waits until the DaemonSet's pod is ready on every node, or four minutes pass |

```text
13032:            - name: IP_AUTODETECTION_METHOD
13033-              value: interface=eth1
--
13066:            - name: CALICO_IPV4POOL_CIDR
13067-              value: "10.42.0.0/16"
```

Now look at the result:

```bash on:cp
kubectl get nodes
kubectl -n kube-system get pods -o wide -l k8s-app=calico-node
calicoctl get ippool -o wide
calicoctl get node -o wide
```

`-l k8s-app=calico-node` keeps only pods with that label, the DaemonSet's. `calicoctl` on each node is
a small PYITE wrapper: it runs the real calicoctl from the `calico/calico` image the node has just
pulled, through the node's own containerd, so it works only once Calico is installed.

```text
NAME                READY   STATUS    RESTARTS   AGE   IP             NODE   NOMINATED NODE   READINESS GATES
calico-node-66gbx   1/1     Running   0          32s   192.168.1.11   w1     <none>           <none>
calico-node-c96v4   1/1     Running   0          32s   192.168.1.10   cp     <none>           <none>
calico-node-vjrcs   1/1     Running   0          32s   192.168.2.12   w2     <none>           <none>
```

```text
NAME                  CIDR           NAT    IPIPMODE   VXLANMODE   DISABLED   DISABLEBGPEXPORT   SELECTOR   ASSIGNMENTMODE
default-ipv4-ippool   10.42.0.0/16   true   Always     Never       false      false              all()      Automatic
```

```text
NAME   ASN       IPV4              IPV6
cp     (64512)   192.168.1.10/24
w1     (64512)   192.168.1.11/24
w2     (64512)   192.168.2.12/24
```

### What happened

The three calico-node pods show the nodes' own eth1 addresses: they use the host network, because
they program the host itself. Each node turned `Ready` once `install-cni` wrote its CNI
configuration. The pool `default-ipv4-ippool` is `10.42.0.0/16` with IP-in-IP set to `Always` and
Virtual Extensible LAN (VXLAN) to `Never`, which is what the manifest's `CALICO_IPV4POOL_IPIP` and `CALICO_IPV4POOL_VXLAN`
asked for. `calicoctl get node -o wide` lists every node in AS 64512, Calico's default, with its eth1
address and prefix length (`192.168.1.10/24` for cp): that is the address `interface=eth1` found.

Every image came from reg. The `reg` node is just a registry on the rack 1 LAN, the way a real
air-gapped data center keeps a local copy of what its clusters run.

```quiz
question: "You had forgotten CALICO_IPV4POOL_CIDR, and Calico created its pool from 192.168.0.0/16. What would go wrong first?"
choices:
  - text: "Nothing: pod addresses never leave the node, so the overlap doesn't matter"
    why: "Pod addresses are routed between nodes; a pod address equal to reg's or w2's would be routed to the wrong place."
  - text: "Pods could get addresses that are also the fabric's server LAN addresses, so traffic to those addresses goes to the wrong place"
    correct: true
    why: "A node routes a pod's /32 to the pod's veth, so packets meant for a server on 192.168.1.0/24 or 192.168.2.0/24 could end up at a pod instead."
  - text: "Calico would refuse to install"
    why: "Calico doesn't know your LANs; it creates whatever pool the variable (or its default) names."
```

```quiz
question: "Why must IP_AUTODETECTION_METHOD pick eth1 rather than eth0 on these nodes?"
choices:
  - text: "eth0 is too slow for pod traffic"
    why: "Speed isn't the point; eth0 is a different network altogether."
  - text: "eth0 is containerlab's management network: BIRD would peer from it and tunnels would use it, outside the leaf-spine fabric"
    correct: true
    why: "The node address is BIRD's peering address and the outer source of every IP-in-IP packet, so it must be on the fabric."
  - text: "Calico only works on interfaces named eth1"
    why: "interface= takes any regular expression; eth1 is simply where this lab's fabric is."
```

## Part 2 — Blocks, routes and a pod packet across the racks

**Why.** A pod in rack 1 and a pod in rack 2 must reach each other at their own addresses, yet the
leaves and the spine know nothing about `10.42.0.0/16`. Place one pod in each rack and follow a packet.

**How.** The sending node looks up the destination pod's address, finds the route to the other
node's block through `tunl0`, and the kernel wraps the packet in an outer IPv4 header addressed to
that route's gateway, the other node. At the far end the kernel removes the outer header and routes
the inner packet to the pod's `/32`.

```figure
type: stack
title: Pod a's ping to pod b, on the leaf1–spine1 link
note: "Encapsulation from RFC 2003 §3.1; addresses from one run of this lab."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Outer IPv4, bytes: 20, group: added by w1, highlight: true}
  - {name: Inner IPv4, bytes: 20, group: the pod's own packet}
  - {name: ICMP echo, bytes: 64, group: the pod's own packet}
hops:
  - {at: "a → w1", values: {Inner IPv4: "10.42.190.65 → .80.193", ICMP echo: "request"}, drop: [Outer IPv4]}
  - {at: "w1 → leaf1 → spine1", values: {Outer IPv4: "192.168.1.11 → .2.12, proto 4", Inner IPv4: "10.42.190.65 → .80.193", ICMP echo: "request"}}
  - {at: "w2 → b", values: {Inner IPv4: "10.42.190.65 → .80.193", ICMP echo: "request"}, drop: [Outer IPv4]}
```

The 64 bytes of the echo are busybox `ping`'s default: 56 bytes of data and an 8-byte Internet
Control Message Protocol (ICMP) header.

```show
title: Pod a on w1 pings pod b on w2
text: Simulate steps through one echo request; Live animates the real IP-in-IP packets on the leaf1–spine1 link while you ping (Task 2).
simplifies: One echo request and its reply; ARP and the veth hops inside each node are left out. Pod addresses are from one run.
tables:
  "w1: route for b's address":
    columns: [match, route]
    rows:
      - [10.42.80.192/26, "via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480"]
simulate:
  - caption: Pod a sends its echo request to its default gateway, 169.254.1.1. The host end of its veth answers for that address, so the packet arrives in w1's own routing table.
    ports:
      w1:eth1: {text: "a · 10.42.190.65", tone: info}
  - caption: w1's route for b's block points into tunl0 with w2's address as gateway. The kernel adds an outer IPv4 header, 192.168.1.11 to 192.168.2.12, protocol 4.
    send:
      - path: [w1, leaf1, spine1, leaf2, w2]
        label: "IP-in-IP · proto 4"
        color: "#e8590c"
        pdu: {proto: IPv4 (outer), Source: 192.168.1.11, Destination: 192.168.2.12, Protocol: 4 (IP-in-IP), Inner src: 10.42.190.65, Inner dst: 10.42.80.193}
        tag: [Source, Destination, Protocol]
  - caption: leaf1, spine1 and leaf2 route on the outer header only, toward 192.168.2.0/24, as for any server. w2 strips the outer header and sends the inner packet to b's /32 route.
    ports:
      w2:eth1: {text: "b · 10.42.80.193", tone: ok}
  - caption: b replies. w2 has the mirror-image route for w1's block, so the reply travels back the same way inside an outer header from 192.168.2.12 to 192.168.1.11.
    send:
      - path: [w2, leaf2, spine1, leaf1, w1]
        label: "IP-in-IP reply"
        color: "#c2255c"
live:
  link: spine1:eth1
  filter: ip proto 4
  label: IP-in-IP
  color: "#e8590c"
```

**Predict.** Which addresses will a capture on spine1 see as source and destination: the pods' or the
nodes'?

**Task 2.** Start pod `a` on w1 and pod `b` on w2, then ping b from a.

```bash on:cp
for p in a:w1 b:w2; do
  kubectl run ${p%:*} --image=busybox:1.36.1 --overrides="{\"spec\":{\"nodeName\":\"${p#*:}\"}}" -- sleep infinity
done
kubectl wait --for=condition=Ready pod/a pod/b --timeout=120s
kubectl get pods -o wide
```

| Piece | Does |
|---|---|
| `for p in a:w1 b:w2` | two rounds, each a pod name and a node name joined by `:` |
| `${p%:*}` and `${p#*:}` | shell trimming: the part before the `:` (the pod name) and the part after it (the node name) |
| `kubectl run a --image=busybox:1.36.1` | creates a pod named `a` from busybox, which is already in every node's image store |
| `--overrides='{"spec":{"nodeName":"w1"}}'` | merges this into the pod object: with `nodeName` set, the pod goes straight to that node, with no scheduling |
| `-- sleep infinity` | the command the container runs, so it stays up for you to `exec` into |
| `kubectl wait --for=condition=Ready` | waits until both pods are ready, or two minutes pass |

```text
NAME   READY   STATUS    RESTARTS   AGE   IP             NODE   NOMINATED NODE   READINESS GATES
a      1/1     Running   0          6s    10.42.190.65   w1     <none>           <none>
b      1/1     Running   0          6s    10.42.80.193   w2     <none>           <none>
```

Now the blocks, and w1's routes:

```bash on:cp
kubectl get blockaffinities.crd.projectcalico.org -o custom-columns=NODE:.spec.node,CIDR:.spec.cidr,STATE:.spec.state
calicoctl ipam show --show-blocks
```

`blockaffinities.crd.projectcalico.org` is the Custom Resource Definition (CRD) where Calico records
which node owns which block; `custom-columns` prints three fields of each one. `calicoctl ipam show
--show-blocks` shows the pool and every block with how many of its addresses are in use.

```text
NODE   CIDR              STATE
cp     10.42.242.64/26   confirmed
w1     10.42.190.64/26   confirmed
w2     10.42.80.192/26   confirmed
```

```text
+----------+-----------------+-----------+------------+--------------+--------------+
| GROUPING | CIDR            | IPS TOTAL | IPS IN USE | IPS RESERVED | IPS FREE     |
+----------+-----------------+-----------+------------+--------------+--------------+
| IP Pool  | 10.42.0.0/16    |     65536 |     7 (0%) |       0 (0%) | 65529 (100%) |
| Block    | 10.42.190.64/26 |        64 |     2 (3%) |       0 (0%) |     62 (97%) |
| Block    | 10.42.242.64/26 |        64 |     3 (5%) |       0 (0%) |     61 (95%) |
| Block    | 10.42.80.192/26 |        64 |     2 (3%) |       0 (0%) |     62 (97%) |
+----------+-----------------+-----------+------------+--------------+--------------+
```

```bash on:w1
ip route
ip -d link show tunl0
```

`ip -d` (details) adds the tunnel's type and settings to the usual line.

```text
default via 172.20.20.1 dev eth0
10.42.80.192/26 via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480
blackhole 10.42.190.64/26 proto 80
10.42.190.65 dev caliacd53aa4120 scope link metric 1024
10.42.242.64/26 via 192.168.1.10 dev tunl0 proto 80 onlink mtu 1480
10.255.0.0/24 via 192.168.1.1 dev eth1
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.23
192.168.0.0/16 via 192.168.1.1 dev eth1
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.11
```

```text
2: tunl0@NONE: <NOARP,UP,LOWER_UP> mtu 1480 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
    link/ipip 0.0.0.0 brd 0.0.0.0 promiscuity 0 allmulti 0 minmtu 0 maxmtu 0
    ipip any remote any local any ttl inherit nopmtudisc ...
```

Start a capture on the spine, then ping from a to b in cp's terminal:

```bash on:spine1
tcpdump -ni eth1 -c 4 ip proto 4
```

`-n` prints addresses instead of names, `-i eth1` captures on the link to leaf1, `-c 4` stops after
four packets, and `ip proto 4` keeps only IPv4 packets whose protocol is 4, IP-in-IP.

```bash on:cp
kubectl exec a -- ping -c 2 -W 2 $(kubectl get pod b -o jsonpath='{.status.podIP}')
```

`$(…)` asks the API server for b's address first; `kubectl exec a --` runs `ping` inside pod a, two
echoes (`-c 2`), waiting at most two seconds for each reply (`-W 2`).

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
03:02:09.424695 IP 192.168.1.11 > 192.168.2.12: IP 10.42.190.65 > 10.42.80.193: ICMP echo request, id 7, seq 0, length 64
03:02:09.425066 IP 192.168.2.12 > 192.168.1.11: IP 10.42.80.193 > 10.42.190.65: ICMP echo reply, id 7, seq 0, length 64
03:02:09.925304 IP 192.168.1.11 > 192.168.2.12: IP 10.42.190.65 > 10.42.80.193: ICMP echo request, id 7, seq 1, length 64
03:02:09.925396 IP 192.168.2.12 > 192.168.1.11: IP 10.42.80.193 > 10.42.190.65: ICMP echo reply, id 7, seq 1, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

### What happened

Each node got its own block, `confirmed` in its block affinity: for example cp `10.42.242.64/26`, w1
`10.42.190.64/26` and w2 `10.42.80.192/26` (Calico picks them at random, so yours differ). On w1,
`ip route` shows all three kinds of route: `blackhole 10.42.190.64/26 proto 80` for its own block,
`10.42.190.65 dev caliacd53aa4120` for pod a, and a route per other block through `tunl0`, such as
`10.42.80.192/26 via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480`.

`onlink` tells the kernel to
treat `192.168.2.12` as directly reachable through `tunl0`, although it is two routers away; the
tunnel makes that true. `proto 80` is a number `ip` has no name for: in Calico 3.33 Felix writes the
routes for IP-in-IP pools itself, and stamps them with it.

`ip -d link show tunl0` shows an `ipip` device with MTU 1480: 1500 minus the 20-byte outer header,
which Calico worked out from eth1's MTU.

On spine1 the packets go from `192.168.1.11` to
`192.168.2.12`, and tcpdump prints the inner pod addresses and the ICMP echo after them. The fabric
carried pod traffic it had no route for, because it only ever routed the outer header. That is the
price of an overlay: 20 bytes per packet and a fabric that can't see, filter or count pod traffic.
The next lab tries the other modes.

```quiz
question: "w1 has no pod at 10.42.190.70, an unused address in its own block. A packet for it arrives at w1. What happens?"
choices:
  - text: "w1 sends it out eth1 to its gateway, leaf1"
    why: "w1's own block has a blackhole route, which is more specific than any route toward leaf1."
  - text: "It matches the blackhole for 10.42.190.64/26 and is dropped on w1"
    correct: true
    why: "No /32 exists for that address, so the longest match is the block's blackhole, and the packet goes no further."
  - text: "w1 sends it through tunl0 to the node that owns the address"
    why: "w1 owns that block itself; the tunl0 routes are only for other nodes' blocks."
```

```quiz
question: "A pod on w1 sends a 1480-byte packet to a pod on w2. How big is the packet on the leaf1–spine1 link, counting from the IPv4 header?"
choices:
  - text: "1480 bytes: tunnels don't change the size"
    why: "IP-in-IP adds a whole outer IPv4 header."
  - text: "1500 bytes: the 1480-byte pod packet plus a 20-byte outer IPv4 header"
    correct: true
    why: "That is exactly why Calico sets the pod and tunnel MTU to 1480 on 1500-byte links."
  - text: "1530 bytes: IP-in-IP adds 50 bytes"
    why: "50 bytes is VXLAN's overhead (outer Ethernet, IPv4, UDP and VXLAN headers), not IP-in-IP's."
```

## Summary

- A Kubernetes node stays NotReady until a CNI plugin has written its configuration on it. You installed Calico from one manifest, with every image pulled from a registry inside the lab, and all three nodes became Ready.
- Two of the manifest's defaults would break this fabric: the pool range, which overlaps the server LANs, and the address detection, which would pick containerlab's management interface.
- Calico cuts the IP pool into /26 blocks and gives each node a block when it first needs one, so routing the pods means routing a few blocks.
- Every node has three kinds of Calico route: one per local pod, a blackhole for its own block, and one for each other node's block. The longest match decides between them.
- A pod sends everything to a link-local gateway that the node answers for, so the node routes every packet and there is no bridge between pods.
- With IP-in-IP the node adds an outer IPv4 header of 20 bytes, so the tunnel's MTU is 1480 on 1500-byte links.
- The capture on the spine showed node addresses outside and pod addresses inside. The fabric carried pod traffic it had no route for, and in return it can't filter or count that traffic by pod.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| CNI plugin | the program that gives a pod its interface and address; without one the node stays NotReady | Concepts |
| calico-node | the pod on every node that runs Felix, BIRD and confd | Concepts |
| Registry mirror | the server the container runtime asks for images in place of the public registry | Concepts |
| IP pool | the range Calico hands pod addresses from | Concepts |
| Block | a /26 of 64 addresses cut from the pool and given to one node | Concepts |
| Block affinity | the record that a block belongs to a node | Concepts, Part 2 |
| Blackhole route | a route that drops packets for unused addresses in the node's own block | Concepts, Part 2 |
| Proxy ARP | the host end of a pod's veth answering ARP for the pod's gateway address | Concepts |
| IP-in-IP | the pod's whole packet behind one more IPv4 header, from node to node, with protocol number 4 | Concepts, Part 2 |

## Verify

```console
labctl check calico-fabric-install
```

## Security lens

- Every pod on the node trusts whatever the registry serves under `quay.io/calico/…`. Whoever can
  push to reg changes the code that programs every node. Notice it: compare the image digests the
  nodes run (`crictl images --digests` on a node) with the ones you expect. Stop it: let only the
  build pipeline write to the registry, and pin images by digest in the manifest.
- calico-node is privileged and uses the host network: it rewrites routes and firewall rules on the
  node. Notice it: `kubectl -n kube-system get ds calico-node -o yaml | grep -n privileged`. Stop it:
  only cluster administrators may change objects in `kube-system`.
- IP-in-IP is not encrypted or authenticated. Any host on the fabric that can send protocol 4 to a
  node can hand it a packet with a forged pod source address. Notice it: `tcpdump -ni eth1 ip proto
  4` on a node, and look for outer sources that aren't cluster nodes. Stop it: filter protocol 4 at
  the leaves to node addresses only, or encrypt node-to-node traffic.

## Further consideration

1. Calico gave each node one `/26`. What happens on a node that runs more than 64 pods, and what do
   the other nodes' routes look like then?
2. The fabric carries all pod traffic without knowing a single pod address. What does an operator
   lose when a pod-to-pod problem must be found from the leaves and the spine?

## Reference

- [Calico: component architecture](https://docs.tigera.io/calico/latest/reference/architecture/overview): Felix, BIRD, confd, the CNI and IPAM plugins (Concepts)
- [Calico: configure calico/node](https://docs.tigera.io/calico/latest/reference/configure-calico-node): `CALICO_IPV4POOL_CIDR` and its default, `CALICO_IPV4POOL_IPIP` and `_VXLAN`, `CALICO_IPV4POOL_BLOCK_SIZE` 26, `IP_AUTODETECTION_METHOD` (`first-found`, `interface=`) (Part 1)
- [Calico v3.33.1 manifest](https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/calico.yaml): the three images, the init containers, `CALICO_IPV4POOL_IPIP "Always"`, the commented `192.168.0.0/16` and its "no effect" comment, `ebpf-bootstrap` mounting `/sys/fs` with `Bidirectional` propagation, `k8s-app: calico-node` (Concepts, Part 1, Going deeper)
- [Calico: change IP pool block size](https://docs.tigera.io/calico/latest/networking/ipam/change-block-size): the default `/26` block of 64 addresses (Concepts)
- [Calico: BlockAffinity resource](https://docs.tigera.io/calico/latest/reference/resources/blockaffinity): a node's affinity to a block and its `confirmed` state (Part 2)
- [Calico: IP pool resource](https://docs.tigera.io/calico/latest/reference/resources/ippool): `ipipMode`, `vxlanMode`, `blockSize` (Part 1)
- [Calico: FelixConfiguration](https://docs.tigera.io/calico/latest/reference/resources/felixconfig): `programClusterRoutes` default `EnabledIPIPOnly`, MTU auto-detection (Part 2)
- [Calico: configure MTU](https://docs.tigera.io/calico/latest/networking/configuring/mtu): IP-in-IP's 20-byte header, 1480 on 1500-byte links, auto-detection (Concepts, Part 2)
- [Calico: frequently asked questions](https://docs.tigera.io/calico/latest/reference/faq): the `169.254.1.1` gateway and proxy ARP, a `/32` per pod (Concepts)
- [Calico: troubleshooting commands](https://docs.tigera.io/calico/latest/operations/troubleshoot/commands): blackhole and `tunl0 … onlink` routes on a node (Concepts)
- [k3s: basic network options](https://docs.k3s.io/networking/basic-network-options): `--flannel-backend=none` and `--disable-network-policy` for your own CNI plugin (Concepts)
- [k3s: private registry configuration](https://docs.k3s.io/installation/private-registry): `registries.yaml` mirrors and endpoints, the default endpoint fallback and turning it off (Concepts)
- [Kubernetes: mount propagation](https://kubernetes.io/docs/concepts/storage/volumes/#mount-propagation): `Bidirectional` and shared mounts (Going deeper)
- [Kubernetes: server-side apply](https://kubernetes.io/docs/reference/using-api/server-side-apply/): `kubectl apply --server-side` (Part 1)
- [RFC 2003 §3.1](https://www.rfc-editor.org/rfc/rfc2003.html#section-3.1): the outer IPv4 header, protocol number 4 (Concepts, Part 2)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `blackhole` and `onlink` routes (Part 2)
- [Kubernetes: Services, Load Balancing, and Networking](https://kubernetes.io/docs/concepts/services-networking/), the Kubernetes network model: older container systems' links and port mapping, pods treated much like VMs or physical hosts, CNI plugins as the pod network implementation (Introduction)
- [Calico: get started with IP address management](https://docs.tigera.io/calico/latest/networking/ipam/get-started-ip-addresses): blocks aggregate a node's pod addresses and reduce the routing table (Concepts)
- [Calico FAQ: why does my container have a route to 169.254.1.1?](https://docs.tigera.io/calico/latest/reference/faq): the link-local address saves addresses and configuration; explicit routes as in WAN networking (Concepts)
- [RFC 2003 §1–2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2), Perkins, October 1996: encapsulation to reach an intermediate destination, motivated by Mobile IP (Concepts)
- [Project Calico on GitHub](https://github.com/projectcalico/calico), the project's README: Calico Open Source as, in the project's words, the most widely adopted solution for container networking and security, on 8M+ nodes daily across 166 countries (Introduction).
- [Microsoft Learn: secure traffic between pods by using network policies in Azure Kubernetes Service](https://learn.microsoft.com/en-us/azure/aks/use-network-policies): Calico as a network policy engine, `--network-policy calico` (Introduction).
