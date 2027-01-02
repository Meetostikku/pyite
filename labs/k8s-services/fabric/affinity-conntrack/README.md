# Session affinity and conntrack

## Introduction

**Where this topic starts.** `svc-primer` tells the story of Services and kube-proxy, and explains why the first packet of a flow decides its backend: connection tracking (conntrack) stores that choice, and every later packet and reply follows it. This lab looks at the two kinds of memory that keep a client on one backend.

**The problem this lab looks at.** A Service normally picks a backend at random for each new connection, which is a problem for an application that keeps a user's state in one pod's memory. Session affinity lets a Service remember which backend a client's address got. Conntrack remembers per flow, and that memory can outlive the backend it points at: a User Datagram Protocol (UDP) client gets no signal when its pod goes away. How kube-proxy came to clean up after such flows is told in Part 2.

**Where this lab fits.** This is the fourth and last lab of the `svc-fabric` series in the Service data planes module. It starts from `svc-fabric-traffic-policy` solved, with every node in nftables mode. `svc-reading-ipvs` and `svc-troubleshooting` follow.

## Before you start

- `svc-fabric-traffic-policy` (required, this series): the cluster in nftables mode, and how each node filters a Service's endpoints. This lab starts from it solved.
- `svc-primer` (required): connection tracking, and why the first packet of a flow decides its backend.
- `services-reading-netfilter-conntrack` (recommended): the conntrack table and its entries in depth.

## Scenario

Two complaints reached the platform team. The web team's old shopping cart keeps its sessions in the memory of
each pod, so a user who lands on another pod loses the cart: they want each user kept on one pod. And the team that
runs a small UDP service says that after they moved its pods, one client kept talking to the old place for minutes.

In this lab you pin clients to pods with session affinity, then follow a UDP flow through the kernel's connection
tracking table to see what keeps it on one backend, when kube-proxy clears it, and when you have to.

The cluster is the one from the step before: cp and w1 in rack 1, w2 in rack 2, every node in nftables mode,
Deployment `web` and the client pods `cli-w1` (on w1, address `10.42.1.3` in the run shown) and `cli-w2`.

## Concepts for this lab

**Session affinity.** A Service normally picks a backend at random for each new connection. With
`sessionAffinity: ClientIP`, kube-proxy remembers which backend a client's address got and sends that address's
new connections to the same backend until a timeout runs out. The timeout is `sessionAffinityConfig.clientIP.timeoutSeconds`,
10800 seconds (3 hours) by default, at most 86400 (one day).

It works by source address only: every client behind
one network address translation (NAT) device counts as one client, and the client's port is ignored.

**How nftables mode remembers.** For a Service with affinity, kube-proxy writes one chain per endpoint, as iptables
mode does, and one **dynamic set** per endpoint, with a timeout. When a new connection goes to an endpoint, its rule
adds the client's address to that endpoint's set (`update @set { ip saddr }`). The Service's chain first asks each
set "is this source address in you?", and only when none says yes does it pick at random.

