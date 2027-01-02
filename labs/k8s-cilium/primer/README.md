# Cilium: a Kubernetes network built on eBPF

## Introduction

**The problem.** Picture an office building where the guard at each door keeps a list of desk numbers allowed in. Staff move desks every few minutes. Every move means a new list at every door in the building, and the doors have to be told before the person can sit down. A better guard checks a badge instead: "this person is in accounting", whatever desk they use today.

A Kubernetes cluster has the desk problem. Pods come and go, and each new pod gets a new Internet Protocol (IP) address. kube-proxy and most firewalls work with addresses: rules in iptables chains, one rule set per address. **Cilium**, an open-source network plugin for Kubernetes, works the other way. Its rules check a badge, the pod's **identity**, and the guard at each pod's door is a small **eBPF** (extended Berkeley Packet Filter) program that Cilium loads into the Linux kernel.

**Where it came from.** Cilium's first commit, by Thomas Graf, is dated December 16, 2015 ([Cilium's first commit](https://github.com/cilium/cilium/commit/7fa3c60eb7dbe7a5a4caea3aab0396f75a8b10c7)). `ebpf-primer` tells that early part of the story, together with that of the eBPF machine Cilium is built on.

**Why its authors started over.** When Cilium reached version 1.0 in April 2018, the project explained what it was reacting to. iptables, it wrote, was a "swiss army knife" for administrators who craft rules by hand for largely static environments. Containers broke that assumption twice: addresses change meaning each time a container is created or destroyed, and a port says little when a service exposes all of its functionality through one API port.

So the authors asked what networking and security inside the Linux kernel would look like if it were designed from scratch for such applications ([Cilium blog, "Rethinking Linux Networking and Security", 2018](https://cilium.io/blog/2018/04/24/cilium-security-for-age-of-microservices/)). Identity instead of addresses, and awareness of protocols such as HTTP, were their answer.

**From project to common ground.** What followed matters if you have to choose a network plugin: version 1.0, on April 24, 2018, was the first with stable releases and a stable API ([Cilium 1.0 release post](https://cilium.io/blog/2018/04/24/cilium-10/)). In August 2020 Google announced a data plane for its own Kubernetes service, built on Cilium ([Google Cloud blog](https://cloud.google.com/blog/products/containers-kubernetes/bringing-ebpf-and-cilium-to-google-kubernetes-engine)). The Cloud Native Computing Foundation (CNCF) accepted Cilium on October 13, 2021 and graduated it on October 11, 2023 ([CNCF: Cilium](https://www.cncf.io/projects/cilium/)).

Isovalent, the company founded by the team behind it, became part of Cisco: Cisco's page carries an April 12, 2024 update saying the acquisition was complete, and it said it was committed to Cilium as an open source project ([Cisco blog](https://blogs.cisco.com/news/defining-the-future-of-multicloud-networking-and-security-cisco-announces-intent-to-acquire-isovalent)).

**Where it's used today.** Three of the large cloud companies ship it in their own Kubernetes products. Google's documentation says GKE Dataplane V2, the data plane of Google Kubernetes Engine (GKE), is implemented using Cilium and is on by default for all new Autopilot clusters ([GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2)). Microsoft's Azure Kubernetes Service (AKS) offers Azure CNI Powered by Cilium, which joins the control plane of Azure's Container Network Interface (CNI) plugin to Cilium's data plane, and is the default network of AKS Automatic clusters ([AKS: Azure CNI Powered by Cilium](https://learn.microsoft.com/en-us/azure/aks/azure-cni-powered-by-cilium)). EKS Anywhere, Amazon's software for running Kubernetes on premises and at the edge with the same distribution as its Elastic Kubernetes Service (EKS), supports two network plugins, and Cilium is one of them ([EKS Anywhere: overview](https://anywhere.eks.amazonaws.com/docs/overview/); [EKS Anywhere: CNI plugin](https://anywhere.eks.amazonaws.com/docs/getting-started/optional/cni/)).

**Where this lesson fits.** This is the first lesson of the Cilium module. It comes after the eBPF module (`ebpf-primer`), Services (`svc-primer`) and pod routing with the Border Gateway Protocol (BGP) (`calico-primer`), and takes Cilium apart in words and cards. The seven labs of the `cilium-fabric` series then build one cluster step by step, from `cilium-fabric-install` to `cilium-fabric-datapath-options`, and `cilium-troubleshooting` closes the module with broken clusters to fix.

## Before you start

- `ebpf-primer` (required): what an eBPF program, a map and a hook are, and where the tc and socket hooks sit in the Linux network stack. This lesson uses those words without explaining them again.
- `svc-primer` (required): Services, EndpointSlices and what kube-proxy does with them. Cilium replaces kube-proxy, and you need to know what is being replaced.
- `platform-kubernetes-services` (recommended): kube-proxy's iptables chains, `KUBE-SVC` and `KUBE-SEP`, and the destination address translation you saw on every pod-to-Service packet.
- `calico-primer` (recommended): pods routed with the Border Gateway Protocol (BGP) on a leaf-spine fabric. Cilium can route pods the same way, and the labs use the same fabric.

## The problem: rules written for addresses, in a world where addresses don't last

This lesson takes Cilium 1.20.6 apart, as the labs install it: its parts, the identity on each pod, the program on each pod's interface, the two ways to reach another node, Services without kube-proxy, and Hubble, which shows you what the programs saw.

The card below shows the desk problem on the labs' own cluster: three nodes, cp, w1 and w2, each giving its pods addresses from its own /24 out of `10.42.0.0/16`. One rule lets pod a, labeled `app=client`, reach pod b, labeled `app=web`. The card keeps that rule twice: once written with addresses, as an iptables firewall would hold it, and once written with labels, as Cilium holds it.

```show
title: "The same rule, by address and by label"
text: Step through pod a being replaced, and what each way of writing the rule has to do about it.
simplifies: One rule, one direction. cp, where the Kubernetes API runs, stands for the API telling every node about the new pod; how long that takes is not shown. Pod addresses are named, not numbered, because each node picks them from its own range.
stage:
  nodes:
    a: {at: [40, 60], kind: host, label: "pod a, app=client"}
    w1: {at: [260, 60], kind: router, label: w1}
    net: {at: [500, 170], kind: switch, label: the cluster's network}
    w2: {at: [740, 60], kind: router, label: w2}
    b: {at: [960, 60], kind: host, label: "pod b, app=web"}
    cp: {at: [740, 280], kind: router, label: "cp, Kubernetes API"}
  links: [a-w1, w1-net, net-w2, net-cp, w2-b]
tables:
  "rule by address (every node)":
    columns: [rule, from, to, verdict]
    rows: [[1, "pod a's address", "pod b's address", allow]]
  "rule by label (every node)":
    columns: [rule, from, to, verdict]
    rows: [[1, app=client, app=web, allow]]
simulate:
  - caption: Pod a, on w1, sends to pod b, on w2. Both tables allow it. The address rule matches pod a's address; the label rule matches pod a's label.
    send: [{path: [a, w1, net, w2, b], label: "a → b"}]
    ports: {w2:b: {text: "rule 1: allow", tone: ok}}
  - caption: Pod a is replaced, as a rollout does. The new pod a has the same label but a new address from w1's range. The address rule still names the old address, so w2 drops the new pod's packet.
    send: [{path: [a, w1, net, w2, b], label: "new a → b", drop: "no rule for it"}]
    ports: {w2:b: {text: "no match: drop", tone: bad}}
  - caption: To fix it, every node that might receive pod a's traffic, here cp, w1 and w2, needs the address rule rewritten before the new pod's first packet. In a big cluster that happens for every pod that starts or stops.
    send: [{path: [cp, net, w1], label: new address rule}, {path: [cp, net, w2], label: new address rule}]
    tables: {"rule by address (every node)": {set: [[1, "new pod a's address", "pod b's address", allow]]}}
    ports: {w2:b: {text: "rule 1: allow", tone: ok}}
  - caption: The label rule never changed. The new pod a still carries app=client, so the only new fact a node needs is which label set the new address belongs to. That is Cilium's identity, the subject of this lesson.
    send: [{path: [a, w1, net, w2, b], label: "new a → b"}]
    ports: {w2:b: {text: allow by label, tone: ok}}
```

What happened: the rule itself was the same idea both times, "clients may reach web". Written with addresses, it went stale the moment pod a moved, and fixing it meant new rules on every node. Written with labels, it stayed true, and the nodes only had to learn one new address-to-label mapping. Cilium turns each label set into a number, the identity, so that mapping is small and fast to look up.

```quiz
question: "A Deployment of 50 client pods is rolled out again, so every pod gets a new address. One policy lets app=client reach app=web. With rules written by label, what has to change?"
choices:
  - text: "Only each node's mapping from the new addresses to their labels; the rule stays as it is"
    correct: true
    why: "The rule names labels, and the new pods carry the same labels. What is new is which addresses those labels now belong to."
  - text: "The rule must be rewritten 50 times, once per new pod"
    why: "That is what an address-based rule needs. A rule by label already covers any pod with that label, whatever its address."
  - text: "Nothing at all, because pods keep their addresses across a rollout"
    why: "A replaced pod is a new pod with a new address from its node's range; that is the desk problem."
```

## Concepts for this lesson

- **eBPF program**: a small program the kernel checks with its verifier and then runs at a **hook**, a fixed point in the kernel such as an interface's traffic control (tc) ingress. Taught in `ebpf-primer`.
- **eBPF map**: a table in the kernel that eBPF programs read and write, and that user space can read too. Cilium keeps its Services, policies and address-to-identity entries in maps.
- **Label**: a `key=value` pair on a Kubernetes object, such as `app=web` on a pod.
- **Endpoint**: Cilium's word for a group of containers that share one IP address. In Kubernetes, that is a pod.
- **Security identity**: a number that stands for a set of labels, the same on every node of the cluster. Cilium's policy is written against identities, not addresses.
- **PodCIDR**: the range of pod addresses that Kubernetes gives one node, in Classless Inter-Domain Routing (CIDR) notation, such as a /24 out of `10.42.0.0/16`.
- **Tunnel mode** and **native routing**: carry a pod's packet to another node inside another packet, or as it is, routed by the network.
- **Masquerading**: rewriting the source address of a packet that leaves the cluster to the node's own address, a form of source network address translation (SNAT), so the outside world never needs routes to pod addresses.
- **Flow**: one record of what the datapath did with one packet: from where, to where, and the **verdict**, such as forwarded or dropped.

## Cilium's parts on a node

**The plain idea.** A security company in a big building has a guard post on each floor, one head office that handles paperwork for the whole building, a form that reception fills in when a new tenant arrives, and a logbook at each post. Cilium splits its work the same way.

**What runs where.** Cilium's documentation lists these parts:

| Part | Runs as | Its job |
|---|---|---|
| `cilium-agent` | a pod on every node (a DaemonSet) | watches Kubernetes for pods, Services and policies, and loads and updates the eBPF programs and maps that control every packet in and out of the node's pods |
| `cilium-operator` | a Deployment, for the whole cluster | tasks that need doing once per cluster, not once per node. Its documentation says it is "not in the critical path for any forwarding or network policy decision": if it stops, packets still flow, though new address ranges and identities can wait |
| `cilium-cni` | an executable in the node's Container Network Interface (CNI) plugin directory, called by the container runtime for each pod `ADD` and `DEL` | asks the agent on its node, over the agent's local application programming interface (API), to set up the pod's networking, load balancing and policy |
| `cilium-dbg` | a command inside the agent's container | asks the local agent about its state, and reads the eBPF maps directly. Not to be confused with `cilium`, the cluster-wide command that works through your kubeconfig |
| Hubble server | inside each agent | records the flows that node's datapath sees and serves them over gRPC (gRPC Remote Procedure Call), a protocol for calling a program on another machine |
| Hubble Relay, Hubble UI | Deployments | Relay gathers every node's flows into one view; the UI draws them as a map in a browser |

Cilium stores its state as Kubernetes custom resources, with a Custom Resource Definition (CRD) for each kind, such as `CiliumEndpoint`, `CiliumIdentity` and `CiliumNode`. That is the default, and needs no database of its own.

**Why no database of its own.** It wasn't always so. Before version 1.6, in August 2019, Cilium could not run without a separate key-value store. From 1.6 the default keeps all state in custom resources, so Kubernetes is the single source of truth. The trade-off is scale: the same announcement still called an external store the most reliable mode for large environments ([Cilium 1.6 release post](https://cilium.io/blog/2019/08/20/cilium-16/)).

**Why the work is split between agent and operator.** Everything a packet needs is on its own node: the agent there has already loaded the programs and filled the maps. Only duties that should be handled once for the whole cluster go to the operator. That is why losing the operator hurts slowly. Its documentation names the main effect as delays in handing out new addresses, and so delays in starting new workloads, where the operator does that job ([Cilium: component overview](https://docs.cilium.io/en/v1.20/overview/component-overview/)).

The labs set `ipam.mode=kubernetes`: Cilium's IP address management (IPAM) takes each pod's address from the PodCIDR that Kubernetes already gave the node, in its `spec.podCIDRs`. On k3s that is a range out of `10.42.0.0/16`, as in `platform-kubernetes`.

<details class="deeper"><summary>Going deeper: Cilium's IPAM modes, and where a node's range shows</summary>

Cilium's IPAM page lists several modes; three matter on your own hardware. Its warning applies to all of them: don't change the mode of a running cluster except by a documented migration (the only online one is cluster-pool to multi-pool), because existing workloads can lose connectivity.

| Mode | Who picks each node's range | Where you see it |
|---|---|---|
| `cluster-pool` (the chart's default, "Cluster Scope") | the operator, which carves one range per node out of `ipam.operator.clusterPoolIPv4PodCIDRList` (default `10.0.0.0/8`), each one a /24 unless `ipam.operator.clusterPoolIPv4MaskSize` says otherwise | the node's `CiliumNode`, in `spec.ipam.podCIDRs`; the operator's errors in `status.ipam.operator-status` |
| `kubernetes` (these labs, "Kubernetes Host Scope") | Kubernetes itself: the controller manager with `--allocate-node-cidrs`, here k3s, writes the node's `spec.podCIDR` and `spec.podCIDRs` | the `Node` object; the agent copies the range into its `CiliumNode`'s `spec.ipam.podCIDRs` too |
| `multi-pool` | the operator, from several `CiliumPodIPPool` resources; a pod picks its pool with the annotation `ipam.cilium.io/ip-pool` (on the pod or its namespace), else a pool's selectors, else the pool named `default` | the `CiliumNode`'s `spec.ipam.pools`: `requested` written by the agent, `allocated` by the operator |

- In both `kubernetes` and `cluster-pool` mode the agent waits at startup until its node has a range, and a node has **one** range for good: Cilium's feature table marks neither mode as able to give a node more. When every address in it is in use, the agent's allocator returns the error "range is full" (Cilium's source, `pkg/ipam/service/ipallocator`), the CNI `ADD` fails, and the new pod can't start until another pod on that node frees an address.
- In `cluster-pool` the documentation's advice when the whole pool runs out is to add a new entry to `clusterPoolIPv4PodCIDRList`, never to edit an existing one; the mask size can't change.
- `multi-pool` is the one of the three with dynamic allocation: the agent asks for more addresses when it needs them, and the operator hands out further ranges from the pool.
- You can read a lab node's range two ways in `cilium-fabric-install`: `kubectl get node w1 -o jsonpath='{.spec.podCIDR}'` (the `Node`'s own field) and `kubectl get ciliumnode w1 -o jsonpath='{.spec.ipam.podCIDRs}'` (Cilium's copy). `-o jsonpath=` prints only the field the path names.

</details>

```mermaid
flowchart LR
  API["Kubernetes API<br/>(CRDs: endpoints, identities, nodes)"]
  OP["cilium-operator<br/>(once per cluster)"]
  subgraph N["one node"]
    RT["containerd"] -->|"CNI ADD"| CNI["cilium-cni"]
    CNI -->|"local API"| AG["cilium-agent<br/>+ Hubble server"]
    AG -->|"load programs,<br/>write maps"| K["Linux kernel:<br/>eBPF at tc, socket hooks"]
    DBG["cilium-dbg"] -.->|"asks"| AG
    DBG -.->|"reads maps"| K
  end
  AG <-->|"watch, write"| API
  OP <-->|"watch, write"| API
  REL["Hubble Relay"] -->|"gRPC, TCP 4244"| AG
  UI["Hubble UI"] --> REL
```

```show
title: A new pod, from the CNI call to a program on its device
text: Step through what Cilium's parts do when a pod starts on w1, a worker node of the cilium-fabric labs.
simplifies: The CNI result's details, the operator and the policy the agent computes are left out; the pod's address is named only by its node's PodCIDR, which Kubernetes picks when the node joins.
scene:
  type: ladder
  from: "Cilium 1.20 component overview and cilium-cni's role, docs.cilium.io"
  parties: [{ctrd: containerd}, {cni: cilium-cni}, {agent: cilium-agent on w1}, {api: Kubernetes API}, {kern: "w1's kernel"}]
simulate:
  - caption: containerd has made the new pod's network namespace and runs cilium-cni with ADD, as the configuration in /etc/cni/net.d says.
    send:
      - from: ctrd
        to: cni
        label: "CNI ADD, eth0"
        pdu: {proto: CNI call, CNI_COMMAND: ADD, CNI_IFNAME: eth0, plugin: cilium-cni}
  - caption: cilium-cni does little itself. It asks the agent on the same node for an address and the pod's setup, over the agent's local API.
    send: [{from: cni, to: agent, label: "new endpoint: address, setup"}]
  - caption: With ipam.mode=kubernetes, the agent picks a free address from w1's own PodCIDR. It reads the pod's labels and finds, or has created, the cluster-wide identity for that set of labels.
    send: [{from: agent, to: api, label: "labels → identity"}, {from: api, to: agent, label: "identity number"}]
    mark: {agent: "address, identity"}
  - caption: The agent writes the pod's address, identity and policy into eBPF maps, and attaches its program to the host's side of the pod's new interface.
    send: [{from: agent, to: kern, label: "program on the device, maps"}]
    mark: {kern: "eBPF at tc ingress"}
  - caption: The agent answers cilium-cni, which answers containerd with the pod's address. From now on, every packet the pod sends meets Cilium's program first.
    send: [{from: agent, to: cni, label: "address, done"}, {from: cni, to: ctrd, label: "CNI result"}]
```

You read the agent's own view of this in `cilium-fabric-install` with `cilium-dbg status`: run inside the agent pod (`kubectl -n kube-system exec ds/cilium -- cilium-dbg status`), it prints one line per subsystem, such as the Kubernetes connection, the IPAM mode and how kube-proxy is replaced.

```quiz
question: "The cilium-operator pod is deleted and takes a minute to come back. What happens to traffic between pods that are already running?"
choices:
  - text: "It keeps flowing: the agents and their eBPF programs on each node forward and filter it"
    correct: true
    why: "The operator does once-per-cluster work. Cilium's documentation says it is not in the critical path of any forwarding or policy decision."
  - text: "It stops until the operator is back, because the operator decides each connection"
    why: "No packet waits for the operator. What can wait is cluster-wide work such as handing out new address ranges."
  - text: "It falls back to kube-proxy's iptables rules"
    why: "With kube-proxy replaced, there are no such rules on the node, and nothing falls back to them."
```

## Endpoints and identities: the badge on every pod

**The plain idea.** The badge says "accounting", not "desk 4-117". Two accountants have the same badge, and a new accountant gets one at the door without any guard's list changing.

**Endpoints.** For each pod it manages, the agent keeps an **endpoint**: the pod's address, its labels, its identity and its policy state. Each endpoint has an endpoint ID that is unique only on its node. The agent writes pod labels with a source prefix: the pod label `app=web` becomes `k8s:app=web`.

**Identities.** An identity is derived from the endpoint's **security-relevant labels**. Endpoints with the same set share one identity, and each identity has one number for the whole cluster. If a pod's labels change, its identity is worked out again. Some numbers are **reserved** for things that are not pods:

| Identity | Number | Stands for |
|---|---|---|
| `reserved:host` | 1 | the node itself |
| `reserved:world` | 2 | anything outside the cluster |
| `reserved:health` | 4 | Cilium's own health checks between agents |
| `reserved:init` | 5 | a new endpoint whose labels are not known yet |
| `reserved:remote-node` | 6 | the other nodes of the cluster |
| `reserved:kube-apiserver` | 7 | nodes that run the Kubernetes API server |

**Why it scales.** Cilium's documentation spells out the cost of the address way: each time a pod with a given label starts or stops, the rules on every node that runs pods allowed to talk to it must change, and in a large cluster that can mean thousands of nodes several times a second. With identities, a new pod only has to find its identity; the policy, written for the identity, already covers it.

**The delay you don't see.** There is a second cost, and Cilium's documentation calls it the worse one. With address rules, a new frontend pod must wait until every node running a backend has the new rule; if it starts sooner, its connections may be dropped by mistake.

With identities, it waits only until its own identity is known, which is one lookup instead of an update on many nodes ([Cilium: identity-based security](https://docs.cilium.io/en/v1.20/security/network/identity/)). For a team that rolls out many times a day, that is the difference between a clean rollout and a scatter of failed first connections.

**What it costs.** The scheme is only as good as the labels. If a label is different on every pod, such as a timestamp or a hash, each pod gets an identity of its own and the sharing is gone. Cilium therefore ignores a list of such labels by default, among them the hash Kubernetes puts on a Deployment's pods, and advises larger clusters to limit the labels that count ([Cilium: limiting identity-relevant labels](https://docs.cilium.io/en/v1.20/operations/performance/scalability/identity-relevant-labels/)). The other consequence is about trust: whoever may set a pod's labels chooses its badge.

**How a node knows who sent a packet.** Each agent keeps a map from addresses to identities, the **ipcache**, for local and remote endpoints alike. When a packet arrives, the datapath looks its source up there. In tunnel mode, the source identity can also travel in the tunnel header itself.

**Why carry the identity when it can be looked up.** Sending it in the tunnel header is an optimization: it saves the receiving node one identity lookup ([Cilium: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)). It isn't what makes identities work. A cluster without a tunnel still enforces the same policies, because the lookup by source address works in either mode. So the ipcache is a sensible place to look when a node seems to mistake one pod for another.

In `cilium-fabric-install` you list both on a node: `cilium-dbg endpoint list` prints each endpoint's ID, its identity number, its labels, its addresses and whether it is `ready`; `cilium-dbg identity list` prints each identity number with its labels. `kubectl get ciliumendpoints -A` and `kubectl get ciliumidentities` show the same objects in the Kubernetes API.

```show
title: Three web pods, one identity
text: Step through a policy that lets pods labeled app=client reach pods labeled app=web, while web pods come and go on w2.
simplifies: The identity numbers are shown as letters, because the cluster picks them; the reserved numbers are Cilium's. Policy details (ports, direction) are left out.
stage:
  nodes:
    cl: {at: [40, 140], kind: host, label: "client pod, app=client"}
    w1: {at: [300, 140], kind: router, label: "w1"}
    w2: {at: [560, 140], kind: router, label: "w2"}
    web1: {at: [820, 40], kind: host, label: "web pod 1, app=web"}
    web2: {at: [820, 240], kind: host, label: "web pod 2, app=web"}
  links: [cl-w1, w1-w2, w2-web1, w2-web2]
tables:
  "ipcache on w2":
    columns: [address, identity]
    rows: [["client pod's address", "C (app=client)"], ["web pod 1's address", "W (app=web)"], ["web pod 2's address", "W (app=web)"]]
  "policy on w2":
    columns: [from identity, to identity, verdict]
    rows: [[C, W, allow]]
simulate:
  - caption: The client pod sends to web pod 1. w2's program looks the source address up in its ipcache and finds identity C, then checks the policy for C to W.
    send: [{path: [cl, w1, w2, web1], label: "from C"}]
    ports: {w2:web1: {text: "C → W: allow", tone: ok}}
  - caption: A third web pod starts on w2 with a new address. Its labels are the same set, so it gets the same identity W. Only one ipcache entry is added; the policy table does not change at all.
    tables: {"ipcache on w2": {set: [["web pod 3's address", "W (app=web)"]]}}
  - caption: Web pod 2 is deleted. Its ipcache entry goes; the policy, written for identities, is still the same one line.
    links: {w2:web2: down}
    tables: {"ipcache on w2": {del: ["web pod 2's address"]}}
    ports: {w2:web2: {text: deleted, tone: muted}}
  - caption: A packet from outside the cluster carries an address that no endpoint owns, so it gets the reserved identity world, number 2. No rule allows world to W, so the program drops it.
    tables: {"ipcache on w2": {set: [["any other address", "2 (reserved:world)"]]}}
    send: [{path: [w1, w2, web1], label: "from world", drop: "no rule for world"}]
    ports: {w2:web1: {text: "world: drop", tone: bad}}
```

```quiz
question: "A policy lets app=client reach app=web. A new web pod starts with the labels app=web and version=2. What has to happen before the client reaches it?"
choices:
  - text: "The new pod's identity is known and its address is in each node's ipcache; the policy itself doesn't change"
    correct: true
    why: "Its label set differs, so it may get a new identity, but the policy selects by app=web, which that identity matches. Nodes only need the new address-to-identity entry."
  - text: "Someone adds a rule for version=2"
    why: "The policy selects pods by app=web alone; extra labels don't stop a selector from matching."
  - text: "Every node rewrites its rules for the new pod's address"
    why: "That is the address way. Cilium's policy is computed per identity, so a new address only adds an ipcache entry."
```

```quiz
question: "Ten pods of one Deployment run on four nodes. How many security identities do they have between them?"
choices:
  - text: "One, if they carry the same security-relevant labels"
    correct: true
    why: "An identity stands for a set of labels, cluster-wide. Pods from one template have the same labels, so they share one identity, whatever node or address they have."
  - text: "Ten, one per pod"
    why: "Each pod is its own endpoint with its own address, but endpoints with the same labels share an identity."
  - text: "Four, one per node"
    why: "Identity numbers are the same across the cluster; the node a pod runs on plays no part in it."
```

## The datapath: a program at every pod's door

**The plain idea.** The guard stands at the door of each office, not at the building's front door. Everything leaving an office is checked right there, before it reaches the corridor.

**The veth and tc.** By default each pod is wired as you know from `cni-primer`: a veth pair, `eth0` in the pod and the other end on the host. Cilium attaches its program to the **tc ingress** hook of the host's end. Ingress on the host's end means packets coming out of the pod: in Cilium's source the program is `cil_from_container`, whose comment says it "corresponds to packets leaving the container". There, before the host's routing table has seen the packet, the program can:

- find the source and destination identities in the ipcache, and apply the policy for that pair;
- look the destination up in the Service map and pick a backend, if socket load balancing (below) hasn't done it already;
- send the packet into the tunnel, to the host's routing, or straight to another pod on the same node.

Cilium's other programs sit on the node's own interfaces (for traffic that arrives from the network), on its tunnel device `cilium_vxlan`, and at the socket hooks of the root control group (cgroup). The programs and maps are kept in the BPF file system at `/sys/fs/bpf`, so the datapath keeps working while the agent restarts.

**Why in the kernel at all.** A guard could also be a separate program that every packet detours through. Cilium's authors gave three reasons to stay in the kernel: the data passes through it anyway, so checking it there is efficient; applications need no change, since they keep using ordinary sockets; and a compromised or misconfigured application faces a very high barrier to bypass it ([Cilium blog, 2018](https://cilium.io/blog/2018/04/24/cilium-security-for-age-of-microservices/)).

What you give up is familiar evidence. There are no iptables rules to list, so you learn a second set of commands to ask the maps what they hold.

**netkit.** Linux 6.7 added **netkit**, a pair device like veth, which its kernel module describes as a "BPF-programmable network device"; Cilium needs Linux 6.8 or later to use it. Its eBPF program is part of the device, running inside netkit's own send function, as the packet passes from the pod's end to the host's end, instead of on a tc hook after veth has handed the packet over.

Cilium sets it with `bpf.datapathMode=netkit` (layer 3, which Cilium recommends because it removes the need to process the Address Resolution Protocol, ARP) or `netkit-l2`.

Its documentation lists the conditions: kernel 6.8 or later, and eBPF host routing, which takes pod packets past iptables and the host's upper network stack. Host routing in turn needs kube-proxy replacement and eBPF masquerading (`bpf.masquerade=true`), both explained later in this lesson. It calls netkit beta, and a running cluster can't be switched in place: pods must be recreated, or nodes drained first. In `cilium-fabric-datapath-options` you run the same traffic over veth and over netkit, and compare what the runs measure.

**What netkit is for.** Normally a pod's data goes through a network stack twice, once inside the pod and once on the host, before it reaches the real network card. netkit is meant to cut out part of that second trip: a program at the pod's door can send the packet on at once. Since such a program can affect routing on the host, only the host may load one, never the pod ([Corbet, "The BPF-programmable network device", 2023](https://lwn.net/Articles/949960/)).

<details class="deeper"><summary>Going deeper: who wrote netkit</summary>

The netkit driver names two authors, Daniel Borkmann and Nikolay Aleksandrov, and Cilium's tuning guide says it was designed specifically for Cilium's needs ([Corbet, 2023](https://lwn.net/Articles/949960/); [Cilium: tuning guide](https://docs.cilium.io/en/v1.20/operations/performance/tuning/)).

</details>

<details class="deeper"><summary>Going deeper: what each program object decides</summary>

- Cilium's eBPF documentation names its program objects: a prefilter at the eXpress Data Path (XDP) hook, which drops by address range before the stack sees the packet; endpoint policy (layers 3 and 4, by identity); Service lookup; layer 3 encryption; socket-layer enforcement; and layer 7 policy, which hands traffic to the Envoy proxy that runs as its own DaemonSet.
- `cil_to_container`, a program on the pod's device for traffic toward the pod, is attached only when endpoint routes are on (Cilium's source says so in its comment).
- `cilium-dbg status` shows the device mode (`veth` or `netkit`) and the host routing (`BPF` or `Legacy`).

</details>

```show
title: A packet leaves a pod, with veth and with netkit
text: Step through a pod on w1 sending to a pod on w2, and where Cilium's program meets it on each kind of device.
simplifies: One packet, no reply; the host routing, the tunnel and the far node are drawn as one hop. The program's name is from Cilium 1.20.6's source; the identities are letters.
stage:
  nodes:
    pod: {at: [40, 140], kind: host, label: "pod eth0 (w1)"}
    hs: {at: [330, 140], kind: switch, label: "host end of the pair"}
    w1: {at: [620, 140], kind: router, label: "w1 routing, eth1"}
    w2: {at: [900, 140], kind: router, label: "w2"}
  links: [{pod-hs: veth|netkit}, hs-w1, w1-w2]
tables:
  "the program's lookups":
    columns: [lookup, result]
    rows: [[source identity, "-"], [policy, "-"], [next step, "-"]]
simulate:
  - caption: With veth, the pod sends on eth0 and the packet comes out of the host's end of the pair. Nothing has decided anything yet.
    send: [{from: pod, to: hs, label: "→ pod on w2"}]
    ports: {hs:pod: {text: "tc ingress", tone: info}}
  - caption: cil_from_container runs at tc ingress of the host's end. It finds the source identity in the ipcache and checks the policy for that pair of identities.
    ports: {hs:pod: {text: "eBPF: allow", tone: ok}}
    tables: {"the program's lookups": {set: [[source identity, "C (app=client)"], [policy, "C → W: allow"]]}}
  - caption: The destination is in w2's PodCIDR, so the program sends the packet on toward w2, through the tunnel or the routing table, as the routing mode says.
    send: [{path: [hs, w1, w2], label: "→ w2"}]
    tables: {"the program's lookups": {set: [[next step, "toward w2"]]}}
  - caption: With netkit, the pair is a netkit device, and Cilium's program is part of the device itself. It runs inside netkit's send function, as the packet crosses from the pod's end to the host's end, with the same lookups.
    send: [{from: pod, to: hs, label: "→ pod on w2"}]
    ports: {hs:pod: {text: "in the device", tone: ok}}
  - caption: Either way the decision is made at the pod's own door, before the packet reaches the host's routing table. What the labs measure, with each device, is the time and work around that decision.
    send: [{path: [hs, w1, w2], label: "→ w2"}]
```

```quiz
question: "Cilium's program sits at tc ingress on the host's end of a pod's veth. Which packets does it see there?"
choices:
  - text: "Packets the pod sends, as they come out of the pair on the host side"
    correct: true
    why: "A veth pair hands what one end sends to the other end as received. So ingress on the host's end is the pod's outgoing traffic; Cilium's source calls it packets leaving the container."
  - text: "Packets arriving for the pod from other nodes"
    why: "Those come in on the node's own interface or tunnel device, where other Cilium programs meet them."
  - text: "Only the pod's first packet of each connection"
    why: "A tc program runs for every packet that passes the hook, not only the first."
```

```quiz
question: "The cilium-agent pod on w1 restarts. What happens to the pods already running on w1 while it is down?"
choices:
  - text: "Their traffic keeps flowing; only new pods on w1 and changes to Services, policies and identities wait for the agent"
    correct: true
    why: "The programs and maps stay in the kernel, kept in the BPF file system at /sys/fs/bpf. What needs the agent is new work: cilium-cni asks it to set up each new pod."
  - text: "They lose their network until the agent is back, because the agent forwards every packet"
    why: "The agent loads and updates the programs; the kernel runs them. No packet passes through the agent."
  - text: "Their traffic falls back to the host's iptables rules"
    why: "There is nothing to fall back to: the eBPF programs stay attached and keep deciding."
```

## Getting to another node: tunnel or native routing

**The plain idea.** As in `calico-primer`, a letter for another building either goes inside an envelope addressed to that building's mail room, or the postal service learns the room numbers. Cilium offers both, and its envelope can carry the sender's badge.

**Tunnel mode** is Cilium's default (`routingMode=tunnel`). The nodes form a mesh of tunnels with the Virtual Extensible LAN (VXLAN) protocol on User Datagram Protocol (UDP) port 8472, the Linux default and not the standard 4789, or with Geneve, the Generic Network Virtualization Encapsulation, on UDP 6081 (`tunnelProtocol=geneve`).

The network only routes node addresses. Cilium's documentation lists the cost: VXLAN adds 50 bytes to every packet, so the pods' maximum transmission unit (MTU) is 50 bytes smaller than the node's. Its gains: the network needn't know any PodCIDR, new nodes join by themselves, and the tunnel header can carry the source identity.

**Why the tunnel is the default.** Cilium's documentation gives a plain reason: it is the mode with the fewest requirements on the network underneath ([Cilium: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)). If the nodes can reach each other, pods can too, and nobody has to ask the network team for anything. The price is paid in every packet. The same page notes that larger frames shrink it: 50 bytes out of 9000 is a much smaller share than 50 out of 1500.

**Why a second tunnel format exists.** VXLAN gives a sender one 24-bit number to describe a packet with, meant to name a virtual network. Geneve's editors argued that this space fills up quickly once you want to carry anything else with a packet, so Geneve adds options of variable length ([RFC 8926 §1](https://www.rfc-editor.org/rfc/rfc8926.html#section-1)). Cilium fits an identity into either header. Geneve's options also have one optional use in Cilium, described under Services below: telling a backend which Service address the client used.

**Native routing** (`routingMode=native`) hands a packet that isn't for a local pod to the node's own routing table, as it is. Cilium then needs `ipv4NativeRoutingCIDR`, the range it may route without translating addresses (in the labs, `10.42.0.0/16`), and the documentation sets one condition: "the network connecting the cluster nodes must be capable of routing PodCIDRs". There are two ways to meet it:

- nodes on one layer 2 segment can add routes to each other's PodCIDRs themselves, with `autoDirectNodeRoutes=true`. In the labs that covers cp and w1, both in rack 1's `192.168.1.0/24`, but not w2 in rack 2;
- otherwise the network must learn the PodCIDRs, and in a data center that means BGP.

**Cilium's BGP control plane** (`bgpControlPlane.enabled=true`) runs a BGP speaker inside each agent and is configured with three resources: a `CiliumBGPClusterConfig` (which nodes, their autonomous system (AS) number, and their peers' addresses and AS), a `CiliumBGPPeerConfig` (timers and address families), and a `CiliumBGPAdvertisement` (what to announce: `PodCIDR`, or a Service's `LoadBalancerIP`).

Its documentation warns that it "does not program the datapath": it tells the leaves where each PodCIDR is, but it is not how nodes learn routes to each other. In the labs each node gets those from its own route to the leaf, and the leaf learns the PodCIDRs over BGP.

| | Tunnel (VXLAN or Geneve) | Native routing |
|---|---|---|
| On the wire between racks | UDP 8472 (or 6081), outer addresses the nodes' | the pod's own packet |
| Pod MTU | the node's minus the header (50 bytes for VXLAN) | the node's |
| The network must | route the node addresses and pass the UDP port | route every PodCIDR |
| Source identity | can ride in the tunnel header | looked up in the ipcache by source address |

<details class="deeper"><summary>Going deeper: who wrote Geneve, and how the BGP speaker got into the agent</summary>

**Who wrote Geneve.** Geneve's editors were J. Gross, I. Ganga of Intel and T. Sridhar of VMware ([RFC 8926](https://www.rfc-editor.org/rfc/rfc8926.html)).

**How the speaker got into the agent.** Cilium 1.10, in May 2021, first announced Service addresses by building in MetalLB, a separate project; the release post explains that companies running their own data centers needed a way to join Kubernetes to networks that already spoke BGP ([Cilium 1.10 release post](https://cilium.io/blog/2021/05/20/cilium-110/)). Version 1.12 brought in GoBGP as the engine, and 1.13 could announce both pod ranges and Service addresses with it ([Cilium 1.13 release post](https://isovalent.com/blog/post/cilium-release-113/)).

The three resources this lesson describes date from 1.16. Until then a single resource held everything, so settings had to be repeated for each neighbor, and every peer got the same announcements; the new resources were modeled on what BGP daemons offer, such as peer templates ([Cilium 1.16 release post](https://isovalent.com/blog/post/cilium-1-16/)).

</details>

<details class="deeper"><summary>Going deeper: WireGuard on top</summary>

- With `encryption.enabled=true` and `encryption.type=wireguard`, each node makes a key pair, publishes its public key on its `CiliumNode`, and sends traffic to pods on other nodes through the device `cilium_wg0`, on UDP port 51871. Pod traffic within one node isn't encrypted.
- In tunnel mode such a packet is wrapped twice, first by VXLAN or Geneve, then by WireGuard. Cilium's page gives no overhead figure for this; in `cilium-fabric-encryption` you read the MTU and capture both on the fabric.
- Cilium could already encrypt with IPsec since version 1.4. WireGuard was added in 1.10, the work of Martynas Pumputis and Sebastian Wicki, because it has no ciphers or key sizes to choose, because keys are made and rotated without an operator, and because it appears as an ordinary network interface that Cilium's programs can send packets to ([Cilium 1.10 release post](https://cilium.io/blog/2021/05/20/cilium-110/)).

</details>

<details class="deeper"><summary>Going deeper: ClusterMesh, more than one cluster as one network</summary>

The labs run one cluster. **ClusterMesh** connects several, so that pods in one can reach pods in another directly, by their own addresses, with the same identity-based policy. Cilium's ClusterMesh pages set it out:

- **A name and a number per cluster.** Each cluster needs a unique name (`cluster.name`, at most 32 characters, lower-case letters, digits and dashes) and a cluster ID (`cluster.id`) from 1 to 255, unique across every connected cluster. The chart's defaults, `default` and `0`, are only for a cluster that never joins a mesh. Changing either on a cluster with running workloads means restarting those workloads.
- **The clustermesh-apiserver.** Each cluster runs `clustermesh-apiserver` pods. Each pod holds an embedded etcd, which the other clusters read over mutual Transport Layer Security (TLS) through a LoadBalancer or NodePort Service, plus a container that copies the cluster's own Cilium and Kubernetes state into that etcd, and one (`kvstoremesh`) that pulls the remote clusters' state in. The agents program their datapath from both. Packets go node to node; nothing sits in the path. You set it up with the `cilium` command: `cilium clustermesh enable` on each cluster, then `cilium clustermesh connect`, in one direction only.
- **Identities across clusters.** An identity's number carries the cluster ID in its upper bits (Cilium's source, `pkg/identity/numericidentity.go`), and every pod's labels include `io.cilium.k8s.policy.cluster` with its cluster's name. So a node can tell a web pod in cluster 1 from one in cluster 2. Since Cilium 1.19 a policy selects endpoints in its own cluster only, unless a rule names that label; and policies are not copied between clusters, you apply them in each.
- **Global Services.** A Service with the annotation `service.cilium.io/global: "true"`, with the same name and namespace in each cluster, is balanced across the backends of all of them. `service.cilium.io/shared: "false"` takes this cluster's backends out of what it offers the others.
- **The network's part.** Every node needs IP connectivity to every node in the other clusters, by each node's InternalIP. Pod ranges must not overlap anywhere in the mesh: a node finds a packet's identity by its source address in the ipcache, so no two pods may share one. All clusters must use the same datapath mode; in native routing, `ipv4NativeRoutingCIDR` must cover every cluster's pod ranges. Cilium versions may differ by at most one minor release, and `clustermesh.maxConnectedClusters` (255 by default) must be the same everywhere and set once, at install.
- **What doesn't mix.** The egress gateway, later in this lesson, "is not compatible with the Cluster Mesh feature". All connected clusters form one trust domain: the documentation tells you to connect only clusters that trust each other.

</details>

```show
title: One pod packet across racks, in a tunnel and natively routed
text: Step through a pod on cp sending to a pod on w2, first in VXLAN, then natively routed before and after the fabric learns w2's PodCIDR.
simplifies: Replies, the leaves' bridge and the session setup are left out. Node addresses and AS numbers are the cilium-fabric plan's; w2's PodCIDR is shown by name because Kubernetes picks it.
stage:
  nodes:
    cp: {at: [40, 140], kind: router, label: "cp 192.168.1.10"}
    leaf1: {at: [280, 140], kind: router, label: "leaf1 AS 65101"}
    spine1: {at: [520, 40], kind: router, label: "spine1 AS 65001"}
    leaf2: {at: [760, 140], kind: router, label: "leaf2 AS 65102"}
    w2: {at: [980, 140], kind: router, label: "w2 192.168.2.12"}
  links: [cp-leaf1, leaf1-spine1, spine1-leaf2, leaf2-w2]
tables:
  "leaf1's routes":
    columns: [destination, via]
    rows: [["192.168.2.0/24", spine1], ["w2's PodCIDR", "none"]]
simulate:
  - caption: Tunnel mode. cp's program wraps the pod's packet in VXLAN, from cp's address to w2's, on UDP port 8472. The fabric routes node addresses only, and never sees a pod address.
    send:
      - path: [cp, leaf1, spine1, leaf2, w2]
        label: VXLAN
        pdu: {proto: VXLAN in UDP, outer src addr: 192.168.1.10, outer dst addr: 192.168.2.12, UDP dst port: 8472, inner dst addr: "pod in w2's PodCIDR"}
        tag: [UDP dst port, inner dst addr]
    ports: {cp:leaf1: {text: "UDP 8472", tone: info}}
  - caption: Native routing, before BGP. The packet leaves cp with its pod addresses. leaf1 has no route to w2's PodCIDR, so it drops it.
    send: [{path: [cp, leaf1, spine1], label: "→ pod on w2", drop: "leaf1: no route"}]
    ports: {cp:leaf1: {text: "pod addresses", tone: warn}}
  - caption: w2's BGP control plane announces its PodCIDR to leaf2, and the fabric passes it on to leaf1 through the spine, as it does any route.
    send:
      - from: w2
        to: leaf2
        label: "UPDATE w2's PodCIDR"
        pdu: {proto: BGP UPDATE, NLRI: "w2's PodCIDR", NEXT_HOP: 192.168.2.12}
      - {path: [leaf2, spine1, leaf1], label: "UPDATE, passed on"}
    tables: {"leaf1's routes": {set: [["w2's PodCIDR", "spine1 (BGP)"]]}}
  - caption: The same packet now travels the fabric as it is, routed hop by hop to w2, with no header added and the pods' full MTU.
    send: [{path: [cp, leaf1, spine1, leaf2, w2], label: "pod → pod, plain"}]
    ports: {cp:leaf1: {text: native, tone: ok}, leaf2:w2: {text: delivered, tone: ok}}
```

```quiz
question: "A cluster runs in native routing mode, with Cilium's BGP control plane announcing each node's PodCIDR to the leaves. Pod-to-pod traffic across racks still fails, and leaf1 has every PodCIDR in its table. What is a likely cause?"
choices:
  - text: "The sending node itself has no route toward the other racks' PodCIDRs, because the BGP control plane doesn't program the node's datapath"
    correct: true
    why: "The BGP control plane only announces. The node still needs its own route (here, toward its leaf) for pod addresses in other racks."
  - text: "VXLAN on UDP 8472 is blocked between the racks"
    why: "In native routing there is no VXLAN: the pod's packet travels as it is."
  - text: "The pods in the two racks have different identities"
    why: "Identities decide policy, not reachability; different identities are normal and policy may allow them."
```

```quiz
question: "Your nodes sit in two racks behind leaves you control, and you want pods to keep the node's full MTU. Which setup gives you that?"
choices:
  - text: "Native routing, with the BGP control plane announcing each node's PodCIDR to its leaf, and on each node a route toward its leaf for other racks' pod addresses"
    correct: true
    why: "Native routing adds no header, so the pod MTU is the node's. The fabric must then route every PodCIDR, which BGP tells it; nodes in one rack could also use autoDirectNodeRoutes."
  - text: "Tunnel mode with Geneve instead of VXLAN"
    why: "Geneve is a tunnel too: it adds its own header to every packet, so the pod MTU is still smaller than the node's."
  - text: "Native routing with autoDirectNodeRoutes alone"
    why: "autoDirectNodeRoutes only works between nodes on one layer 2 segment; cp and w2 are in different racks, so the leaves still need the PodCIDRs."
```

## Services without kube-proxy

**The plain idea.** kube-proxy is like a receptionist who takes every letter addressed to "the sales department" and rewrites the envelope to one salesperson's desk, letter after letter. Cilium's way is to tell the writer the salesperson's desk once, when they first sit down to write, so the letters are addressed right from the start.

**Replacing kube-proxy.** In the labs k3s starts with `--disable-kube-proxy`, and Cilium is installed with `kubeProxyReplacement=true`. Cilium then handles ClusterIP, NodePort, LoadBalancer and externalIPs Services, and hostPort, with eBPF maps instead of iptables chains. Because nothing else now makes the `kubernetes` Service work, the agent must be told where the API server is: `k8sServiceHost=192.168.1.10` and `k8sServicePort=6443`, cp's address and k3s's port.

**Why replace it.** The release post for Cilium 1.6, the first version that could run a cluster entirely without kube-proxy, gives two reasons. A lookup in a hash table costs about the same however many Services exist, where a chain of iptables rules is walked one rule at a time. And one changed Service means one changed entry, where iptables has entire tables of rules replaced ([Cilium 1.6 release post](https://cilium.io/blog/2019/08/20/cilium-16/)). The cost is dependence: Services now work only if Cilium works, so a node whose agent never started has no Services at all.

**Socket load balancing.** For pods' own connections, Cilium's documentation says kube-proxy replacement depends on **socket load balancing**, which it calls socket-LB: an eBPF program at the socket hooks checks the destination at `connect()` (and at `sendmsg` and `recvmsg` for UDP), and if it is a Service address, picks a backend there and then. The socket is connected straight to the backend pod, so no packet ever carries the ClusterIP and no address translation happens per packet. A capture on the fabric shows pod address to pod address.

These hooks attach to a cgroup version 2 hierarchy, which Cilium mounts at `/run/cilium/cgroupv2` by default (`cgroup.autoMount`, `cgroup.hostRoot`). `socketLB.hostNamespaceOnly=true` turns the rewrite off inside pods, and then the program at the pod's veth translates per packet instead.

**Two old answers, combined.** The same post sets out the choice behind this design. An application can pick a server itself, which costs one decision per connection but means changing the application. Or a box in the network can translate, which the application never notices but which rewrites every packet in both directions.

Translating inside the connect call takes the better half of each: the application still sees an ordinary Service, and the work is done once ([Cilium 1.6 release post](https://cilium.io/blog/2019/08/20/cilium-16/)). In a capture this has a visible effect: you won't find the Service's address on the wire, so filter for the pod's address instead.

**Traffic from outside.** A client outside the cluster has no Cilium socket hooks. Its packet to a NodePort or LoadBalancer address is translated by the program on the node's interface. By default (`loadBalancer.mode=snat`) the node translates the destination to a backend and the source to itself, so replies come back through it. With **Direct Server Return (DSR)**, the backend answers the client directly.

**What the default, source NAT, trades.** The documentation says it needs no change to packet sizes; the cost is the extra hop back for every reply, and a backend that never learns who the client was. It doesn't say why SNAT is the default.

DSR removes both costs, but the backend must then be told which Service address to answer from. Cilium puts that information into the packet, which lowers the size a pod may send ([Cilium: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/)). The effect is a choice between a detour that needs nothing special and a shortcut the network has to tolerate.

You read the maps in `cilium-fabric-service-lb`: `cilium-dbg service list` prints each Service frontend (address and port), its type and its backends; `cilium-dbg bpf lb list` prints the same from the eBPF map itself; `cilium-dbg status --verbose` has a `KubeProxyReplacement Details` block with the socket load balancing and the forwarding mode.

<details class="deeper"><summary>Going deeper: who removed kube-proxy</summary>

Cilium could first run a cluster entirely without kube-proxy in version 1.6 (August 2019), work by Daniel Borkmann and Martynas Pumputis; the same release introduced socket load balancing ([Cilium 1.6 release post](https://cilium.io/blog/2019/08/20/cilium-16/)). Maglev was added in version 1.9, in November 2020 ([Cilium 1.9 release post](https://cilium.io/blog/2020/11/10/cilium-19/)).

</details>

<details class="deeper"><summary>Going deeper: DSR dispatch, Maglev and affinity</summary>

- `loadBalancer.mode` is `snat` (the default), `dsr`, `hybrid` (DSR for TCP, SNAT for UDP) or `annotation` (chosen per Service). DSR needs a way to tell the backend the original destination: an IP option (`loadBalancer.dsrDispatch=opt`) or IP-in-IP, which need native routing, or Geneve, which works in both modes. VXLAN can't carry it.
- `loadBalancer.algorithm=maglev` picks backends by consistent hashing, so every node picks the same backend for a flow; it applies to traffic from outside the cluster only. Its table has 16381 entries by default, which the documentation sizes for about 160 backends per Service.
- `sessionAffinity: ClientIP` keeps a client on one backend; the default timeout is three hours. With socket load balancing, the client is known by its network namespace, not its address.

**Where Maglev comes from.** Maglev is Google's own load balancer, in service since 2008 and described by Danielle Eisenbud and colleagues in 2016 ([Eisenbud et al., 2016](https://www.usenix.org/conference/nsdi16/technical-sessions/presentation/eisenbud)). Routers spread packets over many Maglev machines, so a connection can land on a machine that has never seen it. Sharing connection state among the machines would have slowed forwarding.

Instead, each machine computes the same table from the same list of backends, and so reaches the same answer alone. Backends take turns claiming slots in the table, which keeps their shares almost equal. The paper keeps the table more than 100 times larger than the number of backends, so that those shares differ by at most 1%; that rule is where Cilium's figure of about 160 backends for 16381 slots comes from.

**Why DSR has more than one way to dispatch.** By default Cilium puts the Service address into an IP option, and for TCP only into the first packet of a connection. But some data center routers handle packets with unknown options in slow software and drop them above a threshold. Geneve dispatch carries the information in a Geneve option instead, and a third way, IP-in-IP tunneling, also avoids IP options ([Cilium: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/)).

</details>

```show
title: A pod connects to a ClusterIP, and a client to a NodePort
text: Step through a pod on w1 opening a connection to a Service whose backend is on w2, then a client outside the cluster reaching the same Service through w1's NodePort.
simplifies: One backend, no policy; the ClusterIP is named, not numbered, because Kubernetes picks it from 10.43.0.0/16. The client's address is the cilium-fabric plan's.
stage:
  nodes:
    pa: {at: [40, 40], kind: host, label: "pod a (w1)"}
    w1: {at: [320, 140], kind: router, label: "w1 192.168.1.11"}
    w2: {at: [620, 140], kind: router, label: "w2"}
    pb: {at: [900, 140], kind: host, label: "backend pod b"}
    cl: {at: [40, 240], kind: host, label: "client 192.168.20.100"}
  links: [pa-w1, cl-w1, w1-w2, w2-pb]
tables:
  "Service map on w1":
    columns: [frontend, backends]
    rows: [["web's ClusterIP:80", "pod b:80"], ["w1's eth1:NodePort", "pod b:80"]]
simulate:
  - caption: Pod a calls connect() to web's ClusterIP, port 80. Cilium's socket program on w1 finds the address in the Service map and picks pod b, before any packet exists.
    ports: {w1:pa: {text: "connect(): → b", tone: info}}
  - caption: The socket is now connected to pod b's own address. Even the first packet, the SYN, leaves pod a addressed to pod b, and the fabric never sees the ClusterIP.
    send:
      - path: [pa, w1, w2, pb]
        label: "SYN → pod b:80"
        pdu: {proto: TCP SYN, src addr: pod a, dst addr: "pod b (not the ClusterIP)", dst port: 80}
        tag: [dst addr]
    ports: {w2:pb: {text: no NAT, tone: ok}}
  - caption: A client outside the cluster sends to w1's NodePort. It has no Cilium socket hook, so w1's program on its network interface translates this packet, to pod b and with w1 as the new source (SNAT, the default mode).
    send:
      - path: [cl, w1, w2, pb]
        label: "→ NodePort, translated"
        pdu: {proto: TCP SYN, src addr: "w1 (after SNAT)", dst addr: "pod b (after DNAT)", dst port: 80}
        new: [src addr, dst addr]
    ports: {w1:cl: {text: "DNAT + SNAT", tone: warn}}
  - caption: Pod b's reply goes to w1, which translates it back and returns it to the client. With DSR, pod b would answer the client directly, and w1 would see only the request.
    send: [{path: [pb, w2, w1, cl], label: "reply, via w1"}]
```

```quiz
question: "With socket load balancing on, you capture on the spine while pod a on w1 talks to a ClusterIP Service whose backend is on w2. Which destination address do the packets carry?"
choices:
  - text: "The backend pod's address, because the socket was connected to the backend at connect()"
    correct: true
    why: "Socket load balancing picks the backend when the connection is made and connects the socket to it, so no packet carries the ClusterIP."
  - text: "The ClusterIP, translated only at the backend's node"
    why: "That isn't how either kube-proxy or Cilium works: with kube-proxy the sending node translates; with socket load balancing nothing needs translating."
  - text: "The ClusterIP inside a VXLAN header"
    why: "The tunnel, if used, wraps the packet the pod sent, and with socket load balancing that packet is already addressed to the backend."
```

```quiz
question: "A capture on the fabric shows packets from a pod with a Service's ClusterIP as their destination. What does that tell you?"
choices:
  - text: "Socket load balancing isn't rewriting that pod's connections: kube-proxy replacement is off or half set up, socketLB.hostNamespaceOnly is on, or the socket hooks don't cover that pod"
    correct: true
    why: "With socket load balancing working, the socket is connected to a backend at connect(), so no packet carries the ClusterIP. cilium-dbg status --verbose shows which part is missing."
  - text: "Everything is normal: ClusterIPs are always translated by the receiving node"
    why: "The receiving node never sees a ClusterIP with socket load balancing; and with kube-proxy, or with translation at the pod's veth, it is the sending node that translates."
  - text: "The Service has no backends"
    why: "With no backends there is nothing to connect to, and the connection fails; it doesn't explain a ClusterIP on the wire between nodes."
```

## Leaving the cluster: masquerading and the egress gateway

**The plain idea.** Letters from the staff of a big company go out through its mail room, which stamps the company's return address on every envelope. The outside world can answer them, but it can't tell which employee wrote a letter. If a bank will only accept letters from the billing department, the company needs a separate post box for billing, with its own known address.

**Masquerading.** Pod addresses mean nothing to the network outside the cluster: in the labs, `client` at `192.168.20.100` has no route to `10.42.0.0/16`. So, by Cilium's masquerading page, Cilium rewrites the source address of traffic leaving the cluster to the IPv4 address of the node it leaves from, and the reply comes back to that node. Traffic to destinations inside `ipv4NativeRoutingCIDR` is not masqueraded, and neither is traffic to the other cluster nodes.

The labs set `bpf.masquerade=true`, so it is done by an eBPF program on the node's devices, which the page calls the most efficient implementation; it depends on the eBPF NodePort code of kube-proxy replacement. Without it, Cilium falls back to iptables rules, the legacy implementation.

So when a pod on w1 opens a connection to `client`, the destination is outside `10.42.0.0/16`, and the packet arrives at `client` from w1's own address, `192.168.1.11`. Another pod on w1 arrives from the same address, and a pod on w2 from w2's, `192.168.2.12`. A firewall outside the cluster sees only nodes. It can't allow the billing pods and refuse the others, and since pods move between nodes, it can't even pin billing to one node's address.

**The egress gateway.** Cilium's answer is a **`CiliumEgressGatewayPolicy`**: traffic from the pods it selects, toward the destinations it names, is sent to a chosen gateway node and leaves the cluster there with a source address you chose, the **egress IP**. The policy is cluster-scoped, so it has no namespace of its own. A policy for the billing case could read:

```yaml
apiVersion: cilium.io/v2
kind: CiliumEgressGatewayPolicy
metadata:
  name: billing-to-partner
spec:
  selectors:
    - podSelector:
        matchLabels:
          io.kubernetes.pod.namespace: billing
  destinationCIDRs:
    - 192.168.20.100/32
  egressGateway:
    nodeSelector:
      matchLabels:
        kubernetes.io/hostname: w2
    egressIP: 192.168.2.50
```

| Field | Means |
|---|---|
| `selectors` | which pods: one or more `podSelector` entries with `matchLabels` or `matchExpressions`. A namespace is chosen with the special label `io.kubernetes.pod.namespace`; an optional `nodeSelector` next to a `podSelector` limits it to pods on some nodes |
| `destinationCIDRs` | which destinations the policy covers; `excludedCIDRs` carves exceptions out of them |
| `egressGateway.nodeSelector` | which node is the gateway, by its labels; if several match, the first by name |
| `egressGateway.egressIP` | the source address the traffic leaves with. Instead you may give `interface`, and the first address on that device is used. Never both: Cilium ignores a policy that sets both |

Four things the documentation insists on:

- **It has to be switched on.** It needs `egressGateway.enabled=true` together with `bpf.masquerade=true` and `kubeProxyReplacement=true`, and then a restart of both the agents (`kubectl rollout restart ds cilium -n kube-system`) and the operator (`kubectl rollout restart deploy cilium-operator -n kube-system`).
- **The egress IP must already be on the gateway.** It "must be assigned to a network device on the node": Cilium uses the address, it doesn't add it. If the gateway has no matching address, the traffic is dropped with the reason `No Egress IP configured`; if no node matches the selector, traffic to those destinations is dropped too.
- **It doesn't work with everything.** It isn't compatible with ClusterMesh (the gateway must be in the pods' own cluster), with the `CiliumEndpointSlice` feature, or with identities kept in a key-value store (`identityAllocationMode` must be `crd`, the default).
- **New pods wait a moment.** When a pod starts, there is a delay before the policy covers it, and its first connections may leave with its node's address instead of the egress IP.

You read what each agent does with the policies with `kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf egress list`: `kubectl exec` runs a command in a pod, `ds/cilium` picks one pod of the `cilium` DaemonSet, and `cilium-dbg bpf egress list` prints the agent's egress map.

Its columns are **Source IP** (a pod the policy selects), **Destination CIDR**, **Egress IP** (the address the gateway translates to) and **Gateway IP** (the gateway node's own address). On every agent except the gateway's, Egress IP shows `0.0.0.0`: they only forward to the gateway, which is the one node that translates.

<details class="deeper"><summary>Going deeper: the people behind the egress gateway</summary>

The egress gateway arrived in Cilium 1.10 (May 2021), contributed mainly by Yongkun Gui and Bolun Zhao of Google. The release post describes the pain exactly as this lesson does: older systems have one fixed address that a firewall recognizes, while a containerized application shows up from whichever node it happens to run on, which makes it hard to draw a security boundary or to audit ([Cilium 1.10 release post](https://cilium.io/blog/2021/05/20/cilium-110/)).

</details>

```show
title: A billing pod reaches a partner that trusts one address
text: Step through a pod in namespace billing on w1 connecting to the partner service on client, before and after an egress gateway policy with w2 as the gateway.
simplifies: The leaves and spine are drawn as one fabric, and replies are not drawn. How w1 carries the packet to w2 (tunnel or native routing) is left out; the pod's address is named, not numbered.
stage:
  nodes:
    pod: {at: [40, 60], kind: host, label: "billing pod (w1)"}
    w1: {at: [280, 60], kind: router, label: "w1 192.168.1.11"}
    fab: {at: [520, 170], kind: switch, label: fabric}
    w2: {at: [280, 280], kind: router, label: "w2 192.168.2.12"}
    client: {at: [860, 170], kind: server, label: "client 192.168.20.100"}
  links: [pod-w1, w1-fab, w2-fab, fab-client]
tables:
  "egress map on w1":
    columns: [source, destination, egress IP, gateway]
    rows: [["billing pod", "-", "-", "-"]]
simulate:
  - caption: No policy yet. The billing pod connects to 192.168.20.100, outside 10.42.0.0/16, so w1's eBPF program masquerades the packet to w1's own address on its way out.
    send:
      - path: [pod, w1, fab, client]
        label: "from 192.168.1.11"
        pdu: {proto: TCP SYN, src addr: 192.168.1.11, dst addr: 192.168.20.100}
        tag: [src addr]
        drop: "accepts only .2.50"
    ports: {w1:fab: {text: masquerade, tone: info}}
  - caption: The partner service accepts only 192.168.2.50, so it refuses the connection. It would have to trust w1 to let it in, and with that every pod that ever runs on w1.
    ports: {client:fab: {text: refused, tone: bad}}
  - caption: You add 192.168.2.50 to w2's eth1, then apply the policy above. Every agent writes it into its egress map; w1's says traffic from the billing pod to 192.168.20.100/32 goes to gateway w2.
    tables: {"egress map on w1": {set: [["billing pod", 192.168.20.100/32, 0.0.0.0, 192.168.2.12]]}}
    ports: {w2:fab: {text: "+ 192.168.2.50", tone: info}, client:fab: null}
  - caption: The pod connects again. w1's program matches the policy and, instead of masquerading, sends the packet on to w2.
    send: [{path: [pod, w1, fab, w2], label: "to the gateway"}]
    ports: {w1:fab: {text: to gateway w2, tone: ok}}
  - caption: w2 translates the source to the egress IP and sends the packet to client. The partner sees 192.168.2.50 and accepts. A pod in another namespace on w1 still leaves as 192.168.1.11, so the partner can tell billing apart.
    send:
      - path: [w2, fab, client]
        label: "from 192.168.2.50"
        pdu: {proto: TCP SYN, src addr: 192.168.2.50, dst addr: 192.168.20.100}
        new: [src addr]
    ports: {w2:fab: {text: "SNAT .2.50", tone: ok}, client:fab: {text: accepted, tone: ok}}
```

What happened: masquerading gave the outside world a return address it could reach, but one per node, shared by every pod there. The policy picked out one group of pods, the billing namespace, and one destination, and gave that traffic its own fixed address on one node. The price is a detour through w2 for billing's traffic, a gateway that the traffic depends on (moving the gateway breaks existing connections, the documentation warns), and an address you have to put on w2 yourself.

In `cilium-fabric-egress`, the step of the `cilium-fabric` series after encryption, you do exactly this: a pod in namespace `billing` on w1, the gateway w2 with the egress IP `192.168.2.50`, and a partner service on `client` that only accepts that address.

```quiz
question: "Two pods on w1, one in namespace billing and one in namespace web, both connect to client at 192.168.20.100. No egress gateway policy exists. What source address does client see?"
choices:
  - text: "192.168.1.11 for both, because w1 masquerades traffic leaving the cluster to its own address"
    correct: true
    why: "192.168.20.100 is outside ipv4NativeRoutingCIDR, so Cilium rewrites the source to the node's address. Both pods share it, which is why a firewall can't tell them apart."
  - text: "Each pod's own address from w1's PodCIDR"
    why: "Only traffic to destinations inside ipv4NativeRoutingCIDR (10.42.0.0/16 here) keeps the pod's address; client is outside it."
  - text: "192.168.2.50 for both"
    why: "That is the egress IP, used only for traffic a CiliumEgressGatewayPolicy selects, and only once the policy exists."
```

```quiz
question: "You apply the egress gateway policy, but billing's traffic to client is now dropped with the reason No Egress IP configured. What is the likely cause?"
choices:
  - text: "192.168.2.50 isn't on any device of w2, the gateway node"
    correct: true
    why: "Cilium uses the egress IP but doesn't add it: the address must already be assigned to a network device on the gateway node."
  - text: "bpf.masquerade is off"
    why: "eBPF masquerading is a requirement for turning the feature on, but this drop reason is about the gateway node's addresses, not about masquerading."
  - text: "The pod started only a moment ago"
    why: "A new pod's first connections may skip the policy and leave with the node's address, but they aren't dropped for a missing egress IP."
```

## Hubble: what the datapath saw

**The plain idea.** Each guard post keeps a logbook: who came to the door, where they were going, and whether they were let in. Head office can ask every post for its book at once.

**The parts.** The **Hubble server** runs inside every agent, records the flows of that node's datapath and serves them over gRPC on TCP port 4244. The `hubble` command is in every agent pod and reads its own node's flows through a local socket.

**Hubble Relay** (`hubble.relay.enabled=true`) connects to every node's server and serves the whole cluster's flows; its Service, `hubble-relay`, listens on port 80 without TLS.

**Hubble UI** (`hubble.ui.enabled=true`) draws a service map from Relay's flows; its Service, `hubble-ui`, is port 80 to the pod's 8081. In PYITE you open it from the lab's web pages, through PYITE's page proxy, with no port forwarding of your own.

**Why Hubble exists, and why in this shape.** Hubble was built to answer questions operators couldn't answer from a list of pods: who talks to whom, what is failing, and whether it is name resolution, the network or the application ([Announcing Hubble, 2019](https://cilium.io/blog/2019/11/19/announcing-hubble/)). Cilium's programs already see every packet and know both identities, so recording needs no change to any application.

Recording happens on each node, and Relay only gathers the results. So if Relay is down, every node still records its own flows, and you can still ask each one.

<details class="deeper"><summary>Going deeper: from one node's flows to the cluster's</summary>

Hubble was announced in November 2019 ([Announcing Hubble, 2019](https://cilium.io/blog/2019/11/19/announcing-hubble/)). At first each node could only be asked on its own. Relay was added as a preview in Cilium 1.8 (June 2020), contributed by Robin Hahling and Michi Mutsuzaki, because collecting a cluster's view node by node was, in the release post's word, "tedious" ([Cilium 1.8 release post](https://cilium.io/blog/2020/06/22/cilium-18/)).


</details>

**A flow, read.** Cilium's documentation shows flow lines like this one, from its own example cluster:

```text
May  4 13:23:47.852: default/xwing:42818 <> default/deathstar-c74d84667-cx5kp:80 Policy denied DROPPED (TCP Flags: SYN)
```

| Part | Here | Means |
|---|---|---|
| time | `May  4 13:23:47.852` | when the datapath saw the packet |
| source | `default/xwing:42818` | namespace, pod and port; Hubble names pods, not only addresses |
| arrow | `<>` | between the two ends; the setup page's example line has `->` |
| destination | `default/deathstar-…:80` | the pod and port it was going to |
| reason, verdict | `Policy denied DROPPED` | dropped, and why |
| flags | `TCP Flags: SYN` | a first packet that never got through |

`hubble observe` prints such lines. Its filters narrow them down: `--pod` (from or to one pod), `--verdict DROPPED`, `--protocol http` (layer 7 flows, when a policy sends them through the proxy), `--encrypted` or `--unencrypted` (WireGuard), `--reply` or `--not-reply`. `hubble status` tells you how many flows the node or Relay holds against its maximum, and how many nodes Relay reaches.

```show
title: One dropped packet, from the datapath to your screen
text: Step through a packet that a policy drops on w2 becoming a line in hubble observe on cp.
simplifies: One flow, one node; the flow buffer, TLS between Relay and the servers, and the other nodes' streams are left out.
scene:
  type: ladder
  from: "Hubble's parts and ports, Cilium 1.20 docs (setup, CLI and UI pages, chart services)"
  parties: [{dp: "w2's datapath"}, {srv: "Hubble server (w2)"}, {relay: Hubble Relay}, {cli: "hubble on cp"}, {ui: Hubble UI}]
simulate:
  - caption: The program at a pod's door on w2 drops a SYN because no policy allows it, and hands the event to the agent.
    send: [{from: dp, to: srv, label: "event: dropped, policy denied"}]
    mark: {dp: {text: DROPPED, tone: bad}}
  - caption: The Hubble server in w2's agent turns the event into a flow, with the pod names of both ends, and keeps it among the node's recent flows.
    mark: {srv: "flow with names"}
  - caption: Relay holds a gRPC stream to every node's server on TCP 4244, and gets the new flow from w2.
    send: [{from: srv, to: relay, label: "flow, gRPC (TCP 4244)"}]
  - caption: You run hubble observe --verdict DROPPED against Relay, so you see drops from every node, not only cp's.
    send: [{from: cli, to: relay, label: "observe --verdict DROPPED"}, {from: relay, to: cli, label: "the flow line"}]
    mark: {cli: {text: "Policy denied", tone: warn}}
  - caption: Hubble UI asks Relay too, and draws the same flow as a red line between the two pods on its service map.
    send: [{from: ui, to: relay, label: "flows for the namespace"}, {from: relay, to: ui, label: "flows, service map"}]
```

```quiz
question: "You run hubble observe inside the agent pod on cp, and the flow you are looking for, between two pods on w2, never appears. Why?"
choices:
  - text: "The hubble command in an agent pod reads only that node's Hubble server, and the flow happened on w2"
    correct: true
    why: "Each node's server records only its own datapath. To see every node's flows, point hubble at Relay, which gathers them."
  - text: "Hubble records only dropped flows"
    why: "Hubble records forwarded flows too; --verdict filters them."
  - text: "Flows between pods on one node are never recorded"
    why: "The datapath on that node sees them, and that node's server records them."
```

## Summary

- Cilium writes its rules for a pod's identity, a number that stands for a set of labels, so a rule stays true when a pod is replaced and gets a new address.
- The agent on each node loads the eBPF programs and fills the maps. Running traffic needs neither the operator nor a working agent; new pods, Services and policies wait for them.
- A program at each pod's own device finds the source and destination identities, applies the policy, picks a backend if needed, and sends the packet on.
- Tunnel mode asks the network only to route node addresses, at the cost of a header on every packet. Native routing adds no header, but every hop must have a route to the pod ranges.
- Cilium's BGP control plane announces pod ranges to the leaves. It does not give the nodes their own routes to each other.
- With socket load balancing, the backend is picked when a pod connects, so no packet carries the Service's address. Traffic from outside the cluster is still translated, on the node that receives it.
- Masquerading makes every pod on a node look like that node from outside. An egress gateway policy gives chosen pods one fixed source address on one gateway node.
- Each node's Hubble server records only that node's flows. Relay gathers them, so one query can show a drop and its reason anywhere in the cluster.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Endpoint | Cilium's word for a group of containers that share one IP address; in Kubernetes, a pod | Concepts for this lesson |
| Security identity | A number for a set of security-relevant labels, the same on every node | Endpoints and identities: the badge on every pod |
| ipcache | Each node's map from addresses to identities, for local and remote endpoints | Endpoints and identities: the badge on every pod |
| Agent and operator | The agent runs on every node and programs its datapath; the operator does once-per-cluster work | Cilium's parts on a node |
| PodCIDR | The range of pod addresses that Kubernetes gives one node | Concepts for this lesson |
| netkit | A pair device like veth that runs its eBPF program inside its own send function | The datapath: a program at every pod's door |
| Tunnel mode | Carrying a pod's packet to another node inside a packet between node addresses | Getting to another node: tunnel or native routing |
| Native routing | Sending the pod's packet as it is, routed by the network | Getting to another node: tunnel or native routing |
| Socket load balancing | Picking a Service's backend at the socket, before any packet exists | Services without kube-proxy |
| Direct Server Return (DSR) | The backend answers an outside client directly, not through the node that took the request | Services without kube-proxy |
| Egress IP | The source address, held by a gateway node, that selected traffic leaves the cluster with | Leaving the cluster: masquerading and the egress gateway |
| Flow | One record of what the datapath did with one packet, with its verdict | Hubble: what the datapath saw |

## Check your understanding

Each section above ends with its own questions. These two tie the sections together.

```quiz
question: "Pod a on w1 is deleted and comes back on w2, with the same labels. Which of these changes?"
choices:
  - text: "Its address, now from w2's PodCIDR, and so the ipcache entries every node holds for it; its identity and the policy stay the same"
    correct: true
    why: "The address comes from the node's range, so it changes with the node. The identity stands for the label set, which didn't change, so no policy is touched."
  - text: "Its identity, because identities are per node"
    why: "An identity has one number for the whole cluster; the node a pod runs on plays no part in it."
  - text: "Nothing, because Cilium keeps a pod's address when it moves"
    why: "With ipam.mode=kubernetes, each node gives out addresses only from its own PodCIDR, so a pod on w2 gets an address from w2's range."
```

```quiz
question: "Pod a on w1 connects to client at 192.168.20.100 and is dropped. Where do you look first to see where it was dropped and why, across every node at once?"
choices:
  - text: "Hubble through Relay, with hubble observe --verdict DROPPED, which shows each drop with its reason"
    correct: true
    why: "Every node's Hubble server records what its datapath did, and Relay gathers them, so one command shows the drop and its reason wherever it happened."
  - text: "cilium-dbg bpf egress list on cp"
    why: "That shows the egress gateway policies as cp's agent has them, not the packets any node dropped."
  - text: "iptables rules on w1"
    why: "With kube-proxy replaced and eBPF masquerading on, Cilium's decisions are in eBPF programs and maps, not iptables chains."
```

## Where you'll see this

- The `cilium-fabric` series, on the same three-node k3s cluster in two racks of an FRR (Free Range Routing) leaf-spine fabric as `calico-fabric` (spine1 in AS 65001; leaf1 in AS 65101 with cp and w1 on `192.168.1.0/24`; leaf2 in AS 65102 with w2 on `192.168.2.0/24`; the registry node `reg` at `192.168.1.5` holding Cilium's images; `client` at `192.168.20.100`):
  - `cilium-fabric-install`: install Cilium 1.20.6 from the lab registry with kube-proxy replaced, read `cilium-dbg status`, the endpoints and the identities, and find no kube-proxy rules on a node.
  - `cilium-fabric-service-lb`: the same Service as in `platform-kubernetes-services`, read from Cilium's maps, socket load balancing seen on the wire, a NodePort from `client`.
  - `cilium-fabric-routing`: VXLAN and Geneve captured on the spine, native routing, and the BGP control plane announcing PodCIDRs to the FRR leaves.
  - `cilium-fabric-hubble`: `hubble observe` on one node and through Relay, filters, and Hubble UI in PYITE.
  - `cilium-fabric-encryption`: WireGuard between nodes, captured on the fabric before and after.
  - `cilium-fabric-datapath-options`: veth against netkit, SNAT against DSR, the bandwidth manager, each as a run you compare.
  - `cilium-fabric-egress`: masquerading seen from `client`, then an egress gateway policy that sends a pod in namespace `billing` on w1 out through w2 with the egress IP `192.168.2.50`, the one address the partner service on `client` accepts.
- `cilium-troubleshooting`: broken Cilium clusters to diagnose with what this module taught.
- Later: `k8s-policy` writes Cilium policies by identity, layer 7 and DNS name; `k8s-gateway` uses Cilium's Gateway API.

## Reference

- [Cilium 1.20: component overview](https://docs.cilium.io/en/v1.20/overview/component-overview/): the agent, the `cilium-dbg` client and its difference from the `cilium` command, the operator "not in the critical path for any forwarding or network policy decision", the CNI plugin asking the node's Cilium API, the Hubble server (gRPC), Relay, CLI and UI, and Kubernetes CRDs as the default data store.
- [Cilium 1.20: terminology](https://docs.cilium.io/en/v1.20/gettingstarted/terminology/): labels and their `k8s:` and `reserved:` sources, endpoints and their node-local IDs, identities from security-relevant labels with one cluster-wide number, reserved identities and their numbers (host 1, world 2, health 4, init 5, remote-node 6, kube-apiserver 7), nodes.
- [Cilium 1.20: identity-based security](https://docs.cilium.io/en/v1.20/security/network/identity/): why address-based rules must change on many nodes for each pod, and how identities avoid it.
- [Cilium 1.20: `cilium-dbg bpf ipcache`](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_ipcache/): the map of IP addresses and CIDRs to identities, local and remote; [`cilium-dbg` command reference](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg/): `status`, `endpoint`, `identity`, `service`, `bpf`.
- [Cilium 1.20: eBPF datapath introduction](https://docs.cilium.io/en/v1.20/network/ebpf/intro/): the XDP, tc, socket operations and send/receive hooks; the program objects (prefilter, endpoint policy, Service, layer 3 encryption, socket-layer enforcement, layer 7 policy to Envoy); attaching to the tc ingress hook of the host side of each veth pair. [Life of a packet](https://docs.cilium.io/en/v1.20/network/ebpf/lifeofapacket/): the overlay device `cilium_vxlan`.
- [Cilium v1.20.6 source, `bpf/bpf_lxc.c`](https://github.com/cilium/cilium/blob/v1.20.6/bpf/bpf_lxc.c): `cil_from_container`, "ingress for veth", for packets leaving the container; `cil_to_container`, only with endpoint routes.
- [Cilium 1.20: tuning guide](https://docs.cilium.io/en/v1.20/operations/performance/tuning/): netkit (`bpf.datapathMode` `veth`, `netkit`, `netkit-l2`, `auto`; kernel 6.8; layer 3 recommended as it removes ARP processing; eBPF host routing, kube-proxy replacement and eBPF masquerading needed; beta; no in-place switch), eBPF host routing, the bandwidth manager.
- [Kernel Newbies: Linux 6.7](https://kernelnewbies.org/Linux_6.7), section "Networking": the "bpf programmable net device" (netkit), whose BPF program is part of the transmit routine, merged in Linux 6.7 (The datapath, netkit).
- [Linux v6.8, `drivers/net/netkit.c`](https://github.com/torvalds/linux/blob/v6.8/drivers/net/netkit.c): "BPF-programmable network device"; programs run in the device's transmit function before the packet reaches the peer; layer 3 mode by default.
- [Cilium 1.20: system requirements](https://docs.cilium.io/en/v1.20/operations/system_requirements/): kernel 5.10 or later, the BPF file system at `/sys/fs/bpf` keeping programs across agent restarts, the ports (VXLAN 8472, Geneve 6081, Hubble server 4244, Relay 4245, WireGuard 51871).
- [Cilium 1.20: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): tunnel mode as the default, VXLAN on UDP 8472 and Geneve on 6081, 50 bytes per packet for VXLAN, the source identity in the tunnel; native routing, `ipv4-native-routing-cidr`, the network "capable of routing PodCIDRs", `auto-direct-node-routes` on one layer 2 network, BGP otherwise.
- [Cilium 1.20: Kubernetes host-scope IPAM](https://docs.cilium.io/en/v1.20/network/concepts/ipam/kubernetes/): `ipam.mode=kubernetes`, addresses from each node's `spec.podCIDRs`.
- [Cilium 1.20: BGP control plane](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane/): `bgpControlPlane.enabled`, and "does not program the datapath"; [its resources](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/): `CiliumBGPClusterConfig`, `CiliumBGPPeerConfig`, `CiliumBGPAdvertisement` with `PodCIDR` and `Service` `LoadBalancerIP`.
- [Cilium 1.20: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/): the Service types covered, `kubeProxyReplacement`, `k8sServiceHost` and `k8sServicePort`, socket-LB at `connect`, `sendmsg` and `recvmsg`, `socketLB.hostNamespaceOnly`, cgroup v2 at `/run/cilium/cgroupv2`, `loadBalancer.mode` (`snat` default, `dsr`, `hybrid`, `annotation`) and DSR dispatch, Maglev (table size 16381, about 160 backends, external traffic only), session affinity (three hours), `cilium-dbg status --verbose` and `cilium-dbg service list`.
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): defaults of `routingMode` (`tunnel`), `tunnelProtocol` (`vxlan`), `ipam.mode` (`cluster-pool`), `kubeProxyReplacement`, `hubble.relay.enabled` and `hubble.ui.enabled` (`false`), `cgroup.autoMount.enabled` and `cgroup.hostRoot`.
- [Cilium 1.20: WireGuard transparent encryption](https://docs.cilium.io/en/v1.20/security/network/encryption-wireguard/): `encryption.type=wireguard`, `cilium_wg0`, UDP 51871, public keys on `CiliumNode`, pod traffic between nodes only, encapsulated twice in tunnel mode.
- [Cilium 1.20: Hubble](https://docs.cilium.io/en/v1.20/observability/hubble/), [setting up Hubble](https://docs.cilium.io/en/v1.20/observability/hubble/setup/) (Relay, TCP 4244 on every node, `hubble status`), [inspecting flows with the CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/) (`--pod`, `--verdict`, `--protocol http`, `--encrypted`, `--reply`; the example flow line quoted above) and [Hubble UI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-ui/) (the service map, port 8081).
- [RFC 7348, VXLAN](https://www.rfc-editor.org/rfc/rfc7348.html): UDP port 4789, the port IANA assigned, which Cilium's Linux default 8472 is not.
- [Cilium v1.20.6 Helm chart, Hubble UI Service](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/templates/hubble-ui/service.yaml) (port 80 to 8081) and [Hubble Relay Service](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/templates/hubble-relay/service.yaml) (80, or 443 with TLS).
- [Cilium 1.20: masquerading](https://docs.cilium.io/en/v1.20/network/concepts/masquerading/): the source of traffic leaving the cluster rewritten to the node's IPv4 address; no masquerading toward `ipv4-native-routing-cidr` or other cluster nodes; the eBPF implementation (`bpf.masquerade`), the most efficient, depending on the eBPF NodePort feature; iptables as the legacy fallback (Leaving the cluster).
- [Cilium 1.20: egress gateway](https://docs.cilium.io/en/v1.20/network/egress-gateway/egress-gateway/): `CiliumEgressGatewayPolicy`, cluster-scoped; `selectors` with `podSelector`, the `io.kubernetes.pod.namespace` label, `nodeSelector`; `destinationCIDRs` and `excludedCIDRs`; `egressGateway.nodeSelector` (first match by name), `egressIP` or `interface`, never both; `egressGateway.enabled`, `bpf.masquerade`, `kubeProxyReplacement` and the agent and operator restarts; the egress IP "must be assigned to a network device on the node"; drops when no gateway or no egress IP (`No Egress IP configured`); incompatible with ClusterMesh, `CiliumEndpointSlice` and `kvstore` identity allocation; the delay for new pods; changing the gateway breaks existing connections; `cilium-dbg bpf egress list` and its columns, `0.0.0.0` on agents other than the gateway's (Leaving the cluster; ClusterMesh fold).
- [Cilium 1.20: IP address management](https://docs.cilium.io/en/v1.20/network/concepts/ipam/): the modes, Cluster Scope as the default, the feature table (one CIDR per node and no dynamic allocation in host-scope and cluster-pool modes), and the warning against changing the mode of a running cluster ("Going deeper: Cilium's IPAM modes").
- [Cilium 1.20: cluster-pool IPAM](https://docs.cilium.io/en/v1.20/network/concepts/ipam/cluster-pool/): the operator's per-node ranges from `clusterPoolIPv4PodCIDRList` in `CiliumNode` `spec.ipam.podCIDRs`, errors in `status.ipam.operator-status`, adding list entries when the pool runs out, the mask size fixed (IPAM fold).
- [Cilium 1.20: multi-pool IPAM](https://docs.cilium.io/en/v1.20/network/concepts/ipam/multi-pool/): `CiliumPodIPPool`, the `ipam.cilium.io/ip-pool` annotation on a pod or namespace, selectors, the `default` pool, `spec.ipam.pools` `requested` and `allocated` on `CiliumNode` (IPAM fold).
- [Cilium v1.20.6 source, `pkg/ipam/service/ipallocator/allocator.go`](https://github.com/cilium/cilium/blob/v1.20.6/pkg/ipam/service/ipallocator/allocator.go): `ErrFull`, "range is full", returned by the host-scope allocator when a node's range has no free address; [`pkg/nodediscovery/nodediscovery.go`](https://github.com/cilium/cilium/blob/v1.20.6/pkg/nodediscovery/nodediscovery.go): in `kubernetes` mode the agent copies the `Node`'s PodCIDRs into its `CiliumNode`'s `spec.ipam.podCIDRs` (IPAM fold).
- [Cilium v1.20.6 Helm chart, `values.yaml`](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/values.yaml): `ipam.operator.clusterPoolIPv4PodCIDRList` (`10.0.0.0/8`) and `clusterPoolIPv4MaskSize` (24); `cluster.name` (at most 32 characters, default `default`) and `cluster.id` (1 to 255, unique across connected clusters, 0 without ClusterMesh); `clustermesh.maxConnectedClusters` (255) (IPAM and ClusterMesh folds).
- [Cilium 1.20: ClusterMesh introduction](https://docs.cilium.io/en/v1.20/network/clustermesh/intro/): what it provides, the `clustermesh-apiserver` with its embedded etcd over mutual TLS and `kvstoremesh`, traffic directly between nodes, one trust domain; [setting up ClusterMesh](https://docs.cilium.io/en/v1.20/network/clustermesh/setup/): unique name and cluster ID 1-255, non-overlapping PodCIDRs, IP connectivity by InternalIP, the same datapath mode, the native routing CIDR covering every cluster, versions within one minor release, `maxConnectedClusters` set once, `cilium clustermesh enable` and `connect` in one direction; [global Services](https://docs.cilium.io/en/v1.20/network/clustermesh/global-services/): `service.cilium.io/global`, `service.cilium.io/shared`, identical name and namespace in each cluster; [multi-cluster policy](https://docs.cilium.io/en/v1.20/network/clustermesh/policy/): policies local to their cluster by default since 1.19, `io.cilium.k8s.policy.cluster`, policies applied in each cluster (ClusterMesh fold).
- [Cilium v1.20.6 source, `pkg/identity/numericidentity.go`](https://github.com/cilium/cilium/blob/v1.20.6/pkg/identity/numericidentity.go): the cluster ID held in the bits above the cluster-local identity, and the `io.cilium.k8s.policy.cluster` label (ClusterMesh fold).
- [Cilium blog: Rethinking Linux Networking and Security for the Age of Microservices](https://cilium.io/blog/2018/04/24/cilium-security-for-age-of-microservices/), April 24, 2018: iptables designed for static environments, addresses that change meaning, few ports, designing from scratch; performance, transparency and security as reasons to work in the kernel (Introduction, The datapath).
- [Cilium's first commit](https://github.com/cilium/cilium/commit/7fa3c60eb7dbe7a5a4caea3aab0396f75a8b10c7), Thomas Graf, December 16, 2015 (Introduction).
- [Google Cloud: GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2): implemented using Cilium; enabled by default for all new Autopilot clusters (Introduction).
- [Microsoft Learn: Azure CNI Powered by Cilium in AKS](https://learn.microsoft.com/en-us/azure/aks/azure-cni-powered-by-cilium): Azure CNI's control plane with Cilium's data plane; the default network of AKS Automatic (Introduction).
- [EKS Anywhere: overview](https://anywhere.eks.amazonaws.com/docs/overview/): software by AWS to run Kubernetes on premises and at the edge, built on EKS Distro, the distribution Amazon EKS uses (Introduction).
- [EKS Anywhere: specifying the CNI plugin](https://anywhere.eks.amazonaws.com/docs/getting-started/optional/cni/): two CNI plugins supported, Cilium and Kindnet (Introduction).
- [Cilium blog: Cilium 1.0](https://cilium.io/blog/2018/04/24/cilium-10/), April 24, 2018: the first stable release (Introduction).
- [Google Cloud blog: New GKE Dataplane V2 increases security and visibility for containers](https://cloud.google.com/blog/products/containers-kubernetes/bringing-ebpf-and-cilium-to-google-kubernetes-engine): August 19, 2020, a data plane built on eBPF and Cilium (Introduction).
- [CNCF: Cilium](https://www.cncf.io/projects/cilium/): accepted on October 13, 2021, graduated on October 11, 2023 (Introduction).
- [Cisco: intent to acquire Isovalent](https://blogs.cisco.com/news/defining-the-future-of-multicloud-networking-and-security-cisco-announces-intent-to-acquire-isovalent), December 21, 2023, updated April 12, 2024: the company founded by the team behind Cilium, completion of the acquisition, the commitment to open source (Introduction).
- [Cilium blog: Cilium 1.6](https://cilium.io/blog/2019/08/20/cilium-16/), August 20, 2019: state in custom resources without a key-value store; running without kube-proxy; hash tables against rule lists; socket-based load balancing and the two older approaches (Cilium's parts, Services, "Going deeper: who removed kube-proxy").
- [Cilium blog: Cilium 1.9](https://cilium.io/blog/2020/11/10/cilium-19/), November 10, 2020: Maglev added ("Going deeper: who removed kube-proxy").
- [Cilium 1.20: limiting identity-relevant labels](https://docs.cilium.io/en/v1.20/operations/performance/scalability/identity-relevant-labels/): labels that would give each pod its own identity, and those ignored by default (Endpoints and identities).
- Jonathan Corbet, [The BPF-programmable network device](https://lwn.net/Articles/949960/), LWN.net, November 6, 2023: two passes through a network stack, and programs loaded only from the host; netkit's two authors (The datapath, "Going deeper: who wrote netkit").
- [RFC 8926 §1](https://www.rfc-editor.org/rfc/rfc8926.html#section-1), Geneve: Generic Network Virtualization Encapsulation, November 2020: why 24 bits of metadata aren't enough (Getting to another node); its editors ("Going deeper: who wrote Geneve").
- [Cilium blog: Cilium 1.10](https://cilium.io/blog/2021/05/20/cilium-110/), May 20, 2021: BGP through MetalLB, the egress gateway and its contributors, WireGuard beside IPsec and its contributors (Getting to another node and its Geneve and BGP fold; "Going deeper: the people behind the egress gateway").
- Isovalent blog: [Cilium 1.13](https://isovalent.com/blog/post/cilium-release-113/), February 15, 2023, and [Cilium 1.16](https://isovalent.com/blog/post/cilium-1-16/), July 25, 2024: GoBGP as the engine since 1.12, Service addresses announced from 1.13; the drawbacks of the single BGP resource and the resources that replaced it, modeled on what BGP daemons offer ("Going deeper: who wrote Geneve, and how the BGP speaker got into the agent").
- Danielle E. Eisenbud and nine co-authors, [Maglev: A Fast and Reliable Software Network Load Balancer](https://www.usenix.org/conference/nsdi16/technical-sessions/presentation/eisenbud), 13th USENIX Symposium on Networked Systems Design and Implementation (NSDI 16), 2016: in service since 2008, local consistent hashing instead of shared state, the table more than 100 times the number of backends (Services, Going deeper).
- [Cilium blog: Announcing Hubble](https://cilium.io/blog/2019/11/19/announcing-hubble/), November 19, 2019, and [Cilium 1.8](https://cilium.io/blog/2020/06/22/cilium-18/), June 22, 2020: the questions Hubble answers; Relay as a technology preview, its contributors (Hubble and its fold).
