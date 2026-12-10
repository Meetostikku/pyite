# Pod to pod across nodes: flannel's VXLAN overlay

## Scenario

Pod `duo` from the last lab talks to itself. The shop needs two copies of its web server, one in
each rack, so a rack can fail, and a test pod on `cp` that calls both. Pod addresses
(`10.42.x.x`) mean nothing to the leaf and spine routers. In this lab you find out how a pod in
rack 1 still reaches a pod in rack 2.

| Node | Role | Address | Pod subnet (yours may differ) |
|---|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | — |
| `leaf1` | rack 1 leaf, AS 65101 | `192.168.1.1/24` br0 (eth2 cp, eth3 w1) | — |
| `leaf2` | rack 2 leaf, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | — |
| `cp` | control plane, rack 1 | `192.168.1.10/24` eth1 | `10.42.0.0/24` |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | `10.42.1.0/24` |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | `10.42.2.0/24` |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — |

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
| Who must know the pod subnets | every router on the path (static routes or BGP) | only the nodes |
| Overhead per packet | none | 50 bytes of outer headers |
| flannel backend | `host-gw` (nodes on one Local Area Network (LAN) only) | `vxlan` (the default, used here) |

Native routing needs the routers to learn each node's `/24`. Calico, Cilium and kube-router do it
by speaking the Border Gateway Protocol (BGP) to the fabric, the idea `platform-kubernetes-bgp-fabric`
applies to Service addresses. flannel's `host-gw` only adds routes on the nodes themselves, so it
works only when all nodes share one LAN; our nodes sit in two racks behind routers, so it can't.

**VXLAN** (Request for Comments (RFC) 7348) wraps a whole Ethernet frame in a User Datagram
Protocol (UDP) packet. Each end of the tunnel is a VXLAN Tunnel Endpoint (VTEP), here an interface
named `flannel.1` on every node; the VXLAN Network Identifier (VNI) says which virtual network a
frame belongs to (flannel uses VNI 1). The outer packet goes node to node across the fabric like any
other UDP packet. The figure follows the first packet of a Transmission Control Protocol (TCP)
connection, its Synchronise (SYN) segment:

```figure
type: stack
title: A pod's TCP SYN, cp's pod → w2's pod, on the leaf1–spine1 link
layers:
  - {name: Outer Ethernet, bytes: 14, group: added by flannel.1 on cp}
  - {name: Outer IPv4, bytes: 20, group: added by flannel.1 on cp}
  - {name: Outer UDP, bytes: 8, group: added by flannel.1 on cp}
  - {name: VXLAN, bytes: 8, group: added by flannel.1 on cp}
  - {name: Inner Ethernet, bytes: 14, group: the pod's own packet}
  - {name: Inner IPv4, bytes: 20, group: the pod's own packet}
  - {name: TCP, bytes: 40, group: the pod's own packet}
hops:
  - {at: "cli → cni0 (cp)", values: {Inner Ethernet: "cli → cni0", Inner IPv4: "10.42.0.3 → 10.42.2.2", TCP: "SYN :80"}, drop: [Outer Ethernet, Outer IPv4, Outer UDP, VXLAN]}
  - {at: "cp → leaf1 → spine1", values: {Outer IPv4: "192.168.1.10 → .2.12", Outer UDP: "dst 8472", VXLAN: "VNI 1", Inner Ethernet: "cp VTEP → w2 VTEP", Inner IPv4: "10.42.0.3 → 10.42.2.2", TCP: "SYN :80"}}
  - {at: "w2 cni0 → web pod", values: {Inner Ethernet: "cni0 → web", Inner IPv4: "10.42.0.3 → 10.42.2.2", TCP: "SYN :80"}, drop: [Outer Ethernet, Outer IPv4, Outer UDP, VXLAN]}
```

The outer headers add 14 + 20 + 8 + 8 = **50 bytes**. A pod's interface must therefore be 50 bytes
smaller than the node's, or full-size pod packets wouldn't fit in one outer packet. flannel uses UDP
port **8472**, the Linux kernel's default from before the Internet Assigned Numbers Authority (IANA)
gave VXLAN port 4789; `tcpdump` still labels 8472 as OTV (Overlay Transport Virtualization), an old
protocol that used the same port.

