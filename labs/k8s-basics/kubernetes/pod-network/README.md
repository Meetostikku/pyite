# Pod to pod across nodes: flannel's VXLAN overlay
## Introduction

**The problem.** Every pod gets its own address from its node's pod range, and pods come and go all day. The routers between the racks know the nodes' own subnets, but pod addresses mean nothing to them, so a packet addressed to a pod on another node has nowhere to go. Something has to carry it from one node to the other, with its pod addresses untouched. One answer is to teach the fabric each node's pod range, native routing, which later modules of this area use.

**The answer here: an overlay.** flannel, the network plugin k3s runs by default, wraps each pod packet in an ordinary packet between the two nodes' own addresses, a tunnel the fabric already knows how to route. The wrapping it uses is the Virtual eXtensible Local Area Network (VXLAN).

**Where it came from.** VXLAN was not invented for containers. Request for Comments (RFC) 7348, by Mallik Mahalingam, Dinesh G. Dutt, Kenneth Duda and five co-authors from Broadcom, Cisco, VMware, Intel and Red Hat, was published in August 2014 as an Informational independent submission, to address problems of virtualized, multi-tenant data centers, among them the Spanning Tree Protocol (STP) blocking links that operators had paid for, the 12-bit VLAN ID's limit of 4094 Virtual LANs (VLANs), and top-of-rack switches whose Media Access Control (MAC) address tables couldn't hold every virtual machine's address ([RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)).

Its answer was to keep the physical network a routed Layer 3 network and carry Layer 2 frames across it, so the switches only learn the tunnel endpoints' addresses. On a pod network the effect is the same: the leaves and the spine learn three node addresses, never the pod addresses that change with every new pod.

**Where this lab fits.** `platform-reading-kubernetes`, this module's first lesson, tells the Kubernetes story and names the four jobs a cluster network does. `platform-kubernetes-pods` took the first job apart, an address for every pod. This second lab of the `platform-kubernetes` series takes the second apart: pod to pod across nodes, the tunnel's cost in Maximum Transmission Unit (MTU), and where flannel still uses Network Address Translation (NAT). The next lab, `platform-kubernetes-services`, puts a stable name in front of the pods.

## Before you start

- **The Pods lab**, the step before this one: a pod's veth pair, the bridge on its node, and the pod subnet each node owns.
- **Longest-prefix routing and bridges on Linux:** how a host picks a route, and what a bridge's forwarding table holds.
- **A routed leaf-spine fabric:** the routers here already carry the node subnets between the racks. You don't configure them in this lab.

## Scenario
Pod `duo` from the last lab talks to itself. The shop needs two copies of its web server, one in
each rack, so a rack can fail, and a test pod on `cp` that calls both. Pod addresses
(`10.42.x.x`) mean nothing to the leaf and spine routers. In this lab you find out how a pod in
rack 1 still reaches a pod in rack 2.

| Node | Role | Address | Pod subnet |
|---|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | — |
| `leaf1` | rack 1 leaf, AS 65101 | `192.168.1.1/24` br0 (eth2 cp, eth3 w1) | — |
| `leaf2` | rack 2 leaf, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | — |
| `cp` | control plane, rack 1 | `192.168.1.10/24` eth1 | `10.42.0.0/24` |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | `10.42.1.0/24` |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | `10.42.2.0/24` |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — |

The pod subnets are the same in every run: `cp`'s startup script gives each node its `/24` by name
(`platform-kubernetes-pods` explains why).

## Concepts for this lab

**The Kubernetes network model.** Kubernetes makes three promises and leaves the how to a plugin:
every pod gets its own Internet Protocol (IP) address; every pod can reach every other pod at that
address, on any node, without Network Address Translation (NAT); and agents on a node (the kubelet)
can reach every pod on it. So a pod on cp sees the real address of a pod on w2, and the reply comes
back with that address as its source. How the packets get there is the Container Network Interface
(CNI) plugin's job. This cluster's plugin is **flannel**.

**Each node owns a pod subnet.** The cluster has one pod range, the cluster Classless
Inter-Domain Routing (CIDR) block `10.42.0.0/16`. It is cut into one `/24` per node, written into
the node object (`spec.podCIDR`): by the controller manager in a default cluster, by name in this lab
(Lab 1). Every pod on w2 gets an address in w2's `/24`,
so "which node is `10.42.2.2` on?" has one answer: the node that owns `10.42.2.0/24`. Routing pods
then means routing a few `/24`s, one per node.

**Two ways to carry those subnets.** Either the network learns the pod subnets (native routing),
or the nodes hide pod packets inside node-to-node packets (an overlay):

| | Native routing | Overlay: Virtual Extensible Local Area Network (VXLAN) |
|---|---|---|
| What the fabric sees | pod addresses | node addresses only |
| Who must know the pod subnets | every router on the path (static routes or Border Gateway Protocol (BGP)) | only the nodes |
| Overhead per packet | none | 50 bytes of outer headers |
| flannel backend | `host-gw` (nodes on one Local Area Network (LAN) only) | `vxlan` (the default, used here) |

Native routing needs the routers to learn each node's `/24`. Calico, Cilium and kube-router do it
by speaking BGP to the fabric, the idea `platform-kubernetes-bgp-fabric`
applies to Service addresses. flannel's `host-gw` only adds routes on the nodes themselves, so it
works only when all nodes share one LAN; our nodes sit in two racks behind routers, so it can't.

**VXLAN** (Request for Comments (RFC) 7348) wraps a whole Ethernet frame in a User Datagram
Protocol (UDP) packet. Each end of the tunnel is a VXLAN Tunnel Endpoint (VTEP), here an interface
named `flannel.1` on every node; the VXLAN Network Identifier (VNI) says which virtual network a
frame belongs to (flannel uses VNI 1).

The outer packet goes node to node across the fabric like any
other UDP packet. The physical network stays a routed Layer 3 network that carries Layer 2 frames across it, so its
switches only learn the tunnel endpoints' addresses. Here the leaves and the spine learn three node
addresses, never the pod addresses that change with every new pod. (VXLAN wasn't invented for
containers; the Introduction says where it came from.)

The figure follows the first packet of a Transmission Control Protocol (TCP)
connection, its Synchronize (SYN) segment:

```figure
type: stack
title: A pod's TCP SYN, cp's pod → w2's pod, on the leaf1–spine1 link
layers:
  - {name: Outer Ethernet, bytes: 14, group: "eth1's own link header, outside its MTU"}
  - {name: Outer IPv4, bytes: 20, group: "the 50 bytes flannel.1 adds inside eth1's MTU"}
  - {name: Outer UDP, bytes: 8, group: "the 50 bytes flannel.1 adds inside eth1's MTU"}
  - {name: VXLAN, bytes: 8, group: "the 50 bytes flannel.1 adds inside eth1's MTU"}
  - {name: Inner Ethernet, bytes: 14, group: "the 50 bytes flannel.1 adds inside eth1's MTU"}
  - {name: Inner IPv4, bytes: 20, group: "the pod's IP packet, inside the pod's MTU"}
  - {name: TCP, bytes: 40, group: "the pod's IP packet, inside the pod's MTU"}
hops:
  - {at: "cli → cni0 (cp)", values: {Inner Ethernet: "cli → cni0", Inner IPv4: "10.42.0.3 → 10.42.2.2", TCP: "SYN :80"}, drop: [Outer Ethernet, Outer IPv4, Outer UDP, VXLAN]}
  - {at: "cp → leaf1 → spine1", values: {Outer IPv4: "192.168.1.10 → .2.12", Outer UDP: "dst 8472", VXLAN: "VNI 1", Inner Ethernet: "cp VTEP → w2 VTEP", Inner IPv4: "10.42.0.3 → 10.42.2.2", TCP: "SYN :80"}}
  - {at: "w2 cni0 → web pod", values: {Inner Ethernet: "cni0 → web", Inner IPv4: "10.42.0.3 → 10.42.2.2", TCP: "SYN :80"}, drop: [Outer Ethernet, Outer IPv4, Outer UDP, VXLAN]}
```

