# Tunnel, native routing and BGP to the leaves

## Introduction

**What this lab is about.** `cilium-primer` tells Cilium's story: an open-source network plugin for Kubernetes that writes its rules for a pod's identity and does its work in small extended Berkeley Packet Filter (eBPF) programs in the Linux kernel. `cilium-fabric-service-lb` read this cluster's Services in its maps. This lab is about how a pod's packet reaches a pod on another node.

**The problem.** The fabric between the racks routes node addresses. By default Cilium wraps each pod packet for another node in a tunnel, a Virtual Extensible LAN (VXLAN) or Geneve packet between the two nodes' addresses, so the network needs to know nothing about pods, at the cost of a header on every packet. The alternative, native routing, sends the pod's packet as it is, and then every router on the way must know where each node's pod range lives. In a data center, telling the routers is the job of the Border Gateway Protocol (BGP), and Cilium can speak it itself.

**Where it came from.** Cilium's BGP support began with MetalLB in version 1.10 (May 2021) and was split into the three resources this lab uses in 1.16; `cilium-primer`, "Going deeper: who wrote Geneve, and how the BGP speaker got into the agent", tells that story.

**Where this lab fits.** This is the third of the seven labs of the `cilium-fabric` series, in the Cilium module, and it starts from `cilium-fabric-service-lb` solved. Next, `cilium-fabric-hubble` watches the flows that cross this fabric.

## Before you start

- `cilium-fabric-service-lb`: this step starts from it solved. Cilium tunnels pod traffic in Virtual Extensible LAN (VXLAN), picks backends by Maglev, and web runs on w2.
- `calico-fabric-bgp-tor` peered Calico's nodes with the same leaves; this lab does it with Cilium's Border Gateway Protocol (BGP) control plane.
- `dc-leaf-spine-underlay` built the leaf-spine fabric with external Border Gateway Protocol (eBGP) sessions.

This lab explains again everything it uses.

## Scenario

So far the fabric has carried pod traffic without knowing a single pod address: every packet between
nodes was wrapped in a tunnel from one node address to another. The network team wants to see pods'
own addresses on the leaves and the spine, and to stop paying the tunnel's 50 bytes per packet.

In
this lab you capture the two tunnels Cilium can use, switch to native routing, watch traffic across
the racks stop, and then let Cilium announce every node's pod range to its leaf over BGP, so the
fabric knows where each range lives.

| Node | Autonomous system (AS) | Peers |
|---|---|---|
| `spine1` | 65001 | leaf1, leaf2 |
| `leaf1` | 65101 | spine1; cp and w1 (from Task 3) |
| `leaf2` | 65102 | spine1; w2 (from Task 3) |
| `cp`, `w1`, `w2` | 64512 (Cilium) | their own rack's leaf |

Each node's pod range is the `/24` k3s gave it (its PodCIDR):

```bash on:cp
kubectl get nodes -o custom-columns=NODE:.metadata.name,PODCIDR:.spec.podCIDR
```

```text
NODE   PODCIDR
cp     10.42.0.0/24
w1     10.42.3.0/24
w2     10.42.2.0/24
```

## Concepts for this lab

**Tunnel mode.** In Cilium's default mode, a node puts each pod packet for another node inside an
outer User Datagram Protocol (UDP) packet from its own address to the other node's. The fabric only
routes node addresses. Cilium can use two encapsulations:

| Encapsulation | UDP port (Cilium on Linux) | Overhead on an IPv4 network |
|---|---|---|
| VXLAN | 8472 | 50 bytes per packet |
| Geneve (Generic Network Virtualization Encapsulation) | 6081 | 50 bytes plus any options |

Inside the tunnel header Cilium carries the sender's security identity, the number that stands for its
set of labels, so the receiving node knows
who sent the packet without looking up its address.

**Why a tunnel at all, and why two.** Cilium tunnels by default because that mode asks least of the network, and it carries the identity because that spares the receiving node one lookup ([Cilium: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)).

Geneve is the younger format. Its editors, from a time when several virtual network formats already existed, argued that a fixed 24-bit number runs out of room as soon as you want to send more than a network's name with each packet, so they added options that new uses can define for themselves (Request for Comments (RFC) 8926, [section 1](https://www.rfc-editor.org/rfc/rfc8926.html#section-1)). For plain pod traffic the two do the same job here, as Part 1 shows.

**Native routing.** With `routingMode: native`, a pod packet leaves the node as it is, and the
node's routing table decides where it goes. Cilium then expects "the network" to be "capable of
routing PodCIDRs": something must tell each node, and every router between the nodes, where each
pod range lives. `ipv4NativeRoutingCIDR` (`10.42.0.0/16`) is the range Cilium treats as routable
without translation.

**What you trade.** Native routing moves work from Cilium to the network. The documentation lists the extra header bytes as a disadvantage of encapsulation, so without a tunnel packets keep their full size; in return it says the network must be capable of routing the pod ranges.

Cilium hands the packet to the node's routing table as if a local program had sent it, and from then on every hop must know the way. The effect is that a pod range missing at a single hop is enough to lose the traffic. That is why Part 2 breaks something on purpose.

**autoDirectNodeRoutes.** If two nodes share one layer 2 network, Cilium can add the route itself:
"w2's pods are behind w2". On this fabric that only works within a rack: cp and w1 share
`192.168.1.0/24`, w2 is alone in rack 2 behind a router.

**Why it stops at the router.** The documentation says the option that inserts a route to every other node's pod range works if all nodes share a single layer 2 network. Otherwise it asks for an additional component to distribute the routes, and names a BGP daemon as the example. It doesn't give the reason; the effect is that between racks the next hop is the leaf, which decides by its own table ([Cilium: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)).

**BGP control plane.** Cilium's agent can run a BGP speaker (`bgpControlPlane.enabled: true`). You
configure it with Kubernetes resources:

