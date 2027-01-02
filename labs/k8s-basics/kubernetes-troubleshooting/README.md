# Kubernetes networking troubleshooting
<!-- leak-ok: kube-dns -->

## Introduction

**What this lab is.** Building a cluster network is half the work; the other half is the day its users say something doesn't work. In a cluster that is harder than on a single host, because one request depends on all four jobs of the network at once, each done by a different program on a different node, and a ticket usually describes only the symptom the user saw. A request that hangs tells you something failed, not which job or where.

**Where the method comes from.** `platform-reading-kubernetes`, this module's first lesson, split a cluster network into four jobs and ended with a way to place a fault: test the lower jobs first, and move up one job at a time. The Kubernetes documentation teaches the same habit, with a task page that works through a Service that doesn't answer one question at a time, each ruling out one piece before the next ([Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/)). This lab turns that into a routine you can run on any ticket.

**Where this lab fits.** This is the last lab of the Kubernetes networking basics module. It runs on the same three-node cluster you built in the `platform-kubernetes` series, from `platform-kubernetes-pods` to `platform-kubernetes-ingress`, and uses the commands those labs taught, without teaching them again.

## Before you start

- `platform-reading-kubernetes`: the four jobs of a cluster network and who does each.
- The `platform-kubernetes` series, at least `platform-kubernetes-pod-network`, `platform-kubernetes-services` and `platform-kubernetes-network-policy`. This lab uses the same cluster and the same commands, and doesn't teach them again.

## Scenario

You run the network for the cluster you built in the `platform-kubernetes` series: three k3s nodes in two racks of a small FRR leaf-spine fabric. Three application teams moved onto it this week, and each has opened a ticket:

1. **Ticket 1, team batch:** "Our `report` job on w2 can't read from our `cache` pod on w1. Its requests just hang. Other teams say their pods work fine, and all three nodes show Ready."
2. **Ticket 2, team shop:** "The `orders` pod can't reach the `shop` Service. `http://shop/` just hangs until it times out, but both shop pods are Running and Ready."
3. **Ticket 3, team pay:** "`frontend` can't reach `http://api/`. The api pod is Running, and nothing in our application changed."

The tickets' pods live in three namespaces, `batch`, `shop` and `pay`, which `cp` creates when the cluster is up. Your job: find each fault at its cause, fix it there, and confirm the fix from the pod that reported it. Every fault is a real misconfiguration somewhere in the cluster or the fabric; no image or node is broken, and no ticket is caused by another.

