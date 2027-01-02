# host-gw: routes instead of a tunnel

## Introduction

**What host-gw is.** flannel gives every node of a cluster a subnet of pod addresses, and its backend decides how pod packets travel between the nodes; `cni-flannel-backends-vxlan` tells where flannel came from and why it started as an overlay. The `host-gw` backend is the other extreme: no tunnel and no extra header, only one plain route on every node for each other node's pod subnet, with that node itself as the gateway.

**Why flannel didn't start here.** flannel's documentation says host-gw typically can't be used in cloud environments. The same limit was there at flannel's start: its 2014 announcement says that on cloud providers other than Google's a host couldn't get a subnet of its own, which is why flannel began as an overlay ([Yakubovich, "Introducing flannel", 2014](https://web.archive.org/web/2014id_/https://coreos.com/blog/introducing-rudder/)).

**Where this lab fits.** This is the second of four labs in the `cni-flannel-backends` series of the Container Network Interface (CNI) module. It takes the cluster from `cni-flannel-backends-vxlan` and switches it to host-gw; `cni-flannel-backends-wireguard` then switches it to an encrypted tunnel and compares all three backends.

## Before you start

- `cni-flannel-backends-vxlan`: the cluster runs flannel's `vxlan` backend and one `hop` pod on every node. You know what flannel publishes for each node and why pods on the overlay may only send smaller packets.
- Static routes: a prefix, a next hop, and the most specific route winning.

## Scenario

The overlay works, but every packet carries 50 bytes it doesn't need between n1 and n2, which share a Local Area Network (LAN). flannel's `host-gw` backend sends pod packets as they are, with plain routes. In this lab you switch the cluster to it, capture what it puts on the wire, and find out what happens to n3, one router away. Then you make n3 work without going back to a tunnel, and see what that costs.

| Node | Role | Address | Pods |
|---|---|---|---|
| `r1` | router, running FRRouting (FRR) | `br0` `192.168.10.1/24` (n1, n2); eth3 `192.168.20.1/24` (n3) | — |
| `n1` | k3s server; `kubectl` | eth1 `192.168.10.10/24` | `10.42.0.0/24` |
| `n2` | k3s agent, n1's LAN | eth1 `192.168.10.11/24` | `10.42.1.0/24` |
| `n3` | k3s agent, across r1 | eth1 `192.168.20.13/24` | `10.42.2.0/24` |

The nodes send anything in `10.0.0.0/8` that no other route covers to r1. The helpers `hop-ip <node>` and `podns hop` from the last lab are still there.

## Concepts for this lab

### The host-gw backend: the next node is the gateway

host-gw makes no device and adds no header. For each other node it adds one route: that node's pod `/24`, via that node's own address, out of the node's interface. On n1 for n2 that is `10.42.1.0/24 via 192.168.10.11 dev eth1`. A pod packet to n2's pod leaves n1's eth1 with its pod addresses, addressed (at the Ethernet layer) to n2's media access control (MAC) address, and n2 routes it to its `cni0`.

It is the simplest thing that can work: every node is a router for its own pods, and every other node has a static route to it.

**The catch is in the word "via".** A route's gateway must be an address the node can reach directly, on one of its own links: the kernel sends the frame to the gateway's MAC address, which it finds with Address Resolution Protocol (ARP) on that link. n3's address, `192.168.20.13`, is not on n1's LAN. So the route flannel wants on n1, `10.42.2.0/24 via 192.168.20.13 dev eth1`, is one the kernel refuses to install.

flannel's documentation says host-gw "Requires direct layer2 connectivity between hosts running flannel", and k3s's says the same about all nodes in the cluster.

**What it costs.** Nothing per packet: the pod's Maximum Transmission Unit (MTU) is the link's MTU. What it asks of the network is that every node be on one LAN, or that the routers between the LANs know every node's pod subnet.

**Who it is for.** flannel's own advice puts the trade-off in one line: Virtual eXtensible Local Area Network (VXLAN) is the recommended choice, and host-gw is "recommended for more experienced users who want the performance improvement and whose infrastructure support it", adding that it typically can't be used in cloud environments ([flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md)). host-gw fits where the nodes themselves can deliver each other's pod addresses, as nodes on one LAN can.

### Changing the backend of a running cluster

The backend is one line in n1's k3s configuration file, read when k3s starts. Switching it takes four steps, and the order matters:

1. **On n1, write the new backend** in `/etc/rancher/k3s/config.yaml` and **restart k3s** there, so the server's setting changes first.
2. **Restart k3s on n2 and n3**, so their flannel reads the new backend from the server and builds it.
3. **On every node, after its restart, remove the old backend's leftovers.** flannel builds the new backend's objects when it starts; it doesn't tear down the old one's. A `flannel.1` device left behind keeps its routes, and they would quietly carry traffic the new backend can't. `ip link del flannel.1` removes the device and every route through it. Do it after the restart, not before: while the old vxlan backend still runs, it can make `flannel.1` again, with the same MAC address it published in its annotation.
4. **Make the pods again.** A running pod keeps the MTU it was given when its sandbox was made: the flannel Container Network Interface (CNI) plugin reads `FLANNEL_MTU` only at `ADD`. `kubectl rollout restart ds/hop` replaces each hop pod with a new one.

`pyite-k3s restart`, a small script on each node, stops k3s and starts it again with the node's own command line (read it with `cat /usr/local/bin/pyite-k3s`). The pods keep running while k3s is down: their containers belong to containerd's per-container shims, which k3s doesn't stop.

## Part 1 — Plain routes on one LAN

**Why.** On one LAN, the tunnel is extra work: both nodes could hand each other the pod packets directly, like any two routers on a shared segment.

**How.** Switch the cluster to host-gw as in Concepts, then read the routes flannel added and capture a pod packet between n1 and n2.

```show
title: A pod on n1 pings a pod on n2, with host-gw
text: Step through the route lookup on n1 and what crosses r1's bridge.
start:
  ports:
    n1:eth1: {text: "192.168.10.10", tone: info}
    n2:eth1: {text: "192.168.10.11", tone: info}
simulate:
  - caption: "n1's hop pod sends to n2's hop pod, 10.42.1.x. n1's route 10.42.1.0/24 via 192.168.10.11 dev eth1 matches: the gateway is n2 itself, on n1's own LAN."
  - caption: "n1 looks up n2's MAC with ARP on eth1 and sends the pod packet unchanged, pod address to pod address, in a frame to n2's MAC. r1's bridge only switches it."
    send:
      - {from: n1, to: r1, label: "ICMP 10.42.0.x → 10.42.1.x", color: "#e8590c"}
      - {from: r1, to: n2, label: "ICMP 10.42.0.x → 10.42.1.x", color: "#e8590c", at: 0.7}
  - caption: "n2 receives a packet for one of its own pods and routes it to cni0. The reply takes n2's route for 10.42.0.0/24 via 192.168.10.10 back the same way."
    send:
      - {path: [n2, r1, n1], label: "reply", color: "#c2255c"}
```

**Predict.** After the switch, what MTU will a new hop pod get, and what will `tcpdump -e` show as the frame length of the largest ping that fits it?

**Task 1.** Switch the cluster to the `host-gw` backend, and make the hop pods again so they get its MTU. First on n1:

```bash on:n1
echo "flannel-backend: host-gw" > /etc/rancher/k3s/config.yaml
pyite-k3s restart
ip link del flannel.1
until kubectl get nodes >/dev/null 2>&1; do sleep 2; done
```

The `until` loop waits until the application programming interface (API) server answers again. Then on n2, and the same on n3:

```bash on:n2
pyite-k3s restart
ip link del flannel.1
```

```bash on:n3
pyite-k3s restart
ip link del flannel.1
```

Last, on n1, once all three nodes show `Ready` again, replace the hop pods:

```bash on:n1
kubectl get nodes
kubectl rollout restart ds/hop && kubectl rollout status ds/hop --timeout=120s
```

**Observe.** Every node's annotation now says `host-gw`, `flannel.1` is gone, and the pods have a new MTU:

```text
NODE   BACKEND
n1     host-gw
n2     host-gw
n3     host-gw
FLANNEL_NETWORK=10.42.0.0/16
FLANNEL_SUBNET=10.42.0.1/24
FLANNEL_MTU=1500
FLANNEL_IPMASQ=true
2: eth0@if7: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000\    link/ether 8e:38:45:1f:06:33 brd …
```

n1's routes to the other pods:

```text
10.42.0.0/24 dev cni0 proto kernel scope link src 10.42.0.1 
10.42.1.0/24 via 192.168.10.11 dev eth1 
```

**Task 2.** Capture two of the largest pings that fit, from n1's hop to n2's hop, into `/root/hostgw.pcap` on n1.

```bash on:n1
timeout 20 tcpdump -ni eth1 -c 4 -w /root/hostgw.pcap icmp &
sleep 1
nsenter --net=$(podns hop) ping -M do -s 1472 -c 2 -W 2 $(hop-ip n2)
wait
tcpdump -enr /root/hostgw.pcap
```

The filter is now `icmp`: with host-gw the ping itself is on the wire. 1472 bytes of payload plus 8 of Internet Control Message Protocol (ICMP) and 20 of Internet Protocol (IP) is a 1500-byte packet.

**Observe.** From one run:

```text
reading from file /root/hostgw.pcap, link-type EN10MB (Ethernet), snapshot length 262144
01:23:24.967739 aa:c1:ab:22:02:a2 > aa:c1:ab:fd:ae:6a, ethertype IPv4 (0x0800), length 1514: 10.42.0.4 > 10.42.1.3: ICMP echo request, id 17317, seq 1, length 1480
01:23:24.968320 aa:c1:ab:fd:ae:6a > aa:c1:ab:22:02:a2, ethertype IPv4 (0x0800), length 1514: 10.42.1.3 > 10.42.0.4: ICMP echo reply, id 17317, seq 1, length 1480
01:23:25.981862 aa:c1:ab:22:02:a2 > aa:c1:ab:fd:ae:6a, ethertype IPv4 (0x0800), length 1514: 10.42.0.4 > 10.42.1.3: ICMP echo request, id 17317, seq 2, length 1480
01:23:25.982284 aa:c1:ab:fd:ae:6a > aa:c1:ab:22:02:a2, ethertype IPv4 (0x0800), length 1514: 10.42.1.3 > 10.42.0.4: ICMP echo reply, id 17317, seq 2, length 1480
```

The frame is 1514 bytes again, the link's full size, but this time all of it except the Ethernet header is the pod's own packet: pod address to pod address, in a frame from n1's MAC to n2's.

**What happened.** With host-gw, n1 and n2 treat each other as the gateway to each other's pods, and the LAN between them carries pod packets as they are. The pods got the full 1500 bytes, 50 more than on vxlan, and n1 and n2 no longer wrap or unwrap anything. That is the "performance improvement" flannel's documentation offers host-gw for. You gave something up too: anything on the LAN that captures traffic, or filters it, now sees pod addresses, so the LAN's own rules have to allow `10.42.0.0/16`.

```quiz
question: "On host-gw, n1's route to n2's pods is `10.42.1.0/24 via 192.168.10.11 dev eth1`. Which destination MAC does the frame carrying a pod packet to n2's pod have?"
choices:
  - text: "The MAC of n2's hop pod's eth0"
    why: "That interface is inside n2, behind n2's cni0; n1 can't see it. n1 sends to the gateway of its route."
  - text: "n2's eth1 MAC, the route's gateway 192.168.10.11"
    correct: true
    why: "A route via a gateway sends the frame to the gateway's MAC, found with ARP; n2 then routes the packet to its pod."
  - text: "r1's br0 MAC, the LAN's router"
    why: "r1 would be the next hop only for a route via 192.168.10.1; here r1's bridge just switches the frame between n1 and n2."
```

## Part 2 — Across the router

**Why.** n3 is a node of the same cluster, one router away. With host-gw, flannel on n1 wants a route to n3's pods via n3's address. You saw in Concepts why the kernel won't take it. Now see what that looks like, and what it takes to fix without a tunnel.

**How.** Look for the route on n1, then in k3s's log, where flannel writes its errors, then follow one ping with `traceroute`.

```text
E1226 01:19:54.561338    3450 route_network.go:168] Error adding route to {Ifindex: 39689 Dst: 10.42.2.0/24 … Gw: 192.168.20.13 …}: network is unreachable
```

`ip route show 10.42.2.0/24` printed nothing: n1 has no route to n3's pods. flannel tried to add one, via n3's address out of eth1, and the kernel answered `network is unreachable`, its error for a gateway that isn't on any of the node's own networks. flannel logs it and carries on; nothing else on the node shows it.

```text
traceroute to 10.42.2.3 (10.42.2.3), 3 hops max, 60 byte packets
 1  10.42.0.1  0.867 ms
 2  *
 3  *
```

`traceroute -n` prints numbers, not names; `-q1` sends one probe per hop, `-w1` waits one second for each answer, and `-m3` stops after three hops.

```show
title: host-gw across r1, and the fix on the router
text: Step through a ping from n1's hop pod to n3's, before and after r1 learns the pod routes.
start:
  ports:
    n1:eth1: {text: "no route to n3 pods", tone: warn}
    r1:eth3: {text: "192.168.20.1", tone: info}
simulate:
  - caption: "flannel on n1 tried to add 10.42.2.0/24 via 192.168.20.13 dev eth1. The kernel refused it: 192.168.20.13 is not on eth1's LAN, so there is no MAC to send to."
  - caption: "With no route of its own for 10.42.2.0/24, n1 uses its route for 10.0.0.0/8 and sends the pod packet to r1, as it is."
    send:
      - {from: n1, to: r1, label: "ICMP → 10.42.2.x", color: "#e8590c", drop: "r1: no route"}
  - caption: "r1 knows its two LANs and nothing else: no route for 10.42.2.0/24, and none back to the pod's own address either. It drops the packet, and can't even send the pod an ICMP error to say why."
  - caption: "The fix without a tunnel: tell r1 which node holds which pod /24. Now r1 forwards the packet to n3, and n3, which has the same trouble, sends its reply to r1 too."
    ports: {r1:eth3: {text: "3 pod routes", tone: ok}}
    send:
      - {path: [n1, r1, n3], label: "ICMP → 10.42.2.x", color: "#e8590c"}
      - {path: [n3, r1, n1], label: "reply", color: "#c2255c", at: 1.6}
```

**Predict.** If r1 learns a route for each node's pod `/24`, which paths change: n1 to n3, n1 to n2, or both?

**Task 3.** Keep host-gw. Make n1's and n2's hop pods reach n3's by giving r1 static routes to the three pod subnets, each via its node's address. Add no routes on the nodes.

```on:r1
configure terminal
ip route 10.42.0.0/24 192.168.10.10
ip route 10.42.1.0/24 192.168.10.11
ip route 10.42.2.0/24 192.168.20.13
end
write memory
show ip route static
```

`ip route <prefix> <next hop>` is FRR's static route: packets for the prefix go to the next hop's address, which r1 can reach directly on one of its LANs. `write memory` saves it, so it survives a restart of r1's routing daemons.

**Observe.** The ping that failed now answers, and traceroute shows the extra hop through r1:

```text
PING 10.42.2.4 (10.42.2.4) 56(84) bytes of data.
64 bytes from 10.42.2.4: icmp_seq=1 ttl=61 time=0.392 ms
64 bytes from 10.42.2.4: icmp_seq=2 ttl=61 time=0.244 ms

--- 10.42.2.4 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1032ms
rtt min/avg/max/mdev = 0.244/0.318/0.392/0.074 ms
traceroute to 10.42.2.4 (10.42.2.4), 3 hops max, 60 byte packets
 1  10.42.0.1  1.092 ms
 2  192.168.10.1  1.916 ms
 3  192.168.20.13  2.412 ms
```

**What happened.** n1 still has no route of its own for n3's pods, and never will on host-gw: the packet rides n1's `10.0.0.0/8` route to r1, and r1's new static route sends it on. n1 to n2 didn't change: their own routes are more specific than anything through r1. You turned r1 into part of the pod network: a router that has to know every node's pod subnet.

Three static routes are fine for three nodes; for a hundred nodes that come and go, someone has to keep them in step, and that is what a routing protocol does. Calico, the next module's subject, has each node announce its own pod block to the network over the Border Gateway Protocol (BGP), so the routers learn them as nodes join.

```quiz
question: "flannel on n1 logged an error adding `10.42.2.0/24 via 192.168.20.13 dev eth1`. Why did the kernel refuse that route?"
choices:
  - text: "Because 10.42.2.0/24 overlaps the cluster's 10.42.0.0/16"
    why: "Routes for parts of a larger prefix are normal; n1's route to n2's /24 is inside the same /16 and was accepted."
  - text: "Because a gateway must be directly reachable on the route's interface, and 192.168.20.13 is not on eth1's LAN"
    correct: true
    why: "The kernel must find the gateway's MAC with ARP on eth1; an address behind a router has no MAC there."
  - text: "Because n3 wasn't Ready when flannel tried"
    why: "flannel adds the route from n3's lease whenever it sees it; the error is about where 192.168.20.13 is, and repeats every time flannel retries."
```

```quiz
question: "After Task 3, a fourth node joins on a new LAN behind r1. What must happen before host-gw pods reach it?"
choices:
  - text: "Nothing: flannel adds the routes on every node"
    why: "flannel's routes to a node across r1 fail the same way n3's did; only routes on r1 carry that traffic."
  - text: "r1 needs a route to the new node's pod /24, via the new node"
    correct: true
    why: "Each node's pods are reachable across r1 only through a route r1 knows; static routes have to be added for every node that joins."
  - text: "The pods must be made again"
    why: "Making pods again changes their MTU, not which routes r1 has."
```

## Summary

- You switched a running cluster's backend: the server's setting first, then a restart on every node, then the old backend's leftovers, then new pods.
- This backend makes no device and adds no header. Each node has a plain route to every other node's pods, via that node's own address.
- The pods get the link's full MTU, and pod addresses are visible on the LAN between the nodes.
- A route's gateway must be on one of the node's own links, so flannel's route to a node behind a router is refused by the kernel. Only flannel's log says so.
- You made the far node reachable by giving the router a route to each node's pod subnet. The nodes themselves got no new routes.
- Static routes on the router have to be kept in step with the nodes, and that is a job for a routing protocol.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| host-gw | flannel's backend that uses plain routes, with each node as the gateway to its own pods | The host-gw backend: the next node is the gateway |
| Gateway | The next hop of a route; the node must reach it directly on one of its own links | The host-gw backend: the next node is the gateway |
| Layer 2 connectivity | Being on the same LAN, so that one node can send a frame straight to another | The host-gw backend: the next node is the gateway |
| Leftovers | Devices and routes the old backend made, which flannel doesn't remove | Changing the backend of a running cluster |
| Pod subnet route | A route to one node's pod addresses, on the other nodes or on a router | Part 2 — Across the router |
| Static route | A route an administrator types in and has to keep up to date | Part 2 — Across the router |

## Verify

```console
$ labctl check cni-flannel-backends-host-gw
```

## Security lens

- With host-gw, pod addresses travel in the clear on the node LAN: any device on it can see them and, unless the nodes filter, send packets to pods directly. Filter what may arrive for `10.42.0.0/16` on each node (`iptables -S FORWARD`) or keep the node LAN to the nodes.
- A static route on r1 is a place pod traffic can be redirected: whoever can change r1's configuration can send a node's pod subnet anywhere. Keep router changes reviewed and logged (`show running-config` diffs, FRR's `write memory` history).
- Every node now accepts frames for other subnets from its neighbors and forwards them. A node that is also on another network becomes a path between the two: check `sysctl net.ipv4.ip_forward` and the FORWARD chain on every node.

## Further consideration

1. Instead of static routes, r1 could learn the pod subnets from the nodes over BGP. What would each node have to announce, and what would you want r1 to refuse?
2. flannel's `vxlan` backend with `DirectRouting` uses routes on the same LAN and tunnels otherwise. When is that mix better than host-gw plus routes on the router?

## Reference

- [flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): host-gw "Requires direct layer2 connectivity between hosts running flannel", and the recommendation for it (Concepts, Part 1); VXLAN recommended, host-gw for experienced users whose infrastructure supports it, typically not in the cloud (Introduction, Concepts).
- Eugene Yakubovich, ["Introducing flannel: An etcd backed overlay network for containers"](https://web.archive.org/web/2014id_/https://coreos.com/blog/introducing-rudder/), CoreOS blog, August 28, 2014 (archived): hosts on most clouds unable to get a subnet of their own, hence the overlay (Introduction).
- [k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options): `--flannel-backend=host-gw` and its layer 2 requirement; flannel options are set on server nodes (Concepts).
- [k3s: Configuration file](https://docs.k3s.io/installation/configuration#configuration-file): the configuration file read at start (Concepts, Part 1).
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): a route's `via` gateway and `dev` (Concepts, Part 2).
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): `ip route <prefix> <next hop>` (Part 2).
- [RFC 826: ARP](https://www.rfc-editor.org/rfc/rfc826.html): finding a gateway's hardware address on its own link (Concepts).
- [Calico: about networking](https://docs.tigera.io/calico/latest/networking/determine-best-networking): routing pod addresses with BGP instead of an overlay (Part 2).