**Which bytes count against an MTU.** An interface's Maximum Transmission Unit (MTU) is the largest
IP packet it sends, not counting that interface's own Ethernet header. `flannel.1` puts an inner
Ethernet header (14 bytes) in front of the pod's IP packet, then VXLAN (8), UDP (8) and the outer IPv4
header (20). `eth1`'s MTU limits that outer IPv4 packet, so the tunnel costs 20 + 8 + 8 + 14 = **50
bytes** of it; the outer Ethernet header is `eth1`'s own link header, outside its MTU as on any packet.
A pod's interface must therefore be 50 bytes smaller than the node's.

The Linux kernel counts a VXLAN device's overhead the same way: outer IP header, UDP, VXLAN and the
(inner) Ethernet header. For any tunnel, count everything it puts inside the outer IP packet,
including an inner Ethernet header when it carries whole frames.

flannel uses UDP
port **8472**, the Linux kernel's default from before the Internet Assigned Numbers Authority (IANA)
gave VXLAN port 4789, kept "to maintain backwards compatibility"
([Linux kernel documentation: VXLAN](https://docs.kernel.org/networking/vxlan.html)); `tcpdump` still labels 8472 as OTV (Overlay Transport Virtualization), an old
protocol that used the same port.

**How a node knows where to send a frame.** flannel runs on each node and watches the node
objects. For every other node it writes three entries (flannel's vxlan backend code adds the neighbor, forwarding-database and route entries as nodes appear), which are static, not learned from traffic:

| Table | Entry for w2 (on cp) | Meaning |
|---|---|---|
| route | `10.42.2.0/24 via 10.42.2.0 dev flannel.1 onlink` | w2's pods are behind w2's VTEP |
| neighbor (Address Resolution Protocol, ARP) | `10.42.2.0 lladdr aa:1b:…` | the Media Access Control (MAC) address of w2's VTEP |
| forwarding database (FDB) | `aa:1b:… dst 192.168.2.12` | that MAC lives behind node address 192.168.2.12 |

Each node advertises its VTEP MAC address and node address in annotations on its node object,
which is how the others learn them, through the Application Programming Interface (API) server rather than through the network.

**Why push the tables instead of learning them.** RFC 7348 describes VXLAN with one control scheme
in detail, data-plane learning: a VTEP learns which remote VTEP each MAC address sits behind from the
packets it receives, and floods unknown, broadcast and multicast frames to an IP multicast group. It
also names the alternative, a central authority that distributes the MAC-to-VTEP mapping to every
VTEP ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)). flannel takes the second
road, with the Kubernetes API server as the authority.

What that buys: the fabric needs no
multicast group for flannel's own VXLAN device, because flannel's Learning option is off by default and the entries come from the API server. What it costs: the data plane is only as current as
flannel's last update, which Part 2 shows when an entry goes stale.

flannel's own README gives the reason it keeps that state in the Kubernetes API rather than its own database: it avoids running a
separate etcd cluster just for flannel ([flannel README, "Getting started on Kubernetes"](https://github.com/flannel-io/flannel#getting-started-on-kubernetes)).

<details class="deeper"><summary>Going deeper: the VXLAN header and the outer UDP packet</summary>

The VXLAN header itself is only 8 bytes; the rest of the 50 bytes are the outer IP and UDP headers that carry it and the inner frame's Ethernet header (RFC 7348 §5 shows the whole frame).

| Field | Size | Value in this lab |
|---|---|---|
| Flags | 8 bits | `0x08`: the I flag, "the VNI is valid"; the other bits are reserved and zero |
| Reserved | 24 bits | 0 |
| VNI | 24 bits | 1 (`instance 1` in `tcpdump`); 24 bits allow about 16 million virtual networks |
| Reserved | 8 bits | 0 |

**Outer UDP source port.** The sender sets it from a hash of the inner packet's addresses and ports. Different pod flows between the same two nodes then get different outer source ports, so routers that balance traffic over equal-cost paths (ECMP, equal-cost multipath) spread them across links instead of pinning all of a node pair's traffic to one link.

**Outer UDP checksum.** RFC 7348 §5 says it should be zero over IPv4; the inner TCP or UDP checksum still protects the payload. Linux sends zero unless the device was created with `udpcsum`.

**IPv6 underlay.** An IPv6 outer header is 40 bytes instead of 20, so the overhead becomes 70 bytes and the pod's MTU must shrink by 70.

</details>

## Part 1 — A Deployment across the racks

A **Deployment** keeps a number of identical pods (replicas) running and replaces any that die. Its
pods carry a label (`app: web`) so other objects can find them. Anti-affinity tells the scheduler
"never two `app: web` pods on one node", so you get one in each rack.

**Predict.** Pod `cli` on cp fetches a page from the web pod on w2. Which addresses will a capture
on the spine see as source and destination: the pods', or the nodes'?

**Task 1.** Create Deployment `web` with two replicas on w1 and w2, and pod `cli` on cp.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 2
  selector:
    matchLabels: {app: web}
  template:
    metadata:
      labels: {app: web}
    spec:
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            nodeSelectorTerms:
              - matchExpressions: [{key: kubernetes.io/hostname, operator: In, values: [w1, w2]}]
        podAntiAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            - labelSelector: {matchLabels: {app: web}}
              topologyKey: kubernetes.io/hostname
      containers:
        - name: web
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Pod
metadata:
  name: cli
spec:
  nodeName: cp
  containers:
    - name: cli
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl rollout status deployment/web
kubectl get pods -o wide
kubectl get nodes -o custom-columns=NAME:.metadata.name,PODCIDR:.spec.podCIDR
```

```text
NAME                   READY   STATUS    RESTARTS   AGE   IP          NODE   NOMINATED NODE   READINESS GATES
web-744959bc5c-d2h5x   1/1     Running   0          4s    10.42.2.2   w2     <none>           <none>
web-744959bc5c-sccdd   1/1     Running   0          4s    10.42.1.3   w1     <none>           <none>
cli                    1/1     Running   0          4s    10.42.0.3   cp     <none>           <none>
NAME   PODCIDR
cp     10.42.0.0/24
w1     10.42.1.0/24
w2     10.42.2.0/24
```

If you came from `platform-kubernetes-pods`, `duo`, `hostnet` and `hostdns` are listed too. Each pod's
address sits in its node's `/24`, and the `/24`s are the same in every run. The pods' own addresses
can differ (host-local hands out the next free one), so use yours below.

`kubectl rollout status deployment/web` waits until the Deployment's pods are all up. `-o
custom-columns=NAME:.metadata.name,PODCIDR:.spec.podCIDR` prints only the columns you name, each as
`HEADING:field path`.

Open **Capture** on the leaf1–spine1 link with the filter `udp port 8472`, or use the card, then
run the test **cli fetches a page from each web pod**:

```show
title: Pod traffic between the racks is VXLAN
text: Only packets between rack 1 and rack 2 cross the spine. Each dot is one UDP packet carrying a pod's frame.
live:
  link: leaf1:eth1
  filter: udp port 8472
  label: VXLAN
  color: "#e8590c"
```

```bash on:cp
kubectl exec cli -- wget -qO- -T2 http://10.42.2.2/
kubectl exec cli -- traceroute -n -w1 -q1 10.42.2.2
```

BusyBox `wget -qO- -T2` fetches quietly (`-q`), prints the page (`-O-`) and gives up after 2 seconds
(`-T2`). `traceroute -n` prints addresses without looking up names, `-q1` sends one probe per hop
instead of three, and `-w1` waits at most one second for each answer.

```text
web-7d464b4884-ttltz
traceroute to 10.42.2.2 (10.42.2.2), 30 hops max, 46 byte packets
 1  10.42.0.1  0.041 ms
 2  10.42.2.0  0.174 ms
 3  10.42.2.2  0.028 ms
```

The times are tiny: every link here is virtual, inside one machine.

The same capture with `tcpdump` on spine1's eth1, the link to leaf1 (one packet of each direction, trimmed):

```text
IP (tos 0x0, ttl 63, id 59994, offset 0, flags [none], proto UDP (17), length 110)
    192.168.1.10.42352 > 192.168.2.12.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP (tos 0x0, ttl 63, id 63121, offset 0, flags [DF], proto TCP (6), length 60)
    10.42.0.3.53944 > 10.42.2.2.80: Flags [S], … options [mss 9410,sackOK,TS val 321949369 ecr 0,nop,wscale 7], length 0
IP (tos 0x0, ttl 62, id 2848, offset 0, flags [none], proto UDP (17), length 110)
    192.168.2.12.58001 > 192.168.1.10.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP (tos 0x0, ttl 63, id 0, offset 0, flags [DF], proto TCP (6), length 60)
    10.42.2.2.80 > 10.42.0.3.53944: Flags [S.], … options [mss 9410,…], length 0
```

### What happened

The spine forwarded a UDP packet with source address `192.168.1.10` (cp) and destination
`192.168.2.12` (w2), destination port 8472, with `instance 1` (the VNI). Inside it, untouched, is
the pod's TCP SYN with source `10.42.0.3` and destination `10.42.2.2`. The fabric routed on node
addresses it already knew; the pod addresses only exist inside. The outer IP packet's `length 110` is
the 60-byte inner IP packet plus the 50 bytes: its 14-byte inner Ethernet header, VXLAN 8, UDP 8 and
the outer IPv4 header's own 20.

The traceroute shows the overlay from the pod's side: hop 1 is cp's `cni0` (`10.42.0.1`), hop 2 is
w2's `flannel.1` (`10.42.2.0`), hop 3 the pod. The leaves and the spine are invisible: they never
decrement the inner packet's Time to Live (TTL), only the outer one's.

```show
title: "What happened: cli's request to the web pod on w2, hop by hop"
text: "Step through Task 1's fetch the way traceroute saw it from cli: three hops, though the packet crosses five nodes."
tables:
  "traceroute -n 10.42.2.2 from cli":
    columns: [hop, address, what it is]
    rows: []
simulate:
  - caption: "cli (10.42.0.3) on cp sends its SYN to the web pod 10.42.2.2. Its first hop is cp's bridge cni0, 10.42.0.1."
    tables: {"traceroute -n 10.42.2.2 from cli": {set: [["1", 10.42.0.1, "cp's cni0"]]}}
  - caption: "cp's flannel.1 sends the pod's frame across the fabric inside VXLAN, UDP port 8472. leaf1, spine1 and leaf2 route the outer packet only, so the inner TTL is untouched and none of them is a hop."
    send: [{path: [cp, leaf1, spine1, leaf2, w2], label: "VXLAN · SYN inside", color: "#e8590c"}]
  - caption: "w2's flannel.1, 10.42.2.0, takes the frame out and is hop 2. The web pod, 10.42.2.2, is hop 3."
    tables: {"traceroute -n 10.42.2.2 from cli": {set: [["2", 10.42.2.0, "w2's flannel.1"], ["3", 10.42.2.2, web pod on w2]]}}
  - caption: "The pod's SYN-ACK goes back the same way, inside VXLAN from w2 to cp, and wget prints the pod's hostname."
    send: [{path: [w2, leaf2, spine1, leaf1, cp], label: "VXLAN · SYN-ACK inside", color: "#e8590c"}]
```

```quiz
question: "A capture on the leaf1–spine1 link shows cli's request to the web pod on w2. Which addresses are in the outer IP header?"
choices:
  - text: "Source 10.42.0.3, destination 10.42.2.2: the pods' addresses"
    why: "Those are in the inner header; the fabric never routes on pod addresses here."
  - text: "Source 192.168.1.10 (cp), destination 192.168.2.12 (w2): the nodes' addresses"
    correct: true
    why: "flannel.1 on cp wraps the pod's frame in UDP 8472 between the two nodes, which the fabric already routes."
  - text: "Source 192.168.1.1 (leaf1), destination 192.168.2.1 (leaf2)"
    why: "The leaves only forward the packet; the tunnel ends are the VTEPs on the nodes."
```

## Part 2 — How cp knows where w2's pods are

**Predict.** cp's kernel has a packet for `10.42.2.2` and an interface `flannel.1`. What three
pieces of information does it need before it can build the outer packet?

`ip route | grep 10.42` keeps only the pod routes. `ip -d link show flannel.1` adds the details
(`-d`) of the device, here its VXLAN settings. `ip neigh show dev flannel.1` and `bridge fdb show dev
flannel.1` print the neighbor table and the forwarding database for that one device. The last line
prints w2's annotations as JavaScript Object Notation (JSON), and `jq .` lays them out one per line so `grep` can pick flannel's.

```bash on:cp
ip route | grep 10.42
ip -d link show flannel.1
ip neigh show dev flannel.1
bridge fdb show dev flannel.1
kubectl get node w2 -o jsonpath='{.metadata.annotations}' | jq . | grep flannel
```

```text
10.42.0.0/24 dev cni0 proto kernel scope link src 10.42.0.1
10.42.1.0/24 via 10.42.1.0 dev flannel.1 onlink
10.42.2.0/24 via 10.42.2.0 dev flannel.1 onlink
2: flannel.1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9450 qdisc noqueue state UNKNOWN mode DEFAULT group default
    vxlan id 1 local 192.168.1.10 dev eth1 srcport 0 0 dstport 8472 ttl auto ageing 300 nolearning …
10.42.1.0 lladdr 56:b8:d9:b8:c0:b1 PERMANENT
10.42.2.0 lladdr c6:06:70:c1:b7:f8 PERMANENT
c6:06:70:c1:b7:f8 dst 192.168.2.12 self permanent
56:b8:d9:b8:c0:b1 dst 192.168.1.11 self permanent
  "flannel.alpha.coreos.com/backend-data": "{\"VNI\":1,\"VtepMAC\":\"c6:06:70:c1:b7:f8\"}",
  "flannel.alpha.coreos.com/backend-type": "vxlan",
  "flannel.alpha.coreos.com/public-ip": "192.168.2.12",
```

Your VTEP MAC addresses will differ.

```show
title: One lookup per table, then encapsulate
text: Simulated. What cp's kernel does with cli's SYN for 10.42.2.2.
tables:
  "cp: lookups":
    columns: [table, key, answer]
    rows:
      - [route, 10.42.2.2, "?"]
      - [neighbor, 10.42.2.0, "?"]
      - [fdb, VTEP MAC, "?"]
simulate:
  - caption: cli sends its SYN out of eth0; the veth delivers it to cni0 on cp, the pod's gateway.
    tables: {"cp: lookups": {set: [[route, 10.42.2.2, "?"]]}}
  - caption: The route lookup matches 10.42.2.0/24 via 10.42.2.0 dev flannel.1 onlink, w2's VTEP address.
    tables: {"cp: lookups": {set: [[route, 10.42.2.2, "via 10.42.2.0 flannel.1"]]}}
  - caption: The neighbor table gives the MAC address of 10.42.2.0, w2's VTEP, written by flannel; no ARP request is sent.
    tables: {"cp: lookups": {set: [[neighbor, 10.42.2.0, "c6:06:70:c1:b7:f8"]]}}
  - caption: The forwarding database maps that MAC to node 192.168.2.12. flannel.1 adds the VXLAN, UDP and IP headers and sends the packet out of eth1.
    tables: {"cp: lookups": {set: [[fdb, VTEP MAC, "dst 192.168.2.12"]]}}
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "UDP 8472 · VNI 1", color: "#e8590c"}
  - caption: w2's flannel.1 strips the outer headers. The inner packet, destination 10.42.2.2, is routed out of cni0 to the web pod.
```

```show
title: The three tables, linked
text: cp's route, neighbor and forwarding tables for flannel.1, as Part 2's commands print them, followed for cli's SYN to 10.42.2.2.
simplifies: Only the flannel.1 entries and cp's own pod subnet; the aging and flags fields are left out.
scene:
  type: table
  refs: {"cp: routes (ip route)": {via: "cp: neighbors (ip neigh)"}, "cp: neighbors (ip neigh)": {MAC (lladdr): "cp: MAC to node (bridge fdb)"}}
  from: "platform-kubernetes-pod-network, ip route, ip neigh, bridge fdb on cp (Part 2)"
tables:
  "cp: routes (ip route)":
    columns: [prefix, via, dev]
    rows:
      - [10.42.0.0/24, scope link, cni0]
      - [10.42.1.0/24, 10.42.1.0, flannel.1 onlink]
      - [10.42.2.0/24, 10.42.2.0, flannel.1 onlink]
  "cp: neighbors (ip neigh)":
    columns: [address, MAC (lladdr), state]
    rows:
      - [10.42.1.0, "56:b8:d9:b8:c0:b1", PERMANENT]
      - [10.42.2.0, "c6:06:70:c1:b7:f8", PERMANENT]
  "cp: MAC to node (bridge fdb)":
    columns: [MAC, node (dst)]
    rows:
      - ["c6:06:70:c1:b7:f8", 192.168.2.12]
      - ["56:b8:d9:b8:c0:b1", 192.168.1.11]
simulate:
  - caption: cli's SYN for 10.42.2.2 reaches cni0, its gateway. The route lookup matches w2's pod subnet, via 10.42.2.0 on flannel.1.
    mark: {"cp: routes (ip route)": {10.42.2.0/24: ok}}
  - caption: The neighbor entry for 10.42.2.0 gives the inner destination MAC. flannel wrote it (PERMANENT), so no ARP is sent.
    mark: {"cp: neighbors (ip neigh)": {10.42.2.0: ok}}
  - caption: The forwarding database (fdb) maps that MAC to node 192.168.2.12, w2.
    mark: {"cp: MAC to node (bridge fdb)": {"c6:06:70:c1:b7:f8": ok}}
  - caption: flannel.1 wraps the frame in VXLAN, instance 1, and UDP to 192.168.2.12 port 8472. The capture on cp shows exactly that outer header.
    mark: {"cp: MAC to node (bridge fdb)": {"c6:06:70:c1:b7:f8": {node (dst): info}}}
```

### What happened

Three tables, each filled by flannel from the node annotations: the **route** sends w2's subnet to
`flannel.1` with w2's VTEP address as gateway (`onlink` means "reachable on this interface, no
subnet check"); the **neighbor** entry gives that gateway's MAC address; the **FDB** entry on the
VXLAN device maps the MAC address to w2's node address. `nolearning` on `flannel.1` means the kernel
does not learn MAC addresses from traffic; the entries come from flannel.

If w2's annotations were wrong, or flannel on
cp were stopped while w2 changed, these entries would be stale and cross-node pod traffic would
silently vanish while same-node traffic kept working, a classic overlay failure.

```quiz
question: "cp has no FDB entry for w2's VTEP MAC address. What happens to cli's packets for 10.42.2.2?"
choices:
  - text: "flannel.1 floods them to every node, as a hardware VTEP would"
    why: "flannel.1 is created with nolearning and no flood list, so the kernel has nowhere to send them."
  - text: "They are lost on cp, while pod traffic within each node keeps working"
    correct: true
    why: "Without the FDB entry flannel.1 can't build the outer header; same-node traffic never touches flannel.1."
  - text: "cp sends an ARP request for 10.42.2.0 across the fabric"
    why: "The neighbor entry is static and the problem is the next table, the FDB that maps the MAC to a node."
```

<details class="deeper"><summary>Going deeper: where flannel's three entries come from</summary>

flannel keeps no database of its own here: it uses the Kubernetes node objects, a mode called the **kube subnet manager**.

**What each node publishes.** When flannel starts on w2, it reads w2's `spec.podCIDR`, creates `flannel.1` and writes annotations on w2's node object. The ones that matter are `flannel.alpha.coreos.com/backend-type: vxlan`, `flannel.alpha.coreos.com/backend-data: {"VNI":1,"VtepMAC":"aa:1b:…"}` and `flannel.alpha.coreos.com/public-ip: 192.168.2.12`. `kubectl get node w2 -o yaml` shows them.

**What every other node does with it.** flannel on cp watches node objects. When w2 appears or changes, it installs the three entries; when w2 is deleted, it removes them. The neighbor and FDB entries are marked `permanent`, so the kernel never ages or replaces them.

**Why it can go stale.** These entries change only when flannel sees an event. If w2 is rebuilt with a new VTEP MAC address while flannel on cp is down, cp keeps the old MAC address until flannel restarts and reconciles. Comparing `ip neigh show dev flannel.1` and `bridge fdb show dev flannel.1` against the node annotations is the quickest overlay health check.

</details>

## Part 3 — The 50 bytes: MTU

The links in this lab have a Maximum Transmission Unit (MTU) of 9500 bytes (containerlab's default,
like a data center with jumbo frames). The node interfaces are 9500, so flannel set `flannel.1`,
`cni0` and every pod's `eth0` to 9500 − 50 = **9450**. On a classic 1500-byte network the same rule
gives the familiar pod MTU of 1450.

**What limits a pod's packet.** A packet from `cli` to w2's web pod meets three limits: `cli`'s
`eth0` (9450), `flannel.1` on cp (9450) and then `eth1` and the fabric links (9500) for the outer
packet, 50 bytes larger. A packet that fits `eth0` fits the whole path.

```show
title: A full-size pod packet on its way to w2
text: Simulated. The MTUs a pod packet from cli on cp meets on its way to the web pod on w2, as this lab's commands print them.
tables:
  "MTUs on the path":
    columns: [where, MTU, limits]
    rows:
      - ["cli eth0, cp cni0", "9450", "the pod's IP packet"]
      - ["cp flannel.1", "9450", "the inner IP packet it wraps"]
      - ["cp eth1, fabric links", "9500", "the outer IP packet"]
simulate:
  - caption: cli sends a 9450-byte IP packet, as large as its eth0 allows. The veth delivers it to cni0 on cp, which routes it to flannel.1.
    tables: {"MTUs on the path": {set: [["cli eth0, cp cni0", "9450", "9450: fits"]]}}
  - caption: flannel.1 takes the 9450-byte packet and adds the inner Ethernet header, VXLAN, UDP and the outer IPv4 header, 50 bytes.
    tables: {"MTUs on the path": {set: [["cp flannel.1", "9450", "9450: fits"]]}}
  - caption: The outer IP packet is 9450 + 50 = 9500 bytes, exactly eth1's MTU, and it crosses every fabric link to w2 without being split.
    tables: {"MTUs on the path": {set: [["cp eth1, fabric links", "9500", "9500: fits"]]}}
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "9450 + 50 = 9500", color: "#2b8a3e"}
```

**Predict.** `cli` pings the web pod on w2 with the Don't Fragment (DF) flag set, so no one may split
the packet. An Internet Control Message Protocol (ICMP) echo has 28 bytes of headers (IP 20 + ICMP 8)
in front of its payload. Which payload size is the largest that gets an answer, and what happens to
one byte more?

**Task 2.** Find the largest ping payload that crosses from `cli` to the web pod on w2 with DF set, and
record it in a ConfigMap (a small Kubernetes object that holds key-value data) named `pod-mtu`, key
`largest`.

BusyBox's `ping` in the pod can't set DF, so you run the node's `ping` (from iputils) inside `cli`'s
network namespace with `nsenter`, as `platform-kubernetes-pods` did on w1. `ping -c1` sends one echo,
`-W1` waits at most one second for the answer, `-s <size>` sets the payload size in bytes, and `-M do`
sets DF and forbids fragmenting the packet even on the sending host. `kubectl get pods --field-selector
spec.nodeName=w2` keeps only the pods scheduled on w2.

```bash on:cp
P=$(crictl inspectp $(crictl pods --name '^cli$' --state ready -q) | jq .info.pid)
W2=$(kubectl get pods -l app=web --field-selector spec.nodeName=w2 -o jsonpath='{.items[0].status.podIP}')
nsenter -t $P -n ip link show eth0
for S in 9420 9421 9422 9423 9424; do
  if nsenter -t $P -n ping -c1 -W1 -M do -s $S $W2 >/dev/null 2>&1; then echo "$S fits"; else echo "$S too big"; fi
done
L=$(for S in $(seq 9400 9460); do nsenter -t $P -n ping -c1 -W1 -M do -s $S $W2 >/dev/null 2>&1 && echo $S; done | tail -n1)
echo "largest payload: $L"
kubectl create configmap pod-mtu --from-literal=largest=$L
```

The second loop tries 9400 to 9460 and keeps the last size answered (`tail -n1`). The two sizes at the
edge in full:

```bash on:cp
P=$(crictl inspectp $(crictl pods --name '^cli$' --state ready -q) | jq .info.pid)
nsenter -t $P -n ping -c1 -W1 -M do -s 9422 10.42.2.2
nsenter -t $P -n ping -c1 -W1 -M do -s 9423 10.42.2.2
```

`cli`'s `eth0`, the two pings, and what the ConfigMap holds (`kubectl get configmap pod-mtu -o
jsonpath='{.data.largest}'`):

```text
2: eth0@if5: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9450 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 62:6d:4b:6e:a6:8d brd ff:ff:ff:ff:ff:ff link-netnsid 0
PING 10.42.2.2 (10.42.2.2) 9422(9450) bytes of data.
9430 bytes from 10.42.2.2: icmp_seq=1 ttl=62 time=1.64 ms
…
1 packets transmitted, 1 received, 0% packet loss, time 0ms
ping: local error: message too long, mtu=9450
PING 10.42.2.2 (10.42.2.2) 9423(9451) bytes of data.
…
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
9422
```

### What happened

`ping` reports `9422(9450)`: the payload, then the whole IP packet. 9422 + 28 = 9450 bytes fits `cli`'s
`eth0` exactly, and the outer packet is then exactly 9500; the answer is 9430 bytes (payload plus the
8-byte ICMP header). 9423 is refused inside `cli`'s own namespace, before anything is sent, because the route out of the pod uses
a 9450-byte interface and DF forbids splitting the packet.

TCP never hits this: both pods announced a
Maximum Segment Size (MSS) of 9410 in the SYN above (9450 − 20 − 20), so TCP sizes its segments to
fit.

Step through the two pings, one byte apart:

```show
title: The largest ping that fits the overlay
text: Simulated. Two pings from cli with the Don't Fragment flag, one byte apart.
simulate:
  - caption: "A 9422-byte payload makes a 9450-byte IP packet: exactly cli's eth0 and flannel.1's MTU. It is wrapped in 50 bytes and the 9500-byte outer packet fits every fabric link."
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "9450 + 50 = 9500", color: "#2b8a3e"}
  - caption: A 9423-byte payload makes 9451 bytes. DF forbids splitting it and cli's eth0 can't carry it, so the kernel refuses it inside the pod; nothing leaves cp.
    ports: {cp:eth1: {text: "nothing sent · 9451", tone: bad}}