| Resource | Says |
|---|---|
| `CiliumBGPClusterConfig` | which nodes (a `nodeSelector`) run a BGP instance, with which local AS and which peers |
| `CiliumBGPPeerConfig` | settings shared by peers: address families, timers, which advertisements to send |
| `CiliumBGPAdvertisement` | what to announce: `PodCIDR` (the node's pod range), `Service` addresses, and so on |

Read them that way: who peers, how they peer, what they say.

The documentation is plain about one thing: the BGP control plane "does not program the datapath".
It announces routes to the peers; it does not install the routes it learns into the node's own
routing table. A speaker with no `localPort` set only opens sessions itself and doesn't listen.

**What it means that the speaker lives in the agent.** There is no extra program to run, but when the agent stops, its BGP session ends too. The leaf then removes the node's routes, although the node's programs could still forward the traffic. Cilium's guide recommends graceful restart against this: the leaf keeps the routes for a set time while the agent comes back. It costs you speed in the opposite case, because a leaf that waits also keeps sending to a node that has really died ([Cilium: BGP operation guide](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/)).

**Load-balancer IPAM.** Cilium's load-balancer IP Address Management (IPAM), IP for Internet Protocol, gives `LoadBalancer`
Services an address from a `CiliumLoadBalancerIPPool`. It is "always enabled but dormant" until the first
pool exists; the annotation `lbipam.cilium.io/ips` asks for a specific address. The BGP control
plane can then announce that address as a `/32`.

**Why Cilium hands out addresses.** Kubernetes leaves the address of a load-balancer Service to somebody else, usually the cloud provider. In your own data center there is often no such provider, as the guide notes, and the Service would have no address. Cilium's address management fills that gap ([Cilium: LB IPAM](https://docs.cilium.io/en/v1.20/network/lb-ipam/)). It only assigns the address; making the fabric send traffic there is a second job, done here by BGP. When a Service has an address that nobody can reach, ask which of the two jobs is missing.

**Without BGP, within one rack.** When the nodes share one local area network (LAN) with the clients and there is no BGP
router, Cilium's *L2 announcements* answer Address Resolution Protocol (ARP) requests for a
Service's address from one node instead. That works only inside that one layer 2 network, and all
of the address's traffic enters through the node answering; this fabric's racks are separate
networks, so this lab uses BGP. `gw-edge-lb-address`, Part 4, sets L2 announcements up and compares
them with BGP.

## Part 1 — VXLAN, then Geneve, on the wire

**Why.** Before you remove the tunnel, look at it: what a router between the racks sees.

```show
title: A pod packet in a tunnel
text: Pod a on w1 pings pod b on w2.
simulate:
  - caption: "w1 wraps the packet from a to b in VXLAN: outer source w1 (192.168.1.11), outer destination w2 (192.168.2.12), UDP port 8472."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "VXLAN UDP 8472", color: "#1c7ed6"}
    ports:
      spine1:eth1: {text: "sees only nodes", tone: info}
  - caption: "After the switch to Geneve, the same packet travels on UDP port 6081. The fabric still sees only node addresses."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "Geneve UDP 6081", color: "#e8590c"}
live: {link: "spine1:eth1", filter: "udp port 8472 or udp port 6081"}
```

**Predict.** What will spine1's routing table say about `10.42.0.0/16` while the tunnel is on?

**Task 1.** Capture VXLAN, switch the tunnel to Geneve with Helm, and capture again. Start a ping
first:

```bash on:cp
kubectl exec a -- ping -c 600 $(kubectl get pod b -o jsonpath='{.status.podIP}') >/dev/null &
```

`&` leaves it running for ten minutes in the background while you work.

```bash on:spine1
tcpdump -ni eth1 -c 4 -w /root/vxlan.pcap 'udp port 8472'
tcpdump -nr /root/vxlan.pcap -T vxlan
vtysh -c 'show ip route 10.42.0.0/16 longer-prefixes'
```

`-T vxlan` makes tcpdump decode the packets as VXLAN, so it prints the inner header too.
`longer-prefixes` lists every route inside `10.42.0.0/16`.

```text
reading from file /root/vxlan.pcap, link-type EN10MB (Ethernet), snapshot length 262144
07:45:43.498949 IP 192.168.1.11.48324 > 192.168.2.12.8472: VXLAN, flags [I] (0x08), vni 21918
IP 10.42.3.250 > 10.42.2.68: ICMP echo request, id 34, seq 0, length 64
07:45:43.499605 IP 192.168.2.12.48324 > 192.168.1.11.8472: VXLAN, flags [I] (0x08), vni 28976
IP 10.42.2.68 > 10.42.3.250: ICMP echo reply, id 34, seq 0, length 64
07:45:43.803444 IP 192.168.1.10.45276 > 192.168.2.12.8472: VXLAN, flags [I] (0x08), vni 4
IP 10.42.0.98.4240 > 10.42.2.74.50932: Flags [.], ack 4109067074, win 440, options [nop,nop,TS val 2492574764 ecr 4171238321], length 0
07:45:43.803776 IP 192.168.2.12.34970 > 192.168.1.10.8472: VXLAN, flags [I] (0x08), vni 6
IP 10.42.2.74.50932 > 10.42.0.98.4240: Flags [.], ack 1, win 442, options [nop,nop,TS val 4171253745 ecr 2492559340], length 0
```

Now switch to Geneve. Every earlier state's file stays listed, in order:

```bash on:cp
cat /opt/pyite/cilium/geneve.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
```

```bash on:spine1
tcpdump -ni eth1 -c 4 -w /root/geneve.pcap 'udp port 6081'
tcpdump -nr /root/geneve.pcap
```

tcpdump decodes Geneve on port 6081 by itself.

```text
reading from file /root/geneve.pcap, link-type EN10MB (Ethernet), snapshot length 262144
07:46:22.716089 IP 192.168.1.10.58692 > 192.168.2.12.6081: Geneve, Flags [none], vni 0x6: IP 10.42.0.234.59012 > 10.42.2.34.4240: Flags [F.], seq 2658169765, ack 3578008930, win 442, options [nop,nop,TS val 3430372957 ecr 1084316420], length 0
07:46:22.716088 IP 192.168.2.12.20597 > 192.168.1.10.6081: Geneve, Flags [none], vni 0x6: IP 10.42.2.74.50932 > 10.42.0.98.4240: Flags [F.], seq 4109067074, ack 575234007, win 442, options [nop,nop,TS val 4171292657 ecr 2492589612], length 0
07:46:22.716502 IP 192.168.2.12.12545 > 192.168.1.10.6081: Geneve, Flags [none], vni 0x4: IP 10.42.2.34.4240 > 10.42.0.234.59012: Flags [R], seq 3578008930, win 0, length 0
07:46:22.716811 IP 192.168.1.10.33358 > 192.168.2.12.6081: Geneve, Flags [none], vni 0x4: IP 10.42.0.98.4240 > 10.42.2.74.50932: Flags [R], seq 575234007, win 0, length 0
```

### What happened

Both captures show an outer header between two nodes' addresses and an inner one between two pod
addresses: a's ping to b, from w1 to w2, and the health checks Cilium runs between nodes (port
4240), from cp to w2. Your four packets may be either. `show ip route 10.42.0.0/16
longer-prefixes` on spine1 prints nothing: it has no route in `10.42.0.0/16` at all, and doesn't
need one. Only the port and the header format changed between the two tunnels.

