# Services, kube-proxy and CoreDNS

## Scenario

Deployment `web` now has a pod in each rack, and pod `cli` on `cp` can reach both by their pod
addresses. But pod addresses change every time a pod is replaced, and nobody wants to pick one by
hand. In this lab you give `web` one stable Internet Protocol (IP) address and one name, find the rules that make that
address work, and open it to `client`, a machine outside the cluster.

| Node | Role | Address | Pods (yours may differ) |
|---|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31`, `10.0.2.1/31` | — |
| `leaf1` | rack 1 leaf, AS 65101 | `192.168.1.1/24` br0 | — |
| `leaf2` | rack 2 leaf, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | — |
| `cp` | control plane | `192.168.1.10/24` eth1 | `cli` 10.42.0.3, CoreDNS 10.42.0.2 |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | `web-…sccdd` 10.42.1.3 |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | `web-…d2h5x` 10.42.2.2 |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — |

## Concepts for this lab

**A Service is a stable front for changing pods.** A Kubernetes Service selects pods by label
(`app: web`) and gets a virtual address, the **ClusterIP**, from the Service range
`10.43.0.0/16`. The pods behind it come and go; the ClusterIP stays for the Service's whole life.
Think of a shop's phone number that rings whichever assistant is free: callers never learn the
assistants' own extensions.

**Endpoints.** The control plane (the Application Programming Interface (API) server and its controllers) keeps an **EndpointSlice** per Service: the addresses and ports of
the selected pods that are ready right now. When a pod dies or fails its readiness check, it leaves
the slice within seconds.

**No one owns the ClusterIP.** No interface anywhere has `10.43.x.x`, no process listens on it,
and no router has a route for it. Instead **kube-proxy**, an agent on every node, watches Services
and EndpointSlices and writes Network Address Translation (NAT) rules into each node's kernel. A
packet with a ClusterIP destination is rewritten to one pod's address by Destination NAT (DNAT)
before it is routed, on the node where it was sent. kube-proxy has three modes: `iptables` (the
default, used here), `ipvs` (the kernel's IP Virtual Server (IPVS), a hash table instead of a rule list,
for clusters with thousands of Services) and `nftables` (newer, general availability in Kubernetes
1.33). Cilium can replace kube-proxy with extended Berkeley Packet Filter (eBPF) programs.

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
tracker (conntrack) remembers each connection's original and translated addresses, so every later
packet of that connection, and every reply, is translated the same way without walking the rules
again. That's why load balancing here is per connection, not per packet.

**Names: CoreDNS.** Every Service gets a Domain Name System (DNS) name,
`<service>.<namespace>.svc.cluster.local`, served by **CoreDNS**, the cluster's DNS server, which
itself sits behind the Service `kube-dns` at `10.43.0.10`. The kubelet writes each pod's
`/etc/resolv.conf` to point there, with a search list so `web` alone works, and `ndots:5`: any name
with fewer than five dots is tried with each search suffix first. A **headless** Service
(`clusterIP: None`) has no virtual address; its name resolves straight to the pod addresses, for
clients that want to pick a pod themselves (databases, StatefulSets).

**NodePort.** A Service of type NodePort also listens on one port (30000–32767) on **every
node's** own addresses. Anything that can reach a node can reach the Service, wherever the pods
are. With the default `externalTrafficPolicy: Cluster`, the node also rewrites the source address
(SNAT) to one of its own, whichever node the chosen pod is on, so the reply comes back through it,
to be translated back.

## Part 1 — One address for two pods

**Predict.** `cli` sends six requests to one ClusterIP. Will they all go to the same pod? Which
node does the translation: cp, the node of the chosen pod, or a router?

**Task 1.** Create a ClusterIP Service `web` in front of the `app: web` pods, then call it six times.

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
wrote on cp, and the connections it translated:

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

### What happened

The six requests went to both pods, in no fixed order: each `wget` is a new TCP connection, and
each new connection walks `KUBE-SVC-LOLE4ISW44XBNF3G` again. With two endpoints the first rule
takes 50 %, and the last takes everything left. With three pods you would see 0.333, then 0.5,
then the last rule, which is still a fair one-in-three.

Each conntrack entry has two halves. The original direction is what `cli` sent: destination
`10.43.198.167` port 80. The reply direction is what the kernel expects back: source `10.42.2.2`
or `10.42.1.3`. That difference is the DNAT. The translation happened on cp, the node of the
pod that sent the packet; leaf1, the spine and the destination node never see the ClusterIP.
`KUBE-MARK-MASQ` in `KUBE-SVC` only fires for sources outside `10.42.0.0/16` (such as a process on
the node itself), and in `KUBE-SEP` only for a pod reaching itself through its own Service (hairpin).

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

**The arithmetic.** For n endpoints, rule 1 matches with probability 1/n. If it doesn't, rule 2 matches with 1/(n−1) of what's left, and so on; the last rule has no probability and catches the rest. Each endpoint ends up with exactly 1/n. With 3 endpoints: 1/3, then 1/2 of the remaining 2/3 (= 1/3), then the last 1/3.

**EndpointSlices.** Each slice holds up to 100 endpoints by default. Each endpoint carries three conditions: `ready` (passes readiness, should get new traffic), `serving` (passes readiness even while terminating) and `terminating`. kube-proxy normally programs only `ready` endpoints. With `externalTrafficPolicy: Local`, if all of a node's local endpoints are terminating, it forwards to those still `serving` rather than dropping traffic.

**When a pod goes away.** kube-proxy removes its `KUBE-SEP` chain. Existing TCP connections keep their conntrack entry and keep sending to the old address until the connection ends, a reset arrives or the entry times out. For User Datagram Protocol (UDP) flows, kube-proxy deletes the matching conntrack entries, because a UDP "connection" would otherwise stick to a dead pod indefinitely.

**Session affinity.** `sessionAffinity: ClientIP` makes kube-proxy add the `recent` match: a client's address is remembered per endpoint, and new connections from it go to the same pod for `timeoutSeconds` (default 10,800, three hours).

</details>

## Part 2 — Names: CoreDNS and headless Services

**Predict.** `cli` resolves `web`. How many DNS queries does it send before it gets an answer, and
for which names?

**Task 2.** Create a headless Service `web-headless`, then resolve both names from `cli`.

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

(Trimmed: BusyBox's `nslookup` prints each NXDOMAIN twice, once for the IPv4 and once for the IPv6
question. The NXDOMAIN answers also make it exit with code 1, although the name it wanted was found.
The two `web-headless` addresses come back in either order: the Corefile below has the `loadbalance`
plugin, which shuffles A records in every answer.)

```show
title: One short name, three questions
text: Simulated. cli and CoreDNS both run on cp, so the questions never leave the node; the kube-dns ClusterIP is translated exactly like web's.
tables:
  "cli: DNS answers":
    columns: [name tried, answer]
    rows:
      - [web.default.svc.cluster.local, "?"]
      - [web.svc.cluster.local, "?"]
      - [web.cluster.local, "?"]
