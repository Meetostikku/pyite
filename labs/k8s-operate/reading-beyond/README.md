# Beyond one cluster: ClusterMesh and service meshes

## Introduction

**The problem it solves.** A company that grows out of one office building opens a second. Two questions come up at once. Can a desk in building A call a desk in building B as if it were down the hall, with the same extension numbers and the same rules about who may call whom? And once calls cross buildings, the city's phone lines and the walls in between, who checks that the caller really is who they say, and who records the calls?

Kubernetes teams meet both questions. They run several clusters, one per region, per failure zone or per team, and want a pod in one to reach a Service in another without a gateway in the middle. That is **multi-cluster networking**, and in this area's tools it is **Cilium ClusterMesh**. And they want every request between services to carry a verified identity, be encrypted, be retried or split by rules, and be measured, without changing every application. That is a **service mesh**.

**Where it came from.** Cilium ClusterMesh first appeared as an alpha feature in Cilium 1.2, in answer to what the project called one of its users' top requests ([Cilium 1.2 release post](https://cilium.io/blog/2018/08/21/cilium-12/)).

**From libraries to a mesh.** Large companies met the problem before Kubernetes did, and solved it inside their programs. Netflix had Hystrix, Google had Stubby and Twitter had Finagle: libraries that every service had to use for its calls, and that did the retries, the balancing and the measuring. Buoyant notes that Finagle worked only for languages on the Java virtual machine and had a programming model you had to build your whole application around, and Istio's announcement calls adopting one common library wholesale costly.