```

```quiz
question: "Node links in this lab have an MTU of 9500. Why is every pod's eth0 set to 9450?"
choices:
  - text: "The outer IPv4, UDP and VXLAN headers and the inner Ethernet header add 50 bytes inside eth1's MTU to every pod packet that crosses nodes"
    correct: true
    why: "20 + 8 + 8 + 14 = 50, so a 9450-byte pod IP packet becomes a 9500-byte outer IP packet; eth1's own Ethernet header isn't counted in its MTU."
  - text: "Kubernetes always reserves 50 bytes for Service NAT"
    why: "NAT rewrites addresses in place and adds no bytes; the 50 bytes are the overlay's."
  - text: "TCP needs 50 bytes for its options"
    why: "TCP options live inside the IP packet and are already counted in the MSS of 9410, not in the MTU."
```

```quiz
question: "The fabric links stay at 9500, but someone sets the pod MTU to 9500 too. What happens to a full-size pod packet with DF from cli to w2's pod?"
choices:
  - text: "It leaves cli, but cp can't send it into the tunnel, because with the 50 bytes it would be larger than the 9500-byte links, so it is dropped on cp"
    correct: true
    why: "The outer packet would be 9550 bytes and DF forbids splitting the pod's packet, so cp drops it while small packets still cross."
  - text: "It arrives, because VXLAN fragments the inner frame itself"
    why: "RFC 7348 says VTEPs must not fragment VXLAN packets; the whole outer packet must fit the path."
  - text: "It is refused inside cli, as the 9423-byte ping was"
    why: "With eth0 at 9500 the pod's own check passes; the limit it hits is the next one, the outer packet on eth1."