Read the `vni` numbers, too. A VXLAN or Geneve network identifier normally names a virtual network;
Cilium uses the field for the sender's security identity, so the receiving node knows who sent the
packet before it looks at any address.

The health checks' packets from a health endpoint carry
`4`, the reserved identity `health`; the ones a node sends from its own address carry `6`,
`remote-node`, which is how every other node sees a node's own traffic; and a's ping and b's reply
carry the identities of pods a and b, the numbers `kubectl get ciliumendpoints` prints for them in
the same run. Geneve prints the same numbers in hexadecimal (`0x4`, `0x6`).

```quiz
question: "A VXLAN packet between w1 and w2 has vni 4. What does that tell the receiving node?"
choices:
  - text: "The inner packet was sent by a health endpoint: 4 is Cilium's reserved identity health"
    correct: true
    why: "Cilium carries the sender's security identity in the tunnel header's network identifier; 4 is reserved:health in cilium-dbg identity list."
  - text: "The packet belongs to virtual network number 4, one of several tenants"
    why: "That is the field's usual meaning, but Cilium uses one tunnel for the whole cluster and puts the identity there instead."
  - text: "The packet is the fourth of a flow"
    why: "The field is the same for every packet from that sender."
```

```quiz
question: "Why can the fabric carry pod traffic in tunnel mode without a single route to a pod range?"
choices:
  - text: "Every packet between nodes has node addresses outside; the pod addresses are only inside"
    correct: true
    why: "Routers forward by the outer destination, a node address the fabric already routes."
  - text: "The leaves learn the pod ranges from VXLAN"
    why: "VXLAN carries no routing information; the leaves only forward UDP."
  - text: "Cilium installs routes on the leaves"
    why: "Cilium touches only the nodes."
```

## Part 2 — Native routing, and what breaks

**Why.** Without the tunnel, pod packets travel with pod addresses. Within rack 1, cp and w1 can
route to each other directly; across the racks, someone has to know where w2's range is. The routes that led into the tunnel pointed
at cilium_host, a device Cilium makes on every node.

```show
title: Native routing without the fabric knowing
text: The tunnel is gone; pod addresses are on the wire.
simulate:
  - caption: "w1 sends a's packet for cp's pods straight to cp on the rack 1 LAN: autoDirectNodeRoutes added that route."
    send:
      - {path: [w1, leaf1, cp], label: "a → cp's pod", color: "#2f9e44"}
  - caption: "For b on w2, w1 still has the tunnel's route: w2's range through cilium_host. No tunnel takes the packet now, so it never leaves w1."
    ports:
      w1:eth1: {text: "old tunnel route", tone: warn}
```

**Predict.** After the switch, can pod a still ping pod b? Can it ping a pod on cp?

**Task 2.** Upgrade to native routing. `native.yaml` also turns the BGP control plane on, which you
configure in Task 3; the operator runs its cluster-wide part, so restart it too.

```bash on:cp
cat /opt/pyite/cilium/native.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml -f /opt/pyite/cilium/native.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
kubectl -n kube-system rollout restart deploy/cilium-operator
kubectl exec a -- ping -c 2 -W 2 $(kubectl get pod b -o jsonpath='{.status.podIP}')
kubectl exec a -- traceroute -n -m 4 -w 1 $(kubectl get pod b -o jsonpath='{.status.podIP}')
```

`traceroute -m 4` stops after four hops; `-w 1` waits one second for each answer.

```text
command terminated with exit code 1
PING 10.42.2.68 (10.42.2.68): 56 data bytes

--- 10.42.2.68 ping statistics ---
2 packets transmitted, 0 packets received, 100% packet loss
```

```text
traceroute to 10.42.2.68 (10.42.2.68), 4 hops max, 46 byte packets
 1  *  *  *
 2  10.42.3.16  0.011 ms  0.009 ms  0.008 ms
 3  10.42.3.16  0.006 ms  0.006 ms  0.007 ms
 4  *  0.018 ms  *
```

`native.yaml` comes after `geneve.yaml`: its `routingMode: native` wins, and the tunnel protocol no
longer matters.

