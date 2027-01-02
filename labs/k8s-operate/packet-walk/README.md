# The packet walk, on two clusters

## Introduction

**Where this lab starts.** `k8sops-reading-method`, the first lesson of this module, gave a cluster network's tickets one order of six questions: the name, policy, the Service and its backends, node routing, the tunnel and its Maximum Transmission Unit (MTU), and connection tracking. Those questions all sit on one path, the path a request takes. This lab walks it, one hop at a time, while everything works.

**The problem it solves.** A walk made while everything works is worth more than it seems, because a fault is a difference, and you can only see a difference if you know what normal was. The day something breaks is a bad day to find out which node a request usually enters.

**Where it came from.** Walking a request hop by hop is older than Kubernetes. Google's book on site reliability engineering recommends looking at what passes between components, in at one side and out at the other, as a way to see whether each one does its part ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). That is what a hop is here.

**Where it's used today.** Both clusters in this lab are built from defaults that ship today. k3s runs flannel as its network plugin, and flannel's default backend is the Virtual Extensible Local Area Network (VXLAN) tunnel ([K3s: basic network options](https://docs.k3s.io/networking/basic-network-options)). Cilium encapsulates by default too, and offers native routing for networks that can route the pod ranges themselves ([Cilium: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)). So both designs in this lab, a tunnel and a fabric that routes the pod ranges, are options the projects themselves document.

**Where this lab fits.** This is the first hands-on lab of the packet walk and troubleshooting module. You follow one request for `store.example` through two clusters built differently, from the front door to the entry node, the proxy, the backend pod, across the racks and back, and write down each hop with the command that proves it. `k8sops-incident` comes next, on the same two clusters.

## Before you start

- `k8sops-reading-method`: the six questions in order (name, policy, Service and EndpointSlice, node routing, encapsulation and Maximum Transmission Unit (MTU), connection tracking) and the tool that answers each on flannel, Calico and Cilium. This lab walks the path those questions sit on, one hop at a time.
- `platform-kubernetes`: k3s's own network (flannel's Virtual Extensible Local Area Network (VXLAN) overlay, kube-proxy), MetalLB announcing a LoadBalancer Internet Protocol (IP) address over the Border Gateway Protocol (BGP), and Traefik as a Gateway. Cluster A here is built the same way.
- `cilium-fabric-install`, `cilium-fabric-routing`, `cilium-fabric-service-lb` and the `k8s-gateway` module: Cilium with kube-proxy replacement, its BGP control plane, its load-balancer IP Address Management (IPAM), and Cilium's support for the Gateway application programming interface (API). Cluster B here is built the same way.

## Scenario

Your company runs its online store on two Kubernetes clusters in the same two racks. They grew up in different teams. Cluster A is k3s with its defaults: flannel's VXLAN overlay, kube-proxy in iptables mode, MetalLB announcing the store's address over BGP, and Traefik as its Gateway. Cluster B was built later with Cilium 1.20.6 and nothing of k3s's network: kube-proxy replacement, native routing with no tunnel, Cilium's BGP control plane announcing both each node's pod range and the Gateway's address, and Cilium's own Gateway API.

Both serve the same shop for the host name `store.example`: a page, a 1 MiB image at `/img/big`, and `/healthz`. In each cluster the shop's one pod runs in rack 1, and the users' Local Area Network (LAN) is behind rack 2's leaf. So every request from a user crosses the fabric twice: once to reach a node of the cluster, and once from that node to the shop pod in the other rack.

Before the platform team writes its runbooks, it wants one thing from you: the walk of one request through each cluster, hop by hop, each hop proved by a command. You write your findings, one `key=value` line each, to `/root/answers/walk` on a-cp for cluster A and on b-cp for cluster B. Most of them change with every deploy (generated names, assigned addresses), so read each one from your own clusters: **Check** compares each line with the live cluster.

Each router is its own Autonomous System (AS), and every IP address below is fixed by the lab. Pod addresses come from each node's pod range, so read them from the cluster.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `spine1` | FRR spine, AS 65001 | `eth1` `10.0.1.1/31` → leaf1, `eth2` `10.0.2.1/31` → leaf2; `lo` `10.255.0.1` | eBGP to both leaves |
| `leaf1` | FRR leaf, rack 1, AS 65101 | `eth1` `10.0.1.0/31` → spine1; `br0` `192.168.1.1/24` (rack 1 LAN over `eth2` a-cp, `eth3` b-cp, `eth4` reg) | peer groups `KA` (cluster A, AS 64512) and `KB` (cluster B, AS 64513) |
| `leaf2` | FRR leaf, rack 2, AS 65102 | `eth1` `10.0.2.0/31` → spine1; `br0` `192.168.2.1/24` (rack 2 LAN over `eth2` a-w, `eth4` b-w); `eth3` `192.168.20.1/24` users' LAN | the same two peer groups |
| `a-cp` | cluster A server, rack 1 | `eth1` `192.168.1.10/24` | pods `10.42.0.0/24`; runs `kubectl` for cluster A |
| `a-w` | cluster A agent, rack 2 | `eth1` `192.168.2.12/24` | pods `10.42.1.0/24`; Traefik runs here |
| `b-cp` | cluster B server, rack 1 | `eth1` `192.168.1.20/24` | pods `10.44.0.0/24`; runs `kubectl`, `cilium` and `hubble` for cluster B |
| `b-w` | cluster B agent, rack 2 | `eth1` `192.168.2.22/24` | pods `10.44.1.0/24` |
| `reg` | lab registry | `eth1` `192.168.1.5/24` | Cilium's images, so cluster B pulls nothing from the internet |
| `client` | a user | `eth1` `192.168.20.100/24` | `curl`, `tcpdump` |

Cluster A's Services use `10.43.0.0/16` and cluster B's `10.45.0.0/16`, so no address in the lab means two things. The front doors are `198.51.100.10` (cluster A) and `198.51.100.20` (cluster B), out of the documentation range `198.51.100.0/24`.

## Concepts for this lab

### Two ways in: a pod behind kube-proxy, or the node's own proxy

In cluster A the Gateway is an ordinary Deployment: Traefik's pod reads the Gateway API objects and proxies the Hypertext Transfer Protocol (HTTP). Its Service is of type LoadBalancer, so it needs an address from outside the cluster (MetalLB gives it one from its pool), and kube-proxy on every node writes netfilter rules that rewrite a packet for that address to the Traefik pod's address. The request can land on any node that announced the address; that node's rules send it on to the Traefik pod, wherever it runs.

In cluster B there is no Gateway pod. Cilium's operator turns each Gateway into a LoadBalancer Service named `cilium-gateway-<gateway>`, and traffic for its address is handed by Cilium's eBPF programs to the Envoy proxy on the node it arrived at, which applies the routes and opens the connection to a backend. So the node the request enters is also the node whose proxy handles it.

Neither design is the advanced version of the other. A proxy that is an ordinary pod can be scaled, moved and upgraded like any application, and a fault in it is a fault in one Deployment. It pays with an extra step: a request may enter at a node that doesn't run it and be sent on.

A proxy on every node spares that step, and in return it is part of every node's own job, so a problem with it is a problem of the platform, on the node where the request happened to enter. When you compare two walks, look for this first: is the next hop chosen by Kubernetes' scheduler or by the fabric's routing?

### Two ways across: a tunnel, or the fabric

Once the proxy has chosen a backend, the packet has to reach the pod in the other rack. flannel's VXLAN backend wraps it: the inner packet, pod address to pod address, travels inside a User Datagram Protocol (UDP) datagram from one node's address to the other's, on port 8472 on Linux. The fabric only ever sees node addresses; it needs no route to `10.42.0.0/16` at all. The cost is the extra headers, 50 bytes per packet over IPv4 (VXLAN's specification, Request for Comments (RFC) 7348), which flannel takes off the pods' MTU.

