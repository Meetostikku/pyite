# Services, kube-proxy and CoreDNS
## Introduction

**The problem.** A pod's address lasts only as long as the pod. Every time a pod is replaced, its successor gets a new address, often on another node, so a client that remembered the old one now talks to nothing. Clients need something that stays put: one address and one name for "the web shop", whichever pods are behind it at the moment, and a way to spread requests over those pods.

**Kubernetes's answer: the Service.** A Service picks its pods by label and gets a virtual address that no interface owns. An agent on every node, kube-proxy, rewrites packets sent to that address so they reach one of the pods, and the cluster's Domain Name System (DNS) server, CoreDNS, answers the Service's name with it. Why Kubernetes chose a virtual address over handing clients every pod's address in DNS, and labels over a fixed member list, is told in `platform-reading-kubernetes` (Job 3). This lab's own history, how the list of a Service's pods was split into slices and where CoreDNS came from, sits in "Going deeper" folds next to the mechanisms it explains.

**Where this lab fits.** `platform-reading-kubernetes`, this module's first lesson, names the four jobs a cluster network does. `platform-kubernetes-pods` and `platform-kubernetes-pod-network` did the first two: an address for every pod, and pod to pod across the racks. This third lab of the `platform-kubernetes` series does the third, Services: the ClusterIP and kube-proxy's rules, names from CoreDNS, a NodePort for the outside, and what happens when no pod is ready. The next lab, `platform-kubernetes-network-policy`, decides who may talk to whom.

## Before you start

- **The pod-to-pod lab**, the step before this one: Deployment web, pod cli, and how a packet for a pod address crosses the racks.
- **Network Address Translation (NAT) and connection tracking on Linux:** destination and source NAT, the chains a packet passes, and what one tracked connection records. The Docker networking lab shows all of them on one host.
- **Domain Name System (DNS) basics:** a client asks a resolver for a name and gets an address back.

## Scenario
Deployment `web` now has a pod in each rack, and pod `cli` on `cp` can reach both by their pod
addresses. But pod addresses change every time a pod is replaced, and nobody wants to pick one by
hand.

In this lab you give `web` one stable Internet Protocol (IP) address and one name, find the rules that make that
address work, and open it to `client`, a machine outside the cluster.

Then you see what a Service
does when no pod is ready behind it, and teach CoreDNS to log its queries and to ask a Domain Name System (DNS) server
on `client` for the company's own zone, `corp.example`.

| Node | Role | Address | Pods (yours may differ) |
|---|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31`, `10.0.2.1/31` | — |
| `leaf1` | rack 1 leaf, AS 65101 | `192.168.1.1/24` br0 | — |
| `leaf2` | rack 2 leaf, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | — |
| `cp` | control plane | `192.168.1.10/24` eth1 | `cli` 10.42.0.3, CoreDNS 10.42.0.2 |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | `web-…sccdd` 10.42.1.3 |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | `web-…d2h5x` 10.42.2.2 |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — (from Task 5: dnsmasq for `corp.example`) |

## Concepts for this lab

**A Service is a stable front for changing pods.** A Kubernetes Service selects pods by label
(`app: web`) and gets a virtual address, the **ClusterIP**, from the Service range
`10.43.0.0/16`. The pods behind it come and go; the ClusterIP stays for the Service's whole life.
Think of a shop's phone number that rings whichever assistant is free: callers never learn the
assistants' own extensions.

**Why a virtual address and not round-robin DNS.** Publishing one DNS record per pod would be
simpler, and the Kubernetes documentation answers why Services don't rely on it: many DNS
implementations ignore record lifetimes (time to live, TTL) and cache answers after they expire, some
applications look a name up once and keep the result forever, and the very low TTLs a changing set
of pods would need could load DNS heavily ([Kubernetes: Virtual IPs and service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/)).

A ClusterIP never changes, so a client that caches it forever is still right. The cost is
everything this lab takes apart: rules on every node that must follow every pod change.

**Why you don't pick the ClusterIP.** The same page states one of Kubernetes' design rules: you
should not be exposed to failures "through no fault of your own", so the Service's Application Programming Interface (API) doesn't make you
choose an address that might collide with someone else's choice. The API server allocates the
ClusterIP from the Service range.

If you do want a fixed one, the range is split in two bands: automatic
allocation prefers the upper band, so an address you assign by hand from the lower band is less
likely to clash ([Kubernetes: Virtual IPs and service proxies, "Avoiding collisions"](https://kubernetes.io/docs/reference/networking/virtual-ips/)).

**Endpoints.** The control plane (the API server and its controllers) keeps an **EndpointSlice** per Service: the addresses and ports of
the selected pods, each marked ready or not. A pod that fails its readiness check stops getting new
connections within seconds (Part 4); one that is deleted leaves the slice.

A Service's list is cut into slices so that a change to one pod rewrites a small object, not one
huge list. The fold below says what went wrong with the single list Kubernetes used before.

<details class="deeper"><summary>Going deeper: from Endpoints to EndpointSlices</summary>

Until EndpointSlices became stable in Kubernetes 1.21, a Service's members lived in a single Endpoints object, which had to be rewritten and sent to every node's kube-proxy whenever any one pod changed. The EndpointSlice proposal (KEP-752, Kubernetes Enhancement Proposal 752) records what broke: etcd refuses objects larger than 1.5 megabytes by default, so a very large Service stopped updating, and a rolling upgrade generated traffic that grew with the square of the endpoint count ([KEP-752, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices)). Slicing the list keeps each update small.

</details>

**No one owns the ClusterIP.** No interface anywhere has `10.43.x.x`, no process listens on it,
and no router has a route for it. Instead **kube-proxy**, an agent on every node, watches Services
and EndpointSlices and writes Network Address Translation (NAT) rules into each node's kernel. A
packet with a ClusterIP destination is rewritten to one pod's address by Destination NAT (DNAT)
before it is routed, on the node where it was sent.

**Why on the sending node.** Kubernetes' original networking design note says each node's
kube-proxy traps traffic to Service addresses and redirects it to a backend, which gives "a highly-available
load-balancing solution with low performance overhead by balancing client traffic from a node on
that same node" ([Kubernetes design proposal: Networking, "Pod to service"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)).

There is no central load balancer to fail or to queue behind. The cost: every node holds the rules
for every Service, and a node with missing or stale rules breaks Services only for the pods on that
node, while the same request from another node works.

<details class="deeper"><summary>Going deeper: kube-proxy's three modes</summary>

kube-proxy has three modes: `iptables` (the default, used here), `ipvs` (the kernel's IP Virtual
Server (IPVS), a hash table instead of a rule list, for clusters with thousands of Services) and
`nftables` (newer, general availability in Kubernetes 1.33). Cilium can replace kube-proxy with
extended Berkeley Packet Filter (eBPF) programs.

**How it got to three.** The first mode, userspace, was deprecated and removed from the code in
Kubernetes 1.26. The nftables
proposal (KEP-3866) explains why its authors want to replace iptables, which is still the default. The iptables
API can't change one rule: adding a rule means locking, downloading the whole ruleset, editing it and
uploading it again, which gets slower as the number of Services grows. And on the data path the
number of rules grows with the number of Services, so every packet walks more of them. Upstream
development has also moved from iptables to nftables ([KEP-3866, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy)).

**What happened to ipvs.** The ipvs mode was added in 2017 to solve those problems, but the
documentation now calls it an experiment: it delivered faster rule updates and higher throughput, yet
the kernel's IPVS API "turned out to be a bad match" for the Services API and never covered all its
edge cases. It is deprecated since 1.35, and nftables is the recommended replacement. As of 1.38 the
default is still iptables, and the documentation advises setting the mode explicitly so an upgrade
can't change it under you ([Kubernetes: Virtual IPs and service proxies, "Proxy modes" and "IPVS proxy mode"](https://kubernetes.io/docs/reference/networking/virtual-ips/)).

</details>

**kube-proxy's iptables chains.** Every packet in the `nat` table's `PREROUTING` chain (packets that pods send) and `OUTPUT`
chain (packets the node itself sends) jumps to `KUBE-SERVICES`:

| Chain | One per | Does |
|---|---|---|
| `KUBE-SERVICES` | node | matches destination ClusterIP and port, jumps to the Service's chain |
| `KUBE-SVC-<hash>` | Service | picks an endpoint at random: rule 1 with probability 1/n, the next 1/(n−1), … |
| `KUBE-SEP-<hash>` | endpoint | DNAT to that pod's address and port |
| `KUBE-MARK-MASQ` | node | marks a packet for Source NAT (SNAT) on its way out |
| `KUBE-NODEPORTS` | node | the same for packets arriving on a node's own address at a NodePort |

**conntrack makes it stick.** NAT decisions for a Transmission Control Protocol (TCP) connection are made once, on its first packet. The kernel's connection
tracker (conntrack) remembers each connection's original and translated addresses, so its later
packets and replies are translated the same way: load balancing is per connection, not per packet.

**Names: CoreDNS.** Every Service gets a Domain Name System (DNS) name,
`<service>.<namespace>.svc.cluster.local`, served by **CoreDNS**, the cluster's DNS server, which
itself sits behind the Service `kube-dns` at `10.43.0.10`. The kubelet writes each pod's
`/etc/resolv.conf` to point there, with a search list so `web` alone works, and `ndots:5`: any name
with fewer than five dots is tried with each search suffix first.

A **headless** Service
(`clusterIP: None`) has no virtual address; its name resolves straight to the pod addresses, for
clients that want to pick a pod themselves (databases, for example, often run as a StatefulSet, a set of
pods that keep their names).

The Service in front of CoreDNS still carries the name of the add-on CoreDNS replaced, kube-dns (`platform-reading-kubernetes`, "Going deeper: where CoreDNS came from", tells that story).

**NodePort.** A Service of type NodePort also listens on one port (30000–32767) on **every
node's** own addresses. Anything that can reach a node can reach the Service, wherever the pods
are. With the default `externalTrafficPolicy: Cluster`, the node also rewrites the source address
(SNAT) to one of its own, whichever node the chosen pod is on, so the reply comes back through it,
to be translated back.

## Part 1 — One address for two pods

**Predict.** `cli` sends six requests to one ClusterIP. Will they all go to the same pod? Which
node does the translation: cp, the node of the chosen pod, or a router?

**Task 1.** Create a ClusterIP Service `web` in front of the `app: web` pods, then call it six times.

| Command, argument | What it does |
|---|---|
| `kubectl apply -f -` | reads the object from standard input: here the lines between `<<'YAML'` and `YAML` (a shell here-document) |
| `kubectl get endpointslices -l kubernetes.io/service-name=web` | lists the slices with that label; the control plane puts it on every slice it makes for a Service |
| `kubectl exec cli -- <command>` | runs the command inside pod `cli`; everything after `--` belongs to the command |
| `wget -q -O- -T2` | BusyBox's `wget`: no progress (`-q`), the page to standard output (`-O-`), give up after 2 seconds (`-T2`) |

Each web pod's page is its own host name, so the output shows which pod answered.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
YAML
kubectl get svc web
kubectl get endpointslices -l kubernetes.io/service-name=web
for i in 1 2 3 4 5 6; do kubectl exec cli -- wget -qO- -T2 http://web/; done
```