**Why sets.** iptables mode keeps the same memory with the recent match, a set feature built for this one kind of
job. The nftables proposal for kube-proxy (Kubernetes Enhancement Proposal 3866, KEP-3866) uses nftables' general
set framework instead, and notes what that buys: sets with arbitrary keys, and the freedom to change the affinity key
later, for example to the source address and port ([KEP-3866, "Session affinity"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#session-affinity)).

The proposal even sketched one set per Service; the rules you read in Part 1 use one per endpoint. Either way the
cost is the same as in iptables mode: the memory lives in each node's kernel, and nothing shares it between nodes.

**Connection tracking.** The kernel's connection tracking (conntrack) keeps an entry for every flow it sees: Transmission Control Protocol (TCP)
connections, and for UDP, which has no connections, a flow per source and destination address and port. An entry
has two directions. The **original** direction is what the first packet looked like: from the client to the
ClusterIP. The **reply** direction is what replies will look like: from the chosen pod back to the client.

The destination NAT (DNAT)
decided on the first packet is stored in the entry, so every later packet of the flow goes to the same pod without
consulting the Service rules again.

A UDP entry lives 30 seconds after its first packet, and 120 seconds once
packets have gone both ways (`[ASSURED]`), by the kernel's defaults; each new packet resets the timer.

**When a backend goes away.** For TCP, the client usually finds out: a pod that shuts down cleanly closes or
resets its connections, and the client's next connection goes through the rules to a live pod. A pod or node that
simply vanishes sends nothing, though, and the client's TCP keeps retransmitting into the void until its own
timeouts give up, which with Linux's defaults takes many minutes unless the application sets a shorter timeout
(Further consideration 1 comes back to this).

For UDP, nothing tells the client at all: as long as it keeps sending within the timeout, the stale
entry keeps sending its datagrams to the old address. So kube-proxy deletes the UDP conntrack entries of endpoints
that stop serving. Since Kubernetes 1.32 it does this with a reconciler that compares the table with the current
endpoints after each sync, so a cleanup it misses once is caught on the next one.

It deletes entries whose backend is gone. It doesn't delete an entry whose backend still
serves the Service, even if, after a policy change, this node would no longer pick it.

<details class="deeper"><summary>Going deeper: conntrack-max-per-core=0, and a full conntrack table</summary>

Every node's k3s configuration in this series passes `conntrack-max-per-core=0` to kube-proxy (you can see it in
the `Running kube-proxy` line of `/var/log/k3s.log`). By default kube-proxy sizes the kernel's conntrack table
itself: `--conntrack-max-per-core` (default 32768) times the node's central processing unit (CPU) cores, but at least `--conntrack-min`
(default 131072), and it writes the result to the kernel setting `net.netfilter.nf_conntrack_max`. The value 0
tells it, in the flag's own words, "to leave the limit as-is and ignore conntrack-min".

This lab's nodes are
containers that share one kernel, so the lab leaves that
kernel's limit to the kernel instead of letting three kube-proxies set it for each other.

On a real node the limit matters. Every flow the node tracks takes an entry, the kernel documentation notes that
each entry is stored twice (once per direction), and `nf_conntrack_count` says how many are in use against
`nf_conntrack_max`:

```bash on:w1
sysctl net.netfilter.nf_conntrack_count net.netfilter.nf_conntrack_max
```

When the table is full, the kernel can't track a new flow, drops its first packet and logs
`nf_conntrack: table full, dropping packet`. Flows that already have an entry keep working while new ones fail,
which can look like a flaky network rather than a full table. `k8sops-reading-method` (Question 6) puts it in the order of checks for a
Service that fails, and shows where to read the counters.

</details>

**The tools.** `conntrack -L` lists entries, `conntrack -D` deletes them, and both take filters such as `-p udp`,
`--orig-port-src 40000` (the source port of the original direction) and `--orig-dst 10.43.100.53` (its destination).
BusyBox `nc -u -p 40000 -w2 <address> 9000` sends standard input as one UDP datagram from source port 40000, prints
the answer, and gives up 2 seconds after its input ends. A fixed source port makes every datagram part of the same
flow.

## Part 1 — Keep each client on one pod

**Why.** A stateful web app needs each user to come back to the same pod.

**How.** You create Service `web-sticky`, like `web` but with `sessionAffinity: ClientIP`, and send ten requests from
each client pod.

```show
title: web-sticky remembers cli-w1's choice
text: Step through two connections from cli-w1 to web-sticky, as w1's kube-proxy rules handle them.
simplifies: Only two of the five endpoint sets are drawn. The addresses are from one run.
tables:
  "w1's affinity sets for web-sticky":
    columns: [endpoint, client addresses]
    rows: [["10.42.0.3:80", "-"], ["10.42.0.4:80", "-"]]
simulate:
  - caption: cli-w1 (10.42.1.3) opens its first connection. No endpoint set holds 10.42.1.3, so the Service chain picks at random, here 10.42.0.4 on cp.
    send: [{path: [w1, leaf1, cp], label: "first: random", color: "#e8590c"}]
  - caption: The endpoint chain adds 10.42.1.3 to 10.42.0.4's set, with a timeout of 3 hours, and does the DNAT.
    tables: {"w1's affinity sets for web-sticky": {set: [["10.42.0.4:80", "10.42.1.3 (3h)"]]}}
    ports: {w1:eth1: {text: "remembers", tone: info}}
  - caption: The next connection from 10.42.1.3 matches that set first and goes to 10.42.0.4 again. So do the next eight.
    send: [{path: [w1, leaf1, cp], label: "again: same pod", color: "#e8590c"}]
    ports: {w1:eth1: {text: "10 to one pod", tone: ok}}
```

**Task 1.** Create `web-sticky` and count where each client pod's requests go.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-sticky
spec:
  selector: {app: web}
  sessionAffinity: ClientIP
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
kubectl get svc web-sticky -o jsonpath='{.spec.sessionAffinity} {.spec.sessionAffinityConfig}{"\n"}'
for c in cli-w1 cli-w2; do echo "== $c"; for i in $(seq 1 10); do kubectl exec $c -- wget -qO- -T2 http://web-sticky/; done | sort | uniq -c; done
```

From one run:

```text
ClientIP {"clientIP":{"timeoutSeconds":10800}}
```

```text
== cli-w1
     10 web-66986cf49-pgb4c on cp
== cli-w2
     10 web-66986cf49-vnvwf on cp
```

w1's rules for it, the Service chain and the first sets:

```bash on:w1
nft list table ip kube-proxy | sed -n '/chain service-.*web-sticky/,/^\t}/p'
nft list table ip kube-proxy | sed -n '/set affinity-.*web-sticky/,/^\t}/p' | head -13
```

```text
	chain service-OLJKML2S-default/web-sticky/tcp/http {
		ip saddr @affinity-IW5UBSGL-default/web-sticky/tcp/http__10.42.0.3/80 goto endpoint-IW5UBSGL-default/web-sticky/tcp/http__10.42.0.3/80
		ip saddr @affinity-CBKNB2IA-default/web-sticky/tcp/http__10.42.0.4/80 goto endpoint-CBKNB2IA-default/web-sticky/tcp/http__10.42.0.4/80
		ip saddr @affinity-OBF3LY63-default/web-sticky/tcp/http__10.42.1.4/80 goto endpoint-OBF3LY63-default/web-sticky/tcp/http__10.42.1.4/80
		ip saddr @affinity-FYPXSJZZ-default/web-sticky/tcp/http__10.42.1.5/80 goto endpoint-FYPXSJZZ-default/web-sticky/tcp/http__10.42.1.5/80
		ip saddr @affinity-APFNZM2G-default/web-sticky/tcp/http__10.42.2.4/80 goto endpoint-APFNZM2G-default/web-sticky/tcp/http__10.42.2.4/80
		numgen random mod 5 vmap { 0 : goto endpoint-IW5UBSGL-default/web-sticky/tcp/http__10.42.0.3/80, 1 : goto endpoint-CBKNB2IA-default/web-sticky/tcp/http__10.42.0.4/80, 2 : goto endpoint-OBF3LY63-default/web-sticky/tcp/http__10.42.1.4/80, 3 : goto endpoint-FYPXSJZZ-default/web-sticky/tcp/http__10.42.1.5/80, 4 : goto endpoint-APFNZM2G-default/web-sticky/tcp/http__10.42.2.4/80 }
	}
```

```text
	set affinity-IW5UBSGL-default/web-sticky/tcp/http__10.42.0.3/80 {
		type ipv4_addr
		size 65535
		flags dynamic,timeout
		timeout 3h
	}
	set affinity-CBKNB2IA-default/web-sticky/tcp/http__10.42.0.4/80 {
		type ipv4_addr
		size 65535
		flags dynamic,timeout
		timeout 3h
		elements = { 10.42.1.3 timeout 3h expires 2h59m49s568ms }
	}
```

### What happened

The Service records the default timeout, 10800 seconds. Each client pod's ten requests all went to one pod:
`pgb4c` (`10.42.0.4`) for cli-w1, `vnvwf` for cli-w2, picked at random the first time and remembered since.

On w1 the Service chain has five `ip saddr @affinity-…` rules, one per endpoint, before the random pick. Each set
has the flags `dynamic,timeout` (rules may add elements, and elements expire) and a timeout of 3h. The set for
`10.42.0.4` holds `10.42.1.3`, cli-w1's address, expiring in just under three hours. Sets live per node: w2 has
its own, holding cli-w2's choice. The choice is per node too: one client reaching the Service through two nodes
may be pinned to two different pods.

```quiz
question: "Fifty users reach web-sticky through one company proxy that hides their addresses behind its own. What does affinity do for them?"
choices:
  - text: "Sends all fifty to one pod for three hours, because they share one source address"
    correct: true
    why: "ClientIP affinity keys on the source address only; a proxy or NAT makes many users one client."
  - text: "Keeps each user on their own pod"
    why: "kube-proxy sees only addresses; it can't tell users behind one address apart."
  - text: "Nothing: affinity only works for pods"
    why: "It works for any source address that reaches the ClusterIP or NodePort."
```

## Part 2 — A UDP flow and its conntrack entry

**Why.** UDP services, such as the Domain Name System (DNS), syslog or game servers, depend on conntrack to keep a flow on one backend. Read
the entry that does it, and watch kube-proxy remove it.

**How.** You create the Deployment `echo`, two pods on cp and w2 (none on w1) that answer each datagram on UDP port
9000 with their pod name, and the Service `echo` at the fixed ClusterIP `10.43.100.53`. Then cli-w1 sends datagrams
from source port 40000, and you read w1's conntrack entry, delete the pod that answered, and read it again.

```show
title: One UDP flow from cli-w1, through a backend's deletion
text: Step through the conntrack entry on w1 for cli-w1's flow from port 40000 to echo, and what kube-proxy does when the pod behind it goes.
simplifies: Only the echo pods' nodes and w1 are drawn. Pod names and addresses are from one run.
tables:
  "w1's conntrack entry, sport 40000":
    columns: [original, reply from]
    rows: [["10.42.1.3:40000 → 10.43.100.53:9000", "-"]]
simulate:
  - caption: cli-w1's first datagram meets echo's chain on w1, which picks the pod on cp. Conntrack stores the DNAT in a new entry.
    send: [{path: [w1, leaf1, cp], label: "datagram", color: "#e8590c"}]
    tables: {"w1's conntrack entry, sport 40000": {set: [["10.42.1.3:40000 → 10.43.100.53:9000", "10.42.0.5:9000"]]}}
  - caption: Every later datagram of the flow matches the entry and goes to 10.42.0.5, without the Service rules.
    ports: {cp:eth1: {text: "echo answers", tone: ok}}
  - caption: You delete that pod. Its endpoint leaves the slice; kube-proxy's conntrack reconciler finds the entry pointing at it and deletes it.
    ports: {cp:eth1: {text: "pod gone", tone: warn}}
    tables: {"w1's conntrack entry, sport 40000": {del: ["10.42.1.3:40000 → 10.43.100.53:9000"]}}
  - caption: The next datagram is a new flow to the rules, which pick the pod on w2. A new entry records that.
    send: [{path: [w1, leaf1, spine1, leaf2, w2], label: "new entry", color: "#e8590c"}]
    tables: {"w1's conntrack entry, sport 40000": {set: [["10.42.1.3:40000 → 10.43.100.53:9000", "10.42.2.5:9000"]]}}
```

**Task 2.** Create `echo` and send it datagrams from cli-w1.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: echo
spec:
  replicas: 2
  selector:
    matchLabels: {app: echo}
  template:
    metadata:
      labels: {app: echo}
    spec:
      terminationGracePeriodSeconds: 0
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            nodeSelectorTerms:
              - matchExpressions: [{key: kubernetes.io/hostname, operator: NotIn, values: [w1]}]
      topologySpreadConstraints:
        - {maxSkew: 1, topologyKey: kubernetes.io/hostname, whenUnsatisfiable: DoNotSchedule, labelSelector: {matchLabels: {app: echo}}}
      containers:
        - name: echo
          image: busybox:1.36.1
          command: ["sh", "-c", "while true; do nc -lu -p 9000 -e hostname; done"]
---
apiVersion: v1
kind: Service
metadata:
  name: echo
spec:
  clusterIP: 10.43.100.53
  selector: {app: echo}
  ports:
    - {name: echo, port: 9000, targetPort: 9000, protocol: UDP}
YAML
kubectl rollout status deployment/echo
kubectl get pods -l app=echo -o wide
for i in 1 2 3; do kubectl exec cli-w1 -- sh -c 'echo hi | nc -u -p 40000 -w2 10.43.100.53 9000'; done
```

| Piece | Does |
|---|---|
| `nodeAffinity` … `NotIn` `[w1]` | the scheduler may place echo pods anywhere but w1 |
| the topology spread constraint | one pod per node, so one on cp and one on w2 |
| `nc -lu -p 9000 -e hostname` | listens for one UDP peer on port 9000 and answers it with the output of `hostname`, the pod's name; the loop starts it again for the next |
| `clusterIP: 10.43.100.53` | asks for that ClusterIP instead of a random one, so the commands here work as written |

From one run:

```text
NAME                    READY   STATUS    RESTARTS   AGE   IP          NODE   NOMINATED NODE   READINESS GATES
echo-7fd94d7d8f-g7ktt   1/1     Running   0          6s    10.42.0.5   cp     <none>           <none>
echo-7fd94d7d8f-kxvxt   1/1     Running   0          5s    10.42.2.5   w2     <none>           <none>
```

```text
echo-7fd94d7d8f-g7ktt
echo-7fd94d7d8f-g7ktt
echo-7fd94d7d8f-g7ktt
```

```bash on:w1
conntrack -L -p udp --orig-port-src 40000
```

```text
udp      17 115 src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000 src=10.42.0.5 dst=10.42.1.3 sport=9000 dport=40000 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 1 flow entries have been shown.
```

Now delete the pod that answers, give kube-proxy a few seconds, and send again:

```bash on:cp
a=$(kubectl exec cli-w1 -- sh -c 'echo hi | nc -u -p 40000 -w2 10.43.100.53 9000'); echo "answered by $a"; kubectl delete pod $a
sleep 3; for i in 1 2 3; do kubectl exec cli-w1 -- sh -c 'echo hi | nc -u -p 40000 -w2 10.43.100.53 9000'; done
kubectl get pods -l app=echo -o wide
```

```text
answered by echo-7fd94d7d8f-g7ktt
pod "echo-7fd94d7d8f-g7ktt" deleted from default namespace
echo-7fd94d7d8f-kxvxt
echo-7fd94d7d8f-kxvxt
echo-7fd94d7d8f-kxvxt
NAME                    READY   STATUS    RESTARTS   AGE   IP          NODE   NOMINATED NODE   READINESS GATES
echo-7fd94d7d8f-kxvxt   1/1     Running   0          53s   10.42.2.5   w2     <none>           <none>
echo-7fd94d7d8f-vmdtp   1/1     Running   0          24s   10.42.0.6   cp     <none>           <none>
```

```bash on:w1
conntrack -L -p udp --orig-port-src 40000
```

```text
udp      17 115 src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000 src=10.42.2.5 dst=10.42.1.3 sport=9000 dport=40000 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 1 flow entries have been shown.
```

### What happened

Read the entry left to right. `udp 17` is the protocol and its number; `115` is the seconds left before it expires.
`src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000` is the original direction, exactly as cli-w1 sent it, to
the ClusterIP. `src=10.42.0.5 dst=10.42.1.3 sport=9000 dport=40000` is the reply direction: replies come from the
pod on cp, `10.42.0.5`. That's where the DNAT is stored. `[ASSURED]` means packets have gone both ways, so the
120-second timeout applies; 115 means the last datagram was 5 seconds ago.

All three datagrams went to the same pod: one flow, one entry, one backend. When you deleted that pod, the
ReplicaSet started a new one on cp (`vmdtp`, `10.42.0.6`), and kube-proxy deleted the entry that pointed at the old
address. The next datagram from port 40000 was a new flow to the rules: they picked the pod on w2, and the new entry
says so. The client saw one answer from a different pod, not two minutes of silence.

<details class="deeper"><summary>Going deeper: why kube-proxy got a conntrack reconciler</summary>

Before the reconciler, kube-proxy deleted stale entries in reaction to events, when it saw an endpoint go.
The issue that asked for the reconciler, opened in July 2024, explains what was wrong with that: despite a lot of
work and testing, stale UDP entries that blackholed traffic were still being reported, and event-based logic that
fails once "never reconciles".

A reconciler compares the whole table with the Services after every sync, so a missed
cleanup is caught on the next one. Its scope is deliberately narrow: it deletes only entries known to be stale,
leaves the rest to time out, and handles only UDP, which the project had concluded is the only protocol that needs
it ([kubernetes/kubernetes issue 126130](https://github.com/kubernetes/kubernetes/issues/126130)).

</details>

```quiz
question: "In the entry, where does conntrack keep which pod the flow goes to?"
choices:
  - text: "In the reply direction's source address, src=10.42.0.5"
    correct: true
    why: "The reply tuple is what a reply from the chosen pod will look like; the DNAT that maps one to the other is the backend choice."
  - text: "In the original direction's destination, dst=10.43.100.53"
    why: "That is the ClusterIP the client sent to; it is the same whichever pod answers."
  - text: "It isn't kept; the rules decide again for every datagram"
    why: "Only the first packet of a flow goes through the nat chains; the rest follow the entry."
```

## Part 3 — A stale entry that kube-proxy leaves

**Why.** The reconciler removes entries for backends that are gone. A policy change that keeps every backend
alive but changes which one this node should use isn't that: the old entry still points at a pod that serves the
Service, so it stays as long as the flow keeps sending.

**How.** You add a pod `echo-w1` on w1, with the same label, and switch `echo` to `internalTrafficPolicy: Local`. w1's
rules now send new flows to `echo-w1` only. cli-w1's flow from port 40000 already has an entry for w2's pod, and
keeps it. You find the entry and delete it.

```show
title: cli-w1's flow keeps its old backend until you clear it
text: Step through internalTrafficPolicy Local on echo, w1's rules and conntrack entry, and conntrack -D.
simplifies: The reply direction is shown as the pod that answers. Addresses are from one run.
tables:
  "w1's conntrack entries for echo":
    columns: [source port, reply from]
    rows: [["40000", "10.42.2.5 (w2)"]]
simulate:
  - caption: You create echo-w1 on w1 (10.42.1.6) and set internalTrafficPolicy Local. w1's rules now send new flows to echo-w1 only.
    ports: {w1:eth1: {text: "rules: echo-w1", tone: ok}}
  - caption: A new flow from port 40001 follows the rules and gets echo-w1. The flow from port 40000 still matches its entry and goes to w2.
    tables: {"w1's conntrack entries for echo": {set: [["40001", "10.42.1.6 (w1)"]]}}
    send: [{path: [w1, leaf1, spine1, leaf2, w2], label: "sport 40000", color: "#1971c2"}]
  - caption: kube-proxy leaves the entry alone, since 10.42.2.5 still serves echo. Every datagram resets its timer, so it never expires on its own.
    ports: {w2:eth1: {text: "still answering", tone: warn}}
  - caption: You delete the entry with conntrack -D. The next datagram from port 40000 is a new flow, and the rules send it to echo-w1.
    tables: {"w1's conntrack entries for echo": {set: [["40000", "10.42.1.6 (w1)"]]}}
    send: [{path: [w1], label: "sport 40000", color: "#e8590c"}]
    ports: {w2:eth1: null}
```

First set it up and see the stale flow:

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: echo-w1
  labels: {app: echo}
spec:
  nodeName: w1
  terminationGracePeriodSeconds: 0
  containers:
    - name: echo
      image: busybox:1.36.1
      command: ["sh", "-c", "while true; do nc -lu -p 9000 -e hostname; done"]
YAML
kubectl patch service echo -p '{"spec":{"internalTrafficPolicy":"Local"}}'
kubectl wait --for=condition=Ready pod/echo-w1
for i in 1 2 3; do kubectl exec cli-w1 -- sh -c 'echo hi | nc -u -p 40000 -w2 10.43.100.53 9000'; sleep 1; done
echo new flow:; kubectl exec cli-w1 -- sh -c 'echo hi | nc -u -p 40001 -w2 10.43.100.53 9000'
```

`kubectl patch -p` merges the JavaScript Object Notation (JSON) into the Service's spec, changing one field. From one run:

```text
pod/echo-w1 created
service/echo patched
pod/echo-w1 condition met
echo-7fd94d7d8f-kxvxt
echo-7fd94d7d8f-kxvxt
echo-7fd94d7d8f-kxvxt
new flow:
echo-w1
```

```bash on:w1
conntrack -L -p udp --orig-dst 10.43.100.53
nft list table ip kube-proxy | sed -n '/chain local-.*echo/,/^\t}/p'
```

```text
udp      17 109 src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000 src=10.42.2.5 dst=10.42.1.3 sport=9000 dport=40000 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 2 flow entries have been shown.
udp      17 25 src=10.42.1.3 dst=10.43.100.53 sport=40001 dport=9000 src=10.42.1.6 dst=10.42.1.3 sport=9000 dport=40001 mark=0 use=1
```

```text
	chain local-HAOI4LZB-default/echo/udp/echo {
		meta l4proto udp dnat to 10.42.1.6:9000
	}
```

**Task 3.** Clear the stale entry on w1, so cli-w1's flow from port 40000 is answered on w1.

```bash on:w1
conntrack -D -p udp --orig-port-src 40000 --orig-dst 10.43.100.53
```

```bash on:cp
kubectl exec cli-w1 -- sh -c 'echo hi | nc -u -p 40000 -w2 10.43.100.53 9000'
```

```bash on:w1
conntrack -L -p udp --orig-port-src 40000
```

```text
udp      17 107 src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000 src=10.42.2.5 dst=10.42.1.3 sport=9000 dport=40000 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 1 flow entries have been deleted.
```

```text
echo-w1
```

```text
conntrack v1.4.8 (conntrack-tools): 1 flow entries have been shown.
udp      17 25 src=10.42.1.3 dst=10.43.100.53 sport=40000 dport=9000 src=10.42.1.6 dst=10.42.1.3 sport=9000 dport=40000 mark=0 use=1
```

### What happened

After the patch, w1's rules for echo are one `local-…` chain with one destination, `echo-w1` at `10.42.1.6`. A new
flow from port 40001 got it at once. The flow from port 40000 didn't: its entry, made before the change, still says
replies come from `10.42.2.5` on w2, and kube-proxy left it, because that pod still serves echo. With a datagram a
second, the 120-second timer never ran out.

`conntrack -D` with the same filters as `-L` deleted that one entry and printed it. The next datagram from port
40000 found no entry, went through the rules, and got `echo-w1`; the new entry isn't `[ASSURED]` yet and has the
30-second timeout. When you change a UDP Service's policy and old clients must follow at once, this is the step
to remember: list the entries for the ClusterIP on each client's node and delete the ones that point at the old
place.

```quiz
question: "Why did kube-proxy delete the entry in Part 2 but not in Part 3?"
choices:
  - text: "In Part 2 the entry's backend left the Service; in Part 3 the backend still served echo, only w1's rules no longer chose it"
    correct: true
    why: "The reconciler deletes UDP entries whose backend is no longer a serving endpoint; a policy change on a live endpoint isn't that."
  - text: "Because Part 3 used internalTrafficPolicy, which disables conntrack"
    why: "conntrack tracks the flow whatever the policy; the rules only decide the first packet."
  - text: "Because the entry in Part 3 was TCP"
    why: "Both are the same UDP flow from port 40000."
```

## Summary

- With session affinity by client address, kube-proxy sends a client's new connections to the pod it got first, until a timeout runs out: three hours by default.
- In nftables mode that memory is one set of client addresses per endpoint, on each node separately. You read cli-w1's address and its remaining time in one of them.
- Affinity sees only the source address, so everyone behind one proxy or NAT device counts as one client.
- A conntrack entry has an original direction, from the client to the ClusterIP, and a reply direction, which names the chosen pod. Every later packet of the flow follows the entry, not the Service rules.
- When a UDP backend leaves the Service, kube-proxy deletes the entries that point at it. You deleted a pod and saw the same flow move to the other one.
- After a policy change, an entry whose backend still serves the Service stays for as long as the client keeps sending. You found that entry and deleted it, and the next datagram followed the new rules.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Session affinity | Sending a client's new connections to the backend it got before | Part 1 — Keep each client on one pod |
| Dynamic set | An nftables set that rules add elements to and whose elements can expire | Concepts for this lab |
| Flow | For UDP, the packets that share source and destination addresses and ports | Concepts for this lab |
| Conntrack entry | The kernel's record of one flow, with the backend chosen for it | Part 2 — A UDP flow and its conntrack entry |
| Original direction | What the client sent, addressed to the ClusterIP | Part 2 — A UDP flow and its conntrack entry |
| Reply direction | What replies look like, coming from the chosen pod | Part 2 — A UDP flow and its conntrack entry |
| Assured | The mark on an entry whose flow has had packets both ways, so it is kept longer | Part 2 — A UDP flow and its conntrack entry |
| Conntrack reconciler | The part of kube-proxy that compares UDP entries with the current endpoints and deletes stale ones | Concepts for this lab |
| Stale entry | An entry that keeps a flow on a backend the rules would no longer choose | Part 3 — A stale entry that kube-proxy leaves |

## Verify

```console
labctl check svc-fabric-affinity-conntrack
```

## Security lens

- Affinity by source address can concentrate load: one NAT or proxy in front of many users pins them all to one
  pod. Watch for one pod far busier than the rest of a sticky Service; the fix is affinity in the application
  (a cookie at an ingress) rather than in kube-proxy.
- `conntrack -D` with too wide a filter drops live flows of everyone on the node. Always run the same filters with
  `-L` first and read what would go.
- A stale UDP entry keeps a client talking to a backend you meant to move away from, for example one you're
  draining because it misbehaves. When moving traffic matters for safety, clear the entries; don't wait for them.

## Further consideration

1. A TCP client in Part 3's situation would also keep its connection to w2's pod. Why is that usually fine for TCP,
   and when isn't it?
2. You set `timeoutSeconds: 60` on web-sticky. What do users see if they pause for two minutes, and what does that
   say about keeping state in a pod?

## Reference

- [Kubernetes: kube-proxy command-line reference](https://kubernetes.io/docs/reference/command-line-tools-reference/kube-proxy/): `--conntrack-max-per-core` (default 32768, 0 leaves the limit as it is) and `--conntrack-min` (default 131072) (Concepts, Going deeper)
- [Linux kernel: Netfilter conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_max`, `nf_conntrack_count`, entries stored once per direction (Going deeper)
- [Linux kernel source, nf_conntrack_core.c](https://github.com/torvalds/linux/blob/master/net/netfilter/nf_conntrack_core.c): the "table full, dropping packet" warning when no entry can be allocated (Going deeper)
- [Linux kernel: IP sysctl, tcp_retries2](https://docs.kernel.org/networking/ip-sysctl.html): how long TCP retransmits before it gives up on a connection (Concepts)
- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): session affinity by ClientIP and its timeout, kube-proxy and conntrack (Concepts, Parts 1–3)
- [Kubernetes API: Service](https://kubernetes.io/docs/reference/kubernetes-api/service-resources/service-v1/): `sessionAffinity`, `sessionAffinityConfig.clientIP.timeoutSeconds` (default 10800, at most 86400), `internalTrafficPolicy` (Concepts, Part 1)
- [KEP-3866: Add an nftables-based kube-proxy backend, "Session affinity"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#session-affinity): iptables' affinity-specific recent sets against nftables' general sets, arbitrary keys and a changeable affinity key, the sketch with one set per Service (Concepts)
- [kubernetes/kubernetes issue 126130: Implement a kube-proxy conntrack reconciler](https://github.com/kubernetes/kubernetes/issues/126130) (opened July 16, 2024): stale UDP entries still reported, event-based cleanup that never reconciles after a failure, only known-stale entries deleted, UDP the only protocol that needs it (Concepts, Part 2)
- [Kubernetes pull request 127318: kube-proxy conntrack reconciler](https://github.com/kubernetes/kubernetes/pull/127318): deleting stale UDP entries after each sync, milestone 1.32 (Concepts, Parts 2–3)
- [Linux kernel: nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_udp_timeout` 30 s and `nf_conntrack_udp_timeout_stream` 120 s (Concepts, Part 2)
- [conntrack(8) manual page](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L`, `-D`, `-p`, `--orig-port-src`, `--orig-dst` (Concepts, Parts 2–3)
- [nft(8) manual page](https://www.netfilter.org/projects/nftables/manpage.html): sets with `flags dynamic,timeout` and `update @set` (Concepts, Part 1)
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): `nc` options `-l`, `-u`, `-p`, `-w`, `-e` (Concepts)
