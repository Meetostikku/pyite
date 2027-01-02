# Services: the address that doesn't belong to anyone

## Introduction

**What a Service is, and the problem it solves.** In Kubernetes, applications run in pods, and pods don't last: a Deployment starts and stops them, and each new one gets a new Internet Protocol (IP) address. Clients still need one address that stays put, and something has to send each new connection to a pod that is ready for it. A **Service** is that stable address, the **EndpointSlice** lists the pods behind it, and **kube-proxy**, a program on every node, makes both work in the node's own kernel. The first Part, "The problem: many pods, one name to call", pictures it as a call center.

**Where it came from: the kernel's packet filter.** kube-proxy does its work with netfilter, the Linux kernel's framework for filtering and translating packets, so its story starts there. Linux's firewalls before netfilter were ipfwadm in kernel 2.0 and ipchains in 2.2 ([Welte, "netfilter archeology", 2017](https://netdevconf.info/2.2/slides/welte-netfilterhistory-keynote.pdf)). Rusty Russell, who had written its predecessor ipchains, posted the initial netfilter design in July 1998, and the code was merged into Linux 2.3.15 on 26 August 1999, so it shipped in the 2.4.0 stable kernel ([Welte, 2017](https://netdevconf.info/2.2/slides/welte-netfilterhistory-keynote.pdf)).