```text
NAME   TYPE        CLUSTER-IP      EXTERNAL-IP   PORT(S)   AGE
web    ClusterIP   10.43.198.167   <none>        80/TCP    3s
NAME        ADDRESSTYPE   PORTS   ENDPOINTS             AGE
web-6k67l   IPv4          80      10.42.2.2,10.42.1.3   3s
web-744959bc5c-d2h5x
web-744959bc5c-sccdd
web-744959bc5c-sccdd
web-744959bc5c-d2h5x
web-744959bc5c-sccdd
web-744959bc5c-sccdd
```

Your ClusterIP is picked at random from `10.43.0.0/16`; use your own below. Now the rules kube-proxy
wrote on cp, and the connections it translated.

| Command, argument | What it does |
|---|---|
| `iptables-save -t nat` | prints every rule of the `nat` table as you would type it: `-A <chain> <match> -j <target>` |
| `grep 'default/web[ :"]'` | kube-proxy comments each rule with the Service's `namespace/name`; this keeps `default/web` followed by a space, colon or quote, so not `web-np` or `web-headless` |
| `conntrack -L -p tcp --dport 80` | lists the connection tracker's TCP entries whose original destination port is 80 |
| `grep 10.43` | keeps the entries sent to a ClusterIP |

```bash on:cp
iptables-save -t nat | grep 'default/web[ :"]'
conntrack -L -p tcp --dport 80 | grep 10.43
```

```text
-A KUBE-SEP-7YDD5GITEQOMMY7E -s 10.42.2.2/32 -m comment --comment "default/web" -j KUBE-MARK-MASQ
-A KUBE-SEP-7YDD5GITEQOMMY7E -p tcp -m comment --comment "default/web" -m tcp -j DNAT --to-destination 10.42.2.2:80
-A KUBE-SEP-NP2E52J3IQ4ABRDI -s 10.42.1.3/32 -m comment --comment "default/web" -j KUBE-MARK-MASQ
-A KUBE-SEP-NP2E52J3IQ4ABRDI -p tcp -m comment --comment "default/web" -m tcp -j DNAT --to-destination 10.42.1.3:80
-A KUBE-SERVICES -d 10.43.198.167/32 -p tcp -m comment --comment "default/web cluster IP" -m tcp --dport 80 -j KUBE-SVC-LOLE4ISW44XBNF3G
-A KUBE-SVC-LOLE4ISW44XBNF3G ! -s 10.42.0.0/16 -d 10.43.198.167/32 -p tcp -m comment --comment "default/web cluster IP" -m tcp --dport 80 -j KUBE-MARK-MASQ
-A KUBE-SVC-LOLE4ISW44XBNF3G -m comment --comment "default/web -> 10.42.1.3:80" -m statistic --mode random --probability 0.50000000000 -j KUBE-SEP-NP2E52J3IQ4ABRDI
-A KUBE-SVC-LOLE4ISW44XBNF3G -m comment --comment "default/web -> 10.42.2.2:80" -j KUBE-SEP-7YDD5GITEQOMMY7E
tcp      6 119 TIME_WAIT src=10.42.0.3 dst=10.43.198.167 sport=41986 dport=80 src=10.42.2.2 dst=10.42.0.3 sport=80 dport=41986 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=10.42.0.3 dst=10.43.198.167 sport=42024 dport=80 src=10.42.1.3 dst=10.42.0.3 sport=80 dport=42024 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 6 flow entries have been shown.
```

(Trimmed to two of the six conntrack entries: there is one per `wget`, since each is its own TCP
connection, and each stays in `TIME_WAIT` for 120 seconds. The ports and the pod each connection
went to differ in every run.)

```show
title: cli calls the ClusterIP
text: Simulated. The ClusterIP is translated on cp, the sending pod's node, before the packet is routed; after that it is ordinary pod-to-pod traffic.
tables:
  "cp: conntrack":
    columns: [original, reply]
    rows:
      - [—, —]
simulate:
  - caption: cli sends a SYN with source 10.42.0.3 and destination 10.43.198.167 port 80. It arrives on cni0 in cp's PREROUTING chain.
  - caption: KUBE-SERVICES matches the ClusterIP and jumps to KUBE-SVC. The statistic rule picks the first endpoint with probability 0.5; this time it falls through to the w2 pod's KUBE-SEP chain.
  - caption: KUBE-SEP rewrites the destination to 10.42.2.2:80 and conntrack records both directions.
    tables: {"cp: conntrack": {del: ["—"], set: [["10.42.0.3 → 10.43.198.167:80", "10.42.2.2:80 → 10.42.0.3"]]}}
  - caption: Now the packet is routed like any pod packet, into flannel.1 and across the fabric towards w2.
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "SYN → 10.42.2.2:80 (VXLAN)", color: "#1c7ed6"}
  - caption: The reply has source 10.42.2.2. conntrack on cp finds the connection and rewrites the source back to the ClusterIP before cli sees it.
    send:
      - {path: [w2, leaf2, spine1, leaf1, cp], label: "SYN-ACK (VXLAN)", color: "#2b8a3e"}
```

```show
title: Three chains, then conntrack
text: The rules kube-proxy wrote on cp for Service web, and two connections from cli they translated.
simplifies: The KUBE-MARK-MASQ rules and the comments are left out; two of conntrack's six entries are shown.
scene:
  type: table
  refs: {"cp: Service rules (nat table)": {jump: "cp: one chain per pod (KUBE-SEP)"}}
  from: "platform-kubernetes-services, iptables-save -t nat and conntrack -L on cp (Part 1)"
tables:
  "cp: Service rules (nat table)":
    columns: [rule, match, jump]
    rows:
      - [KUBE-SERVICES, "-d 10.43.198.167 tcp dport 80", KUBE-SVC-LOLE4ISW44XBNF3G]
      - [KUBE-SVC rule 1, "random, probability 0.5", KUBE-SEP-NP2E52J3IQ4ABRDI]
      - [KUBE-SVC rule 2, (everything else), KUBE-SEP-7YDD5GITEQOMMY7E]
  "cp: one chain per pod (KUBE-SEP)":
    columns: [chain, DNAT to]
    rows:
      - [KUBE-SEP-NP2E52J3IQ4ABRDI, "10.42.1.3:80"]
      - [KUBE-SEP-7YDD5GITEQOMMY7E, "10.42.2.2:80"]
  "cp: connections (conntrack)":
    columns: [source port, original dst, reply src]
    rows: []
simulate:
  - caption: cli, 10.42.0.3, sends a SYN to the ClusterIP 10.43.198.167 port 80. KUBE-SERVICES, the list of every Service, matches it and jumps to web's own chain (KUBE-SVC).
    mark: {"cp: Service rules (nat table)": {KUBE-SERVICES: info}}
  - caption: Rule 1 picks the w1 pod half the time. This connection, source port 41986, wasn't picked, so it falls through to rule 2.
    mark: {"cp: Service rules (nat table)": {KUBE-SERVICES: null, KUBE-SVC rule 1: muted, KUBE-SVC rule 2: ok}}
  - caption: Rule 2's chain rewrites the destination to the w2 pod, 10.42.2.2:80. conntrack keeps the mapping, so the reply is rewritten back.
    mark: {"cp: one chain per pod (KUBE-SEP)": {KUBE-SEP-7YDD5GITEQOMMY7E: ok}}
    tables: {"cp: connections (conntrack)": {set: [["41986", "10.43.198.167:80", "10.42.2.2:80"]]}}
  - caption: The next connection, port 42024, is picked by rule 1 and lands on the w1 pod.
    mark: {"cp: Service rules (nat table)": {KUBE-SVC rule 1: ok, KUBE-SVC rule 2: null}, "cp: one chain per pod (KUBE-SEP)": {KUBE-SEP-7YDD5GITEQOMMY7E: null, KUBE-SEP-NP2E52J3IQ4ABRDI: ok}}
    tables: {"cp: connections (conntrack)": {set: [["42024", "10.43.198.167:80", "10.42.1.3:80"]]}}
```

