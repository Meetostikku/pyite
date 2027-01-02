# vxlan: pods on an overlay

## Introduction

**What flannel is.** flannel describes itself as a way to configure "a layer 3 network fabric designed for Kubernetes" ([flannel README](https://github.com/flannel-io/flannel)): it carries pod packets from one node to another. It gives every node a subnet of pod addresses, and a **backend** decides how packets cross between the nodes. This series switches one cluster between three of them.

**Where flannel came from.** flannel was announced by CoreOS on August 28, 2014, in a blog post by Eugene Yakubovich; it was first called rudder ([Yakubovich, "Introducing flannel", CoreOS blog, 2014](https://web.archive.org/web/2014id_/https://coreos.com/blog/introducing-rudder/)). The problem it solved came from Kubernetes itself: Kubernetes gives every pod its own Internet Protocol (IP) address instead of mapping ports. That worked on Google's cloud, where each host was given a /24 for its pods, but on other providers a host couldn't get a whole subnet to itself.

flannel's answer was an **overlay**, a pod network whose packets travel inside ordinary packets between the nodes, that provisions a subnet to each server. Its first data path wrapped packets in the User Datagram Protocol (UDP), chosen, the post says, for its ease of passing through firewalls: on Amazon Web Services (AWS) Classic, security groups could not be set to pass IP-in-IP or Generic Routing Encapsulation (GRE) traffic.

**Where VXLAN came from.** Virtual eXtensible Local Area Network (VXLAN), the backend this lab starts on, was written down in Request for Comments (RFC) 7348 in August 2014 by M. Mahalingam (Storvisor), D. Dutt (Cumulus Networks) and six co-authors from Arista, Broadcom, Cisco, VMware, Intel and Red Hat, as an Independent Submission, Informational, documenting "the deployed VXLAN protocol" ([RFC 7348, Abstract](https://www.rfc-editor.org/rfc/rfc7348.html)).

**Where it's used today.** k3s's documentation describes flannel as the provider that implements the Container Network Interface (CNI) in k3s, and gives vxlan as flannel's default backend there ([k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options)).

**Where this lab fits.** This is the first of four labs in the `cni-flannel-backends` series of the CNI module, after the `cni-plugins` series. Here you read and capture what the default, `vxlan`, builds. Then `cni-flannel-backends-host-gw` replaces the tunnel with plain routes, `cni-flannel-backends-wireguard` encrypts it and compares all three, and `cni-flannel-backends-whereabouts` ends the series with a second network across nodes.

## Before you start

- `cni-primer`: what a Container Network Interface (CNI) plugin is, configuration lists, and how a plugin hands out pod addresses.
- How a router forwards packets between two networks, and what an Ethernet header holds.
- `platform-kubernetes-pod-network`: a first look at flannel's Virtual eXtensible Local Area Network (VXLAN) overlay on a leaf-spine fabric. This series compares flannel's backends with each other, on a smaller network built for the comparison.

## Scenario

Your team runs a three-node k3s cluster for a branch office. Two nodes, n1 and n2, share one rack's Local Area Network (LAN); the third, n3, sits on another LAN, one router (r1) away. k3s's built-in flannel gives every pod an Internet Protocol (IP) address, and the cluster has worked since the day it was installed, on flannel's default backend, `vxlan`. Before anyone changes it, you want to know exactly what it builds and what it costs.

In this series you switch the same cluster to two other backends, `host-gw` and `wireguard-native`, and compare them. In this lab you start on `vxlan`: run one test pod on every node, then read and capture what flannel does with their traffic.

| Node | Role | Interfaces | Pods |
|---|---|---|---|
| `r1` | router, running FRRouting (FRR) | `br0` `192.168.10.1/24` over eth1 (n1) and eth2 (n2); eth3 `192.168.20.1/24` (n3) | — |
| `n1` | k3s server (control plane and node); where you run `kubectl` | eth1 `192.168.10.10/24` | `10.42.0.0/24` |
| `n2` | k3s agent, on n1's LAN | eth1 `192.168.10.11/24` | `10.42.1.0/24` |
| `n3` | k3s agent, across r1 | eth1 `192.168.20.13/24` | `10.42.2.0/24` |

Every link runs a Maximum Transmission Unit (MTU) of 1500 bytes, the classic Ethernet size. The nodes route the other node LAN through r1, and anything else in `10.0.0.0/8` to r1 too. r1 knows only its own two LANs.

> **What's real here.** k3s v1.37.4 and its flannel are the real programs. Every node is a privileged container in PYITE's virtual machine, sharing its Linux kernel.
>
> Two small helpers are on the nodes: `hop-ip <node>` (on n1) prints the address of that node's test pod, and `podns hop` prints the network namespace of the test pod on this node, so you can run the node's own `ping`, with all its options, inside the pod: `nsenter --net=$(podns hop) ping …`. `nsenter --net=<path>` runs a command in the network namespace at that path; `podns` reads it from containerd with `crictl inspectp`.

## Concepts for this lab

### What flannel does, on every backend

flannel answers one question for the cluster: how does a packet from a pod on one node reach a pod on another? Every backend starts the same way:

1. **One subnet per node.** Each node gets a `/24` of pod addresses from the cluster's `10.42.0.0/16` (here fixed by node name: n1 `.0`, n2 `.1`, n3 `.2`). The node's bridge, `cni0`, is the gateway of its own `/24`, and pods on one node talk to each other across it without flannel's help.
2. **A lease, published.** flannel writes what other nodes need to know about this node onto the node's own Kubernetes object, as annotations: `flannel.alpha.coreos.com/public-ip` (the address other nodes send to, here the node's eth1 address because k3s runs with `--flannel-iface eth1`), `backend-type` and `backend-data` (anything the backend needs, such as a media access control (MAC) address or a key).
3. **A watch.** Every node's flannel watches the other nodes' objects. For each other node it builds whatever its backend needs to reach that node's `/24`.
4. **The pod's MTU.** flannel writes `/run/flannel/subnet.env`. The `flannel` CNI plugin, which k3s's containerd runs for every new pod, reads `FLANNEL_MTU` there and gives each new pod's `eth0` that MTU.

The backend is the third step's answer. The backend is a server setting: k3s's documentation says flannel options "can only be set on server nodes", and the agents take it from the server when they start. Here it is the line `flannel-backend: vxlan` in `/etc/rancher/k3s/config.yaml` on n1, k3s's own configuration file, which k3s reads each time it starts.

### The vxlan backend: an Ethernet inside a UDP packet

VXLAN (Request for Comments, RFC, 7348) carries a whole Ethernet frame inside a User Datagram Protocol (UDP) packet. Think of a letter mailed inside another envelope: the outer envelope is addressed node to node, so the network in between only ever sees node addresses; the inner one still has the pod addresses on it.

On each node flannel makes one VXLAN device, `flannel.1`, with VXLAN Network Identifier (VNI) 1 and the kernel's default UDP port, 8472 (flannel's documentation: VNI "On Linux, defaults to 1", port "defaults to kernel default, currently 8472"). For each other node it adds three things, all built from that node's annotations:

| Entry | Example on n1, for n3 | What it does |
|---|---|---|
| a route | `10.42.2.0/24 via 10.42.2.0 dev flannel.1 onlink` | sends n3's pods into the tunnel, toward a "gateway" named after n3's subnet |
| a neighbor (Address Resolution Protocol (ARP)) entry | `10.42.2.0` → n3's `flannel.1` MAC | gives that gateway a MAC address, with no ARP on the wire |
| a forwarding database (FDB) entry | n3's `flannel.1` MAC → `dst 192.168.20.13` | says which node address to mail frames for that MAC to |

The kernel does the rest: a packet routed into `flannel.1` gets an inner Ethernet header (to n3's VXLAN MAC), an 8-byte VXLAN header, a UDP header and an outer IP header from `192.168.10.10` to `192.168.20.13`, and leaves through eth1 like any other packet. r1 routes it by its outer addresses, which it knows.

**Why VXLAN looks like this.** VXLAN was made for the virtualized data center. A 12-bit Virtual LAN (VLAN) ID allows at most 4094 VLANs, too few for a cloud with many tenants, and top-of-rack switches had to learn every virtual machine's MAC address ([RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)). VXLAN's 24-bit network identifier allows about 16 million segments, and the switches in between only see the hosts' outer addresses.

**Why UDP, and why port 8472.** Carrying the frame in UDP lets the sender vary the outer source port: the RFC recommends a hash of the inner headers there, to give routers' equal-cost multipath (ECMP) load balancing some entropy ([RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5)). The Internet Assigned Numbers Authority (IANA) gave VXLAN port 4789, but Linux's VXLAN predates that choice and keeps its own default, 8472, for backward compatibility ([Linux kernel: VXLAN](https://docs.kernel.org/networking/vxlan.html)). That is the port flannel uses on Linux.

**What it costs.** Each packet carries 50 more bytes past the MTU of the link it crosses: the outer IP header (20), UDP (8), VXLAN (8) and the inner Ethernet header (14). The outer Ethernet header doesn't count against the link's MTU, just as no Ethernet header does. So on a 1500-byte network, a pod packet may be at most 1450 bytes, and flannel sets `flannel.1` and the pods to 1450.

**What it doesn't do.** VXLAN has no security of its own. RFC 7348 notes that carrying Layer 2 over IP "significantly extends" the attack surface and leaves protection to mechanisms such as IPsec ([RFC 7348 §7](https://www.rfc-editor.org/rfc/rfc7348.html#section-7)). flannel's documentation is just as plain: it assumes the network between the nodes is trusted, and its vxlan backend neither authenticates nor encrypts ([flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md)). It is still flannel's recommended backend; the encrypted one comes in the third lab.

## Part 1 — One test pod on every node

**Why.** You can only see what a backend does with real pod traffic, between real pods, on the nodes you care about: two on one LAN, one across the router.

**How.** A DaemonSet is a Kubernetes workload that runs one copy of its pod on every node that can take it. Here it runs `hop`, a BusyBox container that only sleeps; the node's own tools do the work inside it through `nsenter`.

```show
title: A pod on n1 pings a pod on n3, over the overlay
text: Step through what n1's kernel does with the packet, and what r1 sees.
start:
  ports:
    n1:eth1: {text: "192.168.10.10", tone: info}
    n3:eth1: {text: "192.168.20.13", tone: info}
simulate:
  - caption: "n1's hop pod sends to n3's hop pod. n1's route for 10.42.2.0/24 points into flannel.1, toward the gateway 10.42.2.0, whose MAC flannel put in the neighbor table."
    ports: {n1:eth1: {text: "flannel.1 · VNI 1", tone: info}}
  - caption: "The kernel wraps the frame: inner Ethernet, VXLAN header, UDP to port 8472, and an outer IP header from 192.168.10.10 to 192.168.20.13, the address in the FDB entry for n3's MAC."
    send:
      - {from: n1, to: r1, label: "UDP 8472 · outer to n3", color: "#e8590c"}
  - caption: r1 routes the packet by its outer destination, 192.168.20.13, on a network it knows. It never sees a pod address.
    send:
      - {from: r1, to: n3, label: "UDP 8472 · outer to n3", color: "#e8590c"}
  - caption: "n3's flannel.1 receives on port 8472, takes the frame out, and n3 routes the inner packet to its own cni0 and the hop pod. The reply makes the same trip back."
    send:
      - {path: [n3, r1, n1], label: "reply, UDP 8472", color: "#c2255c"}
    ports: {n3:eth1: {text: "flannel.1 · VNI 1", tone: info}}
```

**Predict.** n1 and n2 share a LAN. Will a packet from n1's pod to n2's pod use the tunnel too, or go straight across the LAN with its pod addresses?

**Task 1.** On n1, run the DaemonSet `hop` in the `default` namespace: one BusyBox pod on every node, labeled `app=hop`.

```bash on:n1
kubectl apply -f - <<'EOF'
apiVersion: apps/v1
kind: DaemonSet
metadata: {name: hop}
spec:
  selector: {matchLabels: {app: hop}}
  template:
    metadata: {labels: {app: hop}}
    spec:
      terminationGracePeriodSeconds: 1
      containers:
        - name: hop
          image: busybox:1.36.1
          command: ["sleep", "infinity"]
EOF
kubectl rollout status ds/hop --timeout=120s
kubectl get pods -l app=hop -o wide
```

`kubectl apply -f -` reads the object from standard input, here the text up to `EOF`. `selector` and the template's `labels` must match: they are how the DaemonSet finds its own pods. `terminationGracePeriodSeconds: 1` lets a replaced pod go in a second instead of the default 30. `kubectl rollout status` waits until every node runs its copy.

**Observe.** Each node has one hop pod, with an address from its own `/24`. Ping n2's and n3's from n1's, or use the **Tests** scenario **Ping n2's and n3's hop pods from n1's**:

```bash on:n1
for n in n2 n3; do nsenter --net=$(podns hop) ping -c 2 -W 2 $(hop-ip $n); done
```

Then read what flannel built on n1 for the other two nodes: the device, the routes, the neighbor and FDB entries.

```bash on:n1
ip -d link show flannel.1
ip route | grep flannel
ip neigh show dev flannel.1
bridge fdb show dev flannel.1
```

`ip -d` (details) prints the device's VXLAN settings: its `id` (the VNI), `local` address and `dstport`. `bridge fdb show dev flannel.1` lists the device's forwarding database: which node address each remote MAC lives behind. From one run:

```text
2: flannel.1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1450 qdisc noqueue state UNKNOWN mode DEFAULT group default 
    link/ether 96:bc:f3:c4:b7:eb brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535 
    vxlan id 1 local 192.168.10.10 dev eth1 srcport 0 0 dstport 8472 ttl auto ageing 300 nolearning addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 …
10.42.1.0/24 via 10.42.1.0 dev flannel.1 onlink 
10.42.2.0/24 via 10.42.2.0 dev flannel.1 onlink 
10.42.2.0 lladdr 96:57:a3:1d:41:18 PERMANENT 
10.42.1.0 lladdr 36:96:b1:74:14:bb PERMANENT 
96:57:a3:1d:41:18 dst 192.168.20.13 self permanent
36:96:b1:74:14:bb dst 192.168.10.11 self permanent
```

The same facts, from the other side, are on each node's object, where flannel published them:

```text
{
  "flannel.alpha.coreos.com/backend-data": "{\"VNI\":1,\"VtepMAC\":\"96:57:a3:1d:41:18\"}",
  "flannel.alpha.coreos.com/backend-type": "vxlan",
  "flannel.alpha.coreos.com/kube-subnet-manager": "true",
  "flannel.alpha.coreos.com/public-ip": "192.168.20.13"
}
```

**What happened.** The answer to the Predict is in the route table: `vxlan` puts every other node, n2 too, behind `flannel.1`. The backend doesn't ask whether a node is next door or behind a router; it tunnels to everyone, and that is exactly why it works across r1 with nothing configured there. The cost of that simplicity is the same 50 bytes on every packet, even to the neighbor on the same LAN.

flannel has an option for that case, `DirectRouting` (plain routes to nodes on the same subnet, tunnels to the rest), which k3s doesn't turn on by default; the next lab looks at plain routes on their own.

```quiz
question: "n1 sends a pod's packet to n3's pod over vxlan. Which addresses does r1 route it by?"
choices:
  - text: "The pods' addresses, 10.42.0.x to 10.42.2.x"
    why: "Those are inside, in the inner packet. r1 has no route for 10.42.2.0/24, so it couldn't route by them."
  - text: "The nodes' addresses, 192.168.10.10 to 192.168.20.13"
    correct: true
    why: "The outer IP header is node to node; r1 routes it like any packet between its two LANs."
  - text: "The VXLAN MAC address of n3's flannel.1"
    why: "That MAC is in the inner Ethernet header, for n3's VXLAN device; r1 is a router and works on the outer IP header."
```

```quiz
question: "flannel's FDB entry on n1 maps n3's flannel.1 MAC to 192.168.20.13. Where did n1's flannel learn that address?"
choices:
  - text: "From VXLAN flooding and learning on the wire"
    why: "flannel turns learning off; it fills the tables itself, so nothing floods across r1."
  - text: "From the public-ip annotation flannel on n3 wrote on node n3"
    correct: true
    why: "Each node publishes its address and VXLAN MAC on its own Kubernetes object; the other nodes' flannel reads them through the API server."
  - text: "From an ARP request n1 sent to n3"
    why: "n3 is not on n1's LAN; n1 reaches it through r1, and the neighbor entry for the tunnel's gateway is written by flannel, not learned."
```

## Part 2 — What crosses the router, and what it costs

**Why.** "50 bytes of overhead" is easy to say. You want to see it: the outer packet on the wire, the inner packet in it, and the largest pod packet that still crosses without being split.

**How.** The pod's MTU tells you the largest packet the pod may send: read it, then send exactly that much with the Don't Fragment (DF) bit set, so nothing on the way may split it, and capture it on n1's eth1, where it leaves wrapped.

```text
FLANNEL_NETWORK=10.42.0.0/16
FLANNEL_SUBNET=10.42.0.1/24
FLANNEL_MTU=1450
FLANNEL_IPMASQ=true
2: eth0@if5: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1450 qdisc noqueue state UP mode DEFAULT group default qlen 1000\    link/ether 2e:e5:c9:ed:91:43 brd …
```

`FLANNEL_MTU` is what the flannel CNI plugin gives every new pod, and the pod's `eth0` shows it. A ping's IP packet is its payload (`-s`) plus 8 bytes of Internet Control Message Protocol (ICMP) header and 20 of IP header, so the largest payload that fits a 1450-byte packet is 1422.

```show
title: Where the 50 bytes go
text: Step through the headers on one 1450-byte pod packet as it leaves n1's eth1.
simplifies: One packet, header sizes only; the frame check sequence the hardware adds is left out.
tables:
  "One packet on n1's eth1":
    columns: [header, bytes, "counts against the MTU?"]
    rows:
      - [pod packet (IP + ICMP + 1422 payload), 1450, "yes"]
simulate:
  - caption: "The pod's packet is 1450 bytes: 20 of IP, 8 of ICMP and 1422 of payload. That is exactly the pod's MTU."
  - caption: "flannel.1 puts an inner Ethernet header (14) in front of it and a VXLAN header (8) in front of that."
    tables: {"One packet on n1's eth1": {set: [[inner Ethernet, 14, "yes"], [VXLAN, 8, "yes"]]}}
  - caption: "Then a UDP header (8) to port 8472 and an outer IP header (20) from n1 to n3: the outer IP packet is 1450 + 50 = 1500 bytes, exactly eth1's MTU."
    tables: {"One packet on n1's eth1": {set: [[UDP, 8, "yes"], [outer IP, 20, "yes"]]}}
  - caption: "Last, eth1 adds its own Ethernet header (14), which no MTU counts: tcpdump shows the frame as 1514 bytes."
    tables: {"One packet on n1's eth1": {set: [[outer Ethernet, 14, "no: below the MTU line"]]}}
    send:
      - {from: n1, to: r1, label: "frame 1514 · IP 1500", color: "#e8590c"}
```

**Predict.** Send one byte more (`-s 1423`) with DF set. Where does that ping fail: in the pod, on n1's eth1, or at r1?

**Task 2.** Capture two of the largest pings that fit, from n1's hop to n3's hop, into `/root/vxlan.pcap` on n1.

```bash on:n1
timeout 20 tcpdump -ni eth1 -c 4 -w /root/vxlan.pcap udp port 8472 &
sleep 1
nsenter --net=$(podns hop) ping -M do -s 1422 -c 2 -W 2 $(hop-ip n3)
wait
tcpdump -enr /root/vxlan.pcap
```

`tcpdump -i eth1` captures on n1's eth1, `-c 4` stops after four packets (two requests, two replies), `-w` writes them to a file, and the filter `udp port 8472` keeps only VXLAN. `ping -M do` sets DF and refuses to fragment, `-s 1422` is the payload size. `tcpdump -r` reads the file back, `-e` prints each frame's Ethernet header and length, and `-n` leaves addresses as numbers. Then try one byte more:

```bash on:n1
nsenter --net=$(podns hop) ping -M do -s 1423 -c 1 -W 2 $(hop-ip n3)
```

**Observe.** From one run:

```text
reading from file /root/vxlan.pcap, link-type EN10MB (Ethernet), snapshot length 262144
01:18:56.443035 aa:c1:ab:22:02:a2 > aa:c1:ab:a5:7d:1b, ethertype IPv4 (0x0800), length 1514: 192.168.10.10.51890 > 192.168.20.13.8472: OTV, flags [I] (0x08), …
96:bc:f3:c4:b7:eb > 96:57:a3:1d:41:18, ethertype IPv4 (0x0800), length 1464: 10.42.0.3 > 10.42.2.2: ICMP echo request, id 17187, seq 1, length 1430
01:18:56.443230 aa:c1:ab:a5:7d:1b > aa:c1:ab:22:02:a2, ethertype IPv4 (0x0800), length 1514: 192.168.20.13.51890 > 192.168.10.10.8472: OTV, flags [I] (0x08), …
96:57:a3:1d:41:18 > 96:bc:f3:c4:b7:eb, ethertype IPv4 (0x0800), length 1464: 10.42.2.2 > 10.42.0.3: ICMP echo reply, id 17187, seq 1, length 1430
01:18:57.483356 aa:c1:ab:22:02:a2 > aa:c1:ab:a5:7d:1b, ethertype IPv4 (0x0800), length 1514: 192.168.10.10.51890 > 192.168.20.13.8472: OTV, flags [I] (0x08), …
96:bc:f3:c4:b7:eb > 96:57:a3:1d:41:18, ethertype IPv4 (0x0800), length 1464: 10.42.0.3 > 10.42.2.2: ICMP echo request, id 17187, seq 2, length 1430
01:18:57.483904 aa:c1:ab:a5:7d:1b > aa:c1:ab:22:02:a2, ethertype IPv4 (0x0800), length 1514: 192.168.20.13.51890 > 192.168.10.10.8472: OTV, flags [I] (0x08), …
96:57:a3:1d:41:18 > 96:bc:f3:c4:b7:eb, ethertype IPv4 (0x0800), length 1464: 10.42.2.2 > 10.42.0.3: ICMP echo reply, id 17187, seq 2, length 1430
```

```text
ping: local error: message too long, mtu=1450
PING 10.42.2.2 (10.42.2.2) 1423(1451) bytes of data.

--- 10.42.2.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
[exit 1]
```

Each frame is 1514 bytes from n1's MAC to r1's: the outer header is node to node, and tcpdump names port 8472 by the protocol it knows on that port (OTV, Overlay Transport Virtualization, which uses the same header shape) before it prints the inner packet, pod to pod. The 1423-byte ping never leaves the pod: its own kernel refuses it, because the packet would be larger than `eth0`'s MTU.

**What happened.** flannel planned the 50 bytes for you: by giving pods an MTU 50 bytes below the node's link, every pod packet still fits the link once wrapped. The failure you saw is the good kind, immediate and local, with a clear message. The bad kind happens when a pod's MTU is larger than the path: then packets are too big somewhere in the middle, and unless an ICMP "fragmentation needed" message makes it back, they vanish. That is why every backend's first question is what it adds to each packet.

```quiz
question: "n1's eth1 has an MTU of 1500. Why is every pod's eth0 at 1450 on vxlan, not 1486 (1500 − 14)?"
choices:
  - text: "Because the outer Ethernet header counts against the link's MTU"
    why: "No interface's MTU counts its own Ethernet header; the outer Ethernet header is what eth1 adds below the 1500."
  - text: "Because the outer IP, UDP and VXLAN headers and the inner Ethernet header, 50 bytes, all ride inside eth1's 1500-byte packets"
    correct: true
    why: "The outer IP packet must fit 1500: 20 + 8 + 8 + 14 + the pod's packet, so the pod's packet may be 1450."
  - text: "Because flannel always uses 1450, whatever the link"
    why: "flannel subtracts its overhead from the interface it uses; on a 9500-byte link the pods get 9450."
```

## Summary

- Every flannel backend starts the same way: a subnet per node, a lease published as annotations on the node's object, a watch on the other nodes, and an MTU for new pods. Only the way to the other nodes differs.
- VXLAN carries a whole Ethernet frame inside a UDP packet between node addresses, so the router between the LANs needs no route to any pod.
- For each other node, flannel writes a route, a neighbor entry and a forwarding entry, all taken from that node's annotations. Nothing is learned from the wire.
- This backend tunnels to every other node, including the one on the same LAN.
- The wrapping takes 50 bytes of the link's MTU, so on a 1500-byte network the pods get 1450. You captured the full-size packet and saw one byte more refused.
- VXLAN neither authenticates nor encrypts, so the network between the nodes has to be trusted.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Backend | The part of flannel that gets a pod's packet to another node | What flannel does, on every backend |
| Overlay | A pod network whose packets travel inside packets between the nodes | What flannel does, on every backend |
| Lease (flannel) | What a node publishes for the others: its address, its backend and the backend's data | What flannel does, on every backend |
| VXLAN Network Identifier (VNI) | The number that names one VXLAN network; flannel uses 1 | The vxlan backend: an Ethernet inside a UDP packet |
| Forwarding database (FDB) | The table that says which node address to send frames for a MAC address to | The vxlan backend: an Ethernet inside a UDP packet |
| Outer and inner header | The node-to-node addresses the network sees, and the pod addresses carried inside | The vxlan backend: an Ethernet inside a UDP packet |
| DaemonSet | A Kubernetes workload that runs one copy of its pod on every node | Part 1 — One test pod on every node |
| Encapsulation overhead | The bytes each packet needs for wrapping, taken off the pods' MTU | Part 2 — What crosses the router, and what it costs |

## Verify

```console
$ labctl check cni-flannel-backends-vxlan
```

## Security lens

- VXLAN has no authentication or encryption: anything that can send UDP to port 8472 on a node can put a frame into its pod network, and anyone on the path reads pod traffic in the clear. Limit UDP 8472 to the node addresses with a firewall on the nodes or the network, and check with `iptables -S INPUT` and `tcpdump -ni eth1 udp port 8472`.
- The node annotations are the map every node's flannel trusts. Who may update node objects in the application programming interface (API) decides who can redirect another node's pod traffic: keep that permission to the nodes themselves (`kubectl auth can-i update nodes --as=<user>`).
- A capture on any link between the nodes shows every pod's traffic, inner addresses and all: treat the node network as carrying the pods' data, not only the nodes'.

## Further consideration

1. flannel's `DirectRouting` option would send n1–n2 traffic as plain routes and tunnel only to n3. What would you gain and what would you have to watch for, on a network where nodes move between LANs?
2. Your network team asks why their firewall logs show only node addresses between the two LANs. What would you tell them, and what would they need to see pod-level flows?

## Reference

- Eugene Yakubovich, ["Introducing flannel: An etcd backed overlay network for containers"](https://web.archive.org/web/2014id_/https://coreos.com/blog/introducing-rudder/), CoreOS blog, August 28, 2014 (archived): the rename from rudder, the per-host subnet problem outside Google's cloud, UDP chosen to pass firewalls (Introduction).
- [RFC 7348: VXLAN](https://www.rfc-editor.org/rfc/rfc7348.html), Mahalingam et al., August 2014, Informational: the authors and their organizations (header); "the deployed VXLAN protocol" (Abstract); the 4094-VLAN limit, multi-tenancy and switch MAC tables (§3); the 24-bit VNI (§4); the hashed source port for ECMP and IANA's port 4789 (§5); security left to IPsec and other layers (§7) (Introduction, Concepts).
- [Linux kernel: Virtual eXtensible Local Area Networking documentation](https://docs.kernel.org/networking/vxlan.html): Linux's VXLAN predating IANA's port and keeping its own default (Concepts).
- [flannel README](https://github.com/flannel-io/flannel): "a layer 3 network fabric designed for Kubernetes" (Introduction).
- [flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): the vxlan backend, its VNI and port defaults, `DirectRouting`, and the advice on each backend (Concepts, Part 1); the underlay assumed trusted, no authentication or encryption on vxlan (Concepts).
- [k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options): flannel as the provider that implements CNI in k3s, vxlan its default backend (Introduction); `--flannel-backend` and its values, `--flannel-iface`, and flannel options set only on server nodes (Concepts).
- [k3s: Configuration file](https://docs.k3s.io/installation/configuration#configuration-file): `/etc/rancher/k3s/config.yaml`, read at start, with keys named like the flags (Concepts).
- [RFC 7348: VXLAN](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the VXLAN header and its encapsulation inside UDP and IP (Concepts, Part 2).
- [flannel: Kubernetes subnet manager annotations](https://github.com/flannel-io/flannel/blob/master/Documentation/kubernetes.md): the node annotations flannel writes (Concepts, Part 1).
- [Kubernetes: DaemonSet](https://kubernetes.io/docs/concepts/workloads/controllers/daemonset/): one pod per node (Part 1).
- [RFC 1191: Path MTU discovery](https://www.rfc-editor.org/rfc/rfc1191.html): the Don't Fragment bit and "fragmentation needed" (Part 2).
- [nsenter(1)](https://man7.org/linux/man-pages/man1/nsenter.1.html): running a program in another process's namespaces (Scenario).