simulate:
  - caption: "web has 0 dots, fewer than ndots:5, so the resolver appends each search suffix in turn. BusyBox sends them all at once; glibc would go one by one and stop at the first answer."
  - caption: The query for web.default.svc.cluster.local goes to 10.43.0.10, DNAT to the CoreDNS pod. Its kubernetes plugin knows the Service and answers with the ClusterIP.
    tables: {"cli: DNS answers": {set: [[web.default.svc.cluster.local, "A 10.43.198.167"]]}}
  - caption: The other two names don't exist. CoreDNS answers NXDOMAIN for both, extra round trips that every lookup of an external name also pays.
    tables: {"cli: DNS answers": {set: [[web.svc.cluster.local, NXDOMAIN], [web.cluster.local, NXDOMAIN]]}}
  - caption: For the headless Service there is no ClusterIP, so CoreDNS answers with one A record per ready pod. The client connects straight to a pod; kube-proxy is not involved.
```

```bash on:cp
kubectl -n kube-system get svc kube-dns
kubectl -n kube-system get configmap coredns -o jsonpath='{.data.Corefile}'
```

### What happened

The pod's resolver sent `web` to `10.43.0.10` (CoreDNS behind the `kube-dns` Service) with each
search suffix. Only `web.default.svc.cluster.local` exists, and its A record is the ClusterIP. For
`web-headless` CoreDNS returned the two pod addresses instead. The Corefile shows where answers
come from: the `kubernetes` plugin answers for `cluster.local` from the API server's Services and
EndpointSlices, and `forward . /etc/resolv.conf` sends everything else to the node's resolver.

`ndots:5` explains a common surprise: a pod looking up `api.example.com` (two dots) tries
`api.example.com.default.svc.cluster.local` and the other suffixes first, so every external lookup
costs up to four queries. Writing the name with a trailing dot (`api.example.com.`) skips the search
list.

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

**The conntrack race.** Most C libraries send the A and AAAA queries for one name at the same time, from the same UDP socket. Both packets go through DNAT to the `kube-dns` ClusterIP at the same moment, and on older kernels the second conntrack insert could fail and the packet was dropped. The symptom is DNS lookups that take exactly 5 seconds (the resolver's retry timeout) now and then. Later kernel fixes reduced it; `options single-request-reopen` in `resolv.conf`, or a node-local DNS cache, avoids it on older nodes.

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

The cost: the web pod never learns the real client address, and the request crossed the fabric
twice (client → cp, then cp → w2). `platform-kubernetes-bgp-fabric` fixes both, by announcing the
Service only where its pods are, with `externalTrafficPolicy: Local`.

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
| Health check | none | kube-proxy serves `healthCheckNodePort` so a load balancer can skip nodes without pods |

**Port range and addresses.** NodePorts come from `--service-node-port-range` (default 30000–32767). By default kube-proxy in iptables mode accepts them on every local address, including `127.0.0.1` (the `-d 127.0.0.0/8` rule above, which needs `route_localnet=1`). `--nodeport-addresses` limits them to chosen subnets; the nftables mode uses only the node's primary addresses by default.

**LoadBalancer Services** are a NodePort plus an external address. Something outside kube-proxy must give out that address and attract traffic to the nodes: a cloud load balancer, or MetalLB announcing it by Border Gateway Protocol (BGP) in `platform-kubernetes-bgp-fabric`.

</details>

## Implementation notes

- k3s runs kube-proxy in `iptables` mode inside the `k3s` process, using the iptables binaries it
  ships, here in nf_tables form (`iptables -V` shows `nf_tables`). `nft list ruleset` shows the same
  rules in nftables syntax.
- `conntrack-max-per-core=0` is set in this lab so kube-proxy leaves the node's conntrack table size
  alone (the lab virtual machine's kernel setting is shared by every lab).
- k3s's CoreDNS adds a `hosts /etc/coredns/NodeHosts` block, so node names resolve too.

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

## Further consideration

1. kube-proxy's iptables mode checks Services one rule at a time. What happens to a new
   connection's setup time with 10,000 Services, and why does IPVS or nftables mode help?
2. Load balancing here is per connection. What does that mean for a client that keeps one
   long-lived connection (gRPC, a database pool) when you scale the Deployment from 2 to 10 pods?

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