### What happened

The six requests went to both pods, in no fixed order: each `wget` is a new TCP connection, and
each new connection walks `KUBE-SVC-LOLE4ISW44XBNF3G` again. With two endpoints the first rule
takes 50 %, and the last takes everything left.

Each conntrack entry has two halves: the original direction, what `cli` sent (destination
`10.43.198.167` port 80), and the reply direction, what the kernel expects back (source `10.42.2.2`
or `10.42.1.3`). That difference is the DNAT. The translation happened on cp, the node of the
pod that sent the packet; leaf1, the spine and the destination node never see the ClusterIP.

```quiz
question: "cli connects to ClusterIP 10.43.198.167. Where is the destination rewritten to a pod address?"
choices:
  - text: "On cp, the node of the sending pod, in kube-proxy's NAT rules before routing"
    correct: true
    why: "KUBE-SERVICES and KUBE-SEP in cp's PREROUTING chain DNAT the packet; it then travels as pod-to-pod traffic."
  - text: "On leaf1, which has a route for the Service range"
    why: "No router knows 10.43.0.0/16; the ClusterIP never leaves the sending node."
  - text: "On the node of the chosen pod, which owns the ClusterIP"
    why: "No interface owns a ClusterIP; the chosen pod's node only ever sees the pod address."
```

<details class="deeper"><summary>Going deeper: how kube-proxy chooses, and what happens when pods change</summary>

The choice of pod is made by the iptables `statistic` match, rule by rule, only for the first packet of a connection.

**The masquerade marks.** `KUBE-MARK-MASQ` in `KUBE-SVC` only fires for sources outside `10.42.0.0/16` (such as a process on the node itself), and in `KUBE-SEP` only for a pod reaching itself through its own Service (hairpin).

**The arithmetic.** For n endpoints, rule 1 matches with probability 1/n. If it doesn't, rule 2 matches with 1/(n−1) of what's left, and so on; the last rule has no probability and catches the rest. Each endpoint ends up with exactly 1/n. With 3 endpoints: 1/3, then 1/2 of the remaining 2/3 (= 1/3), then the last 1/3.

**EndpointSlices.** Each slice holds up to 100 endpoints by default. Each endpoint carries three conditions: `ready` (passes readiness, should get new traffic), `serving` (passes readiness even while terminating) and `terminating`. kube-proxy normally programs only `ready` endpoints. When a Service has none, it falls back to the endpoints that are still `serving` while `terminating`, so a rolling restart doesn't drop traffic. It does this separately for the cluster-wide endpoint list and, with a `Local` traffic policy, for the node's own endpoints: kube-proxy's `CategorizeEndpoints` says so in its source. (The kubernetes.io page on virtual IPs describes only the `Local` case.)

**When a pod goes away.** kube-proxy removes its `KUBE-SEP` chain. Existing TCP connections keep their conntrack entry and keep sending to the old address until the connection ends, a reset arrives or the entry times out. For User Datagram Protocol (UDP) flows, kube-proxy deletes the matching conntrack entries, because a UDP "connection" would otherwise stick to a dead pod indefinitely.

**Session affinity in iptables.** With `sessionAffinity: ClientIP` (Part 4), kube-proxy adds the `recent` match: a client's address is remembered per endpoint, and new connections from it go to the same pod for `timeoutSeconds`.

</details>

## Part 2 — Names: CoreDNS and headless Services

**Predict.** `cli` resolves `web`. How many DNS queries does it send before it gets an answer, and
for which names?

**Task 2.** Create a headless Service `web-headless`, then resolve both names from `cli`.
`clusterIP: None` makes it headless; `nslookup <name>`, BusyBox's lookup tool, asks the nameserver
in the pod's `/etc/resolv.conf` and prints each answer or error.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-headless
spec:
  clusterIP: None
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
YAML
kubectl exec cli -- cat /etc/resolv.conf
kubectl exec cli -- nslookup web
kubectl exec cli -- nslookup web-headless
```

```text
search default.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.43.0.10
options ndots:5
Server:		10.43.0.10
Address:	10.43.0.10:53

** server can't find web.cluster.local: NXDOMAIN

Name:	web.default.svc.cluster.local
Address: 10.43.198.167

** server can't find web.svc.cluster.local: NXDOMAIN

command terminated with exit code 1
Server:		10.43.0.10
Address:	10.43.0.10:53

** server can't find web-headless.cluster.local: NXDOMAIN

** server can't find web-headless.svc.cluster.local: NXDOMAIN

Name:	web-headless.default.svc.cluster.local
Address: 10.42.2.2
Name:	web-headless.default.svc.cluster.local
Address: 10.42.1.3
command terminated with exit code 1
```

(Trimmed: BusyBox's `nslookup` prints each NXDOMAIN ("no such name") twice, once for the IPv4 and once for the IPv6
question. The NXDOMAIN answers also make it exit with code 1, although the name it wanted was found.
The two `web-headless` addresses come back in either order: the Corefile below has the `loadbalance`
plugin, which shuffles the address (A) records in every answer.)

```show
title: One short name, three questions
text: cli looks up web and web-headless. The answers are what nslookup printed in Part 2.
simplifies: The DNAT of kube-dns's ClusterIP to the CoreDNS pod is left out (it works like web's); each line is one question and its answer.
scene:
  type: ladder
  parties: [{cli: "cli (nslookup)"}, {dns: "kube-dns 10.43.0.10"}]
  from: "platform-kubernetes-services, resolv.conf and nslookup in pod cli (Part 2)"
simulate:
  - caption: "cli's /etc/resolv.conf names 10.43.0.10 and three search suffixes, with ndots:5. web has no dots, so each suffix is tried."
    mark: {cli: {text: "search: 3 suffixes", tone: info}}
  - caption: Three questions go to kube-dns, one per suffix. A? asks for an address (an A record).
    send:
      - {from: cli, to: dns, label: "A? web.default.svc.cluster.local"}
      - {from: cli, to: dns, label: "A? web.svc.cluster.local", at: 0.3}
      - {from: cli, to: dns, label: "A? web.cluster.local", at: 0.6}
  - caption: CoreDNS knows Service web in namespace default and answers with its ClusterIP. The other two names don't exist, so each gets NXDOMAIN (no such name).
    send:
      - {from: dns, to: cli, label: "web.cluster.local: no such name"}
      - {from: dns, to: cli, label: "address 10.43.198.167 (A)", at: 0.3}
      - {from: dns, to: cli, label: "web.svc.cluster.local: no such name", at: 0.6}
    mark: {dns: {text: Service web found, tone: ok}}
  - caption: nslookup prints the answer and still exits with code 1, because of the two NXDOMAINs. Every lookup of a short name pays the extra questions.
    mark: {cli: {text: "exit code 1", tone: warn}}
  - caption: web-headless has no ClusterIP. Two suffixes again get NXDOMAIN; the full name gets one A record per ready pod.
    send:
      - {from: cli, to: dns, label: "A? web-headless, under each suffix"}
      - {from: dns, to: cli, label: "2 x no such name (NXDOMAIN)", at: 0.4}
      - {from: dns, to: cli, label: "two addresses: 10.42.2.2, 10.42.1.3", at: 0.8}
    mark: {cli: {text: two pod addresses, tone: ok}}
