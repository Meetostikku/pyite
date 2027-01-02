# Two clusters, one pod network: Cilium ClusterMesh

## Introduction

**Where this lab starts.** `k8sops-reading-beyond` told the story of Cilium ClusterMesh and described its parts: each cluster publishes its own Cilium state and reads the others', so the pods of several clusters form one pod network. This lab builds it, on two single-node clusters in two racks.

**The problem it solves.** Two clusters, one per rack, keep a failure in one of them away from the other. But on their own, a pod in one cluster can't reach the other cluster's pods, and a Service has backends only in its own cluster. The alternative to joining clusters is to make one big one, and the reasons not to are the reasons for this design. Cilium's documentation names fault isolation, scale and geography; its 2019 design article adds that the failure to expect is rarely a lost region and more often a bad configuration or a shortage in one cluster ([Cilium blog, 2019](https://cilium.io/blog/2019/03/12/clustermesh/)). A single control plane stretched over two racks would share that bad configuration with both.

**Where this lab fits.** This is the sixth lesson of the packet walk and troubleshooting module. You join the clusters `east` and `west`, make one Service answer from both, write a policy that knows which cluster a caller is in, and capture what crosses the fabric. `k8sops-reading-openshift` comes next.

## Before you start

- `k8sops-reading-beyond`: what ClusterMesh is for, its parts (`clustermesh-apiserver`, its etcd, KVStoreMesh) and its requirements. This lab builds what that reading describes.
- `k8sops-packet-walk`: two clusters on one fabric, each on its own. Here two clusters become one pod network.
- The module `k8s-cilium` (recommended): Cilium's agent, its identities and its policies.

## Scenario

The shop runs in two clusters, one per rack: `east` in rack 1 and `west` in rack 2, each a single k3s node with Cilium 1.20.6 (kube-proxy replacement, Virtual Extensible LAN (VXLAN) tunnels). The router `fabric` joins the two racks. Today the clusters know nothing of each other: a pod in east can't reach a pod in west, and each cluster's `echo` Service has only its own pod behind it.

> **From the shop team:** "We want one `echo` Service that answers from both racks, so a rack can fail without the shop going down. And only our own client may call west's echo pod, from either cluster: the other team that shares our namespace may not."

You'll join the two clusters with **Cilium ClusterMesh**, make `echo` a global Service, write the policy across clusters, and capture what crosses the fabric.

Every Internet Protocol (IP) address below is fixed by the lab; pod addresses come from each cluster's range.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `fabric` | FRR router between the racks | `br0` `192.168.1.1/24` over `eth1` east and `eth3` reg; `eth2` `192.168.2.1/24` west | connected routes only, no routing protocol |
| `east` | k3s server, cluster `east`, cluster ID 1 | `eth1` `192.168.1.10/24` | pods `10.42.0.0/16`, Services `10.43.0.0/16`; `kubectl`, `helm`, `cilium` |
| `west` | k3s server, cluster `west`, cluster ID 2 | `eth1` `192.168.2.20/24` | pods `10.44.0.0/16`, Services `10.45.0.0/16`; `kubectl`, `helm`, `cilium` |
| `reg` | lab registry | `eth1` `192.168.1.5/24` | Cilium's images, `clustermesh-apiserver` among them, and the echo server |

In each cluster the namespace `shop` holds the `echo` Service (port 80 to the echo server's port 3000), one echo pod (`echo-east-…` or `echo-west-…`), the shop's `client` pod and the other team's `other` pod. Your answer for Part 5 goes to `/root/answers/mesh` on east, one `key=value` line.

## Concepts for this lab

### What ClusterMesh joins, and what it doesn't

ClusterMesh makes the pods of several Cilium clusters one flat pod network: a pod's address in one cluster is reachable from any pod in another, straight from node to node, with no gateway in the middle. Each cluster keeps its own Kubernetes control plane. What ClusterMesh shares is Cilium's state: which pod has which address and identity, which nodes exist, and which Services are shared. Cilium's agents use that state to program their data paths as if the remote pods were local ones (Cilium's ClusterMesh introduction).

For the reasons in the Introduction, the mesh joins as little as it can. Each cluster decides for itself, publishes what the others need to know, and reads theirs without being able to change it. The cost is that everything meant for both clusters has to be said twice, as you'll do with the annotation in Part 3 and could do with the policy in Part 4.

```mermaid
flowchart LR
  subgraph E["cluster east (ID 1)"]
    EA["cilium agent"] --> EK["kvstoremesh"]
    EAPI["clustermesh-apiserver<br/>+ etcd"]
  end
  subgraph W["cluster west (ID 2)"]
    WA["cilium agent"] --> WK["kvstoremesh"]
    WAPI["clustermesh-apiserver<br/>+ etcd"]
  end
  EK -->|"reads west's state, port 32379"| WAPI
  WK -->|"reads east's state, port 32379"| EAPI
```

### The parts in each cluster

Each cluster runs one `clustermesh-apiserver` pod with three containers. **etcd** holds the cluster's own state for others to read, over mutual Transport Layer Security (mTLS). **apiserver** copies the cluster's Cilium and Kubernetes state into that etcd. **kvstoremesh** (the feature is called KVStoreMesh) reads the other clusters' etcd and caches their state locally, where the agents read it. Here the etcd is reached on a NodePort, `32379`, on each node's address.

