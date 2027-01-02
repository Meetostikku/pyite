# Install Cilium with Helm from a lab registry

## Introduction

**What Cilium is.** Cilium is an open-source network plugin for Kubernetes, a Container Network Interface (CNI) plugin. It connects the cluster's pods, writes its policy for a pod's identity rather than its address, and takes over kube-proxy's job of sending Service traffic to pods, all with small extended Berkeley Packet Filter (eBPF) programs that its agent loads into each node's Linux kernel. `cilium-primer` tells its full story: its first commit in 2015, why its authors chose to design container networking afresh instead of with iptables rules, and how it became a graduated Cloud Native Computing Foundation (CNCF) project.

**The problem this lab solves.** A Kubernetes cluster can't run a single pod of its own until a network plugin is installed, and with kube-proxy switched off, no Service works either. So the plugin is the first thing that has to go on, and in a data center without internet access, its images have to come from a registry inside the site. You install Cilium with Helm, the package manager for Kubernetes, and then read on a node what the agent built.

**Where it's used today.** Cilium is not only a lab tool: Google's documentation says GKE Dataplane V2, the data plane of Google Kubernetes Engine (GKE), is implemented using Cilium ([GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2)), and Microsoft's Azure Kubernetes Service (AKS) offers Azure CNI Powered by Cilium ([AKS: Azure CNI Powered by Cilium](https://learn.microsoft.com/en-us/azure/aks/azure-cni-powered-by-cilium)). On your own clusters you install and run it yourself, as here.