```

Now CoreDNS's own side, in namespace `kube-system` (`-n`), where the add-ons run. Its configuration,
the **Corefile**, is the key `Corefile` of ConfigMap `coredns`, which `-o jsonpath='{.data.Corefile}'`
prints alone.

```bash on:cp
kubectl -n kube-system get svc kube-dns
kubectl -n kube-system get configmap coredns -o jsonpath='{.data.Corefile}'
```

```text
NAME       TYPE        CLUSTER-IP   EXTERNAL-IP   PORT(S)                  AGE
kube-dns   ClusterIP   10.43.0.10   <none>        53/UDP,53/TCP,9153/TCP   34m
# File managed by k3s. DO NOT EDIT.
# See: https://docs.k3s.io/advanced#coredns-custom-configuration-imports
.:53 {
    errors
    health
    ready
    kubernetes cluster.local in-addr.arpa ip6.arpa {
      pods insecure
      fallthrough in-addr.arpa ip6.arpa
    }
    hosts /etc/coredns/NodeHosts {
      ttl 60
      reload 15s
      fallthrough
    }
    prometheus :9153
    cache 30
    loop
    reload
    loadbalance
    import /etc/coredns/custom/*.override
    forward . /etc/resolv.conf
}
import /etc/coredns/custom/*.server
```

`.:53 { … }` is a server block for every zone (`.`, the root) on port 53; each line in it names a
**plugin**, run in CoreDNS's fixed order, not the order written.

### What happened

The pod's resolver sent `web` to `10.43.0.10` (CoreDNS behind the `kube-dns` Service) with each
search suffix. Only `web.default.svc.cluster.local` exists, and its A record is the ClusterIP. For
`web-headless` CoreDNS returned the two pod addresses instead. The Corefile shows where answers
come from: the `kubernetes` plugin answers for `cluster.local` from the API server's Services and
EndpointSlices, `hosts /etc/coredns/NodeHosts` answers the node names, and `forward . /etc/resolv.conf`
sends everything else to the resolvers in the node's own `/etc/resolv.conf`. The two `import
/etc/coredns/custom/…` lines are k3s's hook for your own additions; Part 5 uses them.

`ndots:5` explains a common surprise: an external name such as `api.example.com` (two dots) costs
up to four queries, the search suffixes first; a trailing dot (`api.example.com.`) skips the list.

```quiz
question: "A pod looks up api.example.com with ndots:5 in its resolv.conf. What does its resolver do first?"
choices:
  - text: "It asks for api.example.com directly, because the name has dots in it"
    why: "Two dots is fewer than five, so the search suffixes are tried first."
  - text: "It tries api.example.com with each search suffix, such as api.example.com.default.svc.cluster.local"
    correct: true
    why: "Names with fewer than ndots dots go through the search list first, costing extra queries for external names."
  - text: "It sends the query to the node's resolver, skipping CoreDNS"
    why: "The pod's only nameserver is 10.43.0.10, CoreDNS; CoreDNS forwards external names itself."
```

<details class="deeper"><summary>Going deeper: the records CoreDNS serves, and the parallel-query race</summary>

The Kubernetes DNS specification defines which records exist: IPv4 address records (A), IPv6 address records (AAAA), service records (SRV) and pointer records (PTR) for reverse lookups. CoreDNS's `kubernetes` plugin builds them from Services and EndpointSlices.

| Record | Example | Answer |
|---|---|---|
| A / AAAA for a ClusterIP Service | `web.default.svc.cluster.local` | the ClusterIP |
| A / AAAA for a headless Service | `web-headless.default.svc.cluster.local` | every ready pod address |
| SRV for a named port | `_http._tcp.web.default.svc.cluster.local` | port number and target name |
| PTR | `167.198.43.10.in-addr.arpa` | the Service name |

A per-pod name under a headless Service (`<hostname>.web-headless…`) exists only when the pod sets `hostname` and `subdomain`, as StatefulSets do. Answers from the `kubernetes` plugin have a time to live (TTL) of 5 seconds by default, so clients re-ask often and see pod changes quickly.

**The parallel-query race.** A resolver that asks for a name's A and AAAA records at the same time, from the same UDP socket, sends two packets through the DNAT to the `kube-dns` ClusterIP at the same moment, and the connection tracker could lose one of them. The symptom, reported in Kubernetes issue 56903, is a DNS lookup that now and then takes 5 seconds: the resolver's timeout, after which it asks again. Two ways around it, and their limits:

- `options single-request-reopen` in `resolv.conf` (set through a pod's `dnsConfig`) makes glibc's resolver send the second query from a new socket. It is a glibc option (resolv.conf(5)): musl, the C library of Alpine-based images, can't be set this way, so in those pods the option does nothing.
- NodeLocal DNSCache, a DNS cache on each node that pods reach without kube-proxy's DNAT and connection tracking: the Kubernetes documentation gives fewer conntrack races as one reason for it.

</details>

## Part 3 — From outside: NodePort

`client` is outside the cluster: it can reach the nodes' `192.168.x.x` addresses through the
fabric, but has no route to `10.42.0.0/16` or `10.43.0.0/16`.

**Predict.** `client` connects to cp's address at port 30080, and the pod chosen is on w2. What
source address will the web pod see?

**Task 3.** Create a NodePort Service `web-np` on port 30080 and call it from `client`.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-np
spec:
  type: NodePort
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, nodePort: 30080, protocol: TCP}
YAML
```

On `client` (`curl -s`: no progress meter; `-m3`: give up after 3 seconds):

```bash on:client
for i in 1 2 3; do curl -s -m3 http://192.168.1.10:30080/; done
```

```show
title: client's connection to the NodePort
text: Live packets on client's link while you run the test client fetches web through NodePort 30080.
live:
  link: client:eth1
  filter: tcp port 30080
  label: NodePort
  color: "#e8590c"
```

Back on cp: the `nat` rules for `web-np` in the `KUBE-NODEPORTS` and `KUBE-EXT-…` chains (`grep -E`
takes an extended regular expression, where `|` means "or"), and the connections to port 30080.

```bash on:cp
iptables-save -t nat | grep 'web-np' | grep -E 'NODEPORTS|EXT'
conntrack -L -p tcp --dport 30080
```

```text
-A KUBE-EXT-4UDSYVHJNXWHWIRT -m comment --comment "masquerade traffic for default/web-np external destinations" -j KUBE-MARK-MASQ
-A KUBE-NODEPORTS -d 127.0.0.0/8 -p tcp -m comment --comment "default/web-np" -m tcp --dport 30080 -m nfacct --nfacct-name  localhost_nps_accepted_pkts -j KUBE-EXT-4UDSYVHJNXWHWIRT
-A KUBE-NODEPORTS -p tcp -m comment --comment "default/web-np" -m tcp --dport 30080 -j KUBE-EXT-4UDSYVHJNXWHWIRT
tcp      6 119 TIME_WAIT src=192.168.20.100 dst=192.168.1.10 sport=40560 dport=30080 src=10.42.2.2 dst=10.42.0.0 sport=80 dport=58684 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=192.168.20.100 dst=192.168.1.10 sport=40544 dport=30080 src=10.42.1.3 dst=10.42.0.0 sport=80 dport=49547 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 3 flow entries have been shown.
```

(Trimmed to two of the three entries, one per `curl`. Which pod each went to, and the ports, differ
from run to run.)

```show
title: Two translations on cp
text: Simulated. client → cp:30080, with the chosen pod on w2.
tables:
  "cp: conntrack":
    columns: [original, reply]
    rows:
      - [—, —]
simulate:
  - caption: client sends a SYN with source 192.168.20.100 and destination 192.168.1.10 port 30080. The fabric routes it towards cp like any packet for a node.
    send:
      - {path: [client, leaf2, spine1, leaf1, cp], label: "SYN → .1.10:30080", color: "#1c7ed6"}
  - caption: "KUBE-NODEPORTS matches port 30080. KUBE-EXT marks the packet for masquerade, and KUBE-SEP rewrites the destination to 10.42.2.2:80 (DNAT)."
  - caption: The packet leaves through flannel.1, so MASQUERADE rewrites the source to cp's flannel.1 address, 10.42.0.0 (SNAT).
    tables: {"cp: conntrack": {del: ["—"], set: [["192.168.20.100 → 192.168.1.10:30080", "10.42.2.2:80 → 10.42.0.0"]]}}
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "SYN 10.42.0.0 → 10.42.2.2 (VXLAN)", color: "#1c7ed6"}
  - caption: The web pod answers 10.42.0.0, so the reply has to come back through cp, which undoes both translations and forwards it towards client.
    send:
      - {path: [w2, leaf2, spine1, leaf1, cp], label: "SYN-ACK (VXLAN)", color: "#2b8a3e"}
      - {path: [cp, leaf1, spine1, leaf2, client], label: "SYN-ACK .1.10:30080", color: "#2b8a3e", at: 2.5}
```

### What happened

Read the conntrack lines: the original direction is client's view (`192.168.20.100` →
`192.168.1.10:30080`); the reply direction says the pod (`10.42.2.2:80`) answers **`10.42.0.0`**,
cp's `flannel.1` address, on a new port. cp did DNAT (destination to the pod) and SNAT (source to
itself). Without the SNAT the pod on w2 would answer `192.168.20.100` directly, through w2's own
route, and client would get a reply whose source address it never called; its TCP stack would reset it.

The cost: the pod never learns the client's address, and the request crossed the fabric twice.
`platform-kubernetes-bgp-fabric` fixes both, with `externalTrafficPolicy: Local`.

```quiz
question: "client connects to cp:30080 and the chosen pod is on w2. Why does cp also rewrite the source address?"
choices:
  - text: "So w2's pod replies through cp, which can undo the DNAT before the reply reaches client"
    correct: true
    why: "Without SNAT the pod would answer 192.168.20.100 directly, and client would get a reply whose source address it never called."
  - text: "Because pods may only receive traffic whose source is a pod address"
    why: "Pods accept any source; with externalTrafficPolicy Local they see client's real address."
  - text: "To hide the client's address for privacy"
    why: "Losing the client address is a side effect, not the goal; it's needed for the return path."
```

<details class="deeper"><summary>Going deeper: externalTrafficPolicy, and which addresses a NodePort uses</summary>

`externalTrafficPolicy` decides whether a node may forward external traffic to a pod on another node.

| | `Cluster` (default) | `Local` |
|---|---|---|
| Which pods a node picks | any ready endpoint in the cluster | only endpoints on this node |
| Source address the pod sees | the node's (masqueraded by `KUBE-EXT`) | the real client address |
| A node with no local pod | forwards across the fabric | drops the connection |
| Health check for a load balancer | none | for `type: LoadBalancer` only: kube-proxy answers on the Service's `healthCheckNodePort`, so the load balancer skips nodes without a ready pod |

**Port range and addresses.** NodePorts come from `--service-node-port-range` (default 30000–32767). By default kube-proxy in iptables mode accepts them on every local address, including `127.0.0.1` (the `-d 127.0.0.0/8` rule above). For that it sets the kernel option `net.ipv4.conf.all.route_localnet` to 1, which lets the kernel route packets to and from loopback addresses instead of dropping them as impossible ("martian"); kube-proxy's source notes that this opens a security hole (Kubernetes issue 90259), which it closes with a DROP rule in `KUBE-FIREWALL`. `--iptables-localhost-nodeports=false` turns localhost NodePorts off.

```text
net.ipv4.conf.all.route_localnet = 1
```

`--nodeport-addresses` limits NodePorts to chosen subnets; the nftables mode uses only the node's primary addresses by default.

**LoadBalancer Services** are a NodePort plus an external address. Something outside kube-proxy must give out that address and attract traffic to the nodes: a cloud load balancer, or MetalLB announcing it by Border Gateway Protocol (BGP) in `platform-kubernetes-bgp-fabric`.

</details>

## Part 4 — When a Service has no ready pods

**Why.** A Service and its pods are separate objects, applied at different times. The Service often
comes before its Deployment, a selector can have a typo, and every pod can be unready during a bad
rollout. What does a client see while a ClusterIP has nothing behind it?

**How.** An endpoint's condition `ready` follows its pod's Ready condition: its containers run and
pass their **readiness probe**, a check the kubelet repeats every `periodSeconds` (here a Hypertext Transfer Protocol (HTTP) GET of `/ready`; a status from 200 to 399 passes).
After `failureThreshold` failures in a row the pod is no longer Ready. Nothing restarts it (that is a
liveness probe's job), but its endpoint turns `ready: false` and kube-proxy stops sending it new
connections, until the probe passes again.

For a Service with no endpoints kube-proxy writes no `KUBE-SVC` chain, but a rule in the **filter**
table (for accepting and refusing packets), in its `KUBE-SERVICES` chain, which `FORWARD` and
`OUTPUT` jump to: match the ClusterIP and port, jump to `REJECT`,
comment "… has no endpoints".

REJECT drops the packet and sends back an Internet Control Message
Protocol (ICMP) "port unreachable". From this lab's BusyBox pods, as you'll see, `wget` still waits
out its timeout.

| What `wget` in `cli` saw in this lab | How quickly | Cause |
|---|---|---|
| "download timed out" | after its `-T` timeout | a Service with no endpoints (kube-proxy's REJECT rule) |
| "download timed out" | after its `-T` timeout | an address nobody has (`10.42.2.250`) |
| "Connection refused" | at once | a NetworkPolicy denial (`platform-kubernetes-network-policy`) |
| the page | at once | at least one ready endpoint |

<details class="deeper"><summary>Going deeper: the external side, and session affinity</summary>

**NodePorts and load-balancer addresses.** For the external side of a NodePort or LoadBalancer
Service with no endpoints, the same REJECT rule goes into the filter table's `KUBE-EXTERNAL-SERVICES`
chain, which `INPUT` and `FORWARD` jump to. With a `Local` traffic policy and endpoints only on other
nodes, kube-proxy drops instead of rejecting, so that client sees a timeout.

**Session affinity.** Load balancing is per connection (Part 1). Some applications keep state in the
pod a client first reached, and want every connection from that client to go to the same pod.
`sessionAffinity: ClientIP` on the Service does that: kube-proxy remembers which endpoint each client
address used and sends its new connections there, for at most
`sessionAffinityConfig.clientIP.timeoutSeconds`, the API's "session sticky time" (default 10,800
seconds, three hours; at most one day). The default is `None`. It keys on the source address the node
sees, so many clients behind one NAT all stick to the same pod.

</details>

```show
title: orders, before and after its pods
text: "Simulated. The Service orders exists before any pod has its label; then two pods start, and one fails its readiness probe for a while."
start:
  ports:
    cp:eth1: {text: "cli on cp", tone: info}
tables:
  "EndpointSlice of orders":
    columns: [endpoint, ready]
    rows: []
  "cp: kube-proxy's rules for orders":
    columns: [table, rule]
    rows: []
simulate:
  - caption: Service orders selects app=orders, and no pod has that label yet. Its EndpointSlice is empty, so kube-proxy writes a REJECT rule in cp's filter table instead of a KUBE-SVC chain.
    tables: {"cp: kube-proxy's rules for orders": {set: [[filter, "KUBE-SERVICES: ClusterIP → REJECT"]]}}
  - caption: cli connects to the ClusterIP of orders. The REJECT rule on cp drops the first packet before it leaves cp and sends back ICMP port unreachable; in this lab wget still waits for its timeout, then says "download timed out".
    ports: {cp:eth1: {text: "rejected on cp", tone: bad}}
  - caption: Deployment orders starts two pods. Each passes its readiness probe, so both endpoints are ready, and kube-proxy swaps the REJECT rule for a KUBE-SVC chain with two KUBE-SEP chains.
    ports: {cp:eth1: {text: "cli on cp", tone: info}}
    tables: {"EndpointSlice of orders": {set: [[pod 1, "true"], [pod 2, "true"]]}, "cp: kube-proxy's rules for orders": {del: [filter], set: [[nat, "KUBE-SVC → pod 1 or pod 2"]]}}
  - caption: Pod 1's readiness probe fails once. The pod keeps running, but its endpoint turns ready false, and kube-proxy rewrites the chain with pod 2 only.
    tables: {"EndpointSlice of orders": {set: [[pod 1, "false"]]}, "cp: kube-proxy's rules for orders": {set: [[nat, "KUBE-SVC → pod 2"]]}}
  - caption: Pod 1 passes its probe again, and its endpoint and its KUBE-SEP chain come back.
    tables: {"EndpointSlice of orders": {set: [[pod 1, "true"]]}, "cp: kube-proxy's rules for orders": {set: [[nat, "KUBE-SVC → pod 1 or pod 2"]]}}
```

**Predict.** Service `orders` exists, but no pod has the label `app: orders`. `cli` runs
`wget -T5 http://orders/`. Does the name resolve? Does the first packet leave cp? Does `wget` wait 5 seconds,
or fail at once?

**Task 4.** Create Service `orders` before its pods, see what kube-proxy does with it, then give it a
Deployment of two pods with a readiness probe, and take one pod out of service and back.

First the Service on its own.

| Command, argument | What it does |
|---|---|
| `kubectl create service clusterip orders --tcp=80:80` | a ClusterIP Service `orders`, port 80 to target port 80 (`--tcp=<port>:<targetPort>`), selector `app: orders` from its name |
| `iptables -S KUBE-SERVICES` | the rules of chain `KUBE-SERVICES` in the filter table, the one used without `-t` (the `nat` table has a chain of the same name, Part 1) |
| `time <command>` | runs the command, then prints how long it took (`real`: wall-clock time) |

```bash on:cp
kubectl create service clusterip orders --tcp=80:80
kubectl get svc orders -o jsonpath='{.spec.selector}{"\n"}'
kubectl get endpointslices -l kubernetes.io/service-name=orders
iptables -S KUBE-SERVICES | grep default/orders
kubectl exec cli -- time wget -qO- -T5 http://orders/
```

```text
service/orders created
{"app":"orders"}
NAME           ADDRESSTYPE   PORTS     ENDPOINTS   AGE
orders-nh2wj   IPv4          <unset>   <unset>     13s
-A KUBE-SERVICES -d 10.43.143.150/32 -p tcp -m comment --comment "default/orders:80-80 has no endpoints" -m tcp --dport 80 -j REJECT --reject-with icmp-port-unreachable
wget: download timed out
Command exited with non-zero status 1
real	0m 5.03s
user	0m 0.00s
sys	0m 0.01s
command terminated with exit code 1
```

For contrast, an address nobody has: `10.42.2.250`, in w2's pod subnet.

```bash on:cp
kubectl exec cli -- time wget -qO- -T2 http://10.42.2.250/
```

```text
wget: download timed out
Command exited with non-zero status 1
real	0m 2.01s
user	0m 0.00s
sys	0m 0.01s
command terminated with exit code 1
```

Now the pods: a probe of `/ready` every 2 seconds, one failure marks a pod unready.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: orders
spec:
  replicas: 2
  selector:
    matchLabels: {app: orders}
  template:
    metadata:
      labels: {app: orders}
    spec:
      containers:
        - name: orders
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && touch /www/ready && exec httpd -f -p 80 -h /www"]
          readinessProbe:
            httpGet: {path: /ready, port: 80}
            periodSeconds: 2
            failureThreshold: 1
YAML
kubectl rollout status deployment/orders
iptables -S KUBE-SERVICES | grep -c default/orders
kubectl exec cli -- wget -qO- -T2 http://orders/
```

`kubectl rollout status` waits for the Deployment's pods; `grep -c` counts the REJECT rules left.

```text
deployment "orders" successfully rolled out
0
orders-7c9fc88f5b-65mmc
```

Take the first pod out of service by deleting its `/ready` file, wait a few probes, and read the
slice: the `jsonpath` template walks every endpoint (`{range …}{end}`) and prints its address, pod
and `ready` condition. Then put the file back.

```bash on:cp
p=$(kubectl get pods -l app=orders -o name | head -1); kubectl exec $p -- rm /www/ready; sleep 6; kubectl get pods -l app=orders; kubectl get endpointslices -l kubernetes.io/service-name=orders -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]} {.targetRef.name} ready={.conditions.ready}{"\n"}{end}'
for i in 1 2 3 4; do kubectl exec cli -- wget -qO- -T2 http://orders/; done
p=$(kubectl get pods -l app=orders -o name | head -1); kubectl exec $p -- touch /www/ready; sleep 6; kubectl get endpointslices -l kubernetes.io/service-name=orders -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]} {.targetRef.name} ready={.conditions.ready}{"\n"}{end}'
```

```text
NAME                      READY   STATUS    RESTARTS   AGE
orders-7c9fc88f5b-65mmc   0/1     Running   0          3m25s
orders-7c9fc88f5b-c4ldw   1/1     Running   0          3m25s
10.42.2.3 orders-7c9fc88f5b-65mmc ready=false
10.42.0.4 orders-7c9fc88f5b-c4ldw ready=true
orders-7c9fc88f5b-c4ldw
orders-7c9fc88f5b-c4ldw
orders-7c9fc88f5b-c4ldw
orders-7c9fc88f5b-c4ldw
10.42.2.3 orders-7c9fc88f5b-65mmc ready=true
10.42.0.4 orders-7c9fc88f5b-c4ldw ready=true
```

### What happened

`orders` resolved (else `wget` says "bad address"), and its ClusterIP met the REJECT rule on cp. Yet
`wget` waited its full 5
seconds (`real 0m 5.03s`), as it waited 2 seconds for the address nobody has.

From this client, a
Service with no endpoints and a lost packet look the same, so read the EndpointSlice (`<unset>`: no
endpoints) and the selector, and try a pod's own address. If the pod answers and the Service
doesn't, the slice is the place to look.

With the pods ready, the REJECT rule was gone. With `/ready` deleted, the first pod kept running but
its endpoint showed `ready=false`, and every request went to the other pod; with the file back it
was ready again, with no restart. A readiness probe is how a pod says "no traffic now".

```quiz
question: "cli's request to http://orders/ times out, the name resolves, and wget to a pod's own address works. Which is the first thing to look at?"
choices:
  - text: "The EndpointSlice of orders: does it list any ready endpoint?"
    correct: true
    why: "The pods answer directly, so the path to them is fine; a Service whose slice has no ready endpoint gets only kube-proxy's REJECT rule, and the selector is the usual reason."
  - text: "CoreDNS's configuration, since the name may resolve to a wrong address"
    why: "The name resolved to the Service's ClusterIP; a DNS problem shows as a lookup error such as \"bad address\"."
  - text: "The fabric's routes, since a missing route drops the packets"
    why: "The pod's own address answered, so the route to it works; the difference is the Service, not the path."
```

```quiz
question: "One orders pod's readiness probe starts failing. What happens to it?"
choices:
  - text: "The kubelet restarts its container"
    why: "Restarting is what a failing liveness probe does; a readiness probe only changes whether the pod is Ready."
  - text: "It keeps running, and its endpoint stays in the slice with ready false, so it gets no new connections"
    correct: true
    why: "The endpoint's ready condition follows the pod's Ready condition, and kube-proxy only sends new connections to ready endpoints."
  - text: "The Deployment deletes it and starts a new pod"
    why: "A Deployment replaces pods that are gone, not pods that are unready; the pod stays until it is ready again."
```

## Part 5 — CoreDNS: its query log and a stub domain

**Why.** Pods ask CoreDNS for every name, the company's own too: `app.corp.example` is known only to a
server on the users' local area network (LAN). And when a lookup fails, you want to see which
questions reached CoreDNS.

**How.** The `log` plugin writes one line per query, with its client, name, type, response code
(`NOERROR`, `NXDOMAIN`, …) and time taken. `forward` sends queries on to other DNS servers. A **stub domain** is a server block for one zone that forwards
to that zone's own server: for each query CoreDNS picks the block with the longest matching zone, so
`corp.example:53 { … }` takes every name under `corp.example` and `.:53` keeps the rest. Each block
has its own plugins, so it needs its own `log`.

k3s manages the Corefile (its first line says so) and writes its manifest again when it starts. For
your additions its CoreDNS mounts an optional ConfigMap, `coredns-custom` in `kube-system`, at
`/etc/coredns/custom`: `import …/*.override`, inside `.:53`, takes in each key ending in `.override`,
and `import …/*.server` adds each key ending in `.server` as a server block of its own.

```show
title: A lookup of app.corp.example
text: "Simulated. With the stub domain in place, cli resolves app.corp.example; the two plugins it uses are log and forward."
simplifies: The DNAT of kube-dns's ClusterIP to the CoreDNS pod is left out, and of each A and AAAA pair only the A question is drawn.
scene:
  type: ladder
  parties: [{cli: "cli (nslookup)"}, {dns: "CoreDNS"}, {corp: "client (dnsmasq)"}]
  from: "platform-kubernetes-services, coredns-custom and nslookup app.corp.example in pod cli (Part 5)"
simulate:
  - caption: "BusyBox's nslookup in cli asks for the name as written (it printed no NXDOMAIN for any search suffix). Its longest matching zone is corp.example, so the corp.example:53 block takes it: log writes a line, and forward sends the query to 192.168.20.100."
    send:
      - {from: cli, to: dns, label: "A? app.corp.example"}
      - {from: dns, to: corp, label: "A? app.corp.example", at: 0.5}
    mark: {dns: {text: "corp.example · forward", tone: info}}
  - caption: dnsmasq on client knows app.corp.example and answers with its address; CoreDNS passes the answer back to cli.
    send:
      - {from: corp, to: dns, label: "A 192.168.20.100"}
      - {from: dns, to: cli, label: "A 192.168.20.100", at: 0.5}
    mark: {cli: {text: "192.168.20.100", tone: ok}}
  - caption: "A query for a cluster name, such as orders.default.svc.cluster.local, still goes to .:53, where the kubernetes plugin answers it and the log line from log.override records it."
    send:
      - {from: cli, to: dns, label: "A? orders.default.svc.cluster.local"}
      - {from: dns, to: cli, label: "NOERROR (ClusterIP)", at: 0.5}
    mark: {dns: {text: ".:53 · log", tone: info}}
```

**Predict.** Before you add anything, `cli` looks up `app.corp.example`. Which line of the Corefile
from Part 2 handles it, and where does the question go?

**Task 5.** Start a DNS server for `corp.example` on `client`, then turn on CoreDNS's query log and
add the stub domain through `coredns-custom`, and resolve `app.corp.example` from `cli`.

On `client`, dnsmasq serves the zone (`pkill -f` first stops a copy started earlier):

| Line | What it does |
|---|---|
| `listen-address=192.168.20.100`, `bind-interfaces` | answer only on that address |
| `no-resolv`, `no-hosts` | read no upstream servers from `/etc/resolv.conf`, and not `/etc/hosts` |
| `local=/corp.example/` | answer names under `corp.example` itself: "no such name" for any it doesn't know |
| `host-record=app.corp.example,192.168.20.100` | the one name, and its address |
| `log-queries`, `log-facility=…` | write each query to that file |

```bash on:client
cat > /etc/dnsmasq-corp.conf <<'CONF'
listen-address=192.168.20.100
bind-interfaces
no-resolv
no-hosts
local=/corp.example/
host-record=app.corp.example,192.168.20.100
log-queries
log-facility=/var/log/dnsmasq-corp.log
CONF
pkill -f 'dnsmasq --conf-file=/etc/dnsmasq-corp.conf'
dnsmasq --conf-file=/etc/dnsmasq-corp.conf
```

On cp, `log.override` adds `log` to `.:53`, and `corp.server` is the stub domain's block, with its own
`log`, `errors` (logs the block's errors) and the `forward`. CoreDNS's `reload` plugin would notice the
change once the kubelet has updated the mounted files; `rollout restart` starts a new CoreDNS pod now.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: ConfigMap
metadata:
  name: coredns-custom
  namespace: kube-system
data:
  log.override: |
    log
  corp.server: |
    corp.example:53 {
      log
      errors
      forward . 192.168.20.100
    }
YAML
kubectl -n kube-system rollout restart deploy/coredns
kubectl -n kube-system rollout status deploy/coredns
kubectl exec cli -- nslookup app.corp.example
kubectl -n kube-system logs deploy/coredns --tail=8
```

(`kubectl logs deploy/coredns --tail=8`: the last 8 lines of output of a pod of that Deployment.)

```text
Server:		10.43.0.10
Address:	10.43.0.10:53

Name:	app.corp.example
Address: 192.168.20.100

Non-authoritative answer:
…
[INFO] 10.42.0.3:40177 - 53347 "A IN orders.default.svc.cluster.local. udp 50 false 512" NOERROR qr,aa,rd 98 0.000421167s
[INFO] 10.42.0.3:40177 - 3173 "AAAA IN orders.default.svc.cluster.local. udp 50 false 512" NOERROR qr,aa,rd 143 0.000604542s
[INFO] 10.42.0.3:36679 - 19493 "AAAA IN app.corp.example. udp 34 false 512" NOERROR qr,rd,ra 34 0.002226333s
[INFO] 10.42.0.3:36679 - 38197 "A IN app.corp.example. udp 34 false 512" NOERROR qr,aa,rd,ra 66 0.002493333s
…
Dec 26 00:08:54 dnsmasq[332]: started, version 2.90 cachesize 150
…
Dec 26 00:08:54 dnsmasq[332]: warning: no upstream servers configured
Dec 26 00:08:54 dnsmasq[332]: using only locally-known addresses for corp.example
Dec 26 00:08:54 dnsmasq[332]: cleared cache
Dec 26 00:09:00 dnsmasq[332]: query[AAAA] app.corp.example from 192.168.2.12
Dec 26 00:09:00 dnsmasq[332]: config app.corp.example is NODATA-IPv6
Dec 26 00:09:00 dnsmasq[332]: query[A] app.corp.example from 192.168.2.12
Dec 26 00:09:00 dnsmasq[332]: config app.corp.example is 192.168.20.100
…
```

### What happened

Before the change, `app.corp.example` fell to `.:53`, whose `forward . /etc/resolv.conf` sent it to
the node's resolvers; no public server has `corp.example`, since `.example` is reserved for examples
(Request for Comments (RFC) 2606). With the stub domain, the
longest-match rule gave the name to `corp.example:53`, whose `forward` asked `client`. dnsmasq saw
the queries come from `192.168.2.12`, w2's address: the new CoreDNS pod ran on w2 in this run, and
pod traffic leaving the pod network is source-NATed by its node.

<details class="deeper"><summary>Going deeper: reading a CoreDNS log line</summary>

Left to right: `10.42.0.3:36679` is `cli` and its port, `38197` the query ID, `"A IN app.corp.example.
udp …"` the question, then `NOERROR`, the header flags (`aa`: the answer came with authority, here
from dnsmasq) and the time: about 2.5 ms for the trip to `client`, against under 1 ms for
`orders.default.svc.cluster.local`, which the `kubernetes` plugin answered itself. Each lookup is an
A and an AAAA question; dnsmasq has no IPv6 address for the name (`NODATA-IPv6`).

</details>

```quiz
question: "coredns-custom has corp.server with a block for corp.example:53. Which server block answers a pod's query for web.default.svc.cluster.local?"
choices:
  - text: "corp.example:53, because the custom block is read last"
    why: "Blocks aren't chosen by order: CoreDNS picks the block whose zone is the longest match for the name, and cluster.local isn't under corp.example."
  - text: ".:53, the block whose zone (the root) is the longest match for that name"
    correct: true
    why: "Only names under corp.example match the stub domain's zone; everything else, cluster names included, stays with .:53."
  - text: "Both: CoreDNS asks every block and returns the first answer"
    why: "Each query goes to exactly one server block, the one with the most specific zone."
```

```quiz
question: "You added log.override, but the CoreDNS log shows no line for app.corp.example. while the cluster names are logged. Why?"
choices:
  - text: "The log plugin only logs NXDOMAIN answers"
    why: "log writes a line for every query it sees, whatever the response code."
  - text: "*.override files go into .:53 only; the corp.example:53 block needs its own log line"
    correct: true
    why: "Each server block has its own plugin list, and a .override key is imported only inside .:53."
  - text: "Forwarded queries can't be logged"
    why: "log runs before forward in the plugin chain of the block that has it, so forwarded queries are logged there."
```

## Implementation notes

- k3s runs kube-proxy in `iptables` mode inside the `k3s` process, using the iptables binaries it
  ships, here in nf_tables form (`iptables -V` shows `nf_tables`). `nft list ruleset` shows the same
  rules in nftables syntax.
- `conntrack-max-per-core=0` is set in this lab so kube-proxy leaves the node's conntrack table size
  alone (the lab virtual machine's kernel setting is shared by every lab).
- k3s's CoreDNS adds a `hosts /etc/coredns/NodeHosts` block, so node names resolve too.
- From Task 5 on, CoreDNS keeps the `log` plugin and the `corp.example` stub domain for the rest of
  the series (one log line per query; names under `corp.example` only), and `client` runs dnsmasq on
  port 53. To undo one, delete its key from `coredns-custom` and restart CoreDNS.
- After Task 5's restart, CoreDNS may run on another node than the Scenario's table shows.
## Summary

- A Service gives a changing set of pods one address and one name. The ClusterIP stays for the Service's whole life, while the EndpointSlice behind it follows the pods.
- No interface owns a ClusterIP and no router has a route to it. kube-proxy's rules on the sending node rewrite the destination to one pod before the packet is routed.
- The rules walk from the node's list of Services to the Service's own chain, which picks a pod at random, and then to that pod's chain, which rewrites the address. conntrack repeats the choice for the rest of the connection, so balancing is per connection.
- CoreDNS answers a Service's name with its ClusterIP, and a headless Service's name with the pod addresses. A short name works because the pod's resolver tries each search suffix.
- A NodePort opens the Service on every node. By default the node also rewrites the source address, so replies come back through it and the pod doesn't see the client's address.
- A Service with no endpoints gets a REJECT rule. In this lab the client still waited for its timeout, so the EndpointSlice, not the client, tells you what is wrong.
- A failing readiness probe takes a pod out of service without restarting it.
- CoreDNS gives each query to the server block with the longest matching zone, which is how you sent the company's zone to its own server.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service | A stable address and name in front of the pods that a label selects | Concepts for this lab |
| ClusterIP | The Service's virtual address, which no interface owns | Concepts for this lab |
| EndpointSlice | The list of the selected pods' addresses and ports, each marked ready or not | Concepts for this lab |
| kube-proxy | The agent on every node that writes the rules for Services into the kernel | Concepts for this lab |
| conntrack | The kernel's connection tracker, which applies the same translation to a whole connection | Concepts for this lab |
| Headless Service | A Service with no virtual address, whose name resolves to the pod addresses | Concepts for this lab |
| Search list, ndots | The suffixes a resolver tries, and how many dots a name needs to be tried as written first | Concepts for this lab |
| NodePort | One port, open on every node's own addresses, that leads to the Service | Concepts for this lab |
| Readiness probe | A check the kubelet repeats; a pod that fails it gets no new connections | Part 4 — When a Service has no ready pods |
| Corefile | CoreDNS's configuration file, made of server blocks and plugins | Part 2 — Names: CoreDNS and headless Services |
| Stub domain | A server block that forwards one zone to that zone's own server | Part 5 — CoreDNS: its query log and a stub domain |

## Verify
```console
labctl check platform-kubernetes-services
```

## Security lens

- A NodePort opens the Service on every node's addresses, including nodes with no pod for it. A
  forgotten NodePort is a hole in the perimeter: `kubectl get svc -A | grep NodePort` lists them.
- CoreDNS answers every Service name to every pod: `nslookup` on `*.svc.cluster.local` maps your
  whole application for an attacker inside one pod.
- Stop it: block 30000–32767 at the fabric edge except where needed, and limit which pods may talk
  to which with NetworkPolicy, the next lab.
- A stub domain trusts its server with the whole zone: forward only to servers you run. The query
  log is an audit trail, and sensitive.

## Further consideration

1. kube-proxy's iptables mode checks Services one rule at a time. What happens to a new
   connection's setup time with 10,000 Services, and why does IPVS or nftables mode help?
2. Load balancing here is per connection. What does that mean for a client that keeps one
   long-lived connection (gRPC, a database pool) when you scale the Deployment from 2 to 10 pods?
3. A readiness probe that checks a shared database takes every pod out at once when the database
   is slow. What should a readiness probe check?
## Reference
- [Kubernetes: Services](https://kubernetes.io/docs/concepts/services-networking/service/): ClusterIP, NodePort, headless Services (all Parts)
- [Kubernetes: Virtual IPs and Service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): random endpoint choice in iptables mode, `sessionAffinity` timeout 10,800 s, terminating endpoints, `--nodeport-addresses` (`primary` default in nftables mode, all local addresses in iptables mode) (Going deeper).
- [Kubernetes: Using source IP](https://kubernetes.io/docs/tutorials/services/source-ip/): NodePort traffic is source NAT'd by default; `Local` preserves the client address (Concepts, Going deeper).
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): 100 endpoints per slice by default, `ready`/`serving`/`terminating` (Going deeper).
- [kube-proxy `pkg/proxy/conntrack/cleanup.go`](https://github.com/kubernetes/kubernetes/blob/master/pkg/proxy/conntrack/cleanup.go): removal of stale UDP conntrack entries (Going deeper).
- [CoreDNS `kubernetes` plugin](https://coredns.io/plugins/kubernetes/): default TTL 5 seconds (Going deeper).
- [Kubernetes: Virtual IPs and service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): kube-proxy modes, iptables chains (Part 1)
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): names, search list, ndots (Part 2)
- [CoreDNS kubernetes plugin](https://coredns.io/plugins/kubernetes/): how CoreDNS answers for cluster.local (Part 2)
- [CoreDNS loadbalance plugin](https://coredns.io/plugins/loadbalance/): shuffles the order of A records in each answer (Part 2)
- [conntrack(8)](https://manpages.debian.org/stable/conntrack/conntrack.8.en.html): reading original and reply tuples (Parts 1, 3)
- [kube-proxy `pkg/proxy/topology.go`](https://github.com/kubernetes/kubernetes/blob/master/pkg/proxy/topology.go): `CategorizeEndpoints` falls back to serving-terminating endpoints when there are no ready ones, separately for the cluster-wide and the node-local lists (Part 1, Going deeper).
- [kube-proxy `pkg/proxy/iptables/proxier.go`](https://github.com/kubernetes/kubernetes/blob/master/pkg/proxy/iptables/proxier.go): the REJECT rule with the comment "has no endpoints" in the filter table's `KUBE-SERVICES` (ClusterIP) and `KUBE-EXTERNAL-SERVICES` (NodePort, external and load-balancer addresses), the jumps from `FORWARD`/`OUTPUT` and `INPUT`/`FORWARD`, the `recent` match for session affinity, and `route_localnet` set for localhost NodePorts, with its security note (Parts 1, 3, 4).
- [Kubernetes API: Service v1](https://kubernetes.io/docs/reference/kubernetes-api/service-resources/service-v1/): `healthCheckNodePort` applies only to type LoadBalancer with `externalTrafficPolicy: Local`; `sessionAffinity` (default `None`) and `timeoutSeconds` (default 10,800, at most 86,400) (Parts 3, 4).
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `route_localnet`, loopback addresses not treated as martian (Part 3, Going deeper).
- [kube-proxy command line](https://kubernetes.io/docs/reference/command-line-tools-reference/kube-proxy/): `--iptables-localhost-nodeports` (Part 3, Going deeper).
- [Kubernetes issue 56903](https://github.com/kubernetes/kubernetes/issues/56903): intermittent 5-second DNS delays, two queries sent from one UDP socket at once (Part 2, Going deeper).
- [resolv.conf(5)](https://man7.org/linux/man-pages/man5/resolv.conf.5.html): `single-request-reopen`, a glibc resolver option (Part 2, Going deeper).
- [musl: functional differences from glibc](https://wiki.musl-libc.org/functional-differences-from-glibc.html): musl sends its queries in parallel and can't be set to `single-request` or `single-request-reopen` (Part 2, Going deeper).
- [Kubernetes: Using NodeLocal DNSCache](https://kubernetes.io/docs/tasks/administer-cluster/nodelocaldns/): skipping the DNAT and connection tracking for DNS reduces conntrack races (Part 2, Going deeper).
- [Kubernetes: Configure liveness, readiness and startup probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/): HTTP probes succeed on status 200–399, `periodSeconds`, `failureThreshold`; a failing readiness probe makes the pod not ready without restarting it (Part 4).
- [Kubernetes: EndpointSlices, conditions](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/#conditions): `ready` follows the pod's Ready condition (Part 4).
- [kubectl create service clusterip](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/kubectl_create_service_clusterip/): `--tcp=<port>:<targetPort>` (Part 4).
- [iptables-extensions(8)](https://manpages.debian.org/stable/iptables/iptables-extensions.8.en.html): the REJECT target, `icmp-port-unreachable` by default (Part 4).
- [k3s: CoreDNS custom configuration imports](https://docs.k3s.io/advanced#coredns-custom-configuration-imports): ConfigMap `coredns-custom` in `kube-system`, `*.override` keys imported into `.:53`, `*.server` keys as extra server blocks, mounted under `/etc/coredns/custom` (Part 5).
- [k3s v1.37.4 `manifests/coredns.yaml`](https://github.com/k3s-io/k3s/blob/v1.37.4%2Bk3s1/manifests/coredns.yaml): the Corefile's two `import` lines and the optional `coredns-custom` volume at `/etc/coredns/custom` (Parts 2, 5).
- [k3s: Managing packaged components](https://docs.k3s.io/installation/packaged-components): k3s writes its packaged manifests, CoreDNS's among them, again when it starts (Part 5).
- [CoreDNS manual: configuration](https://coredns.io/manual/configuration/): server blocks, the most specific zone (longest suffix match) takes a query, plugin order set by `plugin.cfg`, not by the Corefile (Parts 2, 5).
- [CoreDNS `log` plugin](https://coredns.io/plugins/log/): one line per query, its default format (Part 5).
- [CoreDNS `forward` plugin](https://coredns.io/plugins/forward/): forwarding a zone to other DNS servers (Part 5).
- [CoreDNS `reload` plugin](https://coredns.io/plugins/reload/): checks the Corefile every 30 s (±15 s) and, since 1.7.0, the files it imports (Part 5).
- [CoreDNS `plugin.cfg`](https://github.com/coredns/coredns/blob/master/plugin.cfg): `log` comes before `forward` in the plugin chain (Part 5).
- [Kubernetes: ConfigMaps, mounted ConfigMaps are updated automatically](https://kubernetes.io/docs/concepts/configuration/configmap/#mounted-configmaps-are-updated-automatically): the delay before a pod sees a changed ConfigMap (Part 5).
- [RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1): the header flags in CoreDNS's log, `qr`, `aa`, `rd`, `ra` (Part 5).
- [dnsmasq(8)](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): `listen-address`, `bind-interfaces`, `no-resolv`, `no-hosts`, `local`, `host-record`, `log-queries`, `log-facility` (Part 5).
- [RFC 2606 §2](https://www.rfc-editor.org/rfc/rfc2606.html#section-2): `.example` is reserved for examples (Part 5).
- [Kubernetes: Virtual IPs and service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): why Services use proxying rather than round-robin DNS; "Avoiding collisions" and the two ClusterIP bands; "Proxy modes" (iptables the default in 1.38, set the mode explicitly); the ipvs note (an experiment, a bad match for the Services API, deprecated since 1.35) (Concepts).
- [KEP-752: EndpointSlice API, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices): one Endpoints object rewritten for every change, etcd's 1.5 MB limit, quadratic update traffic (Concepts, Going deeper).
- [Kubernetes: Service, "EndpointSlices"](https://kubernetes.io/docs/concepts/services-networking/service/): stable since 1.21 (Concepts, Going deeper).
- [Kubernetes design proposal: Networking, "Pod to service"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md) (kubernetes/design-proposals-archive): kube-proxy on every node, balancing client traffic on the client's own node (Concepts).
- [KEP-3866: nftables kube-proxy backend, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy): userspace mode removed in 1.26; iptables' whole-ruleset updates and per-Service rule walk; ipvs added in 2017; upstream moving to nftables (Concepts).
