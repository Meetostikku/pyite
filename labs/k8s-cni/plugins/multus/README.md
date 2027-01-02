# Give a pod two networks with Multus

## Introduction

**What Multus is.** A pod normally has one network, `eth0`, because by default containerd runs only one Container Network Interface (CNI) configuration for it, the first file in its configuration folder (`cni-primer`). Multus is a *meta* plugin: a CNI plugin whose job is to run other CNI configurations. It runs the cluster network for `eth0` as containerd would have, and then any extra networks the pod asks for, each described in a Kubernetes custom resource, a NetworkAttachmentDefinition (NAD), and named in an annotation on the pod.

**Why this shape.** The NAD and the annotation are not Multus's private format. Multus follows the
"Kubernetes Network Custom Resource Definition De-facto Standard", put forward by the Kubernetes
Network Plumbing Working Group as a common way to describe a pod's extra network attachments
([Multus CNI README, How it works](https://github.com/k8snetworkplumbingwg/multus-cni#how-it-works)).
What that buys: the body of a NAD is an ordinary CNI configuration, so a plugin you could list in
the node's configuration folder can serve as a pod's second network, written in the format you
already know.

**Where this lab fits.** This is the last of four labs in the `cni-plugins` series of the CNI module. It puts Multus in front of the chain you built in `cni-plugins-chaining`, and gives a pod a second interface on a storage network. Later, `cni-flannel-backends-whereabouts` takes the same idea to a cluster of several nodes.

## Before you start

- `cni-plugins-chaining`: n1's network `pyite` is the chain pyite-cni, tuning, portmap and
  bandwidth, at `cniVersion` 1.1.0, and new pods get a maximum transmission unit (MTU) of 9000.
- `cni-primer`: meta plugins, the kind that call other plugins. This lab explains again what it uses.
- How a host picks a route: the longest matching prefix wins, and the default route is used last.

## Scenario

The database team wants pod `db` on the storage local area network (LAN), `192.168.30.0/24`,
where the storage array (played by `lab`) lives, without its traffic going through n1's routing or
the cluster network. A pod normally has one network, `eth0`. In this lab you put Multus in front of
`pyite` so a pod can ask for more, and give `db` a second interface, `net1`, directly on the
storage LAN.

| Node | Role | Address | Where |
|---|---|---|---|
| `n1` | k3s node; eth2 is the parent of the pods' storage interfaces and has no address of its own | `192.168.10.10/24` eth1 (cluster LAN); eth2 storage LAN | lab eth1, lab eth2 |
| `lab` | the storage side: answers on the storage LAN; web page on port 8000; in Parts 3 and 4 also the storage LAN's router (a client network, `192.168.40.1`) and its Dynamic Host Configuration Protocol (DHCP) server | `192.168.10.20/24` eth1, `192.168.30.20/24` eth2 | n1 eth1, n1 eth2 |

Pods' `eth0` addresses come from `10.42.0.0/24` (pyite-cni); their `net1` addresses from
`192.168.30.100`–`192.168.30.119` (host-local), `192.168.30.120`–`139` for Part 3's sbr network, and
`192.168.30.150`–`159` from dnsmasq, a small DHCP server program, in Part 4.

## Concepts for this lab

**containerd calls one network.** containerd reads the configuration files in `/etc/cni/net.d`,
sorts their names, and by default uses only the first (its setting `max_conf_num` is 1). That is
why you named your list `10-pyite.conflist`, and why a file called `00-multus.conf` takes over:
`00` sorts before `10`. The old file stays, but containerd no longer runs it directly.

**A meta plugin calls other plugins.** Multus is a Container Network Interface (CNI) plugin whose
job is to run other CNI configurations. Its *delegates* are the cluster network: Multus runs them
for `eth0` exactly as containerd did, and the pod's address is theirs. Then it looks at the pod
for more. Think of a general contractor: you hire one firm, and it brings in the electrician and
the plumber the house needs.

**Where the extra networks are written down.** Kubernetes has no field for "a second network".
Multus uses a custom resource, a NetworkAttachmentDefinition (NAD), whose `spec.config` is a CNI
configuration, and a pod annotation, `k8s.v1.cni.cncf.io/networks`, that lists NADs by name. To read
them, Multus needs the Kubernetes Application Programming Interface (API): containerd passes the
pod's name and namespace in `CNI_ARGS` (`K8S_POD_NAMESPACE`, `K8S_POD_NAME`), and Multus asks the
API server about that pod with the kubeconfig in its configuration, the file that says where the API
server is and which credentials to use.

**Thin and thick.** The thin plugin, used here, is a single binary in `/opt/cni/bin` that does all
of this itself each time containerd runs it. The thick plugin, introduced in Multus 4.0 and the one the project recommends, splits
it into a small shim that containerd runs and a daemon on every node that does the work.

The
project names what each gains: the daemon supports features the thin plugin lacks, such as metrics,
and the project recommends the thick plugin in most environments, with the thin one for a
resource-constrained environment ([Multus CNI README, Thin Plugin v.s Thick Plugin](https://github.com/k8snetworkplumbingwg/multus-cni#thin-plugin-vs-thick-plugin)).

**macvlan.** The `macvlan` plugin creates a child interface of a physical interface (the
*master*, here n1's `eth2`) with its own Media Access Control (MAC) address, and moves it into the
pod. In `bridge` mode, the default, the children of one master also reach each other directly, without going out through the physical interface.
The pod's frames leave on `eth2` with the pod's own MAC and Internet Protocol (IP) address, so to
`lab` the pod looks like one more machine plugged into the storage LAN. n1 doesn't route that
traffic.

## Part 1 — Multus in front of pyite

**Why.** To give a pod a second network, something must run a second configuration for it. Only one
configuration is ever run by containerd, so that one has to be the thing that runs the others.

**How.** `00-multus.conf` is one plugin configuration, not a list, of `type` `multus`. Version
1.0.0 of the specification removed such single-plugin files, so why does it still work? containerd's
library reads a `.conf` file and turns it into a list of one plugin before it runs anything, so
Multus is run exactly like a list's first plugin. The Multus project's own examples use this form,
so this lab does too.

| Field | Value | Meaning |
|---|---|---|
| `cniVersion` | `1.1.0` | the specification version; 1.1.0, so containerd keeps sending `STATUS` |
| `name` | `multus-cni-network` | this network's name |
| `type` | `multus` | the thin plugin, `/opt/cni/bin/multus` |
| `kubeconfig` | `/etc/rancher/k3s/k3s.yaml` | how Multus reaches the API server to read the pod's annotation and the NADs; required when NADs are used |
| `cniDir` | `/var/lib/cni/multus` | Multus's own data folder: what it ran for each pod, so `DEL` can undo it |
| `binDir` | `/opt/cni/bin` | where the plugins it runs are |
| `capabilities` | `portMappings`, `bandwidth` | containerd adds a pod's `runtimeConfig` only for capabilities the file it runs declares; Multus passes them on to the cluster network, so hostPorts and bandwidth limits keep working |
| `delegates` | the whole `pyite` list | the cluster network: run for every pod, gives `eth0` and the pod's address |

Multus also answers `STATUS`: it runs `STATUS` on its first delegate, the `pyite` list, and fails
if that fails. So pyite-cni's `STATUS` lines carry on.

The custom resource definition (CRD) in `/opt/pyite/multus-crd.yaml` teaches the API server the
new kind, `NetworkAttachmentDefinition`, so NADs can be created at all.

```show
title: A pod with no extra networks, through Multus
text: What happens when containerd makes pod plain's sandbox with 00-multus.conf in place.
simplifies: The kubelet, the namespace's creation and the four plugins inside the pyite list are each folded into one step.
scene:
  type: ladder
  parties: [{ctrd: containerd (n1)}, {multus: multus (thin)}, {api: API server (n1)}, {pyite: pyite list}]
  from: "cni-plugins-multus, multus/solution/task1/n1.sh and the Multus docs"
simulate:
  - caption: containerd sorts the files in /etc/cni/net.d and uses only the first, 00-multus.conf. It runs multus with ADD, eth0, and the pod's name and namespace in CNI_ARGS.
    send:
      - {from: ctrd, to: multus, label: "ADD eth0, CNI_ARGS K8S_POD_NAME=plain", pdu: {proto: CNI ADD, CNI_IFNAME: eth0, K8S_POD_NAME: plain, pod namespace: default}}
  - caption: multus runs its delegate, the pyite list, for eth0. pyite-cni, tuning, portmap and bandwidth run in order, exactly as before.
    send:
      - {from: multus, to: pyite, label: "ADD eth0 (delegate)"}
      - {from: pyite, to: multus, label: "result: 10.42.0.17/32", at: 0.6}
  - caption: With n1's kubeconfig, multus asks the API server for pod plain. Its annotations have no k8s.v1.cni.cncf.io/networks, so there is nothing more to attach.
    send:
      - {from: multus, to: api, label: "GET pod default/plain"}
      - {from: api, to: multus, label: "no networks annotation", at: 0.6}
  - caption: multus writes the network-status annotation on the pod, one entry, the default network, and returns the delegate's result to containerd as its own.
    send:
      - {from: multus, to: api, label: "network-status: [pyite, default]"}
      - {from: multus, to: ctrd, label: "result: 10.42.0.17/32", at: 0.6}
    mark: {multus: {text: "eth0 only", tone: ok}}
```

**Predict.** After `00-multus.conf` appears, which file in `/etc/cni/net.d` does containerd run for
the next pod, and does pyite-cni still run?

**Task 1.** Install the NetworkAttachmentDefinition CRD, write `/etc/cni/net.d/00-multus.conf` with
the pyite list as its one delegate, and create pod `plain`.

```bash on:n1
kubectl apply -f /opt/pyite/multus-crd.yaml >/dev/null
cat >/etc/cni/net.d/00-multus.conf <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "multus-cni-network",
  "type": "multus",
  "kubeconfig": "/etc/rancher/k3s/k3s.yaml",
  "cniDir": "/var/lib/cni/multus",
  "binDir": "/opt/cni/bin",
  "capabilities": {"portMappings": true, "bandwidth": true},
  "delegates": [
    {
      "cniVersion": "1.1.0",
      "name": "pyite",
      "plugins": [
        {"type": "pyite-cni", "subnet": "10.42.0.0/24", "mtu": 9000},
        {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}},
        {"type": "portmap", "capabilities": {"portMappings": true}},
        {"type": "bandwidth", "capabilities": {"bandwidth": true}}
      ]
    }
  ]
}
JSON
for _ in $(seq 1 30); do kubectl get crd network-attachment-definitions.k8s.cni.cncf.io >/dev/null 2>&1 && break; sleep 1; done
kubectl run plain --image=busybox:1.36.1 --restart=Never -- sleep infinity >/dev/null
kubectl wait --for=condition=Ready pod/plain --timeout=90s >/dev/null
```

The `for` loop waits up to 30 seconds until the API server lists the new CRD. Then look:

```bash on:n1
ls /etc/cni/net.d
kubectl get pod plain -o wide
kubectl get pod plain -o jsonpath='{.metadata.annotations.k8s\.v1\.cni\.cncf\.io/network-status}'; echo
grep -v ' STATUS ' /var/log/pyite-cni.log | tail -n 2
grep ' STATUS ' /var/log/pyite-cni.log | tail -n 1
```

In the `jsonpath`, the dots inside the annotation's name are escaped with `\.` so they aren't read
as path separators.

`ls /etc/cni/net.d` and `kubectl get pod plain -o wide`:

```text
00-multus.conf
10-pyite.conflist
NAME    READY   STATUS    RESTARTS   AGE     IP           NODE   NOMINATED NODE   READINESS GATES
plain   1/1     Running   0          4m51s   10.42.0.17   n1     <none>           <none>
```

The `network-status` annotation, the last two lines of pyite-cni's log without `STATUS`, and its
last `STATUS` line:

```text
[{
    "name": "pyite",
    "interface": "eth0",
    "ips": [
        "10.42.0.17"
    ],
    "mac": "da:4a:6c:8b:b0:33",
    "default": true,
    "dns": {},
    "gateway": [
        "169.254.1.1"
    ]
}]
03:07:22 ADD ddb3b6fa41b6fd6faee066dbcf54e7168ca2d489e5dfe8c6285d202dc4f8bf75 default/jumbo 10.42.0.16 on cniddb3b6fa41b
03:07:30 ADD 2eb3543310ea70f2354dfffff8f22e383e47959bcbd5331ecea52c83508da9a8 default/plain 10.42.0.17 on cni2eb3543310e
03:10:33 STATUS - - ready, 8 of 241 addresses in use
```

### What happened

`00-multus.conf` is listed first, and `plain` still got an address from `10.42.0.0/24`: the last
`ADD` line in pyite-cni's log is plain's, `default/plain` with that address, now run by Multus
instead of containerd. The newest `STATUS` line is recent too: containerd asks Multus, and Multus
asks the `pyite` list. The `network-status` annotation lists one network, `pyite`, on `eth0`,
marked `default`, with the pod's address, its MAC address and the gateway `169.254.1.1`.
Multus wrote it through the API, which is why it needed a kubeconfig. Pods created before the
change keep the network their own `ADD` built.

```quiz
question: "You rename 00-multus.conf to 20-multus.conf. What does containerd run for the next pod?"
choices:
  - text: "Both files, Multus first because it is a meta plugin"
    why: "containerd uses only the first file by name, whatever kind of plugin it names."
  - text: "Only 10-pyite.conflist, because it now sorts first, so the pod gets no extra networks"
    correct: true
    why: "Names are sorted and only the first is loaded; 10 sorts before 20."
  - text: "Only Multus, because containerd remembers the last meta plugin it loaded"
    why: "containerd reloads the folder when it changes and picks by name again."
```

## Part 2 — A storage network as a NetworkAttachmentDefinition

**Why.** Storage traffic is heavy, and storage arrays often sit on a LAN of their own. Sending it
through the cluster network means through n1's routing and every chained plugin; giving `db` an
interface directly on that LAN keeps it apart.

**How.** The NAD's name, `storage`, is what a pod's annotation asks for. Its `spec.config` is an
ordinary CNI configuration, which Multus runs with `CNI_IFNAME=net1`:

| Field in `spec.config` | Value | Meaning |
|---|---|---|
| `cniVersion` | `1.1.0` | the specification version |
| `name` | `storage` | the network's name; host-local keeps its leases in `/var/lib/cni/networks/storage` |
| `type` | `macvlan` | the plugin to run |
| `master` | `eth2` | n1's interface the child is made on (the default is the interface of the default route) |
| `mode` | `bridge` | children of `eth2` can also reach each other directly (the default) |
| `ipam.type` | `host-local` | addresses from a range, as in `cni-plugins-by-hand` |
| `ipam.ranges` | subnet `192.168.30.0/24`, `rangeStart` `.100`, `rangeEnd` `.119` | only 20 addresses, so pods can't take `lab`'s `.20` or anyone else's |

No `routes`: `lab` is in `net1`'s own subnet, so the connected route is enough, and the pod's
default route stays on `eth0`.

```show
title: db's two interfaces
text: Pod db after Task 2, and the two ways its packets leave.
simplifies: The ARP exchange before the first ping, n1's other pods and the pyite chain's tuning, portmap and bandwidth are left out.
stage:
  nodes:
    db: {at: [60, 140], kind: host, label: pod db}
    n1: {at: [300, 40], kind: router, label: "n1, routes eth0"}
    eth2: {at: [300, 240], kind: switch, label: "n1 eth2, macvlan bridge"}
    lab: {at: [540, 140], kind: server, label: "lab, .10.20 and .30.20"}
  links:
    - {db-n1: "eth0 veth"}
    - {db-eth2: net1}
    - {n1-lab: cluster LAN}
    - {eth2-lab: storage LAN}
start:
  ports:
    db:n1: {text: "eth0", tone: info}
simulate:
  - caption: Multus runs the pyite list for eth0, as for every pod. db's eth0 is a veth to n1 with a /32, 10.42.0.18, and MTU 9000.
    ports: {db:n1: {text: "eth0 10.42.0.18/32", tone: ok}}
  - caption: db's annotation asks for storage. Multus reads the NAD and runs macvlan with CNI_IFNAME net1. macvlan makes a child of n1's eth2 with its own MAC and moves it into db as net1.
    ports: {db:eth2: {text: "net1 · own MAC", tone: ok}}
  - caption: host-local gives net1 the first free address from .100 to .119, 192.168.30.100. Multus adds a second entry to the network-status annotation.
    ports: {db:eth2: {text: "net1 192.168.30.100/24", tone: ok}}
  - caption: A ping to 192.168.30.20 matches net1's connected subnet. It leaves through eth2 with db's own MAC and address, straight onto the storage LAN; n1's routing never sees it.
    send:
      - {path: [db, eth2, lab], label: "ICMP echo → .30.20", color: "#e8590c"}
  - caption: lab answers to the MAC of db's net1 on the storage LAN. Anything else, such as a Service or another pod, still goes out of eth0 to n1.
    send:
      - {path: [lab, eth2, db], label: "ICMP reply", color: "#c2255c"}
```

**Predict.** `lab` will see `db`'s ping on its `eth2`. Which source MAC address will the frames
have: n1's `eth2`, or one `lab` has never seen before?

**Task 2.** Create NetworkAttachmentDefinition `storage` (macvlan on `eth2`, host-local
`192.168.30.100`–`119`), and pod `db` with the annotation `k8s.v1.cni.cncf.io/networks: storage`.

```bash on:n1
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: storage}
spec:
  config: |
    {
      "cniVersion": "1.1.0",
      "name": "storage",
      "type": "macvlan",
      "master": "eth2",
      "mode": "bridge",
      "ipam": {"type": "host-local", "ranges": [[{"subnet": "192.168.30.0/24", "rangeStart": "192.168.30.100", "rangeEnd": "192.168.30.119"}]]}
    }
---
apiVersion: v1
kind: Pod
metadata:
  name: db
  annotations: {k8s.v1.cni.cncf.io/networks: storage}
spec:
  containers:
    - {name: db, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/db --timeout=90s >/dev/null
```

`config: |` keeps the JavaScript Object Notation (JSON) as one string, exactly as Multus hands it to the plugin. The annotation
value is a comma-separated list; `storage@data` would name the interface `data` instead of `net1`,
and `otherns/storage` would take the NAD from another namespace. Now look at db and the LAN:

```bash on:n1
kubectl exec db -- ip addr
kubectl exec db -- ip route
kubectl exec db -- ping -c 2 -W 2 192.168.30.20
kubectl get pod db -o jsonpath='{.metadata.annotations.k8s\.v1\.cni\.cncf\.io/network-status}'; echo
```

`ip addr` and `ip route` inside `db`:

```text
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
    inet 127.0.0.1/8 scope host lo
       valid_lft forever preferred_lft forever
    inet6 ::1/128 scope host 
       valid_lft forever preferred_lft forever
2: net1@if39758: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9500 qdisc noqueue qlen 1000
    link/ether be:65:4b:94:37:b7 brd ff:ff:ff:ff:ff:ff
    inet 192.168.30.100/24 brd 192.168.30.255 scope global net1
       valid_lft forever preferred_lft forever
    inet6 fe80::bc65:4bff:fe94:37b7/64 scope link 
       valid_lft forever preferred_lft forever
22: eth0@if23: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9000 qdisc noqueue qlen 1000
    link/ether 56:6a:cf:23:61:d7 brd ff:ff:ff:ff:ff:ff
    inet 10.42.0.18/32 scope global eth0
       valid_lft forever preferred_lft forever
    inet6 fe80::546a:cfff:fe23:61d7/64 scope link 
       valid_lft forever preferred_lft forever
default via 169.254.1.1 dev eth0 
169.254.1.1 dev eth0 scope link 
192.168.30.0/24 dev net1 scope link  src 192.168.30.100 
```

db's `network-status` annotation:

```text
[{
    "name": "pyite",
    "interface": "eth0",
    "ips": [
        "10.42.0.18"
    ],
    "mac": "56:6a:cf:23:61:d7",
    "default": true,
    "dns": {},
    "gateway": [
        "169.254.1.1"
    ]
},{
    "name": "default/storage",
    "interface": "net1",
    "ips": [
        "192.168.30.100"
    ],
    "mac": "be:65:4b:94:37:b7",
    "dns": {}
}]
```

```bash on:lab
ip neigh show dev eth2
```

```text
192.168.30.100 lladdr be:65:4b:94:37:b7 REACHABLE 
fe80::bc65:4bff:fe94:37b7 lladdr be:65:4b:94:37:b7 STALE 
fe80::a8c1:abff:fe09:e50d lladdr aa:c1:ab:09:e5:0d STALE 
```

### What happened

`db` has `eth0` from pyite, a `/32` from `10.42.0.0/24`, and `net1` with the first address of the
storage range, `192.168.30.100/24`, and its routes say why each is used: the default route on
`eth0`, the storage subnet `192.168.30.0/24` connected on `net1`. The ping to `lab` went out of
`net1`.

On `lab`, the neighbor entry for `192.168.30.100` has `net1`'s own MAC address, which
belongs to no interface on n1's side: macvlan's child, carried by `eth2` but owned by the pod. (A
`DELAY` or `STALE` state only says how recently `lab` confirmed the entry.)

`network-status` now has
two entries: `pyite` on `eth0`, marked `default`, and `default/storage` on interface `net1` with
`192.168.30.100` and the same MAC.

The two interfaces also have different MTUs. `eth0` has 9000, from pyite-cni's `mtu` in the
delegate. `net1` has 9500, though nothing asked for it: a macvlan child takes its master's MTU
unless the configuration sets `mtu`, and may never be larger. n1's `eth2` has containerlab's
default, 9500, and so does `lab`'s end, so the storage LAN carries 9500-byte packets from `db`
directly; each path has its own limit.

```quiz
question: "Pod db sends to 192.168.30.20. Which interface does it use, and why?"
choices:
  - text: "eth0, because the default route always wins"
    why: "The default route is only used when nothing more specific matches."
  - text: "net1, because 192.168.30.0/24 is net1's connected subnet, a longer match than the default route"
    correct: true
    why: "The kernel picks the longest matching prefix, and net1's /24 contains lab's .20."
  - text: "Both, because Multus duplicates traffic on every network"
    why: "Multus only builds the interfaces; the pod's own routing table chooses one."
```

```quiz
question: "Why does db's net1 have MTU 9500 while its eth0 has 9000?"
choices:
  - text: "macvlan copies the MTU of its master, n1's eth2 (9500), because the NAD sets none; eth0's 9000 comes from pyite-cni's mtu"
    correct: true
    why: "Each interface's MTU comes from the plugin that made it; a macvlan child starts at its master's MTU and can't exceed it."
  - text: "Multus adds 500 bytes to every extra network"
    why: "Multus sets no MTU; it only runs the NAD's plugin."
  - text: "host-local picks the MTU along with the address"
    why: "IPAM plugins hand out addresses and routes, not interface settings."
```

<details class="deeper"><summary>Going deeper: DEL, the cache, and the thick plugin</summary>

**DEL through Multus.** When a pod is deleted, containerd runs `DEL` on `00-multus.conf`, and Multus runs `DEL` for the networks it attached, the extra ones as well as the delegate. Its `cniDir` is the data folder it keeps for this.

**Default networks for everyone.** `defaultNetworks` in Multus's configuration attaches NADs to every pod without an annotation; `clusterNetwork` names the cluster network by NAD or file instead of inlining `delegates`.

**Thick plugin.** In the thick deployment containerd runs `multus-shim`, which hands the request to `multus-daemon`, an agent on every node. The daemon reads the pod from the API itself and can export metrics, at the cost of a long-running process per node.

**Isolation.** `namespaceIsolation: true` lets a pod use NADs only from its own namespace (and `default`); without it, the annotation `otherns/storage` reaches across namespaces.

</details>

## Part 3 — An answer that goes back the way it came: sbr

**Why.** Storage clients don't always sit on the storage LAN. A backup server on another network
reaches `db` through the storage LAN's router, and `db` must answer the same way. But a pod with two
interfaces has one routing table, and its only default route is `eth0`. A reply to a client off the
storage subnet leaves through `eth0` and n1, a different path from the request's: an asymmetric
path. Any router or firewall that checks where a packet came from (reverse-path filtering, or a
stateful firewall that only saw one direction) drops it.

**How.** First set the stage and watch it fail with `db`. `lab` plays the storage LAN's router and,
behind it, a client network, `192.168.40.0/24`; n1 reaches that network through `lab` on the cluster
LAN, as it would any network behind a router.

Then give a new pod a storage interface whose configuration list chains **sbr** (source-based
routing) after macvlan. sbr is a chained plugin that takes the interface, its address and its
gateway from the result before it, and then:

1. makes a routing table of its own (numbered from 100);
2. moves the interface's routes into it;
3. adds a default route via the gateway there;
4. adds a rule: packets *from* that interface's address use that table.

Nothing in
`db2`'s main table changes; only its storage address answers through `net1`.

```show
title: A reply from db, and one from db2
text: lab sends from its client network (192.168.40.1) to each pod's storage address. Step through the two replies.
simplifies: ARP and the requests' own path (lab eth2 to the pod's net1, the same for both pods) are shown once; n1's other pods and the chained cluster plugins are left out.
stage:
  nodes:
    db: {at: [60, 140], kind: host, label: "pod db / db2"}
    n1: {at: [300, 40], kind: router, label: "n1, routes eth0"}
    eth2: {at: [300, 240], kind: switch, label: "n1 eth2, macvlan bridge"}
    lab: {at: [540, 140], kind: router, label: "lab, router + client"}
  links:
    - {db-n1: "eth0 veth"}
    - {db-eth2: net1}
    - {n1-lab: cluster LAN}
    - {eth2-lab: storage LAN}
start:
  ports:
    lab:eth2: {text: "rp_filter strict", tone: warn}
simulate:
  - caption: "lab sends an echo request from 192.168.40.1 to db's 192.168.30.100. It leaves lab's eth2 and reaches db's net1 on the storage LAN."
    send:
      - {path: [lab, eth2, db], label: "ICMP 40.1 → 30.100", color: "#e8590c"}
  - caption: "db's reply to 192.168.40.1 matches only its default route, via eth0, toward n1: a different path from the request's. A capture on lab's eth1 sees nothing come back; the ping fails."
    send:
      - {path: [db, n1], label: "reply 30.100 → 40.1", color: "#c2255c", drop: "never back at lab"}
  - caption: "Even if it reached lab's eth1, lab sends to 192.168.30.100 out of eth2, not eth1: with strict reverse-path filtering, a packet that arrives on the 'wrong' interface is dropped there too."
  - caption: "db2's net1 was set up with sbr: a rule 'from db2's storage address, use table 100', and in table 100 a default route via 192.168.30.20 on net1. Its reply goes back on the storage LAN, the way the request came."
    ports: {lab:eth2: {text: "rp_filter strict · ok", tone: ok}}
    send:
      - {path: [lab, eth2, db], label: "ICMP 40.1 → 30.120", color: "#e8590c"}
      - {path: [db, eth2, lab], label: "reply via net1", color: "#c2255c", at: 1.6}
```

Set the stage. On `lab`, a dummy interface holds the client network's address, and strict
reverse-path filtering is on; on `n1`, a route to the client network via `lab`:

```bash on:lab
ip link add client type dummy 2>/dev/null; ip addr replace 192.168.40.1/32 dev client; ip link set client up
sysctl -w net.ipv4.conf.all.rp_filter=1
```

```bash on:n1
ip route replace 192.168.40.0/24 via 192.168.10.20
```

| Command | What it does |
|---|---|
| `ip link add client type dummy` | a dummy interface: an interface with no wire, a place for a local address |
| `ip addr replace 192.168.40.1/32 dev client` | the client network's address, on `lab` itself |
| `sysctl -w net.ipv4.conf.all.rp_filter=1` | strict reverse-path filtering: drop a packet if the route back to its source isn't the interface it came in on |
| `ip route replace 192.168.40.0/24 via 192.168.10.20` | n1 sends the client network's traffic to `lab` on the cluster LAN |

Now ping `db`'s storage address from the client address, and capture `lab`'s cluster LAN side:

```bash on:lab
timeout 10 tcpdump -ni eth1 -c 2 icmp &
sleep 1
ping -c 2 -W 2 -I 192.168.40.1 192.168.30.100
wait
```

`ping -I 192.168.40.1` sends from that source address; `tcpdump -i eth1 -c 2 icmp` prints the first
two Internet Control Message Protocol (ICMP) packets seen on `eth1`. From one run:

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
0 packets captured
0 packets received by filter
0 packets dropped by kernel
PING 192.168.30.100 (192.168.30.100) from 192.168.40.1 : 56(84) bytes of data.

--- 192.168.30.100 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1028ms
```

And the route `db` uses for its reply:

```text
192.168.40.1 via 169.254.1.1 dev eth0  src 10.42.0.18 
```

**Predict.** `db2` will have the same `net1` subnet, and the same single default route via `eth0`
in its main table. Which of its routes will its reply to `192.168.40.1` use?

**Task 3.** Create NetworkAttachmentDefinition `storage-sbr`: a configuration list of macvlan on
`eth2` (host-local `192.168.30.120`–`139`, gateway `192.168.30.20`) followed by sbr. Then create pod
`db2` with it, and ping `db2` from the client address on `lab`.

```bash on:n1
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: storage-sbr}
spec:
  config: |
    {
      "cniVersion": "1.1.0",
      "name": "storage-sbr",
      "plugins": [
        {"type": "macvlan", "master": "eth2", "mode": "bridge",
         "ipam": {"type": "host-local", "ranges": [[{"subnet": "192.168.30.0/24", "rangeStart": "192.168.30.120",
                  "rangeEnd": "192.168.30.139", "gateway": "192.168.30.20"}]]}},
        {"type": "sbr"}
      ]
    }
---
apiVersion: v1
kind: Pod
metadata:
  name: db2
  annotations: {k8s.v1.cni.cncf.io/networks: storage-sbr}
spec:
  containers:
    - {name: db2, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/db2 --timeout=90s >/dev/null
kubectl exec db2 -- ip -4 -o addr show net1
kubectl exec db2 -- ip rule
kubectl exec db2 -- ip route show table 100
kubectl exec db2 -- ip route get 192.168.40.1 from 192.168.30.120
```

The NAD's `config` is now a list, with `plugins` instead of one `type`, so Multus runs macvlan and
then sbr with macvlan's result. `gateway` in the range is the address host-local reports as the
interface's gateway; with no `routes`, nothing uses it in the main table, and sbr puts it in its
own. `ip rule` lists the policy rules the kernel tries in order, `ip route show table 100` one
table, and `ip route get … from …` the route for a packet with that source.

```text
2: net1    inet 192.168.30.120/24 brd 192.168.30.255 scope global net1\       valid_lft forever preferred_lft forever
0:	from all lookup local 
32765:	from 192.168.30.120 lookup 100 
32766:	from all lookup main 
32767:	from all lookup default 
default via 192.168.30.20 dev net1 
192.168.30.0/24 dev net1 scope link  src 192.168.30.120 
192.168.40.1 from 192.168.30.120 via 192.168.30.20 dev net1 
```

```bash on:lab
ping -c 2 -W 2 -I 192.168.40.1 192.168.30.120
```

```text
PING 192.168.30.120 (192.168.30.120) from 192.168.40.1 : 56(84) bytes of data.
64 bytes from 192.168.30.120: icmp_seq=1 ttl=64 time=0.121 ms
64 bytes from 192.168.30.120: icmp_seq=2 ttl=64 time=0.122 ms

--- 192.168.30.120 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1023ms
rtt min/avg/max/mdev = 0.121/0.121/0.122/0.000 ms
```

### What happened

`db2`'s storage address got its own rule, ahead of the main table, and its own table with a default
route via `lab` on `net1`. A reply from `192.168.30.120` matches the rule, so it goes back through
`net1` and arrives on `lab`'s `eth2`, the interface `lab` would use to reach it: reverse-path
filtering is satisfied and the ping answers.

`db`, with the same subnet but no rule, still answers
through `eth0`, and its replies still don't come back. The fix is in the pod's routing, not in the
network: you didn't turn `lab`'s filter off, and n1 still routes the client network as before.

```quiz
question: "What does sbr add inside db2's network namespace?"
choices:
  - text: "A second default route in the main table, via net1"
    why: "Two default routes in one table would make every packet's path depend on metrics, eth0's cluster traffic included."
  - text: "A rule for packets from net1's address, and a table with a default route via net1's gateway"
    correct: true
    why: "Only packets with net1's address as source use the new table; everything else keeps the main table."
  - text: "An iptables rule that rewrites the reply's source"
    why: "sbr uses policy routing (ip rule and a table), not NAT."
```

```quiz
question: "lab's echo request reached db on the storage LAN. Why did no reply come back?"
choices:
  - text: "db's only route to 192.168.40.1 is its default via eth0, so the reply took a different path, which never got it back to lab, and lab's strict rp_filter would drop it on eth1 anyway"
    correct: true
    why: "The capture on lab's eth1 counted no packets, and strict mode drops a packet when the best route to its source doesn't use the interface it came in on."
  - text: "db didn't receive the request, because macvlan pods can't be reached from the router"
    why: "lab reaches db2 on the same LAN in the same way, and db's own ping to 192.168.30.20 works; the request arrives, the reply leaves the wrong way."
  - text: "macvlan blocks replies to addresses off its subnet"
    why: "macvlan doesn't filter by destination; the pod's routing chose eth0."
```

## Part 4 — Addresses from the network's own DHCP server

**Why.** On many storage and lab networks, addresses aren't handed out by Kubernetes: the network
already has a DHCP server, with its reservations and its
records. A pod on that network should get its address the same way, from that server, so the
network's owners see it like any other machine.

**How.** The reference `dhcp` IP address management (IPAM) plugin asks a DHCP server for the address. But a plugin is a
program that runs for one `ADD` and exits, and a DHCP lease must be renewed for as long as the
container lives.

So the same binary also runs as a **daemon** on the node, started with `dhcp daemon`: the plugin
only passes the request to it over the socket `/run/cni/dhcp.sock`, and the daemon does the DHCP
exchange from inside the pod's network namespace and keeps the lease alive. Without the daemon, the
plugin has no socket to connect to, and the pod's network setup fails. `lab` plays the storage LAN's
DHCP server, with dnsmasq handing out `192.168.30.150`–`159`.

```show
title: A pod's lease, through the dhcp daemon
text: Step through pod cache's ADD for its storage interface.
simplifies: The DHCP exchange is shown as two round trips (discover/offer, request/acknowledge); renewals later in the lease are one more request/acknowledge each.
stage:
  nodes:
    db: {at: [60, 140], kind: host, label: pod cache}
    n1: {at: [300, 40], kind: router, label: "n1, dhcp daemon"}
    eth2: {at: [300, 240], kind: switch, label: "n1 eth2, macvlan bridge"}
    lab: {at: [540, 140], kind: server, label: "lab, dnsmasq on eth2"}
  links:
    - {db-n1: "eth0 veth"}
    - {db-eth2: net1}
    - {n1-lab: cluster LAN}
    - {eth2-lab: storage LAN}
start:
  ports:
    lab:eth2: {text: "DHCP .150–.159", tone: info}
simulate:
  - caption: "Multus runs macvlan for net1; macvlan calls the dhcp IPAM plugin, which connects to the daemon on /run/cni/dhcp.sock and asks for a lease for this container and interface."
  - caption: "The daemon enters cache's network namespace and broadcasts a DHCP discover from net1, with net1's own MAC address. dnsmasq on lab offers a free address."
    send:
      - {path: [db, eth2, lab], label: "DHCPDISCOVER", color: "#1c7ed6"}
      - {path: [lab, eth2, db], label: "DHCPOFFER", color: "#1c7ed6", at: 1.6}
  - caption: "The daemon requests it and dnsmasq acknowledges, with the lease time. The plugin returns the address to macvlan, which puts it on net1."
    send:
      - {path: [db, eth2, lab], label: "DHCPREQUEST", color: "#e8590c"}
      - {path: [lab, eth2, db], label: "DHCPACK", color: "#e8590c", at: 1.6}
    ports: {db:eth2: {text: "net1 from DHCP", tone: ok}}
  - caption: "The plugin exits; the daemon stays, and renews the lease before it runs out, for as long as the pod lives."
```

**Predict.** dnsmasq's lease file records each client's MAC address. Whose MAC will it hold for
`cache`: n1's `eth2`, or `cache`'s `net1`?

**Task 4.** Start a DHCP server for the storage LAN on `lab` and the dhcp daemon on `n1`, then
create NetworkAttachmentDefinition `storage-dhcp` (macvlan on `eth2`, IPAM `dhcp`) and pod `cache`
with it. On `lab`:

```bash on:lab
mkdir -p /var/lib/misc
dnsmasq --port=0 --interface=eth2 --bind-interfaces --dhcp-range=192.168.30.150,192.168.30.159,255.255.255.0,10m \
  --dhcp-leasefile=/var/lib/misc/dnsmasq.leases --log-dhcp --log-facility=/var/log/dnsmasq.log
```

| Option | What it does |
|---|---|
| `--port=0` | no Domain Name System (DNS) server: dnsmasq only does DHCP here |
| `--interface=eth2 --bind-interfaces` | listen on the storage LAN only, bound to that interface |
| `--dhcp-range=…,255.255.255.0,10m` | hand out `.150` to `.159` with that netmask, leases of 10 minutes |
| `--dhcp-leasefile=…` | where dnsmasq records each lease: expiry, MAC, address |
| `--log-dhcp --log-facility=…` | log every DHCP exchange to that file |

On `n1`, the daemon (in the background, its output to a log), then the NAD and the pod:

```bash on:n1
rm -f /run/cni/dhcp.sock
setsid nohup /opt/cni/bin/dhcp daemon >/var/log/cni-dhcp.log 2>&1 </dev/null &
sleep 1
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: storage-dhcp}
spec:
  config: |
    {"cniVersion": "1.1.0", "name": "storage-dhcp", "type": "macvlan", "master": "eth2", "mode": "bridge",
     "ipam": {"type": "dhcp"}}
---
apiVersion: v1
kind: Pod
metadata:
  name: cache
  annotations: {k8s.v1.cni.cncf.io/networks: storage-dhcp}
spec:
  containers:
    - {name: cache, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/cache --timeout=90s >/dev/null
kubectl exec cache -- ip -4 addr show net1
kubectl exec cache -- ip link show net1
```

`rm -f` removes a socket left by an earlier daemon, which would stop a new one from listening.
`setsid nohup … &` starts the daemon in its own session, so it keeps running after your shell
ends. `{"type": "dhcp"}` needs nothing else: the daemon's socket is at its default path.

```text
2: net1@if20451: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9500 qdisc noqueue qlen 1000
    inet 192.168.30.151/24 brd 192.168.30.255 scope global net1
       valid_lft forever preferred_lft forever
2: net1@if20451: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9500 qdisc noqueue qlen 1000
    link/ether 2e:60:e4:9f:04:5e brd ff:ff:ff:ff:ff:ff
srwxr-xr-x    1 root     root             0 Dec 26 04:13 /run/cni/dhcp.sock
```

dnsmasq's side: the lease and the exchange.

```bash on:lab
cat /var/lib/misc/dnsmasq.leases
grep -E 'DHCP(DISCOVER|OFFER|REQUEST|ACK)' /var/log/dnsmasq.log
```

```text
1798259016 2e:60:e4:9f:04:5e 192.168.30.151 * …
Dec 26 04:13:36 dnsmasq-dhcp[1049]: 3033709973 DHCPDISCOVER(eth2) 2e:60:e4:9f:04:5e 
Dec 26 04:13:36 dnsmasq-dhcp[1049]: 3033709973 DHCPOFFER(eth2) 192.168.30.151 2e:60:e4:9f:04:5e 
Dec 26 04:13:36 dnsmasq-dhcp[1049]: 3033709973 DHCPREQUEST(eth2) 192.168.30.151 2e:60:e4:9f:04:5e 
Dec 26 04:13:36 dnsmasq-dhcp[1049]: 3033709973 DHCPACK(eth2) 192.168.30.151 2e:60:e4:9f:04:5e 
```

The daemon keeps the lease: dnsmasq offered it for 10 minutes and told the client to renew after
half that (option 58, T1). Five minutes after the first exchange, its log has one more request and
acknowledgment for the same address and MAC, sent by the daemon, with no `ADD` involved
(`tail -n 20 /var/log/dnsmasq.log`, trimmed):

```text
$ tail -n 20 /var/log/dnsmasq.log
Dec 26 04:13:36 dnsmasq-dhcp[1049]: 3033709973 sent size:  4 option: 51 lease-time  10m
Dec 26 04:13:36 dnsmasq-dhcp[1049]: 3033709973 sent size:  4 option: 58 T1  5m
…
Dec 26 04:18:37 dnsmasq-dhcp[1049]: 3033709973 DHCPREQUEST(eth2) 192.168.30.151 2e:60:e4:9f:04:5e 
Dec 26 04:18:37 dnsmasq-dhcp[1049]: 3033709973 DHCPACK(eth2) 192.168.30.151 2e:60:e4:9f:04:5e 
…
```

### What happened

`cache`'s `net1` has an address from dnsmasq's range, and dnsmasq's lease file has it with `net1`'s
own MAC address: to the storage LAN's DHCP server, the pod is one more client, which is the point.
The exchange in dnsmasq's log is the usual four steps, all on `eth2`. No host-local lease folder
was involved; the address lives in dnsmasq's records, and the daemon on n1 holds the lease for the
pod and renewed it after five minutes.

If the daemon stops, nothing renews the leases of running pods, and new pods on
this network fail their `ADD` because the plugin can't reach its socket.

```quiz
question: "Why does the dhcp IPAM plugin need a daemon on the node, when host-local doesn't?"
choices:
  - text: "A DHCP lease must be renewed for the life of the container, and a plugin exits after each ADD"
    correct: true
    why: "host-local's lease is a file that stays until DEL; a DHCP lease runs out unless something keeps renewing it."
  - text: "Plugins can't send broadcast packets"
    why: "Any program can; the daemon exists to keep the lease alive, and it sends from the pod's namespace."
  - text: "The daemon is the DHCP server for the pods"
    why: "The server is dnsmasq on lab; the daemon is a DHCP client acting for each pod."
```

```quiz
question: "dnsmasq's lease for cache shows a MAC address. Whose is it?"
choices:
  - text: "n1's eth2, because the daemon runs on n1"
    why: "The daemon sends from inside the pod's namespace, through net1."
  - text: "cache's net1, the macvlan child with its own MAC"
    correct: true
    why: "The DHCP exchange happens on net1, so the server sees net1's MAC, as for any machine on the LAN."
  - text: "None: dnsmasq leases record only the address"
    why: "A DHCP lease is tied to the client's hardware address; dnsmasq's lease file lists it."
```

## Summary

- containerd runs only the first configuration file by name, so you put Multus there and gave it the old network as its delegate.
- Multus runs the delegate for the pod's first interface exactly as containerd did, and the pod's address is still the delegate's.
- Extra networks are Kubernetes objects. Each holds an ordinary CNI configuration, and a pod asks for them by name in an annotation.
- A macvlan interface has its own MAC address on the parent's LAN, so the pod looks like one more machine there, and n1 doesn't route that traffic.
- Each interface has its own limits: its MTU comes from the plugin that made it, not from the pod's other interface.
- A pod with two interfaces still has one default route, so a reply can leave by the wrong interface. A rule and a table for the second address send it back the way the request came.
- A DHCP lease must be renewed while the pod lives, and a plugin exits after each call, so the DHCP plugin needs a daemon on the node.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Meta plugin | A plugin whose job is to run other CNI configurations | Concepts for this lab |
| Delegate | A network that Multus runs for every pod; here, the cluster network | Concepts for this lab |
| NetworkAttachmentDefinition (NAD) | A Kubernetes object that holds the CNI configuration of an extra network | Concepts for this lab |
| Thin and thick plugin | Multus as one binary, or as a small shim with a daemon on every node | Concepts for this lab |
| macvlan | A child of a physical interface, with a MAC address of its own | Concepts for this lab |
| Network status | The annotation in which Multus records each interface a pod got | Part 1 — Multus in front of pyite |
| Asymmetric path | A reply that takes a different way back than its request took | Part 3 — An answer that goes back the way it came: sbr |
| Reverse-path filtering | Dropping a packet if the route back to its source isn't the interface it came in on | Part 3 — An answer that goes back the way it came: sbr |
| Source-based routing (sbr) | Choosing the routing table by the packet's source address | Part 3 — An answer that goes back the way it came: sbr |
| DHCP daemon | The process on the node that asks for each pod's lease and keeps renewing it | Part 4 — Addresses from the network's own DHCP server |

## Verify

```console
labctl check cni-plugins-multus
```

## Security lens

- A pod on a macvlan network is a full machine on that LAN, with its own MAC address, outside any
  Kubernetes network policy the cluster network enforces. Notice it: `kubectl get pods -A -o
  jsonpath='{range .items[*]}{.metadata.name} {.metadata.annotations.k8s\.v1\.cni\.cncf\.io/networks}{"\n"}{end}'`
  lists the pods that asked for extra networks.
- Whoever can create pods can ask for any NAD they can see. Stop it with `namespaceIsolation` and
  NADs only in the namespaces that need them, and with admission policy on the annotation.
- Multus's kubeconfig here is k3s's cluster administrator file: a compromised plugin could do
  anything in the cluster. A real installation gives Multus a service account that may only read
  pods and NADs and update pod status annotations.

## Further consideration

1. `db`'s storage traffic now bypasses n1's routing and the chained plugins. What did you give up,
   for example the bandwidth limit, and how would you get it back on `net1`?
2. host-local's range on the storage LAN is kept on n1 alone. What happens when a second node
   attaches pods to the same LAN with the same NAD?

## Where next

host-local's range lives on one node; with a second node on the same storage LAN, both would hand
out the same addresses. `cni-flannel-backends-whereabouts` answers that: a cluster of several k3s
nodes on a shared LAN, where Whereabouts keeps one range for the whole cluster in the Kubernetes
API, so pods on different nodes get different addresses from it.

## Reference

- [Multus CNI README](https://github.com/k8snetworkplumbingwg/multus-cni): the "Kubernetes Network Custom Resource Definition De-facto Standard" of the Network Plumbing Working Group (How it works) (Introduction); the thick plugin's extra features such as metrics, thick recommended for most environments and thin for resource-constrained ones (Thin Plugin v.s Thick Plugin) (Concepts)
- [Multus CNI](https://github.com/k8snetworkplumbingwg/multus-cni): a meta plugin that calls other CNI plugins; thin plugin and the thick plugin (multus-daemon and multus-shim) since 4.0 (Concepts, Going deeper)
- [Multus configuration reference](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/configuration.md): `kubeconfig`, `cniDir` (default `/var/lib/cni/multus`), `binDir`, `capabilities` (`portMappings` and bandwidth for the cluster network only), `delegates`, `clusterNetwork`, `defaultNetworks`, `namespaceIsolation` (Part 1, Going deeper)
- [Multus how to use](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/how-to-use.md): `NetworkAttachmentDefinition` with `spec.config`, the `k8s.v1.cni.cncf.io/networks` annotation, `name@ifname` and `namespace/name` (Part 2)
- [Multus quickstart](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/quickstart.md): `00-multus.conf` sorting first, the `network-status` annotation and its entries, `net1` (Concepts, Part 1, Part 2)
- [containerd CRI configuration](https://github.com/containerd/containerd/blob/main/docs/cri/config.md): `conf_dir`, `bin_dir`, `max_conf_num` default 1 (Concepts)
- [containerd go-cni `opts.go`](https://github.com/containerd/go-cni/blob/main/opts.go): configuration files sorted lexically (Concepts)
- [containerd `sandbox_run.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_run.go): `K8S_POD_NAMESPACE` and `K8S_POD_NAME` in the CNI arguments (Concepts)
- [CNI macvlan plugin](https://www.cni.dev/plugins/current/main/macvlan/): `master` (default: the default route's interface), `mode` (default `bridge`), `ipam`, own MAC per child, `mtu` no larger than the master's (Concepts, Part 2)
- [Linux `drivers/net/macvlan.c`](https://github.com/torvalds/linux/blob/master/drivers/net/macvlan.c): a new macvlan takes its lower device's MTU unless one is given, and may not exceed it (Part 2)
- [containerlab: network wiring](https://containerlab.dev/manual/network/): veth links get an MTU of 9500 by default (Part 2)
- [containerd go-cni `opts.go` (v1.1.13)](https://github.com/containerd/go-cni/blob/v1.1.13/opts.go): a `.conf` file is loaded and converted into a list of one plugin (`ConfListFromConf`) (Part 1)
- [Multus `pkg/multus/multus.go` (v4.3.2)](https://github.com/k8snetworkplumbingwg/multus-cni/blob/v4.3.2/pkg/multus/multus.go) and [`cmd/multus/main.go`](https://github.com/k8snetworkplumbingwg/multus-cni/blob/v4.3.2/cmd/multus/main.go): the thin plugin accepts every CNI version up to 1.1.0 and answers `STATUS` by running it on its first delegate (Part 1)
- [CNI host-local IPAM](https://www.cni.dev/plugins/current/ipam/host-local/): `rangeStart`, `rangeEnd`, leases per network name (Part 2)
- [CNI specification](https://github.com/containernetworking/cni/blob/main/SPEC.md): `CNI_IFNAME`, `CNI_ARGS`, delegation by plugins, `capabilities` and `runtimeConfig`, the version table (1.0.0 removed non-list configurations) (Concepts, Part 1)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): macvlan `mode bridge`, endpoints connected directly to each other (Concepts)