The first version of Linkerd, which got going in 2016, was Finagle wrapped up as a proxy ([Buoyant: What is a service mesh?](https://buoyant.io/what-is-a-service-mesh)). Google, International Business Machines (IBM) and Lyft announced Istio in May 2017 with the same reasoning: older applications may be impossible to change, so put the functions between the service and the network, and let operators run them without the developers ([Istio 0.1](https://istio.io/latest/news/releases/0.x/announcing-0.1/)).

**Where this lesson fits.** This lesson explains both as ideas, so you know what they add to the six questions of the triage method and what they ask of the network under them. The next lab in this module builds a ClusterMesh. No lab here runs a service mesh; a later module (planned) takes meshes apart. It is the fifth lesson of the packet walk and troubleshooting module, after `k8sops-dns-debug`. `k8sops-clustermesh` builds what Part 1 and Part 2 describe; `k8sops-reading-openshift` and `k8sops-ovn-kubernetes` then look at another way past upstream Kubernetes.

## Before you start

- `k8sops-reading-method` (required): the triage order for one cluster. This lesson adds the places a request can go once there is more than one cluster, or a proxy in its path.
- The module `k8s-cilium` (recommended): Cilium's agent, its eBPF data path and its identities. ClusterMesh is Cilium joining several clusters.
- The modules `k8s-policy` and `k8s-gateway` (recommended): request-level (L7) policy and Gateway API, both of which a service mesh builds on.
- `k8sops-reading-openshift` (optional): another way past upstream Kubernetes, where one vendor's operators choose the network for you.

## The problem: one building is no longer enough

The Introduction's two questions, on two clusters:

```show
title: Two clusters, two questions
text: Step through the two questions a second cluster raises, each with the idea this lesson uses to answer it.
simplifies: One pod per cluster and one request; how each answer works is left to Parts 1 to 4.
stage:
  nodes:
    web: {at: [40, 140], kind: host, label: "web pod, cluster east"}
    enode: {at: [300, 140], kind: server, label: "east node"}
    wnode: {at: [560, 140], kind: server, label: "west node"}
    api: {at: [820, 140], kind: host, label: "api pod, cluster west"}
  links: [web-enode, enode-wnode, wnode-api]
simulate:
  - caption: "Two clusters, each with its own control plane. web in east wants the Service api, whose pods run in west."
    ports: {enode:wnode: {text: "two clusters", tone: info}}
  - caption: "Question 1: can web reach api directly, with the same names and policy, and no gateway in the middle? Multi-cluster networking, here Cilium ClusterMesh, answers it."
    send: [{from: web, to: enode, label: "to api"}, {from: enode, to: wnode, label: "node to node"}, {from: wnode, to: api, label: "delivered"}]
    ports: {enode:wnode: {text: "one pod network", tone: ok}}
  - caption: "Question 2: who proves that the caller really is web, encrypts the request and measures it, without changing either application? A service mesh answers it."
    send: [{path: [web, enode, wnode, api], label: "mTLS, identity web"}]
    ports: {wnode:api: {text: "identity checked", tone: ok}}
  - caption: "In the end both answers sit on top of the same network: an address for each pod, a path between nodes, and a rule about who may talk."
```

```quiz
question: "A pod in cluster east must call a Service in cluster west directly, with no gateway in the middle. Which idea of this lesson is that?"
choices:
  - text: "Multi-cluster networking, such as Cilium ClusterMesh"
    correct: true
    why: "Joining clusters into one pod network, so pods reach each other's Services directly, is what ClusterMesh does."
  - text: "A service mesh"
    why: "A mesh adds identity, encryption, retries and metrics to requests; reaching another cluster at all is the multi-cluster question."
  - text: "Nothing new: one cluster's Services already reach every other cluster"
    why: "Each cluster has its own control plane and its own Services; without a multi-cluster layer, a pod knows only its own cluster's."
```

```quiz
question: "A team wants every request between its services encrypted and carrying a verified identity, without changing the applications. What do they add?"
choices:
  - text: "A service mesh, whose proxies do it for the applications"
    correct: true
    why: "A mesh's proxies handle mutual TLS (mTLS), identity, retries and metrics on the applications' behalf."
  - text: "A second cluster"
    why: "More clusters raise the multi-cluster question; they don't encrypt or verify requests by themselves."
  - text: "Larger pod address ranges"
    why: "Address planning decides where pods live, not who they are or whether their requests are encrypted."
```

## Concepts for this lesson

- **Multi-cluster**: several Kubernetes clusters, each with its own control plane, whose workloads need to reach each other.
- **ClusterMesh**: Cilium's way of joining clusters into one pod network, with Services and policy that span them.
- **Global Service**: a Service with the same name and namespace in several meshed clusters, whose backends in all of them are shared.
- **Service mesh**: a layer of proxies that handle the connections between services for them: identity, encryption, retries, traffic splitting and metrics, without changes to the applications.
- **Mutual TLS (mTLS)**: Transport Layer Security (TLS) where both ends present a certificate, so each side proves its identity to the other, not only the server to the client.
- **Layer 4 (L4) and Layer 7 (L7)**: L4 is the connection (addresses, ports, TCP); L7 is the request inside it (an HTTP method, a path, a gRPC call). An L7 proxy must parse the request; an L4 proxy only moves bytes.
- **Sidecar**: a proxy container added to every application pod, sharing its network namespace.
- **Sidecarless mesh**: a mesh whose proxies run once per node, or as separate pods, instead of inside every application pod.
- **Envoy**: an open-source L7 proxy used by Istio, by Cilium and by many gateways.

## Part 1 — ClusterMesh: several clusters, one pod network

**The plain idea.** Two buildings agree on one numbering plan, so no two desks share an extension, and each building's switchboard gets a copy of the other's directory. A call then goes straight from desk to desk over the city lines; no operator relays it.

**What ClusterMesh connects.** Cilium's documentation describes ClusterMesh as extending Cilium's networking across clusters: pod-to-pod connectivity in one flat address space, policy that knows which cluster a pod is in, Services and load balancing across clusters, and affinity rules that prefer local or remote backends. Pod traffic goes directly between nodes, across clusters too, with no extra proxy or gateway in the data path.

**Why people want it.** A design article from March 2019 gives the uses its authors had in mind ([Cilium blog, 2019](https://cilium.io/blog/2019/03/12/clustermesh/)). The first is availability, and not mainly against the loss of a whole region: a wrong configuration or a shortage in one cluster is the likelier event. The second is sharing a few services, such as logging or secrets, between clusters that are otherwise kept apart. The third is keeping programs that store data in their own clusters, so that the others stay easy to move and rebuild. All three want clusters that are joined and still fail separately.

**How the clusters learn about each other.** Each cluster runs a `clustermesh-apiserver` with three containers: an etcd key-value store that exposes this cluster's state to the others over mTLS, usually behind a LoadBalancer or NodePort Service; an `apiserver` that copies the local cluster's Cilium and Kubernetes state into that etcd; and `kvstoremesh`, which copies the remote clusters' state in. Each Cilium agent then programs its node from both: local state from its own Kubernetes API, remote state from ClusterMesh.

**Why each cluster keeps its own store.** The 2019 article states the rule that shapes the design: state from different clusters is never mixed in one store, and one cluster's access to another is always read-only, so that a failure doesn't travel. The store beside each cluster can be small for the same reason. Cilium's documentation notes that it is a single instance without a disk, because everything in it can be rebuilt from the cluster's own Kubernetes API when it starts ([Cilium: ClusterMesh introduction](https://docs.cilium.io/en/v1.20/network/clustermesh/intro/)). The local copy of the remote state came later, as a cache between the agents and the remote clusters (see the fold below).

<details class="deeper"><summary>Going deeper: where the local copy came from</summary>

The local copy of the remote state came later, in Cilium 1.14, from a large user: Trip.com had found that every agent reading from every remote cluster was a risk to reliability at its size, and built a cache in between ([Isovalent, 2023](https://isovalent.com/blog/post/cilium-release-114/)).

</details>

**What it requires.** These are the rules from Cilium's setup guide, and each is a network design rule as much as a Cilium one:

| Requirement | Why it matters to the network |
|---|---|
| each cluster has a unique name (up to 32 characters) and a numeric cluster ID, 1 to 255 by default | identities carry the cluster, so policy can say "pods labeled app: web in cluster east" |
| pod ranges (PodCIDRs) in all clusters and nodes are unique and don't overlap | the address space is flat: one pod address must mean one pod everywhere |
| nodes in all clusters reach each other on their InternalIP addresses | pod traffic goes node to node across clusters, tunneled or routed |
| all clusters use the same datapath mode, encapsulation or native routing | a tunnel from one cluster must be one the other can open; with native routing, the routing CIDR covers every cluster's pods and firewalls allow them |
| Cilium versions differ by at most one minor release | the clusters exchange state in each other's format |

Raising the limit to 511 clusters with `maxConnectedClusters` is possible only at install time, the same value in every cluster, and halves the identities each cluster can use for itself (from 65535 to 32767). The guide also warns that all meshed clusters form one trust domain: a compromised cluster's control plane can push bad state to the others, so connect only clusters that trust each other.

**Joining them.** With the Cilium command-line tool, `cilium clustermesh enable` runs in each cluster (it deploys the `clustermesh-apiserver` and its certificates), `cilium clustermesh connect` runs once, from one cluster to the other, and `cilium clustermesh status --wait` waits until the components are up.

```mermaid
flowchart LR
  subgraph E["cluster east, ID 1"]
    EA["Cilium agents"] --- ECM["clustermesh-apiserver<br/>(etcd, apiserver, kvstoremesh)"]
  end
  subgraph W["cluster west, ID 2"]
    WA["Cilium agents"] --- WCM["clustermesh-apiserver<br/>(etcd, apiserver, kvstoremesh)"]
  end
  ECM <-->|"state over mTLS"| WCM
  EA <-->|"pod traffic, node to node<br/>(tunnel or routed)"| WA
```

```show
title: Two clusters learn each other's pods
text: Step through two clusters being meshed, and the first packet from a pod in east to a pod in west.
simplifies: One node per cluster and one pod each; certificates, the LoadBalancer in front of each clustermesh-apiserver, and the reply are left out. The pod ranges are examples of two ranges that don't overlap.
stage:
  nodes:
    eapi: {at: [40, 40], kind: server, label: "east: clustermesh API"}
    wapi: {at: [600, 40], kind: server, label: "west: clustermesh API"}
    enode: {at: [40, 240], kind: server, label: "east node, 10.1.0.0/16"}
    wnode: {at: [600, 240], kind: server, label: "west node, 10.2.0.0/16"}
  links: [eapi-wapi, eapi-enode, wapi-wnode, enode-wnode]
simulate:
  - caption: "Each cluster has a unique name and ID, and pod ranges that don't overlap. cilium clustermesh connect makes the two clustermesh-apiservers trust each other."
    ports: {eapi:wapi: {text: "mTLS", tone: info}}
  - caption: "Each side's kvstoremesh copies the other's state: its pods' addresses, identities, nodes and shared Services."
    send: [{from: wapi, to: eapi, label: "west's pods, identities"}, {from: eapi, to: wapi, label: "east's pods, identities"}]
  - caption: "Each cluster's agents read the remote state and program their nodes: east's node now knows that 10.2.0.0/16 addresses live on west's nodes, and with which identity."
    send: [{from: eapi, to: enode, label: "remote state"}, {from: wapi, to: wnode, label: "remote state"}]
    ports: {enode:wnode: {text: "knows west pods", tone: ok}}
  - caption: "A pod in east sends to a pod in west. The packet goes straight from east's node to west's node, tunneled or routed as both clusters are set up; no gateway relays it, and west's policy sees east's identity."
    send: [{from: enode, to: wnode, label: "pod to pod, cluster 1 id"}]
```

```quiz
question: "Two teams want to mesh their clusters, but both use 10.42.0.0/16 for pods. What has to change first?"
choices:
  - text: "One cluster's pod range, so no address means two pods"
    correct: true
    why: "ClusterMesh makes one flat pod network, which requires unique, non-overlapping PodCIDRs in all clusters."
  - text: "Nothing, because ClusterMesh translates the addresses at a gateway"
    why: "There is no gateway in the data path: pod traffic goes node to node with the pods' own addresses."
  - text: "Both clusters must switch to the same cluster ID"
    why: "Cluster IDs must be unique, not the same; they are how identities tell the clusters apart."
```

## Part 2 — A Service in several clusters

**The plain idea.** Both buildings have a help desk on extension 100. A global Service is a directory that says: a call to 100, from either building, may be answered by either building's help desk. And a building can choose to stop lending its own desk to the other while still calling the other's.

**Global Services.** To make a Service global, define it with the same name and namespace in each cluster and annotate it `service.cilium.io/global: "true"`. Cilium then balances traffic across the Service's pods in all clusters that have it. Sharing is on by default; setting `service.cilium.io/shared: "false"` in one cluster keeps that cluster's backends from being offered to the others, while it can still use theirs. Cilium also supports the Kubernetes Multi-Cluster Services (MCS) API, the upstream way of exporting a Service from one cluster and importing it in others.

**What a lost cluster looks like.** Separate failure has a side you must plan for. If a remote cluster can't be reached any more, Cilium by default keeps the last list of backends it had, and goes on sending them a share of the traffic ([Cilium: Global Services](https://docs.cilium.io/en/v1.20/network/clustermesh/global-services/)). The documentation doesn't give the reason for this default; its effect is that a lost connection to a cluster's control plane doesn't by itself remove that cluster's backends.

A setting for the age of that cache makes Cilium drop the backends after a time you choose. Choose it on purpose: too short, and a brief loss of contact removes healthy backends; never, and some requests to a dead rack hang until someone acts.

**The upstream answer.** Kubernetes has no idea of its own of anything beyond one cluster; the Kubernetes Enhancement Proposal (KEP) for the Multi-Cluster Services API says that the cluster is a hard boundary today and that crossing it takes a custom solution ([KEP-1645](https://github.com/kubernetes/enhancements/tree/master/keps/sig-multicluster/1645-multi-cluster-services-api)). It describes only the objects, exporting a Service and importing it, and leaves the packets to each implementation. That is the same split as with network policy and Gateway API: a common language on top, and different machinery below.

**What it adds to the triage method.** Question 3 grows a dimension: a Service's backends may now be in another cluster, so "which backend did I get?" includes "in which cluster?". Question 4 grows too: the route, or the tunnel, to a remote cluster's node must exist, and its firewalls must pass the tunnel's port. And policy, question 2, may name a cluster.

```show
title: One Service name, backends in two clusters
text: Step through a client in east calling the global Service shop, which has pods in both clusters, and then west keeping its pods to itself.
simplifies: One client and one pod per cluster; the choice between backends is shown, not its algorithm.
stage:
  nodes:
    cli: {at: [40, 140], kind: host, label: "client pod, east"}
    enode: {at: [300, 140], kind: server, label: "east node"}
    eshop: {at: [300, 300], kind: host, label: "shop pod, east"}
    wnode: {at: [600, 140], kind: server, label: "west node"}
    wshop: {at: [600, 300], kind: host, label: "shop pod, west"}
  links: [cli-enode, enode-eshop, enode-wnode, wnode-wshop]
tables:
  "backends of shop on east's node":
    columns: [backend, cluster]
    rows:
      - [shop pod, east]
      - [shop pod (west), west]
simulate:
  - caption: "Both clusters define Service shop in namespace store, annotated service.cilium.io/global: \"true\". east's node lists the backends of both clusters."
    ports: {enode:cli: {text: "2 backends", tone: info}}
  - caption: "A request from the client may go to the local pod..."
    send: [{from: cli, to: enode, label: "to shop"}, {from: enode, to: eshop, label: "local backend"}]
  - caption: "...or across to west's pod, node to node, with no gateway."
    send: [{from: cli, to: enode, label: "to shop"}, {from: enode, to: wnode, label: "remote backend"}, {from: wnode, to: wshop, label: "remote backend"}]
  - caption: "west sets service.cilium.io/shared: \"false\" on its shop. east's node drops west's pod from its list, so east's clients use east's pod only; west's clients can still use east's."
    tables: {"backends of shop on east's node": {del: ["shop pod (west)"]}}
    ports: {enode:wnode: {text: "not shared", tone: muted}}
```

```quiz
question: "A client in cluster east sometimes gets answers from cluster west's shop pods, which are slower to reach. What could the west team set to stop that, without losing access to east's pods?"
choices:
  - text: "`service.cilium.io/shared: \"false\"` on west's shop Service"
    correct: true
    why: "It stops west's backends being offered to other clusters, while west can still use the shared backends of others."
  - text: "Remove `service.cilium.io/global` from east's Service only"
    why: "Then east would stop using remote backends, but the change is on the wrong side and stops east's access, not west's sharing."
  - text: "Give both clusters the same cluster ID"
    why: "Cluster IDs must be unique; the same ID would break the mesh, not tune it."
```

## Part 3 — What a service mesh adds

**The plain idea.** In a big company, every call between departments goes through a trained assistant on each side. The assistant checks the caller's badge, speaks over a scrambled line, retries if the line drops, follows rules such as "send one call in ten to the new team", and writes down how long each call took. The departments themselves never change how they talk.

**The capabilities.** Cilium's service mesh page lists what such a layer gives: resilient connectivity, L7 traffic management, identity-based security, observability and tracing, and transparency, meaning applications need no changes. Concretely: mTLS between workloads with an identity in each certificate, retries and timeouts, splitting traffic between versions by weight, and request-level metrics.

**Where the idea came from.** These functions first lived in libraries that every service had to use for its calls. A proxy moves them out of the program, between the service and the network, so that applications need no change. The Introduction tells how that happened.

**Why a proxy, and where it sits.** The network you have taken apart in this area works on packets and connections (L3 and L4). A request inside a connection, an HTTP path or a gRPC method, can only be read by something that terminates the connection: a proxy.

Cilium's documentation puts the split plainly: eBPF handles IP, TCP and UDP in the kernel, and protocols at the application layer, such as HTTP, gRPC and DNS, are parsed by a proxy such as Envoy. Every mesh design is an answer to one question: where does that proxy run, and how does traffic get to it?

**What it adds to the triage method.** A new place where a request can stop: the proxy itself. A request that a mesh refuses (an identity not allowed, a client without a certificate when mTLS is strict) is answered by a proxy, often with an HTTP error, not dropped by the kernel. So an error at once may now come from a proxy, and you read the proxy's logs and metrics next to the six questions.

```show
title: One request through a mesh's two checkpoints
text: Step through a request from web to api when the mesh enforces mTLS and an L7 rule.
simplifies: One request; certificates are shown as issued, not how; where the proxies run is the next Part's question.
stage:
  nodes:
    web: {at: [40, 140], kind: host, label: "web"}
    pw: {at: [280, 140], icon: "⚙", label: "proxy for web"}
    pa: {at: [520, 140], icon: "⚙", label: "proxy for api"}
    api: {at: [760, 140], kind: host, label: "api"}
  links: [web-pw, pw-pa, pa-api]
simulate:
  - caption: "web sends a plain HTTP request, GET /orders, as if there were no mesh. Its traffic is redirected to its proxy."
    send: [{from: web, to: pw, label: "GET /orders (plain)"}]
  - caption: "The proxy opens mTLS to api's proxy: each shows a certificate naming its workload's identity, so each side knows who the other is."
    send: [{from: pw, to: pa, label: "mTLS: identity web"}]
    ports: {pw:pa: {text: "encrypted", tone: ok}}
  - caption: "api's proxy checks the rule: identity web may GET /orders. It passes the request to api, which also sees plain HTTP."
    send: [{from: pa, to: api, label: "GET /orders"}]
    ports: {pa:api: {text: "allowed", tone: ok}}
  - caption: "If the rule allowed only GET and web sent DELETE, api's proxy would answer with an HTTP error itself: a refusal from a proxy, not a silent drop in the kernel."
    send: [{from: pa, to: pw, label: "HTTP 403", color: "#c92a2a"}]
    ports: {pa:api: {text: "refused at L7", tone: bad}}
```

```quiz
question: "In a cluster with a strict-mTLS mesh, a client pod that is not part of the mesh gets an error at once from a Service that every meshed pod reaches. Which part of the triage method does this add to?"
choices:
  - text: "A new checkpoint: the destination's proxy refused a client with no mesh identity"
    correct: true
    why: "Strict mTLS needs a certificate from the client side; a pod without a proxy has none, and the server's proxy refuses it."
  - text: "Question 4: the client's node has no route to the Service"
    why: "Meshed pods on the same nodes reach it, and a missing route would hang, not fail at once."
  - text: "Question 1: the name doesn't resolve"
    why: "The client got an answer from the Service's side, so the name resolved and a connection was made."
```

## Part 4 — Sidecar or sidecarless: where the proxy runs

**The plain idea.** Either every employee gets a personal assistant who sits at their desk, or each floor gets one front desk that handles everyone's calls, plus a specialist called in only for the departments with complicated rules. The first is simple to reason about and costs one assistant per person; the second shares the work.

**Sidecar.** In Istio's sidecar mode, an Envoy proxy is injected into each pod as a sidecar container; to add workloads you label a namespace and restart its pods so they get sidecars. The sidecar shares the pod's network namespace, so rules inside that namespace send the pod's traffic through it.

Each proxy handles both L4 and L7, and a request between two meshed pods crosses two L7 proxies, the client's and the server's. Istio's own comparison notes that resources must be provisioned for the worst case of each pod, and that the application's owners manage the proxies' lifecycle with their pods.

**Sidecarless, per node: Istio ambient.** Istio's ambient mode splits the proxy in two. **ztunnel** is a per-node L4 proxy: it handles mTLS, authentication, L4 authorization and telemetry, and carries traffic between nodes in HBONE (HTTP-Based Overlay Network Environment), a tunnel built on HTTP's `CONNECT` method.

**Waypoint proxies** are optional Envoy proxies that run outside the application pods, per namespace, only where L7 features are wanted. The istio-cni node agent enters each pod's network namespace and sets redirection rules there: outbound TCP to ztunnel's port 15001, inbound plain TCP to 15006 and inbound HBONE to 15008.

Labeling a namespace adds it without restarting pods, and a request gets L7 processing once, at the destination's waypoint.

**Why Istio took its own proxy apart.** The authors of the ambient design began with a list of what sidecars had cost their users ([Istio, 2022](https://istio.io/latest/blog/2022/introducing-ambient-mesh/)). Installing or upgrading a sidecar restarts the application. Each one reserves resources for its pod's worst hour. And because the proxy parses HTTP, an application whose HTTP is slightly wrong can break. Worst, it was all or nothing: a team that only wanted encryption still paid for the full proxy. Splitting the work into a cheap layer for everyone and a heavy layer on request removes that choice.

<details class="deeper"><summary>Going deeper: when ambient mode came</summary>

The ambient design was announced in September 2022 by engineers from Google and Solo.io ([Istio, 2022](https://istio.io/latest/blog/2022/introducing-ambient-mesh/)). The mode was declared stable in November 2024 ([Istio, 2024](https://istio.io/latest/blog/2024/ambient-reaches-ga/)).

</details>

**Sidecarless, eBPF and Envoy per node: Cilium.** Cilium does the L4 work in its eBPF data path and runs one Envoy per node for L7. On a new install that Envoy is, by default, its own DaemonSet, `cilium-envoy`: one Envoy pod per node, with a life cycle separate from the agent's, handling the node's matching L7 requests.

The older, optional mode runs Envoy embedded instead, as a separate process inside the Cilium agent's pod. The L7 policy you write in `k8s-policy` already uses it. Cilium also implements Gateway API, and its GAMMA (Gateway API for Mesh Management and Administration) support uses Gateway API routes for traffic between services inside the cluster.

**Where the two camps disagree.** Both moved the proxy out of the pod, but they don't agree on where request parsing belongs. The Istio authors kept it off the shared node: Envoy wasn't built to serve several tenants at once, they argue, and complex rules from many teams in one instance are a security concern, so each namespace gets its own waypoint.

Thomas Graf, a creator of Cilium and co-founder of the company Isovalent, had argued the opposite in December 2021: one proxy per node is far fewer proxies, and Envoy's configuration can be divided the way the kernel divides namespaces, so that it serves many tenants ([Isovalent, 2021](https://isovalent.com/blog/post/2021-12-08-ebpf-servicemesh/)). Neither claim is a measurement of your cluster. Read them as the question to ask: if this shared proxy fails or is taken over, whose traffic is in it?

| | Sidecar (Istio sidecar mode) | Per-node L4 + optional L7 (Istio ambient) | eBPF + per-node Envoy (Cilium) |
|---|---|---|---|
| Where the proxy runs | in every pod | ztunnel on every node; waypoints as their own pods | eBPF in the kernel; Envoy per node, by default a `cilium-envoy` DaemonSet pod |
| How traffic reaches it | rules in the pod's own namespace | istio-cni's rules in the pod's namespace, to ztunnel | eBPF programs on the pod's path |
| L7 proxies per request | two, client's and server's | one, the destination's waypoint, if configured | the node's Envoy, where an L7 rule applies |
| Adding a workload | label the namespace, restart its pods | label the namespace, no restart | policy or route selects it |

Istio's comparison also lists ambient as stable for single clusters only, and sidecar mode as stable including multi-cluster, a reminder that the two ideas of this lesson meet.

**What each choice does to trust.** Istio's comparison is frank about keys. With sidecars, each workload has its own keys, which is the strongest separation, but they sit inside the pod, so an attacker who takes over the application also reaches them.

With ambient, the keys are outside the pod, and the node's agent holds those of the workloads on that node and no others ([Istio: Sidecar or ambient?](https://istio.io/latest/docs/overview/dataplane-modes/)). One design loses more when an application is broken into, the other when a node is. It is the same pattern as with the tunnel and the routed fabric: moving a function doesn't remove the risk, it changes who has to guard it.

```show
title: Two proxies per request, or one per node
text: Step through the same request from web on node A to api on node B, first with sidecars, then with Istio's ambient mode.
simplifies: No waypoint in the ambient half, so L4 only; certificates and the reply are left out.
stage:
  nodes:
    web: {at: [40, 60], kind: host, label: "web pod, node A"}
    sa: {at: [40, 240], icon: "⚙", label: "A: sidecar or ztunnel"}
    sb: {at: [600, 240], icon: "⚙", label: "B: sidecar or ztunnel"}
    api: {at: [600, 60], kind: host, label: "api pod, node B"}
  links: [web-sa, sa-sb, sb-api]
simulate:
  - caption: "Sidecar mode: rules inside web's own namespace redirect its request to the Envoy sidecar in the same pod. Every pod carries its own proxy."
    send: [{from: web, to: sa, label: "to web's sidecar"}]
    ports: {sa:web: {text: "in the pod", tone: info}}
  - caption: "web's sidecar opens mTLS to api's sidecar, which parses the request again before handing it to api: two L7 proxies on one request."
    send: [{from: sa, to: sb, label: "mTLS, L7 in both"}, {from: sb, to: api, label: "GET /orders"}]
  - caption: "Ambient mode: no proxy in the pods. istio-cni has put rules in web's namespace that send its outbound TCP to node A's ztunnel, port 15001."
    send: [{from: web, to: sa, label: "to ztunnel :15001"}]
    ports: {sa:web: {text: "per node", tone: ok}}
  - caption: "ztunnel A carries it to ztunnel B in HBONE, port 15008, with mTLS. ztunnel B delivers it to api. Only L4 work was done; a waypoint would add L7 for api if one were configured."
    send: [{from: sa, to: sb, label: "HBONE :15008, mTLS"}, {from: sb, to: api, label: "delivered"}]
```

```quiz
question: "A team needs mTLS between all services but L7 rules for only one Service. Which design avoids running an L7 proxy for every pod?"
choices:
  - text: "Istio ambient: ztunnel per node for mTLS everywhere, and one waypoint for that Service"
    correct: true
    why: "ztunnel gives every workload L4 mTLS; waypoints, which run outside the pods, add L7 only where configured."
  - text: "Istio sidecar mode with sidecars only in that Service's pods"
    why: "Then the other services would have no proxy and so no mTLS, which the team needs everywhere."
  - text: "No mesh: NetworkPolicy alone"
    why: "NetworkPolicy works on addresses and ports; it neither encrypts nor proves identity with certificates."
```

## Part 5 — Other ways beyond upstream

**The plain idea.** Some companies buy a building with the wiring, the reception desk and the security rules already in place, and a contract that the landlord keeps them that way. OpenShift is that building for Kubernetes.

OpenShift replaces the choices this area teaches you to make one by one with its own: OVN-Kubernetes (built on Open Virtual Network over Open vSwitch) as the network, Geneve as its overlay, Routes served by HAProxy as its ingress, and operators that keep it all as Red Hat designed it. `k8sops-reading-openshift` takes it apart. Two links to this lesson: OVN-Kubernetes is one more answer to questions 4 and 5 of the method, with its own tools (`ovs-vsctl`, OVN's logical topology); and meshes and multi-cluster setups exist there too, built from the same ideas.

**How this fits the area.** The module order goes from one node's container network to one cluster's, and stops at the edge of one cluster. Multi-cluster networks, meshes and vendor platforms all keep the same underlying questions: an address for every workload, a path between them, a name in front of a changing set, and a rule about who may talk. What changes is where the answers are kept.

```show
title: The same four jobs, past one cluster
text: Step through the four jobs of a cluster network and what each idea of this lesson adds to it.
simplifies: One line per job; vendor details are in the readings and modules named.
stage:
  nodes:
    addr: {at: [40, 60], kind: host, label: "1 an address per pod"}
    path: {at: [560, 60], kind: host, label: "2 pod to pod"}
    svc: {at: [40, 240], kind: host, label: "3 Services"}
    pol: {at: [560, 240], kind: host, label: "4 policy"}
  links: [addr-path, path-pol, pol-svc, svc-addr]
simulate:
  - caption: "Job 1: ClusterMesh needs every pod address unique across all clusters, so address planning becomes a multi-cluster task."
    ports: {addr:path: {text: "unique everywhere", tone: info}}
  - caption: "Job 2: node to node across clusters, tunneled or routed, in one datapath mode for all; in OpenShift, OVN-Kubernetes' Geneve overlay."
    ports: {path:addr: {text: "across clusters", tone: info}}
  - caption: "Job 3: a global Service shares its backends between clusters; a mesh's proxies add retries and traffic splits on top."
    ports: {svc:addr: {text: "global, split", tone: info}}
  - caption: "Job 4: policy that names a cluster, and a mesh's identity in every certificate, checked by a proxy. The six questions still apply, plus one: what did the proxy decide?"
    ports: {pol:path: {text: "identity", tone: ok}}
```

```quiz
question: "Which of the six questions of the triage method gains a new place to look once a service mesh is in the path?"
choices:
  - text: "Policy, because a proxy can now refuse a request by identity or by its L7 content"
    correct: true
    why: "A mesh adds its own authorization at the proxies, alongside the kernel's NetworkPolicy, and it answers with an error rather than dropping silently."
  - text: "Encapsulation and MTU only"
    why: "Ambient's HBONE is one more tunnel, but the larger change is a new decision point that can refuse requests."
  - text: "None: a mesh changes nothing a network engineer sees"
    why: "It changes where requests are decided and encrypted, which is exactly what triage needs to know."
```

## Summary

- A second cluster raises two separate questions: whether pods can reach each other directly, and who proves, encrypts and measures each request. ClusterMesh answers the first, a service mesh the second.
- ClusterMesh joins clusters into one flat pod network, with pod traffic straight from node to node and no gateway in between.
- It needs a unique name and ID for each cluster, pod ranges that don't overlap, nodes that reach each other, and one datapath mode everywhere.
- Each cluster publishes its own state and reads the others' without being able to change it. All meshed clusters still form one trust domain.
- A global Service shares its backends between clusters, and one cluster can keep its own backends to itself while it uses the others'.
- A service mesh puts proxies on the path, so a request can now be refused by a proxy, at once and often with an HTTP error, not only dropped by the kernel.
- Sidecars put a full proxy in every pod. Sidecarless designs do the L4 work once per node and add an L7 proxy only where it is wanted.
- Moving the proxy also moves the risk: keys inside the pod are exposed when the application is broken into, keys on the node when the node is.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ClusterMesh | Cilium's way of joining clusters into one pod network | Part 1 — ClusterMesh: several clusters, one pod network |
| Cluster ID | The unique number of a cluster, part of every identity it hands out | Part 1 — ClusterMesh: several clusters, one pod network |
| Trust domain | Clusters that accept each other's state, so one compromised control plane can harm them all | Part 1 — ClusterMesh: several clusters, one pod network |
| Global Service | A Service with one name in several clusters, whose backends are shared | Part 2 — A Service in several clusters |
| Service mesh | A layer of proxies that handle the connections between services for them | Part 3 — What a service mesh adds |
| Mutual TLS | TLS in which both ends prove their identity with a certificate | Concepts for this lesson |
| Sidecar | A proxy container added to every application pod | Part 4 — Sidecar or sidecarless: where the proxy runs |
| Sidecarless mesh | A mesh whose proxies run once per node, or as pods of their own | Part 4 — Sidecar or sidecarless: where the proxy runs |
| ztunnel | Istio ambient's L4 proxy, one on each node | Part 4 — Sidecar or sidecarless: where the proxy runs |
| Waypoint proxy | Istio ambient's optional L7 proxy, outside the application pods | Part 4 — Sidecar or sidecarless: where the proxy runs |

## Check your understanding

1. Two clusters are meshed with ClusterMesh in encapsulation mode. Pods in east can't reach pods in west, while each cluster works on its own. Which requirement do you check first, and how?

   <details class="deeper"><summary>Answer</summary>

   That the nodes of both clusters reach each other on their InternalIP addresses and that the tunnel's port passes between them. Pod traffic goes node to node across clusters, so it is question 4 and 5 of the method, across the clusters: capture the tunnel port on a link between them. `cilium clustermesh status` tells you whether the control plane side is connected.

   </details>

2. Why does ClusterMesh need unique cluster IDs as well as unique names?

   <details class="deeper"><summary>Answer</summary>

   The numeric ID is part of the identities Cilium gives workloads, so policy and the data path can tell pods of different clusters apart. Names are for people; the data path uses the ID.

   </details>

3. A request crosses two Envoy proxies in one mesh design and none or one in another. Name the designs and say why.

   <details class="deeper"><summary>Answer</summary>

   Sidecar mode: each pod has its own proxy, so client and server sidecars both process the request. Istio ambient: ztunnel does only L4, and L7 happens once, at the destination's waypoint, if there is one. Cilium does L4 in eBPF and sends a request to the node's Envoy only where an L7 rule applies; on a new install that Envoy is the node's `cilium-envoy` DaemonSet pod, not a proxy in each application pod.

   </details>

4. A meshed request fails at once with an HTTP 403. Which of the six questions can you skip, and where do you look instead?

   <details class="deeper"><summary>Answer</summary>

   The name resolved and a connection reached a proxy, so DNS, routing and the tunnel worked well enough. Look at the mesh's authorization: the destination proxy's policy and logs, and the identity the client presented.

   </details>

## Where you'll see this

- `k8sops-reading-method`: the six questions this lesson extends.
- `k8sops-reading-openshift`: OVN-Kubernetes, Routes and egress IPs, another way past upstream Kubernetes.
- The module `k8s-cilium`: Cilium's identities and data path, which ClusterMesh spans.
- The module `k8s-policy`: L7 policy with Cilium's per-node Envoy.
- The module `k8s-gateway`: Gateway API, which meshes also use for routes inside the cluster.
- A later module (planned): sidecar, ambient and Cilium meshes in labs, with mTLS captured on the fabric.

## Reference

- [Cilium 1.20: Multi-cluster networking, introduction](https://docs.cilium.io/en/v1.20/network/clustermesh/intro/): what ClusterMesh provides (a flat pod network, cluster-aware policy, cross-cluster Services, affinity), the `clustermesh-apiserver` with etcd, apiserver and kvstoremesh, pod traffic directly between nodes with no gateway, one trust domain.
- [Cilium 1.20: Setting up Cluster Mesh](https://docs.cilium.io/en/v1.20/network/clustermesh/setup/index.html): unique names (32 characters) and IDs (1–255), unique non-overlapping PodCIDRs, node-to-node reachability on InternalIP, the same datapath mode, at most one minor version apart, `maxConnectedClusters` 511 and the identity range it halves, `cilium clustermesh enable`, `connect` in one direction and `status --wait`.
- [Cilium 1.20: Global Services](https://docs.cilium.io/en/v1.20/network/clustermesh/global-services/): identical name and namespace in each cluster, `service.cilium.io/global: "true"`, `service.cilium.io/shared: "false"`.
- [Cilium 1.20: Multi-cluster load balancing](https://docs.cilium.io/en/v1.20/network/clustermesh/load-balancing/index.html) and [MCS-API](https://docs.cilium.io/en/v1.20/network/clustermesh/mcsapi/): Global Services and the Kubernetes Multi-Cluster Services API.
- [Cilium 1.20: Service mesh](https://docs.cilium.io/en/v1.20/network/servicemesh/): the capabilities of a mesh, eBPF for L3/L4 and a proxy such as Envoy for HTTP, gRPC and DNS; [GAMMA](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gamma/).
- [Cilium 1.20: Envoy](https://docs.cilium.io/en/v1.20/security/network/proxy/envoy/): the two deployment modes, Envoy as a separate process inside the agent's pod or the independently life-cycled `cilium-envoy` DaemonSet, handling the node's L7 requests.
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): `envoy.enabled`, the standalone `cilium-envoy` DaemonSet, enabled by default for new installations (Part 4).
- [Istio: Sidecar or ambient?](https://istio.io/latest/docs/overview/dataplane-modes/): an Envoy injected into each pod, labeling and restarting; a per-node L4 proxy and optional per-namespace Envoy; L7 processing steps, resource provisioning, lifecycle and the stability of each mode.
- [Istio: Ambient mode overview](https://istio.io/latest/docs/ambient/overview/): ztunnel as a per-node L4 proxy (mTLS, authentication, L4 authorization, telemetry), HBONE on HTTP `CONNECT`, waypoint proxies outside the application pods.
- [Istio: HBONE](https://istio.io/latest/docs/ambient/architecture/hbone/): HTTP-Based Overlay Network Environment, listeners on TCP port 15008.
- [Istio: Ztunnel traffic redirection](https://istio.io/latest/docs/ambient/architecture/traffic-redirection/): the istio-cni node agent, rules in the pod's network namespace, ports 15001, 15006 and 15008.
- [Gateway API: the GAMMA initiative](https://gateway-api.sigs.k8s.io/docs/mesh/gamma/): Gateway API for Mesh Management and Administration, Gateway API used to configure a service mesh.
- [RFC 8446, TLS 1.3](https://www.rfc-editor.org/rfc/rfc8446.html): client authentication with certificates, the basis of mutual TLS.
- [Cilium 1.2 release post](https://cilium.io/blog/2018/08/21/cilium-12/) (21 August 2018): ClusterMesh as an alpha feature (Introduction).
- [Cilium blog: Deep Dive into Cilium Multi-cluster](https://cilium.io/blog/2019/03/12/clustermesh/) (18 March 2019): the use cases, one store per cluster and read-only access (Part 1).
- [Isovalent: Cilium 1.14](https://isovalent.com/blog/post/cilium-release-114/) (25 July 2023): KVStoreMesh and its origin at Trip.com (Part 1).
- [KEP-1645, Multi-Cluster Services API](https://github.com/kubernetes/enhancements/tree/master/keps/sig-multicluster/1645-multi-cluster-services-api): the cluster as a hard boundary, an API with several implementations (Part 2).
- [Buoyant: What is a service mesh?](https://buoyant.io/what-is-a-service-mesh): the libraries at Netflix, Google and Twitter, and Linkerd's start from Finagle (Introduction).
- [Istio: Introducing Istio](https://istio.io/latest/news/releases/0.x/announcing-0.1/) (24 May 2017): Google, IBM and Lyft, and why a proxy rather than a library (Introduction).
- [Istio: Introducing Ambient Mesh](https://istio.io/latest/blog/2022/introducing-ambient-mesh/), by John Howard, Ethan J. Jackson, Yuval Kohavi, Idit Levine, Justin Pettit and Lin Sun (7 September 2022): the limits of sidecars, the two layers, why no request parsing on the shared node (Part 4).
- [Istio: Ambient mode reaches General Availability](https://istio.io/latest/blog/2024/ambient-reaches-ga/) (7 November 2024): the stable release (Part 4).
- [Isovalent: How eBPF will solve Service Mesh](https://isovalent.com/blog/post/2021-12-08-ebpf-servicemesh/), by Thomas Graf (8 December 2021): the case for one proxy per node (Part 4).