Losing this pod is less dramatic than it sounds. The store inside it is a single instance with no disk, by design: all it holds is a copy, rebuilt from the cluster's own Kubernetes application programming interface (API) when it starts ([Cilium: ClusterMesh introduction](https://docs.cilium.io/en/v1.20/network/clustermesh/intro/)). And it is not on the path of any packet.

While it is away, the nodes keep forwarding with what they last learned, and only news stops: a pod started in one cluster isn't known in the other until the copy is flowing again. Keep that split in mind when you troubleshoot. A break in the control path shows up as old information, a break between the nodes as lost packets.

### What must be true before clusters join

Cilium's setup guide lists the rules:

- Each cluster has a unique name (up to 32 characters) and a unique cluster ID from 1 to 255.
- Pod ranges must not overlap anywhere in the mesh.
- Every node must reach every other node's InternalIP.
- All clusters use the same data path mode, and their Cilium versions differ by at most one minor release.
- Each cluster must trust the certificates the others present: one shared root certificate authority (CA) is the simple way.

Here the names, IDs, ranges and the shared CA were set when Cilium was installed.

### Identities that carry their cluster

Cilium gives every set of pod labels a numeric **security identity**, 24 bits long. With up to 255 clusters, the top 8 bits are the cluster ID: east (ID 1) hands out identities from 65536 to 131071, west (ID 2) from 131072 to 196607 (Cilium's source, `pkg/identity/numericidentity.go`). So an identity is unique across the mesh, and a policy can say "pods labeled `app: client` in cluster east".

In VXLAN mode the agent puts the sender's identity in the VXLAN network identifier, which is also 24 bits, so the receiving node knows who sent a packet before it looks anything up (Cilium's routing guide).

This is also why the name and the ID are the two things to settle before the first workload starts. The ID is built into every identity the cluster has handed out, so changing it means that all of them have to be made anew, and Cilium's guide says that you must then restart all workloads ([Cilium: Setting up Cluster Mesh](https://docs.cilium.io/en/v1.20/network/clustermesh/setup/index.html)).

The number of bits is a trade of the same kind: room for more clusters is taken from the identities each one can use, and the choice is made at installation. A team that may one day join its clusters loses nothing by giving each one its own ID and pod range now, and saves itself a rebuild.

## Part 1 — Two clusters, nothing shared

**Why.** ClusterMesh fails in confusing ways when a requirement is missed: two clusters with the same ID, overlapping pod ranges, two CAs. Check them first, then start the part that publishes each cluster's state.

**How.** On each node, `kubectl -n kube-system get configmap cilium-config -o jsonpath='{.data.cluster-name} {.data.cluster-id}{"\n"}'` prints the cluster's name and ID as its agents use them. `kubectl get node -o jsonpath='{.items[0].spec.podCIDR}{"\n"}'` prints the node's pod range. `kubectl -n kube-system get secret cilium-ca -o jsonpath='{.data.ca\.crt}' | base64 -d | openssl x509 -noout -subject -fingerprint -sha256` prints the subject and fingerprint of the CA Cilium signs its certificates with: compare the two clusters'.

Then try to cross: on west, `kubectl -n shop get pod -l app=echo -o wide` gives west's echo pod address, and on east `kubectl -n shop exec deploy/client -- wget -qO- -T 3 http://<that address>:3000/` asks it from east's client.

```text
east 1
```

```show
title: Two clusters on one fabric, before the mesh
text: Step through what east's node does with a packet for a pod in west, before the clusters know of each other.
simplifies: One request from east's client to west's echo pod address; the reply never comes.
stage:
  nodes:
    client: {at: [40, 140], kind: host, label: "client (east)"}
    enode: {at: [220, 140], kind: server, label: "east node 192.168.1.10"}
    fabric: {at: [400, 140], kind: router, label: "fabric"}
    wnode: {at: [580, 140], kind: server, label: "west node 192.168.2.20"}
  links: [client-enode, enode-fabric, fabric-wnode]
simulate:
  - caption: "east's client sends to a 10.44 address. Cilium on east has no tunnel endpoint for it: no node it knows owns that range."
    send: [{from: client, to: enode, label: "to 10.44.x.y:3000"}]
    ports: {client:enode: {text: "no tunnel endpoint", tone: warn}}
  - caption: "So the packet leaves east as it is, toward its default route. fabric knows only 192.168.1.0/24 and 192.168.2.0/24, not pod ranges, and drops it."
    send: [{from: enode, to: fabric, label: "to 10.44.x.y"}]
    ports: {enode:fabric: {text: "no route", tone: bad}}
  - caption: "Each cluster's echo Service has only its own pod behind it. Nothing in west has heard of east, and nothing in east of west."
    ports: {fabric:wnode: {text: "separate clusters", tone: muted}}
```

**Predict.** Both clusters' CAs have the same fingerprint. What would go wrong when they connect if they didn't?

**Task 1.** In both clusters, turn on the `clustermesh-apiserver`, reachable on a NodePort: on each node, `helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system --reuse-values --set clustermesh.useAPIServer=true --set clustermesh.config.enabled=true --set clustermesh.apiserver.service.type=NodePort` (`--reuse-values` keeps every value of the install, the name, ID and CA among them).

