# Kubernetes networking: a map of the area

## Introduction

**What Kubernetes is.** Kubernetes runs containerized applications across a group of machines, a **cluster**, and keeps them running. Its documentation calls it "a portable, extensible, open source platform" for managing containerized workloads and services, and says it takes care of scaling and failover: if a container goes down, another one starts in its place. The name is Greek for helmsman or pilot, and the short form K8s counts the eight letters between the K and the s ([Kubernetes: Overview](https://kubernetes.io/docs/concepts/overview/)).

**The problem it hands the network.** That self-healing is exactly what makes a cluster's network hard. The applications run as small, short-lived units that are stopped, replaced and moved between machines all day, and each new one needs an address, a path to every other one, a stable name in front of it, and rules on who may talk to it. Nobody can keep up with that by hand, so the cluster does it itself. The first section below, "The problem: thousands of small computers that keep moving", steps through one such move.

**Where it came from.** Kubernetes was Google's third container manager, after the internal systems Borg and Omega, and its authors wrote up which of Borg's habits they kept and which they deliberately reversed ([Burns et al., 2016](https://research.google/pubs/borg-omega-and-kubernetes/)). Two choices in this lesson, an address per pod and label selectors in front of Services, are such reversals.

Google announced Kubernetes on June 6, 2014; it was conceived by three Google engineers, Joe Beda, Brendan Burns and Craig McLuckie. Version 1.0 followed on July 21, 2015, and Google offered it as the seed technology of the new Cloud Native Computing Foundation (CNCF) ([Wikipedia: Kubernetes, History](https://en.wikipedia.org/wiki/Kubernetes#History)).

**Where it's used today.** In the CNCF's survey of fall 2024, answered by 750 members of its community, 80% of organizations ran Kubernetes in production, up from 66% in 2023, and 93% were using, piloting or evaluating it ([CNCF, April 1, 2025](https://www.cncf.io/announcements/2025/04/01/cncf-research-reveals-how-cloud-native-technology-is-reshaping-global-business-and-innovation/)). In Stack Overflow's 2025 developer survey, 28.5% of all respondents had done extensive development work with Kubernetes in the past year ([Stack Overflow Developer Survey 2025, Technology](https://survey.stackoverflow.co/2025/technology)).

**Where this lesson fits.** This is the first lesson of the Kubernetes area and of its first module, Kubernetes networking basics. It names the four jobs a cluster network does and who does each one, without a lab. Then `platform-docker` takes one host's container network apart, the `platform-kubernetes` series builds a three-node cluster in two racks and takes each job apart in turn, and `platform-kubernetes-troubleshooting` puts the four jobs to work on tickets.

Every lab in this area runs **k3s**, a small Kubernetes distribution. The name plays on the abbreviation: Kubernetes is a 10-letter word written K8s, so something half the size in memory would be a 5-letter word, K3s, with no long form ([K3s documentation, "What is K3s?" and "What's with the name?"](https://docs.k3s.io/)).

## Before you start

- `hostnet-linux-namespaces` (required): network namespaces, virtual cables (`veth` pairs), bridges and Network Address Translation (NAT), built by hand. Everything in this area is made of those pieces.
- `containers-primer` (recommended): what a container is, a process in its own namespaces.
- The `containers-podman` series is optional for a network engineer who doesn't run servers. It runs containers as commands; this area takes their networks apart instead.

## The problem: thousands of small computers that keep moving

Picture a data center where servers appear and disappear all day. Each one needs an address, every one must reach every other, and the users' traffic must find "the web shop" even though the machines behind that name keep changing. That is a Kubernetes cluster's network.

Kubernetes runs applications as **pods**: one or more containers that share one network namespace and so one address. A pod is cheap and short-lived. A Deployment (a Kubernetes object) asks for a number of copies of a pod, and its controller creates a new pod whenever one goes missing. An operator who drains a **node**, one of the cluster's machines, for maintenance evicts every pod on it, and their replacements start on other nodes. A new pod is a new pod: it gets a new address, usually on a different node. Nobody configures a pod's address by hand, and nobody could keep up if they tried.

The Kubernetes Service documentation puts it plainly: pods are created and destroyed to match the state you asked for, each one gets its own address, and the set of pods behind an application at one moment can be different a moment later. Everything that wants to talk to "the web shop" has to cope with that.

**The pattern behind all four jobs.** Every job in this lesson is done the same way: a small program compares the state you asked for (a Deployment wants two web pods, a Service, the stable name in front of a set of pods, selects the pods labeled web) with the state it observes, and acts to close the gap. Burns and his co-authors call this a reconciliation loop, and give the reason for it: because every action is based on observation rather than on a remembered state diagram, a controller that crashes and restarts simply picks up where it left off ([Burns et al., 2016](https://research.google/pubs/borg-omega-and-kubernetes/)).

The cost is that the jobs are eventually consistent: for a moment after a pod moves, some node's rules still point at the old address. Keep that in mind when a test right after a change fails and the same test a second later passes.

So the cluster has to do, by itself and all the time, four jobs a network team would otherwise do with a spreadsheet, a routing design, a load balancer and a firewall. This lesson names those four jobs, says which piece of software does each, and shows where in this area you take each one apart.

```show
title: One pod moves, and four jobs must follow it
text: Step through a node being drained in the platform-kubernetes cluster, and see what has to change when its web pod starts again elsewhere.
simplifies: One client and one web pod; the control plane node, the fabric between the racks and the API server are left out. The old address is the w1 web pod from the platform-kubernetes-services lab; the node ranges are the series' plan.
stage:
  nodes:
    cli: {at: [300, 40], kind: host, label: "client pod"}
    old: {at: [60, 150], kind: host, label: "web pod 10.42.1.3"}
    new: {at: [540, 150], kind: host, label: "replacement web pod"}
    w1: {at: [60, 320], kind: server, label: "w1 · 10.42.1.0/24"}
    w2: {at: [540, 320], kind: server, label: "w2 · 10.42.2.0/24"}
  links: [cli-old, cli-new, old-w1, new-w2, w1-w2]
tables:
  what must change:
    columns: [job, state]
    rows: [["1 an address", "10.42.1.3 on w1"], ["2 pod to pod", "reach w1's /24"], ["3 the Service web", "lists 10.42.1.3"], ["4 policy", "rules hold 10.42.1.3"]]
simulate:
  - caption: An operator drains w1 for maintenance. Kubernetes evicts the web pod at 10.42.1.3, and its address goes back to w1's range.
    send: [{from: w1, to: old, label: evict}]
    ports: {old:w1: {text: deleted, tone: bad}}
  - caption: "The Deployment still wants its copies, so a replacement pod is scheduled, here on w2. Job 1: it needs a new address, from w2's range this time."
    send: [{from: w2, to: new, label: "an address in 10.42.2.0/24"}]
    tables: {what must change: {set: [["1 an address", "new, from 10.42.2.0/24"]]}}
  - caption: "Job 2: the client is on another node, and its packets must now reach a pod on w2, across the racks, with their addresses untouched."
    tables: {what must change: {set: [["2 pod to pod", "reach w2's /24"]]}}
  - caption: "Job 3: the client still asks for web by name. The Service's list of pods must drop 10.42.1.3 and add the new pod, or requests go to an address that is gone."
    send: [{from: cli, to: new, label: "http://web/"}]
    tables: {what must change: {set: [["3 the Service web", "lists the new pod"]]}}
  - caption: "Job 4: a policy that allowed traffic to the web pods named them by label, not address. Every node's filter rules must now hold the new address. Nobody typed any of these four changes; the cluster made them itself."
    tables: {what must change: {set: [["4 policy", "rules hold the new pod"]]}}
    ports: {new:w2: {text: "all four jobs done", tone: ok}}
```

```quiz
question: "A Deployment's pod on w1 is evicted and its replacement starts on w2. What happens to the old address, 10.42.1.3?"
choices:
  - text: "The replacement keeps 10.42.1.3, so nothing else has to change"
    why: "A replacement is a new pod with a new address, and on w2 it comes from w2's range, 10.42.2.0/24. 10.42.1.3 belongs to w1's range."
  - text: "It is gone; the new pod gets a new address, and the Service, routing and policy must follow it"
    correct: true
    why: "That is why the cluster needs the four jobs: nobody updates the address by hand, so each job has to notice the change itself."
  - text: "It stays reserved on w1 until an operator frees it"
    why: "The pod is deleted, and the network plugin gives its address back to w1's range; nobody frees it by hand."
```

## Concepts for this lesson

- **Node**: one machine (here, a lab container) that runs pods. A **control plane** node also runs the cluster's API server and controllers.
- **Pod**: the smallest thing Kubernetes runs: one or more containers sharing one network namespace and one IP address.
- **Container runtime**: the program on each node that creates pods and containers. In this area it is **containerd**, which the node agent (the **kubelet**) drives through the **Container Runtime Interface (CRI)**.
- **Container Network Interface (CNI) plugin**: an executable the runtime calls to give a new pod its interface, address and routes, and to take them away again.
- **Service**: a stable name and virtual address (a **ClusterIP**) in front of a changing set of pods.
- **kube-proxy**: the agent on each node that turns Services into packet rewriting rules.
- **NetworkPolicy**: a Kubernetes object that says which pods may talk to which; a **policy engine** on each node enforces it.
- **k3s**: a small, Apache-2.0-licensed Kubernetes distribution in one binary. Every lab in this area runs it.

```quiz
question: "A pod holds two containers: a web server listening on port 80 and a helper. How does the helper reach the web server?"
choices:
  - text: "On 127.0.0.1 port 80, because both containers share the pod's one network namespace"
    correct: true
    why: "A pod's containers share one namespace, so one loopback, one port space and one address, like two programs on one computer."
  - text: "On the web container's own IP address, which differs from the helper's"
    why: "The containers of one pod don't get an address each; the address belongs to the pod."
  - text: "Only through a Service in front of the web container"
    why: "A Service fronts a set of pods for other clients. Inside one pod, loopback is enough."
```

## Job 1: an address for every pod

**The plain idea.** When a new employee starts, someone gives them a desk, a phone extension and a badge before their first day. A pod gets the same treatment from its node before its first container runs.

**The rule.** The Kubernetes documentation states the model plainly: every pod in a cluster gets its own unique, cluster-wide IP address. All containers in a pod share it, the way two programs on one computer share that computer's address, and they reach each other on `127.0.0.1`. Nobody maps ports between pods and nodes.

**Why an address per pod, and not ports on the host.** Borg, Google's earlier system, gave every container on a machine the machine's one IP address and handed out unique port numbers at scheduling time. A container got a new port whenever it moved, so clients couldn't know a service's port in advance, port numbers couldn't be written into URLs, and ordinary DNS had to be replaced by home-grown naming.

Burns and his co-authors list this under "things to avoid", and say Kubernetes allocates an IP address per pod instead, so that network identity lines up with application identity and off-the-shelf software can keep its well-known ports, such as 80 for HTTP ([Burns et al., 2016, "Don't make the container system manage port numbers"](https://research.google/pubs/borg-omega-and-kubernetes/)).

The original Kubernetes networking design note adds the operational reasons: dynamically allocated ports complicate scheduling (ports become a scarce resource), are plagued by conflicts and exhaustion, and need proxies for programs that use standard naming. An address per pod lets a pod be treated much like a virtual machine or a physical host for port allocation, naming, service discovery and load balancing ([Kubernetes design proposal: Networking, "Model and motivation"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)). The cost is on the network side: every node needs a whole block of routable addresses, which is why the cluster needs jobs 1 and 2 at all.

**Why the containers of a pod share one namespace.** The same design note explains the shared loopback: containers in one pod reach each other on localhost, which is simple (ports are known in advance), secure (a port bound to localhost is visible inside the pod but never outside it) and fast.

It admits the price, too: two containers in a pod can't both use the same port, and none can have a private port. The note calls these minor, because the containers of a pod are meant to share resources and the user chooses what goes into a pod ([design proposal, "Container to container"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)).

The idea itself is Borg's: Borg's outer container, the "alloc", became the pod, and Kubernetes always runs a container inside a pod, even a lone one, because Borg's exceptions to that rule caused "much inconvenience" ([Burns et al., 2016](https://research.google/pubs/borg-omega-and-kubernetes/)).

**Who does it.** Kubernetes itself doesn't create a single interface. The kubelet asks the container runtime for a pod **sandbox**: the namespaces a pod lives in. containerd first makes a new, empty network namespace and pins it as a file under `/run/netns/` (named `cni-…`), so the namespace exists before any process runs in it. It then calls the CNI plugin with the instruction `ADD`, naming that file and the interface name `eth0`.

The plugin creates a `veth` pair, moves one end into the namespace as `eth0`, picks an address from the node's pod range with its **IP address management (IPAM)** part, and sets the pod's routes. Only when the network is ready does containerd start the sandbox's own process: the tiny **pause** container, which does nothing but sleep inside the namespace for the pod's whole life. Then the kubelet creates the pod's real containers, which join that same namespace.

That order, namespace, then `ADD`, then pause, is how containerd 2.x's `RunPodSandbox` is written: it creates the network namespace, sets up the pod network through CNI, and only then starts the sandbox (`internal/cri/server/sandbox_run.go` in containerd's source). If `ADD` fails, containerd tears the network down and removes the namespace again, and pause never starts.

**Why a separate plugin, and why CNI.** Only a few parts of the network model are implemented by Kubernetes itself. Kubernetes defines the APIs; the pod network is managed by a separate pod network implementation, which most Linux runtimes reach through CNI, hence the name CNI plugin ([Kubernetes: Services, load balancing, and networking](https://kubernetes.io/docs/concepts/services-networking/)).

Docker had published a plugin model of its own, libnetwork. Kubernetes chose CNI instead, partly because CNI was simpler, needed no daemon, and didn't call for a second key-value store beside the cluster's own (the fold below gives the full list of reasons).

<details class="deeper"><summary>Going deeper: why Kubernetes didn't use Docker's plugin model</summary>

Docker brought out its own plugin model, libnetwork and its Container Network Model, around the time Kubernetes' own very basic network plugins appeared, which Hockin dates to before version 1.0. Tim Hockin of Google explained in January 2016 why Kubernetes chose CNI instead, the model "put forth by CoreOS" ([Hockin, "Why Kubernetes doesn't use libnetwork"](https://kubernetes.io/blog/2016/01/why-kubernetes-doesnt-use-libnetwork/)).

His reasons: Docker's multi-host drivers needed a separate key-value store such as etcd, Consul or ZooKeeper beside the cluster's own, or Kubernetes would have had to imitate a low-level key-value interface on top of its own API; the drivers were told only an internal network ID, not the network's name, which made them hard to map onto another control plane; Docker's built-in container naming couldn't easily be turned off, and Kubernetes already had its own service naming and DNS; and CNI was far simpler, needed no daemon, followed "the UNIX philosophy of doing one thing well", could be wrapped into a customized plugin "with a simple shell script", which he said made it attractive for rapid development and iteration, and was at least plausibly usable across runtimes (CoreOS's rkt already supported it). The cost he named: containers started by plain docker run might not reach pods started by Kubernetes.

</details>

CNI's own project says why it exists: networking is highly environment-specific, many runtimes and orchestrators would otherwise each invent a way to make it pluggable, and one common interface avoids that duplication ([CNI README, "Why develop CNI?"](https://github.com/containernetworking/cni#why-develop-cni)). The interface is deliberately narrow: a plugin connects a container to the network, and removes what it allocated when the container goes. Everything else, Services and policy included, is somebody else's job, which is why this lesson has four jobs and not one.

| Step | Who | What it does |
|---|---|---|
| 1 | scheduler (control plane) | picks a node for the new pod |
| 2 | kubelet on that node | sees the pod, asks containerd for a sandbox over the CRI (`RunPodSandbox`) |
| 3 | containerd | creates the network namespace and pins it under `/run/netns/` |
| 4 | CNI plugin | `ADD`: veth pair, `eth0` in the pod, an address, routes |
| 5 | containerd | starts pause in the wired-up namespace; the sandbox is ready |
| 6 | kubelet, containerd | pull each image, then create and start the pod's containers in the same namespace |

The address belongs to the sandbox, not to any of your containers. If your application container crashes and the kubelet restarts it, the new container joins the same namespace, and `eth0` and its address are still there.

```show
title: A new pod gets its address
text: Step through pod duo's start on worker w1, from the scheduler's decision to its first container, with the names and address from one run of platform-kubernetes-pods.
simplifies: The API server sits between every pair of components and is left out; image pulls and the CNI result's way back to containerd are not shown.
stage:
  nodes:
    sched: {at: [40, 40], icon: "⚙", label: scheduler}
    kubelet: {at: [300, 40], kind: server, label: "kubelet · w1"}
    ctrd: {at: [300, 220], icon: "⚙", label: containerd}
    cni: {at: [560, 220], icon: "⚙", label: CNI plugin}
    pod: {at: [560, 40], kind: host, label: "pod duo"}
  links: [sched-kubelet, kubelet-ctrd, ctrd-cni, cni-pod, ctrd-pod]
tables:
  "pod duo":
    columns: [field, value]
    rows: [[network namespace, "none yet"], [eth0, "none yet"], [processes, "none yet"]]
simulate:
  - caption: The scheduler picks w1 for the new pod duo and records that choice through the API server.
    send: [{from: sched, to: kubelet, label: "bind duo → w1"}]
  - caption: The kubelet on w1 sees a pod bound to its node and asks containerd, over the CRI, for a pod sandbox.
    send: [{from: kubelet, to: ctrd, label: RunPodSandbox}]
  - caption: containerd creates a new network namespace and pins it as the file /run/netns/cni-7561…. Nothing runs in it yet, and it has only a loopback interface.
    ports: {ctrd:pod: {text: "empty netns", tone: info}}
    tables: {"pod duo": {set: [[network namespace, "/run/netns/cni-7561…"]]}}
  - caption: containerd runs the CNI plugin with the command ADD, the namespace's path and the interface name eth0.
    send: [{from: ctrd, to: cni, label: "ADD eth0"}]
  - caption: The plugin makes a veth pair, moves one end into the namespace as eth0, takes the next free address from w1's pod range, 10.42.1.0/24, and adds the pod's default route.
    send: [{from: cni, to: pod, label: "veth, 10.42.1.2/24"}]
    tables: {"pod duo": {set: [[eth0, "10.42.1.2/24"]]}}
  - caption: With the network ready, containerd starts the sandbox's own process, pause, inside the namespace, and tells the kubelet the sandbox exists.
    send: [{from: ctrd, to: pod, label: "start pause"}]
    ports: {ctrd:pod: null}
    tables: {"pod duo": {set: [[processes, "pause"]]}}
  - caption: Only now are the pod's own containers, web and sidecar, created and started, and they join the namespace that already has its address. If one of them crashes and restarts, the address stays, because it belongs to the sandbox.
    send: [{from: ctrd, to: pod, label: "start web, sidecar"}]
    tables: {"pod duo": {set: [[processes, "pause, web, sidecar"]]}}
    ports: {pod:cni: {text: "address kept", tone: ok}}
```

You do this by hand in `platform-kubernetes-pods`: find the pause container, list the namespace it lives in, and read the lease file the IPAM plugin wrote for the pod's address.

<details class="deeper"><summary>Going deeper: where a node's pod range comes from</summary>

The CNI plugin picks a pod's address from **its node's** range. That range is written on the Node object itself, in the field `spec.podCIDR` (and `spec.podCIDRs`, a list, for a cluster with both IPv4 and IPv6). Something has to fill it in when a node joins.

In most clusters that is the **node IPAM controller** inside the kube-controller-manager (its controller name is `node-ipam-controller`, on by default). It works from four flags:

| Flag | What it does |
|---|---|
| `--allocate-node-cidrs` | turns the allocation on; it needs `--cluster-cidr` |
| `--cluster-cidr` | the range all pods come from; k3s's default is `10.42.0.0/16` |
| `--node-cidr-mask-size` | how big each node's block is: by default a `/24` for IPv4 and a `/64` for IPv6 |
| `--cidr-allocator-type` | which allocator; the default is `RangeAllocator` |

The range allocator cuts the cluster range into blocks of the mask size and gives each new node the next free block when it registers (`AllocateNext` in its source). A node that already has a `spec.podCIDR` keeps it, and the allocator only marks that block as used. With k3s's defaults, a `/16` holds 256 blocks of `/24`, so the layout has room for 256 nodes, and each node's block holds 256 addresses, a few of which the plugin keeps for itself (the bridge's gateway, for one).

Because the next free block goes to whichever node registers next, a default cluster can give w1 and w2 each other's block on a different run. This module's labs avoid that. `cp`'s start script (`labs/k8s-basics/kubernetes/configs/cp.sh`) starts k3s with `--kube-controller-manager-arg allocate-node-cidrs=false`, which passes `allocate-node-cidrs=false` to the controller manager and so turns the allocator off.

A small loop then patches each node's `spec.podCIDR` by name as soon as it registers: `cp` gets `10.42.0.0/24`, `w1` `10.42.1.0/24` and `w2` `10.42.2.0/24`. flannel on each node waits for that field before it starts, so every run of the series has the same plan, and the sample outputs match yours.

</details>

```quiz
question: "In what order does containerd 2.x build a pod's sandbox?"
choices:
  - text: "Start pause, then create its network namespace, then call CNI ADD"
    why: "There is no pause process before the namespace exists. containerd creates and pins the namespace first, and pause starts last."
  - text: "Create the network namespace, call CNI ADD, then start pause in it"
    correct: true
    why: "That is RunPodSandbox's order in containerd's source: the namespace is pinned under /run/netns/, wired up by the plugin, and only then does the sandbox's pause process start."
  - text: "Call CNI ADD first, which creates the namespace, then start pause"
    why: "The plugin never creates the namespace. containerd hands it the path of one it already made, and the plugin wires it up."
```

```quiz
question: "pod duo's web container crashes and the kubelet restarts it. What happens to the pod's address, 10.42.1.2?"
choices:
  - text: "It stays, because eth0 and its address belong to the sandbox's namespace, not to the web container"
    correct: true
    why: "The restarted container joins the same namespace, which still has the veth and the address the CNI plugin put there."
  - text: "The CNI plugin runs ADD again and hands out the next free address"
    why: "Only a new sandbox gets ADD. Restarting one container inside an existing sandbox doesn't touch the network."
  - text: "The pod loses its address until the scheduler places it again"
    why: "A container restart happens on the same node, inside the same pod; the scheduler is not involved."
```

## Job 2: pod to pod, on any node, without NAT

**The plain idea.** Every desk phone in a company can dial every other desk phone directly by its extension, in any building. No operator rewrites the number on the way.

**The rule.** The Kubernetes model requires that pods can reach all other pods on any node without NAT, and that agents on a node (the kubelet, system daemons) can reach every pod on that node. So the address a pod sees on an incoming packet is the real address of the pod that sent it. That makes logs and policies simple, and it is the opposite of Docker's bridge networks, where NAT is on by default and every packet a container sends out of the host is masqueraded behind the host's address.

**Why no NAT.** The original networking design note puts it in terms of what a program sees. When a process in a pod asks the kernel for its own address, it gets the same address every peer sees its packets come from, so "ip addr show" tells the truth, and software that registers its own address with a directory, or hands addresses to other programs, works unchanged.

In the standard Docker model the note compares against, a container saw only its private address ("in the 172-dot space") while its peers saw connections come from a different address, so "you can never self-register anything from a container" ([Kubernetes design proposal: Networking, "Pod to pod"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)).

The note also records the alternative the designers turned down: a private address per container inside each pod, rejected as harder to build and reason about, and because it would break self-registration again.

**Who does it.** The same CNI plugin (or the daemon behind it) also makes pod addresses reachable between nodes. There are two families of answer:

- **Overlay**: wrap each pod packet in an outer packet between the node addresses. k3s's default, **flannel**, uses Virtual Extensible LAN (VXLAN) encapsulation, so the fabric only ever sees node-to-node traffic. The price is 50 bytes of headers on every packet (the pod's own Ethernet header, 14 bytes, plus an outer IPv4 header, 20, User Datagram Protocol (UDP) header, 8, and VXLAN header, 8) and a pod Maximum Transmission Unit (MTU) that is 50 bytes smaller.
- **Native routing**: tell the fabric where each node's pod range is, usually with the Border Gateway Protocol (BGP), so pod packets travel unwrapped. Calico and Cilium both do this.

Both families are as old as Kubernetes. The original design note describes Kubernetes' own Google Compute Engine setup scripts using cloud routes that sent an extra 256 addresses to each virtual machine, plain native routing; for everywhere else, it already pointed at flannel, Open vSwitch with Generic Routing Encapsulation (GRE) or VXLAN tunnels, and Calico, which "uses BGP to enable real container IPs" ([design proposal, "Implementation"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)). The model says what must be true and leaves the how open, which is why this area can swap one plugin for another later without changing a single pod.

```show
title: A pod packet crosses racks inside VXLAN
text: Step through a request from a pod on cp (rack 1) to a pod on w2 (rack 2) on flannel's VXLAN overlay, with the addresses from one capture in platform-kubernetes-pod-network.
simplifies: The fabric (two leaves and a spine) is drawn as one router; ARP and the reply are not shown.
stage:
  nodes:
    podA: {at: [40, 40], kind: host, label: "pod 10.42.0.3"}
    cp: {at: [40, 220], kind: server, label: "cp 192.168.1.10"}
    fab: {at: [300, 220], kind: router, label: fabric}
    w2: {at: [560, 220], kind: server, label: "w2 192.168.2.12"}
    podB: {at: [560, 40], kind: host, label: "pod 10.42.2.2"}
  links: [podA-cp, cp-fab, fab-w2, w2-podB]
simulate:
  - caption: The pod sends to 10.42.2.2. Its only route is the default, so the packet goes down its veth into cp.
    send: [{from: podA, to: cp, label: "10.42.0.3 → 10.42.2.2"}]
  - caption: cp's routing table says 10.42.2.0/24 lives behind the flannel.1 VXLAN device. flannel.1 wraps the pod's frame in UDP port 8472, VXLAN network identifier 1, from cp's address to w2's.
    ports: {cp:fab: {text: "+50 B VXLAN", tone: info}}
  - caption: The fabric routes the outer packet like any node-to-node traffic. It never learns a pod address.
    send: [{from: cp, to: fab, label: "192.168.1.10 → 192.168.2.12 UDP 8472"}, {from: fab, to: w2, label: "UDP 8472"}]
  - caption: w2 strips the outer headers and finds the original pod packet, source 10.42.0.3 unchanged, and delivers it down the veth to the far pod. No NAT happened anywhere.
    send: [{from: w2, to: podB, label: "10.42.0.3 → 10.42.2.2"}]
    ports: {cp:fab: null, w2:podB: {text: "source unchanged", tone: ok}}
```

You capture this overlay on the fabric links in `platform-kubernetes-pod-network`, and find out why the pod MTU is 50 bytes smaller than the node's.

```quiz
question: "The pod on w2 logs every request it gets. Which source address does it log for the request from the pod on cp?"
choices:
  - text: "192.168.1.10, cp's own address, because the packet left cp"
    why: "cp's address is only on the outer VXLAN header. w2 removes that header before it delivers the pod packet."
  - text: "10.42.0.3, the sending pod's own address"
    correct: true
    why: "The Kubernetes model forbids NAT between pods. flannel wraps the packet instead of rewriting it, so the inner source arrives unchanged."
  - text: "The address of the leaf or spine that routed it"
    why: "The fabric only routes the outer packet between cp and w2; it never rewrites or even sees the pod addresses."
```

```quiz
question: "Why does the Kubernetes model forbid NAT between pods, when Docker's bridge networks masquerade everything leaving the host?"
choices:
  - text: "So that every pod sees the real address of the pod that sent each packet, and policies and logs can trust it"
    correct: true
    why: "In a cluster pods are addressed across many nodes. A rewritten source would hide who is talking, and a policy that allows one pod by address could not work."
  - text: "Because NAT is too slow for a cluster's traffic"
    why: "Speed is not the reason the model gives. kube-proxy itself uses NAT for Services; it is pod-to-pod traffic that must keep its addresses."
  - text: "Because pod addresses are public addresses that the Internet can route"
    why: "Pod ranges such as 10.42.0.0/16 are private. The rule is about traffic inside the cluster, not about the Internet."
```

## Job 3: Services, a stable name in front of moving pods

**The plain idea.** Customers call the help desk's one published number. Behind it, a switchboard rings whichever agents are at their desks today. Agents come and go; the number stays.

**The rule.** A Service gives a set of pods (chosen by a label selector) one name and one virtual address, the ClusterIP, plus a list of the current pods, kept in **EndpointSlices**. No interface anywhere owns a ClusterIP and no router has a route to it.

**Who does it.** **kube-proxy**, on every node, watches Services and EndpointSlices and writes rules in that node's kernel. In its default mode those are iptables NAT rules: a packet to the ClusterIP gets its destination rewritten to one chosen pod, on the sending node, before routing, and connection tracking remembers the choice for the rest of the connection. **CoreDNS**, running as pods itself, answers the Service's name (`web.default.svc.cluster.local`) with the ClusterIP.

**Why a virtual address, and not just DNS with every pod's address.** The obvious design is round-robin DNS: publish one record per pod and let clients pick. The Kubernetes documentation answers that question itself. DNS implementations have a long history of ignoring record lifetimes (TTLs) and caching answers after they should have expired; some applications look a name up once and keep the answer forever; and even with well-behaved clients, the very short TTLs a moving set of pods would need could put a load on DNS that is hard to manage ([Kubernetes: Virtual IPs and service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/)).

A ClusterIP never changes, so a stale cache can't hurt. The cost is the machinery of this job: rules on every node, rewritten whenever a pod changes.

**Why a label selector, and not a list of members.** A Service doesn't name its pods; it names a label, and whatever pods carry it are members. Borg grouped tasks into rigid numbered vectors, and Burns and his co-authors write that they "came to regret its rigidity"; Kubernetes uses labels and selectors instead, so sets can overlap and change at any time.

Their example is one an operator will use: remove a label from a misbehaving pod and it leaves the Service at once, while its Deployment starts a replacement and the old pod stays up to be debugged ([Burns et al., 2016](https://research.google/pubs/borg-omega-and-kubernetes/)). The flip side is that a typo in a label silently empties the Service.

CoreDNS wasn't the first server to do this job. It replaced an older add-on, kube-dns, as the default in Kubernetes 1.13 (see the fold below), and the Service in front of it still has the old name.

<details class="deeper"><summary>Going deeper: where CoreDNS came from</summary>

The cluster's DNS server was originally the kube-dns add-on, a pod of three containers (kubedns, dnsmasq and a sidecar), and a security hole in dnsmasq once forced a Kubernetes patch release. CoreDNS, a general-purpose DNS server built from plugins, reached general availability for Kubernetes in 1.11 with the stated aim of fixing kube-dns's reliability, flexibility and security concerns, and replaced kube-dns as the default in Kubernetes 1.13, as "a single executable and a single process" ([Kubernetes blog: CoreDNS GA](https://kubernetes.io/blog/2018/07/10/coredns-ga-for-kubernetes-cluster-dns/); [Kubernetes 1.13 release announcement](https://kubernetes.io/blog/2018/12/03/kubernetes-1-13-release-announcement/)).

</details>

```show
title: A request to a Service is rewritten on the sending node
text: Step through the pod cli on cp fetching http://web/ from a Service with two pods, with the addresses from one run of platform-kubernetes-services.
simplifies: DNS is one exchange; kube-proxy's chain-by-chain walk is folded into one rewrite. Your ClusterIP will differ, since each Service gets a random one from 10.43.0.0/16.
stage:
  nodes:
    client: {at: [40, 40], kind: host, label: "cli 10.42.0.3"}
    dns: {at: [300, 40], kind: server, label: CoreDNS}
    cp: {at: [40, 220], kind: server, label: "cp · kube-proxy rules"}
    web1: {at: [560, 140], kind: host, label: "web pod 10.42.2.2"}
    web2: {at: [560, 300], kind: host, label: "web pod 10.42.1.3"}
  links: [client-dns, client-cp, cp-web1, cp-web2]
tables:
  conntrack on cp:
    columns: [original destination, rewritten to]
    rows: [["10.43.198.167:80", "nothing yet"]]
simulate:
  - caption: cli asks CoreDNS for web. The answer is the Service's ClusterIP, 10.43.198.167, an address no interface owns.
    send: [{from: client, to: dns, label: "web?"}, {from: dns, to: client, label: "10.43.198.167"}]
  - caption: cli connects to 10.43.198.167 port 80. The packet enters cp's kernel through the pod's veth.
    send: [{from: client, to: cp, label: "→ 10.43.198.167:80"}]
  - caption: kube-proxy's NAT rules on cp pick one of the Service's two pods, each with probability 0.5, and rewrite the destination before routing. Connection tracking records the choice.
    tables: {conntrack on cp: {set: [["10.43.198.167:80", "10.42.2.2:80"]]}}
  - caption: cp routes the rewritten packet to the chosen pod on w2 as ordinary pod-to-pod traffic. The reply is rewritten back, so cli only ever sees 10.43.198.167.
    send: [{from: cp, to: web1, label: "→ 10.42.2.2:80"}]
    ports: {cp:web1: {text: chosen, tone: ok}}
```

Getting traffic in from **outside** the cluster is part of this job too: a NodePort opens the Service on every node's address, a LoadBalancer Service gets an address that something announces to the network (MetalLB over BGP in `platform-kubernetes-bgp-fabric`), and an Ingress or Gateway API controller routes HTTP by host name and path (`platform-kubernetes-ingress`). You read kube-proxy's chains and the conntrack entries in `platform-kubernetes-services`.

<details class="deeper"><summary>Going deeper: what an EndpointSlice holds</summary>

A Service's list of pods isn't stored in the Service. The EndpointSlice controller in the control plane watches the pods that match the Service's selector and writes them into one or more **EndpointSlice** objects. kube-proxy on every node reads those, not the pods. In `platform-kubernetes-services`, `kubectl get endpointslices -l kubernetes.io/service-name=web` shows one slice, `web-6k67l`, with the endpoints `10.42.2.2,10.42.1.3` on port 80.

| Field | What it says |
|---|---|
| label `kubernetes.io/service-name` | which Service the slice belongs to; this is how you (and kube-proxy) find all slices of one Service |
| label `endpointslice.kubernetes.io/managed-by` | who writes the slice; the built-in controller sets `endpointslice-controller.k8s.io` |
| `addressType` | `IPv4` or `IPv6`; one slice holds one type, so a dual-stack Service has at least two |
| `ports` | the port list, which applies to every endpoint in the slice |
| `endpoints[].addresses` | the pod's address |
| `endpoints[].conditions` | `serving`, `terminating` and `ready` (below) |
| `endpoints[].nodeName` | the node the pod runs on |
| `endpoints[].zone` | the zone of that node, taken from the node's `topology.kubernetes.io/zone` label |

**The three conditions.** `serving` follows the pod's own `Ready` condition: it passes its readiness check. `terminating` is set as soon as the pod is deleted, usually before its containers have exited. `ready` is a shortcut for "serving and not terminating". kube-proxy sends Service traffic to ready endpoints. One exception: with a `Local` traffic policy, if every local endpoint is terminating, it forwards to those terminating endpoints, so a node that is scaling down can drain its connections gracefully.

**Size.** By default the controller puts at most 100 endpoints in one slice; the kube-controller-manager flag `--max-endpoints-per-slice` changes that, up to 1000. A Service with 250 pods gets at least three slices, and kube-proxy merges them. Smaller slices mean a change to one pod rewrites a small object instead of one huge list sent to every node.

**Why slices replaced one list.** Before EndpointSlices, a Service's members lived in a single Endpoints object. The EndpointSlice design proposal (Kubernetes Enhancement Proposal 752, created in June 2019) explains what went wrong: any change to one pod recomputed the whole object, wrote it to the cluster's store (etcd) and sent it to every kube-proxy.

etcd rejects objects over a size limit (1.5 MB by default), so a big enough Service stopped updating at all, and during a rolling upgrade the work grew with the square of the number of endpoints, multiplied by the number of nodes watching ([KEP-752, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices)). EndpointSlices became stable in Kubernetes 1.21, and the old Endpoints API has been deprecated since 1.33 ([Kubernetes: Service](https://kubernetes.io/docs/concepts/services-networking/service/)).

**Zones in this module.** Each node's start script sets `topology.kubernetes.io/zone`: `rack1` on `cp` and `w1`, `rack2` on `w2`. So in the series, the endpoint `10.42.1.3` carries `nodeName: w1`, `zone: rack1`, and `10.42.2.2` carries `nodeName: w2`, `zone: rack2`. `svc-fabric-traffic-policy`, in the Service data planes module, uses those zones to prefer backends in the client's own rack (`trafficDistribution: PreferSameZone`).

</details>

<details class="deeper"><summary>Going deeper: the pod's search list and ndots</summary>

The kubelet writes each pod's `/etc/resolv.conf`. In `platform-kubernetes-services`, `kubectl exec cli -- cat /etc/resolv.conf` shows:

```text
search default.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.43.0.10
options ndots:5
```

| Line | What it means |
|---|---|
| `nameserver 10.43.0.10` | the ClusterIP of the `kube-dns` Service in front of CoreDNS (k3s's default `--cluster-dns`) |
| `search …` | the suffixes the resolver tries: the pod's own namespace first (`default`), then all Services, then the cluster domain |
| `options ndots:5` | a name with fewer than five dots is tried with each search suffix **before** it is tried as written |

**Why it works for short names.** `web` has no dots, so the resolver tries `web.default.svc.cluster.local` first, and CoreDNS answers it with the ClusterIP. `web.prod` (one dot) becomes `web.prod.svc.cluster.local` on the second suffix, which is how a pod reaches a Service in another namespace. A bare `web` from a pod in namespace `prod` finds that namespace's `web`, not `default`'s.

**What it does to an external name.** `www.kubernetes.io` has two dots, fewer than five, so the resolver tries `www.kubernetes.io.default.svc.cluster.local`, then `www.kubernetes.io.svc.cluster.local`, then `www.kubernetes.io.cluster.local`, each answered "no such name" by CoreDNS, and only then `www.kubernetes.io` itself, which CoreDNS forwards to the upstream server. That is three wasted round trips before the real one, and each record type the application asks for (an IPv4 A record, an IPv6 AAAA record) walks the same list. On Linux the default `ndots` is 1; Kubernetes writes 5.

**Ways around it.** A name with a final dot, `www.kubernetes.io.`, is already complete, so the resolver skips the search list. A pod can lower `ndots` for itself through `spec.dnsConfig.options`. On the server side, CoreDNS's `autopath` plugin follows the search path itself and answers the first query with the final result, which saves the client the extra round trips.

</details>

```quiz
question: "cli on cp reaches the pod 10.42.2.2 on port 80 directly, but not the Service web in front of it. Where do you look first?"
choices:
  - text: "flannel's VXLAN device on cp, because the overlay must be broken"
    why: "The pod's own address works, so packets already cross to w2. The overlay is fine; the problem is in front of it."
  - text: "The Service's EndpointSlice, then kube-proxy's NAT rules on cp, the sending node"
    correct: true
    why: "Job 3 turns the ClusterIP into a pod address on the sending node. An empty or stale endpoint list, or missing rules on cp, stops the Service while the pod address still works."
  - text: "The NAT rules on w2, the node where the chosen pod runs"
    why: "kube-proxy rewrites the destination on the node the packet comes from. w2 only ever sees a packet already addressed to 10.42.2.2."
```

```quiz
question: "A pod in namespace default looks up www.kubernetes.io, with the resolv.conf shown in this section. What does its resolver ask first?"
choices:
  - text: "www.kubernetes.io, because the name already has dots"
    why: "That would be true with Linux's default ndots of 1. With ndots:5, a name with only two dots is tried with the search suffixes first."
  - text: "www.kubernetes.io.default.svc.cluster.local"
    correct: true
    why: "Two dots is fewer than five, so the first search suffix is tried first; the name as written is tried only after all three suffixes fail."
  - text: "Nothing; CoreDNS refuses names outside cluster.local"
    why: "CoreDNS answers cluster names itself and forwards every other name to an upstream server."
```

## Job 4: policy, who may talk to whom

**The plain idea.** By default every desk phone can call every other one. A company that wants payroll's phones to take calls only from finance writes that down as a rule, and the switchboard enforces it.

**The rule.** With no NetworkPolicy, every pod accepts traffic from everywhere. A NetworkPolicy selects pods and lists what is allowed in (ingress) or out (egress); once a pod is selected for a direction, everything not allowed in that direction is dropped. Rules only allow, and several policies add up.

**Who does it.** Kubernetes only stores the policy object; the network plugin's policy engine enforces it in each node's kernel. A cluster whose plugin has no policy engine accepts NetworkPolicy objects and silently ignores them. k3s ships one: an embedded controller based on **kube-router**, which turns each policy into iptables rules and IP sets on every node.

**An API without an enforcer.** As with pod networking, Kubernetes defines the NetworkPolicy API, and the pod network implementation generally enforces it; some simpler implementations don't ([Kubernetes: Services, load balancing, and networking](https://kubernetes.io/docs/concepts/services-networking/)). What that buys is that each plugin enforces policy with its own data path: iptables and IP sets here, something else in another plugin, behind the same API.

The trade-off is the silent failure above: the API server accepts a policy whether or not anything on the nodes will ever enforce it, and the documentation doesn't say why it doesn't refuse one instead.

<details class="deeper"><summary>Going deeper: when NetworkPolicy became stable</summary>

The NetworkPolicy API was promoted to stable in Kubernetes 1.7, released on June 30, 2017, described then as rules "governing which pods can communicate with each other", implemented through a network plugin ([Kubernetes 1.7 release blog](https://kubernetes.io/blog/2017/06/kubernetes-1-7-security-hardening-stateful-application-extensibility-updates/)).

</details>

```show
title: An egress policy that forgot DNS
text: Step through a frontend pod that may send only TCP port 80 to the database pods, and its request to http://db/.
simplifies: One policy, drawn as a gate on the node; the database's own ingress policy is not shown.
stage:
  nodes:
    fe: {at: [40, 40], kind: host, label: "frontend pod"}
    node: {at: [300, 140], kind: server, label: "node · policy rules"}
    dns: {at: [560, 40], kind: server, label: CoreDNS}
    db: {at: [560, 240], kind: host, label: "db pod"}
  links: [fe-node, node-dns, node-db]
simulate:
  - caption: "A NetworkPolicy selects the frontend pod for egress and allows only TCP port 80 to pods labeled app: db. The policy engine writes that into the node's rules."
    ports: {node:fe: {text: "egress: TCP 80 to db only", tone: info}}
  - caption: The frontend first has to look up the name db, a UDP port 53 query to CoreDNS. No rule allows it, so the node drops it.
    send: [{from: fe, to: node, label: "DNS db? UDP 53"}]
    ports: {node:dns: {text: dropped, tone: bad}}
  - caption: Without an address the frontend never even tries the TCP connection the policy allows. The fix is a second egress rule for DNS to CoreDNS; then the lookup and the request both pass.
    ports: {node:dns: {text: "allowed after fix", tone: ok}, node:db: {text: "TCP 80 allowed", tone: ok}}
```

You write policies, and meet exactly this mistake, in `platform-kubernetes-network-policy`.

```quiz
question: "A colleague says: our pods reach each other across nodes, so our NetworkPolicies must be working. What's wrong with that?"
choices:
  - text: "Nothing; if policy were broken, cross-node traffic would be dropped"
    why: "With no policy, or with a plugin that has no policy engine, everything is allowed. Working reachability is what you would see either way."
  - text: "Reachability proves job 2 works; it says nothing about job 4, which only shows when something should be blocked"
    correct: true
    why: "Policies only ever remove traffic. To test them, try a connection a policy should forbid and check that it fails."
  - text: "Policies only apply to traffic within one node, so cross-node traffic can't test them"
    why: "The policy engine runs on every node and filters pod traffic wherever it comes from, same node or not."
```

```quiz
question: "A policy selects the frontend pod for egress and allows only TCP port 80 to the db pods. What happens to the frontend's UDP port 53 query to CoreDNS?"
choices:
  - text: "It passes, because DNS is cluster infrastructure and policies never block it"
    why: "Policies have no exception for DNS. CoreDNS is just more pods behind a Service, and its traffic is filtered like any other."
  - text: "It is dropped, because once a pod is selected for egress, everything not allowed is dropped"
    correct: true
    why: "Selecting the pod for egress turns its outgoing traffic into allow-list only; with no rule for UDP 53 to CoreDNS, the lookup fails before the allowed TCP connection is ever tried."
  - text: "It passes, because only TCP is filtered by NetworkPolicy"
    why: "A NetworkPolicy rule can name TCP, UDP or SCTP ports; an egress policy that lists only TCP 80 leaves UDP 53 not allowed."
```

## Who does each job in this module's cluster

Each job has several possible implementations, and a cluster mixes and matches. The `platform-kubernetes` series runs k3s with its defaults, so you learn one complete, working stack before the later modules swap pieces out.

k3s exists to make that stack small. Its project describes it as a fully compliant Kubernetes distribution that runs every control plane component in a single binary and process and bundles containerd, flannel, CoreDNS, Traefik, a service load balancer and kube-router's policy controller, "batteries-included" ([K3s documentation, "What is K3s?"](https://docs.k3s.io/)). Because it is a compliant distribution, the four jobs work in it exactly as in any other cluster; k3s only chooses a default component for each.

| Job | Component in k3s here | Where it lives | Taken apart in |
|---|---|---|---|
| 1 Pod addresses | containerd + flannel's CNI plugin, one /24 per node | every node | `platform-kubernetes-pods` |
| 2 Pod to pod | flannel, VXLAN backend | every node (`flannel.1`) | `platform-kubernetes-pod-network` |
| 3 Services | kube-proxy, iptables mode; CoreDNS | every node; CoreDNS pods | `platform-kubernetes-services` |
| 3 Into the cluster | MetalLB (BGP to the leaves); Traefik (Ingress, Gateway API) | pods | `platform-kubernetes-bgp-fabric`, `platform-kubernetes-ingress` |
| 4 Policy | kube-router's policy controller, iptables and IP sets | every node | `platform-kubernetes-network-policy` |

```show
title: One cluster, four jobs, five components
text: Step through the k3s cluster of the platform-kubernetes series and see which component takes which job.
simplifies: One worker stands for all three nodes; the API server and the scheduler are folded into "control plane".
stage:
  nodes:
    cp: {at: [40, 40], kind: server, label: control plane}
    ctrd: {at: [300, 40], icon: "⚙", label: containerd + CNI}
    flannel: {at: [560, 40], icon: "⚙", label: flannel}
    kp: {at: [300, 240], icon: "⚙", label: kube-proxy}
    kr: {at: [560, 240], icon: "⚙", label: policy engine}
    node: {at: [40, 240], kind: server, label: "worker's kernel"}
  links: [cp-ctrd, ctrd-flannel, ctrd-node, kp-node, kr-node, flannel-node]
simulate:
  - caption: "Job 1: a pod is bound to the worker. containerd and the CNI plugin give it a namespace, a veth and an address."
    send: [{from: cp, to: ctrd, label: "new pod"}, {from: ctrd, to: node, label: "veth + address"}]
  - caption: "Job 2: flannel has told every node which /24 each node holds, and its VXLAN device carries pod traffic between nodes."
    send: [{from: flannel, to: node, label: "routes + flannel.1"}]
  - caption: "Job 3: kube-proxy watches Services and EndpointSlices and writes NAT rules into the same kernel."
    send: [{from: kp, to: node, label: "NAT rules"}]
  - caption: "Job 4: the policy engine turns NetworkPolicy objects into filter rules and IP sets. All four jobs end as state in one Linux kernel, which is why every lab reads it with ip, nft, iptables and conntrack."
    send: [{from: kr, to: node, label: "filter rules"}]
    ports: {node:kr: {text: "all four jobs", tone: ok}}
```

**From symptom to job.** When "the app can't reach X", the job tells you where to look, and the order matters: test the lower jobs first, because each one stands on the one before.

1. Does the pod have an address at all (`kubectl get pod -o wide` shows its IP)? If not, look at job 1: the runtime and the CNI plugin, and the pod's events.
2. Can it reach another pod's address, on its own node and on another node? Failing only across nodes points at job 2: the overlay or routing, or the fabric under it.
3. Does the pod's address work but the Service's name or ClusterIP doesn't? Then job 3: does the name resolve, does the Service select any pods, and are the node's NAT rules there?
4. Do some pairs of pods talk while others, just as reachable, can't? Then check job 4: which policies select either pod, in which direction.

Each step has more than one possible cause, so the job narrows where to look; it doesn't name the fault. A name that won't resolve, for example, can be CoreDNS itself, the `kube-dns` Service in front of it, a wrong namespace in the name, or a policy that blocks UDP port 53.

```quiz
question: "A new pod on w1 reaches pods on w1, but no pod on w2 or cp. Which job do you check first?"
choices:
  - text: "Job 1, because the pod's address must be wrong"
    why: "The pod already talks to its neighbors on w1, so it has a working address and interface."
  - text: "Job 2: the overlay or routing between nodes, and the fabric under it"
    correct: true
    why: "Local traffic works and only traffic between nodes fails, which is exactly the part job 2 does."
  - text: "Job 3, because Services connect pods on different nodes"
    why: "The pod fails on plain pod addresses, without any Service involved; kube-proxy only rewrites traffic sent to a ClusterIP."
```

```quiz
question: "In this module's cluster, where does all four jobs' work end up?"
choices:
  - text: "In the API server's database, which forwards each packet"
    why: "The API server stores objects such as Services and policies; it never sees pod traffic."
  - text: "As state in each node's Linux kernel: interfaces, routes, NAT rules, filter rules and IP sets"
    correct: true
    why: "containerd, flannel, kube-proxy and the policy engine each write kernel state, which is why the labs read it with ip, nft, iptables and conntrack."
  - text: "In the leaf and spine routers of the fabric"
    why: "With flannel's VXLAN overlay the fabric only routes node-to-node packets; it holds no pod or Service state."
```

## The path into this area

Each idea is taught once, in this order. The Linux area builds the pieces by hand; this area shows how container platforms assemble them.

```mermaid
flowchart LR
  NS["hostnet-linux-namespaces<br/>netns, veth, bridge, NAT by hand"] --> CP["containers-primer<br/>a container is a process"]
  CP --> RK["platform-reading-kubernetes<br/>this map"]
  RK --> DK["platform-docker<br/>one host's container network<br/>as kernel objects"]
  DK --> KS["platform-kubernetes series<br/>three nodes, two racks, BGP"]
  KS --> KT["platform-kubernetes-troubleshooting"]
```

```show
title: From a namespace by hand to a routed cluster
text: Step through the four lessons that build on each other, each adding one layer to the one before.
simplifies: One lesson per step; the podman series and the later modules of this area are left out.
stage:
  nodes:
    ns: {at: [40, 140], kind: host, label: "netns + veth"}
    ctr: {at: [240, 140], kind: host, label: container}
    dk: {at: [440, 140], kind: server, label: "Docker host"}
    k8s: {at: [640, 140], kind: router, label: cluster}
  links: [ns-ctr, ctr-dk, dk-k8s]
simulate:
  - caption: "hostnet-linux-namespaces: you make a network namespace, a veth pair and a bridge yourself, and NAT out of the host with nftables."
    ports: {ns:ctr: {text: by hand, tone: info}}
  - caption: "containers-primer: a container is a process in namespaces like the one you made, plus a control group and an image."
    ports: {ctr:dk: {text: "+ cgroup, image", tone: info}}
  - caption: "platform-docker: Docker makes those namespaces, veths, bridges and NAT rules for you; you read every object it made."
    ports: {dk:k8s: {text: "Docker writes it", tone: info}}
  - caption: "platform-kubernetes: three nodes in two racks. A CNI plugin, kube-proxy and a policy engine do the same jobs across nodes, and BGP carries Service addresses into the fabric."
    ports: {k8s:dk: {text: "four jobs, many nodes", tone: ok}}
```

After this module, the area goes deeper into one job at a time with other implementations: the CNI contract itself, native routing with Calico and BGP, kube-proxy's other modes and eBPF, Cilium, policy beyond the basic API, Gateway API, and a packet walk with a troubleshooting method across all of them. Each later module starts where one `platform-kubernetes` lab stops.

```quiz
question: "Why does the path put platform-docker before the three-node cluster?"
choices:
  - text: "Because Kubernetes runs Docker on every node"
    why: "The nodes in this area run containerd through the CRI, not Docker."
  - text: "Because one host's namespaces, veths, bridge and NAT are the same kernel objects a cluster builds on every node"
    correct: true
    why: "Reading what Docker made on one host teaches you to read the objects a CNI plugin, kube-proxy and a policy engine make, then across many nodes."
  - text: "Because a cluster needs a Docker host to start from"
    why: "k3s starts on its own; platform-docker comes first for what it teaches, not because the cluster needs it."
```
## Summary

- A cluster network does four jobs: an address for each pod, pod to pod across nodes, Services, and policy. Pods come and go all day, so all four must follow each change by themselves.
- Every job is a loop that compares the state you asked for with the state it observes and closes the gap. For a moment after a change, some node's rules can still be the old ones.
- Every pod gets its own cluster-wide address, shared by all its containers. The address belongs to the pod's sandbox, so it survives a container restart but not the pod's replacement.
- containerd creates the network namespace first, then calls the CNI plugin to wire it up, and only then starts the pause process in it.
- Pods reach each other on any node without NAT, so the source address a pod sees is the sender's own. An overlay such as flannel's VXLAN wraps the pod packet between nodes; native routing teaches the fabric the pod ranges instead.
- A Service's address belongs to no interface. kube-proxy's rules on the sending node rewrite it to one chosen pod, and CoreDNS turns the Service's name into that address.
- A NetworkPolicy only allows. Once a policy selects a pod for a direction, everything not allowed in that direction is dropped, and a cluster without a policy engine ignores the policy silently.
- To place a fault, test the lower jobs first: does the pod have an address, can it reach other pods, does the Service work, and only then, does a policy block it?

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pod | One or more containers that share one network namespace and one IP address | Concepts for this lesson |
| Node | One machine that runs pods | Concepts for this lesson |
| Reconciliation loop | A program that compares the wanted state with the observed state and acts to close the gap | The problem: thousands of small computers that keep moving |
| Sandbox | The namespaces a pod lives in, made before any of its containers | Job 1: an address for every pod |
| Pause container | The tiny process that sleeps inside the pod's namespace for the pod's whole life | Job 1: an address for every pod |
| CNI plugin | The executable the runtime calls to give a pod its interface, address and routes, and to take them away | Concepts for this lesson |
| Overlay | Pod packets wrapped in an outer packet between node addresses | Job 2: pod to pod, on any node, without NAT |
| Native routing | The fabric knows each node's pod range, so pod packets travel unwrapped | Job 2: pod to pod, on any node, without NAT |
| ClusterIP | A Service's virtual address, which no interface owns | Job 3: Services, a stable name in front of moving pods |
| EndpointSlice | The object that lists a Service's current pods; kube-proxy reads it | Job 3: Services, a stable name in front of moving pods |
| kube-proxy | The agent on each node that turns Services into packet rewriting rules | Concepts for this lesson |
| Policy engine | The part of the network plugin that enforces NetworkPolicy in each node's kernel | Job 4: policy, who may talk to whom |

## Check your understanding
Each section above ends with its own questions, from the pod that moves in "The problem" to the path into this area.

## Where you'll see this

- `platform-docker`: one host's container network, every object Docker makes.
- `platform-kubernetes`: the six-lab series on one k3s cluster:
  - `platform-kubernetes-pods`: job 1, the pause container, the sandbox and the CNI `ADD`.
  - `platform-kubernetes-pod-network`: job 2, flannel's VXLAN overlay and the MTU.
  - `platform-kubernetes-services`: job 3, kube-proxy's chains, conntrack, EndpointSlices and CoreDNS.
  - `platform-kubernetes-network-policy`: job 4, NetworkPolicy and kube-router.
  - `platform-kubernetes-bgp-fabric`: Service addresses announced into the fabric with MetalLB.
  - `platform-kubernetes-ingress`: Traefik, Ingress and a Gateway API route.
- `platform-kubernetes-troubleshooting`: tickets to work with the four-jobs method, from the symptom to the job to the component.

## Reference

- [Kubernetes: Overview](https://kubernetes.io/docs/concepts/overview/): a portable, extensible, open source platform for managing containerized workloads and services; scaling and failover; the name from the Greek for helmsman or pilot, and K8s (Introduction).
- [CNCF: CNCF Research Reveals How Cloud Native Technology is Reshaping Global Business and Innovation](https://www.cncf.io/announcements/2025/04/01/cncf-research-reveals-how-cloud-native-technology-is-reshaping-global-business-and-innovation/) (April 1, 2025) and [Cloud Native 2024](https://www.cncf.io/reports/cncf-annual-survey-2024/): the fall 2024 survey of 750 community members; 80% of organizations running Kubernetes in production, up from 66% in 2023; 93% using, piloting or evaluating it (Introduction).
- [Stack Overflow Developer Survey 2025, Technology](https://survey.stackoverflow.co/2025/technology): 28.5% of all respondents did extensive development work with Kubernetes in the past year (Introduction).
- [Kubernetes: Cluster networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/): the networking problems a cluster solves (container to container, pod to pod, pod to Service, outside to Service) and the network plugin's role.
- [Kubernetes: Services, load balancing, and networking](https://kubernetes.io/docs/concepts/services-networking/): the network model (every pod its own cluster-wide address, pods reach all pods without NAT, node agents reach the node's pods), and which component implements each part.
- [Kubernetes: Pods](https://kubernetes.io/docs/concepts/workloads/pods/): containers in a pod share network namespaces and reach each other on localhost.
- [Kubernetes: Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/) and [Safely drain a node](https://kubernetes.io/docs/tasks/administer-cluster/safely-drain-node/): a Deployment keeps its number of pods by creating replacements; draining a node evicts its pods.
- [Kubernetes: Service](https://kubernetes.io/docs/concepts/services-networking/service/): selectors, ClusterIP; pods are created and destroyed to match the desired state, and the set of pods behind an application changes from moment to moment.
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): the `kubernetes.io/service-name` and `endpointslice.kubernetes.io/managed-by` labels, address types, ports, the `serving`, `terminating` and `ready` conditions, `nodeName` and `zone`, at most 100 endpoints per slice by default (`--max-endpoints-per-slice`, up to 1000).
- [kubernetes/endpointslice: utils.go](https://github.com/kubernetes/endpointslice/blob/master/utils.go): the controller sets an endpoint's `zone` from its node's `topology.kubernetes.io/zone` label and `nodeName` from the pod.
- [Kubernetes: Virtual IPs and service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): kube-proxy on every node, iptables as its default mode, traffic to ready endpoints, and the `Local` policy's use of terminating endpoints.
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): Service names, the pod's `resolv.conf` (`search <namespace>.svc.cluster.local svc.cluster.local cluster.local`, `options ndots:5`), queries across namespaces, `ClusterFirst` forwarding of other names, `dnsConfig` options.
- [resolv.conf(5)](https://manpages.debian.org/bookworm/manpages/resolv.conf.5.en.html): `search` and `ndots` (names with fewer than `ndots` dots are tried with each search suffix first; the default is 1).
- [RFC 1034 §3.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-3.1): a complete (absolute) domain name ends with the root label, written as a final dot.
- [CoreDNS: autopath](https://coredns.io/plugins/autopath/): server-side search path completion.
- [Kubernetes: kube-controller-manager](https://kubernetes.io/docs/reference/command-line-tools-reference/kube-controller-manager/): `--allocate-node-cidrs`, `--cluster-cidr`, `--node-cidr-mask-size` (default 24 for IPv4, 64 for IPv6), `--cidr-allocator-type` (default `RangeAllocator`), `--max-endpoints-per-slice`, the `node-ipam-controller`.
- [kubernetes: range_allocator.go](https://github.com/kubernetes/kubernetes/blob/master/pkg/controller/nodeipam/ipam/range_allocator.go): the range allocator keeps a node's existing `spec.podCIDRs`, else gives it the next free block.
- [k3s: server CLI](https://docs.k3s.io/cli/server): defaults `--cluster-cidr 10.42.0.0/16`, `--service-cidr 10.43.0.0/16`, `--cluster-dns 10.43.0.10`, `--cluster-domain cluster.local`, and `--kube-controller-manager-arg`.
- [Kubernetes: Network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): pods are non-isolated until a policy selects them; policies add up and only allow; the network plugin must support them, or they have no effect.
- [Kubernetes: Container Runtime Interface](https://kubernetes.io/docs/concepts/architecture/cri/): the kubelet talks to the runtime over the CRI.
- [containerd: internal/cri/server/sandbox_run.go](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_run.go): `RunPodSandbox` creates the network namespace (`netns.NewNetNS`), then sets up the pod network through CNI (`setupPodNetwork`), then starts the sandbox (`StartSandbox`); the same order on the release/2.0, 2.1 and 2.2 branches.
- [CNI specification 1.1](https://www.cni.dev/docs/spec/): the plugin is an executable; the runtime calls it with `ADD` and `DEL`, the namespace path and the interface name.
- [k3s: Networking services](https://docs.k3s.io/networking/networking-services) and [Basic network options](https://docs.k3s.io/networking/basic-network-options): flannel with the VXLAN backend as the default, the embedded network policy controller (kube-router), CoreDNS, Traefik.
- [k3s: LICENSE](https://github.com/k3s-io/k3s/blob/master/LICENSE): Apache License 2.0.
- [Flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): VXLAN, its device and UDP port 8472 on Linux.
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the VXLAN frame format (outer IP and UDP headers, the 8-byte VXLAN header, then the inner Ethernet frame), the source of the 50-byte overhead.
- [Docker: Port publishing and mapping](https://docs.docker.com/engine/network/port-publishing/): NAT is on by default for bridge networks, and outgoing container packets are masqueraded.
- Brendan Burns, Brian Grant, David Oppenheimer, Eric Brewer and John Wilkes, [Borg, Omega, and Kubernetes](https://research.google/pubs/borg-omega-and-kubernetes/), ACM Queue, January–February 2016: Kubernetes as Google's third container manager; reconciliation loops; Borg's shared host address and port allocation and the decision to give each pod an IP address ("Don't make the container system manage port numbers"); the Borg alloc as the model for the pod; labels instead of Borg's numbered task vectors, and quarantining a pod by removing a label.
- [Wikipedia: Kubernetes, History](https://en.wikipedia.org/wiki/Kubernetes#History): announced by Google on June 6, 2014; conceived by Joe Beda, Brendan Burns and Craig McLuckie; version 1.0 on July 21, 2015, with the CNCF formed around it.
- [Kubernetes design proposal: Networking](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md) (kubernetes/design-proposals-archive): "Model and motivation" (IP per pod versus dynamic port allocation, NAT fragmenting the address space), "Container to container" (shared localhost, and its reduced isolation), "Pod to pod" (self-registration, the Docker 172-dot comparison, the rejected per-container address layer), "Implementation" (Compute Engine routes of 256 addresses per VM; flannel, Open vSwitch, Calico).
- [Kubernetes: Services, load balancing, and networking](https://kubernetes.io/docs/concepts/services-networking/): only a few parts of the model are implemented by Kubernetes itself; the pod network implementation, reached through CNI, and NetworkPolicy generally implemented by it.
- Tim Hockin, [Why Kubernetes doesn't use libnetwork](https://kubernetes.io/blog/2016/01/why-kubernetes-doesnt-use-libnetwork/), Kubernetes blog, January 14, 2016: the Container Network Model's key-value store and built-in naming problems, CNI from CoreOS, simpler and daemonless, the UNIX philosophy, wrappable with a shell script, and the cost for containers started by docker run.
- [CNI README, "Why develop CNI?"](https://github.com/containernetworking/cni#why-develop-cni): a common interface between network plugins and container execution, to avoid duplication; CNI's narrow scope.
- [Kubernetes: Virtual IPs and service proxies, "Virtual IP mechanism for Services"](https://kubernetes.io/docs/reference/networking/virtual-ips/): why Services use proxying rather than round-robin DNS (TTLs ignored, results cached forever, load of low TTLs).
- [KEP-752: EndpointSlice API](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices), "Motivation" and kep.yaml: the single Endpoints object rewritten and sent to every watcher, etcd's 1.5 MB object limit, quadratic updates; created 2019-06-01.
- [Kubernetes: Service, "EndpointSlices" and "Endpoints (deprecated)"](https://kubernetes.io/docs/concepts/services-networking/service/): EndpointSlices stable since 1.21; Endpoints deprecated since 1.33.
- [Kubernetes blog: CoreDNS GA for Kubernetes cluster DNS](https://kubernetes.io/blog/2018/07/10/coredns-ga-for-kubernetes-cluster-dns/) (July 10, 2018): GA in 1.11, kube-dns's three containers, its reliability, flexibility and security concerns, and the dnsmasq security-patch release.
- [Kubernetes 1.13 release announcement](https://kubernetes.io/blog/2018/12/03/kubernetes-1-13-release-announcement/): CoreDNS replaces kube-dns as the default, a single executable and process.
- [Kubernetes 1.7 release blog](https://kubernetes.io/blog/2017/06/kubernetes-1-7-security-hardening-stateful-application-extensibility-updates/) (June 30, 2017): the NetworkPolicy API promoted to stable, implemented through a network plugin.
- [K3s documentation](https://docs.k3s.io/): "What is K3s?" (single binary and process, bundled components) and "What's with the name?".
