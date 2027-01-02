# Services troubleshooting

## Introduction

**Where this topic starts.** `svc-primer` tells the story of Services and kube-proxy: one stable address in front of pods that come and go, an EndpointSlice that lists the pods behind it, and kube-proxy on every node that turns both into kernel rules. The `svc-fabric` series showed each of those pieces at work on one cluster.

**What troubleshooting a Service means.** A Service that doesn't answer is a chain of objects and rules, and any one link can break: the name, the Service, its EndpointSlice, the pods, or a node's packet rules. The Kubernetes documentation's guide to debugging Services works through them in that order, from "Does the Service exist?" to "Is the kube-proxy working?" ([Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/)). This lab practices that method on tickets from three teams.

**Where this lab fits.** This is the last lab of the Service data planes module. It runs the cluster the `svc-fabric` series built, with kube-proxy in nftables mode on every node, after the reading `svc-reading-ipvs`.

## Before you start

- `svc-primer`: what a ClusterIP is, the EndpointSlice and its conditions, and the kube-proxy contract.
- The `svc-fabric` series: `svc-fabric-endpointslices`, `svc-fabric-nftables`, `svc-fabric-traffic-policy` and `svc-fabric-affinity-conntrack`. This lab runs the same cluster with kube-proxy in nftables mode on every node, as the series left it, and doesn't teach those steps again: how to read a slice and its conditions, kube-proxy's nftables table, the traffic policies and a conntrack entry.
- The basics of nftables: tables, chains, hooks and counters.
- `platform-kubernetes-troubleshooting` is a good warm-up for the method: find the job that fails, then the layer.

## Scenario

You run the platform for a three-node k3s cluster in two racks of a small FRR leaf-spine fabric. Three application
teams deployed this week, each with a Deployment of two pods and a Service in front of it, and three tickets came
in:

1. **Ticket 1, team shop:** "Our page at `http://shop/` doesn't open from inside the cluster. Both shop pods are
   `Running` and `1/1` ready. We tested them one by one and they answer."
2. **Ticket 2, team api:** "Same symptom for `http://api/`: nothing answers. The api pods are `Running`, ready, and
   answer on their own addresses. We copied our Service from the shop team's."
3. **Ticket 3, team reports:** "Users open the reports page through NodePort 30090. It works on cp,
   `http://192.168.1.10:30090/`, but not on w2, `http://192.168.2.12:30090/`, which is the address in rack 2's
   bookmarks."

The test client for the first two tickets is the pod `cli` on w1; for the third, it is the machine `client` on the
users' local area network (LAN) behind leaf2. Your job: find each fault at its cause, fix it there, and confirm the fix from the side
that reported it. Every fault is a real misconfiguration of the kind a team makes when it writes a Service or
sets up a node; no image, program or pod is broken.

| Node | Role | Address | Notes |
|---|---|---|---|
| `spine1` | spine router, FRR, autonomous system (AS) 65001 | `10.255.0.1` (loopback) | eBGP to both leaves |
| `leaf1` | rack 1 top-of-rack router, AS 65101 | `192.168.1.1/24` on `br0` | gateway for cp and w1 |
| `leaf2` | rack 2 top-of-rack router, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | gateway for w2 and client |
| `cp` | k3s control plane, zone `rack1` | `192.168.1.10/24` eth1 | where you run `kubectl` |
| `w1` | k3s worker, zone `rack1` | `192.168.1.11/24` eth1 | pod `cli` |
| `w2` | k3s worker, zone `rack2` | `192.168.2.12/24` eth1 | |
| `client` | a user's machine outside the cluster | `192.168.20.100/24` eth1 | routes `192.168.0.0/16` through leaf2 |

Pods get addresses in `10.42.0.0/16` (one `/24` per node), flannel's Virtual Extensible LAN (VXLAN) overlay carries them between nodes, and
ClusterIPs come from `10.43.0.0/16`. kube-proxy runs in nftables mode on every node: its rules are in the table
`ip kube-proxy`. The applications are created by cp's start script once the cluster is up; give them a minute.