`clustermesh.config.enabled` turns on the mesh configuration, with no remote cluster yet: without it the chart doesn't create the ConfigMap `clustermesh-remote-users`, the list of etcd users for remote clusters, and the apiserver pod waits for it forever (its events say `configmap "clustermesh-remote-users" not found`). Then wait for it: `kubectl -n kube-system rollout status deploy/clustermesh-apiserver`.

```quiz
question: "Two clusters were installed with the same cluster ID. Why does ClusterMesh refuse that?"
choices:
  - text: "The cluster ID is the top part of every identity, so both clusters would hand out the same identity numbers for different pods"
    correct: true
    why: "Identities from cluster N start at N × 65536; two clusters with one ID would collide, and policy would mix them up."
  - text: "The two clusters' pods would get the same addresses"
    why: "Pod addresses come from each cluster's own pod range, not from the ID; overlapping ranges are a separate rule."
  - text: "The NodePort would clash"
    why: "Each cluster's apiserver is on its own nodes; the port number can be the same everywhere."
```

**Observe.** `kubectl -n kube-system get pods -l k8s-app=clustermesh-apiserver` shows one pod with three containers, and `kubectl -n kube-system get svc clustermesh-apiserver` its NodePort, for example from one run:

```text
NAME                                     READY   STATUS    RESTARTS   AGE
clustermesh-apiserver-684fd8db78-7jhcq   3/3     Running   0          5m24s

NAME                    TYPE       CLUSTER-IP     EXTERNAL-IP   PORT(S)          AGE
clustermesh-apiserver   NodePort   10.43.11.171   <none>        2379:32379/TCP   5m59s
```

**Explain what happened.** The chart added the `clustermesh-apiserver` Deployment, its Service and an empty `clustermesh-remote-users` ConfigMap, and signed their certificates with the CA given at install, the same in both clusters. Each cluster now publishes its own state; neither reads the other's yet.

## Part 2 — Connect the clusters

**Why.** Publishing isn't joining. Each cluster must be told where the others' `clustermesh-apiserver` is; then its kvstoremesh reads their state, and its agents learn the remote nodes and pods.

**How.** Cilium's guide shows two ways: `cilium clustermesh connect`, which reads both clusters through two kubeconfig contexts and writes the configuration in both, or Helm values listing the remote clusters. Here each node has only its own cluster's kubeconfig, so use Helm. In east, the list holds west: a name and the addresses and port where its apiserver answers.

Because the CA is shared, no certificates go into the list: the chart uses the local cluster's own client certificate, which the other cluster trusts. After the change, `cilium clustermesh status` reports the connections, and `kubectl -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg node list` lists the remote node as `west/west`.

```show
title: What one connection shares
text: Step through how east learns west's pods once its kvstoremesh reads west's apiserver.
simplifies: One direction; west learns east's state the same way through its own kvstoremesh.
stage:
  nodes:
    eagent: {at: [40, 140], kind: server, label: "cilium agent (east)"}
    ekvs: {at: [240, 140], kind: server, label: "kvstoremesh (east)"}
    wapi: {at: [460, 140], kind: server, label: "apiserver pod (west)"}
    wk8s: {at: [660, 140], kind: server, label: "Kubernetes API (west)"}
  links: [eagent-ekvs, ekvs-wapi, wapi-wk8s]
simulate:
  - caption: "west's apiserver copies west's pods, identities, nodes and shared Services from west's Kubernetes API into its etcd."
    send: [{from: wk8s, to: wapi, label: "pods, nodes, Services"}]
  - caption: "east's kvstoremesh connects to 192.168.2.20:32379 over mTLS, with a certificate west trusts because both use one CA."
    send: [{from: ekvs, to: wapi, label: "mTLS, port 32379"}]
    ports: {ekvs:wapi: {text: "same CA", tone: ok}}
  - caption: "It caches west's state in east, and east's agent reads it there: west's node becomes a tunnel endpoint, its pods' addresses and identities known."
    send: [{from: wapi, to: ekvs, label: "west's state"}, {from: ekvs, to: eagent, label: "cached"}]
    ports: {eagent:ekvs: {text: "west/west known", tone: ok}}
```

**Predict.** Once connected, will east's client reach west's echo pod by its address? Will east's `echo` Service send anything to west yet?

**Task 2.** Connect the clusters: in each, list the other one in the Helm value `clustermesh.config.clusters` and turn on `clustermesh.config.enabled`. On east, write `/root/mesh.yaml`:

```yaml
clustermesh:
  config:
    enabled: true
    clusters:
      - name: west
        ips: ["192.168.2.20"]
        port: 32379
```

and run `helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system --reuse-values -f /root/mesh.yaml`. On west the same, with `name: east` and `ips: ["192.168.1.10"]`. The agents restart with the new configuration.

```quiz
question: "Why doesn't east's cluster list carry west's certificates, as the chart's fields allow?"
choices:
  - text: "Both clusters use one CA, so each side's own client certificate is already trusted by the other"
    correct: true
    why: "The chart's values note that these fields can be left out when the CA is shared; the local client certificate is used instead."
  - text: "ClusterMesh connections aren't encrypted"
    why: "They are: etcd is reached over mTLS."
  - text: "Helm fetches them from west"
    why: "Helm only renders east's objects; it never talks to west."
```