```bash on:w1
cilium-dbg status | grep -E '^Routing'
ip route
```

```text
Routing:                 Network: Native   Host: BPF
```

```text
default via 172.20.20.1 dev eth0 
10.42.0.0/24 via 192.168.1.10 dev eth1 proto kernel 
10.42.2.0/24 via 10.42.3.16 dev cilium_host proto kernel src 10.42.3.16 mtu 9450 
10.42.3.0/24 via 10.42.3.16 dev cilium_host proto kernel src 10.42.3.16 
10.42.3.16 dev cilium_host proto kernel scope link 
10.255.0.0/24 via 192.168.1.1 dev eth1 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.16 
192.168.0.0/16 via 192.168.1.1 dev eth1 
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.11 
198.51.100.0/24 via 192.168.1.1 dev eth1 
```

### What happened

`Routing: Network: Native`. w1's table has a route to cp's PodCIDR via `192.168.1.10`, added by
autoDirectNodeRoutes, and its own range on `cilium_host`. For w2's range it still has the route
tunnel mode used: through `cilium_host`, with an `mtu` 50 bytes below eth1's, the room the tunnel's
header needed.

The agent left that route in place when it switched to native routing. Nothing puts
the packet into a tunnel now, so a's packet for b never leaves w1: the hops that answer in the
traceroute are w1's own `cilium_host` address, `10.42.3.16`, until the packet's time to live runs
out. The ping fails.

```quiz
question: "Why didn't autoDirectNodeRoutes add a route on w1 to w2's pod range?"
choices:
  - text: "w2 isn't on w1's layer 2 network: its address is behind a router"
    correct: true
    why: "A direct route needs the other node as a next hop on the same LAN."
  - text: "w2 hasn't been given a PodCIDR"
    why: "It has one; the problem is getting there."
  - text: "autoDirectNodeRoutes only works in tunnel mode"
    why: "It is a native routing option."
```

## Part 3 — Cilium's BGP speaker to the leaves

**Why.** The leaves already run BGP with the spine. If each node announces its own pod range to its
leaf, the whole fabric learns it.

```show
title: Each node announces its own pod range
text: Three speakers in AS 64512, two leaves, one spine.
simulate:
  - caption: "You configure the leaves first: peer group K8S, remote AS 64512, accepting only /24s inside 10.42.0.0/16."
    ports:
      leaf1:eth1: {text: "K8S peers", tone: info}
      leaf2:eth1: {text: "K8S peer", tone: info}
  - caption: "You apply the BGP resources. cp and w1 open sessions to leaf1, w2 to leaf2, and each announces its PodCIDR."
    send:
      - {path: [w1, leaf1], label: "w1's /24", color: "#1c7ed6"}
      - {path: [w2, leaf2], label: "w2's /24", color: "#1c7ed6"}
      - {path: [cp, leaf1], label: "cp's /24", color: "#1c7ed6"}
  - caption: "The leaves pass the ranges to spine1, which now has all three /24s."
    send:
      - {path: [leaf1, spine1], label: "2 × /24", color: "#2f9e44"}
      - {path: [leaf2, spine1], label: "1 × /24", color: "#2f9e44"}
    ports:
      spine1:eth1: {text: "3 pod ranges", tone: ok}
```

**Predict.** Once spine1 has w2's range, will a's ping to b work?

**Task 3.** On leaf1, peer with cp and w1:

```bash on:leaf1
configure terminal
ip prefix-list K8S-IN seq 10 permit 10.42.0.0/16 ge 24 le 24
route-map K8S-IN permit 10
 match ip address prefix-list K8S-IN
exit
router bgp 65101
 neighbor K8S peer-group
 neighbor K8S remote-as 64512
 neighbor 192.168.1.10 peer-group K8S
 neighbor 192.168.1.11 peer-group K8S
 address-family ipv4 unicast
  neighbor K8S route-map K8S-IN in
  neighbor K8S maximum-prefix 50
 exit-address-family
end
```

| Line | Does |
|---|---|
| `ip prefix-list K8S-IN … ge 24 le 24` | matches only `/24`s inside `10.42.0.0/16`: the PodCIDRs |
| `route-map K8S-IN` | lets in what the prefix list matches, and drops everything else |
| `neighbor K8S peer-group`, `remote-as 64512` | one set of settings for all the rack's nodes |
| `neighbor 192.168.1.10 peer-group K8S` | cp (and w1 on the next line) as members |
| `neighbor K8S route-map K8S-IN in` | the filter on what the nodes announce |
| `maximum-prefix 50` | the session drops if a node ever announces more than 50 routes |

On leaf2 the same, with `router bgp 65102` and one member, `192.168.2.12`. Then on cp:

```bash on:cp
cat /root/k8s/bgp.yaml
kubectl apply -f /root/k8s/bgp.yaml
cilium bgp peers
cilium bgp routes advertised ipv4 unicast
```

`cilium bgp peers` asks every node's agent for its sessions; `routes advertised` shows what each
announces.

```text
Node   Local AS   Peer AS   Peer Address   Session State   Uptime   Family         Received   Advertised
cp     64512      65101     192.168.1.1    established     3m6s     ipv4/unicast   9          1    
w1     64512      65101     192.168.1.1    established     3m6s     ipv4/unicast   9          1    
w2     64512      65102     192.168.2.1    established     3m6s     ipv4/unicast   9          1    
```

```text
Node   VRouter   Peer          Prefix         NextHop        Age     Attrs
cp     64512     192.168.1.1   10.42.0.0/24   192.168.1.10   8m23s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.10}]   
w1     64512     192.168.1.1   10.42.3.0/24   192.168.1.11   8m23s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.11}]   
w2     64512     192.168.2.1   10.42.2.0/24   192.168.2.12   8m23s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.2.12}]   
```