**How a node knows where to send a frame.** flannel runs on each node and watches the node
objects. For every other node it writes three entries, all static, so nothing is ever flooded:

| Table | Entry for w2 (on cp) | Meaning |
|---|---|---|
| route | `10.42.2.0/24 via 10.42.2.0 dev flannel.1 onlink` | w2's pods are behind w2's VTEP |
| neighbour (Address Resolution Protocol, ARP) | `10.42.2.0 lladdr aa:1b:…` | the Media Access Control (MAC) address of w2's VTEP |
| forwarding database (FDB) | `aa:1b:… dst 192.168.2.12` | that MAC lives behind node address 192.168.2.12 |

Each node advertises its VTEP MAC address and node address in annotations on its node object,
which is how the others learn them, through the Application Programming Interface (API) server rather than through the network.

<details class="deeper"><summary>Going deeper: the VXLAN header and the outer UDP packet</summary>

The VXLAN header itself is only 8 bytes; most of the 50 bytes are the outer Ethernet, IP and UDP headers needed to carry it (RFC 7348 §5).

| Field | Size | Value in this lab |
|---|---|---|
| Flags | 8 bits | `0x08`: the I flag, "the VNI is valid"; the other bits are reserved and zero |
| Reserved | 24 bits | 0 |
| VNI | 24 bits | 1 (`instance 1` in `tcpdump`); 24 bits allow about 16 million virtual networks |
| Reserved | 8 bits | 0 |

**Outer UDP source port.** The sender sets it from a hash of the inner packet's addresses and ports. Different pod flows between the same two nodes then get different outer source ports, so routers that balance traffic over equal-cost paths (ECMP, equal-cost multipath) spread them across links instead of pinning all of a node pair's traffic to one link.

**Outer UDP checksum.** RFC 7348 §5 says it should be zero over IPv4; the inner TCP or UDP checksum still protects the payload. Linux sends zero unless the device was created with `udpcsum`.

**IPv6 underlay.** An IPv6 outer header is 40 bytes instead of 20, so the overhead becomes 70 bytes and the pod's Maximum Transmission Unit (MTU) must shrink by 70.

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

If you came from `platform-kubernetes-pods`, `duo` and `hostnet` are listed too. Each pod's address sits in its node's `/24`. Which node got which `/24` depends on the order they
joined, so yours may differ; use your own addresses below.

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

```text
web-744959bc5c-d2h5x
traceroute to 10.42.2.2 (10.42.2.2), 30 hops max, 46 byte packets
 1  10.42.0.1  0.007 ms
 2  10.42.2.0  0.003 ms
 3  10.42.2.2  0.001 ms
```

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
addresses it already knew; the pod addresses only exist inside. The outer packet is 110 bytes: the
60-byte inner packet plus the 50 bytes of overhead.

The traceroute shows the overlay from the pod's side: hop 1 is cp's `cni0` (`10.42.0.1`), hop 2 is
w2's `flannel.1` (`10.42.2.0`), hop 3 the pod. The leaves and the spine are invisible: they never
decrement the inner packet's Time to Live (TTL), only the outer one's.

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

Your subnets and VTEP MAC addresses will differ.

```show
title: One lookup per table, then encapsulate
text: Simulated. What cp's kernel does with cli's SYN for 10.42.2.2.
tables:
  "cp: lookups":
    columns: [table, key, answer]
    rows:
      - [route, 10.42.2.2, "?"]
      - [neighbour, 10.42.2.0, "?"]
      - [fdb, VTEP MAC, "?"]
simulate:
  - caption: cli sends its SYN out of eth0; the veth delivers it to cni0 on cp, the pod's gateway.
    tables: {"cp: lookups": {set: [[route, 10.42.2.2, "?"]]}}
  - caption: The route lookup matches 10.42.2.0/24 via 10.42.2.0 dev flannel.1 onlink, w2's VTEP address.
    tables: {"cp: lookups": {set: [[route, 10.42.2.2, "via 10.42.2.0 flannel.1"]]}}
  - caption: The neighbour table gives the MAC address of 10.42.2.0, w2's VTEP, written by flannel; no ARP request is sent.
    tables: {"cp: lookups": {set: [[neighbour, 10.42.2.0, "c6:06:70:c1:b7:f8"]]}}
  - caption: The forwarding database maps that MAC to node 192.168.2.12. flannel.1 adds the VXLAN, UDP and IP headers and sends the packet out of eth1.
    tables: {"cp: lookups": {set: [[fdb, VTEP MAC, "dst 192.168.2.12"]]}}
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "UDP 8472 · VNI 1", color: "#e8590c"}
  - caption: w2's flannel.1 strips the outer headers. The inner packet, destination 10.42.2.2, is routed out of cni0 to the web pod.
```

