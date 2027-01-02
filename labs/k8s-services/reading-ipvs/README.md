# IPVS: kube-proxy's load balancer mode, and why it is going

## Introduction

**Where this topic starts.** `svc-primer` tells the story of Services and kube-proxy: one stable address in front of pods that come and go, which kube-proxy on every node turns into kernel rules in one of three modes. This lesson is about the third mode, IPVS (IP Virtual Server), the Linux kernel's own load balancer, and why the Kubernetes project is taking it away. The first Part, "The problem: a firewall doing a load balancer's job", shows why kube-proxy wanted it.

**Where IPVS comes from.** Wensong Zhang, of the National Laboratory for Parallel and Distributed Processing in Changsha, China, described the Linux Virtual Server (LVS) at the Ottawa Linux Symposium in 2000. His problem was also one of scale: Internet servers faced demand growing faster than any one machine, some busy sites already saw hundreds of thousands of simultaneous connections, and a bigger single server was costly, complex to upgrade and a single point of failure.

LVS spreads connections over a cluster of commodity servers that clients see as one virtual service on one IP address ([Zhang, "Linux Virtual Server for Scalable Network Services", Ottawa Linux Symposium, 2000](http://www.linuxvirtualserver.org/ols/lvs.pdf)). The IPVS module for Linux 2.6 entered the official kernel with 2.6.10, released on December 24, 2004 ([LVS: IPVS software](http://www.linuxvirtualserver.org/software/ipvs.html)).

**Why IPVS mode was built, in its authors' words.** The Kubernetes blog's deep dive into IPVS mode was written by three authors from Huawei, Jun Du, Haibin Xie and Wei Liang, when the mode reached general availability (GA) in Kubernetes 1.11. Their case: iptables "struggles to scale to tens of thousands of Services because it is designed purely for firewalling purposes and is based on in-kernel rule lists".

Their example is a 5000-node cluster with 2000 NodePort Services of 10 pods each, which means at least 20000 iptables records on every worker, enough to "make the kernel pretty busy"; IPVS, built for load balancing, keeps its tables in hashes instead ([Du, Xie and Liang, 2018](https://kubernetes.io/blog/2018/07/09/ipvs-based-in-cluster-load-balancing-deep-dive/)).

**Where this lesson fits.** This is the reading after the `svc-fabric` series in the Service data planes module. It compares IPVS with the nftables table you read in `svc-fabric-nftables`, and ends with how a cluster moves off IPVS mode. `svc-troubleshooting`, the module's last lab, follows.

## Before you start

- `svc-primer` (required): Services, EndpointSlices and the kube-proxy contract, and the three proxy modes in outline.
- `svc-fabric-nftables` (recommended): kube-proxy's nftables table, read set by set. This lesson compares IPVS with it.

## The problem: a firewall doing a load balancer's job

Picture a library that sorts its returns by reading every book's label against a list on the wall, one line at a time. It works with ten shelves. With ten thousand it is slow, and every time a shelf moves, someone rewrites the whole list. A library that size buys a sorting machine: you tell it the shelves, and it looks each book up.

kube-proxy's first fast mode, iptables, was the list on the wall: firewall rules walked in order. In Kubernetes 1.11 a mode built on a real load balancer that already lived in the Linux kernel became generally available: **IPVS**, the IP Virtual Server.

For years it was the answer for large clusters. Since Kubernetes 1.35 it is deprecated, and for clusters that use it the project now recommends nftables mode instead. This lesson explains what IPVS is, how kube-proxy used it, what its schedulers do, why the project is taking it away, and how a cluster moves off it.

Why was a list of rules slow? In iptables mode, kube-proxy's `KUBE-SERVICES` chain in the `nat` table has one rule per Service port, and the first packet of every new connection is checked against them from the top until one matches. In `svc-fabric-nftables` you read that chain on a small cluster: the rules for `kubernetes` (port 443), three for `kube-dns` (53 over UDP, 53 over TCP, and 9153 for metrics), then `web` on port 80.

Five rules is nothing. A cluster with thousands of Service ports has thousands of rules to walk, and kube-proxy rewrites the chain as Services change. IPVS keeps its virtual servers in a hash table instead, so finding a Service is one lookup however many there are ([Du, Xie and Liang, 2018](https://kubernetes.io/blog/2018/07/09/ipvs-based-in-cluster-load-balancing-deep-dive/)).

```show
title: Finding web's rule, by walking or by looking up
text: Step through the first packet of a connection to Service web, first in iptables mode, then in IPVS mode.
simplifies: The five rules are the KUBE-SERVICES rules svc-fabric-nftables shows in iptables mode, shortened to the Service and port; the IPVS step is the same cluster in IPVS mode, as an example. Masquerade marks and the endpoint chains are left out.
stage:
  nodes:
    cli: {at: [40, 130], kind: host, label: "client pod"}
    node: {at: [330, 130], kind: router, label: "node's packet rules"}
    web: {at: [640, 130], kind: host, label: "a web pod"}
  links: [cli-node, node-web]
tables:
  "KUBE-SERVICES (iptables mode)":
    columns: [rule, matches, checked]
    rows:
      - ["1", "kubernetes:443/tcp", "-"]
      - ["2", "kube-dns:53/udp", "-"]
      - ["3", "kube-dns:53/tcp", "-"]
      - ["4", "kube-dns:9153/tcp", "-"]
      - ["5", "web:80/tcp", "-"]
simulate:
  - caption: A client pod opens a connection to Service web, port 80. The node's kernel has to find the rule for that address and port before it can pick a pod.
    send: [{from: cli, to: node, label: "SYN → web:80"}]
    ports: {node:cli: {text: "find web:80", tone: info}}
  - caption: In iptables mode the kernel checks KUBE-SERVICES from the top. Rules 1 to 4 are other Services, so none of them match.
    tables: {"KUBE-SERVICES (iptables mode)": {set: [["1", "kubernetes:443/tcp", no], ["2", "kube-dns:53/udp", no], ["3", "kube-dns:53/tcp", no], ["4", "kube-dns:9153/tcp", no]]}}
    ports: {node:cli: {text: "4 rules, no match", tone: warn}}
  - caption: Rule 5 matches, and the packet goes on to web's own chain, which picks a pod. Here that took five checks; with thousands of Service ports it can take thousands.
    tables: {"KUBE-SERVICES (iptables mode)": {set: [["5", "web:80/tcp", "match"]]}}
    send: [{from: node, to: web, label: "to a web pod"}]
    ports: {node:cli: {text: "rule 5: match", tone: ok}}
  - caption: "In IPVS mode the same packet takes one step: IPVS looks web:80 up in its table of virtual servers, however many Services the cluster has, and its scheduler picks a pod."
    send: [{from: cli, to: node, label: "SYN → web:80"}, {from: node, to: web, label: "to a web pod"}]
    ports: {node:cli: {text: "1 lookup", tone: ok}}
```

```quiz
question: "A cluster in iptables mode grows from 50 Service ports to 5,000. What happens to the first packet of each new connection?"
choices:
  - text: "Nothing changes, because each packet only looks at its own Service's rules"
    why: "To reach its Service's own chain, the packet first walks KUBE-SERVICES from the top, and that chain has one rule per Service port."
  - text: "It may be checked against many more rules before one matches, because KUBE-SERVICES is walked in order"
    correct: true
    why: "iptables checks rules one at a time, so a longer list means more checks for a Service near the end. That is the cost IPVS's lookup avoided."
  - text: "It is dropped, because iptables has a fixed rule limit"
    why: "The lesson's sources name no such limit; the problem is time spent walking and rewriting the list, not a cap."
```

## Concepts for this lesson

- **IPVS**: transport-layer load balancing inside the Linux kernel, from the Linux Virtual Server (LVS) project. It has been in the mainline kernel since the 2.4 and 2.6 series.
- **Virtual server**: an address, protocol and port that clients connect to, such as a Service's ClusterIP and port.
- **Real server**: one backend behind a virtual server, such as one pod's address and port, with a weight.
- **Scheduler**: the algorithm that picks a real server for each new connection.
- **Dummy interface**: a Linux interface that sends nothing anywhere; an address put on it is "local" to the node.
- **ipset**: a kernel table of addresses (or address and port pairs) that one iptables rule can match against all at once.
- **Deprecation**: a feature still works, but users are told it will be removed, and when.

## What IPVS is

**The plain idea.** IPVS is a switchboard built into the kernel. You tell it "calls to this number go to these desks, picked this way", and it puts each new call through, remembers which desk got it, and sends every later packet of that call to the same desk.

**The model.** The LVS project describes IPVS as transport-layer load balancing in the kernel: it runs on a host in front of a group of real servers and makes them look like one virtual service on one address. The administrator, or a program such as kube-proxy, writes three kinds of things:

| Object | Example in a cluster like the labs' |
|---|---|
| a virtual server | `TCP 10.43.75.191:80`, Service web's ClusterIP and port, with a scheduler such as `rr` |
| real servers under it | `10.42.0.4:80`, `10.42.1.4:80`, `10.42.2.2:80`, the web pods, each with a weight |
| connection entries | made by IPVS itself, one per connection, so later packets go to the same real server |

The tool to read and write them is `ipvsadm`. IPVS keeps its own connection table, next to netfilter's conntrack, and it hooks into netfilter for the packets it must handle.

**How kube-proxy used it.** For every Service port, kube-proxy in IPVS mode made one virtual server, and for every ready endpoint one real server. It also made sure a dummy interface existed, `kube-ipvs0` by default, and bound every ClusterIP to it, so on every node each ClusterIP was one of the node's own addresses. That is a real difference from the other two modes, where the ClusterIP exists only in rules: with IPVS mode, `ip addr` on any node lists every Service in the cluster.

```mermaid
flowchart LR
  C["client pod"] -->|"to 10.43.75.191:80"| D["kube-ipvs0<br/>holds every ClusterIP"]
  D --> V["IPVS virtual server<br/>TCP 10.43.75.191:80, rr"]
  V --> R1["real server 10.42.0.4:80"]
  V --> R2["real server 10.42.1.4:80"]
  V --> R3["real server 10.42.2.2:80"]
  I["iptables + ipsets"] -.->|"masquerade, NodePorts, filtering"| V
```

IPVS doesn't cover everything a Service needs. kube-proxy's IPVS design notes say it still used iptables for packet filtering, source NAT and masquerading, and for NodePorts and load-balancer addresses, with ipsets (such as `KUBE-NODE-PORT-TCP`) to keep the number of iptables rules small.

```show
title: A connection through kube-proxy's IPVS mode
text: Step through a client pod opening a connection to Service web on a node whose kube-proxy runs in IPVS mode.
simplifies: The iptables and ipset rules IPVS mode adds around it, and the leaves between the nodes, are left out. The ClusterIP and pod addresses are the ones the svc-fabric labs use; the steps follow the virtual-ips documentation's description of IPVS mode.
stage:
  nodes:
    cli: {at: [40, 140], kind: host, label: "client pod"}
    n1: {at: [330, 140], kind: router, label: "node: kube-ipvs0"}
    a: {at: [660, 40], kind: host, label: "10.42.0.4"}
    b: {at: [660, 140], kind: host, label: "10.42.1.4"}
    c: {at: [660, 240], kind: host, label: "10.42.2.2"}
  links: [cli-n1, n1-a, n1-b, n1-c]
tables:
  "IPVS on the node":
    columns: [virtual server, real servers, scheduler]
    rows: [["TCP 10.43.75.191:80", "3 pods, weight 1", rr]]
simulate:
  - caption: The client pod connects to 10.43.75.191:80. On this node that address is bound to the dummy interface kube-ipvs0, one of the node's own addresses.
    send: [{from: cli, to: n1, label: "SYN → 10.43.75.191:80"}]
    ports: {n1:cli: {text: "local address", tone: info}}
  - caption: IPVS finds the virtual server for that address and port. Its scheduler, round robin here, picks the next real server in turn.
    ports: {n1:b: {text: "rr: next", tone: ok}}
  - caption: IPVS sends the packet on to 10.42.1.4:80 and writes a connection entry, so the rest of this connection goes to the same pod.
    send: [{from: n1, to: b, label: "SYN → 10.42.1.4:80"}]
  - caption: The next new connection gets the next real server. A pod that leaves is removed from the virtual server, and new connections skip it.
    send: [{from: cli, to: n1, label: "new SYN"}, {from: n1, to: c, label: "SYN → 10.42.2.2:80"}]
    ports: {n1:b: null, n1:c: {text: "rr: next", tone: ok}}
```

```quiz
question: "A node's kube-proxy runs in IPVS mode, and `ip addr` on that node lists the ClusterIP of every Service in the cluster. Why?"
choices:
  - text: "Every Service runs a process on every node, listening on its ClusterIP"
    why: "No process listens on a ClusterIP. The pods are elsewhere; the address is there so the node accepts the packet and IPVS can redirect it."
  - text: "kube-proxy binds each ClusterIP to the dummy interface kube-ipvs0, so the node treats it as one of its own addresses and hands the packet to IPVS"
    correct: true
    why: "IPVS handles packets for local addresses, so kube-proxy makes every ClusterIP local on kube-ipvs0. The interface sends nothing anywhere."
  - text: "The Service's pods are all on this node"
    why: "The real servers are pods on any node, such as 10.42.1.4 and 10.42.2.2 in the card. The ClusterIP shows up on every node either way."
```

```quiz
question: "IPVS is a load balancer in the kernel. Why did kube-proxy's IPVS mode still write iptables rules and ipsets?"
choices:
  - text: "IPVS picks a real server, but it doesn't do a Service's packet filtering, masquerading and NodePort handling, so kube-proxy used iptables for those"
    correct: true
    why: "The design notes say so, and they use ipsets such as KUBE-NODE-PORT-TCP so one rule matches many addresses and the rule count stays small."
  - text: "Only as a backup, in case IPVS failed to load"
    why: "The rules were part of every IPVS-mode node, not a fallback that waited for a failure."
  - text: "To count connections for the least-connection scheduler"
    why: "IPVS counts its own connections in its connection table; iptables can't count connections per backend."
```

## Schedulers: how a load balancer picks

**The plain idea.** A restaurant host seating guests can go round the tables in turn, pick the table with the fewest diners, or always seat a regular at the same table. Each way needs a different piece of information. IPVS's schedulers are those ways.

kube-proxy in IPVS mode let you pick the scheduler (`--ipvs-scheduler`, or `ipvs.scheduler` in its configuration). The virtual-ips documentation lists `rr`, `wrr`, `lc`, `wlc`, `lblc`, `lblcr`, `sh`, `dh`, `sed`, `nq` and `mh`. They fall into three families, by what they look at:

| Family | Schedulers | Looks at | Good for |
|---|---|---|---|
| in turn | `rr` round robin, `wrr` weighted round robin | nothing but the order (and weights) | backends that are alike, requests that cost about the same |
| by load | `lc` least connection, `wlc` weighted least connection, `sed` shortest expected delay, `nq` never queue | the number of active connections on each real server | long connections of very different lengths |
| by address | `sh` source hashing, `dh` destination hashing, `mh` Maglev hashing, `lblc`, `lblcr` locality-based | a hash of the client's or destination's address | keeping one client on one backend, or caches |

In kube-proxy, `mh` works like `sh` but takes the port into account too.

<details class="deeper"><summary>Going deeper: where Maglev hashing comes from</summary>

Maglev hashing is named after Maglev, Google's software network load balancer. Its paper (Eisenbud and others, at the 2016 Symposium on Networked Systems Design and Implementation) says Maglev has served Google's traffic since 2008, and that it uses consistent hashing and connection tracking to limit the harm that unexpected faults and failures do to connection-oriented protocols ([Eisenbud et al., 2016](https://research.google/pubs/maglev-a-fast-and-reliable-software-network-load-balancer/)). The kernel's mh scheduler, written by Inju Song, implements the consistent hashing described in section 3.4 of that paper, as its source says ([Linux, ip_vs_mh.c](https://github.com/torvalds/linux/blob/master/net/netfilter/ipvs/ip_vs_mh.c)).

</details>

Compare the other two modes: iptables and nftables mode can't count connections per backend, so they only pick at random (the probabilities in iptables, `numgen random` in nftables). That was one of IPVS mode's selling points, but a weaker one than it looks.

kube-proxy runs on every node, and the removal blog post points out that the kube-proxy processes on different nodes don't share their scheduler state: least connection on w1 counts only the connections that w1's own clients opened, not those from w2. So most schedulers couldn't be used in a useful way across a cluster.

It is also a reminder of where load balancing by connection count belongs: in a real load balancer, or in the application's own clients.

```show
title: Three schedulers, one stream of new connections
text: Step through four new connections to a Service with three pods, where pod b already serves long connections, under round robin, least connection and source hashing.
simplifies: Connection counts are an example chosen to show the difference; real counts change all the time. Weights are all 1.
scene:
  type: table
  from: "scheduler names from the Kubernetes virtual-ips docs; the counts are an example"
tables:
  "new connections":
    columns: [connection, client, rr, lc, sh]
    rows:
      - ["1", cli-w1, "-", "-", "-"]
      - ["2", cli-w2, "-", "-", "-"]
      - ["3", cli-w1, "-", "-", "-"]
      - ["4", cli-w2, "-", "-", "-"]
simulate:
  - caption: Before the first connection, pod b already has 5 open connections and pods a and c have none. Round robin starts at a.
    tables: {"new connections": {set: [["1", cli-w1, a, "-", "-"]]}}
  - caption: Least connection looks at the counts and picks a pod with the fewest, a. Source hashing hashes cli-w1's address; say it lands on c.
    tables: {"new connections": {set: [["1", cli-w1, a, a, c]]}}
  - caption: Connection 2 comes from cli-w2. Round robin goes on to b, though b is the busiest. Least connection picks c, the other pod with none. cli-w2's hash lands on a.
    tables: {"new connections": {set: [["2", cli-w2, b, c, a]]}}
  - caption: Connections 3 and 4 repeat the two clients. Round robin keeps going in turn; least connection still avoids b; source hashing sends each client to the same pod as before.
    tables: {"new connections": {set: [["3", cli-w1, c, a, c], ["4", cli-w2, a, c, a]]}}
    mark: {"new connections": {"3": {sh: ok}, "4": {sh: ok}}}
```

```quiz
question: "Your backends serve long WebSocket connections of very different lengths. Which scheduler family spreads them best, and what does nftables mode do instead?"
choices:
  - text: "Round robin, which already gives every pod the same number of connections"
    why: "Round robin gives each pod the same number of new connections, but long ones pile up on whichever pods got them; it never looks at what is still open."
  - text: "A load-based one such as least connection, which counts open connections per pod; nftables mode picks a pod at random for each new connection"
    correct: true
    why: "Least connection sends a new connection to the pod with the fewest open ones. nftables mode counts nothing, so its spread is fair only on average."
  - text: "Source hashing, which balances by client address"
    why: "Source hashing keeps each client on one pod. It doesn't look at load, so a busy client keeps loading the same pod."
```

```quiz
question: "A cluster runs kube-proxy in IPVS mode with the `lc` (least connection) scheduler on every node. Pod b already has many connections from clients on w2. A client on w1 opens a new one. Can w1's IPVS steer it away from pod b?"
choices:
  - text: "Yes, because IPVS shares its connection counts across the cluster"
    why: "It doesn't: each node's kube-proxy has its own IPVS and its own scheduler state, as the removal blog post points out."
  - text: "No, because w1 counts only the connections that went through w1, and it doesn't see w2's"
    correct: true
    why: "To w1, pod b may look idle. That is why the project says most IPVS schedulers couldn't be used in a useful way in a distributed kube-proxy."
  - text: "Only if the Service sets sessionAffinity ClientIP"
    why: "Session affinity keeps one client on one pod; it doesn't share connection counts between nodes either."
```

## Why it is going

**The plain idea.** The sorting machine worked, but it was bought for a different library. Every time the library changed its rules, someone had to make the machine fit, and some rules it could never follow. When a better way to keep the list arrived, keeping the machine stopped being worth it.

**What the Kubernetes project says.** The 1.35 release deprecated IPVS mode: kube-proxy warns when it starts in it, and the release announcement names nftables as the recommended replacement. The reasons the project gives, in its blog post on the removal:

- The kernel's IPVS interface is a poor match for the Service API, and some Service features were never implemented in IPVS mode.
- Its different architecture made it more work to maintain than the other modes, and it was never fully feature-complete.
- It has no way to apply changes in batches, and it falls back to iptables for some features, so it shares iptables mode's scaling problems after all.
- Red Hat plans to remove the iptables API from Red Hat Enterprise Linux (RHEL), so a mode that leans on iptables has a limited future there.

nftables mode answers the reason IPVS mode existed: one map lookup per Service instead of a walk through rules, and updates that touch only what changed.

**What "a poor match" meant in practice.** Dan Winship of Red Hat gave two examples on the Kubernetes blog in 2025: the kube-ipvs0 device has to carry every Service IP address in the cluster, and some Kubernetes Service semantics were hard to express in IPVS, particularly Services that must have different endpoints depending on whether the client is local or remote. He also reported that nftables mode now performs the same as IPVS mode, "actually, slightly better" ([Winship, "NFTables mode for kube-proxy", 2025](https://kubernetes.io/blog/2025/02/28/nftables-kube-proxy/)).

<details class="deeper"><summary>Going deeper: why IPVS mode never became the default</summary>

The nftables proposal (KEP-3866, Kubernetes Enhancement Proposal 3866) recalls that IPVS mode was added in 2017 in the general hope that it would one day replace iptables mode, and admits "It's not entirely clear why" it never did.

It points to a discussion in kubeadm, the Kubernetes project's own cluster setup tool, about making IPVS the default, as a snapshot of early excitement turning into disillusionment: problems with the iptables and ipset versions in kube-proxy's image, IPVS kernel modules missing or disabled on users' nodes, missing tests, behavior that "still does not completely align" with iptables mode, and, simply, "iptables works and people are familiar with it" ([KEP-3866, "The ipvs mode of kube-proxy will not save us"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#motivation)).

</details>

**When.** The two official sources give the plan in slightly different words, so read both. The removal blog post says SIG Network, the Kubernetes networking special interest group, plans to remove the mode in Kubernetes 1.40. The virtual-ips documentation (for 1.38) says IPVS mode is deprecated since 1.35, disabled by default from 1.40, where a feature gate `KubeProxyIPVS` can still turn it on, and fully removed in 1.43. Either way, a cluster on IPVS mode has a few releases left to move.

**Where to.** The recommendation is aimed at IPVS users, not at everyone. The removal blog post says that if you run Kubernetes 1.36 or later, your nodes run Linux 5.13 or later, and you use IPVS mode, the project recommends nftables mode. nftables mode was GA (generally available) in 1.33, but the post explains that performance and scaling fixes made after that were not backported to releases before 1.36.

Where nftables can't run (an older Kubernetes or an older Linux distribution), the post points IPVS users to iptables mode instead. Clusters already in iptables mode aren't told to move by this post.

The virtual-ips documentation says iptables is still the default in 1.38, that a future version will change the default to nftables, and that every cluster should therefore set its mode explicitly, so an upgrade never changes it by surprise.

```show
title: IPVS mode's timeline
text: Step through the releases that matter for IPVS mode and for its replacement.
simplifies: Only the releases these two sources name; patch releases and the iptables mode's own history are left out.
scene:
  type: lanes
  from: "Kubernetes blogs (nftables, v1.35, IPVS removal) and the virtual-ips docs"
  lanes: [{nft: "nftables mode"}, {ipvs: "IPVS mode"}]
  slots: [{v129: "1.29"}, {v133: "1.33"}, {v135: "1.35"}, {v136: "1.36"}, {v140: "1.40"}, {v143: "1.43"}]
simulate:
  - caption: Kubernetes 1.29 adds nftables mode as alpha. IPVS mode is a normal, supported mode.
    pins: {now: v129}
    mark: {nft.v129: {text: alpha, tone: info}, ipvs.v129: {text: supported, tone: ok}}
  - caption: In 1.33 nftables mode becomes generally available.
    pins: {now: v133}
    mark: {nft.v133: {text: GA, tone: ok}}
  - caption: 1.35 deprecates IPVS mode; kube-proxy warns at start. The release names nftables as the replacement.
    pins: {now: v135}
    mark: {ipvs.v135: {text: deprecated, tone: warn}}
  - caption: From 1.36, for clusters in IPVS mode on kernels 5.13 and later, the project recommends switching to nftables mode.
    pins: {now: v136}
    mark: {nft.v136: {text: recommended, tone: ok}}
  - caption: 1.40 is where the plan takes IPVS mode away. The blog says removed; the documentation says off by default, with a feature gate to turn it back on, and removed for good in 1.43.
    pins: {now: v140}
    mark: {ipvs.v140: {text: "off / removed", tone: bad}, ipvs.v143: {text: removed, tone: bad}}
```

```quiz
question: "IPVS mode was built to be faster than iptables mode. Why does the project say it still shares iptables mode's scaling problems?"
choices:
  - text: "IPVS itself is slow in recent Linux kernels"
    why: "The sources don't say IPVS got slower. IPVS stays in the kernel and other load balancers keep using it."
  - text: "Its API has no batch updates, so many changes at once can be slower, and it falls back to iptables for features IPVS can't do"
    correct: true
    why: "The removal blog post gives both reasons. The iptables fallback also ties the mode to the iptables API, which RHEL plans to remove."
  - text: "Because each node runs its own kube-proxy"
    why: "Every mode runs one kube-proxy per node. That explains why IPVS schedulers can't share state, not the scaling problem."
```

```quiz
question: "A team runs Kubernetes 1.37 in iptables mode on Linux 6.8. Does the IPVS removal post tell them to switch to nftables now?"
choices:
  - text: "Yes, the project recommends nftables mode to every cluster from 1.36"
    why: "The post's recommendation is for clusters that use IPVS mode. For iptables mode, the documentation only says a future version will change the default."
  - text: "No, the recommendation is for IPVS users; they should set their mode explicitly so a future change of the default doesn't surprise them"
    correct: true
    why: "The virtual-ips documentation says iptables is still the default and asks every cluster to name its mode in its configuration."
  - text: "No, because nftables mode needs Linux 7 or later"
    why: "nftables mode needs Linux 5.13 or later, which 6.8 is."
```

## Moving a cluster to nftables

**The plain idea.** You change the switchboard one office at a time, check each office's calls still go through, and only then move on.

kube-proxy's mode is a setting of each node's kube-proxy, so a cluster can run mixed for a while: each node translates its own clients' traffic, and a packet that has been translated never needs the other node's rules. A migration plan, from the sources:

1. **Check the nodes.** nftables mode needs Linux 5.13 or later, and the nftables blog advises an `nft` command of 1.0.0 or later. Where nftables can't run (an older Kubernetes or an older distribution), the removal blog post points IPVS users to iptables mode instead, and for that move it recommends rebooting each node after changing kube-proxy's configuration, not merely restarting kube-proxy.
2. **Check what you used IPVS for.** A custom scheduler (`lc`, `sh`) has no equivalent in nftables mode, which picks at random. Session affinity (`sessionAffinity: ClientIP`) works in every mode. Anything that relied on ClusterIPs being local addresses on `kube-ipvs0` (a monitoring agent, a script reading `ip addr`) will find no such interface.
3. **Mind NodePorts.** nftables mode answers NodePorts only on the node's primary addresses by default, and NodePorts on `127.0.0.1` only with the newer `KubeProxyNFTablesLocalhostNodePorts` option.
4. **Switch one node, then the rest.** Set the mode, restart kube-proxy, and see the `ip kube-proxy` table appear and the old mode's rules go; then move on.

   On a cluster built with kubeadm, the Kubernetes project's own cluster setup tool, the removal blog post says the setting is `mode: ipvs` in the `kube-proxy` ConfigMap (the Kubernetes object that holds kube-proxy's configuration file): change it to `mode: nftables`, change any other IPVS-specific options to their nftables counterparts, and restart the kube-proxy pods. You do the same move, from iptables mode, in `svc-fabric-nftables`, where k3s takes the mode as a flag, `--proxy-mode=nftables`, from a drop-in file.

```show
title: Moving the lab's three nodes off IPVS mode, one at a time
text: Step through a node-by-node move to nftables mode on a cluster shaped like the svc-fabric labs, with cp and w1 in rack 1 and w2 in rack 2.
simplifies: The svc-fabric cluster starts in iptables mode; here its nodes start in IPVS mode, as an example of the same move. Restarts take seconds and are one step each, and only one client connection per step is drawn.
stage:
  nodes:
    spine1: {at: [330, 30], kind: switch, label: spine1}
    leaf1: {at: [150, 130], kind: switch, label: "leaf1 · rack 1"}
    leaf2: {at: [510, 130], kind: switch, label: "leaf2 · rack 2"}
    cp: {at: [60, 250], kind: server, label: cp}
    w1: {at: [260, 250], kind: server, label: w1}
    w2: {at: [510, 250], kind: server, label: w2}
  links: [spine1-leaf1, spine1-leaf2, leaf1-cp, leaf1-w1, leaf2-w2]
start:
  ports:
    cp:leaf1: {text: IPVS, tone: warn}
    w1:leaf1: {text: IPVS, tone: warn}
    w2:leaf2: {text: IPVS, tone: warn}
tables:
  "kube-proxy per node":
    columns: [node, mode, kube-ipvs0]
    rows:
      - [cp, ipvs, present]
      - [w1, ipvs, present]
      - [w2, ipvs, present]
simulate:
  - caption: Before touching anything, you check every node for Linux 5.13 or later and nft 1.0.0 or later, and you look for anything that relies on the IPVS scheduler or on kube-ipvs0.
    ports: {cp:leaf1: {text: "IPVS · checked", tone: warn}, w1:leaf1: {text: "IPVS · checked", tone: warn}, w2:leaf2: {text: "IPVS · checked", tone: warn}}
  - caption: You set w1's mode to nftables and restart its kube-proxy. kube-proxy writes the table ip kube-proxy; you then check that kube-ipvs0 and the IPVS virtual servers are gone from w1.
    ports: {w1:leaf1: {text: nftables, tone: ok}}
    tables: {"kube-proxy per node": {set: [[w1, nftables, gone]]}}
  - caption: For a while the cluster is mixed. Each node translates its own clients' connections, so a client on w1 reaches a pod on w2 through w1's nftables rules, and a client on w2 reaches a pod on cp through w2's IPVS.
    send: [{path: [w1, leaf1, spine1, leaf2, w2], label: "via nftables", color: "#e8590c"}, {path: [w2, leaf2, spine1, leaf1, cp], label: "via IPVS", color: "#1c7ed6"}]
  - caption: Once w1 has run cleanly, you move w2 and then cp the same way. In the end every node is in nftables mode, and no node has a kube-ipvs0 left.
    ports: {cp:leaf1: {text: nftables, tone: ok}, w2:leaf2: {text: nftables, tone: ok}}
    tables: {"kube-proxy per node": {set: [[cp, nftables, gone], [w2, nftables, gone]]}}
```

```quiz
question: "Halfway through the move, w1 is in nftables mode and w2 is still in IPVS mode. A client pod on w1 connects to a Service whose pod is on w2. Which node's rules translate the ClusterIP?"
choices:
  - text: "w1's nftables rules, because the client's own node translates the destination before the packet leaves"
    correct: true
    why: "Each node translates its own clients' traffic. The packet arrives at w2 already addressed to a pod, so w2's mode doesn't matter for it."
  - text: "w2's IPVS, because the pod lives there"
    why: "By the time the packet reaches w2 its destination is already the pod's address; nothing on w2 needs to translate it."
  - text: "Neither: a mixed cluster can't reach Services until every node is moved"
    why: "A mixed cluster works, which is why moving one node at a time is safe."
```

```quiz
question: "After you move a node to nftables mode, a monitoring script that lists the node's addresses reports that all the Services have vanished. What happened?"
choices:
  - text: "The Services were deleted when kube-proxy restarted"
    why: "Restarting kube-proxy deletes no Service; Services live in the Kubernetes API, and kube-proxy only writes rules for them."
  - text: "In IPVS mode every ClusterIP sat on kube-ipvs0; nftables mode keeps them only in its rules, so the script was reading a side effect of the old mode"
    correct: true
    why: "nftables mode holds ClusterIPs in its cluster-ips set and service-ips map, not on an interface. The Services still work."
  - text: "nftables mode doesn't support ClusterIPs"
    why: "nftables mode handles ClusterIPs, NodePorts and load-balancer addresses; svc-fabric-nftables reads its service-ips map."
```

```quiz
question: "A cluster runs IPVS mode with the `sh` (source hashing) scheduler so each client stays on one pod. What do you check before switching to nftables mode?"
choices:
  - text: "Nothing: nftables mode has the same schedulers"
    why: "nftables mode picks a pod at random. It has no source hashing, least connection or other IPVS schedulers."
  - text: "Whether sessionAffinity ClientIP on the Service gives the stickiness the clients need, as well as the kernel and nft versions, kube-ipvs0 readers and NodePort addresses"
    correct: true
    why: "Session affinity works in every mode and keeps a client on one pod, the job sh was doing. The other checks are the rest of the migration plan."
  - text: "Only that the kernel is 5.13 or later"
    why: "The kernel is needed, but the scheduler's job, scripts reading kube-ipvs0 and NodePorts on other addresses can each break after the move."
```

<details class="deeper"><summary>Going deeper: what IPVS mode left behind</summary>

- kube-proxy cleans up other modes' rules when it starts in a new mode: in `svc-fabric-nftables` the iptables `KUBE-SVC` chains are gone a few seconds after the restart. Check the same after a move from IPVS mode: the `kube-ipvs0` interface, its addresses and the IPVS virtual servers (`ipvsadm -Ln` lists them).
- IPVS itself stays in the kernel. Other load balancers, such as LVS setups in front of server farms, keep using it; only kube-proxy's mode is going.

</details>

## Summary

- IPVS is transport-layer load balancing inside the Linux kernel. Clients connect to a virtual server, and a scheduler picks a real server for each new connection.
- In IPVS mode kube-proxy made one virtual server per Service port and one real server per ready endpoint, and bound every ClusterIP to a dummy interface on every node.
- The mode was built for scale: IPVS finds a Service with one lookup, where iptables mode walks a list of rules. It still needed iptables and ipsets for filtering, masquerading and NodePorts.
- Schedulers differ in what they look at: only the order, the connections open on each backend, or a hash of an address. Nodes don't share that state, so least connection sees only its own node's connections.
- IPVS mode is deprecated since Kubernetes 1.35, because its kernel interface fits Services poorly, it was never feature-complete, and it shares iptables mode's scaling problems after all.
- The blog post plans the removal for 1.40; the documentation says off by default in 1.40 and gone in 1.43. IPVS itself stays in the Linux kernel.
- To move, check kernels, schedulers, NodePort addresses and anything that reads the dummy interface, then switch one node at a time. A mixed cluster works, because each node translates its own clients' traffic.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| IPVS | The Linux kernel's own transport-layer load balancer, from the Linux Virtual Server project | What IPVS is |
| Virtual server | The address, protocol and port that clients connect to | What IPVS is |
| Real server | One backend behind a virtual server, with a weight | What IPVS is |
| Dummy interface | An interface that sends nothing; an address on it is local to the node | What IPVS is |
| ipset | A kernel table of addresses that one iptables rule can match all at once | What IPVS is |
| Scheduler | The algorithm that picks a real server for each new connection | Schedulers: how a load balancer picks |
| Round robin | Taking the real servers in turn, whatever their load | Schedulers: how a load balancer picks |
| Least connection | Picking the real server with the fewest active connections | Schedulers: how a load balancer picks |
| Source hashing | Picking by a hash of the client's address, so one client stays on one backend | Schedulers: how a load balancer picks |
| Deprecation | A feature still works, but users are told it will be removed | Why it is going |

## Check your understanding

Each section above ends with its own questions. This last one draws the lesson together.

```quiz
question: "kube-proxy's IPVS mode is being removed. What happens to IPVS itself?"
choices:
  - text: "It is removed from the Linux kernel at the same time"
    why: "The Kubernetes project decides only what kube-proxy does. IPVS is part of the kernel, from the LVS project, and stays there."
  - text: "It stays in the kernel, and other load balancers, such as LVS setups in front of server farms, keep using it; only kube-proxy stops writing IPVS rules"
    correct: true
    why: "The removal is of one kube-proxy mode. IPVS is still a good fit for a single load balancer in front of real servers, the job it was built for."
  - text: "Kubernetes keeps using it inside nftables mode"
    why: "nftables mode writes nftables sets and maps and picks pods with numgen random; it doesn't use IPVS."
```

## Where you'll see this

- `svc-fabric-nftables`: the migration done for real, from iptables mode, one node and then the others.
- `svc-fabric-affinity-conntrack`: session affinity in nftables mode, the replacement for keeping a client on one backend.
- `svc-primer`: the three modes side by side.

## Reference

- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): IPVS mode deprecated since 1.35, disabled by default from 1.40 with the `KubeProxyIPVS` feature gate and removed in 1.43; the `ipvs.scheduler` values `rr`, `wrr`, `lc`, `wlc`, `lblc`, `lblcr`, `sh`, `dh`, `sed`, `nq`, `mh` and `mh` taking the port into account; nftables mode's kernel requirement and NodePort addresses; the `KubeProxyNFTablesLocalhostNodePorts` option; iptables still the default in 1.38, a future version changing it to nftables, and the advice to set the mode explicitly.
- [Kubernetes blog: the removal of kube-proxy's IPVS mode (Nov 2026)](https://kubernetes.io/blog/2026/11/16/ipvs-removal/): the plan to remove the mode in 1.40, the reasons (a poor fit between the kernel API and Services, never feature-complete, harder to maintain, no batch updates, iptables fallbacks, RHEL dropping the iptables API), kube-proxy processes on different nodes not sharing IPVS scheduler state, nftables GA in 1.33 with later performance fixes not backported before 1.36, the recommendation to switch for IPVS users on 1.36 or later with Linux 5.13 or later, iptables mode as the fallback with a reboot per node, and the kubeadm ConfigMap change from `mode: ipvs` to `mode: nftables`.
- [Kubernetes v1.35 release blog](https://kubernetes.io/blog/2025/12/17/kubernetes-v1-35-release/): IPVS mode deprecated, kube-proxy's start-up warning, nftables as the recommended replacement.
- Dan Winship (Red Hat), [NFTables mode for kube-proxy](https://kubernetes.io/blog/2025/02/28/nftables-kube-proxy/), Kubernetes blog, February 28, 2025: kube-ipvs0 holding every Service IP, endpoints that differ for local and remote clients hard to implement in IPVS, nftables performing the same as IPVS "actually, slightly better"; nftables alpha in 1.29, the verdict map against iptables' rule walk, `nft` 1.0.0 or later.
- [kube-proxy's IPVS mode, design notes](https://github.com/kubernetes/kubernetes/blob/master/pkg/proxy/ipvs/README.md): one virtual server per Service port with real servers under it (`ipvsadm -ln`), iptables still used for filtering, SNAT and masquerade, ipsets such as `KUBE-NODE-PORT-TCP`.
- Jun Du, Haibin Xie and Wei Liang (Huawei), [IPVS-Based In-Cluster Load Balancing Deep Dive](https://kubernetes.io/blog/2018/07/09/ipvs-based-in-cluster-load-balancing-deep-dive/), Kubernetes blog, July 9, 2018: iptables "designed purely for firewalling purposes", the 5000-node example with at least 20000 iptables records per worker; IPVS mode GA in 1.11, IPVS's hash tables against iptables' in-kernel rule lists, the dummy interface `kube-ipvs0` with every ClusterIP bound to it, iptables and ipset kept for masquerading, NodePorts and load balancers.
- [KEP-5495, deprecate IPVS mode](https://github.com/kubernetes/enhancements/issues/5495): the enhancement that tracks the deprecation.
- [Linux Virtual Server: IPVS software](http://www.linuxvirtualserver.org/software/ipvs.html): IPVS as transport-layer load balancing inside the Linux kernel, in the mainline kernel since the 2.4 and 2.6 series, the 2.6 module in the official kernel 2.6.10 released December 24, 2004, and `ipvsadm`.
- Wensong Zhang (National Laboratory for Parallel and Distributed Processing, Changsha), [Linux Virtual Server for Scalable Network Services](http://www.linuxvirtualserver.org/ols/lvs.pdf), Ottawa Linux Symposium, 2000 (venue as listed on [LVS: Documents](http://www.linuxvirtualserver.org/Documents.html)): the motivation for LVS, a cluster of commodity servers seen as one virtual service on one IP address.
- Danielle E. Eisenbud, Cheng Yi, Carlo Contavalli, Cody Smith, Roman Kononov, Eric Mann-Hielscher, Ardas Cilingiroglu, Bin Cheyney, Wentao Shang and Jinnah Dylan Hosein, [Maglev: A Fast and Reliable Software Network Load Balancer](https://research.google/pubs/maglev-a-fast-and-reliable-software-network-load-balancer/), 13th Symposium on Networked Systems Design and Implementation, Santa Clara, 2016: Google's network load balancer, serving Google's traffic since 2008, consistent hashing and connection tracking.
- [Linux kernel source, net/netfilter/ipvs/ip_vs_mh.c](https://github.com/torvalds/linux/blob/master/net/netfilter/ipvs/ip_vs_mh.c): the Maglev Hashing scheduler, author Inju Song, the algorithm of the Maglev paper's section 3.4.
- [KEP-3866: Add an nftables-based kube-proxy backend, "The ipvs mode of kube-proxy will not save us"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#motivation): ipvs added in 2017 in the hope of replacing iptables mode, "not entirely clear why" it didn't, the quotes from kubeadm issue 817.