**Observe.** On east, `cilium clustermesh status` (here its last 12 lines, `2>&1 | tail -n 12`) and the agent's node list, for example from one run:

```text
✅ Service "clustermesh-apiserver" of type "NodePort" found
✅ Cluster access information is available:
  - 192.168.1.10:32379
✅ Deployment clustermesh-apiserver is ready
ℹ️  KVStoreMesh is enabled

✅ All 1 nodes are connected to all clusters [min:1 / avg:1.0 / max:1]
✅ All 1 KVStoreMesh replicas are connected to all clusters [min:1 / avg:1.0 / max:1]

🔌 Cluster Connections:
  - west: 1/1 configured, 1/1 connected - KVStoreMesh: 1/1 configured, 1/1 connected
```

```text
Name        IPv4 Address   Endpoint CIDR   IPv6 Address   Endpoint CIDR   Source
east/east   192.168.1.10   10.42.0.0/24                                   local
west/west   192.168.2.20   10.44.0.0/24                                   clustermesh
```

East's client now reaches west's echo pod by its address: the reply names `echo-west-…`.

**Explain what happened.** Each kvstoremesh connected to the other cluster's apiserver and copied its state. The agents added the remote node as a tunnel endpoint and the remote pods' addresses with their identities, so east now encapsulates a packet for `10.44.x.y` to `192.168.2.20` on the VXLAN port. The Services stay local: a Service is shared only when it says so.

Nothing in this exchange went through a gateway, and that has a price you can see in the requirements. A gateway would hide each cluster's addresses from the other, and the two could then use the same ranges. Without one, the packet that arrives in west still carries the pod's own address from east. That is what makes policy and troubleshooting simple, since the address in a capture is the pod you're looking for, and it is what makes overlapping ranges impossible to join.

The tunnel does hide the pods from the network between the racks, which sees only the nodes; the fabric's team has two addresses and one port to allow.

## Part 3 — One Service, backends in both clusters

**Why.** A pod address works, but applications use Service names, and a pod address changes with every restart. A **global Service** gives one name whose backends are the pods of every cluster that has that Service.

**How.** Cilium's global Services need a Service of the same name, in the same namespace, in each cluster, with the annotation `service.cilium.io/global: "true"`. That annotation also implies `service.cilium.io/shared: "true"`: the cluster shares its own backends with the others (setting shared to `"false"` keeps them home while still using the remote ones).

The namespace must be global too, which every namespace is by Cilium's default. On east, ask the Service several times: `for i in 1 2 3 4 5 6; do kubectl -n shop exec deploy/client -- wget -qO- -T 3 http://echo/ | grep '"pod"'; done` prints the pod that answered each request.

```show
title: A global Service
text: Step through how east's agent picks a backend for echo once both clusters share it.
simplifies: Two requests; the load-balancing choice is random per connection.
stage:
  nodes:
    client: {at: [40, 140], kind: host, label: "client (east)"}
    enode: {at: [260, 140], kind: server, label: "east: Service echo"}
    eecho: {at: [480, 60], kind: host, label: "echo-east"}
    wecho: {at: [480, 220], kind: host, label: "echo-west"}
  links: [client-enode, enode-eecho, enode-wecho]
simulate:
  - caption: "Both clusters annotate echo as global and shared. east's agent now holds two backends for it: its own pod, and west's pod learned through the mesh."
    ports: {enode:eecho: {text: "local backend", tone: info}, enode:wecho: {text: "remote backend", tone: info}}
  - caption: "One connection is translated to east's own echo pod."
    send: [{from: client, to: enode, label: "echo:80"}, {from: enode, to: eecho, label: ":3000"}]
  - caption: "Another goes to west's pod: tunneled across the fabric to 192.168.2.20, as in Part 2, with no gateway in between."
    send: [{from: client, to: enode, label: "echo:80"}, {from: enode, to: wecho, label: "VXLAN to west"}]
    ports: {enode:wecho: {text: "cross-cluster", tone: ok}}
```

**Predict.** If only east annotates its Service, which backends does east's client reach, and which does west's?

**Task 3.** Make `echo` a global Service: annotate it in both clusters, `kubectl -n shop annotate svc echo service.cilium.io/global="true"`.

```quiz
question: "West annotates its echo with service.cilium.io/global: \"true\" and service.cilium.io/shared: \"false\". What does east's client reach?"
choices:
  - text: "Only east's echo pod: west uses east's backends but doesn't share its own"
    correct: true
    why: "shared: false keeps a cluster's backends out of the others' view, while it still uses theirs."
  - text: "Both pods, since both Services are global"
    why: "Global with shared false means west's pods aren't offered to other clusters."
  - text: "Nothing: the Services no longer match"
    why: "Name and namespace still match; only west's sharing changed."
```

**Observe.** Twelve requests from east's client, counted by the pod that answered, for example from one run:

```text
      7 echo-east
      5 echo-west
```