```bash on:spine1
vtysh -c 'show ip route 10.42.0.0/16 longer-prefixes'
```

```text
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF default:
B>* 10.42.0.0/24 [20/0] via 10.0.1.0, eth1, weight 1, 00:03:11
B>* 10.42.2.0/24 [20/0] via 10.0.2.0, eth2, weight 1, 00:03:10
B>* 10.42.3.0/24 [20/0] via 10.0.1.0, eth1, weight 1, 00:03:11
```

### What happened

Three sessions are established, one per node, and each node announces its own `/24`. spine1 has all
three ranges, through the leaf of each node's rack. The cluster config `rack1` selected cp and w1 by
their zone label, `rack2` selected w2.

```quiz
question: "w2 announced its range and spine1 has it. Why does a's ping to b still fail?"
choices:
  - text: "The BGP control plane doesn't program the datapath: w1 still sends w2's range into cilium_host, by the tunnel's old route"
    correct: true
    why: "Cilium's speakers announce, but don't install what they learn; the nodes peer only with the leaves anyway."
  - text: "The leaves drop pod traffic"
    why: "They forward it now: they have the routes."
  - text: "BGP takes several minutes to converge"
    why: "The sessions are up and spine1 has the routes."
```

<details class="deeper"><summary>Going deeper: per-node overrides, graceful restart and session passwords</summary>

Three settings of the BGP control plane this lab leaves at their defaults, and that a production
fabric usually sets:

- **`CiliumBGPNodeConfigOverride`.** The cluster config generates each node's BGP instance; an
  override changes it for one node. Its name must be the node's name, and under
  `spec.bgpInstances[]` (named as in the cluster config) it can set the `routerID` (an IPv4
  address), the `localPort` (which makes the speaker listen, so the leaf may open the session), and
  per peer `peers[].localAddress`, the source address of the session.
- **Graceful restart**, in `CiliumBGPPeerConfig`: `spec.gracefulRestart.enabled` and
  `restartTimeSeconds` (120 seconds by default). The agent restarts at every `helm upgrade` in this
  series; with graceful restart the leaf may keep the node's routes while the session comes back,
  instead of withdrawing them at once.
- **`authSecretRef`**, also in `CiliumBGPPeerConfig`: the name of a Secret, in `kube-system` by
  default (`bgpControlPlane.secretNamespace.name`), with a key `password`. The session is then
  protected with a Transmission Control Protocol (TCP) Message Digest 5 (MD5) signature, RFC 2385, and the leaf needs the same password
  (`neighbor … password` in FRR).

</details>

## Part 4 — Each node's own route

**Why.** A node needs to send packets for other pod ranges to its leaf. One route for the whole pod
network is enough: the more specific routes autoDirectNodeRoutes adds still win within a rack. But
the tunnel's old routes through `cilium_host` are more specific too (`/24`), so they go first.

```show
title: The last missing route
text: A route on each node toward its leaf.
simulate:
  - caption: "On w1: the old tunnel route to w2's /24 goes."
    ports:
      w1:eth1: {text: "old route removed", tone: info}
  - caption: "On w1: 10.42.0.0/16 via leaf1. cp's /24 still goes straight to cp: the longer prefix wins."
    ports:
      w1:eth1: {text: "10.42/16 via leaf1", tone: info}
  - caption: "a's ping to b now goes w1 → leaf1 → spine1 → leaf2 → w2, with pod addresses on every link."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "a → b, native", color: "#2f9e44"}
```

**Predict.** Does cp need the route too, even though it runs no test pods?

**Task 4.** On each node, read the routes through `cilium_host`, remove the tunnel's old ones, and
add the route to the leaf.

```bash on:cp
ip route show dev cilium_host
for r in $(ip route show dev cilium_host | awk '/ mtu /{print $1}'); do ip route del $r dev cilium_host; done
ip route replace 10.42.0.0/16 via 192.168.1.1 dev eth1
```

```bash on:w1
for r in $(ip route show dev cilium_host | awk '/ mtu /{print $1}'); do ip route del $r dev cilium_host; done
ip route replace 10.42.0.0/16 via 192.168.1.1 dev eth1
```

```bash on:w2
for r in $(ip route show dev cilium_host | awk '/ mtu /{print $1}'); do ip route del $r dev cilium_host; done
ip route replace 10.42.0.0/16 via 192.168.2.1 dev eth1
```

| Piece | Does |
|---|---|
| `ip route show dev cilium_host` | the routes through `cilium_host`: the node's own range, and the tunnel's routes to the other nodes' ranges |
| `awk '/ mtu /{print $1}'` | prints the prefix of each route that carries an `mtu`: only the tunnel's routes do |
| `ip route del $r dev cilium_host` | removes that route |
| `ip route replace` | adds the route, or changes it if it exists |

```bash on:cp
kubectl exec a -- ping -c 2 $(kubectl get pod b -o jsonpath='{.status.podIP}')
kubectl exec a -- traceroute -n $(kubectl get pod b -o jsonpath='{.status.podIP}')
```

```text
PING 10.42.2.68 (10.42.2.68): 56 data bytes
64 bytes from 10.42.2.68: seq=0 ttl=59 time=0.503 ms
64 bytes from 10.42.2.68: seq=1 ttl=59 time=0.214 ms

--- 10.42.2.68 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.214/0.358/0.503 ms
```

```text
traceroute to 10.42.2.68 (10.42.2.68), 30 hops max, 46 byte packets
 1  *  *  *
 2  192.168.1.1  0.076 ms  0.010 ms  0.008 ms
 3  10.0.1.1  0.176 ms  0.010 ms  0.041 ms
 4  10.0.2.0  0.009 ms  0.009 ms  0.007 ms
 5  *  *  *
 6  10.42.2.68  0.010 ms  0.009 ms  0.009 ms
```

### What happened