Cilium's native routing sends the packet as it is, pod address to pod address, and leaves it to the network to know where each pod range lives. Here, Cilium's BGP control plane announces each node's pod range to its leaf, the leaves pass it to the spine, and every router on the way routes by the pod's own address.

The trade is between who has to know and what each packet pays. Cilium's own documentation lists it plainly for its two modes: with encapsulation, the network in between needs no knowledge of the pod ranges, and nodes may sit anywhere as long as they reach each other, but each packet gives up some of its size to headers; with native routing nothing is added, but the network must be able to route the pod ranges ([Cilium: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)).

A useful way to hear it: a tunnel makes the pod network a private matter of the cluster's team, and native routing makes it a shared one. Which is better depends less on speed than on whether the two teams can change the fabric together.

### What a walk records

A walk is a list of claims a reviewer can check: this address, this node, this proxy, this pod, this path, this MTU. Each one comes from the system that decides it, not from a diagram: the leaf's BGP table decides the entry node, the EndpointSlice decides the backends, the capture shows the packet as it crossed. That is the habit the tickets in `k8sops-incident` need.

## Part 1 — The front door

**Why.** A user only ever sees a name and an address. Before you can follow a request, you need to know which address the name stands for and who gave it out: every later hop depends on it.

**How.** On a-cp, `kubectl -n store get gateway gw` shows cluster A's Gateway, and `kubectl -n traefik get svc traefik` shows the Service in front of Traefik with its `EXTERNAL-IP`. `kubectl -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'` prints just the address. On b-cp, `kubectl -n store get gateway gw` shows cluster B's Gateway with its address in the `ADDRESS` column, and `kubectl -n store get svc` shows the Service Cilium's operator made for it. From client, test each with `curl -s -H 'Host: store.example' http://<address>/`.

```text
NAME      TYPE           CLUSTER-IP      EXTERNAL-IP     PORT(S)        AGE
traefik   LoadBalancer   10.43.161.197   198.51.100.10   80:30359/TCP   31s
```

```text
NAME   CLASS    ADDRESS         PROGRAMMED   AGE
gw     cilium   198.51.100.20   True         10s
```

```show
title: Who hands out each front door address
text: Step through how each cluster's Gateway gets an address from outside the cluster.
simplifies: One Gateway per cluster; the controllers' watches and retries are left out.
stage:
  nodes:
    gwa: {at: [40, 40], kind: server, label: "A: Gateway gw"}
    mlb: {at: [40, 240], kind: server, label: "A: MetalLB controller"}
    gwb: {at: [600, 40], kind: server, label: "B: Gateway gw"}
    ipam: {at: [600, 240], kind: server, label: "B: Cilium LB IPAM"}
  links: [gwa-mlb, gwb-ipam]
simulate:
  - caption: "In cluster A, Traefik's pod serves the Gateway, and its Service traefik is of type LoadBalancer. The Service asks for 198.51.100.10 by annotation."
    ports: {gwa:mlb: {text: "asks .10", tone: info}}
  - caption: "MetalLB's controller assigns the address from its pool public, 198.51.100.10 to .19, and writes it in the Service's status."
    send: [{from: mlb, to: gwa, label: "status: 198.51.100.10"}]
    ports: {gwa:mlb: {text: "assigned", tone: ok}}
  - caption: "In cluster B, the Gateway itself asks for 198.51.100.20 in spec.addresses, and carries a label that Cilium copies onto the Service it makes, cilium-gateway-gw."
    ports: {gwb:ipam: {text: "asks .20", tone: info}}
  - caption: "Cilium's load-balancer IPAM assigns it from the pool gateways, which only serves Services with that label, and the Gateway's status shows the address."
    send: [{from: ipam, to: gwb, label: "status: 198.51.100.20"}]
    ports: {gwb:ipam: {text: "assigned", tone: ok}}
```

**Predict.** Neither address is on any interface in the lab. What, then, makes a packet for `198.51.100.10` arrive anywhere?