**Explain what happened.** With both Services global and shared, each cluster's apiserver published its echo backends, and each agent merged the remote backends into its own Service entry. The choice of backend happens in east's eBPF Service code for every new connection, local or remote alike.

One thing this picture leaves out is what happens when the other rack goes silent. By default Cilium keeps the backends it last heard of and goes on choosing them, so some connections to the shop would go to pods that no longer answer. A time limit for that cached information can be set, after which the unreachable cluster's backends are dropped until it returns ([Cilium: Global Services](https://docs.cilium.io/en/v1.20/network/clustermesh/global-services/)).

The shop team asked that a rack may fail without the shop going down. The global Service is the first half of the answer, and this setting belongs to the second; test it by failing a rack, not by reading the configuration.

## Part 4 — A policy that knows the cluster

**Why.** Once pods across clusters can talk, policy must say which clusters, not only which labels. Cilium 1.19 changed the default here: a policy's selectors now pick pods in the local cluster only, unless they name a cluster (Cilium's policy guide). A rule written before the mesh keeps its meaning after it.

Before that change, a selector without a cluster matched pods in every connected cluster. Joining a second cluster could therefore widen rules nobody had touched, because the same labels tend to exist on both sides.

The new default turns this around, and it also breaks rules that relied on the old one: a policy that let a remote client in without naming its cluster stops doing so after the upgrade. Cilium's upgrade notes call it a breaking change, and offer a command that lists the policies it affects ([Cilium: Upgrade guide](https://docs.cilium.io/en/v1.20/operations/upgrade/)). When you read a cross-cluster policy, ask which version it was written for.

**How.** A CiliumNetworkPolicy selects pods in another cluster with the label `io.cilium.k8s.policy.cluster: <name>`; with `matchExpressions` and `operator: Exists` on that key it selects them in every cluster. In west, a policy on the echo pod that allows ingress from `app: client` alone would allow west's own client only. The shop wants its client in both clusters, and nobody else.

```show
title: Who may reach west's echo pod
text: Step through west's ingress decision for three senders once the policy is in place.
simplifies: The policy's ports and the replies are left out; each sender's identity arrives with the packet.
stage:
  nodes:
    eclient: {at: [40, 60], kind: host, label: "client (east)"}
    eother: {at: [40, 220], kind: host, label: "other (east)"}
    wclient: {at: [300, 300], kind: host, label: "client (west)"}
    wecho: {at: [560, 140], kind: host, label: "echo-west"}
  links: [eclient-wecho, eother-wecho, wclient-wecho]
simulate:
  - caption: "East's client: its identity, from east's range, carries labels app: client and cluster east. The policy's rule for cluster east and app: client matches."
    send: [{from: eclient, to: wecho, label: "identity app: client, cluster east"}]
    ports: {eclient:wecho: {text: "allowed", tone: ok}}
  - caption: "East's other pod matches no rule. Once a policy selects echo-west, anything not allowed is dropped."
    send: [{from: eother, to: wecho, label: "identity app: other"}]
    ports: {eother:wecho: {text: "dropped", tone: bad}}
  - caption: "West's own client matches the rule for cluster west. Without that rule it would be dropped too, even though it is local."
    send: [{from: wclient, to: wecho, label: "identity app: client, cluster west"}]
    ports: {wclient:wecho: {text: "allowed", tone: ok}}
```

**Predict.** You write the rule as `fromEndpoints: [{matchLabels: {app: client}}]` with no cluster label. Which of the three senders get through?

**Task 4.** In west, allow ingress to the echo pods only from the shop's client pods of both clusters, on port 3000: a CiliumNetworkPolicy in namespace `shop` named `echo-from-clients`, with `endpointSelector` `app: echo` and one `fromEndpoints` entry per cluster (labels `app: client` and `io.cilium.k8s.policy.cluster: east`, and the same with `west`), or one entry with `app: client` and a `matchExpressions` on the cluster key with `operator: Exists`.

```quiz
question: "With the policy in place, east's other pod asks the global Service echo twelve times. What does it get?"
choices:
  - text: "Answers from east's echo pod only; the connections that go to west's pod time out"
    correct: true
    why: "The policy is in west, on west's pod. East's own echo pod has no policy, so it still answers everybody."
  - text: "No answers at all"
    why: "East's echo pod isn't selected by any policy, so it allows all traffic."
  - text: "Answers from both, since the Service is global"
    why: "A global Service picks a backend; the backend's own policy still decides."
```

**Observe.** On east, twelve requests each from client and from other, counted by the pod that answered, for example from one run. The command prints an empty line after each request, so the 12 empty lines count the requests, and every request that no pod named timed out:

```text
from client:
     12 
      6 echo-east
      6 echo-west
from other:
     12 
      7 echo-east
```

On west, `hubble observe -n shop --verdict DROPPED --last 5` shows the drops, with each side's identity: the sender's from east's range, the echo pod's from west's, for example from one run:

```text
Dec 26 01:33:43.606: shop/other-7d76cb5f69-9q72h:49950 (ID:90707) <> shop/echo-west-7ffc68b87b-4n6wl:3000 (ID:131247) Policy denied DROPPED (TCP Flags: SYN)
Dec 26 01:33:46.423: shop/other-7d76cb5f69-9q72h:49952 (ID:90707) <> shop/echo-west-7ffc68b87b-4n6wl:3000 (ID:131247) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 26 01:33:46.423: shop/other-7d76cb5f69-9q72h:49952 (ID:90707) <> shop/echo-west-7ffc68b87b-4n6wl:3000 (ID:131247) Policy denied DROPPED (TCP Flags: SYN)
Dec 26 01:33:47.447: shop/other-7d76cb5f69-9q72h:49952 (ID:90707) <> shop/echo-west-7ffc68b87b-4n6wl:3000 (ID:131247) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 26 01:33:47.447: shop/other-7d76cb5f69-9q72h:49952 (ID:90707) <> shop/echo-west-7ffc68b87b-4n6wl:3000 (ID:131247) Policy denied DROPPED (TCP Flags: SYN)
```

**Explain what happened.** Each packet from east arrived with its sender's identity in the tunnel header. West's agent knew that identity's labels, the cluster among them, from the mesh, and checked them against the policy. The rule had to name the clusters, because a selector without one picks local pods only.

## Part 5 — Read the mesh on the wire

**Why.** "No gateway in the middle" is a claim you can check: between the racks there should be nothing but VXLAN packets from node to node, each carrying the sender's identity.

**How.** On fabric, `tcpdump -nni eth2 -l udp port 8472 | grep -B1 '\.3000'` shows the VXLAN packets on west's link whose inner packet is to or from port 3000 (`-nn` prints numbers, not names; `-l` prints each packet at once; tcpdump prints the outer header on one line and the inner packet on the next, so `grep -B1` keeps both). Without the `grep` you also see Cilium's health checks between the nodes, every few seconds, with the reserved identities 4 (health) and 6 (node) as identifiers.

In a second terminal, on east, send one request from the client straight to west's echo pod address. In each packet read the outer addresses (node to node), the identifier after the outer header, and the inner addresses (pod to pod).

This tcpdump release prints User Datagram Protocol (UDP) port 8472 as Overlay Transport Virtualization (OTV), an older protocol on the same port, and calls the identifier `instance`; it is the VXLAN network identifier all the same. Then on east, `kubectl -n shop get cep` lists the namespace's CiliumEndpoints (`cep`), Cilium's record of each pod, with its identity: find the client's.

```show
title: One request across the fabric
text: Step through the headers of one request from east's client to west's echo pod.
simplifies: The first packet of the connection only; the reply carries west's echo identity the same way.
stage:
  nodes:
    client: {at: [40, 140], kind: host, label: "client 10.42.x.y"}
    enode: {at: [220, 140], kind: server, label: "east 192.168.1.10"}
    fabric: {at: [400, 140], kind: router, label: "fabric (capture on eth2)"}
    wnode: {at: [580, 140], kind: server, label: "west 192.168.2.20"}
    echo: {at: [740, 140], kind: host, label: "echo-west 10.44.x.y"}
  links: [client-enode, enode-fabric, fabric-wnode, wnode-echo]
simulate:
  - caption: "The client's packet, pod to pod, enters east's agent, which finds west's node as the tunnel endpoint for 10.44.x.y."
    send: [{from: client, to: enode, label: "10.42 → 10.44 :3000"}]
  - caption: "East wraps it: outer IP 192.168.1.10 → 192.168.2.20, UDP to port 8472, VXLAN identifier = the client's identity, from east's range 65536–131071."
    send: [{from: enode, to: fabric, label: "UDP 8472, id = identity"}]
    ports: {enode:fabric: {text: "outer: node to node", tone: info}}
  - caption: "fabric routes it like any packet between its two networks; it never sees pods or policies."
    send: [{from: fabric, to: wnode, label: "routed"}]
    ports: {fabric:wnode: {text: "just IP", tone: muted}}
  - caption: "West unwraps it, reads the sender's identity from the identifier, checks its policy and delivers to echo-west."
    send: [{from: wnode, to: echo, label: "10.42 → 10.44 :3000"}]
    ports: {wnode:echo: {text: "policy: allowed", tone: ok}}
```

**Predict.** In which range is the identifier on packets from east to west, and in which on the replies?

**Task 5.** Capture one request from east's client to west's echo pod on fabric, and write the VXLAN identifier of a packet from east to west on east: `vni=<number>` in `/root/answers/mesh` (`mkdir -p /root/answers` first).

```quiz
question: "The identifier on the packets from west back to east is 131074. Whose identity is it, and which cluster handed it out?"
choices:
  - text: "West's echo pod's identity, from west's range (131072 and up)"
    correct: true
    why: "The sender's identity rides in the identifier; west, cluster ID 2, allocates from 2 × 65536."
  - text: "East's client's identity, echoed back"
    why: "Each packet carries its own sender's identity; replies are sent by the echo pod."
  - text: "A number west's node picks per tunnel"
    why: "Cilium sets it to the security identity of the sending pod, not a per-tunnel value."
```

**Observe.** On fabric, for example from one run:

```text
05:15:52.380027 IP 192.168.1.10.49222 > 192.168.2.20.8472: OTV, flags [I] (0x08), overlay 0, instance 112073
IP 10.42.0.9.60724 > 10.44.0.239.3000: Flags [S], seq 3177506347, win 56460, options [mss 9410,sackOK,TS val 3295456161 ecr 0,nop,wscale 7], length 0
05:15:52.380207 IP 192.168.2.20.47945 > 192.168.1.10.8472: OTV, flags [I] (0x08), overlay 0, instance 138213
IP 10.44.0.239.3000 > 10.42.0.9.60724: Flags [S.], seq 2241144979, ack 3177506348, win 56388, options [mss 9410,sackOK,TS val 2318272664 ecr 3295456161,nop,wscale 7], length 0
05:15:52.380395 IP 192.168.1.10.49222 > 192.168.2.20.8472: OTV, flags [I] (0x08), overlay 0, instance 112073
IP 10.42.0.9.60724 > 10.44.0.239.3000: Flags [.], ack 1, win 442, options [nop,nop,TS val 3295456161 ecr 2318272664], length 0
05:15:52.380728 IP 192.168.1.10.49222 > 192.168.2.20.8472: OTV, flags [I] (0x08), overlay 0, instance 112073
IP 10.42.0.9.60724 > 10.44.0.239.3000: Flags [P.], seq 1:80, ack 1, win 442, options [nop,nop,TS val 3295456162 ecr 2318272664], length 79
```

```text
NAME                         IDENTITY   IP
client-69689f7c6f-v266c      112073     10.42.0.9
echo-east-7ffc68b87b-5fwh6   94935      10.42.0.103
other-7d76cb5f69-w2m7t       71177      10.42.0.127
```

In this run the client's identity, 112073, is the identifier on every packet from east to west, and 138213, in west's range, on the reply from west's echo pod.

**Explain what happened.** Between the racks there is only node-to-node VXLAN, and the identifier is the sender's security identity: east's client's number from east's range on the way in, west's echo pod's number from west's range on the way back. That is how west could apply a policy on cluster labels in Part 4 without asking east anything for each packet.

Carrying the identity in the packet is an optimization: Cilium's documentation says it saves the receiving node a lookup from address to identity ([Cilium: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)). It also tells you whom you trust.

The number is written by the sending node and believed by the receiving one, and the tunnel's header has nothing that proves who wrote it. Between racks of one company that may be acceptable; across a network you don't control, it is a reason to encrypt the traffic between the nodes, and one more reason to join only clusters you would trust with your own policies.

> **Think about it:** Every cluster in a mesh trusts the others' identities and state. What does that mean for how you secure each cluster's Cilium control plane?

## Implementation notes

- Each cluster is a single k3s v1.37.4 node with `--flannel-backend=none --disable-network-policy --disable-kube-proxy`, Cilium 1.20.6 installed from the chart in the image with `/opt/pyite/cilium-values.yaml`, plus `cluster.name`, `cluster.id`, `ipv4NativeRoutingCIDR=10.40.0.0/13` (covers both clusters' pod and Service ranges, so traffic between them isn't masqueraded) and `tls.ca.cert`/`tls.ca.key` from the image's lab CA (`/opt/pyite/lab-ca`), the same in both. Hubble Relay is on, the Hubble UI off. The start script is `/pyite-init.sh`; the background setup logs to `/var/log/pyite-setup.log`.
- Images come from reg: each node's `/etc/rancher/k3s/registries.yaml` mirrors `quay.io` and `registry.k8s.io` to it, and `--disable-default-registry-endpoint` keeps everything else local. The chart's `clustermesh.apiserver.image.useDigest` is off, as for Cilium's other images here, because reg holds one architecture of each image.
- fabric is a router with two connected networks and no pod routes: everything between the clusters' pods crosses it inside VXLAN.

## Summary

- You joined two clusters into one pod network, shared a Service between them, limited who may call one side of it, and read the sender's identity on the wire.
- Before clusters join, their names, IDs and pod ranges must be unique, their nodes must reach each other, and each must trust the other's certificates.
- Each cluster publishes its own state and caches the others'. A break in that exchange shows up as old information; a break between the nodes shows up as lost packets.
- Pod traffic goes straight from node to node with the pods' own addresses, which is why overlapping ranges can't be joined.
- A global Service exists under the same name and namespace in each cluster and picks from the backends of all of them.
- A policy selector without a cluster name matches pods of the local cluster only, by default since Cilium 1.19. The backend's own policy still decides after a global Service has picked it.
- The VXLAN identifier is the sender's security identity, and its number shows which cluster handed it out. The receiving node believes it, so join only clusters you trust.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ClusterMesh | Cilium's way of making the pods of several clusters one flat pod network | What ClusterMesh joins, and what it doesn't |
| KVStoreMesh | The part that reads the other clusters' state and caches it locally | The parts in each cluster |
| Cluster ID | A cluster's unique number, the top 8 bits of every identity it hands out | Identities that carry their cluster |
| Security identity | The number Cilium gives each set of pod labels | Identities that carry their cluster |
| Shared CA | One root certificate authority that signs every cluster's certificates | What must be true before clusters join |
| Global Service | A Service whose backends are the pods of every cluster that has it | Part 3 — One Service, backends in both clusters |
| Shared backends | A cluster's own pods, offered to the other clusters' global Service | Part 3 — One Service, backends in both clusters |
| Cluster label | The label by which a policy names the cluster of the pods it selects | Part 4 — A policy that knows the cluster |