The ping works, and the traceroute shows the leaves and the spine as hops: the fabric now routes
pod addresses. cp needs the route as well, because CoreDNS and Hubble Relay run as pods there.

<details class="deeper"><summary>Going deeper: these hand-made routes in production</summary>

- **They don't survive a restart.** `ip route replace` changes the running kernel's table only. A
  reboot of the node, or here a restart of its container, starts without them, and pod traffic to
  other racks fails again until someone adds them. A real node gets the route from configuration
  that is applied at boot (its network configuration files), or doesn't need a specific one at all.
- **The usual production answers.** Most often the node's default route already points at its
  leaf, so every pod range of another rack follows it, and no extra route is needed: these lab
  nodes only have routes for the lab's prefixes. Or the node learns routes from the leaf by BGP,
  but Cilium's BGP control plane doesn't help there: its documentation says it "does not program
  the datapath"; it announces, and leaves the node's own routing table alone.
- **Why the tunnel's routes stayed.** The agent added the `/24`s with an `mtu` through
  `cilium_host` in tunnel mode and didn't remove them when the release switched to native routing,
  so they still won over the new `/16` until you deleted them. On a cluster built in native mode
  from the start, they are never there.

</details>

```quiz
question: "Why doesn't the 10.42.0.0/16 route on w1 send cp's pods' traffic through leaf1?"
choices:
  - text: "The /24 to cp's range is a longer prefix, so it wins"
    correct: true
    why: "Routing picks the most specific match."
  - text: "Cilium removes the /16"
    why: "It leaves the node's own routes alone."
  - text: "leaf1 sends it back"
    why: "It never gets there; the /24 decides on w1."
```

## Part 5 — A LoadBalancer address into the fabric

**Why.** client should reach web at a fixed address that isn't any node's, announced by BGP.

```show
title: 198.51.100.10 for web
text: Cilium's load-balancer IPAM gives the address; BGP announces it.
simulate:
  - caption: "You create a pool 198.51.100.0/24 and web-lb, a LoadBalancer Service asking for 198.51.100.10."
    ports:
      cp:eth1: {text: "198.51.100.10", tone: info}
  - caption: "Every node announces 198.51.100.10/32 to its leaf; the leaves accept /32s in the pool."
    send:
      - {path: [w1, leaf1, spine1], label: "/32", color: "#1c7ed6"}
      - {path: [w2, leaf2, spine1], label: "/32", color: "#1c7ed6"}
  - caption: "client's request goes to a node that announced it, and that node's program on eth1 sends it to a web pod."
    send:
      - {path: [client, leaf2, w2], label: "GET 198.51.100.10", color: "#2f9e44"}
```

**Predict.** Which nodes will announce the address: only w2, where the web pods run, or all three?

**Task 5.** Let the leaves accept the pool's `/32`s, on leaf1 and leaf2:

```bash on:leaf1
configure terminal
ip prefix-list K8S-IN seq 20 permit 198.51.100.0/24 ge 32
end
```

Then create the pool, the Service and its advertisement:

```bash on:cp
cat /root/k8s/web-lb.yaml
kubectl apply -f /root/k8s/web-lb.yaml
kubectl get svc web-lb
cilium bgp routes advertised ipv4 unicast
```

```bash on:client
curl -s http://198.51.100.10/
```

```text
NAME     TYPE           CLUSTER-IP      EXTERNAL-IP     PORT(S)        AGE
web-lb   LoadBalancer   10.43.154.136   198.51.100.10   80:32720/TCP   12s
```

```text
Node   VRouter   Peer          Prefix             NextHop        Age      Attrs
cp     64512     192.168.1.1   10.42.0.0/24       192.168.1.10   13m29s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.10}]   
       64512     192.168.1.1   198.51.100.10/32   192.168.1.10   14s      [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.10}]   
w1     64512     192.168.1.1   10.42.3.0/24       192.168.1.11   13m29s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.11}]   
       64512     192.168.1.1   198.51.100.10/32   192.168.1.11   14s      [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.11}]   
w2     64512     192.168.2.1   10.42.2.0/24       192.168.2.12   13m29s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.2.12}]   
       64512     192.168.2.1   198.51.100.10/32   192.168.2.12   14s      [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.2.12}]   
```

```text
web-7749448cdd-zfzmd
```

### What happened

web-lb got `198.51.100.10` as its external address, and every selected node announced it as a
`/32`. client reached a web pod through it.

```quiz
question: "Why must the leaves' prefix list add 198.51.100.0/24 ge 32?"
choices:
  - text: "The route map lets in only what the prefix list matches, and seq 10 matches only /24s in 10.42.0.0/16"
    correct: true
    why: "Without seq 20, the leaves drop the /32 the nodes announce."
  - text: "FRR doesn't accept /32 routes by default"
    why: "It does; this lab's own filter is what drops them."
  - text: "Cilium announces the whole /24 pool"
    why: "It announces the Service's address as a /32."
```

## Part 6 — Only where the backends are: `externalTrafficPolicy: Local`

**Why.** In Part 5 every node announced `198.51.100.10/32`, also cp and w1, which have no web pod.
A request that reaches w1 then crosses to w2 again. With `externalTrafficPolicy: Local` a node
sends outside traffic only to its own pods, so Cilium's BGP control plane, in its documentation's
words, "stops advertisement when there's no local endpoint": the fabric then sends the traffic
straight to the nodes that can serve it.

**How.** `cilium bgp routes available ipv4 unicast` prints each node's own BGP table, the routes
it could announce; `cilium bgp routes advertised ipv4 unicast` prints what it sends to each peer.
On leaf1, `show bgp ipv4 unicast 198.51.100.10/32` lists every path the leaf has for the address,
each with the peer it came from.