nftables, the successor of iptables, was first presented by Patrick McHardy of the Netfilter Core Team at the Netfilter Workshop in 2008 ([Netfilter Workshop 2008, user day program](https://workshop.netfilter.org/2008/User-day-program.html)), and arrived in Linux 3.13, released on 19 January 2014 ([KernelNewbies: Linux 3.13](https://kernelnewbies.org/Linux_3.13)).

**Where it came from: kube-proxy's modes.** kube-proxy began as a program that relayed connections itself, in user space; Kubernetes 1.2 made iptables mode the default, falling back to the old userspace mode only when the node's kernel or iptables was too old, and the release notes say kube-proxy is "much more performant and less resource-intensive" in iptables mode ([Kubernetes 1.2 changelog, v1.2.0](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.2.md#v120)). `platform-kubernetes-services` tells how the userspace mode was removed and why nftables came next.

**Where it came from: EndpointSlices.** The EndpointSlice was proposed in Kubernetes Enhancement Proposal 752 (KEP-752). EndpointSlices were alpha in Kubernetes 1.16 ([KEP-752, kep.yaml](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/0752-endpointslices/kep.yaml)). From 1.19 kube-proxy read them instead of Endpoints by default, and by then, Rob Scott of Google wrote, they had already been used to scale Services beyond 100,000 endpoints ([Scott, "Scaling Kubernetes Networking With EndpointSlices", 2020](https://kubernetes.io/blog/2020/09/02/scaling-kubernetes-networking-with-endpointslices/)).

**Where it's used today.** Every Kubernetes cluster relies on something doing kube-proxy's job: the Kubernetes documentation says every node runs a kube-proxy unless you have deployed an alternative component in its place ([Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/)). Amazon Elastic Kubernetes Service (EKS) deploys kube-proxy as an add-on on each Amazon Elastic Compute Cloud (EC2) node ([Amazon EKS: Managing kube-proxy](https://docs.aws.amazon.com/eks/latest/userguide/managing-kube-proxy.html)). Google Kubernetes Engine (GKE) Dataplane V2 uses Cilium instead of kube-proxy to implement Services ([GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2)). k3s, the distribution in these labs, runs kube-proxy inside its own process.

**Where this lesson fits.** This is the first lesson of the Service data planes module, in the Kubernetes area. It starts where `platform-kubernetes-services` stopped and goes under the hood: what a ClusterIP really is, what an EndpointSlice says, kube-proxy's contract and its three modes, the policies, conntrack, and what replacing kube-proxy means. The `svc-fabric` series then shows each piece on a running cluster, from `svc-fabric-endpointslices` to `svc-fabric-affinity-conntrack`; `svc-reading-ipvs` covers the third mode, and `svc-troubleshooting` closes the module.

## Before you start

- `platform-kubernetes-services` (required): a ClusterIP Service, the `KUBE-SERVICES`, `KUBE-SVC` and `KUBE-SEP` chains kube-proxy writes in iptables mode, CoreDNS and a NodePort. This lesson starts there and goes under the hood.
- `hostnet-firewall-nftables` (recommended): nftables tables, chains, hooks, sets and maps. kube-proxy's nftables mode is built from exactly those parts.
- `platform-kubernetes-pod-network` (recommended): flannel's overlay, which carries a pod's packet to another node once its destination is a pod address.

## The problem: many pods, one name to call

Picture a call center. Customers dial one number, and the call is put through to whichever agent is free. Agents come and go all day: they start a shift, go on a break, go home. Nobody tells the customers; the number never changes. Somewhere behind it, a switchboard keeps the list of agents who are on duty and puts each new call through to one of them.

A Kubernetes **Service** is that number. Pods are the agents: a Deployment starts and stops them, each one gets a new IP address, and none of them lives long. Clients need one address that stays put, and something must send each new connection to a pod that is ready for it. Kubernetes splits that job into three parts: the Service (the number), the **EndpointSlice** (the list of agents on duty) and **kube-proxy**, a program on every node that does the switchboard's work in the node's own kernel.

This lesson takes all three apart on Kubernetes 1.37, as k3s v1.37.4 runs it in the labs: what a ClusterIP really is, what an EndpointSlice says about each backend, what kube-proxy promises to do, its three modes and where each stands today, the Service types, the policies that narrow down the backends, and what "replacing kube-proxy" means.

```show
title: One number to call, whoever is on duty
text: Step through a client pod calling Service web twice, a pod being taken away, and a third call to the same address.
simplifies: Three of web's five pods are drawn, with their addresses from a trial run of svc-fabric-nftables. The switchboard stands for the rules kube-proxy writes on the client's own node, as the next sections show; the scale-down is an example.
stage:
  nodes:
    cli: {at: [40, 140], kind: host, label: "cli-w1"}
    svc: {at: [320, 140], kind: switchboard, label: "web 10.43.145.142"}
    p0: {at: [620, 40], kind: host, label: "web 10.42.0.3 (cp)"}
    p1: {at: [620, 140], kind: host, label: "web 10.42.1.4 (w1)"}
    p2: {at: [620, 240], kind: host, label: "web 10.42.2.4 (w2)"}
  links: [cli-svc, svc-p0, svc-p1, svc-p2]
tables:
  "web's endpoints (3 of 5)":
    columns: [address, node, ready]
    rows: [[10.42.0.3, cp, "true"], [10.42.1.4, w1, "true"], [10.42.2.4, w2, "true"]]
simulate:
  - caption: cli-w1 opens a connection to web's one stable address, 10.43.145.142 port 80. The switchboard puts it through to one of the pods on duty, here the one on cp.
    send: [{path: [cli, svc, p0], label: "→ 10.43.145.142:80"}]
    ports: {svc:p0: {text: picked, tone: ok}}
  - caption: "A second connection to the same address. This time it is put through to the pod on w2: each new connection gets a pick of its own."
    send: [{path: [cli, svc, p2], label: "→ 10.43.145.142:80"}]
    ports: {svc:p0: null, svc:p2: {text: picked, tone: ok}}
  - caption: The Deployment is scaled down and the pod on w1 is deleted. Its entry leaves the list of pods on duty. Nobody tells cli-w1.
    links: {svc:p1: down}
    ports: {svc:p2: null, svc:p1: {text: gone, tone: muted}}
    tables: {"web's endpoints (3 of 5)": {del: [10.42.1.4]}}
  - caption: cli-w1 calls the same address as before and reaches a pod that is still on the list. The address never changed; only the list behind it did.
    send: [{path: [cli, svc, p0], label: "→ 10.43.145.142:80"}]
    ports: {svc:p0: {text: picked, tone: ok}}
```

```quiz
question: "A rolling update replaces all five web pods, and every new pod gets a new address. What must cli-w1 change to keep reaching web?"
choices:
  - text: "Nothing: it keeps calling the Service's ClusterIP, and the list behind it is updated for it"
    correct: true
    why: "That is the Service's job. The EndpointSlice follows the pods, kube-proxy follows the EndpointSlice, and the ClusterIP stays put."
  - text: "It must look up the new pod addresses and connect to one of them"
    why: "That is the work a Service takes off the client. A client that remembers pod addresses breaks at every rollout."
  - text: "It must wait until its Service gets a new ClusterIP"
    why: "Replacing pods changes the endpoints, not the Service object, so its ClusterIP stays the same."
```

## Concepts for this lesson

- **Service**: a Kubernetes object that names a set of pods by a label selector and gives them one stable virtual address and port.
- **ClusterIP**: the Service's virtual address, taken from the Service network (`10.43.0.0/16` in k3s). No interface owns it.
- **Endpoint**: one backend of a Service: a pod's address, its port, and conditions that say whether it should get traffic.
- **EndpointSlice**: an object that lists up to 100 endpoints of one Service. A Service with more backends gets several slices.
- **Destination NAT (DNAT)**: network address translation that rewrites a packet's destination address and port, here from the ClusterIP to one pod's.
- **Connection tracking (conntrack)**: the kernel's table of every flow it has seen, with the NAT it applied, so that every later packet of the flow, and every reply, gets the same translation.
- **kube-proxy**: the node agent that watches Services and EndpointSlices and programs the node's kernel so that traffic to a Service reaches its endpoints.
- **Proxy mode**: which kernel feature kube-proxy uses for that: iptables, nftables, or IPVS (IP Virtual Server).
- **Service type**: what kind of address a Service gets: a ClusterIP only, a port on every node as well (NodePort), an outside load balancer's address as well (LoadBalancer), a Domain Name System (DNS) alias (ExternalName), or no virtual address at all (headless).
- **Socket load balancing**: picking the backend when a program opens its connection, inside the kernel's socket code, so that no packet needs its destination rewritten. It is how Cilium replaces kube-proxy for pods.

## A ClusterIP is a rule, not a machine

**The plain idea.** The call center's number doesn't ring on any desk. It exists only in the switchboard's wiring. A ClusterIP is the same: no pod, no node and no interface has it. It exists only as rules in each node's kernel that say "a packet for this address and port: change its destination to one of these pods".

**What happens to a packet.** A pod on w1 connects to Service `web`. Its packet leaves the pod with destination `10.43.75.191:80` and arrives at w1's own network stack through the pod's virtual Ethernet (veth) pair.

Before w1 even decides where to route it, kube-proxy's rule in the `prerouting` hook (a hook is a point in the kernel's packet path where rules can act) rewrites the destination to one pod, say `10.42.2.2:80` on w2. From then on it is an ordinary packet to a pod address, and flannel carries it to w2. The kernel records the translation in conntrack, so the reply from `10.42.2.2` is rewritten back on its way in: the client only ever sees `10.43.75.191`.

Two things follow, and the labs show both.

- **Nobody answers ARP for a ClusterIP.** The Address Resolution Protocol (ARP) asks "who has this address?" on a LAN, and no interface has a ClusterIP to say "me". It never needs to: the translation happens on the client's own node, before the packet goes anywhere. That is why a ClusterIP only works from inside the cluster, from a node or a pod.
- **The choice is made once per connection.** The rule picks a backend for the first packet of a connection. Every later packet of that connection follows the conntrack entry, not the rule. So changing the rules never moves a connection that is already open.

```show
title: A connection to a ClusterIP, from pod to pod
text: Step through a client pod on w1 opening a connection to Service web, and the reply coming back.
simplifies: One node per hop; the leaves, the spine and flannel's VXLAN header between w1 and w2 are drawn as one link, and the TCP handshake is one packet each way. The addresses are from a trial run of svc-fabric-endpointslices.
stage:
  nodes:
    cli: {at: [40, 140], kind: host, label: "cli-w1 10.42.1.2"}
    w1: {at: [320, 140], kind: router, label: "w1 (kube-proxy)"}
    w2: {at: [620, 140], kind: router, label: "w2"}
    web: {at: [900, 140], kind: host, label: "web pod 10.42.2.2"}
  links: [cli-w1, {w1-w2: fabric}, w2-web]
tables:
  "w1: conntrack":
    columns: [original, reply]
    rows: [["-", "-"]]
simulate:
  - caption: The client pod sends the first packet of a connection to the Service's ClusterIP, 10.43.75.191, port 80. Its default route sends it out of its eth0, into w1.
    send:
      - from: cli
        to: w1
        label: "SYN → 10.43.75.191:80"
        pdu: {proto: TCP SYN, src addr: 10.42.1.2, dst addr: 10.43.75.191, dst port: 80}
    ports: {cli:w1: {text: "dst 10.43.75.191", tone: info}}
  - caption: kube-proxy's rule on w1 matches the ClusterIP and port and picks one of the three backends at random. The kernel rewrites the destination to that pod and records the flow in conntrack.
    ports: {w1:w2: {text: DNAT, tone: warn}}
    tables: {"w1: conntrack": {set: [["10.42.1.2 → 10.43.75.191:80", "10.42.2.2:80 → 10.42.1.2"]]}}
  - caption: The packet now goes to a pod address, so ordinary routing applies. flannel takes it to w2, which hands it to the web pod.
    send:
      - path: [w1, w2, web]
        label: "SYN → 10.42.2.2:80"
        pdu: {proto: TCP SYN, src addr: 10.42.1.2, dst addr: 10.42.2.2, dst port: 80}
        new: [dst addr]
    ports: {w2:web: {text: delivered, tone: ok}}
  - caption: The web pod answers its client's real address. The reply arrives at w1, where conntrack recognizes it and rewrites the source back to the ClusterIP.
    send: [{path: [web, w2, w1], label: "SYN-ACK from 10.42.2.2"}]
    ports: {w1:w2: {text: "un-DNAT", tone: info}}
  - caption: The client sees an answer from 10.43.75.191, the address it called. Every further packet of this connection follows the conntrack entry to the same pod.
    send: [{from: w1, to: cli, label: "SYN-ACK from 10.43.75.191"}]
    ports: {cli:w1: {text: "from 10.43.75.191", tone: ok}}
```

```quiz
question: "cli-w1 on w1 opens a connection to the ClusterIP 10.43.75.191. On which node is the destination rewritten, and why does no node answer ARP for 10.43.75.191?"
choices:
  - text: "On w1, by kube-proxy's rule at the prerouting hook; after that the packet is addressed to a pod, so nobody is ever asked for the ClusterIP"
    correct: true
    why: "The translation happens on the client's own node as the packet enters it from the pod. The ClusterIP never appears on a wire, so no ARP request for it is ever sent."
  - text: "On the node that runs the chosen web pod, which answers ARP for the ClusterIP"
    why: "No node owns a ClusterIP. If the rewrite waited for the backend's node, w1 would have no idea where to send a packet for 10.43.75.191."
  - text: "On cp, the control plane node, which holds every Service address"
    why: "The control plane stores the Service object, but it carries no Service traffic. Every node translates its own pods' packets."
```

## EndpointSlices: the list of who is on duty

**The plain idea.** The switchboard needs a list: which agents are at their desks, which ones are about to leave, which ones are still finishing a call. The EndpointSlice is that list, kept up to date by the control plane and read by every node.

**Who writes it.** The **EndpointSlice controller** in the Kubernetes controller manager watches every Service with a selector and every pod. For each Service it keeps one or more EndpointSlices, labeled `kubernetes.io/service-name: <service>`. Each slice holds up to 100 endpoints by default; the controller manager's `--max-endpoints-per-slice` raises that to at most 1000. The older `Endpoints` object, one list per Service that Kubernetes truncates at 1000 endpoints, is deprecated since Kubernetes 1.33, and the API server warns when you read it.

**Why 100 to a slice.** The number is a compromise, and the EndpointSlice design proposal (Kubernetes Enhancement Proposal 752, KEP-752) explains both sides of it. Data from user clusters showed that more than 99% of Services have fewer than 100 endpoints, so for nearly every Service one slice holds the whole list.

Much smaller slices would cost the other way: with one endpoint per slice the controller could no longer batch changes, so creating, deleting or scaling a Service would mean many more writes to etcd, the cluster's store, and the proposal names etcd's write rate as a significant limiting factor ([KEP-752, FAQ](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices#faq)). Why the single list had to go at all is told in the platform-kubernetes-services lab.

<details class="deeper"><summary>Going deeper: what the EndpointSlice proposal turned down</summary>

KEP-752 also weighed keeping the one object and fixing around it: raising etcd's object size limit, batching or rate-limiting the controller's changes, batching the API server's watch notifications, or paging inside one object. Its verdict is that each gives only an incremental gain, the batching ones at the price of slower endpoint updates, and that all of them together would be as much work as slices or more, for a smaller improvement ([KEP-752, "Alternatives" and FAQ](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices#alternatives)).

</details>

**What an endpoint says.** Each entry has the pod's addresses, the node it runs on, its zone (copied from the node's `topology.kubernetes.io/zone` label), a reference to the pod, and three conditions. The first of them rests on a **readiness probe**: a check that the kubelet, the agent that runs the pods on each node, repeats against a container to learn whether it can take traffic ([Kubernetes: Pod Lifecycle](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/)).

| Condition | It means | It comes from |
|---|---|---|
| `serving` | the pod answers: its Ready condition is true | the pod's readiness probe, through the kubelet |
| `terminating` | the pod is shutting down | the pod has a deletion timestamp |
| `ready` | send it new traffic: serving and not terminating | the two above |

The split matters for one moment in a pod's life: while it shuts down. A pod you delete gets a **grace period**; if it has a `preStop` hook, the kubelet runs it before it sends the stop signal. During that time the pod may still answer perfectly well. Its endpoint then reads `serving: true, terminating: true, ready: false`. kube-proxy gives new connections only to ready endpoints, but the information that this one is still serving is there for the case where no ready one is left.

**Why conditions, and why three.** The old Endpoints object could say only ready or not ready about an address. KEP-752 points out that a pod's life has more states than that, graceful termination among them, so each endpoint got a structure of conditions to which more "can be added in the future without compatibility disruptions" ([KEP-752, FAQ](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices#faq)). The serving and terminating conditions came later, through KEP-1672, stable in Kubernetes 1.26 ([KEP-1672, kep.yaml](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/1672-tracking-terminating-endpoints/kep.yaml)).

Why not simply leave ready true while a pod drains? Andrew Sy Kim of Google, writing for that release, says serving means the same as ready except that it can be true while the pod terminates, and that ready stays false for every terminating pod "for compatibility reasons" ([Kim, "Advancements in Kubernetes Traffic Engineering", 2022](https://kubernetes.io/blog/2022/12/30/advancements-in-kubernetes-traffic-engineering/)). The effect: a program that reads only ready behaves as it always did, and one that knows the new conditions can tell a draining pod from a dead one.

```show
title: One endpoint's conditions through a pod's life
text: Step through the conditions of one web pod's endpoint as it starts, fails its probe, recovers, and is deleted.
simplifies: One endpoint of a three-pod Service; the other two stay ready throughout. The condition names and values are the ones the labs read with kubectl get endpointslice.
scene:
  type: table
  from: "svc-fabric-endpointslices trial, k3s v1.37.4 (EndpointSlice discovery.k8s.io/v1)"
tables:
  "endpoint 10.42.2.2 (web on w2)":
    columns: [condition, value, why]
    rows:
      - [serving, "false", "container starting"]
      - [terminating, "false", "not deleted"]
      - [ready, "false", "not serving yet"]
simulate:
  - caption: The pod has started, but its readiness probe hasn't passed yet. The endpoint is already in the slice, so the list shows the pod; it isn't ready, so kube-proxy leaves it out.
    mark: {"endpoint 10.42.2.2 (web on w2)": {ready: bad}}
  - caption: The probe passes. The kubelet sets the pod's Ready condition, and the controller turns the endpoint to serving and ready. kube-proxy adds it to the Service's backends on every node.
    tables: {"endpoint 10.42.2.2 (web on w2)": {set: [[serving, "true", "probe passes"], [ready, "true", "serving, not terminating"]]}}
    mark: {"endpoint 10.42.2.2 (web on w2)": {ready: ok}}
  - caption: The probe starts failing. The endpoint stays in the slice, but it is no longer serving or ready, so new connections go to the other two pods.
    tables: {"endpoint 10.42.2.2 (web on w2)": {set: [[serving, "false", "probe fails"], [ready, "false", "not serving"]]}}
    mark: {"endpoint 10.42.2.2 (web on w2)": {ready: bad}}
  - caption: The probe passes again and the endpoint is back. Then someone deletes the pod. It gets a deletion timestamp and runs its preStop hook, still answering.
    tables: {"endpoint 10.42.2.2 (web on w2)": {set: [[serving, "true", "probe passes"], [terminating, "true", "deletion timestamp set"], [ready, "false", "terminating"]]}}
    mark: {"endpoint 10.42.2.2 (web on w2)": {terminating: warn, ready: bad}}
  - caption: When the grace period or the hook ends, the container stops and the pod is gone. The controller removes the endpoint from the slice altogether.
    tables: {"endpoint 10.42.2.2 (web on w2)": {del: [serving, terminating, ready]}}
```

You read these conditions on a running Service, scale it, fail a probe and delete a draining pod in `svc-fabric-endpointslices`.

<details class="deeper"><summary>Going deeper: publishNotReadyAddresses, and Services with no selector</summary>

**`ready` isn't always "serving and not terminating".** The EndpointSlice documentation calls `ready` a shortcut for exactly that, with one exception: it is always `true` for a Service that sets `spec.publishNotReadyAddresses: true`. Such a Service asks to have its pods published whether they pass their readiness probe or not, so a pod whose probe fails still shows `ready: true` in that Service's slice, and kube-proxy, which reads `ready`, sends it traffic. Read `serving` too when a Service sets the field: there the probe's verdict is in `serving`, not in `ready`.

**A Service with no selector gets no slice from the controller.** The EndpointSlice controller only works on Services with a selector. For a Service without one, someone else writes the EndpointSlices, linked to the Service by the same `kubernetes.io/service-name` label, for example to put a database outside the cluster behind a Service name. kube-proxy can't tell the difference: it reads slices, not selectors.

**Endpoints mirroring.** Older tools write an `Endpoints` object for such a Service instead. The control plane's **EndpointSlice mirroring** copies most of them into EndpointSlices, so that kube-proxy still sees them. It skips an Endpoints object labeled `endpointslice.kubernetes.io/skip-mirror: "true"`, one whose Service doesn't exist or has a selector, and one with the leader-election annotation `control-plane.alpha.kubernetes.io/leader`; it mirrors at most 1000 addresses per subset. Mirroring is deprecated with the rest of the Endpoints API since 1.33: write EndpointSlices directly.

**One address family per slice.** A dual-stack Service gets separate slices for its IPv4 and its IPv6 endpoints. The first design had one address type that covered both, and KEP-752 records why that changed: it complicated consumers such as kube-proxy, which care about one family at a time, and Services were moving to separate handling per family anyway. So the beta API added the IPv4 and IPv6 address types, the controller writes only those, and the mixed type was made invalid for new slices ([KEP-752, "Splitting IP address type for better dual stack support"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices#splitting-ip-address-type-for-better-dual-stack-support)).

</details>

```quiz
question: "An endpoint of web shows serving true, terminating true, ready false. What is the pod doing, and does kube-proxy send it new connections?"
choices:
  - text: "It was deleted and is in its grace period, still answering; kube-proxy gives new connections only to ready endpoints while there are any"
    correct: true
    why: "Terminating means the pod has a deletion timestamp; serving means its probe still passes. kube-proxy keeps it out of new connections, and existing ones carry on through conntrack."
  - text: "It is starting up, and kube-proxy will add it once its probe passes"
    why: "A starting pod is not terminating. It would show serving false and terminating false until its probe passes."
  - text: "It failed its readiness probe, so kube-proxy has removed it from every node"
    why: "A failed probe turns serving to false. Here serving is true, and the reason ready is false is the terminating condition."
```

## The kube-proxy contract

**The plain idea.** Every node has its own copy of the switchboard. Each copy reads the same lists and wires the same rules into its own kernel, so a packet to a ClusterIP is translated on whichever node it starts from.

**What kube-proxy does.** kube-proxy runs once on every node (in k3s, inside the k3s process itself). Its job comes down to three promises:

1. **Watch.** It watches the API server for Services and EndpointSlices, and keeps only what concerns its node: the Services, their ready endpoints, and the policies that filter them for this node.
2. **Program.** It writes the node's packet-processing rules: for each Service port, a match on the ClusterIP (and the NodePort, the load-balancer addresses and any `externalIPs`, a field deprecated since 1.36: see the Service types below) and a DNAT to one of the endpoints; a source NAT (masquerade) where the reply would otherwise not come back through this node; and a reject or drop for traffic to a Service with no endpoints.
3. **Keep conntrack honest.** When a UDP backend goes away, existing conntrack entries would keep sending that flow's datagrams to it, because UDP has no handshake to end the flow. kube-proxy deletes those stale entries. Since Kubernetes 1.32 a "conntrack reconciler" compares the UDP flows in the table with the current endpoints after each sync and deletes the ones that point at a backend that is no longer serving (1.32 release notes: kube-proxy "cleans up only stale UDP flow entries", pull request 127318).

   kube-proxy leaves TCP entries alone, because TCP usually tells the client itself: a pod that shuts down cleanly closes its connections, and the client gets a FIN or a reset (RST) and opens a new one.

```mermaid
flowchart LR
  S["Service web<br/>selector app=web"] --> C["EndpointSlice controller<br/>(controller manager)"]
  P["pods with app=web<br/>and their Ready condition"] --> C
  C -->|"writes"| E["EndpointSlices<br/>kubernetes.io/service-name=web"]
  E -->|"watch"| K1["kube-proxy on cp"]
  E -->|"watch"| K2["kube-proxy on w1"]
  E -->|"watch"| K3["kube-proxy on w2"]
  K1 --> R1["cp's kernel rules"]
  K2 --> R2["w1's kernel rules"]
  K3 --> R3["w2's kernel rules"]
```

kube-proxy doesn't touch the packets itself. It writes rules once, and the kernel applies them to every packet at full speed. When the lists change, it rewrites what changed. That makes the mode, the kernel feature it writes to, the thing that decides how the node behaves with many Services.

```show
title: A new endpoint reaches every node's kernel
text: Step through a fourth web pod becoming ready, from the kubelet to kube-proxy's rules on two nodes.
simplifies: Two of the three kube-proxies are drawn; the third does the same. The pod address is an example from the lab's pod network.
scene:
  type: ladder
  from: "svc-fabric labs, k3s v1.37.4; the parties are the ones the kube-proxy documentation names"
  parties: [{kubelet: "kubelet (w2)"}, {api: "API server"}, {ctl: "slice controller"}, {kp1: "kube-proxy w1"}, {kp2: "kube-proxy w2"}]
simulate:
  - caption: The new pod's readiness probe passes on w2. The kubelet reports the pod's Ready condition to the API server.
    send: [{from: kubelet, to: api, label: "pod web-… Ready=True"}]
  - caption: The EndpointSlice controller sees the pod change and writes the Service's slice with a fourth endpoint, ready.
    send: [{from: api, to: ctl, label: "watch: pod changed"}, {from: ctl, to: api, label: "update slice: + 10.42.2.5"}]
  - caption: Every kube-proxy watches the slices. Each one gets the new version within moments.
    send: [{from: api, to: kp1, label: "watch: slice changed"}, {from: api, to: kp2, label: "watch: slice changed"}]
  - caption: Each kube-proxy writes the change into its own node's kernel. From now on, a new connection from either node can land on the fourth pod.
    mark: {kp1: {text: "rules: 4 backends", tone: ok}, kp2: {text: "rules: 4 backends", tone: ok}}
```

**When TCP isn't told.** A clean shutdown is the usual case, not the only one. If a backend pod or its whole node disappears without closing its connections (the node loses power, a cable is cut), nothing reaches the client. Its conntrack entry still points at the old pod address, kube-proxy doesn't clean TCP entries, and every segment the client sends goes to an address that no longer answers.

TCP then resends with a growing timer until it gives up: with Linux's default `tcp_retries2` of 15 that takes at least 924.6 seconds, more than a quarter of an hour. An application that sets its own timeouts (a read timeout, keepalives) finds out much sooner. Further consideration 1 of `svc-fabric-affinity-conntrack` asks exactly this.

<details class="deeper"><summary>Going deeper: hairpin traffic, a pod that calls its own Service</summary>

A web pod may call Service web itself, and the random pick may land on the very pod that called. The packet leaves the pod with source `10.42.2.4` and, after the DNAT, destination `10.42.2.4`: a packet from the pod to itself. If it arrived like that, the pod would answer itself directly inside its own network namespace, the reply would never pass the node's conntrack to be turned back into the ClusterIP, and the pod's socket, which is waiting for an answer from the ClusterIP, would not recognize it.

kube-proxy handles this "hairpin" case with source NAT: kube-proxy's source code describes the rule as handling "traffic that loops back to the originator". In iptables mode each endpoint's `KUBE-SEP` chain starts with a rule that marks packets from that endpoint's own address for masquerade, as on w2 in a run of the svc-fabric labs:

```text
-A KUBE-SEP-4RBIER3DGTW7ICXD -s 10.42.2.4/32 -m comment --comment "default/web:http" -j KUBE-MARK-MASQ
-A KUBE-SEP-4RBIER3DGTW7ICXD -p tcp -m comment --comment "default/web:http" -m tcp -j DNAT --to-destination 10.42.2.4:80
```

The pod then sees the request come from the node's address, and the reply goes back through the node, where conntrack undoes both translations. The node's network has to send the packet back out of the port it came in on, too: the Kubernetes "Debug Services" guide says the kubelet's `--hairpin-mode` must be `hairpin-veth` or `promiscuous-bridge` for a pod to reach itself through its Service's address, and names hairpin as the cause when it can't.

</details>

```quiz
question: "web's pod on w2 runs on a node that suddenly loses power. A client pod on w1 had an open TCP connection to web through the ClusterIP, and keeps sending on it. What does the client see?"
choices:
  - text: "No answer at all until TCP's retransmission timer gives up, unless the application has its own timeout"
    correct: true
    why: "Nobody is left to send a FIN or RST. The conntrack entry still sends the connection to the dead pod's address, and TCP retries for many minutes before it reports the failure."
  - text: "An immediate reset, because kube-proxy deletes the connection's conntrack entry"
    why: "kube-proxy's conntrack cleanup is for UDP flows only. TCP entries are left alone, so nothing tells the client at once."
  - text: "Nothing changes: the connection moves to another web pod"
    why: "A connection keeps the backend it got at its first packet. New connections go to the remaining pods; this one is stuck."
```

## Service types: what kube-proxy writes for each

**The plain idea.** A call center can have an internal extension, a public number that rings through to it, a number printed in an advertisement that a phone company routes to it, or an entry in the phone book that just says "call this other number instead". A Service's **type** says which of those it gets. For each one, kube-proxy writes something different, and for two of them it writes nothing at all.

| Type | What the Service gets | What kube-proxy writes on every node (nftables mode names) |
|---|---|---|
| `ClusterIP` (the default) | a virtual address from the Service network, reachable only from inside the cluster | an element in `service-ips` (ClusterIP, protocol, port) that goes to the Service's chain, and the address in the set `cluster-ips` |
| `NodePort` | a ClusterIP, plus one port on every node's addresses, by default from the range 30000–32767 | the ClusterIP's rules, plus an element in `service-nodeports` (protocol, port) for the node's addresses in `nodeport-ips` |
| `LoadBalancer` | a NodePort Service (unless `allocateLoadBalancerNodePorts: false`), plus an address that an outside load balancer, or a controller such as MetalLB, announces | the NodePort's rules, plus the load-balancer address in `service-ips` |
| `ExternalName` | a name only: the cluster's DNS answers the Service's name with a CNAME (canonical name) record pointing at the name in `externalName` | nothing: no ClusterIP, no rules. The Kubernetes documentation says "no proxying of any kind is set up" |
| headless (`clusterIP: None`) | no virtual address; with a selector, DNS answers the Service's name with the ready pods' own addresses | nothing: "kube-proxy does not handle these Services". The EndpointSlices are still written, for DNS |

The names in the last column are the ones in the table you read in `svc-fabric-nftables`; the map `service-ips` even carries the comment "ClusterIP, ExternalIP and LoadBalancer IP traffic". In iptables mode the same entries are rules in `KUBE-SERVICES` and `KUBE-NODEPORTS`. `platform-kubernetes-services` builds a headless Service and resolves it with CoreDNS, and `platform-kubernetes-bgp-fabric` gives a LoadBalancer Service an address with MetalLB and announces it to the fabric.

**External IPs, on their way out.** Any Service may also list `spec.externalIPs`: addresses that kube-proxy treats like its ClusterIP, the "ExternalIP" in that map comment. Kubernetes doesn't check who owns them. That is the security problem CVE-2020-8554 (CVE: Common Vulnerabilities and Exposures): anyone allowed to create Services can name somebody else's address, a server outside the cluster for example, and kube-proxy on every node then sends the cluster's traffic for that address to their pods.

The field is deprecated since Kubernetes 1.36, and the API server warns when it is used. The Kubernetes blog announcing it plans to switch it off in kube-proxy no earlier than 1.40 and to remove it no earlier than 1.43, and recommends the built-in admission controller `DenyServiceExternalIPs`, which rejects any Service that sets the field. Its alternatives: a LoadBalancer Service with a controller such as MetalLB, or a Gateway.

<details class="deeper"><summary>Going deeper: External IPs, why a deprecation and not a patch</summary>

The project's advisory, opened as an issue on December 4, 2020, credits Etienne Champetier of Anevia with the report and calls the problem "a design flaw that cannot be mitigated without user-facing changes". It says there was no patch, because an in-tree fix would need a breaking change, and the only mitigation offered then was to restrict who may use the field, with an admission webhook the project published ([kubernetes/kubernetes issue 97076](https://github.com/kubernetes/kubernetes/issues/97076)).

The 2026 deprecation notice gives the later reasoning: the API assumes every user in the cluster is fully trusted, the project had recommended disabling the field since 1.21, blocking it by default was then thought too large a breaking change, and there are now better alternatives ([Moisey and Winship, "Deprecation and removal of Service ExternalIPs", 2026](https://kubernetes.io/blog/2026/05/14/kubernetes-v1-36-deprecation-and-removal-of-service-externalips/)).

</details>

```show
title: Five Service types, and what each leaves in kube-proxy's table
text: Step through the types one by one and read what kube-proxy writes for each.
simplifies: One row per type; the lab examples are web and web-np from runs of the svc-fabric labs, and the svc-fabric cluster has no LoadBalancer, ExternalName or headless Service.
scene:
  type: table
  from: "svc-fabric-nftables (web) and svc-fabric-traffic-policy (web-np) runs, k3s v1.37.4"
tables:
  "Service types":
    columns: [type, lab example, kube-proxy writes]
    rows:
      - [ClusterIP, "web 10.43.145.142:80", "service-ips element + chain"]
      - [NodePort, "web-np 10.43.111.104, :30080", "+ service-nodeports element"]
      - [LoadBalancer, "none in svc-fabric", "+ its LB address in service-ips"]
      - [ExternalName, "none in svc-fabric", "nothing (DNS CNAME only)"]
      - [headless, "none in svc-fabric", "nothing (DNS: pod addresses)"]
simulate:
  - caption: A ClusterIP Service, web. kube-proxy adds 10.43.145.142 . tcp . 80 to the service-ips map, going to web's chain, which picks a pod.
    mark: {"Service types": {ClusterIP: ok}}
  - caption: A NodePort Service, web-np. It has a ClusterIP of its own, 10.43.111.104, with the same rules, and port 30080 on every node goes to the same chain through service-nodeports.
    mark: {"Service types": {NodePort: ok}}
  - caption: A LoadBalancer Service is a NodePort Service plus an address the outside load balancer uses. kube-proxy adds that address to service-ips, so a node translates it too.
    mark: {"Service types": {LoadBalancer: info}}
  - caption: An ExternalName Service is only a DNS alias. The client asks DNS, gets the other name back and connects there; kube-proxy has nothing to translate.
    mark: {"Service types": {ExternalName: muted}}
  - caption: A headless Service has no ClusterIP. DNS hands out the pods' own addresses, the client connects to one of them directly, and kube-proxy writes nothing. Two of the five types never touch the node's rules.
    mark: {"Service types": {headless: muted}}
```

```quiz
question: "A team creates an ExternalName Service db pointing at db.example.org, then looks for db in kube-proxy's nftables table on w1 and finds nothing. Is something broken?"
choices:
  - text: "No: an ExternalName Service is a DNS CNAME, so kube-proxy writes no rules for it"
    correct: true
    why: "The cluster's DNS answers db's name with db.example.org, and the client connects to that name's own address. There is no virtual address to translate."
  - text: "Yes: kube-proxy on w1 hasn't synced, because every Service gets an element in service-ips"
    why: "Only Services with a virtual address get one. ExternalName and headless Services have none."
  - text: "Yes: the Service needs a selector before kube-proxy will write its rules"
    why: "An ExternalName Service has no endpoints at all, with or without a selector; it only renames."
```

```quiz
question: "A user who may create Services in one namespace sets spec.externalIPs to the address of a company DNS server outside the cluster. Why is that a problem on a cluster without DenyServiceExternalIPs?"
choices:
  - text: "kube-proxy on every node will send the cluster's traffic for that address to the user's pods"
    correct: true
    why: "kube-proxy treats an external IP like a ClusterIP and does not check who owns it. That is CVE-2020-8554, and why the field is deprecated."
  - text: "It isn't: kube-proxy only accepts external IPs that a node owns"
    why: "Kubernetes doesn't manage or check external IPs; their safety is left to the cluster's administrators."
  - text: "The DNS server will stop answering, because Kubernetes takes its address away"
    why: "Nothing happens to the server itself. The harm is that traffic from inside the cluster to it is captured on the way."
```

## Three modes, and where each stands

**The plain idea.** Picture three ways to find a phone extension: read a printed list top to bottom, look the name up in an index, or hand the job to a separate department with its own phone system. kube-proxy's three modes are those three ways.

**All three sit on netfilter.** Every mode programs netfilter, the Linux kernel's framework of hooks where packets can be filtered, translated and tracked. iptables and nftables are two generations of rules on those hooks, and nftables is the newer. The Introduction tells where they came from and how iptables became kube-proxy's default.

**iptables mode, the default.** kube-proxy writes NAT rules in iptables. The chain `KUBE-SERVICES` has one rule per Service port; a packet tries them in order until one matches the ClusterIP and port. That rule jumps to a `KUBE-SVC-…` chain, which picks an endpoint with random probabilities, and on to one `KUBE-SEP-…` chain per endpoint that does the DNAT. Here is web, five pods, as w2 had it in a lab run (the `KUBE-SERVICES` rule, the `KUBE-SVC` chain, and one of the five `KUBE-SEP` chains):

```text
-A KUBE-SERVICES -d 10.43.145.142/32 -p tcp -m comment --comment "default/web:http cluster IP" -m tcp --dport 80 -j KUBE-SVC-CDGGSHYLG3RE2FKL
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.0.3:80" -m statistic --mode random --probability 0.20000000019 -j KUBE-SEP-KHNSQKPVDQB2LPD3
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.0.4:80" -m statistic --mode random --probability 0.25000000000 -j KUBE-SEP-5TE5A2WL6IRJGX2H
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.1.4:80" -m statistic --mode random --probability 0.33333333349 -j KUBE-SEP-LIBJP35GQCB3JG5U
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.1.5:80" -m statistic --mode random --probability 0.50000000000 -j KUBE-SEP-ZUYO7INZSZANAXIL
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.2.4:80" -j KUBE-SEP-4RBIER3DGTW7ICXD
-A KUBE-SEP-4RBIER3DGTW7ICXD -p tcp -m comment --comment "default/web:http" -m tcp -j DNAT --to-destination 10.42.2.4:80
```

The probabilities are how an ordered list picks fairly: the first rule takes a fifth of the connections, the next a quarter of what is left, then a third, then half, and the last all the rest. The Kubernetes blog on nftables mode explains the cost: the time to find a Service's rule in `KUBE-SERVICES` grows with the number of Services, so the first packet of a connection gets slower as the cluster grows, and a change means rewriting large rule sets.

**nftables mode.** kube-proxy writes one nftables table of its own, `ip kube-proxy` (and `ip6 kube-proxy`). Instead of a list of rules, it keeps a **verdict map**, `service-ips`: a lookup table keyed by address, protocol and port whose value is "go to this Service's chain". One lookup finds the Service however many there are; the blog calls it "roughly O(1)", against iptables' O(n).

The Service's chain then picks a backend with `numgen random mod 5`, a random number from 0 to 4 that indexes a map of the five pods. The same web Service, on w1 in nftables mode (its map shortened to web's element):

```text
	map service-ips {
		type ipv4_addr . inet_proto . inet_service : verdict
		comment "ClusterIP, ExternalIP and LoadBalancer IP traffic"
		elements = { 10.43.145.142 . tcp . 80 : goto service-SUSTUHLJ-default/web/tcp/http, … }
	}
	chain service-SUSTUHLJ-default/web/tcp/http {
		meta l4proto tcp dnat ip to numgen random mod 5 map { 0 : 10.42.0.3 . 80, 1 : 10.42.0.4 . 80, 2 : 10.42.1.4 . 80, 3 : 10.42.1.5 . 80, 4 : 10.42.2.4 . 80 }
	}
```

**Why a table of its own.** iptables has fixed tables and chains, nat and PREROUTING among them, that every program on the node shares. nftables has none: the nftables proposal for kube-proxy (KEP-3866) notes that each user is expected to create its own tables and leave other components' tables alone, so restarting firewalld in nftables mode flushes only firewalld's table, where in iptables mode it flushed every rule ([KEP-3866, "Tables"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#tables)).

Dan Winship of Red Hat names a second gain on the Kubernetes blog: with private tables there is no global lock for the components to contend for, so kube-proxy's updates go through more efficiently ([Winship, "NFTables mode for kube-proxy", 2025](https://kubernetes.io/blog/2025/02/28/nftables-kube-proxy/)). The cost is that a private table isn't a private path: every table's chains at a hook still see the packet, in priority order.

nftables mode was alpha in Kubernetes 1.29, beta in 1.31 and generally available (GA) in 1.33. It needs Linux kernel 5.13 or later, and the blog advises against hosts whose `nft` command is older than 1.0.0. It is not the default: through Kubernetes 1.38 the default is still iptables, and the documentation says only that a future version will change it, and advises every cluster to name its mode explicitly so that an upgrade doesn't switch it unexpectedly.

The one firm recommendation is for IPVS users: the blog that schedules IPVS mode's removal recommends nftables mode on Kubernetes 1.36 or later with kernel 5.13 or later, because some performance and scaling fixes made after 1.33 were not backported. One difference you meet in the labs: in nftables mode a NodePort answers only on the node's primary addresses (`--nodeport-addresses primary` is its default), where iptables mode answers on every local address.

**IPVS mode.** IPVS is the Linux kernel's own transport-layer load balancer, from the Linux Virtual Server project. kube-proxy used it to make each Service a virtual server with its endpoints as real servers. It is deprecated since Kubernetes 1.35, and the plan is to switch it off by default in 1.40 and remove it after that. `svc-reading-ipvs` covers what it did and why it is going.

```show
title: Finding a Service's rule, list against map
text: Step through the first packet of a connection to Service web in iptables mode and in nftables mode, on a node with 40 Services.
simplifies: Three of the 40 Services are drawn; the rules are the ones from the trial run, trimmed. The point is the order of the work, not its speed; the blog gives the measurements.
scene:
  type: lanes
  from: "svc-fabric-nftables trial, k3s v1.37.4: web plus 30 extra Services plus the cluster's own"
  lanes: [{ipt: "iptables mode"}, {nft: "nftables mode"}]
  slots: [{s1: "Service 1"}, {s2: "Service 2"}, {more: "… 37 more"}, {web: "web's rule"}, {ep: "pick a pod"}]
simulate:
  - caption: In iptables mode the packet starts at the top of KUBE-SERVICES and tries the first Service's rule. Not its ClusterIP, so on to the next.
    pins: {now: s1}
    mark: {ipt.s1: {text: "no match", tone: muted}}
  - caption: And the next. Each rule compares the destination address and port.
    pins: {now: s2}
    mark: {ipt.s2: {text: "no match", tone: muted}}
  - caption: It keeps going through the list. A packet for the last Service in the list tries every rule before it.
    pins: {now: more}
    mark: {ipt.more: {text: "37 × no match", tone: warn}}
  - caption: At last a rule matches web's ClusterIP and port and jumps to KUBE-SVC-…, which picks a KUBE-SEP chain with its probabilities.
    pins: {now: web}
    mark: {ipt.web: {text: "match", tone: ok}, ipt.ep: {text: "DNAT", tone: ok}}
  - caption: In nftables mode the packet's address, protocol and port are one key into the service-ips map. One lookup lands on web's chain, whichever position web has, and numgen picks the pod.
    mark: {nft.web: {text: "1 lookup", tone: ok}, nft.ep: {text: "numgen → DNAT", tone: ok}, nft.s1: {text: "skipped", tone: muted}, nft.s2: {text: "skipped", tone: muted}, nft.more: {text: "skipped", tone: muted}}
```

You switch kube-proxy to nftables mode node by node and read its table in `svc-fabric-nftables`.

<details class="deeper"><summary>Going deeper: "iptables is slow" is partly dated, and which addresses a NodePort answers on</summary>

**Partial syncs in iptables mode.** Two different costs hide behind "iptables doesn't scale": the walk a first packet makes through `KUBE-SERVICES`, and the work of rewriting the rules when something changes. Before, kube-proxy wrote out every Service's and every endpoint's rules on each sync. Kubernetes Enhancement Proposal 3453, "Minimizing iptables-restore input size", changed that, so that it writes only the chains of Services whose Service or EndpointSlice objects changed since the last sync: alpha in 1.26, beta in 1.27 and stable in 1.28, behind the feature gate (a switch that turns one Kubernetes feature on or off) `MinimizeIPTablesRestore`.

Since 1.28 the documentation says iptables mode makes updates "only" where Services or EndpointSlices "have actually changed". Its advice on the old tuning knob follows: the default `minSyncPeriod` of 1 second, the shortest time between two syncs, "should work well in most clusters", and old overrides can go. What partial syncs don't change is the walk: `KUBE-SERVICES` is still a list, tried in order. That part only nftables mode's verdict map fixes.

**`--nodeport-addresses`.** This option of kube-proxy says on which of the node's addresses a NodePort answers. In iptables mode the default is every local address. In nftables mode the default is `primary`: the node's primary IPv4 and IPv6 addresses only. You see it in the set `nodeport-ips`, which held only `192.168.1.11` on w1 and only `192.168.2.12` on w2 in the lab run, although both nodes have more addresses (their pod-network interfaces, for one).

A NodePort on `127.0.0.1` works in nftables mode only with the feature gate `KubeProxyNFTablesLocalhostNodePorts` and `--nodeport-addresses primary,localhost`. So a script on a node that calls `localhost:<nodePort>` can stop working when the node is switched from iptables to nftables mode.

**Why the default changed.** KEP-3866 describes iptables mode's habit of opening NodePorts on every local address as ranging from "intended-but-unexpected" (users reaching NodePorts from the management network) to "clearly-just-wrong" (NodePorts answering on load-balancer addresses). Localhost NodePorts were worse: to translate a packet addressed to 127.0.0.1 and send it off the node, kube-proxy has to set the kernel option route_localnet, which opened a security hole, CVE-2020-8558, that kube-proxy then had to close again with rules of its own.

The proposal reports that only one real use case had been presented in discussions, and decided not to support localhost NodePorts in the new mode ([KEP-3866, "Localhost NodePorts" and "NodePort Addresses"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#localhost-nodeports)). Today's documentation offers them only behind the feature gate above.

**The hole itself.** The National Vulnerability Database (NVD) entry describes CVE-2020-8558 in the kubelet and kube-proxy of several release lines up to 1.18.3: services bound to 127.0.0.1 on a node, generally thought reachable only by processes on the same host, could be reached by other hosts on the same LAN, or by containers on the same node ([NVD: CVE-2020-8558](https://nvd.nist.gov/vuln/detail/CVE-2020-8558)). Winship's blog puts the general rule in one line: because nftables mode is opt-in, it was the chance to fix defaults that were "less secure, less performant, or less intuitive" without breaking users who weren't expecting changes.

</details>

<details class="deeper"><summary>Going deeper: the other ways out of iptables that the nftables proposal turned down</summary>

**The iptables commands on nftables.** Since version 1.8.0 in 2018 the iptables tools have had a mode that writes to the kernel's nftables interface while keeping iptables' commands, and by 2022 most distributions used it. KEP-3866 explains why that didn't help: the mode adds no new syntax, so maps and the other nftables features stay out of reach, and the compatibility constraints of the iptables commands keep them from many of nftables' performance gains ([KEP-3866, "The nf_tables mode of /sbin/iptables will not save us"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#motivation)).

**Fixing the ipvs mode.** The ipvs mode uses the iptables interface heavily besides IPVS, so it doesn't escape the distributions' move away from iptables. It would have to become IPVS plus nftables, and then, the proposal argues, there would be little reason to keep IPVS for the load balancing, since "IPVS, like iptables, is no longer an actively-developed technology" ([KEP-3866, "Alternatives"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#alternatives)).

**One table for both families.** nftables has an inet family that holds IPv4 and IPv6 rules together, and kube-proxy could have used one inet table. The proposal says it wouldn't simplify much: no nftables data type holds either an IPv4 or an IPv6 address, so the sets and maps would still be separate, and Kubernetes' dual-stack Service semantics are easiest to implement with the two families handled apart. Hence the two tables, ip kube-proxy and ip6 kube-proxy ([KEP-3866, "Tables"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#tables)).

</details>

```quiz
question: "A cluster grows from 50 Services to 5,000. In iptables mode, what gets worse for the first packet of each new connection, and what does nftables mode do instead?"
choices:
  - text: "In iptables mode the packet tries the KUBE-SERVICES rules one by one until one matches; nftables mode looks the address, protocol and port up in one verdict map"
    correct: true
    why: "A list is walked in order, so the walk grows with the number of Service ports. A map lookup finds web's chain in one step however many Services there are."
  - text: "Nothing gets worse since partial syncs in 1.28"
    why: "Partial syncs make rewriting the rules cheaper after a change. The first packet still walks KUBE-SERVICES in order."
  - text: "Every packet of every connection walks the list, in both modes"
    why: "Only a connection's first packet goes through the NAT rules. Later packets follow the conntrack entry, in either mode."
```

```quiz
question: "Your clusters run kube-proxy without a mode in its configuration, in iptables mode today. What does the documentation advise before the next upgrades?"
choices:
  - text: "Set the mode explicitly, because a future version will change the default to nftables"
    correct: true
    why: "The default is iptables through 1.38, and the documentation warns that a future version changes it. Naming the mode keeps an upgrade from switching it under you."
  - text: "Switch to IPVS mode, which needs no kernel support"
    why: "IPVS mode is deprecated since 1.35 and planned to be removed; it is the mode you move away from."
  - text: "Nothing: the default never changes between versions"
    why: "The documentation says plainly that a future version will make nftables the default."
```

## Policies: which endpoints a node uses

**The plain idea.** A call center with offices in two cities may want a caller put through to an agent in their own city, if one is free. Kubernetes has three fields on the Service that narrow down which endpoints a node's kube-proxy uses.

| Field | Values | What a node does with it |
|---|---|---|
| `internalTrafficPolicy` | `Cluster` (default), `Local` | `Local`: traffic from inside the cluster goes only to endpoints on the same node; with none there, it is dropped. GA since 1.26 |
| `externalTrafficPolicy` | `Cluster` (default), `Local` | for NodePort and load-balancer traffic. `Local`: only this node's endpoints, and no source NAT, so the pod sees the client's real address |
| `trafficDistribution` | `PreferSameZone`, `PreferSameNode` (and the deprecated `PreferClose`) | a preference, not a rule: the EndpointSlice controller adds hints (`forZones`, `forNodes`), and kube-proxy uses the endpoints hinted for its own zone or node when there are any. The field is GA since 1.33; the two `PreferSame…` values since 1.35 |

The zone comes from the node label `topology.kubernetes.io/zone`. In the labs the nodes carry `rack1` (cp, w1) and `rack2` (w2), so "same zone" means "same rack". All three change only which backends a node's rules list; the DNAT is the same. You try each one in `svc-fabric-traffic-policy`.

The three behave very differently when the preferred endpoints run out, so here is each one at work, with what a run of `svc-fabric-traffic-policy` showed.

**Worked example: internalTrafficPolicy Local means "here or nowhere".** Service `web-local` has the same selector as web and `internalTrafficPolicy: Local`. Its EndpointSlice lists every ready web pod in the cluster, exactly like web's: the policy isn't applied in the slice but by each node's kube-proxy. On w1 the Service's ClusterIP goes to a chain that lists only w1's two pods:

```text
	chain local-MW3VTDQO-default/web-local/tcp/http {
		meta l4proto tcp dnat ip to numgen random mod 2 map { 0 : 10.42.1.2 . 80, 1 : 10.42.1.5 . 80 }
	}
```

All twelve requests from cli-w1 landed on w1's pods, and all twelve from cli-w2 on w2's one ready pod. Now picture w2's last ready pod gone: cli-w2's requests to web-local fail, although four good pods run in the other rack. The documentation is blunt: with `Local` and no node-local endpoint, "traffic is dropped by kube-proxy". That is right for a per-node agent, such as a log collector, where reaching another node's copy would be wrong, and wrong for anything else.

**Worked example: externalTrafficPolicy Local keeps the user's address.** Service `web-np` is a NodePort on port 30080 with `externalTrafficPolicy: Local`. The users' machine `client` (`192.168.20.100`) calls it on each node's address, and each node answers from its own pods: the web page reports `web-66986cf49-hklj4 on w2 from 192.168.20.100`, the user's real address.

Switched to `Cluster`, w2 sent the same requests to pods on all three nodes, and those pods saw `10.42.2.0` or `10.42.2.1`, w2's own pod-network addresses: w2 had masqueraded the packets so that the replies would come back through it. With `Local` there's no hop to another node and no masquerade; the price is that a node without a ready web pod drops the connection.

So a LoadBalancer Service with `Local` also gets a `healthCheckNodePort`, a port on every node that answers at `/healthz`. The load balancer checks it on each node; a node with no local endpoint fails the check and is taken out of rotation.

**Why a terminating pod may still get traffic.** The health check left a gap, and KEP-1669 ("Proxy Terminating Endpoints") describes it. During a rolling update, a node's last pods for a Service may all be terminating, so not ready, before the load balancer's next health check notices. The load balancer still sends users to that node, and kube-proxy, with no ready local endpoint, drops their traffic. The fewer pods per node and the longer the check interval, the worse it gets ([KEP-1669, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/1669-proxy-terminating-endpoints#motivation)).

The fix, on by default since 1.26, is the fallback in the EndpointSlice section above: kube-proxy sends such traffic to the local pods that are terminating but still serving, and fails the health check at the same time, so the load balancer stops sending new connections while existing ones finish ([Kim, 2022](https://kubernetes.io/blog/2022/12/30/advancements-in-kubernetes-traffic-engineering/)).

**Worked example: trafficDistribution is a preference with a fallback.** Service `web-near` has `trafficDistribution: PreferSameZone`. The controller wrote a hint on every ready endpoint naming its own zone: `forZones: rack1` on the four pods in rack 1, `rack2` on the one in rack 2. On w2, web-near's chain had a single destination, `dnat to 10.42.2.4:80`, the only rack 2 pod, and all twelve requests from cli-w2 stayed in the rack.

Take that pod away and nothing fails: w2 falls back to rack 1's pods, across the spine. `PreferSameNode` works the same way one level down: the node's own endpoints first, then the zone's, then the whole cluster's.

Two cautions from the documentation: an `internalTrafficPolicy` or `externalTrafficPolicy` of `Local` takes precedence over `trafficDistribution` for its kind of traffic, and the preference ignores load, so one pod in a quiet rack may get all of that rack's traffic.

```show
title: The same Service from w2, three policies
text: Step through which of web's three pods a client pod on w2 may reach under each policy, then a user outside the cluster calling w2's NodePort.
simplifies: One ready web pod per node; the rules are drawn as the backends each node's kube-proxy lists. The client's address is the one in svc-fabric-traffic-policy.
stage:
  nodes:
    cli: {at: [40, 60], kind: host, label: "cli-w2"}
    w2: {at: [300, 60], kind: router, label: "w2 rack2"}
    w1: {at: [560, 160], kind: router, label: "w1 rack1"}
    cp: {at: [560, 260], kind: router, label: "cp rack1"}
    p2: {at: [300, 200], kind: host, label: "web on w2"}
    p1: {at: [840, 160], kind: host, label: "web on w1"}
    p0: {at: [840, 260], kind: host, label: "web on cp"}
    client: {at: [40, 280], kind: host, label: "client 192.168.20.100"}
  links: [cli-w2, w2-p2, w2-w1, w2-cp, w1-p1, cp-p0, client-w2]
tables:
  "w2's backends for the Service":
    columns: [policy, backends]
    rows: [["Cluster (default)", "cp, w1, w2"]]
simulate:
  - caption: With the defaults, w2's kube-proxy lists all three pods, so a new connection can go to any of them, two of them in the other rack.
    send: [{path: [cli, w2, w1, p1], label: "any of 3"}]
  - caption: internalTrafficPolicy Local. w2 lists only the pod on w2 itself; the other nodes' pods are not an option.
    send: [{path: [cli, w2, p2], label: "local only"}]
    ports: {w2:w1: {text: "not used", tone: muted}, w2:cp: {text: "not used", tone: muted}}
    tables: {"w2's backends for the Service": {set: [["internalTrafficPolicy: Local", "w2"]]}}
  - caption: trafficDistribution PreferSameZone. The controller hints each endpoint for its own zone; w2 is in rack2, and only w2's pod is in rack2. If that pod went away, w2 would fall back to all of them.
    send: [{path: [cli, w2, p2], label: "same rack"}]
    tables: {"w2's backends for the Service": {set: [["PreferSameZone (rack2)", "w2 (else all)"]]}}
  - caption: externalTrafficPolicy Local, for traffic from outside. The client calls w2's NodePort; w2 uses only its own pod and doesn't masquerade, so the pod sees 192.168.20.100. Without a ready pod on w2, the connection would be dropped.
    send: [{path: [client, w2, p2], label: "from 192.168.20.100"}]
    ports: {w2:client: {text: "no SNAT", tone: ok}}
    tables: {"w2's backends for the Service": {set: [["externalTrafficPolicy: Local", "w2 (else drop)"]]}}
```

<details class="deeper"><summary>Going deeper: topology-aware routing, the older way to keep traffic in a zone</summary>

Before `trafficDistribution`, Kubernetes had **topology-aware routing**, switched on per Service with the annotation `service.kubernetes.io/topology-mode: Auto`. It writes the same kind of `forZones` hints into the EndpointSlices, and kube-proxy follows them the same way, but it decides them differently. The documentation compares the two: `Auto` "attempts to distribute traffic proportionally across zones based on allocatable CPU resources" (CPU: central processing unit).

`PreferSameZone` is simpler and more predictable: a zone's endpoints get that zone's traffic, and keeping them from being overloaded is up to you. If a Service has both, the annotation set to `Auto` takes precedence over `trafficDistribution`. Cilium's kube-proxy replacement follows both kinds of hints too, when its option `loadBalancer.serviceTopology` is on.

**Three tries at the same wish.** The first was a Service field, topologyKeys (KEP-536, created October 24, 2018): an ordered list of preferences such as this node, then this zone, then anywhere.

The traffic distribution proposal (KEP-4444) records the limits that came with its deprecation in 1.21: it left implementations no room to decide for themselves, for example to avoid overloaded endpoints, and its arbitrary keys in arbitrary order could ask for routing that was very hard or impossible to build ([KEP-4444, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/4444-service-traffic-distribution#motivation)). Its successors were the Auto annotation above, which let the implementation pick its own heuristic, and internalTrafficPolicy for the strict same-node case.

**What the second try missed.** By the same proposal's account, Auto gave users less control and was less predictable: users filed issues that hints weren't being applied or didn't work as they expected, and some users wanted predictable zone routing even at the risk of overloading an endpoint. internalTrafficPolicy Local has no fallback at all; a softer PreferLocal value was in its first proposal and was dropped.

So trafficDistribution (KEP-4444, created January 26, 2024, stable in 1.33) is deliberately only a preference that an implementation may honor, never a guarantee. KEP-3015 later renamed PreferClose to PreferSameZone, because any attempt to stretch the meaning of "close" would "inevitably have either too many false positives or too many false negatives" ([KEP-3015, "Summary"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3015-prefer-same-node#summary)).

</details>

```quiz
question: "web-local has internalTrafficPolicy Local, and w2's only ready web pod fails its probe. What happens to cli-w2's requests to web-local, and how would that differ for web-near, which has trafficDistribution PreferSameZone?"
choices:
  - text: "web-local's are dropped; web-near's go to rack 1's pods instead"
    correct: true
    why: "Local allows only node-local endpoints, with no fallback. PreferSameZone is a preference: with no endpoint hinted for rack2, kube-proxy uses all of them."
  - text: "Both go to rack 1's pods"
    why: "That is the fallback trafficDistribution has. internalTrafficPolicy Local has none: no local endpoint means no connection."
  - text: "Both are dropped until w2's pod is ready again"
    why: "Only Local drops. A preference that can't be met falls back to the cluster's other endpoints."
```

```quiz
question: "Suppose web-np were a LoadBalancer Service with externalTrafficPolicy Local, and cp had no ready web pod. How does the outside load balancer avoid sending users to cp?"
choices:
  - text: "It checks the Service's healthCheckNodePort on every node, and cp fails the check because it has no local endpoint"
    correct: true
    why: "The health check port answers on each node with whether it has local endpoints. A node without one is taken out of the load balancer's rotation."
  - text: "cp forwards the users to w1 or w2"
    why: "With Local, a node never forwards outside traffic to another node; that is what keeps the client's address."
  - text: "It doesn't need to: kube-proxy on cp answers with a redirect to a node that has a pod"
    why: "kube-proxy only translates packets; it sends no redirects. Without the health check, cp would drop those users' connections."
```

## Connection tracking: the first packet decides

**The plain idea.** Once the switchboard has put your call through to an agent, you stay with that agent until you hang up. The kernel's conntrack table is the record of who is talking to whom, and it is why a connection keeps its backend.

**One record under every mode.** Netfilter's tables for filtering and for NAT are built on its hooks, and connection tracking is a module of its own that the NAT subsystem always requires; conntrack keeps a record of each connection, with one entry per direction, and NAT uses it ([Neira Ayuso, "Netfilter's Connection Tracking System"](https://people.netfilter.org/pablo/docs/login.pdf)). That split is what every kube-proxy mode builds on: the rules choose a backend once, and conntrack applies the choice to everything that follows.

**An entry, read.** Each entry has two directions. Here is a UDP flow from a client pod to a Service, from a lab run (the affinity and conntrack step), as `conntrack -L` prints it:

```text
udp      17 115 src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000 src=10.42.0.5 dst=10.42.1.3 sport=9000 dport=40000 [ASSURED] mark=0 use=1
```

| Part | Says |
|---|---|
| `udp 17` | the protocol, by name and number |
| `115` | seconds until the entry expires unless more packets come |
| `src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000` | the original direction: what the client sent, to the ClusterIP |
| `src=10.42.0.5 dst=10.42.1.3 sport=9000 dport=40000` | the reply direction the kernel expects: from the pod it chose. That is where the DNAT shows |
| `[ASSURED]` | traffic was seen both ways, so the entry is kept longer |

The Linux defaults for UDP are 30 seconds for a flow seen one way and 120 seconds once it is a "stream" (`nf_conntrack_udp_timeout` and `nf_conntrack_udp_timeout_stream`). Every datagram resets the timer.

A client that keeps sending from the same source port, as some DNS resolvers do, keeps its entry, and its backend, forever. If that backend vanishes and nobody deletes the entry, every datagram goes to an address that no longer answers. That is the stale entry, and that is why kube-proxy cleans UDP entries up. `conntrack -D` deletes entries by hand, for the cases kube-proxy doesn't cover; `svc-fabric-affinity-conntrack` shows you one.

```show
title: A UDP flow outlives its backend
text: Step through one client's UDP flow when the pod behind it is deleted, with and without the cleanup kube-proxy does.
simplifies: Two backends; the timer and the second node's rules are left out. The pod addresses are from a trial run of svc-fabric-affinity-conntrack.
stage:
  nodes:
    cli: {at: [40, 140], kind: host, label: "cli-w1 :40000"}
    w1: {at: [320, 140], kind: router, label: "w1 conntrack"}
    a: {at: [620, 60], kind: host, label: "echo 10.42.2.6"}
    b: {at: [620, 240], kind: host, label: "echo 10.42.0.7"}
  links: [cli-w1, w1-a, w1-b]
tables:
  "w1: conntrack":
    columns: [flow, backend]
    rows: [[":40000 → 10.43.100.53:9000", "10.42.2.6"]]
simulate:
  - caption: Every datagram from port 40000 matches the same conntrack entry, so all of them go to 10.42.2.6.
    send: [{path: [cli, w1, a], label: "datagram"}]
    ports: {w1:a: {text: "entry", tone: info}}
  - caption: The pod 10.42.2.6 is deleted. Its endpoint leaves the slice and the rules; the entry is still there.
    ports: {w1:a: {text: "pod gone", tone: bad}}
  - caption: Without cleanup, the next datagram still follows the entry, to an address nobody holds. The client waits for answers that never come, and its own sending keeps the entry alive.
    send: [{path: [cli, w1, a], label: "datagram", drop: "stale entry"}]
  - caption: kube-proxy's reconciler finds the entry pointing at a backend that is no longer serving and deletes it. The next datagram goes through the rules again and lands on the pod that is left.
    send: [{path: [cli, w1, b], label: "datagram"}]
    ports: {w1:a: null, w1:b: {text: "new entry", tone: ok}}
    tables: {"w1: conntrack": {set: [[":40000 → 10.43.100.53:9000", "10.42.0.7"]]}}
```

```quiz
question: "A DNS client keeps sending from the same UDP source port, and the CoreDNS pod it was talking to is deleted. What would happen to its queries if nothing cleaned up conntrack?"
choices:
  - text: "They would keep following the old entry to the deleted pod's address and get no answers, and each query would keep the entry alive"
    correct: true
    why: "Every datagram resets the entry's timer, so it never expires while the client keeps asking. That is the stale entry kube-proxy's reconciler deletes for UDP backends that leave."
  - text: "The next query would go through the rules again and reach a new CoreDNS pod"
    why: "Only a packet with no conntrack entry goes through the rules. This flow has one, and it still points at the old pod."
  - text: "The client would get an error at once and switch to TCP"
    why: "UDP has no handshake and no reset to tell the client anything. Its queries simply go unanswered."
```

## What "replacing kube-proxy" means

**The plain idea.** Go back to the switchboard. kube-proxy's way is an operator who reroutes every call as it comes in: the caller dials the main number, and the operator changes where each call goes. Another way is to look the agent up while the caller is still dialing and connect the line straight to the agent's desk, so there is nothing left to reroute afterwards. Both keep the same promise to the customers.

"Replacing kube-proxy" means keeping the contract above (watch Services and EndpointSlices, translate Service traffic on every node, clean up after backends that leave) with a different program and a different mechanism. The best-known one is Cilium, a network plugin whose data plane runs as extended Berkeley Packet Filter (eBPF) programs: small programs the kernel checks and then runs at its own hooks.

**What stays the same.** The Kubernetes side doesn't change: the control plane still allocates ClusterIPs and NodePorts and writes EndpointSlices, and the conditions and policies from this lesson mean the same. Cilium's documentation lists Services of type ClusterIP, NodePort and LoadBalancer, `externalIPs`, `sessionAffinity`, `internalTrafficPolicy` and `externalTrafficPolicy` as handled by its kube-proxy replacement, and it follows the same EndpointSlice hints for `trafficDistribution`. What changes is the program on each node that turns those objects into kernel state, and so where you look.

**Socket load balancing: translate at `connect()`.** kube-proxy translates packets: the first packet meets the DNAT at the `prerouting` or `output` hook, and conntrack rewrites every later packet and reply. For a pod's own connections, Cilium translates the connection instead: its documentation describes a program at the socket hooks that runs when the pod calls `connect()` (for TCP and connected UDP), `sendmsg()` or `recvmsg()` (for UDP).

If the destination is a Service address, the program picks a backend there and then, and "the corresponding kernel socket is actually connected to the backend address". Even the first packet leaves the pod addressed to the pod behind the Service, and "no additional lower layer NAT is required". A capture on the fabric shows pod address to pod address.

Traffic from outside the cluster, to a NodePort or a load-balancer address, has no socket on the node to hook; there a program on the node's network interface translates the packets, much as kube-proxy would.

<details class="deeper"><summary>Going deeper: why kube-proxy itself didn't go to eBPF</summary>

The nftables proposal weighed an eBPF-based kube-proxy and set it aside, calling eBPF "very trendy" but "notoriously difficult to work with". Its concrete reason was kernel age: the interfaces that let eBPF programs use conntrack existed only in the newest kernels, and NAT of a connection from eBPF had only just arrived in Linux 6.1, so a proxy meant for most users' kernels would need workarounds for a long time.

The same section singles out intercepting connect() in the pod as the interesting eBPF approach ([KEP-3866, "Create an eBPF-based proxy implementation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#create-an-ebpf-based-proxy-implementation)). That is the approach of Cilium's socket load balancing.

</details>

**eBPF maps instead of nftables maps.** In nftables mode the Services live in netfilter objects: the verdict map `service-ips`, the sets `cluster-ips` and `nodeport-ips`, a chain per Service. kube-proxy writes them with nftables, and the kernel's netfilter rules read them at their hooks. Cilium's Services live in **eBPF maps**, key-value tables in the kernel that its eBPF programs read: `cilium_lb4_services_v2` holds each frontend (address, port, protocol) and `cilium_lb4_backends_v3` the backends.

Both are lookups, not lists, so neither walks Services one by one. One difference matters to an operator: every eBPF map is created with a fixed maximum number of entries. Cilium's Service maps default to 64k entries (the agent's option `--bpf-lb-map-max`), and its documentation warns that a full map can leave the agent unable to apply Service updates.

| You want to know | kube-proxy, nftables mode | Cilium's kube-proxy replacement |
|---|---|---|
| is the proxy on, and how | kube-proxy's configuration and its log (`Using nftables Proxier`) | `cilium-dbg status --verbose`, its `KubeProxyReplacement Details` block |
| which Services this node knows | `nft list map ip kube-proxy service-ips` | `cilium-dbg service list`: one line per frontend, with its backends |
| which backends one Service has here | the Service's `service-…` chain in `nft list table ip kube-proxy` | the same `cilium-dbg service list`, or `cilium-dbg bpf lb list` straight from the map |
| the raw kernel objects | the table `ip kube-proxy` and its sets and maps | the maps themselves: `bpftool map show`, `bpftool map dump pinned …` |
| where a pod's connection was translated | the DNAT at prerouting and the entry in `conntrack -L` | at `connect()`, in the socket: there is no NAT entry to look for |
| kube-proxy's rules | there | not there at all; on a cluster that had kube-proxy, Cilium's documentation deletes its DaemonSet and its `KUBE` rules, and warns that this breaks existing Service connections |

```show
title: One connection to web, kube-proxy against socket load balancing
text: Step through a pod's connection to web's ClusterIP, from the connect() call to the reply, with kube-proxy in nftables mode and with Cilium's socket load balancing.
simplifies: One connection from a pod, no policy. The kube-proxy row follows the table of a svc-fabric-nftables run; the Cilium row follows Cilium's kube-proxy replacement documentation, as cilium-fabric-service-lb shows it.
scene:
  type: lanes
  from: "kube-proxy: svc-fabric-nftables run, k3s v1.37.4; Cilium: cilium-fabric-service-lb"
  lanes: [{kp: "kube-proxy (nft)"}, {cil: "Cilium socket-LB"}]
  slots: [{conn: "connect()"}, {first: "first packet"}, {later: "later packets"}, {reply: "the reply"}]
simulate:
  - caption: The pod calls connect() to 10.43.145.142 port 80. kube-proxy has nothing at the socket. Cilium's socket program finds the Service in its map and connects the socket to one web pod.
    pins: {now: conn}
    mark: {kp.conn: {text: "nothing yet", tone: muted}, cil.conn: {text: "backend picked", tone: ok}}
  - caption: The first packet, the SYN, leaves the pod. With kube-proxy it is addressed to the ClusterIP and meets the DNAT in service-ips at prerouting. With Cilium it is already addressed to the web pod.
    pins: {now: first}
    mark: {kp.first: {text: "DNAT at prerouting", tone: warn}, cil.first: {text: "already to the pod", tone: ok}}
  - caption: Every later packet. kube-proxy's node rewrites each one through the conntrack entry. Cilium has nothing to rewrite.
    pins: {now: later}
    mark: {kp.later: {text: "rewritten by conntrack", tone: warn}, cil.later: {text: "no rewrite", tone: ok}}
  - caption: The reply. With kube-proxy, conntrack turns the pod's source back into the ClusterIP. With Cilium the reply comes from the pod the socket is connected to. Both pods get their page; only Cilium never translated a packet.
    pins: {now: reply}
    mark: {kp.reply: {text: "un-DNAT by conntrack", tone: info}, cil.reply: {text: "from the pod, no NAT", tone: ok}}
```

The `k8s-ebpf` module comes next: `ebpf-primer` explains programs, hooks and maps, and `ebpf-observe-read` reads a Cilium node's programs and its Service maps with `bpftool`. Then `cilium-primer` explains Cilium's parts and its Services without kube-proxy, and in `cilium-fabric-service-lb` you find web in Cilium's maps and prove with a capture that the ClusterIP never crosses the fabric.

```quiz
question: "With Cilium's socket load balancing on, you capture on the spine while a pod on w1 talks to web, whose pods are all on w2. Which destination address do the packets carry?"
choices:
  - text: "The web pod's own address, because the socket was connected to the backend at connect()"
    correct: true
    why: "Socket load balancing picks the backend when the connection is made, so no packet ever carries the ClusterIP."
  - text: "The ClusterIP, translated only on w2"
    why: "Neither kube-proxy nor Cilium works like that: kube-proxy translates on the sending node, and with socket load balancing there is nothing left to translate."
  - text: "The ClusterIP, as with kube-proxy, because Cilium reads the same EndpointSlices"
    why: "The Kubernetes objects are the same, but the mechanism isn't. With kube-proxy, too, the spine would see the pod's address: the DNAT happens on w1."
```

```quiz
question: "On a cluster that runs Cilium's kube-proxy replacement, a colleague runs nft list table ip kube-proxy on a node to check web's backends and gets an error. What should they read instead?"
choices:
  - text: "cilium-dbg service list on that node, which shows each Service frontend with its backends"
    correct: true
    why: "Cilium keeps the Services in eBPF maps, not in nftables. cilium-dbg service list is the agent's view of them; bpftool reads the maps themselves."
  - text: "The EndpointSlice is wrong, so they should fix the Service first"
    why: "The error only says kube-proxy isn't writing nftables here. The Service and its EndpointSlice may be perfectly fine."
  - text: "iptables-save, because Cilium writes iptables rules instead of nftables"
    why: "Cilium's kube-proxy replacement writes no Service rules in iptables either; the Services are in eBPF maps."
```

## Security lens

- **External IPs.** Any Service that may set `spec.externalIPs` can capture the cluster's traffic for an address it doesn't own (CVE-2020-8554). The field is deprecated since 1.36; until it is gone, the admission controller `DenyServiceExternalIPs` is the project's recommended guard, even on clusters that don't use the field.
- **A NodePort opens a port on every node.** Every NodePort and LoadBalancer Service listens on each node's addresses, in nftables mode the primary ones, in iptables mode all of them. Know which addresses those are, and filter them at the edge of the network.
- **A ClusterIP is not a firewall.** "Only from inside the cluster" means every pod can reach every Service: by default, pods accept traffic from any source until a NetworkPolicy selects them. `platform-kubernetes-network-policy` shows how to restrict that.

## Summary

- A Service gives a changing set of pods one address that stays put. The EndpointSlice lists the pods behind it, and kube-proxy on every node turns both into kernel rules.
- A ClusterIP belongs to no interface, so nobody answers ARP for it. It exists only as rules on each node, and the client's own node rewrites the destination to a pod's address.
- The backend is chosen once, on a connection's first packet. Conntrack applies that choice to every later packet and reply, so changing the rules never moves an open connection.
- An endpoint is ready when it is serving and not terminating. New connections go to ready endpoints; terminating ones that still serve are the fallback when a node has no ready one to use.
- kube-proxy watches Services and EndpointSlices, programs its own node, and deletes stale UDP conntrack entries. It leaves TCP entries to TCP and the application's timeouts.
- iptables mode, still the default, walks a list of rules that grows with the number of Services. nftables mode finds a Service with one map lookup. IPVS mode is deprecated and on its way out.
- A traffic policy of Local is strict: with no usable endpoint on the node, traffic is dropped. Traffic distribution is a preference that falls back to other endpoints.
- Replacing kube-proxy keeps the contract and changes the mechanism. Cilium's socket load balancing connects a pod's socket straight to a backend, so no packet carries the ClusterIP.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service | An object that gives a set of pods one stable virtual address and port | The problem: many pods, one name to call |
| ClusterIP | A Service's virtual address, which exists only as rules on each node | A ClusterIP is a rule, not a machine |
| DNAT | Rewriting a packet's destination, here from the ClusterIP to a pod | A ClusterIP is a rule, not a machine |
| EndpointSlice | An object that lists up to 100 of a Service's endpoints, by default, with their conditions | EndpointSlices: the list of who is on duty |
| Serving, terminating, ready | The probe passes; the pod is shutting down; serving and not terminating | EndpointSlices: the list of who is on duty |
| kube-proxy | The program on every node that turns Services and EndpointSlices into kernel rules | The kube-proxy contract |
| Service type | What kind of address a Service gets, from a ClusterIP to only a DNS alias | Service types: what kube-proxy writes for each |
| Headless Service | A Service with no virtual address; DNS answers with the ready pods' own addresses | Service types: what kube-proxy writes for each |
| Proxy mode | The kernel feature kube-proxy writes to: iptables, nftables or IPVS | Three modes, and where each stands |
| Verdict map | An nftables lookup table whose value is an action, such as going to a Service's chain | Three modes, and where each stands |
| Conntrack | The kernel's table of flows, with the translation it applied to each | Connection tracking: the first packet decides |
| Socket load balancing | Picking the backend when a program opens its connection, so no packet needs rewriting | What "replacing kube-proxy" means |

## Check your understanding

These questions join up the sections.

```quiz
question: "Service web moves from iptables mode to nftables mode on w1. Which of these changes?"
choices:
  - text: "How w1's kernel finds web's rule and picks a pod; the Service, its ClusterIP and its EndpointSlices stay the same"
    correct: true
    why: "The mode only decides what kube-proxy writes into the kernel. The API objects, the addresses and the conditions are the same in every mode, even with Cilium."
  - text: "web gets a new ClusterIP from the nftables range"
    why: "The control plane allocates ClusterIPs; kube-proxy's mode has nothing to do with it."
  - text: "Its EndpointSlices are replaced by nftables sets"
    why: "The EndpointSlice controller keeps writing slices. kube-proxy reads them and writes its own maps and sets from them on each node."
```

```quiz
question: "An endpoint of web is serving and terminating, the only one left on w2, and web-local has internalTrafficPolicy Local. A pod on w2 calls web-local. What happens?"
choices:
  - text: "kube-proxy may send it to the terminating endpoint, because all of w2's local endpoints are terminating"
    correct: true
    why: "With a Local policy, kube-proxy forwards to endpoints that are serving and terminating when no other local endpoint is left, so a rolling update loses no traffic."
  - text: "It is dropped, because ready is false"
    why: "ready false is why it gets no traffic while other endpoints are ready. When only terminating ones are left, serving decides."
  - text: "It goes to a pod in rack 1"
    why: "internalTrafficPolicy Local never falls back to another node."
```

```quiz
question: "Two clients' connections to web are stuck after their backend pods were deleted: one sends UDP from a fixed source port, the other holds a TCP connection. Which one does kube-proxy's conntrack reconciler fix?"
choices:
  - text: "The UDP one: it deletes UDP entries that point at a backend that is no longer serving"
    correct: true
    why: "Since 1.32 kube-proxy compares UDP flows with the endpoints and deletes stale ones. TCP entries are left to TCP's own timers and the application's timeouts."
  - text: "Both, after each sync"
    why: "The reconciler cleans up only stale UDP flow entries, as the 1.32 release notes say."
  - text: "Neither: only conntrack -D can delete an entry"
    why: "conntrack -D is for the cases kube-proxy doesn't cover. For UDP backends that leave, kube-proxy deletes the entries itself."
```

## Where you'll see this

- The `svc-fabric` series, four labs on a three-node k3s cluster in two racks of an FRR leaf-spine fabric (cp and w1 in rack 1, w2 in rack 2, flannel's VXLAN overlay):
  - `svc-fabric-endpointslices`: a Deployment behind a Service, its EndpointSlice and the three conditions, scaling, a failing readiness probe and a draining pod.
  - `svc-fabric-nftables`: kube-proxy switched from iptables to nftables node by node, its table read set by set, and the two modes compared.
  - `svc-fabric-traffic-policy`: `internalTrafficPolicy` (web-local), `externalTrafficPolicy` (web-np) and `trafficDistribution` (web-near) by rack.
  - `svc-fabric-affinity-conntrack`: session affinity in nftables sets, UDP conntrack entries, kube-proxy's cleanup and `conntrack -D`.
- `svc-reading-ipvs`: the third mode, IPVS, and why it is going.
- `svc-troubleshooting`: broken Services to diagnose with what this module taught.
- After this module, kube-proxy replaced: `ebpf-primer` (programs, hooks and maps), `ebpf-observe-read` (a Cilium node's programs and Service maps with `bpftool`), `cilium-primer` (Services without kube-proxy, socket load balancing) and `cilium-fabric-service-lb` (web in Cilium's maps, and a capture with no ClusterIP on the wire).
- Earlier labs the ideas come from: `platform-kubernetes-services` (the iptables chains, CoreDNS, a headless Service, NodePort), `platform-kubernetes-bgp-fabric` (a LoadBalancer Service with MetalLB), `platform-kubernetes-network-policy` (NetworkPolicy) and `hostnet-firewall-nftables` (tables, hooks, sets and maps).

## Reference

- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): every node running a kube-proxy unless an alternative replaces it (Introduction); kube-proxy's job on every node and no proxying for ExternalName; the iptables, nftables and IPVS modes; iptables the default through 1.38, "a future version" changing it to nftables, and the advice to set the mode explicitly; iptables mode updating only changed Services and EndpointSlices since 1.28, `minSyncPeriod` 1 s; nftables needing kernel 5.13; `--nodeport-addresses` (all local addresses in iptables mode, `primary` in nftables mode, `primary,localhost` with `KubeProxyNFTablesLocalhostNodePorts`); IPVS deprecated since 1.35; `internalTrafficPolicy` (stable since 1.26; `Local` with no local endpoint: "traffic is dropped by kube-proxy"), `externalTrafficPolicy`, traffic to terminating endpoints (stable since 1.28); `trafficDistribution` values, `PreferSameNode`'s fallback, `Local` policies taking precedence, and the comparison with `service.kubernetes.io/topology-mode: Auto`.
- [Kubernetes: Service](https://kubernetes.io/docs/concepts/services-networking/service/): the types ClusterIP, NodePort (range 30000–32767), LoadBalancer (`allocateLoadBalancerNodePorts`) and ExternalName ("no proxying of any kind", a CNAME record); headless Services ("kube-proxy does not handle these Services"); Services without selectors and their EndpointSlices; `externalIPs` deprecated in 1.36; the legacy Endpoints object truncated at 1000 endpoints.
- [Kubernetes blog: Deprecation and removal of Service ExternalIPs (May 2026)](https://kubernetes.io/blog/2026/05/14/kubernetes-v1-36-deprecation-and-removal-of-service-externalips/): deprecated in 1.36 with warnings, disabled in kube-proxy no earlier than 1.40 and removed no earlier than 1.43, CVE-2020-8554, the `DenyServiceExternalIPs` admission controller, MetalLB and Gateway as alternatives.
- [CVE-2020-8554, kubernetes/kubernetes issue 97076](https://github.com/kubernetes/kubernetes/issues/97076): a user who can create Services setting `externalIPs` to intercept the cluster's traffic to that address; opened December 4, 2020; "a design flaw that cannot be mitigated without user-facing changes", no patch because an in-tree fix would be a breaking change, the admission webhook as mitigation; reported by Etienne Champetier of Anevia.
- Adrian Moisey and Dan Winship, [Kubernetes v1.36: Deprecation and removal of Service ExternalIPs](https://kubernetes.io/blog/2026/05/14/kubernetes-v1-36-deprecation-and-removal-of-service-externalips/), Kubernetes blog, May 14, 2026: the API assumes fully trusted users, recommended off since 1.21, blocking by default once judged too large a breaking change, deprecated in 1.36.
- Dan Winship (Red Hat), [NFTables mode for kube-proxy](https://kubernetes.io/blog/2025/02/28/nftables-kube-proxy/), Kubernetes blog, February 28, 2025: private tables and no global lock contention; nftables mode opt-in as the chance to fix defaults "less secure, less performant, or less intuitive"; alpha in 1.29, the iptables rule walk growing with the number of Services against nftables' verdict map ("roughly O(1)"), `nft` older than 1.0.0 not advised, NodePorts and the primary address.
- [Kubernetes blog: Scheduling the removal of the kube-proxy IPVS backend (Nov 2026)](https://kubernetes.io/blog/2026/11/16/ipvs-removal/): nftables mode GA in 1.33; for clusters using the `ipvs` mode, the recommendation to switch to nftables on 1.36 or later with kernel 5.13 or later (fixes since 1.33 not backported); the plan for IPVS mode.
- [KEP-3453, Minimizing iptables-restore input size](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/3453-minimize-iptables-restore/kep.yaml): alpha 1.26, beta 1.27, stable 1.28, feature gate `MinimizeIPTablesRestore`; writing only the chains of changed Services ([README](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/3453-minimize-iptables-restore/README.md)).
- [KEP-752: EndpointSlice API](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices): FAQ (more than 99% of Services under 100 endpoints, too-small slices losing batching, etcd write rate as a limiting factor; conditions as a structure so more can be added "without compatibility disruptions"), "Alternatives" and FAQ (raising etcd's limit, batching and rate limits, pagination, each an incremental gain), "Splitting IP address type for better dual stack support"; kep.yaml (alpha in 1.16).
- Rob Scott (Google), [Scaling Kubernetes Networking With EndpointSlices](https://kubernetes.io/blog/2020/09/02/scaling-kubernetes-networking-with-endpointslices/), Kubernetes blog, September 2, 2020: kube-proxy reading EndpointSlices by default in 1.19, Services beyond 100,000 endpoints.
- [KEP-1672: Tracking Terminating Endpoints, kep.yaml](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/1672-tracking-terminating-endpoints/kep.yaml): the serving and terminating conditions, stable in 1.26.
- Andrew Sy Kim (Google), [Kubernetes v1.26: Advancements in Kubernetes Traffic Engineering](https://kubernetes.io/blog/2022/12/30/advancements-in-kubernetes-traffic-engineering/), Kubernetes blog, December 30, 2022: serving the same as ready but true while terminating, ready false for terminating pods "for compatibility reasons"; kube-proxy routing to terminating pods and failing the health check since 1.26.
- [KEP-1669: Proxy Terminating Endpoints, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/1669-proxy-terminating-endpoints#motivation): traffic loss with an external traffic policy of Local during rolling updates, between load balancer health checks.
- [KEP-536: Topology-aware service routing, kep.yaml](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/536-topology-aware-routing/kep.yaml) and [README](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/536-topology-aware-routing): the topologyKeys field, created 2018-10-24, replaced.
- [KEP-4444: Traffic Distribution for Services, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/4444-service-traffic-distribution#motivation) and [kep.yaml](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/4444-service-traffic-distribution/kep.yaml): topologyKeys deprecated since 1.21 and its limits; Auto's lack of control and predictability; internalTrafficPolicy without failover and the dropped PreferLocal; a preference, not a guarantee; created 2024-01-26, stable in 1.33.
- [KEP-3015, "Summary"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3015-prefer-same-node#summary): PreferClose deprecated and renamed PreferSameZone, "too many false positives or too many false negatives".
- [KEP-3866: Add an nftables-based kube-proxy backend](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy): "Tables" (no reserved tables, each component its own, the firewalld example, one ip and one ip6 table and why not inet), "Localhost NodePorts" (the userspace proxy relaying packets itself, route_localnet and CVE-2020-8558, one use case, not supported), "NodePort Addresses", "The nf_tables mode of /sbin/iptables will not save us", "Alternatives" (fixing the ipvs mode, an eBPF-based proxy and Linux 6.1).
- [NVD: CVE-2020-8558](https://nvd.nist.gov/vuln/detail/CVE-2020-8558): the kubelet and kube-proxy up to 1.18.3, services bound to 127.0.0.1 reachable from hosts on the same LAN or containers on the node.
- Harald Welte, [netfilter archeology: 18 years from 2.3 to 4.x](https://netdevconf.info/2.2/slides/welte-netfilterhistory-keynote.pdf), netdev 2.2, December 5, 2017: ipfwadm in Linux 2.0 and ipchains in 2.2, Rusty Russell posting the initial netfilter design on July 20, 1998, netfilter included in kernel 2.3.15 on August 26, 1999, kernel 2.4.0 in January 2001.
- Pablo Neira Ayuso, [Netfilter's Connection Tracking System](https://people.netfilter.org/pablo/docs/login.pdf): conntrack always required by the NAT subsystem, one hash tuple per direction of a connection.
- [Netfilter Workshop 2008, user day program](https://workshop.netfilter.org/2008/User-day-program.html): Patrick McHardy of the Netfilter Core Team, "Nftables: an iptables rewrite", September 29, 2008.
- [KernelNewbies: Linux 3.13](https://kernelnewbies.org/Linux_3.13), "nftables, the successor of iptables": Linux 3.13 released on 19 January 2014 with nftables.
- [Kubernetes 1.2 changelog, v1.2.0](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.2.md#v120): kube-proxy defaulting to iptables, falling back to userspace, "much more performant and less resource-intensive".
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): the controller, the `kubernetes.io/service-name` label, 100 endpoints per slice and `--max-endpoints-per-slice` up to 1000, the `ready`, `serving` and `terminating` conditions (stable since 1.26), `ready` always true with `publishNotReadyAddresses`, terminating endpoints used when all are terminating, zones and node names, EndpointSlice mirroring and its exceptions (deprecated since 1.33), the Endpoints API deprecated since 1.33.
- [Kubernetes: Pod Lifecycle](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/): the kubelet running the containers and their probes, and the readiness probe deciding when a container can take traffic.
- [Kubernetes blog: Endpoints deprecation (Apr 2025)](https://kubernetes.io/blog/2025/04/24/endpoints-deprecation/): the API server's warnings on Endpoints from 1.33.
- [Kubernetes: Topology Aware Routing](https://kubernetes.io/docs/concepts/services-networking/topology-aware-routing/) and [KEP-3015, PreferSameZone and PreferSameNode](https://github.com/kubernetes/enhancements/blob/master/keps/sig-network/3015-prefer-same-node/kep.yaml): `trafficDistribution` stable since 1.33, hints `forZones` and `forNodes`, the zone label, the `topology-mode: Auto` annotation; the two `PreferSame…` values alpha 1.33, beta 1.34, stable 1.35, `PreferClose` a deprecated alias.
- [Kubernetes tutorial: Using Source IP](https://kubernetes.io/docs/tutorials/services/source-ip/) and [Create an External Load Balancer](https://kubernetes.io/docs/tasks/access-application-cluster/create-external-load-balancer/): `externalTrafficPolicy: Local` keeping the client's address, packets to a node with no local endpoint dropped, `healthCheckNodePort` serving `/healthz` on every node, nodes without endpoints failing the load balancer's health check.
- [Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/): a pod that can't reach itself through its Service's address, and the kubelet's `--hairpin-mode` (`hairpin-veth` or `promiscuous-bridge`).
- [kube-proxy source, `pkg/proxy/iptables/proxier.go`](https://github.com/kubernetes/kubernetes/blob/master/pkg/proxy/iptables/proxier.go): the `KUBE-SEP` masquerade rule, "Handle traffic that loops back to the originator with SNAT".
- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): pods accept traffic from any source until a NetworkPolicy selects them.
- [Kubernetes 1.32 changelog](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.32.md): v1.32.0, kube-proxy "reconciles Service/Endpoint changes with conntrack table and cleans up only stale UDP flow entries" ([pull request 127318](https://github.com/kubernetes/kubernetes/pull/127318), the conntrack reconciler).
- [Linux kernel: netfilter conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_udp_timeout` (30 s) and `nf_conntrack_udp_timeout_stream` (120 s).
- [Linux kernel: IP sysctls](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_retries2`, default 15, "a hypothetical timeout of 924.6 seconds".
- [Cilium: Kubernetes without kube-proxy](https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/): Services of type ClusterIP, NodePort and LoadBalancer and `externalIPs` handled by eBPF; socket load balancing at `connect`, `sendmsg` and `recvmsg`, the socket "connected to the backend address" and "no additional lower layer NAT"; session affinity, `internalTrafficPolicy`, `externalTrafficPolicy` and EndpointSlice hints (`loadBalancer.serviceTopology`); `cilium-dbg service list` and `cilium-dbg status --verbose`; removing kube-proxy and its `KUBE` rules breaking existing connections.
- [Cilium: eBPF maps](https://docs.cilium.io/en/stable/network/ebpf/maps/): every map created with an upper limit, `cilium_lb{4,6}_services_v2` 64k entries by default (`--bpf-lb-map-max`), a full map stopping Service updates; [`cilium-dbg bpf lb list`](https://docs.cilium.io/en/stable/cmdref/cilium-dbg_bpf_lb_list/); [Cilium v1.20.6 `bpf/lib/lb.h`](https://github.com/cilium/cilium/blob/v1.20.6/bpf/lib/lb.h): `cilium_lb4_backends_v3`.
- [Amazon EKS: Managing kube-proxy in Amazon EKS clusters](https://docs.aws.amazon.com/eks/latest/userguide/managing-kube-proxy.html): the kube-proxy add-on deployed on each Amazon EC2 node of a cluster (Introduction)
- [Google Kubernetes Engine: GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2): Dataplane V2 using Cilium instead of kube-proxy to implement Services (Introduction)
- [k3s: server command-line options](https://docs.k3s.io/cli/server): `--kube-proxy-arg`, and kube-proxy running inside the k3s process (Introduction).