**Task 1.** A LoadBalancer Service is also an ordinary Service with a ClusterIP inside the cluster. For each cluster, find the Service that holds the front door address in its status, and write its ClusterIP to the walk: `cluster_ip=<address>` in `/root/answers/walk` on a-cp for cluster A, and on b-cp for cluster B. For example, `echo cluster_ip=10.0.0.1 >>/root/answers/walk` (with your cluster's address: the one in the output above is from another run).

```quiz
question: "Cluster B's Gateway shows an address, but cluster A's Gateway has none in its own status. Where do you read cluster A's front door address?"
choices:
  - text: "In the status of Traefik's LoadBalancer Service, which MetalLB filled in"
    correct: true
    why: "Cluster A's address belongs to the Service in front of the Traefik pod; MetalLB writes it in that Service's status.loadBalancer."
  - text: "On a-w's eth1"
    why: "The address isn't on any interface; MetalLB in BGP mode only announces it."
  - text: "In the HTTPRoute"
    why: "A route says which host names and paths go to which backends; it carries no address."
```

**Observe.** From client, each address answers with its cluster's page: `shop A` and `shop B`.

**Explain what happened.** Both clusters gave out an address that no machine owns as an interface address. It is a promise in the Kubernetes API; Part 2 is how the fabric learns where to deliver it.

## Part 2 — The entry node

**Why.** An address that no interface carries is reachable only because someone announces a route to it. Which node the request enters decides everything after: which node's rules rewrite it, which node's proxy handles it, how far it then has to travel.

**How.** On leaf2, the user's first router, `show bgp ipv4 unicast 198.51.100.10` lists every path leaf2 has for cluster A's address, with its AS path and next hop, and marks the best one. Do the same for `198.51.100.20`. The next hop is a node address: the table in Scenario names the node. On spine1, the same command shows what the spine heard from both leaves. MetalLB's speakers and Cilium's BGP control plane announce the address from every node they peer from; the leaf picks one path.

```text
BGP routing table entry for 198.51.100.10/32, version 7
Paths: (2 available, best #1, table default)
  Advertised to peers:
  192.168.2.12 192.168.2.22 10.0.2.1
  64512
    192.168.2.12 from 192.168.2.12 (192.168.2.12)
      Origin IGP, valid, external, best (AS Path)
      Last update: Fri Dec 25 03:47:36 2026
  65001 65101 64512
    10.0.2.1 from 10.0.2.1 (10.255.0.1)
      Origin IGP, valid, external
      Last update: Fri Dec 25 03:47:36 2026
```

```text
BGP routing table entry for 198.51.100.20/32, version 9
Paths: (2 available, best #1, table default)
  Advertised to peers:
  192.168.2.12 192.168.2.22 10.0.2.1
  64513
    192.168.2.22 from 192.168.2.22 (192.168.2.22)
      Origin IGP, valid, external, best (AS Path)
      Last update: Fri Dec 25 03:47:56 2026
  65001 65101 64513
    10.0.2.1 from 10.0.2.1 (10.255.0.1)
      Origin IGP, valid, external
      Last update: Fri Dec 25 03:47:56 2026
```

```show
title: Where a LoadBalancer address enters
text: Step through how leaf2 picks the node that a user's request for 198.51.100.10 enters cluster A at.
simplifies: Only cluster A's address; cluster B's .20 is announced the same way by b-cp and b-w with AS 64513.
stage:
  nodes:
    spine1: {at: [320, 20], kind: router, label: "spine1 AS65001"}
    leaf1: {at: [120, 140], kind: router, label: "leaf1 AS65101"}
    leaf2: {at: [520, 140], kind: router, label: "leaf2 AS65102"}
    acp: {at: [120, 280], kind: server, label: "a-cp 192.168.1.10"}
    aw: {at: [520, 280], kind: server, label: "a-w 192.168.2.12"}
    client: {at: [700, 280], kind: host, label: "client"}
  links: [spine1-leaf1, spine1-leaf2, leaf1-acp, leaf2-aw, leaf2-client]
simulate:
  - caption: "MetalLB's speaker on each node has a BGP session with its own leaf, and announces 198.51.100.10 with itself as the next hop."
    send: [{from: acp, to: leaf1, label: "198.51.100.10/32"}, {from: aw, to: leaf2, label: "198.51.100.10/32"}]
  - caption: "The leaves pass what they accepted on to the spine, and the spine passes leaf1's announcement on to leaf2."
    send: [{from: leaf1, to: spine1, label: "path 65101 64512"}, {from: spine1, to: leaf2, label: "path 65001 65101 64512"}]
  - caption: "leaf2 now has two paths. The one from a-w has the shorter AS path, so it is best."
    ports: {leaf2:aw: {text: "best: 64512", tone: ok}, leaf2:spine1: {text: "65001 65101 64512", tone: muted}}
  - caption: "client's request goes to leaf2, its gateway, and leaf2 forwards it straight to a-w on the rack 2 LAN."
    send: [{from: client, to: leaf2, label: "to 198.51.100.10:80"}, {from: leaf2, to: aw, label: "to 198.51.100.10:80"}]
```

**Predict.** If client were in rack 1 instead, behind leaf1, which node of each cluster would its request enter?

**Task 2.** Find each cluster's entry node for a request from client, and then the pod on that node that announced the best path: in cluster A, MetalLB's speaker (`kubectl -n metallb-system get pods -o wide`); in cluster B, the Cilium agent, whose BGP control plane speaks for the node (`kubectl -n kube-system get pods -l k8s-app=cilium -o wide`). Write its name: `entry_speaker=<pod name>` in the walk on a-cp and on b-cp.

```quiz
question: "leaf2 has two paths to 198.51.100.20: one from b-w with AS path 64513, one from spine1 with AS path 65001 65101 64513. Nothing else differs that BGP compares first. Which does it use?"
choices:
  - text: "The path from b-w, because its AS path is shorter"
    correct: true
    why: "With equal weight and local preference and no locally originated route, BGP prefers the shorter AS path."
  - text: "The path from spine1, because spines carry the fabric's traffic"
    why: "BGP has no notion of roles; it compares the paths' attributes."
  - text: "Both, half each"
    why: "Multipath needs paths that are equal in the attributes compared, AS path length included; these aren't."
```

**Observe.** On leaf2, `show ip route 198.51.100.10` and `show ip route 198.51.100.20` each name one next hop on the rack 2 LAN.

**Explain what happened.** The entry node wasn't chosen by Kubernetes at all. Both clusters told the fabric "any of my nodes can take this address", and the fabric's own rules, here the AS path length, picked the node nearest the user. Who wins depends on where the user is.

This is load balancing without a load balancer, and it has the limits that come with that. Where a router has several equally good paths, it picks one per connection from a hash of the packet's addresses and ports, and it keeps no memory of the choice.

MetalLB's documentation names the consequence as the largest drawback of its BGP mode: when a node leaves or joins, the hashes fall differently, and most existing connections can land on a node that has never heard of them and be reset ([MetalLB: BGP mode](https://metallb.io/concepts/bgp/)). New connections work at once. So a planned restart of one node can look, to users, like a short outage of the whole address, and it is worth announcing as one.

## Part 3 — The proxy that takes it

**Why.** The packet has reached a node. Here the clusters part ways: in cluster A, netfilter rules send it on to a pod; in cluster B, eBPF hands it to the node's own proxy. Knowing which one you have tells you where to look when a request is refused.

**How.** For cluster A, on a-w, `iptables -t nat -S KUBE-SERVICES | grep 198.51.100.10` shows the rule that matches the address, and following its target chain leads to a `KUBE-SEP-…` chain with a `DNAT` (a rewrite of the destination address) to the Traefik pod's address. On a-cp, `kubectl -n traefik get pods -o wide` names that pod and its node.

For cluster B, there are no such rules: on b-cp, `kubectl -n kube-system get pods -o wide | grep envoy` lists the Envoy proxies, one per node. Fetch the page from client, then on b-cp use Hubble, Cilium's flow viewer: run `hubble observe --namespace store --last 20` to see the flows to the shop pod, and the node that sent them.

```text
-A KUBE-SERVICES -d 198.51.100.10/32 -p tcp -m comment --comment "traefik/traefik:web loadbalancer IP" -m tcp --dport 80 -j KUBE-EXT-UIRTXPNS5NKAPNTY
```

```text
Dec 25 04:18:22.901: 10.44.1.161:41189 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK, PSH)
Dec 25 04:18:22.901: 10.44.1.161:41189 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK, FIN)
Dec 25 04:18:22.903: 10.44.1.161:41189 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: ACK, FIN)
Dec 25 04:18:22.903: 10.44.1.161:41189 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK)
Dec 25 04:18:22.904: 192.168.20.100:37006 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) http-request FORWARDED (HTTP/1.1 GET http://store.example/)
Dec 25 04:18:22.904: 192.168.20.100:37006 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) http-response FORWARDED (HTTP/1.1 200 24ms (GET http://store.example/))
Dec 25 04:18:22.916: 10.44.1.161:35551 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: SYN)
Dec 25 04:18:22.916: 10.44.1.161:35551 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: SYN, ACK)
Dec 25 04:18:22.916: 10.44.1.161:35551 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: ACK)
Dec 25 04:18:22.917: 10.44.1.161:35551 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: ACK, PSH)
Dec 25 04:18:22.917: 192.168.20.100:37020 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) http-request FORWARDED (HTTP/1.1 GET http://store.example/)
Dec 25 04:18:22.917: 10.44.1.161:35551 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK, PSH)
Dec 25 04:18:22.918: 10.44.1.161:35551 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK, FIN)
Dec 25 04:18:22.919: 10.44.1.161:35551 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: ACK, FIN)
Dec 25 04:18:22.919: 10.44.1.161:35551 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK)
Dec 25 04:18:22.920: 192.168.20.100:37020 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) http-response FORWARDED (HTTP/1.1 200 3ms (GET http://store.example/))
Dec 25 04:18:22.930: 10.44.1.161:42631 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: SYN)
Dec 25 04:18:22.930: 10.44.1.161:42631 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: SYN, ACK)
Dec 25 04:18:22.930: 10.44.1.161:42631 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: ACK)
Dec 25 04:18:22.931: 10.44.1.161:42631 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: ACK, PSH)
Dec 25 04:18:22.931: 192.168.20.100:37030 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) http-request FORWARDED (HTTP/1.1 GET http://store.example/)
Dec 25 04:18:22.933: 10.44.1.161:42631 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK, PSH)
Dec 25 04:18:22.933: 10.44.1.161:42631 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK, FIN)
Dec 25 04:18:22.934: 192.168.20.100:37030 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) http-response FORWARDED (HTTP/1.1 200 5ms (GET http://store.example/))
Dec 25 04:18:22.934: 10.44.1.161:42631 (ingress) -> store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-endpoint FORWARDED (TCP Flags: ACK, FIN)
Dec 25 04:18:22.934: 10.44.1.161:42631 (ingress) <- store/shop-5f4c94885f-zhgcb:80 (ID:58725) to-network FORWARDED (TCP Flags: ACK)
```

```show
title: Two front doors, two kinds of proxy
text: Step through the first hop inside each cluster, from the entry node to the proxy that reads the HTTP request.
simplifies: The TCP handshake is one exchange; the replies are left out.
stage:
  nodes:
    aw: {at: [40, 60], kind: server, label: "a-w: kube-proxy rules"}
    traefik: {at: [40, 240], kind: host, label: "Traefik pod on a-w"}
    bw: {at: [600, 60], kind: server, label: "b-w: Cilium eBPF"}
    envoy: {at: [600, 240], kind: host, label: "Envoy on b-w"}
  links: [aw-traefik, bw-envoy]
simulate:
  - caption: "Cluster A: the request for 198.51.100.10:80 arrives on a-w. kube-proxy's nat rules match the address and rewrite the destination to the Traefik pod's address."
    send: [{from: aw, to: traefik, label: "DNAT to Traefik pod"}]
    ports: {aw:traefik: {text: "KUBE-SEP", tone: info}}
  - caption: "Traefik reads the request's Host header, store.example, matches the HTTPRoute shop, and will open its own connection to a shop pod."
    ports: {aw:traefik: {text: "HTTP route", tone: ok}}
  - caption: "Cluster B: the request for 198.51.100.20:80 arrives on b-w. Cilium's eBPF program finds that the address belongs to a Gateway's Service and hands the connection to the Envoy on this node."
    send: [{from: bw, to: envoy, label: "to local Envoy"}]
    ports: {bw:envoy: {text: "no iptables", tone: info}}
  - caption: "Envoy applies the Gateway's routes, the same HTTPRoute, and will open its own connection to a shop pod."
    ports: {bw:envoy: {text: "HTTP route", tone: ok}}
```

**Predict.** If the Traefik pod were moved to a-cp, what would change for a request that still enters at a-w? And what for cluster B if b-w's Envoy weren't running?

**Task 3.** Write each cluster's proxy to its walk as `gateway=<pod name>`: for cluster A, the pod that takes the request; for cluster B, the `cilium-envoy` pod on the node whose Envoy takes it.

```quiz
question: "In cluster B, `iptables -t nat -S | grep 198.51.100.20` on b-w prints nothing. What does that tell you?"
choices:
  - text: "Nothing is wrong: with kube-proxy replacement, Cilium handles Service addresses in eBPF, not in netfilter rules"
    correct: true
    why: "Cluster B runs no kube-proxy; Cilium's own programs and maps hold its Services."
  - text: "The Gateway has no address"
    why: "The address is in the Gateway's status, and client gets the page; the rules just live elsewhere."
  - text: "The request can't enter at b-w"
    why: "leaf2 sends it to b-w, and Hubble shows the flows; the node's eBPF programs take it."
```

**Observe.** In cluster A, the `DNAT` target is the address of the Traefik pod that `kubectl -n traefik get pods -o wide` shows on a-w. In cluster B, Hubble's flows to the shop pod come from b-w.

**Explain what happened.** Both clusters ended up at an HTTP proxy that matched the same route, but by different machinery. In cluster A, the proxy is a pod, and the rules that reach it are generic Service rules on every node. In cluster B, the proxy is part of the node, so the node a request enters also handles it: there is no second hop to a proxy pod elsewhere.

## Part 4 — The backend pod

**Why.** A proxy picks a backend from the Service's endpoints. When a request reaches the wrong pod, or no pod, the EndpointSlice is where the choice was made.

**How.** In each cluster, `kubectl -n store get endpointslices -l kubernetes.io/service-name=shop -o wide` lists the shop Service's endpoints, and `kubectl -n store get pods -o wide` shows the pod's address and node. In cluster B, `hubble observe --namespace store --to-pod store/<shop pod>` shows the flows reaching it. In cluster A, a capture on a-cp's eth1 while client fetches the page shows the tunnel (Part 5).

Cluster A, on a-cp, for example from one run:

```text
NAME         ADDRESSTYPE   PORTS   ENDPOINTS   AGE
shop-pkcfr   IPv4          80      10.42.0.4   53s
```

Cluster B, on b-cp, from another run:

```text
NAME                    READY   STATUS    RESTARTS   AGE   IP            NODE   NOMINATED NODE   READINESS GATES
shop-5f4c94885f-hl2lw   1/1     Running   0          33s   10.44.0.155   b-cp   <none>           <none>
```

```show
title: From the route to a pod
text: Step through how a Gateway's proxy turns a route's backend into one pod address.
simplifies: One backend with one ready pod; weights, other ports and the serving and terminating conditions are left out.
stage:
  nodes:
    proxy: {at: [40, 140], kind: host, label: "Gateway's proxy"}
    eps: {at: [320, 40], kind: server, label: "EndpointSlice of shop"}
    pod: {at: [600, 140], kind: host, label: "shop pod, rack 1"}
  links: [proxy-eps, proxy-pod]
simulate:
  - caption: "The HTTPRoute's backendRef names the Service shop, port 80. The proxy doesn't send to the Service's ClusterIP: it reads the Service's EndpointSlices."
    ports: {proxy:eps: {text: "watch", tone: info}}
  - caption: "The EndpointSlice lists the ready pods behind the Service by address, kept up to date by Kubernetes as pods come and go."
    send: [{from: eps, to: proxy, label: "shop pod's address :80"}]
  - caption: "The proxy opens a connection to that pod address. From here on, it is an ordinary pod-to-pod packet, which has to cross to rack 1."
    send: [{from: proxy, to: pod, label: "GET / Host: store.example"}]
    ports: {proxy:pod: {text: "pod address", tone: ok}}
```

**Predict.** If the shop Deployment were scaled to zero, what would each proxy have to choose from, and what would the user see?

**Task 4.** Write each cluster's backend pod address to its walk: `backend_ip=<address>` on a-cp and on b-cp.

```quiz
question: "A route's backend is the Service shop. Which address does the Gateway's proxy open its connection to?"
choices:
  - text: "A pod address from the Service's EndpointSlices"
    correct: true
    why: "Gateway implementations such as Traefik and Cilium's Envoy balance across the endpoints themselves."
  - text: "The Service's ClusterIP"
    why: "That would add a second round of Service translation; the proxies read the endpoints instead."
  - text: "The node address of the pod's node"
    why: "The pods have their own addresses, and the proxies send to them."
```

**Observe.** The address in the EndpointSlice is the shop pod's address, inside a-cp's range `10.42.0.0/24` in cluster A and b-cp's range `10.44.0.0/24` in cluster B.

**Explain what happened.** The route named a Service, but the proxy never used the Service's own address: it went straight to a pod, as the EndpointSlice listed it. That pod is in rack 1, and the proxy is in rack 2, so the request has to cross the fabric again.

Going straight to the pods is also what makes the proxy useful. If it sent to the Service's address, the node's own rules would choose the pod afterwards, one choice per connection, and the proxy would never know which one it was. To keep a user on one pod, retry somewhere else or send a tenth of the requests to a new version, it has to do the choosing.

For you as the troubleshooter it means that a Service can fail for one client and work for another: the proxy reads the list of endpoints, other pods go through the node's translation, and each can be wrong while the other is right.

## Part 5 — Across the racks

**Why.** This is the hop where the two designs differ most. A fault here looks the same from the user's side, a page that doesn't load, but the evidence lives in different places: in a tunnel between node addresses, or in the fabric's routing tables.

**How.** For cluster A, capture on spine1's link to leaf2 while client fetches cluster A's page: `tcpdump -nni eth2 udp port 8472`. Each line shows the outer source and destination, node to node. Adding `-v` shows the inner packet too.

For cluster B, ask spine1 how it reaches the shop pod: `show ip route <shop pod address>` names the prefix it matched and its next hop, and `show bgp ipv4 unicast <shop pod address>` shows who announced it. On b-cp, `kubectl get node b-cp -o jsonpath='{.spec.podCIDR}'` shows b-cp's pod range, and `cilium bgp routes advertised ipv4 unicast` lists what each node announces.

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth2, link-type EN10MB (Ethernet), snapshot length 262144 bytes
03:48:37.279126 IP 192.168.2.12.44293 > 192.168.1.10.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP 10.42.1.2.46044 > 10.42.0.4.80: Flags [S], seq 3952503409, win 56460, options [mss 9410,sackOK,TS val 2418925697 ecr 0,nop,wscale 7], length 0
03:48:37.279530 IP 192.168.1.10.43752 > 192.168.2.12.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP 10.42.0.4.80 > 10.42.1.2.46044: Flags [S.], seq 1005911020, ack 3952503410, win 56388, options [mss 9410,sackOK,TS val 1212497455 ecr 2418925697,nop,wscale 7], length 0
03:48:37.279648 IP 192.168.2.12.44293 > 192.168.1.10.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP 10.42.1.2.46044 > 10.42.0.4.80: Flags [.], ack 1, win 442, options [nop,nop,TS val 2418925698 ecr 1212497455], length 0
03:48:37.282209 IP 192.168.2.12.44293 > 192.168.1.10.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP 10.42.1.2.46044 > 10.42.0.4.80: Flags [P.], seq 1:276, ack 1, win 442, options [nop,nop,TS val 2418925701 ecr 1212497455], length 275: HTTP: GET / HTTP/1.1
4 packets captured
12 packets received by filter
0 packets dropped by kernel
```

tcpdump calls each datagram `OTV`: releases before 4.99.6 decode UDP port 8472 as Overlay Transport Virtualization (OTV), an expired Internet-Draft. The bytes are VXLAN: `instance 1` is the VXLAN Network Identifier (VNI) flannel uses, and tcpdump 4.99.6 decodes port 8472 as VXLAN instead (its release notes).

```text
BGP routing table entry for 10.44.0.0/24, version 9
Paths: (1 available, best #1, table default)
  Advertised to peers:
  10.0.1.0 10.0.2.0
  65101 64513
    10.0.1.0 from 10.0.1.0 (10.255.0.11)
      Origin IGP, valid, external, best (First path received)
      Last update: Fri Dec 25 03:47:55 2026
```

```show
title: Two ways to cross the fabric
text: Step through the proxy's packet to the shop pod in rack 1, once inside VXLAN and once routed by its own address.
simplifies: One packet each way; the replies take the same path back.
stage:
  nodes:
    w: {at: [600, 280], kind: server, label: "proxy's node, rack 2"}
    leaf2: {at: [600, 140], kind: router, label: "leaf2"}
    spine1: {at: [320, 20], kind: router, label: "spine1"}
    leaf1: {at: [40, 140], kind: router, label: "leaf1"}
    cp: {at: [40, 280], kind: server, label: "shop pod's node, rack 1"}
  links: [w-leaf2, leaf2-spine1, spine1-leaf1, leaf1-cp]
simulate:
  - caption: "Cluster A: flannel on a-w wraps the pod packet in UDP to a-cp's node address, port 8472. Outer: 192.168.2.12 to 192.168.1.10; inner: Traefik's pod to the shop pod."
    send: [{from: w, to: leaf2, label: "UDP 8472 to 192.168.1.10"}]
    ports: {w:leaf2: {text: "VXLAN", tone: info}}
  - caption: "The fabric routes by the outer header only: leaf2, spine1 and leaf1 each look up 192.168.1.10, the rack 1 LAN. None of them needs a route to 10.42.0.0/16."
    send: [{from: leaf2, to: spine1, label: "to 192.168.1.10"}, {from: spine1, to: leaf1, label: "to 192.168.1.10"}, {from: leaf1, to: cp, label: "to 192.168.1.10"}]
  - caption: "a-cp's kernel unwraps the datagram on its flannel.1 device and delivers the inner packet to the shop pod."
    ports: {leaf1:cp: {text: "unwrapped", tone: ok}}
  - caption: "Cluster B: Envoy on b-w sends straight to the shop pod's address. b-w has no tunnel; its route for 10.44.0.0/16 points at leaf2."
    send: [{from: w, to: leaf2, label: "to the pod address"}]
    ports: {w:leaf2: {text: "native", tone: info}}
  - caption: "Each router looks up the pod address itself. b-cp announced its range 10.44.0.0/24 to leaf1 over BGP, leaf1 passed it to the spine, and the spine to leaf2, so each has a route."
    send: [{from: leaf2, to: spine1, label: "to 10.44.0.x"}, {from: spine1, to: leaf1, label: "to 10.44.0.x"}, {from: leaf1, to: cp, label: "to 10.44.0.x"}]
    ports: {leaf1:cp: {text: "delivered", tone: ok}}
```

**Predict.** If leaf1 stopped accepting pod ranges from b-cp, which cluster would notice, and what would still work?

**Task 5.** For cluster A, find where the tunnel ends. On a-w, `bridge fdb show dev flannel.1` lists flannel's forwarding database: each entry maps the Media Access Control (MAC) address of another node's VXLAN device to that node's address (`dst`), and `ip neigh show dev flannel.1` maps that node's tunnel address to the same MAC. Write the MAC of the entry whose `dst` is a-cp's node address: `vtep_mac=<MAC>` (for example `vtep_mac=02:00:00:00:00:01`); `ip -d link show flannel.1` on a-cp confirms it. For cluster B, write the prefix spine1 matched for the shop pod's address, `fabric_route=<prefix>`.

```quiz
question: "On spine1, `show ip route 10.42.0.0/16 longer-prefixes` shows nothing, yet cluster A's page loads. Why?"
choices:
  - text: "Cluster A's pod packets cross inside VXLAN between node addresses, so the fabric never routes a pod address"
    correct: true
    why: "The outer header carries 192.168.x node addresses; the pod addresses are only in the inner packet."
  - text: "The spine uses a default route"
    why: "spine1 has no default route; it routes the node addresses it learned from the leaves."
  - text: "MetalLB announces the pod ranges"
    why: "MetalLB announces only the LoadBalancer addresses from its pool."
```

```quiz
question: "Cluster B's pods are routed natively. What must the fabric know for a pod in rack 2 to reach a pod in rack 1?"
choices:
  - text: "A route to the rack 1 node's pod range, learned here over BGP from that node"
    correct: true
    why: "With native routing every router on the path routes by the pod's own address, so it needs that range."
  - text: "Only the node addresses, as with VXLAN"
    why: "That is enough for a tunnel; native routing sends the pod's own address into the fabric."
  - text: "The ClusterIP range"
    why: "ClusterIPs are translated on the node before the packet leaves; the fabric sees pod addresses."
```

**Observe.** On spine1, cluster A's traffic shows as UDP to port 8472 between node addresses, and cluster B's pod range has a BGP route with AS path `65101 64513`.

**Explain what happened.** Both clusters crossed the same three routers, but asked them different questions. Cluster A asked only "where is 192.168.1.10?", so the fabric needed nothing new; the pod network lived entirely in the nodes. Cluster B asked "where is 10.44.0.x?", so the fabric itself became part of the pod network, and a filter or a lost BGP session on any router can break it.

The difference decides who gets the call. In cluster A the network team can prove its innocence with one route: if the nodes reach each other and the tunnel's port isn't filtered, the rest is inside the nodes. It also can't help much, since its tools show only node addresses, and a flow between two particular pods is hidden in the crowd.

In cluster B the same team sees every pod by its address and can filter, measure and trace it like any host, and it also owns part of every fault. Agree on that split before an incident; during one it costs time.

## Part 6 — The last hop

**Why.** Two facts finish the walk: which routers looked at the pod's own address, which tells you whose configuration matters for the pods, and the MTU the pod uses, which tells you how big a packet can be before something on the path has to drop or split it.

**How.** For the routers, use what you saw in Part 5: in cluster A the routers saw only the outer header. For the MTU, read the shop pod's own interface: `kubectl -n store exec deploy/shop -- cat /sys/class/net/eth0/mtu`, and compare it with the node's: `ip link show eth1` on a-cp and on b-cp, and `ip -d link show flannel.1` on a-cp.

```show
title: How big a pod's packet can be
text: Step through why the two clusters give their pods different MTUs on the same links.
simplifies: IPv4 only; the 50 bytes are the outer IPv4 (20), UDP (8) and VXLAN (8) headers plus the inner packet's own Ethernet header (14), which travels inside (RFC 7348).
stage:
  nodes:
    apod: {at: [40, 60], kind: host, label: "A: shop pod eth0"}
    anode: {at: [40, 240], kind: server, label: "a-cp eth1"}
    bpod: {at: [600, 60], kind: host, label: "B: shop pod eth0"}
    bnode: {at: [600, 240], kind: server, label: "b-cp eth1"}
  links: [apod-anode, bpod-bnode]
simulate:
  - caption: "Both nodes' eth1 links have the same MTU, which every link on the fabric shares."
    ports: {apod:anode: {text: "node MTU", tone: info}, bpod:bnode: {text: "node MTU", tone: info}}
  - caption: "In cluster A, every pod packet that leaves the node gets 50 bytes of VXLAN headers. flannel sets the pod's MTU that much lower, so the wrapped packet still fits the link."
    ports: {apod:anode: {text: "node MTU - 50", tone: ok}}
  - caption: "In cluster B, the pod's packet goes out unwrapped, so it can be as big as the link allows."
    ports: {bpod:bnode: {text: "no tunnel headers", tone: ok}}
```

**Predict.** A router in the middle of the path has a lower MTU than the nodes. Which cluster's large packets would it hurt, and how would a user notice?

**Task 6.** Write the shop pod's eth0 MTU to each walk, `mtu=<bytes>`. For cluster B, also write the security identity Cilium gave the shop pod (a number that stands for the pod's labels), `identity=<number>`: `kubectl -n store get ciliumendpoints` lists it, and Hubble prints it as `ID:` next to the pod in each flow (the number in Part 3's output is from another run). Before you write them, answer for yourself which fabric routers looked at the pod's own address in each cluster.

```quiz
question: "Cluster A's pods have a lower MTU than cluster B's on the same links. Why?"
choices:
  - text: "flannel leaves room for the VXLAN headers it adds to each packet"
    correct: true
    why: "VXLAN over IPv4 adds 50 bytes; a pod MTU that much below the link's keeps wrapped packets within the link."
  - text: "kube-proxy lowers it"
    why: "kube-proxy writes Service rules; it doesn't set interface MTUs."
  - text: "Traefik needs a lower MTU"
    why: "The pod's MTU is set by the network plugin when the pod is created, for every pod on the node."
```

**Observe.** Cluster A's pod MTU is 50 below a-cp's eth1 MTU, and cluster B's equals what Cilium was set up with for native routing. In cluster A no fabric router saw the pod's address; in cluster B every router from leaf2 to leaf1 did.

**Explain what happened.** The walk is complete: front door, entry node, proxy, backend, crossing, last hop. Each line came from the system that decided it, so when one of them changes, the walk tells you where to look. That is the starting point of `k8sops-incident`.

> **Think about it:** Which of the six lines would you put in a monitoring check, so that you'd hear about a change before a user does?

## Implementation notes

- Both clusters run k3s v1.37.4 in their own node containers: cluster A with its defaults, cluster B with `--flannel-backend=none --disable-network-policy --disable-kube-proxy` and Cilium 1.20.6 installed with Helm from the chart in the image. Each server's start script `/pyite-init.sh` starts k3s and, in the background, the rest; its log is `/var/log/pyite-setup.log`, and k3s logs to `/var/log/k3s.log`.
- Cluster B's pods pull Cilium's images from `reg` (`/etc/rancher/k3s/registries.yaml`), with no default registry endpoint, so nothing comes from the internet.
- `cilium-dbg` on b-cp and b-w is a small PYITE wrapper that runs the Cilium agent's own `cilium-dbg` on that node. `hubble` on b-cp talks to Hubble Relay. **Hubble UI** opens from b-cp's node window: [Open Hubble UI](web:hubble-ui:80).
- The leaves accept from cluster A only LoadBalancer addresses (`/32` out of `198.51.100.0/24`), and from cluster B also its nodes' pod ranges (`/24` out of `10.44.0.0/16`).
- Your answers live in `/root/answers/walk` on a-cp and on b-cp. When you write a key twice, the last line counts.

## Summary

- You followed one request through two clusters on the same fabric and proved each hop with a command: front door, entry node, proxy, backend, crossing and last hop.
- A LoadBalancer address sits on no interface. The cluster assigns it, its nodes announce it over BGP, and the fabric's own path choice picks the node a request enters.
- In cluster A the Gateway is a pod that kube-proxy's rules lead to. In cluster B it is the Envoy on the node the request entered.
- Both proxies send straight to a pod address from the EndpointSlice, not to the Service's own address.
- Cluster A crosses the racks inside VXLAN, so the fabric routes only node addresses. Cluster B routes each pod's own address, so every router on the way needs the pod ranges.
- The tunnel costs cluster A's pods 50 bytes of MTU; cluster B's pods can use the whole link.
- Each line of a walk comes from the system that decides it. A walk made while everything works is what you compare with when something breaks.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Packet walk | A list of claims about one request's path, each proved by the system that decides it | What a walk records |
| Front door | The address outside users send to, held in a Service's status | Part 1 — The front door |
| Entry node | The node at which a request from outside enters the cluster | Part 2 — The entry node |
| Best path | The one route a router picks from those it has, here by the shorter AS path | Part 2 — The entry node |
| Per-node proxy | A Gateway served by the Envoy of the node the request entered, with no Gateway pod | Two ways in: a pod behind kube-proxy, or the node's own proxy |
| Backend | The pod a proxy picks from the Service's EndpointSlices | Part 4 — The backend pod |
| VXLAN overlay | A tunnel that carries pod packets inside packets between node addresses | Two ways across: a tunnel, or the fabric |
| Native routing | Sending the pod's own packet and leaving it to the network to know the pod ranges | Two ways across: a tunnel, or the fabric |

## Verify

```console
$ labctl check k8sops-packet-walk
```

## Security lens

- Both clusters trust the leaves to accept only what they should: in cluster B a node that could announce any prefix could attract traffic for addresses it doesn't own. Keep the inbound filters and `maximum-prefix`, and treat a change to either as a change to the pod network.
- In cluster A, VXLAN carries pod traffic unencrypted and unauthenticated between node addresses on UDP 8472: anything that can send to that port on a node can inject packets into its pod network. Keep that port reachable only from the cluster's own nodes.
- A Gateway is where the outside world meets the cluster. In cluster B it runs in every node's Envoy, so a node's Envoy is part of the edge: keep Cilium's version current, as you would any internet-facing proxy.

## Further consideration

1. Cluster B's design puts pod ranges into the fabric. What does the network team now have to review for every new node, and how would you automate it?
2. If users were in both racks, both clusters would spread entry across their nodes. What happens to a long download when the node it entered at restarts?
3. Cluster A's Traefik runs as one pod. What would change in the walk with two replicas, one per rack?

## Reference

- [K3s: basic network options](https://docs.k3s.io/networking/basic-network-options): flannel as k3s's network plugin, VXLAN its default backend (Introduction)
- [Kubernetes: Virtual IPs and Service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): kube-proxy's iptables mode and its rules for Service and external addresses (Concepts, Part 3).
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): the `kubernetes.io/service-name` label and the endpoints of a Service (Part 4).
- [Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/): checking a Service's endpoints and kube-proxy's rules (Parts 3 and 4).
- [Gateway API: HTTPRoute](https://gateway-api.sigs.k8s.io/reference/api-types/httproute/): hostnames, rules and backendRefs (Parts 1 and 4).
- [MetalLB: BGP mode](https://metallb.io/concepts/bgp/): each node peering with the routers and advertising the Service addresses (Part 2).
- [Traefik v3.3: Kubernetes Gateway API provider](https://doc.traefik.io/traefik/v3.3/providers/kubernetes-gateway/): Traefik serving Gateways and HTTPRoutes (Concepts, Part 3).
- [flannel: Backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): the VXLAN backend and its default port 8472 on Linux (Concepts, Part 5).
- [tcpdump: CHANGES](https://github.com/the-tcpdump-group/tcpdump/blob/master/CHANGES): 4.99.6 removes OTV decoding and adds UDP 8472 as Linux's VXLAN port (Part 5).
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html): the VXLAN header and the outer headers around it (Concepts, Part 6).
- [Cilium 1.20: Gateway API support](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/): Gateways served by Cilium's Envoy, the `cilium-gateway-<name>` Service (Concepts, Parts 1 and 3).
- [Cilium 1.20: LoadBalancer IP address management](https://docs.cilium.io/en/v1.20/network/lb-ipam/): pools and their service selectors (Part 1).
- [Cilium 1.20: BGP control plane](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-v2/): CiliumBGPClusterConfig, CiliumBGPPeerConfig and CiliumBGPAdvertisement, advertising pod ranges and LoadBalancer addresses (Parts 2 and 5).
- [Cilium 1.20: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): encapsulation as the default, native routing and what it requires of the network (Introduction, Concepts, Part 5).
- [Cilium 1.20: Kubernetes without kube-proxy](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/): Services handled in eBPF (Part 3).
- [Cilium 1.20: Hubble](https://docs.cilium.io/en/v1.20/observability/hubble/): `hubble observe` and its filters (Parts 3 and 4).
- [FRR 10.4: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `show bgp ipv4 unicast <prefix>` and the best-path order, AS path length included (Part 2).
- [Google SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/), by Chris Jones: looking at the data between components (Introduction).