**Where Helm comes from.** Helm began in 2015 as a project of the company Deis ([Helm: history](https://helm.sh/docs/community/history/)). Helm 2 ran a server inside the cluster, Tiller, with broad rights of its own. Its maintainers removed it in Helm 3, in November 2019: it was hard to lock down once Kubernetes turned on role-based access control, and it turned out not to be needed ([Helm: changes since Helm 2](https://helm.sh/docs/v3/faq/changes_since_helm2/)).

**Where this lab fits.** This is the first of the seven labs of the `cilium-fabric` series, in the Cilium module after `cilium-primer`. Every later lab starts from the cluster you install here: `cilium-fabric-service-lb` reads its Services in Cilium's maps, and `cilium-fabric-routing` moves its pods onto the fabric with the Border Gateway Protocol (BGP).

## Before you start

- `cilium-primer` explains Cilium's parts, its endpoints and identities, its datapath and its routing modes in plain words. This lab shows each of them on a running node.
- `platform-kubernetes-services` showed how kube-proxy turns a Service into iptables rules; this cluster has no kube-proxy at all.
- `calico-fabric-install` installed another network plugin on this same fabric; reading it helps, but isn't needed.

You should know what a pod, a Service, a Deployment and a DaemonSet are, and have used kubectl. This
lab explains again everything else it uses.

## Scenario

Your cluster has three nodes in two racks, no network plugin and no kube-proxy: k3s was started with
flannel, its network policy controller and kube-proxy all switched off. Every node reports `NotReady`,
and no Service works, because nothing translates a Service address into a pod address. The data
center has no internet access, so Cilium's container images wait on a registry node in rack 1. In
this lab you install Cilium with Helm from there, then read what its agent built on a node.

| Node | Role | Address | Autonomous system (AS) |
|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | 65001 |
| `leaf1` | rack 1 leaf; one bridge `br0` for cp (eth2), w1 (eth3) and reg (eth4) | `192.168.1.1/24` br0, `10.0.1.0/31` eth1 | 65101 |
| `leaf2` | rack 2 leaf | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3, `10.0.2.0/31` eth1 | 65102 |
| `cp` | Kubernetes control plane, rack 1 | `192.168.1.10/24` eth1 | 64512 (Cilium, later) |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | 64512 (Cilium, later) |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | 64512 (Cilium, later) |
| `reg` | lab registry: Cilium's images, port 5000 | `192.168.1.5/24` eth1 | — |
| `client` | a user's machine outside the cluster | `192.168.20.100/24` eth1 | — |

| Range | Use |
|---|---|
| `10.42.0.0/16` | pod addresses: k3s gives each node one `/24` of it, its PodCIDR |
| `10.43.0.0/16` | Service addresses (ClusterIPs), k3s's default |
| `192.168.1.0/24`, `192.168.2.0/24` | the racks' server Local Area Networks (LANs) |

## Concepts for this lab

**Why the nodes are NotReady.** Kubernetes promises every pod its own Internet Protocol (IP)
address, reachable from every other pod without address translation, but it leaves the how to a
Container Network Interface (CNI) plugin. Until a plugin has written its configuration into
`/etc/cni/net.d` on a node, the container runtime reports the node's network as not ready, and the kubelet, Kubernetes' own agent on each node, marks the node `NotReady`. The k3s flags on each node say what is switched off:

| k3s flag | Switches off |
|---|---|
| `--flannel-backend=none` | flannel, k3s's own network plugin |
| `--disable-network-policy` | k3s's network policy controller |
| `--disable-kube-proxy` (cp only; the agents follow the server) | kube-proxy, which would write a Service's iptables rules on every node |
| `--disable-default-registry-endpoint` | pulls from the real registries: every image must come from a mirror |

**Why no Service works yet.** A Service's ClusterIP, such as `10.43.0.10` for the cluster's Domain
Name System (DNS), belongs to no interface anywhere. Something on every node has to catch packets to
it and send them to one of the Service's pods. kube-proxy does it with iptables rules; here there is
no kube-proxy, so until Cilium runs, a packet to a ClusterIP goes nowhere. Cilium does that job in
its extended Berkeley Packet Filter (eBPF) programs instead: its *kube-proxy replacement*.

**Why the project took on that job.** Cilium could first run a cluster without kube-proxy in version 1.6, in August 2019. The release post points out that iptables rules are walked one by one, so the cost of finding a Service depends on how far down the list it sits, while Cilium looks it up in a hash table at about the same cost every time ([Cilium 1.6 release post](https://cilium.io/blog/2019/08/20/cilium-16/)).

You pay for it at install time: nothing else can stand in, so this cluster has no working Service, not even DNS, until Cilium is healthy.

**Helm, briefly.** Cilium is installed with Helm, the package manager for Kubernetes. Three words
carry it:

| Word | Means | Here |
|---|---|---|
| chart | a package of templates for Kubernetes objects, with default settings | `/opt/pyite/charts/cilium-1.20.6.tgz`, Cilium's own chart |
| values | the settings that fill the templates; your files override the chart's defaults | `/opt/pyite/cilium-values.yaml` |
| release | one installed copy of a chart, with a name and a numbered history of revisions | `cilium` in namespace `kube-system` |

`helm install` renders the templates with your values and creates every object. `helm upgrade`
renders them again with the values you give now and changes only what differs; that is how this
series changes Cilium's settings, step by step. You can give `-f` more than once: Helm merges the
files and the last (right-most) file wins where two set the same key.

**Where Helm keeps its records.** The command renders the chart on your side, acts with your own kubeconfig's rights, and stores a record of each release in the cluster ([Helm: changes since Helm 2](https://helm.sh/docs/v3/faq/changes_since_helm2/)). So on cp, Helm can do exactly what kubectl can do there, and any administrator can read the release's history from another machine.

**The values file, key by key.** The chart has hundreds of settings. The lab's base file sets these:

| Key | Value | Why |
|---|---|---|
| `k8sServiceHost`, `k8sServicePort` | `192.168.1.10`, `6443` | the agent must reach the Kubernetes application programming interface (API) server without a Service (there is no kube-proxy to make the `kubernetes` Service work) |
| `kubeProxyReplacement` | `true` | Cilium handles every Service type itself |
| `devices` | `eth1` | the fabric interface; eth0 is containerlab's management network |
| `routingMode`, `tunnelProtocol` | `tunnel`, `vxlan` | pod packets between nodes travel inside Virtual Extensible LAN (VXLAN), the default |
| `ipam.mode` | `kubernetes` | pod addresses come from the PodCIDR k3s gives each node (the chart's default is `cluster-pool`) |
| `ipv4NativeRoutingCIDR` | `10.42.0.0/16` | the pod range Cilium never translates; used once routing is native |
| `cgroup.autoMount.enabled`, `cgroup.hostRoot` | `false`, `/sys/fs/cgroup` | use the node's own control group (cgroup) v2 tree for socket load balancing instead of mounting one |
| `bpf.masquerade` | `true` | pods' traffic to outside the pod range is translated in eBPF, not iptables |
| `rollOutCiliumPods` | `true` | restart the agents by themselves when a `helm upgrade` changes their configuration |
| `hubble.relay.enabled`, `hubble.ui.enabled` | `true` | Hubble Relay and Hubble UI: Hubble records what Cilium did with each packet (the `hubble` lab) |

The chart's defaults leave `kubeProxyReplacement`, Relay and the UI off.

**Why start with a tunnel.** The tunnel is Cilium's default because it is the mode with the fewest requirements on the network ([Cilium: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)). This fabric knows only the nodes' addresses, and that is all a tunnel needs. So you can prove that Cilium itself works before you ask the leaves to learn pod ranges, in the routing lab. The cost is 50 bytes of extra header in every packet between nodes.

**Pulling images with no internet.** Each node's `/etc/rancher/k3s/registries.yaml` makes containerd
fetch anything named `quay.io/...` (and `docker.io/...`) from a *mirror* at
`http://192.168.1.5:5000`, the node `reg`. reg is a registry filled with exactly the images this
series needs when the lab image was built: the agent, the operator, Envoy, Hubble Relay and the two
Hubble UI images, all for Cilium 1.20.6. `--disable-default-registry-endpoint` stops containerd from
falling back to the real registry, so no pull ever leaves the lab.

**What runs where.** After the install:

| Object | Kind | Where | Job |
|---|---|---|---|
| `cilium` | DaemonSet | one pod per node, host network | the agent: loads eBPF programs, fills maps, runs the CNI side |
| `cilium-envoy` | DaemonSet | one pod per node | Envoy, the proxy for layer 7 policy and Gateway API |
| `cilium-operator` | Deployment, 1 replica | any node | cluster-wide chores; "not in the critical path" of forwarding |
| `hubble-relay`, `hubble-ui` | Deployments | any node | gather flows from every node; draw them (the `hubble` lab) |

<details class="deeper"><summary>Going deeper: why every node mounts the BPF file system and makes it shared</summary>

The agent pins its maps and programs in the BPF file system at `/sys/fs/bpf`, so they outlive an agent restart: the datapath keeps forwarding while the agent is away. The agent's pod mounts that path from the host with bidirectional mount propagation, which only works on a *shared* mount (Linux shared subtrees).

While the agent is away, forwarding goes on and change stops. A new pod, a new Service or a new rule waits for the agent, because the agent is the part that listens for Kubernetes events and manages the eBPF programs ([Cilium: component overview](https://docs.cilium.io/en/v1.20/overview/component-overview/)).

Our "hosts" are containerlab containers. Their root mount isn't shared, and the BPF file system isn't mounted inside them by default. So each node's start script (`configs/cp.sh`, `w1.sh`, `w2.sh`) runs `mount --make-rshared /`, mounts the BPF file system if it isn't there (`mount -t bpf bpf /sys/fs/bpf`) and marks it shared, all before k3s starts. A real server's systemd mounts both at boot.

</details>

## Part 1 — Install Cilium with Helm

**Why.** With no network plugin, the scheduler won't place ordinary pods and the nodes stay
`NotReady`. Look at that state before you change it:

```bash on:cp
kubectl get nodes -o wide
kubectl get pods -A
iptables-save | grep -c KUBE-SVC || true
```

`-o wide` adds each node's internal address, which k3s took from `--node-ip`. `iptables-save` prints
the node's whole iptables configuration; `grep -c KUBE-SVC` counts the lines naming a kube-proxy
Service chain. `|| true` keeps the shell quiet when the count is 0 and grep exits with status 1.

```text
NAME   STATUS     ROLES           AGE   VERSION        INTERNAL-IP    EXTERNAL-IP   OS-IMAGE             KERNEL-VERSION              CONTAINER-RUNTIME
cp     NotReady   control-plane   51s   v1.37.4+k3s1   192.168.1.10   <none>        Alpine Linux v3.20   6.8.0-163-generic (amd64)   containerd://2.3.8-k3s1
w1     NotReady   <none>          43s   v1.37.4+k3s1   192.168.1.11   <none>        Alpine Linux v3.20   6.8.0-163-generic (amd64)   containerd://2.3.8-k3s1
w2     NotReady   <none>          41s   v1.37.4+k3s1   192.168.2.12   <none>        Alpine Linux v3.20   6.8.0-163-generic (amd64)   containerd://2.3.8-k3s1
```

```text
NAMESPACE     NAME                      READY   STATUS    RESTARTS   AGE
kube-system   coredns-b665f9f77-c6pc5   0/1     Pending   0          67s
```

The `coredns` pod waits in `Pending`: it needs a pod network. The count of `KUBE-SVC` lines is 0:
no kube-proxy ever ran.

```show
title: Cilium arrives on w1
text: How one node goes from NotReady to Ready, on the lab's own links.
simulate:
  - caption: Before you start, w1 has no CNI configuration, so its kubelet reports the node NotReady. No node has kube-proxy.
    ports:
      w1:eth1: {text: NotReady, tone: warn}
      cp:eth1: {text: NotReady, tone: warn}
  - caption: "helm install on cp renders the chart with your values and creates the objects: the cilium DaemonSet places one agent pod on every node."
    send:
      - {from: cp, to: leaf1, label: "cilium agent pod for w1", color: "#1c7ed6"}
  - caption: "containerd on w1 needs quay.io/cilium/cilium:v1.20.6. registries.yaml sends the pull to the mirror on reg, port 5000; quay.io itself is never asked."
    send:
      - {path: [w1, leaf1, reg], label: "pull cilium/cilium:v1.20.6", color: "#e8590c"}
      - {path: [reg, leaf1, w1], label: image layers, color: "#c2255c", at: 1.6}
    ports:
      reg:eth1: {text: "mirror :5000", tone: info}
  - caption: "The agent reaches the API server at 192.168.1.10:6443 directly (k8sServiceHost), loads its eBPF programs on eth1 and writes the CNI configuration."
    ports:
      w1:eth1: {text: "eBPF on eth1", tone: info}
  - caption: With a network configuration in place, the runtime reports the network ready and the kubelet marks w1 Ready. The same happens on cp and w2.
    ports:
      w1:eth1: {text: Ready, tone: ok}
      cp:eth1: {text: Ready, tone: ok}
```

**Predict.** Without kube-proxy, how would the agent on w1 reach the API server if
`k8sServiceHost` were left out?

**Task 1.** Read the values, install the release, and wait for the agents.

```bash on:cp
grep -v '^\s*#' /opt/pyite/cilium-values.yaml | grep -v '^$'
helm install cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
helm list -n kube-system
```

| Piece | Does |
|---|---|
| `grep -v '^\s*#' … \| grep -v '^$'` | shows the file without comment lines and empty lines |
| `helm install cilium` | installs a release named `cilium` |
| `/opt/pyite/charts/cilium-1.20.6.tgz` | the chart, from a file: Helm never contacts a chart repository |
| `-n kube-system` | the namespace for the release and its objects |
| `-f /opt/pyite/cilium-values.yaml` | the values file; any key it doesn't set keeps the chart's default |
| `rollout status ds/cilium --timeout=600s` | waits until the DaemonSet's pod is ready on every node, or ten minutes pass |
| `helm list -n kube-system` | the releases in the namespace, with revision, status and chart version |

```text
NAME  	NAMESPACE  	REVISION	UPDATED                                	STATUS  	CHART        	APP VERSION
cilium	kube-system	1       	2026-12-25 06:23:05.776560751 +0000 UTC	deployed	cilium-1.20.6	1.20.6     
```

Now look at the result:

```bash on:cp
kubectl get nodes
kubectl -n kube-system get pods -o wide
```

```text
NAME                              READY   STATUS    RESTARTS   AGE     IP             NODE   NOMINATED NODE   READINESS GATES
cilium-2sbvv                      1/1     Running   0          4m44s   192.168.1.10   cp     <none>           <none>
cilium-envoy-ftb75                1/1     Running   0          4m44s   192.168.1.11   w1     <none>           <none>
cilium-envoy-nmgt8                1/1     Running   0          4m44s   192.168.2.12   w2     <none>           <none>
cilium-envoy-z9xpm                1/1     Running   0          4m45s   192.168.1.10   cp     <none>           <none>
cilium-operator-db7df8774-ffntm   1/1     Running   0          4m45s   192.168.2.12   w2     <none>           <none>
cilium-x45c2                      1/1     Running   0          4m44s   192.168.1.11   w1     <none>           <none>
cilium-xvwdq                      1/1     Running   0          4m44s   192.168.2.12   w2     <none>           <none>
coredns-b665f9f77-c6pc5           1/1     Running   0          6m9s    10.42.0.72     cp     <none>           <none>
hubble-relay-7c6c7b56f9-bp72g     1/1     Running   0          4m45s   10.42.0.113    cp     <none>           <none>
hubble-ui-59c69bd4f6-vx8vw        2/2     Running   0          4m45s   10.42.0.204    cp     <none>           <none>
```

### What happened

One `cilium` pod and one `cilium-envoy` pod run on every node, each showing the node's own eth1
address: they use the host network, because they program the host itself. The operator does too.
Hubble Relay, Hubble UI and CoreDNS got pod addresses from `10.42.0.0/16`. Every node turned `Ready` once
its agent wrote its CNI configuration. Every image came from reg.

```quiz
question: "Why does the values file set k8sServiceHost to cp's address?"
choices:
  - text: "With no kube-proxy, the agent can't reach the API server through the kubernetes Service's ClusterIP before it has built its own Service maps"
    correct: true
    why: "The agent itself is what makes ClusterIPs work, so it needs the API server's real address to start."
  - text: "Helm refuses to install without it"
    why: "Helm only renders templates; the chart has a default. The agent would fail to reach the API server."
  - text: "It makes cp the only node that runs an agent"
    why: "The DaemonSet places an agent on every node; this is only the address they all talk to."
```

```quiz
question: "You run helm upgrade with -f base.yaml -f mine.yaml, and both set routingMode. Which value is used?"
choices:
  - text: "The one in mine.yaml: the last file given wins"
    correct: true
    why: "Helm merges the files left to right; a later file overrides an earlier one key by key."
  - text: "The one in base.yaml: the first file wins"
    why: "It's the other way round: the right-most file has priority."
  - text: "Helm refuses: two files set the same key"
    why: "Overriding is the point of several files; Helm merges them."
```

## Part 2 — What the agent on w1 says

**Why.** Each agent keeps its own state. The `cilium-dbg` command on a node asks that node's agent
over its local socket: on these nodes it is a small PYITE wrapper that runs `cilium-dbg` inside the
node's `cilium-agent` container, through the node's own container runtime. On a real cluster you
would type `kubectl -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg …`.

```show
title: "w1's agent and its datapath"
text: What cilium-dbg status reports, and where each part lives.
simulate:
  - caption: "KubeProxyReplacement: True on eth1: Services are handled by eBPF programs on w1's fabric interface and at its sockets."
    ports:
      w1:eth1: {text: "KPR on eth1", tone: info}
  - caption: "Routing: Network: Tunnel [vxlan]: a pod packet to another node goes inside VXLAN, from w1's address to the other node's."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "VXLAN UDP 8472", color: "#1c7ed6"}
  - caption: "IPAM: w1 hands out pod addresses from its own PodCIDR, the /24 k3s gave it."
    ports:
      w1:eth1: {text: "PodCIDR /24", tone: ok}
```

**Predict.** Which device will `KubeProxyReplacement` name, and why not eth0?

**Task 2.** Read w1's agent status.

```bash on:w1
cilium-dbg status
cilium-dbg status --verbose | sed -n '/KubeProxyReplacement Details/,/^$/p'
```

`--verbose` adds detail sections; `sed -n '/A/,/^$/p'` prints from the line matching A to the next
empty line. This output has none, so it runs to the end: the block below stops after the section.

```text
KVStore:                 Disabled   
Kubernetes:              Ok         1.37 (v1.37.4+k3s1) [linux/amd64]
Kubernetes APIs:         ["cilium/v2::CiliumCIDRGroup", "cilium/v2::CiliumClusterwideNetworkPolicy", "cilium/v2::CiliumEndpoint", "cilium/v2::CiliumNetworkPolicy", "cilium/v2::CiliumNode", "core/v1::Pods", "networking.k8s.io/v1::NetworkPolicy"]
KubeProxyReplacement:    True   [eth1   192.168.1.11 fe80::a8c1:abff:fe5f:7d40 (Direct Routing)]
Host firewall:           Disabled
SRv6:                    Disabled
CNI Chaining:            none
CNI Config file:         successfully wrote CNI configuration file to /host/etc/cni/net.d/05-cilium.conflist
Cilium:                  Ok   1.20.6 (v1.20.6-377d3a6a)
NodeMonitor:             Listening for events on 10 CPUs with 64x4096 of shared memory
Cilium health daemon:    Ok   
IPAM:                    IPv4: 2/254 allocated from 10.42.1.0/24, 
IPv4 BIG TCP:            Disabled
IPv6 BIG TCP:            Disabled
BandwidthManager:        Disabled
Routing:                 Network: Tunnel [vxlan]   Host: BPF
Attach Mode:             TCX
Device Mode:             veth
Masquerading:            BPF   [eth1]   10.42.0.0/16  [IPv4: Enabled, IPv6: Disabled]
Controller Status:       13/13 healthy
Proxy Status:            OK, ip 10.42.1.237, 0 redirects active on ports 10000-20000, Envoy: external
Global Identity Range:   min 256, max 65535
Hubble:                  Ok              Current/Max Flows: 568/4095 (13.87%), Flows/s: 1.17   Metrics: Disabled
Encryption:              Disabled        
Cluster health:          3/3 reachable   (2026-12-25T06:29:52Z)   (Probe interval: 1m56.754608943s)
Name                     IP              Node                     Endpoints
Modules Health:          Stopped(0) Degraded(0) OK(75)
```

```text
KubeProxyReplacement Details:
  Status:               True
  Socket LB:            Enabled
  Socket LB Tracing:    Enabled
  Socket LB Coverage:   Full
  Devices:              eth1   192.168.1.11 fe80::a8c1:abff:fe5f:7d40 (Direct Routing)
  Mode:                 SNAT
  Backend Selection:    Random
  Session Affinity:     Enabled
  NAT46/64 Support:     Disabled
  XDP Acceleration:     Disabled
  Services:
  - ClusterIP:      Enabled
  - NodePort:       Enabled (Range: 30000-32767) 
  - LoadBalancer:   Enabled 
  - externalIPs:    Enabled 
  - HostPort:       Enabled
  Annotations:
  - service.cilium.io/node
  - service.cilium.io/node-selector
  - service.cilium.io/proxy-delegation
  - service.cilium.io/src-ranges-policy
  - service.cilium.io/type
…
```

### What happened

The lines to read:

| Line | Says |
|---|---|
| `KubeProxyReplacement: True [eth1 …]` | Services are in eBPF, attached on eth1 |
| `Routing: Network: Tunnel [vxlan] Host: BPF` | pod traffic between nodes in VXLAN; on the node, eBPF programs pass pod packets along, past iptables and the upper part of the host's network stack (eBPF host routing) |
| `IPAM` | addresses allocated from the node's PodCIDR |
| `Hubble: Ok` | the node's Hubble server runs inside the agent |
| `Cluster health` | how many nodes this agent can reach |

```quiz
question: "Why must devices be eth1 on these nodes?"
choices:
  - text: "eth1 is the fabric; eth0 is containerlab's management network, where NodePort and the tunnels don't belong"
    correct: true
    why: "Cilium attaches its programs and finds its node address on the devices you name."
  - text: "Cilium only supports devices named eth1"
    why: "devices takes any names or patterns; eth1 is simply where this fabric is."
  - text: "eth0 is too slow"
    why: "Speed is not the point; eth0 is a different network."
```

## Part 3 — Endpoints and identities

**Why.** Every pod Cilium manages is an *endpoint* with a node-local ID, and every endpoint carries a
security *identity*: a number for the set of its security-relevant labels, the same on every node.
Two pods with the same labels share one identity.

**Why a number and not the labels.** Cilium's documentation describes the alternative: lists of pod addresses on every node, rewritten whenever a pod starts or stops, possibly thousands of nodes several times a second. An identity is shared by all pods with the same labels, so starting one more of them only means finding a number that already exists ([Cilium: identity-based security](https://docs.cilium.io/en/v1.20/security/network/identity/)). Watch for that in the output below: look for endpoints that share a number.

```show
title: Two pods, two endpoints, two identities
text: Pod a on w1 and pod b on w2, each with its endpoint on its own node.
simulate:
  - caption: "You create pod a (role=client) on w1 and pod b (role=server) on w2. Each agent makes an endpoint for its pod and attaches cil_from_container at the host side of the pod's veth."
    ports:
      w1:eth1: {text: "endpoint a", tone: info}
      w2:eth1: {text: "endpoint b", tone: info}
  - caption: "Each label set gets a cluster-wide identity. The ipcache on every node maps b's address to b's identity."
    ports:
      w2:eth1: {text: "role=server", tone: ok}
  - caption: "a pings b: w1 tunnels the packet to w2 with a's identity in the VXLAN header, and w2 delivers it to b."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "ICMP a → b in VXLAN", color: "#2f9e44"}
```

**Predict.** If you started a second pod with exactly `role=server`, would it get a new identity?

**Task 3.** Create the two pods and read their endpoints.

```bash on:cp
cat /root/k8s/pods.yaml
kubectl apply -f /root/k8s/pods.yaml
kubectl wait --for=condition=Ready pod/a pod/b --timeout=180s
kubectl get pods -o wide
kubectl get ciliumendpoints
kubectl exec a -- ping -c 2 $(kubectl get pod b -o jsonpath='{.status.podIP}')
```

`nodeName` in the file pins each pod to a node. `kubectl get ciliumendpoints` lists the
`CiliumEndpoint` objects the agents write for their pods, with identity, state and addresses.
`$(…)` puts b's address, read with a `jsonpath` expression, into the ping command.

```text
NAME   READY   STATUS    RESTARTS   AGE   IP            NODE   NOMINATED NODE   READINESS GATES
a      1/1     Running   0          21s   10.42.1.154   w1     <none>           <none>
b      1/1     Running   0          21s   10.42.2.114   w2     <none>           <none>
NAME   SECURITY IDENTITY   ENDPOINT STATE   IPV4          IPV6
a      25195               ready            10.42.1.154   
b      33965               ready            10.42.2.114   
```

Then on w2, ask the agent:

```bash on:w2
cilium-dbg endpoint list
cilium-dbg identity list
cilium-dbg bpf ipcache list | head -20
```

```text
ENDPOINT   POLICY (ingress)   POLICY (egress)   IDENTITY   LABELS (source:key[=value])                                              IPv6   IPv4          STATUS   
           ENFORCEMENT        ENFORCEMENT                                                                                                                
925        Disabled           Disabled          4          reserved:health                                                                 10.42.2.166   ready   
933        Disabled           Disabled          33965      k8s:io.cilium.k8s.namespace.labels.kubernetes.io/metadata.name=default          10.42.2.114   ready   
                                                           k8s:io.cilium.k8s.policy.cluster=default                                                              
                                                           k8s:io.cilium.k8s.policy.serviceaccount=default                                                       
                                                           k8s:io.kubernetes.pod.namespace=default                                                               
                                                           k8s:role=server                                                                                       
2075       Disabled           Disabled          1          k8s:node.kubernetes.io/instance-type=k3s                                                      ready   
                                                           reserved:host                                                                                         
```

```text
ID      LABELS
1       reserved:host
2       reserved:world
3       reserved:unmanaged
4       reserved:health
5       reserved:init
6       reserved:remote-node
7       reserved:kube-apiserver
        reserved:remote-node
8       reserved:ingress
9       reserved:world-ipv4
10      reserved:world-ipv6
11      reserved:aggregate-cluster
12      reserved:aggregate-cluster-mesh
13      reserved:aggregate-world
14      reserved:aggregate-remote-node
…
25195   k8s:io.cilium.k8s.namespace.labels.kubernetes.io/metadata.name=default
        k8s:io.cilium.k8s.policy.cluster=default
        k8s:io.cilium.k8s.policy.serviceaccount=default
        k8s:io.kubernetes.pod.namespace=default
        k8s:role=client
33965   k8s:io.cilium.k8s.namespace.labels.kubernetes.io/metadata.name=default
        k8s:io.cilium.k8s.policy.cluster=default
        k8s:io.cilium.k8s.policy.serviceaccount=default
        k8s:io.kubernetes.pod.namespace=default
        k8s:role=server
…
```

```text
IP PREFIX/ADDRESS   IDENTITY
10.42.1.87/32       identity=4 encryptkey=0 tunnelendpoint=192.168.1.11 flags=hastunnel       
10.42.1.0/24        identity=2 encryptkey=0 tunnelendpoint=192.168.1.11 flags=hastunnel       
0.0.0.0/0           identity=2 encryptkey=0 tunnelendpoint=0.0.0.0 flags=<none>               
10.42.0.195/32      identity=6 encryptkey=0 tunnelendpoint=192.168.1.10 flags=hastunnel       
10.42.0.204/32      identity=20136 encryptkey=0 tunnelendpoint=192.168.1.10 flags=hastunnel   
10.42.1.154/32      identity=25195 encryptkey=0 tunnelendpoint=192.168.1.11 flags=hastunnel   
10.42.2.166/32      identity=4 encryptkey=0 tunnelendpoint=0.0.0.0 flags=<none>               
192.168.1.11/32     identity=6 encryptkey=0 tunnelendpoint=0.0.0.0 flags=<none>               
192.168.1.10/32     identity=7 encryptkey=0 tunnelendpoint=0.0.0.0 flags=<none>               
10.42.0.72/32       identity=51098 encryptkey=0 tunnelendpoint=192.168.1.10 flags=hastunnel   
10.42.0.113/32      identity=7777 encryptkey=0 tunnelendpoint=192.168.1.10 flags=hastunnel    
10.42.0.140/32      identity=4 encryptkey=0 tunnelendpoint=192.168.1.10 flags=hastunnel       
10.42.0.0/24        identity=2 encryptkey=0 tunnelendpoint=192.168.1.10 flags=hastunnel       
10.42.1.237/32      identity=6 encryptkey=0 tunnelendpoint=192.168.1.11 flags=hastunnel       
10.42.2.114/32      identity=33965 encryptkey=0 tunnelendpoint=0.0.0.0 flags=<none>           
10.42.2.223/32      identity=1 encryptkey=0 tunnelendpoint=0.0.0.0 flags=<none>               
192.168.2.12/32     identity=1 encryptkey=0 tunnelendpoint=0.0.0.0 flags=<none>               
```

### What happened

`cilium-dbg endpoint list` on w2 shows b's endpoint with its node-local ID, its identity number and
its labels with their `k8s:` source prefix, and a `reserved:host` endpoint for the node itself.
`identity list` shows the reserved identities (host 1, world 2, health 4, remote-node 6 and so on)
and the ones made from pod labels. The ipcache maps every pod address in the cluster, including a's
on w1, to its identity: that is how w2 knows who sent a packet.

```quiz
question: "Pod a's endpoint ID is 1234 on w1. What does that number mean on w2?"
choices:
  - text: "Nothing: endpoint IDs are local to the node that made them"
    correct: true
    why: "Identities are cluster-wide; endpoint IDs are not."
  - text: "It is a's identity on every node"
    why: "That's the identity number, a separate field."
  - text: "w2 uses it to reach a"
    why: "w2 routes by address and recognizes a by its identity in the ipcache."
```

## Part 4 — The maps behind the datapath, and their sizes

**Why.** Every decision the datapath makes is a lookup in an eBPF map: the ipcache you just read,
the Service table, connection tracking, and one policy map per endpoint. A map is created with a
fixed maximum number of entries, and, in Cilium's map documentation's words, "insertion beyond the
limit will fail". Knowing which maps there are and how big they may grow is the first step when a
busy node starts dropping or refusing.

**Why the sizes matter.** Every one of these maps is created with an upper limit, and an insertion beyond it fails ([Cilium: eBPF maps](https://docs.cilium.io/en/v1.20/network/ebpf/maps/)). So a table's size is settled in advance.

The effect of a full map is not an outage: what is already in it keeps working, and only the next new entry is refused, so the first sign is that some new connections or some new pods fail (the page doesn't describe this symptom; it follows from insertion failing). Knowing the limits before a cluster grows is cheaper than finding them that way.

**How.** `cilium-dbg map list` lists the maps the agent has open, with how many entries its cache
holds of each. The sizes come from the release's values:

| Map (on each node) | Holds | Size from |
|---|---|---|
| `cilium_ct4_global`, `cilium_ct_any4_global` | connection tracking: one entry per flow, Transmission Control Protocol (TCP) and the rest | `bpf.mapDynamicSizeRatio` (the chart's default `0.0025`: these maps may use 0.25% of the node's memory), or `bpf.ctTcpMax` / `bpf.ctAnyMax` |
| `cilium_snat_v4_external` | the masquerading translations | the same ratio, or `bpf.natMax` |
| `cilium_ipcache_v2` | every address the node knows, with its identity | 512k entries by default |
| `cilium_lb4_services_v2`, `cilium_lb4_backends_v3` | Service frontends and backends (the `service-lb` lab) | 64k by default (`bpf.lbMapMax`) |
| `cilium_policy_v3_<endpoint ID>` | one endpoint's policy: which identities may reach it, or it may reach, on which ports | `bpf.policyMapMax`, 16384 entries **per endpoint** |

The policy map is the one that grows with your policies: each entry is an identity, a direction and
a port, so a policy that allows many identities on many ports fills it quickly. `cilium-dbg bpf
policy get <endpoint ID>` prints one endpoint's map; the endpoint IDs come from `cilium-dbg endpoint
list`.

```show
title: Where a packet to pod b is looked up on w2
text: The maps w2's datapath reads for one packet arriving from w1, in order.
simulate:
  - caption: "The packet arrives from w1. The ipcache gives the source's identity (a's, from its address)."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "a → b", color: "#1c7ed6"}
    ports:
      w2:eth1: {text: "ipcache", tone: info}
  - caption: "Connection tracking finds or creates the flow's entry; then b's own policy map is asked: may this identity reach b on this port?"
    ports:
      w2:eth1: {text: "ct, policy map of b", tone: info}
  - caption: "No policy selects b yet, so b's map allows everything, and the packet is delivered."
    ports:
      w2:eth1: {text: "allowed", tone: ok}
```

**Predict.** How many entries will b's policy map have, with no policy in the cluster?

**Task 4.** On w2, list the agent's maps, find b's endpoint ID, and save its policy map to
`/root/b-policy.txt`.

```bash on:w2
cilium-dbg map list
cilium-dbg endpoint list -o json | jq -r '.[] | select(any(.status.identity.labels[]?; . == "k8s:role=server")) | .id'
```

The table of `cilium-dbg endpoint list` spreads an endpoint's labels over several lines, so the line
with `k8s:role=server` doesn't carry the ID. `-o json` prints each endpoint as one object, and
`jq` keeps the `id` of the one whose identity labels include `k8s:role=server`: b. Put that number
in place of `<ID>`:

```bash on:w2
cilium-dbg bpf policy get <ID> | tee /root/b-policy.txt
```

For example, from one run:

```text
Name                       Num entries   Num errors   Cache enabled
cilium_lb4_reverse_sk      0             0            true
cilium_auth_map            0             0            true
cilium_ct4_global          17            0            true
cilium_ct_any4_global      15            0            true
cilium_policy_v3_04090     10            0            true
cilium_policy_v3_01669     10            0            true
cilium_ipcache_v2          17            0            true
cilium_lb_affinity_match   0             0            true
cilium_lb4_services_v2     19            0            true
cilium_lb4_reverse_nat     7             0            true
cilium_devices             1             0            true
cilium_snat_v4_external    0             0            true
cilium_lxc                 4             0            true
cilium_lb4_source_range    0             0            true
cilium_lb4_backends_v3     7             0            true
cilium_lb4_maglev          0             0            true
cilium_lb4_affinity        0             0            true
cilium_runtime_config      256           0            true
cilium_policy_v3_00930     10            0            true
cilium_ratelimit_metrics   0             0            true
cilium_percpu_trace_id     0             0            true
cilium_ratelimit           0             0            true
cilium_metrics             unknown       0            false
cilium_node_map_v2         unknown       0            false
cilium_policystats         unknown       0            false
cilium_skip_lb4            unknown       0            false
cilium_l2_responder_v4     unknown       0            false
cilium_l2_responder_v6     unknown       0            false
```

```text
POLICY   DIRECTION   LABELS (source:key[=value])       PORT/PROTO   PROXY PORT   AUTH TYPE   BYTES   PACKETS   PREFIX   COOKIE
Allow    Ingress     ANY                               ANY          NONE         disabled    -       -         0        0
Allow    Ingress     reserved:aggregate-cluster        ANY          NONE         disabled    196     2         0        0
Allow    Ingress     reserved:aggregate-cluster-mesh   ANY          NONE         disabled    -       -         0        0
Allow    Ingress     reserved:aggregate-world          ANY          NONE         disabled    -       -         0        0
Allow    Ingress     reserved:aggregate-remote-node    ANY          NONE         disabled    -       -         0        0
Allow    Egress      ANY                               ANY          NONE         disabled    -       -         0        0
Allow    Egress      reserved:aggregate-cluster        ANY          NONE         disabled    -       -         0        0
Allow    Egress      reserved:aggregate-cluster-mesh   ANY          NONE         disabled    -       -         0        0
Allow    Egress      reserved:aggregate-world          ANY          NONE         disabled    -       -         0        0
Allow    Egress      reserved:aggregate-remote-node    ANY          NONE         disabled    -       -         0        0
```

### What happened

The map list names each map with its version (`_v2`, `_v3`) and how many entries the agent's cache
holds. Three of them are policy maps, `cilium_policy_v3_` and an endpoint ID padded to five digits:
one for each endpoint on w2 (b, the health endpoint and the node itself). `cilium_lb4_maglev` is
there with 0 entries: the Maglev table is filled only when Maglev is turned on, in the `service-lb`
lab. The maps marked `unknown` and `false` are ones the agent doesn't cache, so `map list` can't
count them.

b's policy map has 10 entries, all `Allow`: with no policy selecting b, each direction allows `ANY`
identity, plus one entry for each reserved aggregate (`reserved:aggregate-cluster` and the others).
The `BYTES` and `PACKETS` columns count what matched each entry: the 2 packets on
`reserved:aggregate-cluster` were a's traffic from inside the cluster. When a policy selects b, the
`ANY` entries go and one entry appears for each identity and port the policy allows: that is the
growth `bpf.policyMapMax` caps.

```quiz
question: "A namespace has 300 pods and a policy that lets 200 identities reach them on 100 ports each. Which limit is the one to check first?"
choices:
  - text: "bpf.policyMapMax, the entries of each endpoint's own policy map: 200 identities times 100 ports is 20,000, over its 16,384"
    correct: true
    why: "The policy map is per endpoint and holds one entry per identity, direction and port it allows."
  - text: "The ipcache's size"
    why: "300 pods add 300 addresses; the ipcache holds 512k by default."
  - text: "The Service tables"
    why: "No Service is involved; policy entries live in the endpoint's own map."
```

## Part 5 — Each node's pod range and the cluster's health

**Why.** Two more things the agent keeps for itself and that you read when something is wrong:
which pod range it hands addresses from, and whether it can reach every other node.

**How.** In `ipam.mode: kubernetes`, the range is the `Node` object's `spec.podCIDR`, set by k3s,
and the agent copies it into its own `CiliumNode` resource, under `spec.ipam.podCIDRs` (in the
chart's default mode, `cluster-pool`, the operator writes it there instead). The `CiliumNode` also
lists the node's addresses and its health endpoint.

Every agent also runs a *health endpoint*: a small endpoint with the reserved identity `health` (4),
which you saw in the endpoint list. Each node probes every other node's own address and its health
endpoint with Internet Control Message Protocol (ICMP) echoes and Hypertext Transfer Protocol (HTTP) requests to port 4240, and keeps the
results. `cilium-dbg status` sums them up in one line, `Cluster health`; the `cilium-health` client
inside the agent's container prints them node by node, with `cilium-health status`.

```show
title: The health probes between the nodes
text: Each agent asks every other node, and every other health endpoint, whether it answers.
simulate:
  - caption: "w1's agent probes cp and w2: their own addresses, and their health endpoints, by ICMP and HTTP to port 4240."
    send:
      - {path: [w1, leaf1, cp], label: "probe", color: "#1c7ed6"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "probe", color: "#1c7ed6"}
  - caption: "The others do the same. A node that answers on its own address but not on its health endpoint points at the pod network, not the fabric."
    ports:
      w1:eth1: {text: "3/3 reachable?", tone: info}
```

**Predict.** Which address will the health endpoint on w2 have: one from w2's pod range, or w2's own?

**Task 5.** Read w1's `CiliumNode` and the cluster's health from w1.

```bash on:cp
kubectl get node w1 -o jsonpath='{.spec.podCIDR}{"\n"}'
kubectl get ciliumnode w1 -o jsonpath='{.spec.ipam}{"\n"}{.spec.addresses}{"\n"}{.spec.health}{"\n"}'
```

`jsonpath` prints only the fields named; `{"\n"}` ends each with a new line.

```bash on:w1
cilium-dbg status | grep -E '^(Cilium health daemon|IPAM|Cluster health):'
crictl exec $(crictl ps -q --name '^cilium-agent$' --state Running | head -n 1) cilium-health status
```

`cilium-health` is in the agent's container, not on the node: `crictl ps -q --name '^cilium-agent$'
--state Running` prints the ID of w1's running agent container, and `crictl exec` runs the client in
it, the same way the `cilium-dbg` command on the nodes does.

For example, from one run:

```text
10.42.2.0/24
{"podCIDRs":["10.42.2.0/24"],"pools":{}}
[{"ip":"192.168.1.11","type":"InternalIP"},{"ip":"10.42.2.21","type":"CiliumInternalIP"}]
{"ipv4":"10.42.2.125"}
```

```text
Cilium health daemon:    Ok
IPAM:                    IPv4: 6/254 allocated from 10.42.2.0/24,
Cluster health:          3/3 reachable   (2026-12-25T23:24:49Z)   (Probe interval: 1m56.754608943s)
```

```text
Cluster health:    3/3 reachable   (2026-12-25T23:24:49Z)   (Probe interval: 1m56.754608943s)
Name               IP              Node                     Endpoints
  w1 (localhost)   192.168.1.11    1/1                      1/1
  cp               192.168.1.10    1/1                      1/1
  w2               192.168.2.12    1/1                      1/1
```

### What happened

The `Node` object's `spec.podCIDR`, set by k3s, and the `CiliumNode`'s `spec.ipam.podCIDRs` are the
same range, `10.42.2.0/24`: in `kubernetes` mode the agent copies it, and `pools` stays empty
(that field is for `multi-pool` mode). The `CiliumNode` lists two addresses: the node's own
`InternalIP`, `192.168.1.11`, and a `CiliumInternalIP` from the pod range, the address of
`cilium_host`. Its `health` address, `10.42.2.125`, is from the pod range too: the health endpoint
is a small endpoint like a pod.

`IPAM` counts the addresses w1 has handed out from that range. `Cluster health: 3/3 reachable`
means w1 reached all three nodes, itself included. `cilium-health status` gives the detail: for
each node, `1/1` under **Node** is the probe to its own address, and `1/1` under **Endpoints** the
probe to its health endpoint.

```quiz
question: "cilium-health status on w1 says w2's node address answers but w2's health endpoint doesn't. Where do you look next?"
choices:
  - text: "At the pod network toward w2: routes or tunnel to w2's pod range, and w2's agent and endpoints"
    correct: true
    why: "The node address answering rules out the fabric between the nodes; the health endpoint has a pod-range address, so its path is the pod network's."
  - text: "At the fabric links between the racks"
    why: "The node addresses cross the same links and answer, so the links work."
  - text: "Nowhere: the health endpoint is optional"
    why: "It is how Cilium tests pod-network paths between nodes; a failure there is a real symptom."
```

## Summary

- A node stays NotReady until a network plugin has written its configuration there. Here that plugin was Cilium, and you installed it.
- With no kube-proxy, nothing makes a Service address work until Cilium does. That is why the agent is given the API server's real address.
- Helm renders a chart with your values. An upgrade renders it again from the files you name, and the last file wins where two set the same key.
- Each agent reports its own node: how it handles Services, how it routes, and which address range it hands out.
- Every pod is an endpoint with an ID that means something only on its node, and carries an identity that means the same on every node.
- The datapath decides by looking things up in eBPF maps. Each map has a fixed maximum size, and a full map refuses new entries.
- Every agent probes every node and every health endpoint. A node that answers while its health endpoint doesn't points at the pod network, not the fabric.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Container Network Interface (CNI) plugin | The program that gives a node's pods their network; without one the node is NotReady | Concepts for this lab |
| Kube-proxy replacement | Cilium's eBPF programs doing kube-proxy's job for every Service type | Concepts for this lab |
| Chart, values, release | A package of templates, the settings that fill them, and one installed copy | Concepts for this lab |
| Mirror | A registry that containerd asks in place of the real one | Concepts for this lab |
| eBPF host routing | Pod packets passed through the node in eBPF, past iptables and the upper part of the host's stack | Part 2 — What the agent on w1 says |
| Endpoint ID | A number for one endpoint, valid only on the node that made it | Part 3 — Endpoints and identities |
| Security identity | A number for a set of security-relevant labels, the same on every node | Part 3 — Endpoints and identities |
| ipcache | The map from every known address to its identity | Part 3 — Endpoints and identities |
| Policy map | One endpoint's own table of the identities and ports it allows | Part 4 — The maps behind the datapath, and their sizes |
| Health endpoint | A small endpoint on each node, with a pod-range address, that the other nodes probe | Part 5 — Each node's pod range and the cluster's health |

## Verify

```console
labctl check cilium-fabric-install
```

## Security lens

- Every node trusts whatever reg serves under `quay.io/cilium/…`. Whoever can push there changes the
  code that programs every node. Notice it: `crictl images --digests` on a node, compared with the
  digests you expect. Stop it: let only the build pipeline write to the registry.
- The agent runs privileged in the host network and loads eBPF programs into the kernel. Notice it:
  `kubectl -n kube-system get ds cilium -o yaml | grep -n -A3 securityContext`. Stop it: only cluster
  administrators may change objects in `kube-system`, and the Helm values file is reviewed like code.
- VXLAN isn't encrypted: anyone on the fabric can read pod traffic (the `encryption` lab).

## Further consideration

1. Helm keeps every revision of the release. What would `helm rollback cilium 1 -n kube-system` do
   after a bad upgrade, and what wouldn't it undo?
2. Identities come from labels. Who in your organization can set labels on pods, and what does that
   mean for policies written for identities?

## Reference

- [Cilium 1.20: component overview](https://docs.cilium.io/en/v1.20/overview/component-overview/): the agent, `cilium-dbg`, the operator "not in the critical path", Hubble (Concepts)
- [Cilium 1.20: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/): `kubeProxyReplacement`, `k8sServiceHost` and `k8sServicePort` for clusters without kube-proxy, `cilium-dbg status --verbose` (Concepts, Part 2)
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): defaults of `routingMode`, `tunnelProtocol`, `ipam.mode` (`cluster-pool`), `kubeProxyReplacement`, `hubble.relay.enabled`, `hubble.ui.enabled`, `cgroup.*`, `rollOutCiliumPods` (Concepts)
- [Cilium 1.20: tuning guide](https://docs.cilium.io/en/v1.20/operations/performance/tuning/), "eBPF Host-Routing": past iptables and the upper host stack (Part 2)
- [Cilium 1.20: Kubernetes host-scope IPAM](https://docs.cilium.io/en/v1.20/network/concepts/ipam/kubernetes/): addresses from each node's PodCIDR (Concepts)
- [Cilium 1.20: system requirements](https://docs.cilium.io/en/v1.20/operations/system_requirements/): the BPF file system at `/sys/fs/bpf` keeping programs across agent restarts (Going deeper)
- [Cilium 1.20: terminology](https://docs.cilium.io/en/v1.20/gettingstarted/terminology/): endpoints and node-local IDs, identities, reserved identities, label sources (Part 3)
- [Cilium 1.20: eBPF maps](https://docs.cilium.io/en/v1.20/network/ebpf/maps/): the maps, their default limits and scope, "insertion beyond the limit will fail", `bpf-map-dynamic-size-ratio` (Part 4)
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): `bpf.mapDynamicSizeRatio` (0.0025), `bpf.policyMapMax` (16384), `bpf.ctTcpMax`, `bpf.natMax`, `bpf.lbMapMax`, `healthChecking` (Parts 4–5)
- [Cilium 1.20: `cilium-dbg map list`](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_map_list/), [`cilium-dbg bpf policy get`](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_policy_get/) (Part 4)
- [Cilium 1.20: troubleshooting, cluster connectivity health](https://docs.cilium.io/en/v1.20/operations/troubleshooting/), [`cilium-health status`](https://docs.cilium.io/en/v1.20/cmdref/cilium-health_status/) (Part 5)
- [Cilium 1.20: `cilium-dbg bpf ipcache`](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_ipcache/): addresses to identities (Part 3)
- [Cilium 1.20: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): tunnel mode by default, VXLAN, the source identity in the tunnel (Part 2, Part 3)
- [Helm: helm install](https://helm.sh/docs/helm/helm_install/) and [helm upgrade](https://helm.sh/docs/helm/helm_upgrade/): several `-f` files, "the last (right-most) file specified" has priority (Concepts)
- [Helm: using Helm](https://helm.sh/docs/intro/using_helm/): chart, release, revisions (Concepts)
- [k3s: basic network options](https://docs.k3s.io/networking/basic-network-options): `--flannel-backend=none`, `--disable-network-policy`, `--disable-kube-proxy` (Concepts)
- [k3s: private registry configuration](https://docs.k3s.io/installation/private-registry): `registries.yaml` mirrors, `--disable-default-registry-endpoint` (Concepts)
- [Kubernetes: mount propagation](https://kubernetes.io/docs/concepts/storage/volumes/#mount-propagation): `Bidirectional` and shared mounts (Going deeper)
- [Cilium blog: Cilium 1.6](https://cilium.io/blog/2019/08/20/cilium-16/), August 20, 2019: the first release to run without kube-proxy; rules walked one by one against a hash table (Concepts)
- [Google Cloud: GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2): implemented using Cilium (Introduction).
- [Microsoft Learn: Azure CNI Powered by Cilium in AKS](https://learn.microsoft.com/en-us/azure/aks/azure-cni-powered-by-cilium): Azure CNI's control plane with Cilium's data plane (Introduction).
- [Cilium's first commit](https://github.com/cilium/cilium/commit/7fa3c60eb7dbe7a5a4caea3aab0396f75a8b10c7), December 16, 2015; [CNCF: Cilium](https://www.cncf.io/projects/cilium/), graduated on October 11, 2023 (Introduction).
- [Helm: the history of the project](https://helm.sh/docs/community/history/): begun at Deis in 2015, Helm 3 in November 2019 (Introduction)
- [Helm: changes since Helm 2](https://helm.sh/docs/v3/faq/changes_since_helm2/), "Removal of Tiller": why the server went, rendering on the client, permissions from the kubeconfig file (Introduction, Concepts)
- [Cilium 1.20: identity-based security](https://docs.cilium.io/en/v1.20/security/network/identity/): address lists on every node against shared identities (Part 3)