```

<details class="deeper"><summary>Going deeper: path MTU discovery through an overlay</summary>

The trouble starts when an overlay's MTU is larger than the path really carries, for example a pod MTU of 1450 on nodes whose uplinks run 1500 but go through a tunnel elsewhere. Then large packets disappear while pings and handshakes work. Path MTU discovery (PMTUD) is the way a sender learns that a packet is too big for some link on the path. Overlays make it harder.

**Without an overlay.** A router that can't forward a DF packet drops it and sends an ICMP "fragmentation needed" message (type 3, code 4) carrying the next-hop MTU back to the source (RFC 1191). The source lowers its path MTU for that destination and resends smaller packets.

**With an overlay.** The router inside the fabric sees only the outer packet, so its ICMP message goes to the outer source, the node, not to the pod. The pod only learns about the smaller path if the node, in turn, answers the pod's next oversize packet with an ICMP message of its own, and whether and how a tunnel does that depends on its implementation and kernel version. Firewalls that drop ICMP break the chain at any step. The result is a **PMTUD black hole**: small packets work, full-size ones vanish.

**How engineers avoid it.** Set the pod MTU from the smallest underlay MTU on any path, as flannel does here from `eth1`. Where that can't be guaranteed, clamp the TCP MSS on the nodes (`nft ... tcp option maxseg size set rt mtu`) so TCP segments fit whatever the routes say. `tracepath 10.42.2.2` from a pod reports the path MTU it discovers hop by hop.

</details>

## Part 4 — Where "no NAT" ends: flannel's masquerade

The network model promises that pods reach each other **without** Network Address Translation (NAT).
It says nothing about a pod that talks to something outside the cluster, such as `client`
(`192.168.20.100`) on the users' LAN. The fabric and `client` know the node subnets, but nobody outside
the nodes has a route to `10.42.0.0/16`, so a reply addressed to `cli`'s `10.42.0.3` would have nowhere
to go.

This boundary was in the model from the start. Kubernetes' original networking design note
describes its own Google Compute Engine setup: the cloud routed each node's extra pod
addresses inside the project but knew nothing about them beyond it, so a pod's packets leaving
the project had to be masqueraded to the node's address, which the cloud recognized
([Kubernetes design proposal: Networking, "Implementation"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md)).

The trade-off is the one you see below: outside the cluster, the pod's identity is replaced by its
node's, so a firewall or a log on the client machine can say which node talked to it, not which pod.

**How flannel solves it.** `FLANNEL_IPMASQ=true` in `/run/flannel/subnet.env` (`platform-kubernetes-pods`
Part 2 showed it) means flannel's `ipMasq` option is on: flannel adds a rule to the `nat` table's
`POSTROUTING` chain, the last step before a packet leaves the node, that jumps to its own chain
`FLANNEL-POSTRTG`.

That chain leaves a packet between two pod addresses alone, the "no NAT" promise,
and **masquerades** a packet from a pod to anything outside the cluster CIDR `10.42.0.0/16`.
Masquerade is source NAT to the outgoing interface's own address, here cp's `192.168.1.10`. The
kernel's connection tracking (`conntrack`) remembers each rewritten connection, so the reply to
`192.168.1.10` is turned back into one for `10.42.0.3` and delivered to `cli`.

<details class="deeper"><summary>Going deeper: flannel's masquerade rules, one by one</summary>

flannel's source writes `FLANNEL-POSTRTG` in this order; the first rule that matches decides.

1. `RETURN` (leave alone) for a packet kube-proxy has already marked (`0x4000`) for its own masquerade.
2. `RETURN` from this node's pod subnet (`10.42.0.0/24` on cp) to any pod address (`10.42.0.0/16`).
3. `RETURN` from any pod address to this node's pod subnet.
4. `RETURN` from outside the pod network to one of this node's own pods.
5. `MASQUERADE` from a pod to anything outside `10.42.0.0/16`, except multicast (`224.0.0.0/4`).
6. `MASQUERADE` from outside the pod network, such as the node itself, to a pod address.

Rules 2 and 3 are the "no NAT" promise for every packet that starts or ends at one of cp's pods.

On cp, after Task 3, `iptables -t nat -S POSTROUTING` and `iptables -t nat -S FLANNEL-POSTRTG` print:

```text
-P POSTROUTING ACCEPT
-A POSTROUTING -m comment --comment "kubernetes postrouting rules" -j KUBE-POSTROUTING
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
-A POSTROUTING -m comment --comment "flanneld masq" -j FLANNEL-POSTRTG
-N FLANNEL-POSTRTG
-A FLANNEL-POSTRTG -m mark --mark 0x4000/0x4000 -m comment --comment "flanneld masq" -j RETURN
-A FLANNEL-POSTRTG -s 10.42.0.0/24 -d 10.42.0.0/16 -m comment --comment "flanneld masq" -j RETURN
-A FLANNEL-POSTRTG -s 10.42.0.0/16 -d 10.42.0.0/24 -m comment --comment "flanneld masq" -j RETURN
-A FLANNEL-POSTRTG ! -s 10.42.0.0/16 -d 10.42.0.0/24 -m comment --comment "flanneld masq" -j RETURN
-A FLANNEL-POSTRTG -s 10.42.0.0/16 ! -d 224.0.0.0/4 -m comment --comment "flanneld masq" -j MASQUERADE --random-fully
-A FLANNEL-POSTRTG ! -s 10.42.0.0/16 -d 10.42.0.0/16 -m comment --comment "flanneld masq" -j MASQUERADE --random-fully
```

`POSTROUTING` jumps to kube-proxy's chain first, then to flannel's (the `DOCKER_POSTROUTING` rule
belongs to the container the node runs in). Read `FLANNEL-POSTRTG` from the top: the first matching
rule decides, and `!` negates a match.

`--random-fully` on a `MASQUERADE` rule asks the kernel to pick the new source port at random.

</details>

```show
title: cli fetches a page from client
text: Simulated. A TCP connection from cli on cp to client outside the cluster, with flannel's masquerade rule on cp; the ports are from one capture.
tables:
  "cp: conntrack":
    columns: [original (as cli sent it), reply (as client answers)]
    rows:
      - ["—", "—"]