### What happened

Three tables, each filled by flannel from the node annotations: the **route** sends w2's subnet to
`flannel.1` with w2's VTEP address as gateway (`onlink` means "reachable on this interface, no
subnet check"); the **neighbour** entry gives that gateway's MAC address; the **FDB** entry on the
VXLAN device maps the MAC address to w2's node address. `nolearning` on `flannel.1` means the kernel
never learns or floods; everything comes from flannel. If w2's annotations were wrong, or flannel on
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
    why: "The neighbour entry is static and the problem is the next table, the FDB that maps the MAC to a node."
```

<details class="deeper"><summary>Going deeper: where flannel's three entries come from</summary>

flannel keeps no database of its own here: it uses the Kubernetes node objects, a mode called the **kube subnet manager**.

**What each node publishes.** When flannel starts on w2, it reads w2's `spec.podCIDR`, creates `flannel.1` and writes annotations on w2's node object. The ones that matter are `flannel.alpha.coreos.com/backend-type: vxlan`, `flannel.alpha.coreos.com/backend-data: {"VNI":1,"VtepMAC":"aa:1b:…"}` and `flannel.alpha.coreos.com/public-ip: 192.168.2.12`. `kubectl get node w2 -o yaml` shows them.

**What every other node does with it.** flannel on cp watches node objects. When w2 appears or changes, it installs the three entries; when w2 is deleted, it removes them. The neighbour and FDB entries are marked `permanent`, so the kernel never ages or replaces them.

**Why it can go stale.** These entries change only when flannel sees an event. If w2 is rebuilt with a new VTEP MAC address while flannel on cp is down, cp keeps the old MAC address until flannel restarts and reconciles. Comparing `ip neigh show dev flannel.1` and `bridge fdb show dev flannel.1` against the node annotations is the quickest overlay health check.

</details>

## Part 3 — The 50 bytes: MTU

The links in this lab have a Maximum Transmission Unit (MTU) of 9500 bytes (containerlab's default,
like a data center with jumbo frames). The node interfaces are 9500, so flannel set `flannel.1`,
`cni0` and every pod's `eth0` to 9500 − 50 = **9450**. On a classic 1500-byte network the same rule
gives the familiar pod MTU of 1450.

**Predict.** w1 pings the web pod on w2 with the Don't Fragment (DF) flag set. An Internet Control
Message Protocol (ICMP) echo has 28 bytes of headers (IP 20 + ICMP 8). Which payload size is the
largest that fits?

```bash on:w1
ping -c1 -W1 -M do -s 9422 10.42.2.2
ping -c1 -W1 -M do -s 9423 10.42.2.2
```

```text
9430 bytes from 10.42.2.2: icmp_seq=1 ttl=63 time=0.277 ms
PING 10.42.2.2 (10.42.2.2) 9423(9451) bytes of data.
ping: local error: message too long, mtu=9450
```

### What happened

9422 + 28 = 9450 bytes fits `flannel.1` exactly; 9423 is refused on w1 itself, before it is sent,
because the route to `10.42.2.0/24` goes out of a 9450-byte interface and DF forbids splitting it.
TCP never hits this: both pods announced a Maximum Segment Size (MSS) of 9410 in the SYN above
(9450 − 20 − 20), so TCP sizes its segments to fit. The trouble starts when an overlay's MTU is
larger than the path really carries, for example a pod MTU of 1450 on nodes whose uplinks run 1500
but go through a tunnel elsewhere. Then large packets disappear while pings and handshakes work.

Step through the two pings, one byte apart:

```show
title: The largest ping that fits the overlay
text: Simulated. Two pings with the Don't Fragment flag, one byte apart.
simulate:
  - caption: "A 9422-byte payload makes a 9450-byte IP packet: exactly flannel.1's MTU. It is wrapped in 50 bytes of VXLAN headers and the 9500-byte outer packet fits every fabric link."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "9450 + 50 = 9500", color: "#2b8a3e"}
  - caption: A 9423-byte payload makes 9451 bytes. DF forbids splitting it and flannel.1 can't carry it, so w1's own kernel refuses it; nothing is sent.
    ports: {w1:eth1: {text: "too big · 9451", tone: bad}}