```show
title: The /32 from w2 only
text: externalTrafficPolicy Local - only a node with a web pod announces the address.
simulate:
  - caption: "Before: cp, w1 and w2 all announce 198.51.100.10/32; leaf1 has it from cp and from w1."
    send:
      - {path: [cp, leaf1], label: "/32", color: "#1c7ed6"}
      - {path: [w1, leaf1], label: "/32", color: "#1c7ed6"}
      - {path: [w2, leaf2, spine1], label: "/32", color: "#1c7ed6"}
  - caption: "After the patch, cp and w1 withdraw it: they have no web pod. leaf1 keeps only the path through spine1, toward w2."
    send:
      - {path: [w2, leaf2, spine1, leaf1], label: "/32 from w2", color: "#2f9e44"}
    ports:
      leaf1:eth2: {text: "withdrawn", tone: warn}
      leaf1:eth3: {text: "withdrawn", tone: warn}
```

**Predict.** After the change, which paths will leaf1 have for `198.51.100.10/32`, and will client
still reach web?

**Task 6.** Read the routes and leaf1's paths as they are, set web-lb's `externalTrafficPolicy`
to `Local`, and read them again.

```bash on:cp
cilium bgp routes available ipv4 unicast
cilium bgp routes advertised ipv4 unicast
```

```bash on:leaf1
show bgp ipv4 unicast 198.51.100.10/32
```

```text
Node   VRouter   Prefix             NextHop   Age      Attrs
cp     64512     10.42.0.0/24       0.0.0.0   10m37s   [{Origin: i} {Nexthop: 0.0.0.0}]
       64512     198.51.100.10/32   0.0.0.0   3m50s    [{Origin: i} {Nexthop: 0.0.0.0}]
w1     64512     10.42.2.0/24       0.0.0.0   10m37s   [{Origin: i} {Nexthop: 0.0.0.0}]
       64512     198.51.100.10/32   0.0.0.0   3m50s    [{Origin: i} {Nexthop: 0.0.0.0}]
w2     64512     10.42.4.0/24       0.0.0.0   10m37s   [{Origin: i} {Nexthop: 0.0.0.0}]
       64512     198.51.100.10/32   0.0.0.0   3m49s    [{Origin: i} {Nexthop: 0.0.0.0}]
```

```text
Node   VRouter   Peer          Prefix             NextHop        Age      Attrs
cp     64512     192.168.1.1   10.42.0.0/24       192.168.1.10   10m53s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.10}]
       64512     192.168.1.1   198.51.100.10/32   192.168.1.10   4m6s     [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.10}]
w1     64512     192.168.1.1   10.42.2.0/24       192.168.1.11   10m53s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.11}]
       64512     192.168.1.1   198.51.100.10/32   192.168.1.11   4m6s     [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.11}]
w2     64512     192.168.2.1   10.42.4.0/24       192.168.2.12   10m53s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.2.12}]
       64512     192.168.2.1   198.51.100.10/32   192.168.2.12   4m5s     [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.2.12}]
```

```text
BGP routing table entry for 198.51.100.10/32, version 10
Paths: (2 available, best #1, table default)
  Advertised to peers:
  192.168.1.10 192.168.1.11 10.0.1.1
  64512
    192.168.1.10 from 192.168.1.10 (192.168.1.10)
      Origin IGP, valid, external, multipath, best (Router ID)
      Last update: Sat Dec 26 11:34:09 2026
  64512
    192.168.1.11 from 192.168.1.11 (192.168.1.11)
      Origin IGP, valid, external, multipath
      Last update: Sat Dec 26 11:34:09 2026
```

Now the change:

```bash on:cp
kubectl patch svc web-lb -p '{"spec":{"externalTrafficPolicy":"Local"}}'
cilium bgp routes advertised ipv4 unicast
```

`kubectl patch -p` changes only the fields in the JavaScript Object Notation (JSON) it is given.

```bash on:leaf1
show bgp ipv4 unicast 198.51.100.10/32
```

```bash on:client
curl -s http://198.51.100.10/
```

```text
Node   VRouter   Peer          Prefix             NextHop        Age      Attrs
cp     64512     192.168.1.1   10.42.0.0/24       192.168.1.10   11m55s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.10}]
w1     64512     192.168.1.1   10.42.2.0/24       192.168.1.11   11m55s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.1.11}]
w2     64512     192.168.2.1   10.42.4.0/24       192.168.2.12   11m55s   [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.2.12}]
       64512     192.168.2.1   198.51.100.10/32   192.168.2.12   5m7s     [{Origin: i} {AsPath: 64512} {Nexthop: 192.168.2.12}]
```

```text
BGP routing table entry for 198.51.100.10/32, version 13
Paths: (1 available, best #1, table default)
  Advertised to peers:
  192.168.1.10 192.168.1.11 10.0.1.1
  65001 65102 64512
    10.0.1.1 from 10.0.1.1 (10.255.0.1)
      Origin IGP, valid, external, best (First path received)
      Last update: Sat Dec 26 11:38:36 2026
```

```text
web-7749448cdd-j7lpt
```

### What happened

Before the change, every node had `198.51.100.10/32` in its own table (`available`) and sent it to
its leaf (`advertised`), and leaf1 had two paths, from cp and from w1, both `multipath`: leaf1 split
client traffic for the address between two nodes that have no web pod. After the patch, cp and w1
withdrew it; only w2, where both web pods run, still advertises it. leaf1 now has a single path,
`65001 65102 64512` through spine1 (`10.0.1.1`): toward leaf2 and w2. client still reaches a web
pod.

```quiz
question: "web's pods move from w2 to w1. With externalTrafficPolicy Local, what does the fabric do?"
choices:
  - text: "w2 withdraws the /32 and w1 announces it: the leaves follow the pods"
    correct: true
    why: "Each node announces the address only while it has a local endpoint for it."
  - text: "Nothing changes until someone edits the advertisement"
    why: "The advertisement selects the Service; which nodes announce follows the endpoints."
  - text: "All nodes announce it again"
    why: "That is externalTrafficPolicy Cluster's behavior."
```