simulate:
  - caption: cli sends a SYN with source 10.42.0.3 and destination 192.168.20.100 port 8081. It reaches cni0 on cp, and cp routes it out of eth1 towards leaf1.
  - caption: In POSTROUTING, the destination is outside 10.42.0.0/16, so FLANNEL-POSTRTG masquerades the packet. Its source becomes 192.168.1.10 with a new random port, 8307, and conntrack records the pair.
    tables: {"cp: conntrack": {del: [["—", "—"]], set: [["10.42.0.3:57878 → 192.168.20.100:8081", "192.168.20.100:8081 → 192.168.1.10:8307"]]}}
  - caption: The fabric routes the SYN from 192.168.1.10 to client like any packet from a node; client never sees a pod address.
    send:
      - {path: [cp, leaf1, spine1, leaf2, client], label: "192.168.1.10 → 192.168.20.100:8081", color: "#e8590c"}
  - caption: client answers 192.168.1.10, a node address the fabric knows. On cp, conntrack turns the destination back into 10.42.0.3 and the reply goes down cli's veth.
    send:
      - {path: [client, leaf2, spine1, leaf1, cp], label: "→ 192.168.1.10, back to 10.42.0.3", color: "#c2255c"}
```

**Predict.** `cli` fetches a page from the web pod on w2 and then one from `client`. Which source
address will each server see?

**Task 3.** On `client`, start a small web server on port 8081 that logs the address of every
caller. Then fetch a page from it in `cli`, and put `cli`'s own address in the request so the log shows
both.

```bash on:client
cd /srv && setsid nohup python3 -m http.server 8081 >/dev/null 2>>/var/log/whoami.log </dev/null &
```

`python3 -m http.server 8081` serves the files in the current folder (`/srv`) on TCP port 8081 and
writes one line per request to its standard error, starting with the caller's address; `2>>` appends
that to `/var/log/whoami.log`. `setsid nohup … &` keeps it running in the background after your shell
ends, and `</dev/null` gives it no input.

```bash on:cp
IP=$(kubectl get pod cli -o jsonpath='{.status.podIP}')
kubectl exec cli -- wget -qO /dev/null -T2 http://10.42.2.2/
kubectl exec cli -- wget -qO /dev/null -T2 "http://192.168.20.100:8081/?from=$IP"
iptables -t nat -S POSTROUTING
iptables -t nat -S FLANNEL-POSTRTG
conntrack -L -p tcp --dport 8081
```

`wget -qO /dev/null` throws the page away. `iptables -t nat -S <chain>` prints one `nat` chain's rules
as the commands that would create them.
`conntrack -L -p tcp --dport 8081` lists the tracked TCP connections to port 8081.

To watch both requests leave cp, run `tcpdump` in the background on every interface (`-i any`), then
repeat the two fetches. For example, from one run:

```bash on:cp
(timeout 8 tcpdump -nni any 'tcp[tcpflags] == tcp-syn and (dst port 80 or dst port 8081)' 2>&1 &); sleep 2; kubectl exec cli -- wget -qO /dev/null -T2 http://10.42.2.2/; kubectl exec cli -- wget -qO /dev/null -T2 "http://192.168.20.100:8081/?from=$(kubectl get pod cli -o jsonpath='{.status.podIP}')"; sleep 7
conntrack -L -p tcp --dport 8081
```

```text
23:55:16.697589 veth42f93569 P   IP 10.42.0.3.43930 > 10.42.2.2.80: Flags [S], …
23:55:16.697652 cni0  In  IP 10.42.0.3.43930 > 10.42.2.2.80: Flags [S], …
23:55:16.697715 flannel.1 Out IP 10.42.0.3.43930 > 10.42.2.2.80: Flags [S], …
23:55:17.378386 veth42f93569 P   IP 10.42.0.3.57878 > 192.168.20.100.8081: Flags [S], …
23:55:17.379596 cni0  In  IP 10.42.0.3.57878 > 192.168.20.100.8081: Flags [S], …
23:55:17.379974 eth1  Out IP 192.168.1.10.8307 > 192.168.20.100.8081: Flags [S], …
tcp      6 97 TIME_WAIT src=10.42.0.3 dst=192.168.20.100 sport=57878 dport=8081 src=192.168.20.100 dst=192.168.1.10 sport=8081 dport=8307 [ASSURED] mark=0 use=1
```

<details class="deeper"><summary>Going deeper: reading the tcpdump lines</summary>

`timeout 8` stops `tcpdump` after 8 seconds, and the filter `tcp[tcpflags] == tcp-syn` keeps only the
first packet of each connection. With `-i any`, tcpdump names the interface and the direction of each
packet: `In`, `Out`, or `P` on the veth, where the frame is addressed to another interface (cni0's
MAC). Each SYN shows three times: on `cli`'s veth, on `cni0`, and on the interface it leaves by,
`flannel.1` for the pod on w2 and `eth1` for `client`.

</details>

And `client`'s log:

```bash on:client
cat /var/log/whoami.log
```

```text
192.168.1.10 - - [25/Dec/2026 23:55:17] "GET /?from=10.42.0.3 HTTP/1.1" 200 -
```

### What happened

The SYN to the web pod kept `cli`'s address `10.42.0.3` all the way out of `flannel.1`: flannel's chain
returned it untouched, so w2's pod saw the real caller.

The SYN to `client` entered cp with source
`10.42.0.3` port 57878 and left `eth1` as `192.168.1.10` port 8307: the masquerade rule rewrote the
address, and `--random-fully` picked a new port. `client`'s log names
`192.168.1.10` as the caller while the request itself says `from=10.42.0.3`, and the `conntrack` entry
holds both views: the original direction from `10.42.0.3`, the reply direction to `192.168.1.10`.

So "no NAT" holds inside the cluster and stops at its edge. Outside servers see a node address, so a
log on `client` can't tell `cli` from any other pod on cp. (kube-proxy's own masquerade is in `platform-kubernetes-services`.)

> **Think about it:** a database outside the cluster only accepts connections from known addresses.
> What do you have to allow when its callers are pods that may run on any node?

```quiz
question: "cli (10.42.0.3) on cp fetches from client (192.168.20.100) and from the web pod on w2 (10.42.2.2). Which source addresses do the two servers see?"
choices:
  - text: "client sees 192.168.1.10 and the web pod sees 10.42.0.3"
    correct: true
    why: "flannel masquerades only traffic leaving the cluster CIDR; pod-to-pod traffic keeps the pod address."
  - text: "Both see 10.42.0.3, because Kubernetes pods never use NAT"
    why: "The no-NAT rule is for pod-to-pod traffic; to client flannel's rule rewrites the source to cp's address."
  - text: "Both see 192.168.1.10, because every packet leaving cp is masqueraded"
    why: "flannel's chain returns early for a packet from one pod address to another, so the web pod sees cli's own address."