```

```quiz
question: "Node links in this lab have an MTU of 9500. Why is every pod's eth0 set to 9450?"
choices:
  - text: "The outer Ethernet, IPv4, UDP and VXLAN headers add 50 bytes to every pod packet that crosses nodes"
    correct: true
    why: "14 + 20 + 8 + 8 = 50, so a 9450-byte pod packet becomes a 9500-byte packet on the wire."
  - text: "Kubernetes always reserves 50 bytes for Service NAT"
    why: "NAT rewrites addresses in place and adds no bytes; the 50 bytes are the overlay's."
  - text: "TCP needs 50 bytes for its options"
    why: "TCP options live inside the IP packet and are already counted in the MSS of 9410, not in the MTU."
```

<details class="deeper"><summary>Going deeper: path MTU discovery through an overlay</summary>

Path MTU discovery (PMTUD) is the way a sender learns that a packet is too big for some link on the path. Overlays make it harder.

**Without an overlay.** A router that can't forward a DF packet drops it and sends an ICMP "fragmentation needed" message (type 3, code 4) carrying the next-hop MTU back to the source (RFC 1191). The source lowers its path MTU for that destination and resends smaller packets.

**With an overlay.** The router inside the fabric sees only the outer packet, so its ICMP message goes to the outer source, the node, not to the pod. The Linux VXLAN driver can use that message to lower the tunnel's path MTU, but the pod only learns about it if the node then answers the pod's next oversize packet with its own ICMP message. Firewalls that drop ICMP break the chain at any step. The result is a **PMTUD black hole**: small packets work, full-size ones vanish.

**How engineers avoid it.** Set the pod MTU from the smallest underlay MTU on any path, as flannel does here from `eth1`. Where that can't be guaranteed, clamp the TCP MSS on the nodes (`nft ... tcp option maxseg size set rt mtu`) so TCP segments fit whatever the routes say. `tracepath 10.42.2.2` from a pod reports the path MTU it discovers hop by hop.

</details>

## Implementation notes

- k3s embeds flannel; its backend is chosen with `--flannel-backend` (`vxlan` by default, also
  `host-gw`, `wireguard-native`, or `none` to bring your own CNI plugin).
- flannel uses port 8472, not the IANA port 4789. Other plugins differ: Calico's VXLAN mode uses
  4789, Cilium uses 8472 by default.
- Pod subnets are handed out in the order nodes join, so `10.42.1.0/24` is not always w1's.

## Verify

```console
labctl check platform-kubernetes-pod-network
```

## Security lens

- VXLAN has no authentication or encryption: anyone who can send UDP to port 8472 on a node can
  inject frames into the pod network with any inner source address.
- Notice it: `tcpdump -nni eth1 udp port 8472 and not src net 192.168.0.0/16` on a node shows
  overlay packets whose source address is not a cluster node.
- Stop it: filter UDP 8472 at the leaf so only cluster nodes may send it, or use an encrypted
  backend (flannel's `wireguard-native`).

## Further consideration

1. With an overlay the fabric can't see pod addresses. What does that cost you when a security
   team asks "which pod talked to this database at 03:00?", and what would native routing change?
2. Why does flannel write static neighbour and FDB entries instead of letting VXLAN learn and
   flood, as a hardware VTEP in an EVPN-less network might?

## Reference

- [Kubernetes: cluster networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/): the pod network model (Concepts)
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN header, outer UDP source port from a hash of the inner packet, UDP checksum zero over IPv4 (Going deeper).
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191): Path MTU discovery with ICMP "fragmentation needed" (Going deeper).
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN header and encapsulation (Concepts, Part 1)
- [flannel backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): vxlan, host-gw, port 8472 (Concepts)
- [k3s networking options](https://docs.k3s.io/networking/basic-network-options): `--flannel-backend` (Implementation notes)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `vxlan id … dstport … nolearning` (Part 2)