## Summary

- In a tunnel the fabric sees only node addresses, whether the format is VXLAN or Geneve, and the header carries the sender's identity.
- Native routing sends the pod's own packet, so every hop needs a route to the pod range. One hop without it is enough to lose the traffic.
- Cilium can add direct routes between nodes that share a layer 2 network. Between racks the next hop is a router, so that doesn't help.
- Each node announced its own pod range to its leaf over BGP, and the leaves accepted only the prefixes their filter allows.
- The speaker announces, but it doesn't install routes on the node. You removed the tunnel's old routes and gave each node a route to its leaf.
- A LoadBalancer address takes two jobs: address management assigns it, and BGP makes the fabric send traffic to it.
- With the Local traffic policy, only nodes that have a backend announce the address, so the fabric sends traffic straight to them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Tunnel mode | Pod packets travel between nodes inside packets that carry node addresses | Concepts for this lab |
| Geneve | A tunnel format whose header can carry options of variable length | Concepts for this lab |
| Native routing | Pod packets leave the node as they are, and routing tables decide the path | Concepts for this lab |
| PodCIDR | The pod range that belongs to one node | Scenario |
| BGP control plane | The BGP speaker in Cilium's agent, set up with Kubernetes resources | Concepts for this lab |
| Graceful restart | The leaf keeps a node's routes for a set time while the agent comes back | Concepts for this lab |
| Load-balancer IPAM | Giving LoadBalancer Services an address from a pool | Concepts for this lab |
| L2 announcements | One node answering ARP for a Service's address on its own network | Concepts for this lab |
| Prefix list | The leaf's filter for which announced ranges it accepts | Part 3 — Cilium's BGP speaker to the leaves |
| Local traffic policy | Outside traffic goes only to a node's own pods, so only nodes with a backend announce | Part 6 — Only where the backends are: externalTrafficPolicy: Local |

## Verify

```console
labctl check cilium-fabric-routing
```

## Security lens

- Every node can announce routes to its leaf. Notice it: `show bgp ipv4 unicast neighbors <node>
  received-routes` needs soft reconfiguration; `show bgp ipv4 unicast` shows what got in. Stop it:
  the prefix list and `maximum-prefix`, as here.
- Pod traffic on the fabric is now plain, with pod addresses: any device between the racks can read
  it (the `encryption` lab).

## Further consideration

1. With the tunnel, the receiver learned the sender's identity from the tunnel header. How does w2
   know who sent a natively routed packet?
2. What would happen to pod traffic if leaf2's session with w2 went down, and how fast?

## Reference

- [Cilium 1.20: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): tunnel mode by default, VXLAN UDP 8472 and Geneve 6081, 50 bytes for VXLAN, the identity in the tunnel; native routing, `ipv4-native-routing-cidr`, "capable of routing PodCIDRs", `auto-direct-node-routes` on one layer 2 network (Concepts, Parts 1–2)
- [Cilium 1.20: system requirements](https://docs.cilium.io/en/v1.20/operations/system_requirements/): the ports, among them 4240 for the health checks (Concepts, Part 1)
- [Cilium 1.20: BGP control plane](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane/): "does not program the datapath" (Concepts, Part 3); [configuration](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/): `CiliumBGPClusterConfig`, `CiliumBGPPeerConfig`, `CiliumBGPAdvertisement`, `PodCIDR` and `Service` advertisements, no `localPort` (Concepts, Parts 3, 5); [operation](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/): `cilium bgp peers`, `cilium bgp routes` (Part 3)
- [Cilium 1.20: BGP control plane configuration](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/): `CiliumBGPNodeConfigOverride` (`routerID`, `localPort`, `peers[].localAddress`, named after the node), `gracefulRestart.enabled` and `restartTimeSeconds` (120 s default), `authSecretRef` with key `password` (TCP MD5, RFC 2385), `bgpControlPlane.secretNamespace.name`; with `externalTrafficPolicy: Local` the agent "stops advertisement when there's no local endpoint" (Part 3 fold, Part 6); [operation](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/): `cilium bgp routes available` and `advertised` (Part 6)
- [RFC 2385, TCP MD5 signature option](https://www.rfc-editor.org/rfc/rfc2385.html): the session password (Part 3 fold)
- [Cilium 1.20: L2 announcements](https://docs.cilium.io/en/v1.20/network/l2-announcements/): ARP replies for a Service address from one node (Concepts)
- [Cilium 1.20: LB IPAM](https://docs.cilium.io/en/v1.20/network/lb-ipam/): `CiliumLoadBalancerIPPool` blocks, "always enabled but dormant", `lbipam.cilium.io/ips` (Concepts, Part 5)
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): `routingMode`, `tunnelProtocol`, `autoDirectNodeRoutes`, `bgpControlPlane.enabled` (Parts 1–2)
- [RFC 8926, Geneve](https://www.rfc-editor.org/rfc/rfc8926.html): the header and its options (Concepts)
- [RFC 7348, VXLAN](https://www.rfc-editor.org/rfc/rfc7348.html): the header (Concepts)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): peer groups, `route-map … in`, `maximum-prefix` (Part 3); [filtering](https://docs.frrouting.org/en/latest/filter.html): prefix lists with `ge` and `le` (Part 3)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route replace` (Part 4)
- [RFC 8926 §1](https://www.rfc-editor.org/rfc/rfc8926.html#section-1): why a fixed 24-bit field isn't enough for metadata (Concepts)
- [Cilium 1.20: BGP control plane operation guide](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/): the session lost when the agent stops, graceful restart and its cost when a node dies (Concepts)