Each router is its own Autonomous System (AS), each rack has its own Local Area Network (LAN), and every Internet Protocol (IP) address below is fixed by the lab.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `spine1` | FRR spine, AS 65001 | `eth1` `10.0.1.1/31` → leaf1, `eth2` `10.0.2.1/31` → leaf2; `lo` `10.255.0.1` | eBGP to both leaves |
| `leaf1` | FRR leaf, rack 1, AS 65101 | `eth1` `10.0.1.0/31` → spine1; `br0` `192.168.1.1/24` (rack 1 LAN, `eth2` and `eth3`); `lo` `10.255.0.11` | gateway for cp and w1 |
| `leaf2` | FRR leaf, rack 2, AS 65102 | `eth1` `10.0.2.0/31` → spine1; `eth2` `192.168.2.1/24` (rack 2 LAN), `eth3` `192.168.20.1/24` (users' LAN); `lo` `10.255.0.12` | gateway for w2 and client |
| `cp` | k3s control plane, rack 1 | `eth1` `192.168.1.10/24` | pods `10.42.0.0/24`; where you run `kubectl` |
| `w1` | k3s worker, rack 1 | `eth1` `192.168.1.11/24` | pods `10.42.1.0/24` |
| `w2` | k3s worker, rack 2 | `eth1` `192.168.2.12/24` | pods `10.42.2.0/24` |
| `client` | a user's machine outside the cluster | `eth1` `192.168.20.100/24` | not used by the tickets |

Pods get addresses from `10.42.0.0/16` (one /24 per node), and Services get ClusterIPs from `10.43.0.0/16`. flannel carries pod traffic between nodes in Virtual Extensible LAN (VXLAN), over the fabric.

> **What's real here.** k3s, containerd, flannel, kube-proxy, the network policy controller and FRR are the real programs, and every command works as on a real cluster. What differs is where they run: every node is a privileged container in PYITE's virtual machine, and the nodes share its Linux kernel. A ticket's pods are pinned to the node the ticket names, and CoreDNS is kept on `cp`, so one open ticket doesn't spill into the others.


## Concepts for this lab

### A triage method: which job is failing?

`platform-reading-kubernetes` split a cluster network into four jobs. A ticket gets faster when the first question is which job failed, because each job has its own components and its own first command. Each row lists several causes on purpose: a symptom narrows the search to a job, and only evidence narrows it to one cause.

| Job | Can fail as | Candidates to rule in or out | First command |
|---|---|---|---|
| 1 Pod addresses | a pod stuck in `ContainerCreating`, or with no address | the Container Network Interface (CNI) configuration, a plugin binary, the address range, the node's `spec.podCIDR` | `kubectl describe pod`, then the node's k3s log |
| 2 Pod to pod | a pod reaches pods on its own node, not on another; or small requests work and large ones hang | flannel on either node, User Datagram Protocol (UDP) port 8472 between the nodes, the node's own routes, a router's table on the path, the maximum transmission unit (MTU) on the path | ping the far pod's address, then the far node's |
| 3 Services | a pod's address answers, the Service's name or ClusterIP doesn't | the selector and the pods' labels, readiness, `port` and `targetPort`, kube-proxy's rules on the sending node | `kubectl get service,endpointslices -o wide` |
| 4 Policy | one pod can't reach what other pods can | an ingress policy on the target, an egress policy on the sender, a namespace-wide default | `kubectl get networkpolicy -A` |
| Names (any job) | an address works and the name doesn't | the pod's `/etc/resolv.conf`, the `kube-dns` Service and its endpoints, the CoreDNS pods and their log, policies on either side of the query, the namespace in the name | `nslookup <name>` from the pod, then the same for a name that should always work, such as `kubernetes.default` |

**How it fails is evidence too, but weaker than it looks.** A connection refused at once means something answered with a refusal: nothing listens on that port, or a firewall rule rejected it (in this cluster, the policy controller's rules refuse this way).

A connection that hangs until its timeout means no usable answer came back: a missing or wrong route, a dropped VXLAN packet, a packet too big for the path, a rule that drops, or a Service whose rules lead nowhere. In this cluster even a Service with no endpoints hangs from a BusyBox pod, although kube-proxy writes a reject rule for it, which answers with an Internet Control Message Protocol (ICMP) message (the series' services lab shows both).

A name that doesn't resolve (`bad address`) is a third symptom, before any connection. None of the three tells you which cause; each shortens the list.

Then **narrow by halves**: test the step in the middle of the path, and keep the half that fails. And **change one thing at a time**, testing from the side that reported the ticket after each change.

**Why a fix can take a moment to show.** Every job in the cluster is done by a controller that compares what was asked for with what it observes and then acts. Kubernetes' designers chose these reconciliation loops because a controller that fails or restarts simply picks up where it left off ([Burns et al., 2016](https://research.google/pubs/borg-omega-and-kubernetes/)). The price is a short window in which nodes don't all agree yet.

The NetworkPolicy documentation gives an example: a new pod may reach a pod on one node immediately and a pod on another node only a few seconds later ([Kubernetes: Network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/)). So after any change, test again after a few seconds before you decide it didn't work, and test from the side that reported the ticket.

```mermaid
flowchart TD
  A["Reproduce it from the pod<br/>that reported it"] --> B{"Does the target's<br/>pod address answer?"}
  B -->|no| C{"Same node or<br/>another node?"}
  C -->|another| D["Job 2: test the node under each pod,<br/>then the path between them"]
  C -->|same| E["Job 4, or the target itself:<br/>policies on both pods, what listens"]
  B -->|yes| F{"Does the ClusterIP answer?"}
  F -->|no| G["Job 3: the Service, its EndpointSlices,<br/>the pods, kube-proxy's rules"]
  F -->|yes| H["Names: resolve it from the pod,<br/>then follow the query"]
```

### Two networks, one inside the other

A pod packet that crosses nodes is carried twice. Inside, it is pod address to pod address. Outside, flannel wraps it in UDP port 8472 from node address to node address, and that outer packet is all the fabric ever sees. So a ticket about two pods on two nodes is also a question about the two nodes: if the node under one pod can't reach the other node, no pod on it can either, and if the nodes reach each other, the overlay itself is next.

The commands that separate the two:

| Command (where) | What it tells you |
|---|---|
| `kubectl exec <pod> -- ping -c 3 <pod address>` (`cp`) | whether the pod overlay works between two pods; `-c 3` sends three echo requests and stops |
| `ping -c 3 <node address>` (on a node) | whether the node network under the overlay works |
| `traceroute -n -q1 -w1 <node address>` (on a node) | each router that forwards towards that node: `-n` prints addresses without looking up names, `-q1` sends one probe per hop, `-w1` waits at most one second for each answer |
| `tcpdump -ni eth1 udp port 8472` (on a node) | whether VXLAN packets leave and arrive: `-n` no name lookups, `-i eth1` the fabric-facing interface, and the filter keeps only flannel's UDP port |
| `ip route get <address>` (on a node) | which route the node itself uses for an address |
| `vtysh -c "show ip route <address>"` (on a router) | which route the router uses for an address, and which protocol it came from |

Each node has a route to its own LAN, a route for `192.168.0.0/16` through its leaf and, from flannel, one route per other node's pod /24. The leaves learn the racks from each other over the Border Gateway Protocol (BGP) through the spine; any router on the path can hold a route of its own (static, connected or learned) that wins for some addresses.

### Everything a Service depends on

A Service is several objects that must line up, and kube-proxy's rules on the sending node are built from them:

| Link | What must hold | Command (on `cp`) |
|---|---|---|
| Service → pods | the Service's **selector** matches the labels the pods carry | `kubectl -n <ns> get service <name> -o wide` and `kubectl -n <ns> get pods --show-labels` |
| pods → EndpointSlice | the matching pods are Ready, so the EndpointSlice controller lists them as ready endpoints | `kubectl -n <ns> get endpointslices -o wide` |
| EndpointSlice → container | the Service's `targetPort` is the port the container really listens on | `kubectl -n <ns> get service <name> -o yaml`, and `netstat -tln` in the pod |
| ClusterIP → pod | kube-proxy wrote Network Address Translation (NAT) rules for the Service on the node the request starts from | `iptables -t nat -S KUBE-SERVICES` on that node |
| pod → pod | no policy on either pod refuses the connection | `kubectl -n <ns> get networkpolicy` |

Read them in order, from the Service to the pod, and stop at the first link that doesn't hold.

### Following a request by name

A request by name is two conversations: first a lookup, then the Transmission Control Protocol (TCP) connection to the address it returned. The lookup goes to the nameserver in the pod's `/etc/resolv.conf` (the `kube-dns` Service, `10.43.0.10` here), which kube-proxy sends to a CoreDNS pod in `kube-system`. Each of those can fail on its own, and so can the connection after it.

NetworkPolicy can act on either conversation, in either direction: on the sending pod's egress, and on the receiving pod's ingress. Policies only allow: a pod no policy selects for a direction may do anything in that direction; once one selects it, only what some rule of that direction allows gets through, and several policies add up.

| Command (on `cp`) | What it shows |
|---|---|
| `kubectl -n <ns> exec <pod> -- cat /etc/resolv.conf` | which nameserver and search list the pod uses |
| `kubectl -n <ns> exec <pod> -- nslookup <name>` | whether the name resolves from that pod (BusyBox's `nslookup` asks the pod's nameserver) |
| `kubectl -n kube-system get pods,endpointslices -l k8s-app=kube-dns -o wide` | whether CoreDNS runs and its Service has endpoints |
| `kubectl -n kube-system logs deploy/coredns` | what CoreDNS reported |
| `kubectl get networkpolicy -A` and `kubectl -n <ns> describe networkpolicy <name>` | every policy, which pods it selects and what it allows, rule by rule |
| `kubectl -n <ns> exec <pod> -- wget -qO- -T 3 http://<ClusterIP>/` | whether the connection works without a lookup: `-q` quiet, `-O-` print the page, `-T 3` give up after 3 seconds |

## How to work a ticket

1. Reproduce it from the pod that reported it, and note the exact symptom: a hang, a refusal at once, or a name that doesn't resolve.
2. Pick the job from the table above, and run its first command.
3. Narrow by halves until one object or one hop is the cause. Write down what proved it.
4. Fix the cause where it lives, not by working around it in the pod, the client or another device.
5. Test again from the reporting pod, and then check the other tickets still behave as before.

The **Tests** panel has a scenario for each ticket's evidence: the pods and their nodes, a ping and a traceroute from w2 to w1, the shop namespace's Service, slices and pods, and the pay namespace with every policy in the cluster and CoreDNS.

## Part 1 — Ticket 1: report on w2 can't read the cache on w1

**Why.** Pods on two nodes talk through the overlay, and the overlay rides on the node network. A ticket that names two pods on two nodes is a question about both networks, and about every device between them.

**How.** First split pod from node: if the pod-to-pod request fails, does the node-to-node ping between the same two nodes work? If it does, look at the overlay on the two nodes; if it doesn't, follow the node path one hop at a time with the commands above. The card shows a healthy path, the one the series' pod-network lab captured, with the command that proves each hop.

```show
title: The hops a cross-node pod packet depends on
text: Step through the outer packet that carries a pod packet from w2 to w1, and the command that proves each hop.
simplifies: Shows a working path, the one the series' pod-network lab captured; ARP and the reply are not shown.
simulate:
  - caption: A pod on w2 sends to a pod on w1. flannel.1 on w2 wraps it in UDP 8472 to w1's address, 192.168.1.11. Prove it leaves with tcpdump -ni eth1 udp port 8472 on w2, and see which route w2 picks with ip route get 192.168.1.11.
    send:
      - {from: w2, to: leaf2, label: "UDP 8472 → 192.168.1.11", color: "#e8590c"}
  - caption: leaf2 looks up 192.168.1.11 in its routing table and forwards towards the spine. Prove it with show ip route 192.168.1.11 on leaf2, which also names the protocol the route came from.
    send:
      - {from: leaf2, to: spine1, label: "→ 192.168.1.11", color: "#e8590c"}
  - caption: spine1 learned rack 1 from leaf1 over BGP and forwards it there. Prove it with show ip route 192.168.1.11 on spine1.
    send:
      - {from: spine1, to: leaf1, label: "→ 192.168.1.11", color: "#e8590c"}
  - caption: leaf1 delivers it on rack 1's LAN to w1, which strips the VXLAN headers and hands the pod packet to the cache pod. tcpdump -ni eth1 udp port 8472 on w1 proves it arrived; a traceroute -n from w2 lists every router that forwarded it.
    send:
      - {from: leaf1, to: w1, label: "UDP 8472", color: "#e8590c"}
```

**Predict.** Other teams' pods work, and all three nodes are Ready. What does that already rule out, and which paths is it silent about?

**Task 1.** Make `report` on w2 read the `cache` pod on w1 by its pod address again, with both pods left where they run. Fix the cause where it lives, so that it stays fixed after a restart of whatever you changed.

**Observe.** From `cp`, `kubectl -n batch exec report -- wget -qO- -T 3 http://<cache pod address>/` prints `cache`. Then check that the other two tickets behave as before your change.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

leaf2 carried a static route for w1's address alone, a /32 to `Null0`, a blackhole. A /32 is more specific than the `192.168.1.0/24` leaf2 learned over BGP, so the longest-prefix match picked it for w1's address alone: every packet from rack 2 to w1, including w2's VXLAN packets to w1, was dropped at leaf2 with no error sent back, which is why `report` hung.

cp's address, `192.168.1.10`, still matched the /24, so pods on w2 still reached pods on cp and every node stayed Ready. Removing the route from leaf2's FRR configuration lets the BGP route win again.

</details>

## Part 2 — Ticket 2: the shop Service answers nobody

**Why.** A Service is a promise of backends. Running pods behind it don't keep the promise on their own: every link in the table above has to hold.

**How.** Read the links in order: the Service (what it asks for and on which port), its EndpointSlices (what it found), the pods (what they are and where they listen), the rules on the node, and the policies. Where the chain breaks is the cause. The card shows every link of a healthy Service, the series' Service `web`.

```show
title: From a Service to its pods, every link
text: Step through how the series' Service web reached its two pods, and which field links each object to the next.
simplifies: One EndpointSlice and two pods; conditions other than ready are left out. The rows are a healthy Service, as the series' services lab showed it.
scene:
  type: table
  from: "platform-kubernetes-services, kubectl get service, endpointslices and pods --show-labels on cp"
tables:
  "Service web":
    columns: [field, value]
    rows:
      - [selector, "app=web"]
      - [ClusterIP, "10.43.198.167"]
      - [port → targetPort, "80 → 80"]
  "Pods":
    columns: [pod, labels, address, ready, listens on]
    rows:
      - [web-… on w1, "app=web", "10.42.1.3", "true", "80"]
      - [web-… on w2, "app=web", "10.42.2.2", "true", "80"]
  "EndpointSlice web-…":
    columns: [address, port, ready]
    rows: []
simulate:
  - caption: The Service asks for pods labeled app=web. It names no pod and no address itself.
    mark: {"Service web": {selector: info}}
  - caption: The EndpointSlice controller looks for pods whose labels match the selector. Both web pods carry app=web, so both match.
    mark: {"Pods": {web-… on w1: ok, web-… on w2: ok}}
  - caption: Each matching pod is listed with its ready condition, which comes from the pod's readiness. Both are ready, so both will get traffic.
    tables: {"EndpointSlice web-…": {set: [["10.42.1.3", "80", "true"], ["10.42.2.2", "80", "true"]]}}
  - caption: The slice's port is the Service's targetPort, and it must be where the container listens. kube-proxy then writes one NAT rule per ready endpoint on every node.
    mark: {"Service web": {port → targetPort: info}}
```

**Predict.** The pods are Running and Ready, and the request hangs. List every link in the table that could still produce that symptom, and the command that tests each.

**Task 2.** Make `orders` reach the `shop` Service by name again, without changing the shop pods or their Deployment.

**Observe.** `kubectl -n shop get endpointslices` lists two ready addresses, and `kubectl -n shop exec orders -- wget -qO- -T 3 http://shop/` prints `shop`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Service `shop` selected `app=shop`, but the Deployment labels its pods `app=shop-web`. No pod matched, so the EndpointSlice controller wrote an empty slice. For a Service with no endpoints, kube-proxy in iptables mode writes a rule in the filter table that rejects new connections to the ClusterIP with an ICMP port-unreachable message; from this lab's BusyBox pods the request still ran into wget's timeout, so the symptom looked like a lost packet.

Changing the Service's selector to the pods' real label filled the slice, and kube-proxy replaced the reject rule with NAT rules to the two pods. Relabeling the pods would have broken the Deployment's own selector, so it would have made new pods, and the next rollout would undo it.

</details>

## Part 3 — Ticket 3: frontend can't reach the api

**Why.** "The pod is up" and "it works" are two different claims. Between `frontend` and the api pod are a name lookup, a Service, kube-proxy's rules and any policy on either pod, and each can stop the request on its own.

**How.** Split the request into its two conversations, the lookup and the connection, and test each from the frontend pod. Then narrow inside the half that fails: for a lookup, the pod's resolv.conf, CoreDNS and its Service, and every policy on the path of the query; for a connection, the Service links from Part 2 and every policy on both pods. The card lists every place a request by name can stop.

```show
title: Every place a request by name can stop
text: Step through what frontend needs, in order, when it fetches http://api/, and the command that tests each step from cp.
simplifies: The DNS search list is folded into one query; the TCP handshake is one exchange. Every row is a candidate, not a finding.
scene:
  type: table
  from: "platform-kubernetes-troubleshooting, the steps of a request by name (Concepts)"
tables:
  "frontend → http://api/":
    columns: [step, what must hold, test it with]
    rows:
      - [1 resolv.conf, "nameserver 10.43.0.10", "exec … cat /etc/resolv.conf"]
      - [2 frontend's egress, "lets the query out", "get networkpolicy -n pay"]
      - [3 kube-dns, "CoreDNS pods are endpoints", "endpointslices in kube-system"]
      - [4 CoreDNS, "answers for api.pay", "exec frontend -- nslookup api"]
      - [5 frontend's egress, "lets TCP 80 out", "get networkpolicy -n pay"]
      - [6 Service api, "selector, ready endpoints", "get endpointslices -n pay"]
      - [7 api's ingress, "lets frontend in", "get networkpolicy -n pay"]
      - [8 api pod, "listens on port 80", "wget to the pod address"]
simulate:
  - caption: Before any connection, frontend reads its resolv.conf and sends a UDP port 53 query to the nameserver it names. Steps 1 to 4 are the lookup.
    mark: {"frontend → http://api/": {1 resolv.conf: info, 4 CoreDNS: info}}
  - caption: The query is a packet like any other, so frontend's egress policies and kube-proxy's rules for kube-dns both apply to it.
    mark: {"frontend → http://api/": {2 frontend's egress: info, 3 kube-dns: info}}
  - caption: With the ClusterIP in hand, frontend opens TCP port 80. Steps 5 to 8 are the connection, and policies are checked again, on both pods.
    mark: {"frontend → http://api/": {5 frontend's egress: info, 6 Service api: info, 7 api's ingress: info, 8 api pod: info}}
  - caption: Test the middle first. If wget to the ClusterIP works, the fault is in steps 1 to 4; if it fails too, it is in 5 to 8, or in both halves.
```

**Predict.** Which single command from the card splits the eight steps in half, and what do you learn from each of its two possible results?

**Task 3.** Make `frontend` reach `http://api/` again. Keep the frontend's egress locked down: allow only what it needs, not all traffic.

**Observe.** `kubectl -n pay exec frontend -- nslookup api` returns the Service's ClusterIP, `kubectl -n pay exec frontend -- wget -qO- -T 3 http://api/` prints `api`, and `frontend` still can't reach a pod it has no business with, such as a shop pod's address.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Policy `frontend-egress` selected the frontend for egress and allowed only TCP port 80 to the api pods. The lookup of `api` is a UDP (and sometimes TCP) port 53 packet to CoreDNS, which no rule allowed, so the policy controller's rules stopped it and `wget` never got an address. The connection itself was allowed all along, which is what the team had tested in their heads.

A second policy that allows port 53 to the `kube-dns` pods in `kube-system` adds to the first: policies add up, so the frontend may now resolve names and still reach only the api pods on port 80. Deleting the policy would have fixed the ticket too, and left the frontend free to reach anything.

</details>

## Implementation notes

- k3s here is v1.37.4, with flannel's VXLAN backend, kube-proxy in iptables mode and the network policy controller built from kube-router, all inside the one `k3s` binary on each node.
- kube-router's policy controller writes its rules in the filter table, in `KUBE-NWPLCY-…` and `KUBE-POD-FW-…` chains, with IP sets for the selected pods.
- The routers run FRR 10.4; `vtysh -c "show running-config"` on a router shows the configuration it would keep after a restart once saved.
## Summary

- A cluster network does four jobs, and names sit across all of them. Asking first which job failed tells you which components to look at.
- A symptom shortens the list of causes, but it doesn't pick one. Only evidence narrows it to one object or one hop.
- Test the middle of the path and keep the half that fails. Change one thing at a time, and test again from the pod that reported the problem.
- A packet between pods on two nodes travels inside a packet between the nodes, so the node network and the overlay are tested separately.
- A Service is a chain of objects: selector, labels, readiness, ports, rules on the node and policies. Read it in order and stop at the first link that doesn't hold.
- A request by name is a lookup and then a connection, and each can fail on its own.
- Controllers act on a change after they observe it, so a fix can take a few seconds to show.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Triage | Deciding which job failed before looking for the cause | A triage method: which job is failing? |
| Narrowing by halves | Testing the middle of a path and keeping the half that fails | A triage method: which job is failing? |
| Reconciliation loop | A controller comparing what was asked for with what it observes, then acting | A triage method: which job is failing? |
| Overlay | Pod packets carried inside packets between the nodes | Two networks, one inside the other |
| Selector | The labels a Service looks for on pods | Everything a Service depends on |
| EndpointSlice | The list of matching pods' addresses that a controller keeps for a Service | Everything a Service depends on |
| Ready endpoint | A matching pod that is Ready, so the EndpointSlice controller lists it as ready | Everything a Service depends on |
| Target port | The container port a Service sends to | Everything a Service depends on |
| kube-proxy rules | The NAT rules kube-proxy writes on the sending node for a Service | Everything a Service depends on |
| Ingress and egress policy | Rules for what may reach a pod, and for what a pod may reach | Following a request by name |

## Verify
```console
$ labctl check platform-kubernetes-troubleshooting
```

## Further consideration

1. Ticket 1 affected some paths and not others. Which monitoring would have caught it before the team did: node-to-node probes, pod-to-pod probes, or both? How many pairs would each have to probe?
2. Some failures are refused at once and others hang until a timeout, and Ticket 2 showed that a rule meant to refuse can still look like a hang to the client. Which is better for an application, and for the person on call who reads the ticket?
3. Each team wrote its own objects in its own namespace. Which checks could run when an object is applied (a selector that matches no pod, a policy with no rule for name lookups) so that a ticket never gets written?
4. With native routing instead of an overlay, the fabric would carry pod addresses too. Which of this lab's commands would change, and which new places could a ticket come from?

## Reference

- [Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/): checking a Service's endpoints, selectors, labels, ports and name resolution from a pod, and kube-proxy (Concepts, Part 2, Part 3); working through one question at a time (Introduction).
- [Kubernetes: Service](https://kubernetes.io/docs/concepts/services-networking/service/) and [EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): the selector, `targetPort`, the controller that lists matching pods and their conditions (Concepts, Part 2).
- [Kubernetes: Virtual IPs and service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): kube-proxy's iptables mode, and the reject rule for a Service with no endpoints (Part 2's fold).
- [Kubernetes: Network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): isolation per direction, rules that add up, and the DNS egress a pod needs; every policy applied to all selected pods eventually, so a new pod may see a slightly inconsistent view for a few seconds (Concepts, Part 3).
- [Kubernetes: Debugging DNS resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/): resolv.conf, the kube-dns Service and its endpoints, CoreDNS's pods and logs, and nslookup from a pod (Concepts, Part 3).
- [k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options): flannel with the VXLAN backend, the embedded network policy controller (Implementation notes).
- [Flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): VXLAN on UDP port 8472 on Linux (Concepts, Part 1).
- [FRR: static routing](https://docs.frrouting.org/en/stable-10.4/static.html) and [Zebra](https://docs.frrouting.org/en/stable-10.4/zebra.html): static and blackhole routes, and the route table the commands read (Concepts, Part 1's fold).
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html), [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html) and [BusyBox](https://busybox.net/downloads/BusyBox.html) (`wget`, `nslookup`): the options used in Concepts.
- Brendan Burns, Brian Grant, David Oppenheimer, Eric Brewer and John Wilkes, [Borg, Omega, and Kubernetes](https://research.google/pubs/borg-omega-and-kubernetes/), ACM Queue, January–February 2016: reconciliation controller loops, robust to failures and restarts (Concepts).
