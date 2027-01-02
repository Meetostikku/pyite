# The Gateway's address in the fabric

## Introduction

**Where this series starts.** `gw-primer` told the story of the Gateway API, the Kubernetes application programming interface (API) for traffic coming into a cluster: Ingress was one object that every team edited, and the Gateway API split it into a GatewayClass, Gateways and routes, each with its own owner. The `gw-edge` series builds those objects on a running cluster, and this lab starts at the front door itself: the Gateway's address.

**The problem it solves.** A Gateway is useful only if clients outside the cluster can reach it, so it needs an address that the network outside knows how to deliver. Kubernetes asks for such an address with a Service of type LoadBalancer. Something has to hand that address out, and something has to tell the routers where it lives.

**Where it came from.** MetalLB's documentation describes the gap: Kubernetes ships no network load balancer for clusters on bare metal. The implementations it does ship call out to infrastructure-as-a-service (IaaS) platforms such as Google Cloud Platform, Amazon Web Services and Azure, and anywhere else a LoadBalancer Service stays "pending" ([MetalLB](https://metallb.io/)).

Cilium has its own answer, which hands out Internet Protocol (IP) addresses: LB IPAM (load balancer IP address management). In a public cloud, the provider sees a LoadBalancer
Service and supplies an address. Cilium's documentation gives the reason for LB IPAM as the private
cloud, where nobody plays that part ([Cilium: LB
IPAM](https://docs.cilium.io/en/v1.20/network/lb-ipam/)).

**Where it's used today.** In a public cloud, the provider's load balancer still answers a LoadBalancer Service. On your own hardware, projects in the cluster fill the gap. MetalLB, which `platform-kubernetes-bgp-fabric` used, describes itself as a load balancer for bare-metal Kubernetes clusters that uses standard routing protocols ([MetalLB](https://metallb.io/)). Cilium's LB IPAM does the same job from inside the network plugin, working with Cilium's Border Gateway Protocol (BGP) control plane or its layer 2 announcements ([Cilium: LB IPAM](https://docs.cilium.io/en/v1.20/network/lb-ipam/)).

**Where this lab fits.** This is the first of the four `gw-edge` labs, in the Gateway API module. You create the shared Gateway, give it an address from LB IPAM, and announce that address to the leaf-spine fabric over BGP. Then you answer a second address on rack 1's own segment with the Address Resolution Protocol (ARP), and compare both with Traefik and MetalLB. The next labs attach to this Gateway: `gw-edge-roles` gives each team its routes, then `gw-edge-tls` and `gw-edge-matching` add certificates and finer matching.

## Before you start

- `gw-primer` explains the objects and roles of the Gateway API, the Kubernetes application programming
  interface (API) for traffic coming into a cluster; this lab builds the first of them on a real cluster.
- `platform-kubernetes-ingress` ran a Gateway on Traefik, and `platform-kubernetes-bgp-fabric` announced
  MetalLB's addresses to these leaves. Part 5 compares both with what you build here.
- The basics of BGP, the Border Gateway Protocol: sessions between neighbors, autonomous systems, prefixes and next hops.
- Kubernetes basics: pods, Deployments, Services, namespaces and labels.

This lab explains again everything else it uses.

## Scenario

The platform team, Chihiro's, runs one cluster of k3s, a small Kubernetes distribution, in two racks of a leaf-spine fabric. Cilium is the
cluster's network plugin, with its Gateway API support on, and three application teams wait for a way in
from the users' network. In this lab you create the shared Gateway, give it an address that only Gateways
can get, and announce that address to the fabric, so `client`, a user's machine on leaf2, reaches it over the Hypertext Transfer Protocol (HTTP).

| Node | Role | Address | Autonomous system (AS) |
|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | 65001 |
| `leaf1` | rack 1 leaf; bridge `br0` for cp, w1 and reg | `192.168.1.1/24` br0, `10.0.1.0/31` eth1 | 65101 |
| `leaf2` | rack 2 leaf | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3, `10.0.2.0/31` eth1 | 65102 |
| `cp` | control plane, rack 1 | `192.168.1.10/24` eth1 | 64512 (Cilium) |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | 64512 (Cilium) |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | 64512 (Cilium) |
| `reg` | lab registry: Cilium's images and the echo server | `192.168.1.5/24` eth1 | — |
| `client` | a user's machine outside the cluster | `192.168.20.100/24` eth1 | — |

The applications are all one small echo server, the one the Gateway API project uses to test
implementations: it answers every request with a JavaScript Object Notation (JSON) document naming the path, the host, the headers,
and the namespace and pod that answered. Namespace `infra` (Chihiro's) has `hello`; `shop`, `blog`,
`payments`, `vault` and `grpc` have the teams' applications for the next labs.

## Concepts for this lab

**What is already running.** The lab started k3s with no network plugin and no kube-proxy, the
component that normally turns Service addresses into pod Internet Protocol (IP) addresses. Then, in the background, it
installed the Gateway API's resource definitions (version 1.6.3, the version Cilium 1.20 documents), and
Cilium from its Helm chart with `gatewayAPI.enabled=true`, `bgpControlPlane.enabled=true` and
`l2announcements.enabled=true` (Part 4). Helm is
Kubernetes' package manager; a chart is one package.

Cilium's documentation lists what its Gateway API
support needs: the kube-proxy replacement on, its layer 7 (L7) proxy on, the resource definitions
installed before the operator starts, and something that gives LoadBalancer Services an address.

**Cilium's pieces.** The *agent* runs on every node and programs the kernel with extended Berkeley
Packet Filter (eBPF) programs. The *operator* runs once per cluster and does cluster-wide work, such as
turning Gateways into proxy configuration. *Envoy*, the L7 proxy, runs on every node in its own pod,
`cilium-envoy`. Traffic for a Gateway reaches the node's Envoy through TPROXY (transparent proxy), a kernel facility that
hands a packet to a local socket without changing its destination address.

**Why the proxy sits inside the network.** Most Gateway controllers are ordinary workloads: a
Deployment or DaemonSet (one pod on every node) behind a Service. Cilium's documentation says its own support is part of the
networking stack. Kernel programs catch the traffic at the Service's port and hand it to the local
Envoy ([Cilium: Gateway API
support](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/)).

So any node
can accept a request for the Gateway, without first forwarding it to the node where the proxy
happens to run. The consequence is that
the proxy and the network plugin come as one piece: you can't have this Gateway without this plugin.

<details class="deeper"><summary>Going deeper: what else the design changes</summary>

- Traffic passing through this Envoy gets an identity of its own in Cilium's policy engine, called
  ingress. A network policy therefore has two places to allow it: from the outside world to ingress,
  and from ingress to the pods. Allow only one, and requests can fail ([Cilium: Gateway API
  support](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/)).
- The transparent proxy handover is done with iptables rules by default, so the nodes need iptables.
  An eBPF version that removes the need is in beta in Cilium 1.20 ([Cilium: Gateway API
  support](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/)).

</details>

**From a Gateway to an address.** For each Gateway of class `cilium`, the operator creates a Service
named `cilium-gateway-<gateway name>` of type LoadBalancer, in the Gateway's namespace. A LoadBalancer
Service asks for an address reachable from outside the cluster, and something must hand it out. Here
that is Cilium's *LB IPAM* (load balancer IP address management): it takes addresses from
`CiliumLoadBalancerIPPool` objects. A Gateway can ask for one address in `spec.addresses`; Cilium's
documentation says this works with LB IPAM, for addresses of type `IPAddress` only.

It does one job only. It picks an address
from ranges you own and writes it down, like a clerk who assigns phone numbers but doesn't connect
the line. Connecting it is left
to a routing protocol or to the layer 2 announcements of Part 4, so you can change
how an address is announced without changing who gets which.

**Who may draw from a pool.** A pool's `serviceSelector` picks the Services it serves. Cilium's
documentation warns that anyone who can create a Service can set its labels, so a selector on labels
alone is no boundary between teams; it recommends the special key `io.kubernetes.service.namespace`,
which matches the Service's namespace. The Gateway's `spec.infrastructure.labels` are copied onto the
Service the operator creates, so a pool can require both.

**Why the Gateway carries labels for its Service.** You never write that Service, so you can't label
it directly. The Gateway's infrastructure section exists for such cases. Its proposal argues that
settings on the GatewayClass weren't enough: a class covers the whole cluster, and the manager of
one Gateway should be able to change it without cluster-wide rights and without affecting the others
([GEP-1867](https://gateway-api.sigs.k8s.io/geps/gep-1867/), a Gateway Enhancement Proposal).

**Announcing it.** An address on a Service is not yet reachable: the fabric must learn where to send it.
Cilium's BGP control plane runs a BGP speaker in each agent, set up by three
resources:

| Resource | Says |
|---|---|
| `CiliumBGPClusterConfig` | which nodes (a node selector) run BGP, with which local AS, and which peers |
| `CiliumBGPPeerConfig` | how to talk to a peer: address families, timers, which advertisements to send |
| `CiliumBGPAdvertisement` | what to announce, here the LoadBalancer address of Services with a label |

Every selected node announces the address as a `/32`, with itself as next hop. A leaf that hears the
same `/32` from two nodes keeps both and spreads flows over them: equal-cost multipath (ECMP).

**Why routing suits this address.** The address belongs to no machine; it is a virtual address,
served by whichever node takes the packet. A route can say exactly that, "this address is reachable
through any of these", and the fabric already knows how to choose among equal routes. Cilium
announces each Service address by default as an exact route, not as part of a larger block ([Cilium: BGP
control
plane](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/)).

That lets a single address be withdrawn from a single node, at the cost of one table entry per
address on every router that carries it.

<details class="deeper"><summary>Going deeper: when a node, or only its agent, stops</summary>

- The BGP speaker is part of the Cilium agent. If the agent restarts, its session drops and the leaf
  removes the routes, although the kernel programs on the node may still be forwarding. BGP's
  graceful restart lets the leaf keep them for a while ([Cilium: BGP failure
  scenarios](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/)).
- Graceful restart has a price. If the whole node is gone, the leaf goes on sending traffic to it
  until the restart timer ends, 120 seconds by default. You choose between surviving short restarts
  and noticing real failures quickly.
- When a next hop disappears, a router may spread the remaining flows differently, so a connection
  can land on another node in the middle of its life and be reset. Cilium's documentation suggests resilient
  hashing on the routers, which may keep ongoing connections on the same node
  ([Cilium: BGP failure scenarios](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/)).
- Many routers limit how many equal paths they hold for one destination, so check that limit before
  you announce from a large number of nodes ([Cilium: BGP control
  plane](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/)).

</details>

## Part 1 — A Gateway, and why it has no address yet

**Why.** Start where every Gateway starts: Chihiro writes it, and Cilium answers in its status.

```bash on:cp
kubectl get gatewayclass
kubectl -n kube-system get pods -o wide | grep -E 'cilium|NAME'
```

```text
NAME     CONTROLLER                     ACCEPTED   AGE
cilium   io.cilium/gateway-controller   True       2m14s
NAME                              READY   STATUS    RESTARTS   AGE     IP             NODE   NOMINATED NODE   READINESS GATES
cilium-5v2rw                      1/1     Running   0          2m14s   192.168.2.12   w2     <none>           <none>
cilium-96jrf                      1/1     Running   0          2m14s   192.168.1.11   w1     <none>           <none>
cilium-envoy-9wwks                1/1     Running   0          2m14s   192.168.1.10   cp     <none>           <none>
cilium-envoy-btmgw                1/1     Running   0          2m14s   192.168.1.11   w1     <none>           <none>
cilium-envoy-gz9bf                1/1     Running   0          2m14s   192.168.2.12   w2     <none>           <none>
cilium-operator-db7df8774-llctt   1/1     Running   0          2m14s   192.168.2.12   w2     <none>           <none>
cilium-tqd55                      1/1     Running   0          2m14s   192.168.1.10   cp     <none>           <none>
```

`-o wide` adds each pod's address and node; `grep -E 'cilium|NAME'` keeps the header line and the lines
naming Cilium. The GatewayClass `cilium` names Cilium's controller, `io.cilium/gateway-controller`, and `ACCEPTED True`
means the controller took it. There is one `cilium` agent and one `cilium-envoy` pod per node.

**How.** One Gateway with one HTTP listener, asking for `198.51.100.20`, and a first route.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: {name: shared, namespace: infra}
spec:
  gatewayClassName: cilium
  addresses: [{type: IPAddress, value: 198.51.100.20}]
  infrastructure:
    labels: {pyite.io/edge: gateway}
  listeners:
    - {name: http, protocol: HTTP, port: 80}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: hello, namespace: infra}
spec:
  parentRefs: [{name: shared}]
  hostnames: [hello.example]
  rules: [{backendRefs: [{name: hello, port: 80}]}]
Y
```

| Field | Means |
|---|---|
| `gatewayClassName: cilium` | Cilium's operator handles this Gateway |
| `addresses` | the one address this Gateway asks for |
| `infrastructure.labels` | labels the operator copies onto the Gateway's Service |
| `listeners` | one entry point: plain HTTP on port 80, any host name; `allowedRoutes` is left out, so only routes in `infra` may attach |
| `parentRefs: [{name: shared}]` | the route attaches to Gateway `shared` in its own namespace |
| `hostnames`, `backendRefs` | requests for `hello.example` go to Service `hello`, port 80 |

```show
title: Gateway shared is accepted, but has no address
text: Step through what Cilium's operator does with the new Gateway, and where it stops.
simplifies: The operator's translation into Envoy configuration is one message; the agent and Envoy are left out.
scene:
  type: ladder
  parties: [{chihiro: "Chihiro, kubectl"}, {api: Kubernetes API}, {op: cilium-operator}, {ipam: LB IPAM}]
  from: "gw-edge-lb-address, Task 1; Cilium 1.20 docs, Gateway API addresses and LB IPAM"
simulate:
  - caption: Chihiro applies Gateway shared and HTTPRoute hello in namespace infra.
    send: [{from: chihiro, to: api, label: "apply Gateway, HTTPRoute"}]
  - caption: The operator handles class cilium. It checks the listener, attaches route hello and writes Accepted.
    send: [{from: api, to: op, label: "watch: Gateway shared"}, {from: op, to: api, label: "Accepted, 1 route"}]
  - caption: It creates Service cilium-gateway-shared, type LoadBalancer, carrying the label pyite.io/edge=gateway and asking for 198.51.100.20.
    send: [{from: op, to: api, label: "Service cilium-gateway-shared"}]
  - caption: LB IPAM looks for a pool that selects this Service. There is none, so the Service stays pending and the Gateway has no address.
    send: [{from: api, to: ipam, label: "Service wants 198.51.100.20"}]
    mark: {ipam: {text: "no pool", tone: bad}}
```

**Predict.** Before you look: which column of `kubectl get gateway` will be empty, and what will the
Service's `EXTERNAL-IP` say?

**Task 1.** Create Gateway `shared` and HTTPRoute `hello` as above, then read their state.

```bash on:cp
kubectl -n infra get gateway shared
kubectl -n infra get svc cilium-gateway-shared --show-labels
kubectl -n infra get httproute hello -o jsonpath='{range .status.parents[0].conditions[*]}{.type}={.status} {end}'; echo
```

```text
NAME     CLASS    ADDRESS   PROGRAMMED   AGE
shared   cilium             False        3m42s
NAME                    TYPE           CLUSTER-IP    EXTERNAL-IP   PORT(S)        AGE     LABELS
cilium-gateway-shared   LoadBalancer   10.43.6.117   <pending>     80:30699/TCP   3m43s   gateway.networking.k8s.io/gateway-name=shared,io.cilium.gateway/owning-gateway=shared,pyite.io/edge=gateway
Accepted=True ResolvedRefs=True
```

`--show-labels` adds a `LABELS` column with every label on the Service. `-o jsonpath='{range
.status.parents[0].conditions[*]}…{end}'` prints, for the route's first (and only) parent, each
condition's type and status; `range` repeats what is between it and `{end}` once per condition.

### What happened

The Gateway exists and its route is attached (`Accepted=True`, `ResolvedRefs=True` on the route), but the
`ADDRESS` column is empty and the Service's `EXTERNAL-IP` reads `<pending>`. The Service carries the
label `pyite.io/edge=gateway` you put in `infrastructure.labels`. Nothing in the cluster hands out
LoadBalancer addresses yet: the lab started k3s with its own load balancer, ServiceLB, switched off.

Nothing here is an error. The Gateway API has no opinion on where addresses come from, and
Kubernetes has none either: a LoadBalancer Service is a request, and it waits until something in the
cluster answers it. On a cloud
provider's cluster, the provider would answer it.

```quiz
question: "Gateway shared is accepted, yet has no address. What is missing?"
choices:
  - text: "A route; a Gateway gets its address only when a route attaches"
    why: "Route hello is attached already; addresses don't depend on routes."
  - text: "Something that gives LoadBalancer Services an address; here, a CiliumLoadBalancerIPPool that selects the Gateway's Service"
    correct: true
    why: "Cilium's operator made the LoadBalancer Service; LB IPAM assigns its address only from a pool that selects it."
  - text: "Envoy on cp, which must start before any Gateway gets an address"
    why: "Envoy already runs on every node; the address comes from LB IPAM."
```

## Part 2 — LB IPAM hands out the address

**Why.** Give Gateways their own range, 198.51.100.16 to .31, and make sure no application team can
take an address from it by labeling its own Service.

**How.** One pool, selecting Services in `infra` that also carry the Gateway's label.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata: {name: gateways}
spec:
  blocks: [{start: 198.51.100.16, stop: 198.51.100.31}]
  serviceSelector:
    matchLabels: {io.kubernetes.service.namespace: infra, pyite.io/edge: gateway}
Y
```

| Field | Means |
|---|---|
| `blocks` | the addresses the pool may hand out; a `start`/`stop` range, or a `cidr` |
| `io.kubernetes.service.namespace: infra` | not a label: LB IPAM matches it against the Service's namespace |
| `pyite.io/edge: gateway` | the label the Gateway's `infrastructure` copies onto its Service |

Both entries must match, so a team that labels its own Service `pyite.io/edge=gateway` in `shop` still
gets nothing from this pool.

```show
title: LB IPAM picks a pool and an address
text: Step through how LB IPAM decides which pool serves the Gateway's Service, and which address it gets.
simplifies: One pool and one Service; a Service in shop with the same label stands for any team's attempt.
scene:
  type: table
  from: "gw-edge-lb-address, Task 2; Cilium 1.20 docs, LB IPAM service selectors and security considerations"
tables:
  Pool gateways:
    columns: [selector, value]
    rows:
      - [namespace, infra]
      - [label, "pyite.io/edge=gateway"]
      - [block, "198.51.100.16 - .31"]
  Services:
    columns: [service, namespace, EXTERNAL-IP]
    rows:
      - [cilium-gateway-shared, infra, "<pending>"]
simulate:
  - caption: The pool appears. LB IPAM rechecks every pending Service against its selector.
    mark: {Pool gateways: {namespace: info, label: info}}
  - caption: cilium-gateway-shared is in infra and carries the label, so both entries match. It asked for 198.51.100.20, which is inside the block, so it gets exactly that address.
    tables: {Services: {set: [[cilium-gateway-shared, infra, 198.51.100.20]]}}
    mark: {Pool gateways: {namespace: ok, label: ok}}
  - caption: Had a team's Service in shop copied the label, the namespace entry would not match, and it would stay pending. A label alone is no boundary between teams.
    tables: {Services: {set: [["(a team's Service)", shop, "<pending>"]]}}
    mark: {Pool gateways: {namespace: bad}}
```

**Predict.** Once the pool exists, will the Gateway's address be `198.51.100.16`, the first in the block,
or `198.51.100.20`?

**Task 2.** Create pool `gateways`, then read the pool, the Service and the Gateway.

```bash on:cp
kubectl get ciliumloadbalancerippool gateways
kubectl -n infra get svc cilium-gateway-shared
kubectl -n infra get gateway shared
```

```text
NAME       DISABLED   CONFLICTING   IPS AVAILABLE   AGE
gateways   false      False         15              3m46s
NAME                    TYPE           CLUSTER-IP    EXTERNAL-IP     PORT(S)        AGE
cilium-gateway-shared   LoadBalancer   10.43.6.117   198.51.100.20   80:30699/TCP   7m54s
NAME     CLASS    ADDRESS         PROGRAMMED   AGE
shared   cilium   198.51.100.20   True         7m55s
```

### What happened

The pool reports how many addresses it has left; the Service's `EXTERNAL-IP` and the Gateway's `ADDRESS`
now both read `198.51.100.20`, the address the Gateway asked for, and `PROGRAMMED` is `True`.
Try it from `client`, and nothing answers yet:

```bash on:client
curl -s -m3 -H 'Host: hello.example' http://198.51.100.20/ || echo "no answer"
```

```text
no answer
```

`-H 'Host: hello.example'` sends the host name the route matches, as a browser would after looking the
name up; `-m3` gives up after three seconds. The fabric has no route to `198.51.100.20`: leaf2 sends it
to the spine, and the spine has nowhere to send it.

Assigning and announcing are separate steps, and this moment shows it: every object in the cluster
looks healthy, and the site is unreachable. The cluster can only vouch for its own half. The
condition says that the configuration went to the proxy, not that a router somewhere knows the way.

```quiz
question: "A team in namespace shop adds the label pyite.io/edge=gateway to its own LoadBalancer Service. What happens?"
choices:
  - text: "It gets the next address from pool gateways"
    why: "The pool also requires the namespace infra, which the shop team's Service is not in."
  - text: "It stays pending: pool gateways requires namespace infra as well as the label"
    correct: true
    why: "io.kubernetes.service.namespace matches the Service's namespace, which a team cannot change for its own Service."
  - text: "Cilium deletes the Service"
    why: "LB IPAM never deletes Services; an unmatched Service just waits for a pool."
```

## Part 3 — Announcing it: Cilium's BGP control plane

**Why.** The leaves already expect the nodes: each has a peer group `K8S` for its rack's nodes in AS
64512, accepting only `/32`s from `198.51.100.0/24`. Those sessions wait in `Active` because nothing on
the nodes speaks BGP yet.

```bash on:leaf1
show bgp ipv4 unicast summary
```

`show bgp ipv4 unicast summary` lists leaf1's BGP neighbors for IPv4 (Internet Protocol version 4)
unicast routes: each one's AS, messages, how long it has been up, and its state or the number of
prefixes it sent.

```text
BGP router identifier 10.255.0.11, local AS number 65101 VRF default vrf-id 0
BGP table version 6
RIB entries 11, using 1408 bytes of memory
Peers 3, using 50 KiB of memory
Peer groups 1, using 64 bytes of memory

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
192.168.1.10    4      64512         0         0        0    0    0    never       Active        0 N/A
192.168.1.11    4      64512         0         0        0    0    0    never       Active        0 N/A
10.0.1.1        4      65001        20        20        6    0    0 00:13:44            4        6 N/A

Total number of neighbors 3
```

**How.** One `CiliumBGPClusterConfig` per rack (each rack peers with its own leaf), one shared peer
configuration, and one advertisement.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack1}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack1}}
  bgpInstances:
    - name: as64512
      localASN: 64512
      peers:
        - {name: leaf1, peerASN: 65101, peerAddress: 192.168.1.1, peerConfigRef: {name: leaf}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack2}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack2}}
  bgpInstances:
    - name: as64512
      localASN: 64512
      peers:
        - {name: leaf2, peerASN: 65102, peerAddress: 192.168.2.1, peerConfigRef: {name: leaf}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPPeerConfig
metadata: {name: leaf}
spec:
  families:
    - afi: ipv4
      safi: unicast
      advertisements: {matchLabels: {advertise: gateway}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPAdvertisement
metadata: {name: gateway-vips, labels: {advertise: gateway}}
spec:
  advertisements:
    - advertisementType: Service
      service: {addresses: [LoadBalancerIP]}
      selector: {matchLabels: {pyite.io/edge: gateway}}
Y
```

| Field | Means |
|---|---|
| `nodeSelector` on `topology.kubernetes.io/zone` | the lab labeled cp and w1 `rack1`, w2 `rack2` |
| `localASN: 64512`, `peerASN`, `peerAddress` | the nodes' AS, and the leaf's AS and address on the rack's network |
| `peerConfigRef: {name: leaf}` | session settings from the `CiliumBGPPeerConfig` named `leaf` |
| `afi: ipv4`, `safi: unicast` | the address family: IPv4 unicast routes |
| `advertisements: {matchLabels: …}` | send the `CiliumBGPAdvertisement`s labeled `advertise: gateway` |
| `advertisementType: Service`, `addresses: [LoadBalancerIP]` | announce Services' LoadBalancer addresses, for Services labeled `pyite.io/edge=gateway` |

```show
title: Three nodes announce the Gateway's /32
text: Step through the BGP sessions coming up and the UPDATE each node sends for 198.51.100.20.
simplifies: OPEN and KEEPALIVE messages are left out, and each node's UPDATE is one arrow; the leaves' own routes to the spine are not shown.
simulate:
  - caption: The cluster configs start a BGP speaker on each node. cp and w1 open sessions to leaf1, w2 to leaf2; the leaves' peer group K8S accepts them.
    send:
      - {path: [cp, leaf1], label: "BGP · OPEN", color: "#1c7ed6"}
      - {path: [w1, leaf1], label: "BGP · OPEN", color: "#1c7ed6", at: 0.3}
      - {path: [w2, leaf2], label: "BGP · OPEN", color: "#1c7ed6", at: 0.6}
  - caption: "Each node announces 198.51.100.20/32 with itself as next hop. leaf1's route-map K8S-IN accepts it: a /32 inside 198.51.100.0/24."
    send:
      - {path: [cp, leaf1], label: "UPDATE 198.51.100.20/32", color: "#2b8a3e"}
      - {path: [w1, leaf1], label: "UPDATE 198.51.100.20/32", color: "#2b8a3e", at: 0.3}
      - {path: [w2, leaf2], label: "UPDATE 198.51.100.20/32", color: "#2b8a3e", at: 0.6}
    ports:
      leaf1:eth2: {text: "ECMP · cp, w1", tone: ok}
      leaf2:eth2: {text: "via w2", tone: ok}
  - caption: The leaves pass the /32 on to spine1, which hears it from both and spreads flows over the two leaves.
    send:
      - {path: [leaf1, spine1], label: "UPDATE /32", color: "#2b8a3e"}
      - {path: [leaf2, spine1], label: "UPDATE /32", color: "#2b8a3e", at: 0.4}
    ports:
      spine1:eth1: {text: "ECMP", tone: ok}
  - caption: client's request for 198.51.100.20 goes to leaf2, its gateway. leaf2's own route from w2 is the shortest, so it lands on w2, and w2's Envoy answers for the Gateway.
    send:
      - {path: [client, leaf2, w2], label: "HTTP · hello.example", color: "#e8590c"}
    ports:
      w2:eth1: {text: "Envoy :80", tone: info}
```

**Predict.** How many next hops will leaf1 show for `198.51.100.20/32`, and how many will leaf2?

**Task 3.** Apply the BGP resources, then read the sessions from both ends and fetch `hello.example`.

```bash on:cp
cilium bgp peers
```

```text
Node   Local AS   Peer AS   Peer Address   Session State   Uptime   Family         Received   Advertised
cp     64512      65101     192.168.1.1    established     3m39s    ipv4/unicast   7          1
w1     64512      65101     192.168.1.1    established     3m41s    ipv4/unicast   7          1
w2     64512      65102     192.168.2.1    established     3m39s    ipv4/unicast   7          1
```

`cilium bgp peers` is the Cilium command-line tool asking every node's agent for its sessions: one line
per session, with how many routes each side sent.

```bash on:leaf1
show ip route 198.51.100.20/32
```

```text
Routing entry for 198.51.100.20/32
  Known via "bgp", distance 20, metric 0, best
  Last update 00:03:56 ago
  * 192.168.1.10, via br0, weight 1
  * 192.168.1.11, via br0, weight 1
```

```bash on:spine1
show ip route 198.51.100.0/24 longer-prefixes
```

`longer-prefixes` shows every route inside `198.51.100.0/24`, here the Gateways' `/32`s, instead of a
route for the `/24` itself.

```text
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF default:
B>* 198.51.100.20/32 [20/0] via 10.0.1.0, eth1, weight 1, 00:04:14
  *                         via 10.0.2.0, eth2, weight 1, 00:04:14
```

```bash on:client
curl -s -m3 -H 'Host: hello.example' http://198.51.100.20/
```

```text
{
 "path": "/",
 "host": "hello.example",
 "method": "GET",
 "proto": "HTTP/1.1",
 "headers": {
  "Accept": [
   "*/*"
  ],
  "User-Agent": [
   "curl/8.14.1"
  ],
  "X-Envoy-Internal": [
   "true"
  ],
  "X-Forwarded-For": [
   "192.168.20.100"
  ],
  "X-Forwarded-Proto": [
   "http"
  ],
  "X-Request-Id": [
   "5baa120e-adb9-4cf2-9547-3c61041baeee"
  ]
 },
 "httpPort": "3000",
 "namespace": "infra",
 "ingress": "",
 "service": "hello",
 "pod": "hello-7cf478fd4f-vb8s2"
}
```

### What happened

Each node has one session, `established`, to its own leaf. leaf1 learned `198.51.100.20/32` from both
rack 1 nodes and installed both next hops, `192.168.1.10` and `192.168.1.11`; leaf2 learned it from w2
alone. spine1 has it twice, through each leaf. `client`'s request now gets the echo server's JSON:
`"host": "hello.example"`, `"namespace": "infra"`, and a `"pod"` name starting `hello-`.

Every node announces the address, not only the one where `hello` runs: every node has an Envoy that
serves the Gateway, so the fabric may deliver the packet to any of them.

```quiz
question: "w2 has no hello pod, yet leaf2 sends the client's request to w2. Why does that work?"
choices:
  - text: "leaf2 rewrites the destination to hello's pod address"
    why: "The leaves only route on the /32; they know nothing of pods."
  - text: "w2's Envoy serves the Gateway, so it takes the request and forwards it to a hello pod wherever it runs"
    correct: true
    why: "Envoy runs on every node and every node announces the address; Envoy then picks a backend endpoint, here hello's pod in the cluster's pod network."
  - text: "It works only because hello happens to run on w2"
    why: "Run kubectl -n infra get pods -o wide: the answer doesn't depend on where hello runs."
```

## Part 4 — Without BGP: an address answered over L2

**Why.** Many on-premises networks have no BGP between the servers and the top-of-rack switch: the
servers' network is one layer 2 (L2) segment, and the router on it simply asks, with the Address
Resolution Protocol (ARP), which machine has an address. The reports team wants `hello` reachable on
an address from rack 1's own local area network (LAN), `192.168.1.200`, without BGP. Cilium's *L2 announcements* do this:
one node answers ARP for the address, as if it were configured on its interface.

**How it works.** For each Service a `CiliumL2AnnouncementPolicy` selects, the agents on the candidate
nodes race for a Kubernetes *Lease* (an object one holder renews to keep, so others know who has it),
named `cilium-l2announce-<namespace>.<service>`.

The first node to claim it answers ARP for the address
on the chosen interfaces; the others stay quiet. If the holder stops renewing, the lease runs out
(15 seconds by default) and another candidate takes it, then sends a *gratuitous ARP*, an unrequested
"this address is at my hardware address" message, so the router updates its table. Cilium's
documentation puts the failover at 10 to 20 seconds with the default timers.

This lab turned the
feature on at install (`--set l2announcements.enabled=true`); it needs the kube-proxy replacement and
the interface in `devices`, both already set.

**Why only one node can answer.** ARP turns an IP address into a 48-bit Ethernet address, the hardware address. A host
keeps one hardware address for each IP address, the latest reply it saw, so if two nodes answered,
the router would simply believe whichever spoke last. Cilium therefore holds an election for every
Service.

It uses Kubernetes leases, the same mechanism that keeps one copy of a control plane
component active at a time ([Kubernetes:
Leases](https://kubernetes.io/docs/concepts/architecture/leases/)). Different Services can have
different winners, but the first node to ask gets the lease, so the spread may be uneven.

<details class="deeper"><summary>Going deeper: where ARP comes from</summary>

ARP was written by David C. Plummer in 1982 to turn a protocol
address into a 48-bit Ethernet address ([Request for Comments (RFC) 826](https://www.rfc-editor.org/rfc/rfc826.html)).

</details>

**When it is the right tool.** Cilium's documentation aims it at networks without BGP, such as
offices and campuses, and marks it as a beta feature. Its advantage over opening a port on every
node is that each Service has an address of its own, which moves to another node on failure, instead
of a node's address that dies with the node ([Cilium: L2
announcements](https://docs.cilium.io/en/v1.20/network/l2-announcements/)). One caution: some
devices ignore unrequested ARP messages, because attackers use them too, and those notice the move
only when their own entry expires.

**How.** A second pool, from rack 1's LAN, a LoadBalancer Service for `hello` with its own label, and a
policy that lets only rack 1's nodes answer, on `eth1`.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata: {name: rack1-lan}
spec:
  blocks: [{start: 192.168.1.200, stop: 192.168.1.207}]
  serviceSelector:
    matchLabels: {io.kubernetes.service.namespace: infra, pyite.io/edge: lan}
---
apiVersion: v1
kind: Service
metadata: {name: hello-lan, namespace: infra, labels: {pyite.io/edge: lan}}
spec:
  type: LoadBalancer
  selector: {app: hello}
  ports: [{name: http, port: 80, targetPort: 3000}]
---
apiVersion: cilium.io/v2alpha1
kind: CiliumL2AnnouncementPolicy
metadata: {name: rack1-lan}
spec:
  serviceSelector: {matchLabels: {pyite.io/edge: lan}}
  nodeSelector:
    matchExpressions:
      - {key: topology.kubernetes.io/zone, operator: In, values: [rack1]}
      - {key: pyite.io/l2-drain, operator: DoesNotExist}
  interfaces: ["^eth1$"]
  loadBalancerIPs: true
Y
```

| Field | Means |
|---|---|
| pool `rack1-lan`, `192.168.1.200` to `.207` | addresses on rack 1's LAN, unused by any machine there, for Services in `infra` labeled `pyite.io/edge=lan` |
| Service `hello-lan`, `type: LoadBalancer` | a second way in to the same `hello` pods; no Gateway this time, so port 80 goes straight to the pods' port 3000 |
| `nodeSelector` | candidates: nodes in `rack1` (cp and w1) that don't carry the label `pyite.io/l2-drain`; w2 is on another segment, where an ARP answer would reach nobody who asks |
| `interfaces: ["^eth1$"]` | answer ARP only on `eth1`, a Go regular expression; Cilium's documentation warns this is not a security feature |
| `loadBalancerIPs: true` | announce the Service's LoadBalancer address (`status.loadBalancer.ingress`) |

The Gateway's address stays on BGP: advertisement `gateway-vips` selects only `pyite.io/edge=gateway`,
and pool `gateways` hands out nothing to `hello-lan`.

```show
title: Who answers ARP for 192.168.1.200
text: Step through client's first request to 192.168.1.200 and the ARP exchange it causes on rack 1's LAN.
simplifies: The lease race is one step; w1 is the holder from one run, and yours may be cp.
simulate:
  - caption: "client sends to 192.168.1.200. leaf2 and spine1 route it by the /24 that leaf1 announces: only leaf1 has the LAN."
    send:
      - {path: [client, leaf2, spine1, leaf1], label: "to 192.168.1.200", color: "#1c7ed6"}
  - caption: "leaf1 has 192.168.1.0/24 on br0 but no hardware address for .200, so it broadcasts an ARP request: who has 192.168.1.200?"
    send:
      - {path: [leaf1, cp], label: "ARP who-has .200", color: "#868e96"}
      - {path: [leaf1, w1], label: "ARP who-has .200", color: "#868e96", at: 0}
  - caption: Only the lease holder answers, with its eth1 hardware address. The other rack 1 node holds no lease and stays quiet.
    send:
      - {path: [w1, leaf1], label: "ARP reply: .200 is at w1", color: "#2b8a3e"}
    ports:
      w1:eth1: {text: "lease holder", tone: ok}
      cp:eth1: {text: "candidate", tone: info}
  - caption: Every packet for .200 now goes to that one node, which balances across the hello pods like any Service address.
    send:
      - {path: [client, leaf2, spine1, leaf1, w1], label: "HTTP to .200", color: "#e8590c"}
```

**Predict.** How many next hops will spine1 have for `192.168.1.200`, compared with the Gateway's
`198.51.100.20`? Which node will leaf1's ARP table name?

**Task 4.** Apply the pool, the Service and the policy, then fetch `hello` from `client` at the new
address, and find out which node answers.

```bash on:client
curl -s -m3 http://192.168.1.200/ | grep -E '"(namespace|pod)"'
```

```bash on:cp
kubectl -n infra get svc hello-lan
kubectl -n kube-system get lease cilium-l2announce-infra.hello-lan -o jsonpath='{.spec.holderIdentity}{"\n"}'
```

```bash on:leaf1
ip neigh show 192.168.1.200
ip neigh show 192.168.1.10
ip neigh show 192.168.1.11
```

For example, from one run (`client`, then `cp`, `leaf1` and `spine1`):

```text
 "namespace": "infra",
 "pod": "hello-7cf478fd4f-ntf96"
NAME        TYPE           CLUSTER-IP     EXTERNAL-IP     PORT(S)        AGE
hello-lan   LoadBalancer   10.43.33.104   192.168.1.200   80:30140/TCP   7m10s
w1
192.168.1.200 dev br0 lladdr aa:c1:ab:f5:76:c3 REACHABLE
192.168.1.10 dev br0 lladdr aa:c1:ab:e7:43:69 REACHABLE
192.168.1.11 dev br0 lladdr aa:c1:ab:f5:76:c3 STALE
Routing entry for 192.168.1.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:11:35 ago
  * 10.0.1.0, via eth1, weight 1
```

The lease's name joins namespace and Service with a dot, `cilium-l2announce-infra.hello-lan`, as
`kubectl -n kube-system get lease` lists it.

| Command | Shows |
|---|---|
| `get lease … -o jsonpath='{.spec.holderIdentity}'` | the name of the node that holds the lease, so answers ARP |
| `ip neigh show <address>` on leaf1 | leaf1's ARP entry: the hardware address (`lladdr`) it sends that address's packets to, and the entry's state |

`ip neigh` is a Linux command, so on leaf1 it runs in the shell, not in `vtysh`.

### What happened

`hello-lan` got `192.168.1.200` from pool `rack1-lan`, and `client` reaches `hello` through it. The
lease names one node, w1 in this run, and leaf1's ARP entry for `.200` carries the same hardware address
as w1's own entry, `192.168.1.11` (`aa:c1:ab:f5:76:c3`): leaf1 believes `.200` is w1. spine1 has a single
route, leaf1's `192.168.1.0/24`: the fabric knows nothing about `.200` itself, only the LAN it is on.

Compare it with Part 3:

| | BGP (Gateway `198.51.100.20`) | L2 announcement (`hello-lan`, `192.168.1.200`) |
|---|---|---|
| Who tells the network | every selected node, a `/32` route to its leaf | one node, by answering ARP |
| Reachable from | anywhere the route spreads | the routed LAN's segment, and through its router |
| Traffic spread | ECMP over every node that announces | all through the lease holder; no balancing before the cluster |
| A node fails | its BGP session drops and the leaf removes that next hop | the lease runs out, another node takes it and sends gratuitous ARP; 10 to 20 seconds by default |
| Needs | BGP on the switch or router | nothing on the switch; the address must be in the segment's subnet |
| `externalTrafficPolicy: Local` | works (only nodes with pods announce) | not supported |

```quiz
question: "A cluster's nodes sit on one virtual LAN (VLAN) behind a router with no BGP. Why does Cilium's L2 announcement still send all of a Service's traffic through one node?"
choices:
  - text: "The router learns one hardware address per IP address from ARP, so only one node can be the address at a time; the lease decides which"
    correct: true
    why: "ARP maps an address to one hardware address; Cilium's documentation says one node receives all ARP requests for an address, with no load balancing before the cluster."
  - text: "Cilium limits L2 announcements to the control plane node"
    why: "Any node the policy's nodeSelector picks can win the lease; here cp or w1."
  - text: "Because ECMP needs at least three nodes"
    why: "ECMP is a routing feature; with ARP there is no route per node to spread over."
```

**Why, again.** The lease holder needs maintenance. Take it out of the candidates and watch the
address move.

**How.** The policy's `nodeSelector` excludes nodes with the label `pyite.io/l2-drain`. Label the
holder; it is no longer a candidate and gives up the lease, and the other rack 1 node takes it on its
next try.

```bash on:cp
h=$(kubectl -n kube-system get lease cilium-l2announce-infra.hello-lan -o jsonpath='{.spec.holderIdentity}')
kubectl label node "$h" pyite.io/l2-drain=true
for i in $(seq 1 15); do
  echo "$(date +%T) $(kubectl -n kube-system get lease cilium-l2announce-infra.hello-lan -o jsonpath='{.spec.holderIdentity}')"
  sleep 2
done
```

`$h` holds the current holder's name; `kubectl label node` adds the label to it; the loop prints the
time and the holder every 2 seconds for half a minute.

```show
title: The lease moves, and ARP follows
text: Step through a planned failover of 192.168.1.200 from one rack 1 node to the other.
simplifies: The old and new holders follow the Task 5 run below (cp to w1); a drained node gives the lease up at once, while a failed one would make the others wait for it to expire.
simulate:
  - caption: The holder, cp, gets the label pyite.io/l2-drain and leaves the policy's candidates. It stops answering ARP for .200 and gives up the lease.
    ports:
      cp:eth1: {text: "drained", tone: warn}
      w1:eth1: {text: "candidate", tone: info}
  - caption: w1 claims the free lease on its next try, a few seconds later, and announces .200 with a gratuitous ARP on eth1.
    send:
      - {path: [w1, leaf1], label: "gratuitous ARP: .200 is at w1", color: "#2b8a3e"}
    ports:
      cp:eth1: null
      w1:eth1: {text: "lease holder", tone: ok}
  - caption: leaf1's entry for .200 now names w1's hardware address, and new packets for .200 go to w1. Connections that were open through the old holder are cut.
    send:
      - {path: [client, leaf2, spine1, leaf1, w1], label: "HTTP to .200", color: "#e8590c"}
```

**Predict.** Will `client` lose any requests during the move? Will the drained node ever get the lease
back while it has the label?

**Task 5.** Drain the lease holder with the label, watch the lease move, then fetch `hello` from `client`
again and read leaf1's ARP entry.

```bash on:leaf1
ip neigh show 192.168.1.200
```

Compare the `lladdr` for `.200` with the entries for `192.168.1.10` (cp) and `192.168.1.11` (w1), as in
Task 4. For example, from one run in which cp held the lease (the holder before, the drain, `client`,
then leaf1's entries):

```text
192.168.1.200 dev br0 lladdr aa:c1:ab:7d:66:08 STALE
192.168.1.10 dev br0 lladdr aa:c1:ab:7d:66:08 REACHABLE
192.168.1.11 dev br0 lladdr aa:c1:ab:a1:8a:5d REACHABLE
node/cp labeled
01:36:45
01:36:48 w1
01:36:50 w1
…
01:37:18 w1
 "namespace": "infra",
 "pod": "hello-7cf478fd4f-jncpp"
192.168.1.200 dev br0 lladdr aa:c1:ab:a1:8a:5d REACHABLE
192.168.1.10 dev br0 lladdr aa:c1:ab:7d:66:08 REACHABLE
192.168.1.11 dev br0 lladdr aa:c1:ab:a1:8a:5d REACHABLE
```

### What happened

The holder changed from cp to w1 within about 3 seconds of the label. For one read it was empty: the
drained node gave the lease up at once instead of letting it run out, and w1 claimed it on its next
try. A node that fails can't give anything up, so then the lease has to expire first, the 10 to 20
seconds Cilium's documentation gives.

leaf1's entry for `.200` now carries the new holder's hardware address, and `client` gets
`hello` again. A BGP failure is different: the routes are already there from every node, so the leaf
only drops one next hop, and flows on the other nodes never notice.

```quiz
question: "During the move, for how long can new connections to 192.168.1.200 fail?"
choices:
  - text: "Until another node holds the lease and leaf1 has its gratuitous ARP: seconds when the holder is drained, up to 10 to 20 seconds with Cilium's defaults when it fails"
    correct: true
    why: "A drained node gives the lease up at once; a failed one can't, so the lease must expire before another node answers."
  - text: "Never: the other node already answers ARP for it"
    why: "Only the lease holder answers; the other candidates stay quiet until they win the lease."
  - text: "Only one packet, because ARP is instant"
    why: "ARP is quick, but the lease is the slow part."
```

## Part 5 — Compared with Traefik and MetalLB

**Why.** `platform-kubernetes-ingress` ran a Gateway on Traefik, with its address from MetalLB. Both are
implementations of the same API, and they differ in where the proxy runs and where the address comes from.

In that lab, from one run, Traefik's Gateway read like this, quoted from its workbook:

```text
NAME                                   CLASS     ADDRESS   PROGRAMMED   AGE
gateway.gateway.networking.k8s.io/gw   traefik             True         2s
```

| | Traefik (`platform-kubernetes-ingress`) | Cilium (this lab) |
|---|---|---|
| Proxy | one Traefik pod, on w1 | Envoy on every node (`cilium-envoy`) |
| Serves | Ingress and Gateway API from one process | Gateway API (and Cilium's own Ingress support) |
| Address | MetalLB's `198.51.100.11` on Service `traefik`; the Gateway's `ADDRESS` stays empty | LB IPAM's `198.51.100.20` on Service `cilium-gateway-shared`, also in the Gateway's status |
| One address per | Traefik installation | Gateway |
| Into the fabric | MetalLB's BGP, each node to its leaf | Cilium's BGP, each node to its leaf |
| Packet from client | to a node, then through kube-proxy to Traefik's pod on w1 | to a node, whose own Envoy answers |

```show
title: Two ways to the same pod
text: Step through a request from client in each lab, from the leaf to the backend pod.
simplifies: One request each; the Traefik path is the platform lab's, drawn on this topology, and nothing of Traefik runs here.
simulate:
  - caption: "Traefik: leaf2 sends the request to w2, which has no Traefik pod. kube-proxy forwards it across the fabric to Traefik's single pod on w1."
    send:
      - {path: [client, leaf2, w2], label: "HTTP to .11", color: "#868e96"}
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "to Traefik's pod", color: "#868e96", at: 0.5}
    ports:
      w1:eth1: {text: "Traefik", tone: info}
  - caption: "Cilium: leaf2 sends the request to w2, and w2's own Envoy takes it. Only the hop to the backend pod may cross the fabric."
    send:
      - {path: [client, leaf2, w2], label: "HTTP to .20", color: "#e8590c"}
    ports:
      w1:eth1: null
      w2:eth1: {text: "Envoy", tone: ok}
```

**Predict.** With Cilium, if w2 is switched off, does `client` lose the Gateway?

```bash on:cp
kubectl -n infra get gateway shared
kubectl -n kube-system get pods -l k8s-app=cilium-envoy -o wide
```

`-l k8s-app=cilium-envoy` keeps only the pods with that label, Cilium's Envoy pods.

```text
NAME     CLASS    ADDRESS         PROGRAMMED   AGE
shared   cilium   198.51.100.20   True         13m
NAME                 READY   STATUS    RESTARTS   AGE   IP             NODE   NOMINATED NODE   READINESS GATES
cilium-envoy-5b4z6   1/1     Running   0          17m   192.168.1.11   w1     <none>           <none>
cilium-envoy-hvd67   1/1     Running   0          17m   192.168.1.10   cp     <none>           <none>
cilium-envoy-qzm6b   1/1     Running   0          17m   192.168.2.12   w2     <none>           <none>
```

### What happened

Cilium's Gateway shows its address in `ADDRESS`, because Cilium's controller assigned the Service and
writes the address back; Traefik's showed none. Every node runs an Envoy, so losing w2 ends its BGP
session (once the hold timer runs out, 90 seconds by Cilium's default, if w2 just goes silent), leaf2
withdraws w2's route, and client's requests follow the spine to the rack 1 nodes.

These are consequences of where each proxy runs, not claims from either project. Traefik's proxy is
an ordinary workload behind a Service, so it does not depend on the network plugin. Cilium's Envoy
runs on every node and comes with the network plugin. The routes your teams write are much the
same in either, which is what a shared API is for.

```quiz
question: "What does one Gateway cost in each implementation?"
choices:
  - text: "With Cilium, a LoadBalancer Service and an address per Gateway; with Traefik, one address for the whole installation"
    correct: true
    why: "Cilium's operator creates cilium-gateway-<name> for each Gateway; Traefik's Gateways share its single Service."
  - text: "With Cilium, a new Envoy pod per Gateway"
    why: "Envoy runs once per node and serves every Gateway on it."
  - text: "Nothing in either: Gateways never get addresses"
    why: "Cilium's Gateway shows 198.51.100.20 in its status."
```

## Part 6 — The other direction: an egress gateway

**Why.** Everything so far is traffic coming *in*. Traffic going *out* has a problem of its own: a
firewall outside the cluster that allows by source address can't follow pods, whose addresses change.

Cilium's *egress gateway* routes connections from chosen pods to chosen outside destinations through
chosen nodes, the *gateway nodes*, and masquerades them (rewrites their source) to a fixed address of
that node. Its policy object is `CiliumEgressGatewayPolicy`. Cilium's documentation lists its limits:
it needs BPF masquerading and the kube-proxy replacement, new pods leave with their own address for a
short time until the policy reaches them, and some Cilium features are incompatible with it. It has
nothing to do with the Gateway API, despite the name. This lab doesn't enable it.

```show
title: Egress gateway, in one picture
text: Step through a pod's connection to an outside server through a gateway node.
simplifies: An illustration on this topology; nothing is configured and no traffic runs. The server stands outside the fabric, past spine1.
simulate:
  - caption: A pod on w1 opens a connection to an outside server. A policy selects the pod and the destination, so the agent on w1 sends the packet to the gateway node, w2, instead of out of w1.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "pod → server", color: "#1c7ed6"}
    ports:
      w1:eth1: {text: "pod 10.42.x.x", tone: info}
  - caption: w2 masquerades it to its fixed egress address and sends it on. The firewall sees one known source, whichever node the pod runs on.
    send:
      - {path: [w2, leaf2, spine1], label: "source NAT, egress IP", color: "#2b8a3e"}
    ports:
      w2:eth1: {text: "egress IP", tone: ok}
```

```quiz
question: "What problem does Cilium's egress gateway solve?"
choices:
  - text: "It gives the Gateway API an address"
    why: "That is LB IPAM; the egress gateway is about traffic leaving the cluster."
  - text: "It gives pods' outgoing connections to chosen destinations a fixed, predictable source address, for outside firewalls"
    correct: true
    why: "Cilium's documentation: matching packets leave through gateway nodes, masqueraded with selected, predictable addresses."
  - text: "It speeds up outgoing traffic"
    why: "It adds a hop; its purpose is a fixed source address."
```

## Summary

- A Gateway can be accepted, with its route attached, and still have no address. Kubernetes and the Gateway API both leave addresses to something else in the cluster.
- For each Gateway, Cilium's operator makes a LoadBalancer Service, and LB IPAM gives it an address from a pool that selects it. Your pool matched the namespace as well as the label, because any team can copy a label.
- Assigning an address and announcing it are separate steps. Between them the Gateway was programmed and the client got no answer.
- With BGP, every node announced the Gateway's address as an exact route to its own leaf. Leaf1 installed two next hops, and any node could take a request because each runs an Envoy.
- With L2 announcements, one node holds a lease and answers ARP for the address, so all of a Service's traffic enters through that node.
- Draining the lease holder moved the address in about 3 seconds in the example run. After a failure the lease has to run out first, 10 to 20 seconds with Cilium's defaults.
- Traefik in the platform lab runs as one pod behind one Service with one address. Cilium runs Envoy on every node and gives each Gateway its own Service and address.
- An egress gateway is about traffic that leaves the cluster: it gives chosen pods a fixed source address. It isn't part of the Gateway API.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| LB IPAM | Cilium's address office: it gives LoadBalancer Services addresses from pools you define | Concepts for this lab |
| Pool selector | The part of a pool that says which Services may draw from it | Part 2 — LB IPAM hands out the address |
| Infrastructure labels | Labels on a Gateway that the operator copies onto the Service it makes | Concepts for this lab |
| BGP control plane | Cilium's BGP speaker in each node's agent, which announces Service addresses | Concepts for this lab |
| Equal-cost multipath (ECMP) | A router keeps several equal next hops for one address and spreads flows over them | Concepts for this lab |
| TPROXY | A kernel facility that hands a packet to a local socket without changing its destination address | Concepts for this lab |
| L2 announcement | One node answers ARP for a Service's address on its network segment | Part 4 — Without BGP: an address answered over L2 |
| Lease | A Kubernetes object that one holder renews to keep, so others know who has it | Part 4 — Without BGP: an address answered over L2 |
| Gratuitous ARP | An unrequested message that says which hardware address an IP address is at | Part 4 — Without BGP: an address answered over L2 |
| Egress gateway | Chosen nodes that chosen pods' outgoing connections leave through, with a fixed source address | Part 6 — The other direction: an egress gateway |

## Verify

```console
labctl check gw-edge-lb-address
```

## Security lens

- Whoever can create Services in a namespace can label them. A pool selecting on a label alone hands
  addresses to any team that copies it. Notice it: `kubectl get svc -A -l pyite.io/edge=gateway`. Stop
  it: select on `io.kubernetes.service.namespace` too, as pool `gateways` does.
- Every node announces the Gateway's address. A node that speaks BGP can announce any `/32` in the range,
  and the leaves would believe it. Notice it: `show bgp ipv4 unicast` on each leaf, looking for
  addresses no Gateway has. Stop it: keep the leaves' prefix-list tight and `maximum-prefix` low.
- With L2 announcements, any machine on the segment can answer ARP for `192.168.1.200` too, and leaf1
  would believe the last answer. Notice it: compare leaf1's `ip neigh` entry with the lease holder's
  hardware address. Stop it: protections against ARP spoofing on the switch (such as dynamic ARP
  inspection), and keep untrusted machines off the servers' segment.
- The BGP sessions here have no password. Stop it: an `authSecretRef` in the `CiliumBGPPeerConfig` and
  the same password on the leaf's peer group.

## Further consideration

1. leaf1 spreads flows over cp and w1. What happens to a long-lived connection when w1 restarts, and
   which BGP feature would soften it?
2. Your data center has no BGP at the top of rack. Which Services would you announce over L2, and what
   would you do about all of a Service's traffic entering through one node?
3. Each Gateway costs one address from the pool. When would you give each team its own Gateway, and when
   one shared Gateway?

## Reference

- [Cilium 1.20: Gateway API support](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/): supported resources, prerequisites (kube-proxy replacement, L7 proxy, a LoadBalancer implementation), traffic handed to Envoy with TPROXY, the resource definitions installed first, `gatewayAPI.enabled` (Concepts, Part 1)
- [Cilium 1.20: Gateway API troubleshooting](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/troubleshooting/): Programmed and the address, LoadBalancer Services, class `cilium` (Part 1)
- [Cilium 1.20: LoadBalancer IP address management](https://docs.cilium.io/en/v1.20/network/lb-ipam/): pools, blocks, service selectors, `io.kubernetes.service.namespace`, the security considerations, usually left to a cloud provider, not always available in a private cloud, works with the BGP control plane and L2 announcements (Introduction, Concepts, Part 2, Security lens)
- [Cilium 1.20: BGP control plane configuration](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/): `CiliumBGPClusterConfig`, `CiliumBGPPeerConfig`, `CiliumBGPAdvertisement`, Service advertisements, `cilium bgp peers` (Concepts, Part 3)
- [Cilium 1.20: egress gateway](https://docs.cilium.io/en/v1.20/network/egress-gateway/egress-gateway/): gateway nodes, masquerading with predictable addresses, requirements, the delay for new pods (Part 6)
- [Gateway API: Gateway](https://gateway-api.sigs.k8s.io/reference/api-types/gateway/): listeners, `addresses`, `infrastructure`; infrastructure labels should be applied to every resource created for the Gateway (Concepts, Part 1)
- [Cilium v1.20.6 source, Gateway API translator](https://github.com/cilium/cilium/blob/v1.20.6/operator/pkg/model/translation/gateway-api/translator.go): the `cilium-gateway-` prefix of the Service the operator creates (Concepts, Part 1)
- [Gateway API conformance report v1.6, Cilium v1.20.0](https://github.com/kubernetes-sigs/gateway-api/blob/main/conformance/reports/v1.6/cilium/standard-v1.20.0-default-report.yaml): `GatewayInfrastructurePropagation` and `GatewayStaticAddresses` supported (Concepts)
- [Cilium 1.20: L2 announcements](https://docs.cilium.io/en/v1.20/network/l2-announcements/): `l2announcements.enabled`, kube-proxy replacement and `devices` required, `CiliumL2AnnouncementPolicy` (`serviceSelector`, `nodeSelector`, `interfaces`, `loadBalancerIPs`), one Lease per Service, the lease holder answering ARP, lease timings and failover of 10 to 20 seconds, gratuitous ARP, no load balancing before the cluster, `externalTrafficPolicy: Local` unsupported (Part 4)
- [Cilium 1.20: BGP control plane configuration](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/): hold timer 90 seconds by default (Part 5)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): the Address Resolution Protocol, David C. Plummer, 1982 (Part 4)
- [MetalLB](https://metallb.io/): a load balancer for bare-metal Kubernetes clusters using standard routing protocols; why it exists, LoadBalancer Services left pending outside the supported IaaS platforms (Introduction)
- `platform-kubernetes-ingress` and `platform-kubernetes-bgp-fabric` workbooks: Traefik's Gateway, MetalLB's address and BGP (Part 5)
- [Gateway API: GEP-1867, per-Gateway infrastructure](https://gateway-api.sigs.k8s.io/geps/gep-1867/): why settings on the GatewayClass weren't enough (Concepts)
- [Cilium 1.20: BGP control plane operation](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/): what happens when an agent or a node goes down, graceful restart and its 120-second timer, resilient hashing (Concepts)
- [Kubernetes: Leases](https://kubernetes.io/docs/concepts/architecture/leases/): one active instance at a time (Part 4)