## Verify

```console
$ labctl check k8sops-clustermesh
```

## Security lens

- "All clusters connected in a Cluster Mesh form a single trust domain" (Cilium's ClusterMesh introduction): a cluster whose Cilium control plane is compromised can feed false identities and endpoints to every other. Join only clusters you trust equally, and guard who can change Cilium in each.
- The shared CA's key signs certificates every cluster accepts. Here it is a lab key in the image; in production keep it out of Helm values in plain files, for example with an external certificate manager.
- Write cross-cluster policies with explicit cluster labels. Since Cilium 1.19 an unlabeled selector means the local cluster, which is the safe default; `matchExpressions … Exists` on the cluster key opens a rule to every cluster in the mesh, present and future.

## Further consideration

1. The global Service sends half of east's connections across the fabric. Cilium's annotation `service.cilium.io/affinity: local` prefers the local cluster's backends while there are any (`remote` prefers the others', `none` is the default). When would you want that, and what happens when east's echo pod fails?
2. Here etcd is reached on a NodePort on the only node of each cluster. What changes with three nodes per cluster, and what would a LoadBalancer Service in front of it change for the other clusters' configuration?
3. ClusterMesh needs pod ranges that don't overlap anywhere in the mesh. How would you plan pod and Service ranges for ten clusters you don't have yet?

## Reference

- [Cilium 1.20: Multi-cluster networking, introduction](https://docs.cilium.io/en/v1.20/network/clustermesh/intro/): a flat pod network, the `clustermesh-apiserver` with etcd, apiserver and kvstoremesh, the single trust domain, fault isolation, scale and geography (Introduction, Concepts, Security lens).
- [Cilium 1.20: Setting up Cluster Mesh](https://docs.cilium.io/en/v1.20/network/clustermesh/setup/index.html): names and IDs, non-overlapping pod ranges, node reachability, one data path mode, the shared CA, `cilium clustermesh enable`, `connect` and `status`, and the Helm values `clustermesh.config.clusters` (Concepts, Parts 1 and 2).
- [Cilium 1.20: Global Services](https://docs.cilium.io/en/v1.20/network/clustermesh/global-services/): the same name and namespace in each cluster, `service.cilium.io/global` and `service.cilium.io/shared` (Part 3).
- [Cilium 1.20: Network policy across clusters](https://docs.cilium.io/en/v1.20/network/clustermesh/policy/): `io.cilium.k8s.policy.cluster`, the local-cluster default since 1.19, `matchExpressions` with `Exists` (Part 4).
- [Cilium 1.20: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): VXLAN on UDP 8472 and the sender's identity carried with the packet (Concepts, Part 5).
- [Cilium 1.20.6 Helm chart values](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/values.yaml): `cluster.name`, `cluster.id`, `clustermesh.useAPIServer`, `clustermesh.apiserver.service` (NodePort 32379), `clustermesh.config`, `defaultGlobalNamespace`, `policyDefaultLocalCluster` (Parts 1 to 4).
- [Cilium 1.20.6 chart: clustermesh-apiserver/users-configmap.yaml](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/templates/clustermesh-apiserver/users-configmap.yaml): `clustermesh-remote-users` is rendered only with `useAPIServer` and `config.enabled` both on (Task 1).
- [Cilium source: pkg/identity/numericidentity.go (v1.20.6)](https://github.com/cilium/cilium/blob/v1.20.6/pkg/identity/numericidentity.go): 24-bit identities, the cluster ID in the top bits, each cluster's range (Concepts, Part 5).
- [Cilium source: bpf/lib/identity.h (v1.20.6)](https://github.com/cilium/cilium/blob/v1.20.6/bpf/lib/identity.h): the reserved identities, 4 for health and 6 for nodes (Part 5).
- [Cilium source: bpf/lib/overloadable_skb.h (v1.20.6)](https://github.com/cilium/cilium/blob/v1.20.6/bpf/lib/overloadable_skb.h): the tunnel key's identifier set from the sender's security identity (Concepts, Part 5).
- [Cilium source: pkg/annotation/k8s.go (v1.20.6)](https://github.com/cilium/cilium/blob/v1.20.6/pkg/annotation/k8s.go): `service.cilium.io/global`, `shared` and `affinity` with its values `local`, `remote` and `none` (Part 3, Further consideration).
- [RFC 7348: Virtual eXtensible Local Area Network (VXLAN)](https://www.rfc-editor.org/rfc/rfc7348.html): the 24-bit VXLAN network identifier (Concepts, Part 5).
- [tcpdump CHANGES](https://github.com/the-tcpdump-group/tcpdump/blob/master/CHANGES): UDP 8472 printed as OTV before 4.99.6 (Part 5).
- [Cilium blog: Deep Dive into Cilium Multi-cluster](https://cilium.io/blog/2019/03/12/clustermesh/) (18 March 2019): the failure to expect, one store per cluster, read-only access (Introduction, Concepts).
- [Cilium 1.20: Upgrade guide](https://docs.cilium.io/en/v1.20/operations/upgrade/): the change of the policy default to the local cluster, a breaking change in 1.19 (Part 4).