> **What's real here.** k3s 1.37 with its kube-proxy, flannel, CoreDNS, nftables 1.0.9 and FRR 10.4 are the real
> programs, and every command works as on real machines. Every node is a privileged container in PYITE's virtual
> machine, and the nodes share its Linux kernel.

## Concepts for this lab

### A Service request, as a chain of objects

A request to `http://shop/` passes through a chain, and each link is a different object with its own owner: the
team that wrote the Service, the team that wrote the Deployment, the cluster's Domain Name System (DNS), kube-proxy on every node, and
whoever looks after the nodes themselves. When nothing answers, the fastest way to the fault is to walk the chain
in order and find the first link that doesn't hold. Each link below has more than one way to break, and a ticket
can be any of them:

| Link | What can be wrong there | Where to read it |
|---|---|---|
| the name | the name doesn't resolve, resolves in the wrong namespace (`shop` from another namespace is a different name), or the pod's DNS search path doesn't include the Service's namespace | `kubectl exec cli -- nslookup shop`; `kubectl get svc -A`; the pod's `/etc/resolv.conf` |
| the Service | its type, its `selector`, its `port`, `targetPort` and `protocol`, its traffic policies, its session affinity | `kubectl get svc <svc> -o yaml` |
| the EndpointSlice | no endpoints, endpoints that aren't `ready`, endpoints with a port the pods don't listen on, too many or too few slices | `kubectl get endpointslice -l kubernetes.io/service-name=<svc> -o yaml` |
| the pods | not ready (a failing readiness probe), labels the Service doesn't expect, ports named or numbered differently from what the Service asks, a process listening on another port or only on `127.0.0.1` | `kubectl get pods --show-labels`, `kubectl get pod <pod> -o yaml`, `kubectl describe pod <pod>` |
| kube-proxy | not running on a node, running in another mode than the rest, failing to sync its rules (its log says so), a node whose rules are older than the slice | `nft list table ip kube-proxy` on the node; kube-proxy's lines in `/var/log/k3s.log` |
| the node's packet path | another program's nftables rules (a host firewall, flannel's rules, NetworkPolicy rules), reverse-path filtering (`rp_filter`, a check of each packet's source address; explained below), a missing route back to the client, an MTU (maximum transmission unit) too small for the overlay, a stale conntrack entry | `nft list ruleset`, `sysctl net.ipv4.conf.all.rp_filter`, `ip route get`, `conntrack -L` |

Two links are where most of these show first. An **EndpointSlice** sums up the Service and the pods together: if
it has no endpoints, or endpoints kube-proxy can't use, the fault is in the Service, the pods, or the way the two
are meant to fit, and the slice alone doesn't tell you which. You have to put what the Service asks for next to
what the pods have, field by field.

A **fault that depends on which node** the connection goes through is in the
nodes, not in the Service or the slice, which are the same objects for every node.

The order isn't this lab's invention. The Kubernetes project's own Debug Services guide walks the same chain as a
series of questions: does the Service exist, does it work by DNS name, does any Service work by DNS name, does it work
by its Internet Protocol (IP) address, is it defined correctly, does it have EndpointSlices, are the pods working, and is kube-proxy working
([Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/)). Asked in
that order, each yes rules out one layer before you open the next, so the first no points at the layer to read.

### What the EndpointSlice controller does with a Service

From `svc-fabric-endpointslices`: the controller lists every pod whose labels include all of the Service's
`spec.selector` (the pod may have more labels, never fewer), and writes one endpoint per pod, with its address, the
node it runs on and its conditions (`ready`, `serving`, `terminating`).

For the port, it resolves `targetPort`: a
number is used as it is; a name is looked up among the `containerPort` entries the pod declares, and the number of
the port with that name is used. kube-proxy then programs only endpoints that are `ready`.

When there are none, the
Service's ClusterIP still exists: in nftables mode it goes into the `no-endpoint-services` map, whose verdict
rejects the connection at once, so the client sees "connection refused" rather than a hang. "Refused at once" and
"no answer at all" are different symptoms, and worth telling apart before you read anything else.

### The packet's path through a node