```

```quiz
question: "Why does flannel masquerade cli's packets to client at all?"
choices:
  - text: "Nothing outside the nodes has a route to 10.42.0.0/16, so client's reply to 10.42.0.3 would be lost"
    correct: true
    why: "client and the fabric route only node subnets; after the rewrite the reply goes to 192.168.1.10 and conntrack hands it back to cli."
  - text: "VXLAN can't carry packets to hosts outside the cluster"
    why: "Packets to client never enter flannel.1; they leave eth1 routed normally. The NAT is about the reply's way back."
  - text: "The Kubernetes network model requires NAT for traffic leaving the cluster"
    why: "The model only forbids NAT between pods; what happens at the edge is the network plugin's choice, flannel's ipMasq here."
```

## Implementation notes

- k3s embeds flannel; its backend is chosen with `--flannel-backend` (`vxlan` by default, also
  `host-gw`, `wireguard-native`, or `none` to bring your own CNI plugin).
- flannel uses port 8472, not the IANA port 4789. Other plugins differ: Calico's requirements list
  UDP 4789 for its VXLAN mode, and Cilium's list UDP 8472, the Linux default, for its VXLAN overlay.
- In a default k3s cluster the controller manager hands out the pod subnets in the order the nodes
  register. This lab turns that allocator off and patches each node's `/24` by name (the loop at the
  end of `configs/cp.sh`), so `10.42.1.0/24` is always w1's.
## Summary

- Each node owns one pod subnet, so routing pods means routing one subnet per node.
- flannel's overlay wraps a pod's whole Ethernet frame in UDP between two node addresses. On the spine you saw only node addresses outside, with the pods' own addresses untouched inside.
- To build the outer packet, a node uses three static entries for every other node: a route to its pod subnet, the MAC address of its VTEP, and the node address behind that MAC. flannel writes them from the annotations on the node objects.
- If those entries go stale, traffic between nodes vanishes while traffic within each node keeps working.
- The tunnel costs 50 bytes of the node interface's MTU: outer IPv4 20, UDP 8, VXLAN 8 and the inner Ethernet header 14. Here 9500 becomes 9450; on a 1500-byte network it is 1450.
- The largest ping that crossed had 9,422 bytes of data, which with 28 bytes of headers fills the pod's MTU exactly. One byte more was refused inside the pod.
- Pod-to-pod traffic keeps pod addresses. flannel masquerades traffic leaving the cluster's range, so an outside server sees the node's address, not the pod's.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Cluster CIDR | The one range all pod addresses come from, cut into a block per node | Concepts for this lab |
| Overlay | Pod packets hidden inside node-to-node packets | Concepts for this lab |
| Native routing | The network itself learns each node's pod subnet | Concepts for this lab |
| VXLAN | A tunnel that wraps a whole Ethernet frame in a UDP packet | Concepts for this lab |
| VTEP | One end of a VXLAN tunnel, here an interface on every node | Concepts for this lab |
| VNI | The number that says which virtual network a frame belongs to | Concepts for this lab |
| Forwarding database | The table that maps a VTEP's MAC address to the node address behind it | Part 2 — How cp knows where w2's pods are |
| MTU | The largest IP packet an interface sends, not counting its own Ethernet header | Concepts for this lab |
| Don't Fragment | The IP flag that forbids splitting a packet on its way | Part 3 — The 50 bytes: MTU |
| Masquerade | Source NAT to the outgoing interface's own address | Part 4 — Where "no NAT" ends: flannel's masquerade |

## Verify
```console
labctl check platform-kubernetes-pod-network
```

## Security lens

- VXLAN has no authentication or encryption: anyone who can send UDP to port 8472 on a node can
  inject frames into the pod network with any inner source address. RFC 7348 says so itself: a
  MAC-over-IP scheme "significantly extends" the Layer 2 attack surface, and the document adds no
  specific defense, relying on mechanisms layered on IP, such as IPsec, and on access control lists
  (ACLs) matching the UDP header ([RFC 7348 §7](https://www.rfc-editor.org/rfc/rfc7348.html#section-7)).
- Notice it: `tcpdump -nni eth1 udp port 8472 and not src net 192.168.0.0/16` on a node shows
  overlay packets whose source address is not a cluster node (`-nn`: no name or port lookups, `-i
  eth1`: capture on eth1).
- Stop it: filter UDP 8472 at the leaf so only cluster nodes may send it, or use an encrypted
  backend (flannel's `wireguard-native`).

## Further consideration

1. With an overlay the fabric can't see pod addresses. What does that cost you when a security
   team asks "which pod talked to this database at 03:00?", and what would native routing change?
2. Why does flannel write static neighbor and FDB entries instead of letting VXLAN learn and
   flood, as a hardware VTEP in a network without EVPN (Ethernet Virtual Private Network, which advertises MAC addresses with BGP) might?
3. `client` sees every pod on cp as `192.168.1.10`. What would have to change, in flannel and in the
   fabric, for it to see the pods' own addresses, and what would the security team gain and lose?
## Reference
- [Kubernetes: cluster networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/): the pod network model (Concepts)
- [RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3), title page and Authors' Addresses: M. Mahalingam, D. Dutt, K. Duda and five co-authors, Informational independent submission, August 2014; the STP, 4094-VLAN and top-of-rack MAC table problems VXLAN was written to solve (Introduction)
- [RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4): data-plane learning with multicast flooding, and the central-authority alternative for distributing MAC-to-VTEP mappings (Concepts)
- [RFC 7348 §7](https://www.rfc-editor.org/rfc/rfc7348.html#section-7): MAC over IP extends the Layer 2 attack surface; no specific measures, IPsec and 5-tuple ACLs suggested (Security lens)
- [Linux kernel documentation: VXLAN](https://docs.kernel.org/networking/vxlan.html): the Linux implementation predates IANA's port 4789 and keeps its own default for backwards compatibility (Concepts)
- [Linux kernel source, vxlan_core.c](https://github.com/torvalds/linux/blob/master/drivers/net/vxlan/vxlan_core.c): "The IANA assigned port is 4789, but the Linux default is 8472" (Concepts)
- [flannel: backends, VXLAN](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md#vxlan) and [vxlan_network.go](https://github.com/flannel-io/flannel/blob/master/pkg/backend/vxlan/vxlan_network.go): the Learning option, off by default; flannel adds the ARP, FDB and route entries for each remote lease (Concepts)
- [flannel README](https://github.com/flannel-io/flannel#getting-started-on-kubernetes): a layer 3 network fabric designed for Kubernetes; the Kubernetes API as backing store avoids a separate etcd cluster (Concepts)
- [Kubernetes design proposal: Networking](https://github.com/kubernetes/design-proposals-archive/blob/main/network/networking.md) (kubernetes/design-proposals-archive), "Implementation": pods leaving the Compute Engine project masqueraded to the VM's address (Part 4)
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): VXLAN header, outer UDP source port from a hash of the inner packet, UDP checksum zero over IPv4 (Going deeper).
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU discovery with ICMP "fragmentation needed" (Going deeper).
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): VXLAN header and encapsulation (Concepts, Part 1)
- [flannel backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): vxlan, host-gw, port 8472 (Concepts)
- [k3s networking options](https://docs.k3s.io/networking/basic-network-options): `--flannel-backend`, VXLAN the default (Introduction, Implementation notes)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `vxlan id … dstport … nolearning` (Part 2)
- [Linux `include/net/vxlan.h`](https://github.com/torvalds/linux/blob/master/include/net/vxlan.h): `vxlan_headroom()`, a VXLAN device's overhead counted as "IP4/6 header + UDP + VXLAN + Ethernet header" (Concepts)
- [RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3): VTEPs must not fragment VXLAN packets (Part 3 quiz)
- [containerlab `links` package](https://pkg.go.dev/github.com/srl-labs/containerlab/links): `DefaultLinkMTU` 9500 for the lab's links (Part 3)
- [ping(8), iputils](https://man7.org/linux/man-pages/man8/ping.8.html): `-c`, `-W`, `-s`, and `-M do` (prohibit fragmentation, even local) (Part 3)
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): BusyBox `ping` has no option to set DF; `wget -q -O -T`, `traceroute -n -q -w` (Parts 1, 3)
- [Calico system requirements](https://docs.tigera.io/calico/latest/getting-started/kubernetes/requirements): UDP 4789 for VXLAN (Implementation notes)
- [Cilium system requirements](https://docs.cilium.io/en/stable/operations/system_requirements/): UDP 8472, the Linux default, for the VXLAN overlay (Implementation notes)
- [flannel configuration](https://github.com/flannel-io/flannel/blob/master/Documentation/configuration.md): `--ip-masq`, "setup IP masquerade for traffic destined for outside the flannel network"; `subnet.env` (Part 4)
- [flannel `pkg/trafficmngr/iptables/iptables.go`](https://github.com/flannel-io/flannel/blob/master/pkg/trafficmngr/iptables/iptables.go): the `FLANNEL-POSTRTG` rules, their order and `--random-fully` (Part 4)
- [iptables-extensions(8)](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): `MASQUERADE` and its `--random-fully` option (Part 4)
- [conntrack(8)](https://man7.org/linux/man-pages/man8/conntrack.8.html): `-L`, `-p`, `--dport` (Part 4)
- [Python `http.server`](https://docs.python.org/3/library/http.server.html): `python -m http.server <port>`, one log line per request on standard error starting with the client address (Part 4)