kube-proxy keeps to its own tables, `ip kube-proxy` and `ip6 kube-proxy`, but it is rarely the only program on a
node that has a say in a packet. flannel adds rules for its overlay, a network policy agent adds its own, the
server team may keep a host firewall, and the kernel itself applies `rp_filter` (reverse-path
filtering, a check of a packet's source address against the routing table: [Linux kernel: IP sysctls](https://docs.kernel.org/networking/ip-sysctl.html)) and routing.

Every base chain
hooked at the same place sees the packet, in order of priority, and a `drop` in any of them is final for that
packet. So when a Service works through one node and not through another, compare the whole path on both nodes,
not only the piece you expect:

```bash on:w2
nft list tables
nft list ruleset
```

`nft list tables` names every table on the node; `nft list ruleset` prints them all, with their chains, hooks and
priorities.

A NodePort connection first meets kube-proxy's destination NAT (DNAT) at the `prerouting` hook, which
turns the destination into a pod's address. From there it is a packet to forward, so it goes through the `forward`
hook of every table, not the `input` hook, and leaves through `postrouting`.

A rule with a `counter` shows how many
packets it matched; run the request again and see which counter moves. Counters are how you tell a rule that
matches from one that only looks as if it should.

```show
title: A NodePort connection through w2, hook by hook
text: Step through the hooks a NodePort connection from the client meets on w2, and what besides kube-proxy can act at each.
simplifies: One packet, the first of the connection; the reply is left out. The hooks are the ones nft list ruleset shows on w2; the second lane lists the kinds of thing that can act there, not what this lab's nodes hold.
scene:
  type: lanes
  from: "svc-troubleshooting, nftables 1.0.9 on k3s v1.37.4; the hooks from the nftables documentation"
  lanes: [{kp: "ip kube-proxy"}, {other: "everything else"}]
  slots: [{pre: prerouting}, {route: routing}, {fwd: forward}, {post: postrouting}]
simulate:
  - caption: The client's packet arrives on w2's eth1 for 192.168.2.12:30090. At prerouting, kube-proxy's service-nodeports map matches the port and its chain rewrites the destination to a reports pod. conntrack records the connection here.
    pins: {now: pre}
    mark: {kp.pre: {text: "DNAT → pod", tone: ok}, other.pre: {text: "conntrack", tone: info}}
  - caption: The routing decision sees a pod address, not the node's own, so the packet is to be forwarded, toward a local veth or flannel's VXLAN device. Reverse-path filtering checks the source here too.
    pins: {now: route}
    mark: {kp.route: {text: "forward", tone: info}, other.route: {text: "routes, rp_filter", tone: info}}
  - caption: At the forward hook every table with a base chain there sees the packet, kube-proxy's and any other, in order of priority. Read each one's rules and counters.
    pins: {now: fwd}
    mark: {kp.fwd: {text: "filter-forward", tone: info}, other.fwd: {text: "other tables", tone: info}}
  - caption: If every chain accepts it, the packet reaches postrouting, where kube-proxy masquerades it when the policy says so, and leaves for the pod, through the overlay if the pod is on another node.
    pins: {now: post}
    mark: {kp.post: {text: "masquerade", tone: info}, other.post: {text: "MTU, overlay", tone: info}}
```

## How to work a ticket

1. **Reproduce it from the reporter's side**, exactly as they described it: the same client, the same name or
   address. The **Tests** panel has a button for each.
2. **Walk the chain from the front**: name, Service, EndpointSlice, pods, node rules. Stop at the first link that
   doesn't hold, and read that object in full (`-o yaml`), not only its summary line.
3. **Compare with something that works.** The other teams' Services, the other node: the difference between a
   working object and a broken one is usually the fault.
4. **Fix it where it was caused**, in the object that is wrong, and confirm from the reporter's side again.

```text
          request fails
               │
     does the name resolve? ──no──► CoreDNS, the Service's name and namespace
               │ yes
     refused at once, or no answer at all? ── note which; it narrows the links
               │
     does the slice have ready endpoints, with a port? ──no──► compare the Service with the pods
               │ yes
     does it fail only through some nodes? ──yes──► compare those nodes' packet paths
               │ no
     read kube-proxy's table for the Service on the client's node, and its sync log
```

## Part 1 — Ticket 1: the shop page doesn't open

```show
title: Ticket 1 as the team sees it
text: Step through what the shop team reported, and where the chain of objects starts.
simplifies: Only the reporter's side is drawn; finding which link breaks is the ticket.
start:
  ports:
    w1:eth1: {text: "cli", tone: info}
simulate:
  - caption: cli on w1 asks for http://shop/. The name has to resolve, the Service has to have backends, and a node's rules have to send the connection to one of them.
    send: [{path: [w1], label: "http://shop/", color: "#e8590c"}]
  - caption: Nothing answers. The team says both shop pods are Running and ready and answer on their own addresses, so start at the front of the chain, not at the pods.
    ports: {w1:eth1: {text: "no answer", tone: warn}}
```


Reproduce it from `cli`:

```bash on:cp
kubectl exec cli -- wget -qO- -T3 http://shop/
kubectl get svc shop -o wide
kubectl get endpointslice -l kubernetes.io/service-name=shop
```

`kubectl exec cli --` runs the command after `--` inside the pod `cli`; `wget -qO-` prints the page instead of
saving it (`-q` quiet, `-O-` output to standard output), and `-T3` gives up after 3 seconds. Note the error: a
refusal and a timeout point at different links. `kubectl get svc -o wide` adds the selector to the summary line,
and `-l kubernetes.io/service-name=shop` picks the slices the controller made for that Service; their `ENDPOINTS`
column shows what it found.

Then walk the chain from the front, one link per command, and rule each in or out before you go on: does the name
resolve to that ClusterIP (`kubectl exec cli -- nslookup shop`); does the slice list endpoints, are they ready,
do they have a port; and do the pods you expect behind the Service match what it asks for? The other teams'
Services in the same namespace are your working examples.

```bash on:cp
kubectl exec cli -- nslookup shop
kubectl get svc shop -o yaml
kubectl get pods -o wide --show-labels
```

`-o yaml` prints the whole object as the application programming interface (API) server stores it, not just the summary line; `--show-labels` adds
each pod's labels as a column.

**Task 1.** Make `http://shop/` answer from `cli`. Change the object that is wrong, where it is wrong, then try
again from `cli` and read the slice once more. `kubectl edit` opens an object in an editor; `kubectl patch`
changes one field from the command line.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The Service's selector asked for a label value that no pod carried, so the EndpointSlice controller found no pod
to list. The slice existed but was empty, kube-proxy put the Service's ClusterIP in its `no-endpoint-services`
map, and every connection was refused at once. The pods themselves were healthy all along, which is why testing
them one by one found nothing.

</details>

## Part 2 — Ticket 2: the api Service doesn't answer

```show
title: Ticket 2 as the team sees it
text: Step through what the api team reported, and what they say they copied.
simplifies: Only the reporter's side is drawn; finding which link breaks is the ticket.
start:
  ports:
    w1:eth1: {text: "cli", tone: info}
simulate:
  - caption: cli on w1 asks for http://api/. The api pods are Running and ready, and answer on their own addresses.
    send: [{path: [w1], label: "http://api/", color: "#e8590c"}]
  - caption: Nothing answers. The team copied its Service from the shop team's, so compare the two, and compare each with its own pods.
    ports: {w1:eth1: {text: "no answer", tone: warn}}
```


Reproduce it, and read the slice in full this time:

```bash on:cp
kubectl exec cli -- wget -qO- -T3 http://api/
kubectl get endpointslice -l kubernetes.io/service-name=api -o yaml
```

A symptom that looks like Ticket 1's doesn't mean the same cause: walk every link again, as if Ticket 1 had never
happened. Read the slice line by line: which pods does it name, what does it say about each, and what does it
leave out that a working Service's slice has? Then put the Service and the pods side by side, field by field:

```bash on:cp
kubectl get svc api -o yaml
kubectl get pods -l app=api -o yaml
```

`-l app=api` lists only the pods whose label `app` is `api`. The team says it copied its Service from the shop
team's, and that one works now: a working object and a broken one, compared line for line, often show the fault
faster than reading either alone.

**Task 2.** Make `http://api/` answer from `cli`. Fix it in the object that is wrong, then confirm from `cli`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The Service sent to a port by name, and that name wasn't one the api pods declared. The selector matched both
pods, so the slice named them, but the controller couldn't turn the port name into a number for them, so the
endpoints came without a usable port and kube-proxy had no backend to send to. Named ports let a team change a
number in one place, but only if both sides spell the name the same way.

</details>

## Part 3 — Ticket 3: reports through w2's NodePort

```show
title: Ticket 3 as the users see it
text: Step through the users' two requests, through cp and through w2.
simplifies: Only the path to each node is drawn; what happens inside w2 is the ticket.
start:
  ports:
    client:eth1: {text: "users' LAN", tone: info}
simulate:
  - caption: The client asks cp for port 30090 and gets the reports page.
    send: [{path: [client, leaf2, spine1, leaf1, cp], label: ":30090", color: "#1971c2"}]
    ports: {cp:eth1: {text: "answers", tone: ok}}
  - caption: The client asks w2 for the same port and gets nothing. The Service and its slice are the same objects either way, so look at what differs between the nodes.
    send: [{path: [client, leaf2, w2], label: ":30090", color: "#e8590c"}]
    ports: {w2:eth1: {text: "no answer", tone: warn}}
```


Reproduce it from the users' side, on both nodes:

```bash on:client
curl -s -m3 http://192.168.1.10:30090/ || echo "(no answer)"
curl -s -m3 http://192.168.2.12:30090/ || echo "(no answer)"
```

`-s` is silent, `-m3` gives up after 3 seconds. Note whether w2 refuses or stays silent. The Service and its
slice are the same objects whichever node the client connects to, so a fault that depends on the node is in the
node, or on the way to it. Work along the packet's path on w2, and compare each step with cp, where it works:

- Does the packet reach w2 at all, and does w2 have a route back to the client (`ip route get 192.168.20.100`)?
- Does kube-proxy on w2 know the NodePort, as it does on cp? Its `service-nodeports` map and its `nodeport-ips`
  set say which ports and which of the node's addresses it answers on.
- Is kube-proxy on w2 in the same mode as on cp, and are its rules current (its lines in `/var/log/k3s.log`)?
- What else on w2 can act on the packet: every table and chain, at every hook the packet passes, and the
  kernel's own checks such as `rp_filter`?

```bash on:w2
ip route get 192.168.20.100
nft list map ip kube-proxy service-nodeports
nft list set ip kube-proxy nodeport-ips
nft list ruleset | grep -n -E 'table|chain|hook|counter'
sysctl net.ipv4.conf.all.rp_filter net.ipv4.conf.eth1.rp_filter
```

`ip route get` prints the route the kernel would use for that address. The `grep -E` pattern keeps only the lines
that name a table, a chain, a hook or a counter, so the shape of the whole ruleset fits on one screen; `-n` numbers
them. Run the same on cp and compare.

Then retry from the client while you watch counters: a counter that moves
with each retry is a rule that matches this connection. Ask of each rule you find: which hook is its chain on, and
what does the NodePort packet look like when it gets there (its source address, its destination after kube-proxy's
DNAT, its conntrack state)?

**Task 3.** Make `http://192.168.2.12:30090/` answer from the client. Fix it on the node where it was caused,
without opening the node to any traffic it was meant to refuse, then confirm from the client. The check also
tries, from an address on the users' LAN, connections that w2 must go on refusing.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

w2 had a host firewall of its own, in a table apart from kube-proxy's, that let pods be reached only from inside
the pod network. After kube-proxy's DNAT, a NodePort connection from the users' LAN is exactly that: a packet from
outside the pod network to a pod address, so the firewall's forward chain dropped it silently, and the client
timed out instead of being refused. cp has no such table, so the same NodePort worked there.

Letting through only
the connections kube-proxy translated (`ct status dnat`) opens the NodePort and keeps the protection for
everything else. If that protection is wanted, it may belong at the fabric's edge or in a NetworkPolicy, where the
cluster's own tools can see it.

</details>

## Implementation notes

- The ticket workloads come from cp's start script after the API server answers; `kubectl get pods -o wide` shows them all
  within a minute or two of the start.
- In nftables mode kube-proxy accepts NodePorts on each node's primary address only (`nodeport-ips`), so the
  client uses `192.168.1.10` and `192.168.2.12`, not the nodes' management addresses.

## Summary

- A request to a Service passes through a chain of objects: the name, the Service, the EndpointSlice, the pods, kube-proxy's rules and the node's packet path. Walk it in order and stop at the first link that doesn't hold.
- "Refused at once" and "no answer at all" are different symptoms. Note which one you have before you read anything else.
- The EndpointSlice sums up the Service and the pods together. When something in it is missing or unusable, the slice alone doesn't tell you which side is wrong, so compare them field by field.
- The Service and its slice are the same objects for every node. A fault that depends on the node is in the node, or on the way to it.
- When nodes differ, compare the packet's whole path on a working and a failing node, hook by hook, not only the piece you expect. Counters show which rules match.
- Fix the object that is wrong, where it is wrong, and confirm from the side that reported it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Chain of objects | The links a Service request depends on, each with its own owner | A Service request, as a chain of objects |
| EndpointSlice | The controller's list of the pods behind a Service, with their addresses, ports and conditions | What the EndpointSlice controller does with a Service |
| Endpoint conditions | Ready, serving and terminating: what the slice says about each pod | What the EndpointSlice controller does with a Service |
| Base chain | A chain attached to a hook; every one at that hook sees the packet, in order of priority | The packet's path through a node |
| Hook | A point in the kernel's packet path, such as prerouting, forward or postrouting | The packet's path through a node |
| Counter | A count of the packets a rule has matched | The packet's path through a node |
| Reverse-path filtering | A kernel check of a packet's source address against the routing table | The packet's path through a node |

## Verify

```console
labctl check svc-troubleshooting
```

## Security lens

- A Service's selector decides who gets its traffic. Anyone who can create pods with matching labels in the
  namespace gets a share. Notice it: `kubectl get endpointslice -l kubernetes.io/service-name=<svc> -o yaml` and
  compare the `targetRef` pods with the Deployment's. Stop it: limit who may create pods there, and enforce labels
  with an admission policy.
- A node's own configuration (its packet filters, its kernel settings, its routes) is outside what `kubectl`
  shows, and nodes drift apart over time. Notice changes: keep `nft list ruleset`, `sysctl -a` and `ip route` of
  every node under version control and compare. Stop surprises: change nodes through the same review as the
  cluster's configuration.
- NodePorts open a port on every node, to whoever can reach the node. Stop what shouldn't reach them: filter at the
  fabric's edge, or restrict who may create Services of type NodePort.

## Further consideration

1. Which links of the Service chain could an admission policy, or a review checklist, check before an object is
   created at all, and which can only be seen once the cluster is running?
2. When one node behaves differently from its peers, what would tell you sooner: a check that compares nodes'
   configuration, or a probe that reaches a Service through every node in turn? What does each miss?
3. Which of the three tickets would a synthetic check from inside the cluster have caught, and which needs a check
   from the users' side?

## Reference

- [Kubernetes: Service](https://kubernetes.io/docs/concepts/services-networking/service/): selectors, `port` and `targetPort`, named ports, NodePort (Concepts, Parts 1–3)
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): the controller, the `kubernetes.io/service-name` label, endpoints and ports (Concepts, Parts 1–2)
- [Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/): checking the name, the Service, its endpoints and the pods in order (Introduction, Concepts, How to work a ticket): the guide's questions in order, from "Does the Service exist?" to "Is the kube-proxy working?"
- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): nftables mode and its NodePort addresses (Implementation notes)
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks) and [Configuring chains](https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains): base chains, hooks and priorities (Concepts)
- [nft(8) manual page](https://www.netfilter.org/projects/nftables/manpage.html): base chains ordered by priority at a hook, `accept` and `drop` verdicts, `ct status dnat` (Concepts)
- [Linux kernel: IP sysctls](https://docs.kernel.org/networking/ip-sysctl.html): rp_filter, the source address of each packet tested against the routing table (Concepts)
