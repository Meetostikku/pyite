# Encapsulation modes: IP-in-IP, VXLAN, CrossSubnet and none

## Introduction

**Where this series is.** `calico-primer` tells Calico's story: each node routes for its own pods and shares their addresses with the Border Gateway Protocol (BGP). In `calico-fabric-install` you installed it with the default pool's envelope, IP-in-IP, which hides every pod packet inside a packet from one node to another.

**The problem this lab solves.** An envelope lets pods cross a fabric that knows only the nodes' addresses, but it isn't free. IP-in-IP is its own Internet Protocol (IP) protocol, number 4 (Request for Comments (RFC) 2003 §3.1), so a firewall that passes only ordinary traffic can drop it, and every envelope takes bytes from every packet, lowering the pods' Maximum Transmission Unit (MTU): 20 for IP-in-IP and 50 for Virtual Extensible Local Area Network (VXLAN) over IPv4 ([Calico: configure MTU](https://docs.tigera.io/calico/latest/networking/configuring/mtu)). Calico lets each IP pool choose its own envelope, or none, so you can weigh those costs pool by pool.

**Where the two envelopes came from.** Neither was written for containers: IP-in-IP (RFC 2003) began with Mobile IP in 1996, and VXLAN (RFC 7348) with data centers of virtual machines in 2014. `calico-primer`, "Going deeper: where the two envelopes came from", tells both stories.

**Where this lab fits.** This is the second of four labs in the `calico-fabric` series. It compares IP-in-IP, VXLAN, VXLAN only between subnets and no envelope at all on the same nodes, and ends with no encapsulation in the default pool. `calico-fabric-route-reflector` starts from there and changes how the nodes share their blocks over BGP, and `calico-fabric-bgp-tor` teaches the fabric the blocks so that pods need no envelope.

## Before you start

- `calico-fabric-install` installed Calico and started pods `a` (w1) and `b` (w2); this lab starts there.
- `platform-kubernetes-pod-network` takes the Virtual Extensible Local Area Network (VXLAN) header apart in detail.

This lab explains again everything it uses from those lessons. It assumes that you can read a routing table and a tcpdump line that shows one packet inside another, as in the last lab.

## Scenario

Calico runs on all three nodes and gives every pod its own Internet Protocol (IP) address. Pod `a` in
rack 1 reaches pod `b` in rack 2 through IP-in-IP tunnels. A firewall may drop IP protocol 4, and
every tunnel costs bytes on every packet. In this lab you add two more IP pools, one with VXLAN
everywhere and one with VXLAN only between subnets, and compare all three on the same nodes at once.
Last, you turn encapsulation off in the default pool and see what the fabric itself would have to learn.

| Node | Role | Address | Autonomous system (AS) |
|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | 65001 |
| `leaf1` | rack 1 leaf; bridge `br0` for cp (eth2), w1 (eth3), reg (eth4) | `192.168.1.1/24` br0, `10.0.1.0/31` eth1 | 65101 |
| `leaf2` | rack 2 leaf | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3, `10.0.2.0/31` eth1 | 65102 |
| `cp` | control plane, rack 1; pod `c` (Task 3) | `192.168.1.10/24` eth1 | 64512 (Calico) |
| `w1` | worker, rack 1; pods `a`, `va` (Task 1), `xa` (Task 2) | `192.168.1.11/24` eth1 | 64512 (Calico) |
| `w2` | worker, rack 2; pods `b`, `vb` (Task 1), `xb` (Task 2) | `192.168.2.12/24` eth1 | 64512 (Calico) |
| `reg` | lab registry | `192.168.1.5/24` eth1 | — |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — |

By the end the cluster has three pools, each cut into one `/26` block per node:

| Pool | Range | Encapsulation | Pods |
|---|---|---|---|
| `default-ipv4-ippool` | `10.42.0.0/16` | IP-in-IP, then none (Task 3) | `a`, `b`, `c` |
| `vxlan` (Task 1) | `10.44.0.0/16` | VXLAN, always | `va`, `vb` |
| `cross` (Task 2) | `10.45.0.0/16` | VXLAN only between subnets | `xa`, `xb` |

For example, from one run: w1's blocks were `10.42.190.64/26`, `10.44.190.64/26` and `10.45.190.64/26`,
w2's `10.42.80.192/26`, `10.44.80.192/26` and `10.45.80.192/26`, and cp's `10.42.242.64/26` and
`10.44.242.64/26`. In that run each node's blocks sat at the same place in every pool; yours differ.

## Concepts for this lab

**Encapsulation belongs to a pool, not to the cluster.** An IP pool is a range Calico hands out pod
addresses from. Each pool has two fields, `ipipMode` and `vxlanMode`, each `Always`, `CrossSubnet` or
`Never`, and at most one of them may be on in a pool: encapsulate all traffic, none, or only traffic
that crosses a subnet boundary.

A pod's packets follow the mode of the pool its address came from,
so pools with different modes run side by side.

| `ipipMode` | `vxlanMode` | Between nodes on one LAN | Between nodes in different subnets |
|---|---|---|---|
| `Always` | `Never` | IP-in-IP | IP-in-IP |
| `Never` | `Always` | VXLAN | VXLAN |
| `CrossSubnet` | `Never` | plain routing | IP-in-IP |
| `Never` | `CrossSubnet` | plain routing | VXLAN |
| `Never` | `Never` | plain routing | plain routing: the network must know the pod blocks |

**Choosing a pod's pool.** By default Calico assigns addresses from all available pools that select
the node. The pod annotation `cni.projectcalico.org/ipv4pools`, a list of pool names such as
`["vxlan"]`, overrides that, so every new pod in this lab names its pool.

**IP-in-IP** (Request for Comments (RFC) 2003) adds one outer IPv4 header with protocol number 4: 20
bytes. It carries IPv4 only. Routes to other nodes' blocks go through the device `tunl0`.

Its motivation section explains
why an outer header beat the older way of steering a packet, IP's loose source routing option:
source routing had unsolved security problems, routers forwarded packets carrying IP options
slowly, many nodes handled the option wrongly, and firewalls might drop it ([RFC 2003
§2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2)). An outer header is just an ordinary IP
packet to every router on the way.

**VXLAN** (RFC 7348) wraps the pod's whole Ethernet frame in a User Datagram Protocol (UDP) packet to
port 4789, behind an 8-byte VXLAN header with a 24-bit VXLAN Network Identifier (VNI). Each end of a
VXLAN tunnel is a VXLAN Tunnel Endpoint (VTEP). Calico's VTEP is the device `vxlan.calico`, one per
node, and the default VNI of Felix, Calico's agent on each node, is 4096.

The outer headers add 50 bytes, so on 1500-byte links VXLAN
routes get a Maximum Transmission Unit (MTU) of 1450, against IP-in-IP's 1480.

**Why VXLAN carries a whole Ethernet frame.** VXLAN was not designed for routed pods. RFC 7348 documents a protocol already deployed to stretch Layer 2 networks of virtual machines
across a routed data center: its problem statement names switch tables filling with VM Media Access
Control (MAC) addresses, the limit of 4094 virtual LANs (VLANs), and links left idle by the Spanning
Tree Protocol ([RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)).

The inner Ethernet
header is the price Calico pays for reusing it. Calico's overlay guide calls VXLAN's per-packet
overhead slightly higher than IP-in-IP's and says the difference is not something you would
typically notice unless workloads are very network intensive ([Calico: overlay
networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip)).

**Who writes the routes.** Felix writes the routes for VXLAN and
IP-in-IP pools itself, stamped `proto 80`. For a pool with no encapsulation, BIRD, the BIRD Internet
Routing Daemon, learns the other nodes' blocks over the Border Gateway Protocol (BGP) and writes them
as `proto bird`.

<details class="deeper"><summary>Going deeper: how Felix programs a VXLAN peer</summary>

**The VXLAN tunnel address.** Each node's `vxlan.calico` has one address, `ipv4VXLANTunnelAddr` in
the node object, taken from a VXLAN-enabled pool. So every node takes a block of the first VXLAN
pool, even with no pod in it, and every later VXLAN pool reuses that address.

**The VXLAN device's MAC address.** A node object can also carry `vxlanTunnelMACAddr`, the Media Access Control (MAC) address of its `vxlan.calico`. In this lab the field isn't set, and then Felix works the address out from the node's name, the same way on every node ([Calico v3.33.1 source: `vxlan_resolver.go`](https://github.com/projectcalico/calico/blob/v3.33.1/felix/calc/vxlan_resolver.go)).

From the other nodes' tunnel addresses, MAC addresses and node addresses Felix programs a route, a neighbor entry and a forwarding entry per peer, all from Calico's own data. That is why a cluster with only VXLAN pools needs no BGP at all, as Calico's overlay documentation notes.

</details>

**CrossSubnet** decides per destination node: if the other node's address is in a different subnet
from this node's, encapsulate; if it is on the same LAN, route plainly. The subnet comes from the
node's address with its prefix length, which Calico stores in the node object (`192.168.1.10/24` for
cp).

Calico recommends CrossSubnet to keep the overhead down where it can, and its guide names
cloud cases where it performs better, such as Amazon Web Services (AWS) deployments across
availability zones and Azure virtual networks ([Calico: overlay
networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip)).

**No encapsulation** means a pod packet leaves the node exactly as the pod sent it, with the pod's
own address as its source and the other pod's as its destination. A node on the same LAN can take it
directly. Anything beyond a router only works if that router has a route to the destination block.

This is the mode Calico itself recommends in general: its guide says running without an overlay
gives the highest performance and the simplest network, and says that using encapsulation
selectively can be useful ([Calico: overlay
networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip)).

<details class="deeper"><summary>Going deeper: the VXLAN header and its outer UDP packet</summary>

| Field | Size | Value |
|---|---|---|
| Flags | 8 bits | `0x08`: the I flag, "the VNI is valid" |
| Reserved | 24 bits | 0 |
| VNI | 24 bits | 4096, Felix's default `vxlanVNI` |
| Reserved | 8 bits | 0 |

RFC 7348 §5 asks the sender to set the outer UDP source port from a hash of the inner packet, so different pod flows between the same two nodes spread over equal-cost paths.

The destination port is the Internet Assigned Numbers Authority (IANA) port 4789, Felix's default `vxlanPort`. The RFC also says why the port should be a setting at all: some early VXLAN implementations used other destination ports, so for interoperability it should be configurable (RFC 7348 §5).

Because the VNI and the port are Felix settings, not pool settings, every VXLAN pool on a node shares the one `vxlan.calico` device. Switching an existing pool's mode can break connections that are open at the moment of the switch, as Calico's documentation warns; adding a new pool next to it, as Tasks 1 and 2 do, leaves the running pods alone.

</details>

## Part 1 — VXLAN next to IP-in-IP

**Why.** IP-in-IP is small, but it is its own IP protocol: a firewall that allows only Transmission
Control Protocol (TCP), UDP and Internet Control Message Protocol (ICMP) drops it. VXLAN hides the
pod frame in ordinary UDP. Start by capturing what crosses the spine today.

```bash on:spine1
tcpdump -ni eth1 -c 4 'ip proto 4 and ip[29] = 1'
```

While it waits, ping b from a in cp's terminal:

```bash on:cp
kubectl exec a -- ping -c 2 -W 2 $(kubectl get pod b -o jsonpath='{.status.podIP}')
```

The filter keeps IP-in-IP packets whose inner protocol (byte 29, counted from 0 at the start of the outer header) is 1, ICMP. `-c 4` stops tcpdump after four packets: two echo requests and two replies, each inside an outer
header between w1 and w2.

```text
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
04:58:06.310888 IP 192.168.1.11 > 192.168.2.12: IP 10.42.190.65 > 10.42.80.195: ICMP echo request, id 7, seq 0, length 64
04:58:06.311426 IP 192.168.2.12 > 192.168.1.11: IP 10.42.80.195 > 10.42.190.65: ICMP echo reply, id 7, seq 0, length 64
04:58:06.812156 IP 192.168.1.11 > 192.168.2.12: IP 10.42.190.65 > 10.42.80.195: ICMP echo request, id 7, seq 1, length 64
04:58:06.812294 IP 192.168.2.12 > 192.168.1.11: IP 10.42.80.195 > 10.42.190.65: ICMP echo reply, id 7, seq 1, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

Each line shows two IPv4 headers: first the outer one, w1 `192.168.1.11` to w2 `192.168.2.12`, then
the inner one, a to b, and the ICMP echo inside it.

**How.** Instead of changing the default pool, which a and b still use, you add a second pool,
`vxlan`, for `10.44.0.0/16`, with `vxlanMode: Always`. Felix on every node creates `vxlan.calico`,
takes a tunnel address from the new pool, and adds a route through it to each other node's block of
it. The `tunl0` routes stay. Pods `va` (w1) and `vb` (w2) then take addresses from `vxlan`.

```figure
type: stack
title: An echo request on the leaf1–spine1 link, a → b over IP-in-IP and va → vb over VXLAN
note: "IP-in-IP from RFC 2003 §3.1, VXLAN from RFC 7348 §5."
layers:
  - {name: Outer Ethernet, bytes: 14}
  - {name: Outer IPv4, bytes: 20, group: added by w1}
  - {name: Outer UDP, bytes: 8, group: added by w1}
  - {name: VXLAN, bytes: 8, group: added by w1, highlight: true}
  - {name: Inner Ethernet, bytes: 14, group: the pod's packet}
  - {name: Inner IPv4, bytes: 20, group: the pod's packet}
  - {name: ICMP echo, bytes: 64, group: the pod's packet}
hops:
  - {at: "IP-in-IP", values: {Outer IPv4: "w1 → w2, proto 4", Inner IPv4: "a → b"}, drop: [Outer UDP, VXLAN, Inner Ethernet]}
  - {at: "VXLAN", values: {Outer IPv4: "w1 → w2, proto 17", Outer UDP: "dst 4789", VXLAN: "VNI 4096", Inner Ethernet: "w1 VTEP → w2 VTEP", Inner IPv4: "va → vb"}}
```

```show
title: Two pools on the same nodes, IP-in-IP and VXLAN side by side
text: Simulate steps through Task 1; Live animates real VXLAN packets on the leaf1–spine1 link while va pings vb.
simplifies: Only cp's routes to w2's blocks are shown; Felix writes the same kind of route on every node. Addresses are from one run.
tables:
  "cp: routes to w2's blocks":
    columns: [block, pool, route]
    rows:
      - [10.42.80.192/26, default, "via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480"]
simulate:
  - caption: "The default pool is ipipMode Always. a's packets to b cross the fabric as IP protocol 4, with an outer header from w1 to w2."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "a → b · IP-in-IP", color: "#1c7ed6"}
  - caption: "You add the pool vxlan, 10.44.0.0/16, with vxlanMode Always. Every node takes a block of it for its VXLAN tunnel address (10.44.80.192 for w2), and Felix adds a route through vxlan.calico to each other node's block."
    tables: {"cp: routes to w2's blocks": {set: [[10.44.80.192/26, vxlan, "via 10.44.80.192 dev vxlan.calico onlink mtu 1450"]]}}
    ports:
      cp:eth1: {text: "+ vxlan.calico", tone: ok}
      w1:eth1: {text: "+ vxlan.calico", tone: ok}
      w2:eth1: {text: "+ vxlan.calico", tone: ok}
  - caption: "va on w1 pings vb on w2. The echo request leaves w1 as UDP to port 4789, with the pod's whole Ethernet frame inside and VNI 4096 in the VXLAN header."
    send:
      - path: [w1, leaf1, spine1, leaf2, w2]
        label: "va → vb · VXLAN"
        color: "#e8590c"
        pdu: {proto: VXLAN over UDP, Source: 192.168.1.11, Destination: 192.168.2.12, Dst port: "4789", VNI: "4096"}
  - caption: "Both pools work at once. The kernel picks the route by the destination block, so a → b still leaves w1 through tunl0 and va → vb through vxlan.calico."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "a → b · IP-in-IP", color: "#1c7ed6"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "va → vb · VXLAN", color: "#e8590c", at: 0.8}
    ports:
      w2:eth1: {text: "both answer", tone: ok}
live:
  link: spine1:eth1
  filter: VXLAN
  label: VXLAN
  color: "#e8590c"
```

**Predict.** After Task 1, how many kinds of route to w2 will cp have, and which MTU will each carry?

**Task 1.** Add the pool `vxlan`, start `va` on w1 and `vb` on w2 from it, and check that va reaches
vb.

```bash on:cp
calicoctl apply -f - <<'EOF'
apiVersion: projectcalico.org/v3
kind: IPPool
metadata:
  name: vxlan
spec:
  cidr: 10.44.0.0/16
  blockSize: 26
  ipipMode: Never
  vxlanMode: Always
  natOutgoing: true
  nodeSelector: all()
EOF
calicoctl get ippool -o wide
```

`calicoctl apply` creates the object, or updates it if it exists; `-f -` reads it from standard
input, the lines up to `EOF`. `blockSize: 26` gives `/26` blocks, like the default pool.
`natOutgoing: true` rewrites the source of pod traffic leaving the pools to the node's address.
`nodeSelector: all()` lets every node use the pool.

```text
NAME                  CIDR           NAT    IPIPMODE   VXLANMODE   DISABLED   DISABLEBGPEXPORT   SELECTOR   ASSIGNMENTMODE
default-ipv4-ippool   10.42.0.0/16   true   Always     Never       false      false              all()      Automatic
vxlan                 10.44.0.0/16   true   Never      Always      false      false              all()      Automatic
```

Look for two rows: `default-ipv4-ippool` with `IPIPMODE Always`, and `vxlan` with `VXLANMODE Always`.

Now the two pods. `--annotations` puts the pool annotation on each pod, and `--overrides` places it
on a node, as you placed a and b in the last lab:

```bash on:cp
kubectl run va --image=busybox:1.36.1 --annotations='cni.projectcalico.org/ipv4pools=["vxlan"]' --overrides='{"spec":{"nodeName":"w1"}}' -- sleep infinity
kubectl run vb --image=busybox:1.36.1 --annotations='cni.projectcalico.org/ipv4pools=["vxlan"]' --overrides='{"spec":{"nodeName":"w2"}}' -- sleep infinity
kubectl wait --for=condition=Ready pod/va pod/vb --timeout=120s
kubectl get pod -o wide
```

```text
NAME   READY   STATUS    RESTARTS   AGE   IP             NODE   NOMINATED NODE   READINESS GATES
a      1/1     Running   0          19s   10.42.190.65   w1     <none>           <none>
b      1/1     Running   0          19s   10.42.80.195   w2     <none>           <none>
va     1/1     Running   0          10s   10.44.190.65   w1     <none>           <none>
vb     1/1     Running   0          10s   10.44.80.193   w2     <none>           <none>
```

a and b still have `10.42.` addresses; va and vb have `10.44.` ones. For example, from one run: a
`10.42.190.65`, b `10.42.80.195`, va `10.44.190.65`, vb `10.44.80.193`.

cp's routes through either tunnel device, side by side:

```bash on:cp
ip route | grep -E "tunl0|vxlan.calico"
```

`grep -E` takes an extended regular expression, where `|` means "or": the command keeps every route
that mentions `tunl0` or `vxlan.calico`.

```text
10.42.80.192/26 via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480
10.42.190.64/26 via 192.168.1.11 dev tunl0 proto 80 onlink mtu 1480
10.44.80.192/26 via 10.44.80.192 dev vxlan.calico onlink mtu 1450
10.44.190.64/26 via 10.44.190.64 dev vxlan.calico onlink mtu 1450
```

Capture on the spine again, this time with the **VXLAN** preset's filter, and ping vb from va:

```bash on:spine1
tcpdump -ni eth1 -c 4 udp port 4789
```

```bash on:cp
kubectl exec va -- ping -c 2 -W 2 $(kubectl get pod vb -o jsonpath='{.status.podIP}')
```

```text
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
04:58:19.647582 IP 192.168.1.11.51199 > 192.168.2.12.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.44.190.65 > 10.44.80.193: ICMP echo request, id 19, seq 0, length 64
04:58:19.648016 IP 192.168.2.12.51199 > 192.168.1.11.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.44.80.193 > 10.44.190.65: ICMP echo reply, id 19, seq 0, length 64
04:58:20.148584 IP 192.168.1.11.51199 > 192.168.2.12.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.44.190.65 > 10.44.80.193: ICMP echo request, id 19, seq 1, length 64
04:58:20.148736 IP 192.168.2.12.51199 > 192.168.1.11.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.44.80.193 > 10.44.190.65: ICMP echo reply, id 19, seq 1, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

### What happened

cp now has two kinds of route to the other nodes. The default pool's blocks still go through `tunl0`
with the other node's own address as the gateway and MTU 1480. The `vxlan` pool's blocks go through
`vxlan.calico` with MTU 1450. For example, from one run, cp's route to w2's block of `vxlan` was
`10.44.80.192/26 via 10.44.80.192 dev vxlan.calico onlink mtu 1450`.

The gateway is w2's VXLAN tunnel
address, the first address of w2's block (vb got the next one, `10.44.80.193`). `onlink` tells the
kernel to treat it as directly reachable through the device; Felix's neighbor and forwarding entries
turn it into w2's tunnel MAC address and the outer destination `192.168.2.12`.

cp has a block of `vxlan` too, `blackhole 10.44.242.64/26 proto 80` in that run, although no pod on
cp uses the pool: the block holds cp's own tunnel address. On the spine each packet is UDP from
`192.168.1.11` to `192.168.2.12`, port 4789, flags `[I]`, VNI 4096, with va → vb inside. The outer
addresses are the nodes', so the fabric needed no change for either tunnel.

```quiz
question: "A firewall between the racks passes TCP and UDP but drops IP protocol 4. Which pods keep talking across it?"
choices:
  - text: "a and b, because IP-in-IP is smaller"
    why: "a and b use the default pool, IP-in-IP, which is protocol 4 itself: exactly what the firewall drops."
  - text: "va and vb, because their pool's frames travel inside ordinary UDP packets to port 4789"
    correct: true
    why: "To the firewall a VXLAN packet is just UDP between two node addresses. Encapsulation is per pool, so only the vxlan pool's pods get through."
  - text: "Neither pair: every tunnel needs protocol 4"
    why: "Only IP-in-IP uses protocol 4; VXLAN rides in UDP."
```

```quiz
question: "cp's route to w2's block of the vxlan pool has the gateway 10.44.80.192. What is that address?"
choices:
  - text: "w2's VXLAN tunnel address, taken from w2's block of a VXLAN pool"
    correct: true
    why: "Each node's vxlan.calico gets one tunnel address from a VXLAN-enabled pool, stored as ipv4VXLANTunnelAddr in its node object."
  - text: "Pod vb's address"
    why: "vb got the next address in the block, 10.44.80.193; the first one is the node's tunnel address."
  - text: "w2's eth1 address, written differently"
    why: "w2's eth1 is 192.168.2.12. It appears only as the outer destination of the VXLAN packet."
```

## Part 2 — VXLAN only between subnets

**Why.** cp and w1 share one LAN. Wrapping their pod traffic in VXLAN buys nothing: they can reach
each other's addresses directly, and the 50 bytes are wasted on every packet.

**How.** With `vxlanMode: CrossSubnet`, Felix compares each other node's address with this node's
own subnet. Same subnet: a plain route with the other node as the gateway, out of `eth1`. Different
subnet: a VXLAN route through `vxlan.calico`, as in Part 1. You add a third pool, `cross`, for
`10.45.0.0/16` with this mode, and the pods `xa` (w1) and `xb` (w2) from it.

| From cp to | Its address | Same subnet as `192.168.1.10/24`? | Route to its block of `cross` |
|---|---|---|---|
| w1 | `192.168.1.11` | yes | plain, via `192.168.1.11` dev eth1 |
| w2 | `192.168.2.12` | no | VXLAN, dev `vxlan.calico`, via w2's tunnel address |

```show
title: CrossSubnet from cp's point of view
text: Which route cp writes for each other node's blocks, in the vxlan pool and in the cross pool.
simplifies: Only cp's routes; w1 and w2 make the same decision for their own peers. Blocks and addresses are from one run.
tables:
  "cp: routes to w1's and w2's blocks":
    columns: [block, pool, owner, route]
    rows:
      - [10.44.190.64/26, vxlan, w1, "via 10.44.190.64 dev vxlan.calico onlink mtu 1450"]
      - [10.44.80.192/26, vxlan, w2, "via 10.44.80.192 dev vxlan.calico onlink mtu 1450"]
simulate:
  - caption: "In the vxlan pool, vxlanMode Always sends both other nodes' blocks through vxlan.calico, even w1's, which is on cp's own LAN."
    ports:
      cp:eth1: {text: "192.168.1.10/24", tone: info}
  - caption: "You add the pool cross with vxlanMode CrossSubnet. w1's address 192.168.1.11 is inside cp's subnet 192.168.1.0/24, so Felix writes a plain route to w1's block via w1, out of eth1."
    tables: {"cp: routes to w1's and w2's blocks": {set: [[10.45.190.64/26, cross, w1, "via 192.168.1.11 dev eth1 proto 80 onlink"]]}}
    ports:
      w1:eth1: {text: plain, tone: ok}
  - caption: "w2's address 192.168.2.12 is outside 192.168.1.0/24, behind leaf1 and the spine, so w2's block goes through vxlan.calico. The gateway is w2's one tunnel address, 10.44.80.192, from the vxlan pool."
    tables: {"cp: routes to w1's and w2's blocks": {set: [[10.45.80.192/26, cross, w2, "via 10.44.80.192 dev vxlan.calico onlink mtu 1450"]]}}
    ports:
      w2:eth1: {text: VXLAN, tone: info}
  - caption: "A packet from cp to xa crosses leaf1's bridge as an ordinary frame with xa's own address inside. xa's packet to xb in the other rack is wrapped in UDP 4789."
    send:
      - {path: [cp, leaf1, w1], label: "cp → xa · plain", color: "#2b8a3e"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "xa → xb · VXLAN", color: "#e8590c", at: 0.8}
```

leaf1's `br0` is a bridge, so within rack 1 the frame is only switched: leaf1 never routes it.

**Predict.** xa is on w1 and xb on w2. Will their ping be encapsulated on the spine?

**Task 2.** Add the pool `cross`, start `xa` on w1 and `xb` on w2 from it, and compare cp's routes to
w1's and w2's blocks of it.

```bash on:cp
calicoctl apply -f - <<'EOF'
apiVersion: projectcalico.org/v3
kind: IPPool
metadata:
  name: cross
spec:
  cidr: 10.45.0.0/16
  blockSize: 26
  ipipMode: Never
  vxlanMode: CrossSubnet
  natOutgoing: true
  nodeSelector: all()
EOF
kubectl run xa --image=busybox:1.36.1 --annotations='cni.projectcalico.org/ipv4pools=["cross"]' --overrides='{"spec":{"nodeName":"w1"}}' -- sleep infinity
kubectl run xb --image=busybox:1.36.1 --annotations='cni.projectcalico.org/ipv4pools=["cross"]' --overrides='{"spec":{"nodeName":"w2"}}' -- sleep infinity
kubectl wait --for=condition=Ready pod/xa pod/xb --timeout=120s
```

The subnets Felix compares are in Calico's node objects:

```bash on:cp
calicoctl get node -o wide
```

```text
NAME   ASN       IPV4              IPV6
cp     (64512)   192.168.1.10/24
w1     (64512)   192.168.1.11/24
w2     (64512)   192.168.2.12/24
```

The `IPV4` column gives each node's address with its prefix length: `/24` for all three, in
`192.168.1.0/24` for cp and w1 and `192.168.2.0/24` for w2.

Now cp's route to each worker's block of `cross`. Each node owns a block in several pools now, so the
lookup asks Calico's block affinities for the one block of node `$n` that lies in `10.45.`:

```bash on:cp
for n in w1 w2; do
  b=$(kubectl get blockaffinities.crd.projectcalico.org -o custom-columns=N:.spec.node,C:.spec.cidr --no-headers | awk -v n=$n '$1==n && $2 ~ /^10[.]45[.]/ {print $2}')
  echo "$n $(ip route show $b)"
done
```

`custom-columns` prints one line per block, node then range. `awk -v n=$n` prints the range (`$2`)
whose node (`$1`) matches and that starts with `10.45.` (`[.]` is a literal dot). `ip route show $b`
prints the route for exactly that prefix.

```text
w1 10.45.190.64/26 via 192.168.1.11 dev eth1 proto 80 onlink
w2 10.45.80.192/26 via 10.44.80.192 dev vxlan.calico onlink mtu 1450
```

Where did the VXLAN route's gateway come from? From w2's node object:

```bash on:cp
calicoctl get node w2 -o yaml
```

```text
apiVersion: projectcalico.org/v3
kind: Node
metadata:
  annotations:
    projectcalico.org/kube-labels: '{"beta.kubernetes.io/arch":"arm64","beta.kubernetes.io/instance-type":"k3s","beta.kubernetes.io/os":"linux","failure-domain.beta.kubernetes.io/zone":"rack2","kubernetes.io/arch":"arm64","kubernetes.io/hostname":"w2","kubernetes.io/os":"linux","node.kubernetes.io/instance-type":"k3s","topology.kubernetes.io/zone":"rack2"}'
  creationTimestamp: "2026-12-28T04:51:25Z"
  labels:
    beta.kubernetes.io/arch: arm64
    beta.kubernetes.io/instance-type: k3s
    beta.kubernetes.io/os: linux
    failure-domain.beta.kubernetes.io/zone: rack2
    kubernetes.io/arch: arm64
    kubernetes.io/hostname: w2
    kubernetes.io/os: linux
    node.kubernetes.io/instance-type: k3s
    topology.kubernetes.io/zone: rack2
  name: w2
  resourceVersion: "842"
  uid: 9c82712e-a8f1-4818-af0c-01da286e0f6b
spec:
  addresses:
  - address: 192.168.2.12/24
    type: CalicoNodeIP
  - address: 192.168.2.12
    type: InternalIP
  bgp:
    ipv4Address: 192.168.2.12/24
    ipv4IPIPTunnelAddr: 10.42.80.192
  interfaces:
  - addresses:
    - 172.20.20.33
    name: eth0
  - addresses:
    - 192.168.2.12
    name: eth1
  ipv4VXLANTunnelAddr: 10.44.80.192
  orchRefs:
  - nodeName: w2
    orchestrator: k8s
status:
  podCIDRs:
  - 10.42.4.0/24
```

Look for `ipv4VXLANTunnelAddr` under `spec`: it is the gateway in the route to w2's block.

Last, capture on the spine while xa pings xb:

```bash on:spine1
tcpdump -ni eth1 -c 4 udp port 4789
```

```bash on:cp
kubectl exec xa -- ping -c 2 -W 2 $(kubectl get pod xb -o jsonpath='{.status.podIP}')
```

```text
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
04:58:29.845532 IP 192.168.1.11.48311 > 192.168.2.12.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.45.190.64 > 10.45.80.192: ICMP echo request, id 13, seq 0, length 64
04:58:29.845826 IP 192.168.2.12.48311 > 192.168.1.11.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.45.80.192 > 10.45.190.64: ICMP echo reply, id 13, seq 0, length 64
04:58:30.346342 IP 192.168.1.11.48311 > 192.168.2.12.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.45.190.64 > 10.45.80.192: ICMP echo request, id 13, seq 1, length 64
04:58:30.346491 IP 192.168.2.12.48311 > 192.168.1.11.4789: VXLAN, flags [I] (0x08), vni 4096
IP 10.45.80.192 > 10.45.190.64: ICMP echo reply, id 13, seq 1, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

### What happened

For example, from one run: cp's route to w1's block of `cross` was
`10.45.190.64/26 via 192.168.1.11 dev eth1 proto 80 onlink`, a plain next hop on the shared LAN,
written by Felix. Its route to w2's block was
`10.45.80.192/26 via 10.44.80.192 dev vxlan.calico onlink mtu 1450`, with a gateway from the other
pool: w2's `ipv4VXLANTunnelAddr`, taken from `vxlan` because that pool existed first. So the `cross`
blocks hold no tunnel address: xa got `10.45.190.64` and xb `10.45.80.192`, each block's first
address, where va and vb got the second.

xa and xb are in different subnets, so their ping crosses the spine as VXLAN with the `10.45.`
addresses inside. CrossSubnet gives full-size packets inside a rack and a tunnel only where a router
stands in the way, and still hides pod addresses from the routers between racks.

```quiz
question: "w1 moves to rack 2's LAN with address 192.168.2.13/24. How does cp now reach w1's block of the cross pool?"
choices:
  - text: "Plainly, via 192.168.2.13 out of eth1"
    why: "192.168.2.13 is outside cp's 192.168.1.0/24, so it isn't directly reachable from cp's LAN."
  - text: "Through vxlan.calico, because w1's address is now in a different subnet from cp's"
    correct: true
    why: "CrossSubnet encapsulates exactly when the other node's address is outside this node's subnet."
  - text: "Through tunl0, because CrossSubnet falls back to IP-in-IP"
    why: "The cross pool's CrossSubnet is a vxlanMode value and its ipipMode is Never, so tunl0 isn't used for it."
```

```quiz
question: "Why does cp's VXLAN route to w2's block of the cross pool use 10.44.80.192, an address from the vxlan pool, as its gateway?"
choices:
  - text: "A node has one VXLAN tunnel address, and w2's came from the vxlan pool, the first VXLAN pool to exist"
    correct: true
    why: "Every VXLAN pool on a node shares the one vxlan.calico device and its tunnel address."
  - text: "Calico copies the gateway from the first route it finds"
    why: "The gateway is the destination node's ipv4VXLANTunnelAddr, read from its node object."
  - text: "The cross pool routes its traffic through the vxlan pool's pods"
    why: "No pod is involved; 10.44.80.192 belongs to w2's vxlan.calico device."
```

## Part 3 — No encapsulation in the default pool

**Why.** No tunnel means no overhead and a network that sees real pod addresses, which it can route,
filter and count. But every router on the path must then know where each pod block is.

**How.** You set both modes of the default pool to `Never`. Felix removes its `tunl0` routes, and
BIRD installs routes learned over the node-to-node BGP mesh, with the other nodes' addresses as next
hops. w1's is on cp's LAN. w2's is not: BIRD resolves `192.168.2.12` through cp's route to
`192.168.0.0/16` and installs w2's block via leaf1, `192.168.1.1`, which must then know the block
itself. The `vxlan` and `cross` pools don't change.

```show
title: Pod c on cp, with the default pool unencapsulated
text: Simulated. What happens to c's pings to a and to b once the default pool wraps nothing, and to the other pools' pods.
simplifies: ARP and the replies' exact paths are left out; leaf1 is the first router the packet to b meets. Addresses are from one run.
tables:
  "leaf1: routes in 10.42.0.0/16":
    columns: [prefix, next hop]
    rows:
      - [none, —]
simulate:
  - caption: "c (10.42.242.65) pings a (10.42.190.65). cp's route for w1's block points at 192.168.1.11 on its own LAN, so the plain packet crosses leaf1's bridge straight to w1."
    send:
      - {path: [cp, leaf1, w1], label: "ICMP c → a", color: "#2b8a3e"}
      - {path: [w1, leaf1, cp], label: "reply a → c", color: "#c2255c", at: 1.6}
    ports:
      w1:eth1: {text: "a answers", tone: ok}
  - caption: "c pings b (10.42.80.195). cp's route for w2's block points at leaf1, 192.168.1.1, so cp hands the packet, still with pod addresses, to the router leaf1."
    send:
      - {from: cp, to: leaf1, label: "ICMP c → b", color: "#e8590c"}
  - caption: "leaf1 has routes for the server LANs and loopbacks only, nothing in 10.42.0.0/16, so it can't forward the packet toward w2."
    send:
      - {path: [leaf1, spine1], label: "c → b", color: "#e8590c", drop: "no route to 10.42.80.192/26"}
    ports:
      leaf1:eth1: {text: no pod routes, tone: bad}
  - caption: "The vxlan and cross pools never changed. va's packets to vb and xa's to xb still cross the fabric inside UDP 4789 between the node addresses, which leaf1 can route."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "va → vb · VXLAN", color: "#1c7ed6"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "xa → xb · VXLAN", color: "#1c7ed6", at: 0.8}
    ports:
      w2:eth1: {text: "vb, xb answer", tone: ok}
```

**Predict.** Which of c's two pings will get replies? And will va still reach vb?

**Task 3.** Turn encapsulation off in the default pool, start pod `c` on cp from it, and ping a and b
from c.

```bash on:cp
calicoctl patch ippool default-ipv4-ippool -p '{"spec":{"ipipMode":"Never","vxlanMode":"Never"}}'
kubectl run c --image=busybox:1.36.1 --annotations='cni.projectcalico.org/ipv4pools=["default-ipv4-ippool"]' --overrides='{"spec":{"nodeName":"cp"}}' -- sleep infinity
kubectl wait --for=condition=Ready pod/c --timeout=120s
calicoctl get ippool -o wide
```

`calicoctl patch` changes the fields given with `-p`, a JSON (JavaScript Object Notation) merge
patch, and leaves the rest. c names the default pool: without an annotation Calico could pick any
pool that selects cp.

```text
NAME                  CIDR           NAT    IPIPMODE   VXLANMODE     DISABLED   DISABLEBGPEXPORT   SELECTOR   ASSIGNMENTMODE
cross                 10.45.0.0/16   true   Never      CrossSubnet   false      false              all()      Automatic
default-ipv4-ippool   10.42.0.0/16   true   Never      Never         false      false              all()      Automatic
vxlan                 10.44.0.0/16   true   Never      Always        false      false              all()      Automatic
```

Three pools now, each with its own mode: `default-ipv4-ippool` with both modes `Never`, `vxlan` with
`VXLANMODE Always`, `cross` with `VXLANMODE CrossSubnet`.

cp's routes in the default pool's range:

```bash on:cp
ip route | grep "^10\.42\."
```

`^10\.42\.` keeps lines that start with `10.42.`; the backslashes make the dots literal.

```text
10.42.80.192/26 via 192.168.1.1 dev eth1 proto bird metric 1024
10.42.190.64/26 via 192.168.1.11 dev eth1 proto bird metric 1024
10.42.242.65 dev calidbc51878acf scope link metric 1024
```

Now ping a and b from c:

```bash on:cp
for p in a b; do
  kubectl exec c -- ping -c 2 -W 2 $(kubectl get pod $p -o jsonpath='{.status.podIP}')
done
```

```text
PING 10.42.190.65 (10.42.190.65): 56 data bytes
64 bytes from 10.42.190.65: seq=0 ttl=62 time=0.377 ms
64 bytes from 10.42.190.65: seq=1 ttl=62 time=0.184 ms

--- 10.42.190.65 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.184/0.280/0.377 ms
PING 10.42.80.195 (10.42.80.195): 56 data bytes

--- 10.42.80.195 ping statistics ---
2 packets transmitted, 0 packets received, 100% packet loss
command terminated with exit code 1
```

To see where the packets to b go, capture on leaf1's rack bridge and ping b alone:

```bash on:leaf1
tcpdump -ni br0 -c 2 'icmp[icmptype] = icmp-echo'
```

```bash on:cp
kubectl exec c -- ping -c 2 -W 2 $(kubectl get pod b -o jsonpath='{.status.podIP}')
```

```text
listening on br0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
2 packets captured
2 packets received by filter
0 packets dropped by kernel
04:58:49.726009 IP 10.42.242.65 > 10.42.80.195: ICMP echo request, id 31, seq 0, length 64
04:58:50.226415 IP 10.42.242.65 > 10.42.80.195: ICMP echo request, id 31, seq 1, length 64
```

And what leaf1 knows about pod addresses:

```on:leaf1
show ip route 10.42.0.0/16 longer-prefixes
```

`longer-prefixes` lists every route inside `10.42.0.0/16`, not only that exact prefix.

The command prints nothing at all: leaf1 has no route for any pod address. That empty answer is the
reason c's packets to b stop here. leaf1 routes everything on its LANs and loopbacks, but it was
never told about a single pod block.

Last, the other two pools' pods:

```bash on:cp
for p in va:vb xa:xb; do
  kubectl exec ${p%:*} -- ping -c 2 -W 2 $(kubectl get pod ${p#*:} -o jsonpath='{.status.podIP}')
done
```

`${p%:*}` is the part of `va:vb` before the colon, the pod that pings; `${p#*:}` the part after it,
the pod it pings.

```text
PING 10.44.80.193 (10.44.80.193): 56 data bytes
64 bytes from 10.44.80.193: seq=0 ttl=62 time=0.808 ms
64 bytes from 10.44.80.193: seq=1 ttl=62 time=0.287 ms

--- 10.44.80.193 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.287/0.547/0.808 ms
PING 10.45.80.192 (10.45.80.192): 56 data bytes
64 bytes from 10.45.80.192: seq=0 ttl=62 time=0.294 ms
64 bytes from 10.45.80.192: seq=1 ttl=62 time=0.257 ms

--- 10.45.80.192 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.257/0.275/0.294 ms
```

### What happened

cp has no `tunl0` routes left. For example, from one run, its default-pool routes are now all
`proto bird`: `10.42.190.64/26 via 192.168.1.11 dev eth1 proto bird metric 1024` straight to w1,
`10.42.80.192/26 via 192.168.1.1 dev eth1 proto bird metric 1024` to leaf1, and even
`blackhole 10.42.242.64/26 proto bird`. Pod c got `10.42.242.65`. The `cross` pool's plain route to
w1 stays `proto 80`: Felix writes a VXLAN pool's routes, even its unencapsulated ones.

c reached a with a `ttl` of 62, 64 minus one for each node that routed it, cp and w1: leaf1's bridge
only switched the frame. c did not reach b: 2 packets sent, 0 received. The capture on `br0` shows
echo requests from c's pod address to b's and no reply: they reach leaf1, whose routing table has
nothing in `10.42.0.0/16`.

va still reaches vb and xa still reaches xb: encapsulation is per pool, and you changed only the
default one. Their packets cross the fabric between node addresses, which every router knows. One
cluster now runs all three styles at once: no tunnel for `10.42.`, VXLAN everywhere for `10.44.` and
VXLAN between racks for `10.45.`.

Calico did its part: every node knows every block. The fabric does not, because no one told it. The
cure is to make the leaves BGP peers of the nodes, so the fabric learns the blocks the same way the
nodes do. That is where this series goes next, after a closer look at the node-to-node mesh.

```quiz
question: "With no encapsulation in the default pool, why does c on cp reach a on w1 but not b on w2?"
choices:
  - text: "Felix on w2 drops packets from other racks"
    why: "w2 never sees the packet; it stops at leaf1."
  - text: "cp and w1 share a LAN, so cp hands the packet to w1 directly; for w2 the packet must cross leaf1, which has no route to any pod block"
    correct: true
    why: "Without a tunnel, every router on the path needs a route to the destination block, and the fabric has none yet."
  - text: "cp has no route to w2's block"
    why: "BIRD gave cp a route for every block over the mesh; the problem is the next router, leaf1."
```

```quiz
question: "After Task 3, does va on w1 still reach vb on w2?"
choices:
  - text: "No: encapsulation is now off in the cluster"
    why: "Encapsulation is set per pool. You patched only default-ipv4-ippool."
  - text: "Yes: va and vb use the vxlan pool, whose packets still cross the fabric in UDP between node addresses"
    correct: true
    why: "The vxlan pool is still vxlanMode Always, and the fabric routes node addresses fine."
  - text: "Only if leaf1 learns the 10.44.0.0/16 blocks"
    why: "Inside a tunnel the fabric sees only node addresses; it never needs the pod blocks."
```

## Part 4 — What each mode costs on the wire

**Why.** A mode costs headers on every packet and a smaller MTU.

**How.** The **Viewer**'s **Runs** tab has one lever, **Default pool's encapsulation**: VXLAN, IP-in-IP or None.

<details class="deeper"><summary>Going deeper: what one run does</summary>

A run patches the default pool to that mode, starts `perf-cli` on cp and the
iperf3 server `perf-srv` on w1 from it, and waits until cp's route to `perf-srv` uses the mode's
device. It captures leaf1's `eth3`, the port to w1 (UDP 4789, IP protocol 4 and TCP 5201), while
`perf-cli` sends 20 megabytes (`iperf3 -n 20M -J`: a fixed amount, a JSON report). Then it reads the
route's MTU and puts the pool back as Task 3 left it. cp and w1 share a LAN, so even None works.

</details>

```show
title: The same pod packet in each mode, on leaf1's port to w1
text: Step through one TCP segment from perf-cli on cp to perf-srv on w1, as it crosses leaf1's eth3 in each mode.
simplifies: One data segment; the acknowledgments going back are wrapped the same way. Sizes are the header sizes from Calico's MTU guide, not from a run.
simulate:
  - caption: VXLAN. cp wraps the pod's whole Ethernet frame in UDP to port 4789, between the two node addresses, behind an 8-byte VXLAN header. Calico's MTU guide counts 50 bytes for it, so the route's MTU on 1500-byte links is 1450.
    send:
      - path: [cp, leaf1, w1]
        label: "VXLAN: node to node"
        color: "#1c7ed6"
        pdu: {proto: VXLAN, outer IP: "192.168.1.10 → 192.168.1.11", UDP dport: 4789, VNI: 4096, inner: "pod → pod, TCP 5201"}
    ports: {leaf1:eth3: {text: "+50 bytes", tone: warn}}
  - caption: IP-in-IP. cp puts one more IPv4 header (protocol 4) in front of the pod's own IP packet, between the node addresses. 20 bytes, so the MTU is 1480.
    send:
      - path: [cp, leaf1, w1]
        label: "IP-in-IP: node to node"
        color: "#2b8a3e"
        pdu: {proto: IPv4 (protocol 4), outer IP: "192.168.1.10 → 192.168.1.11", inner: "pod → pod, TCP 5201"}
    ports: {leaf1:eth3: {text: "+20 bytes", tone: info}}
  - caption: None. The pod's packet leaves cp as the pod sent it, from one pod address to the other, and leaf1's bridge switches it to w1. Nothing is added, and the MTU is the link's.
    send:
      - path: [cp, leaf1, w1]
        label: "plain: pod to pod"
        color: "#e8590c"
        pdu: {proto: IPv4, IP: "pod → pod", TCP dport: 5201}
    ports: {leaf1:eth3: {text: "nothing added", tone: ok}}
```

**Predict.** Which mode costs the most bytes per payload byte? Which has the smallest MTU?

**Measure it.** Run **VXLAN** and pin it, then **None** and **IP-in-IP** (about a minute each), and compare **Wire bytes per payload byte** and **MTU toward perf-srv**.

### What happened

Each mode's extra bytes are its headers, once per packet, and its MTU is smaller by the same amount.

<details class="deeper"><summary>Going deeper: reading the result</summary>

Even None is above 1, since Ethernet, IP
and TCP headers and the returning acknowledgments are counted in every run. The MTU tile is the
other half of the price: more packets for the same data. Compare byte ratios, not frame counts: on
virtual links the kernel may hand tcpdump segments larger than the MTU (segmentation offload). This
is why Calico recommends CrossSubnet: inside a subnet a pod pays nothing.

</details>

```quiz
question: "A VXLAN run and a None run each send 20 MB from perf-cli to perf-srv. Why does the VXLAN run put more bytes on leaf1's port?"
choices:
  - text: "VXLAN retransmits every segment once"
    why: "Retransmissions come from loss, not from the mode; the Retransmits tile shows how many there were."
  - text: "Every packet carries an outer Ethernet, IPv4, UDP and VXLAN header around the pod's own frame, and the smaller MTU means more packets, each with its headers"
    correct: true
    why: "Calico's MTU guide counts 50 bytes for VXLAN, and the route's MTU drops by the same amount."
  - text: "VXLAN sends each packet to every node in the pool"
    why: "Calico programs a route, a neighbor entry and a forwarding entry per peer, so each packet goes to one node."
```

## Summary

- Encapsulation is a setting of the IP pool, not of the cluster, so pools with different modes run side by side, and a pod follows the mode of the pool its address came from.
- IP-in-IP is its own IP protocol, number 4, and costs 20 bytes. VXLAN travels in UDP to port 4789 and costs 50, so it passes a firewall that lets only TCP, UDP and ICMP through.
- The route shows the mode: one tunnel device for IP-in-IP with an MTU of 1480, another for VXLAN with 1450, and a plain next hop on the LAN when nothing is wrapped.
- CrossSubnet compares the other node's address with this node's own subnet. You saw cp reach w1's block plainly and w2's block through VXLAN, from the same pool.
- All VXLAN pools on a node share one device and one tunnel address, which comes from the first VXLAN pool.
- With no encapsulation, a pod packet keeps its own addresses. It reached a node on the same LAN and stopped at the first router, because the fabric had no route for any pod block.
- Each mode's cost on the wire is its headers, once per packet, and an MTU smaller by the same amount.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Encapsulation mode | always, never, or only across subnets; set per pool for IP-in-IP or VXLAN, at most one of them on | Concepts |
| IP-in-IP | an outer IPv4 header with protocol number 4 in front of the pod's packet | Concepts, Part 1 |
| VXLAN | the pod's Ethernet frame inside a UDP packet to port 4789 | Concepts, Part 1 |
| VNI | the 24-bit VXLAN Network Identifier in the VXLAN header; 4096 by default here | Concepts |
| VTEP | a VXLAN Tunnel Endpoint: one end of a VXLAN tunnel, one device per node in Calico | Concepts |
| Tunnel address | the one address of a node's VXLAN device, used as the gateway in the other nodes' VXLAN routes | Parts 1 and 2 |
| CrossSubnet | encapsulate only when the other node is in a different subnet | Concepts, Part 2 |
| No encapsulation | the pod's packet leaves the node as the pod sent it, so routers need routes to the pod blocks | Concepts, Part 3 |
| MTU | Maximum Transmission Unit, the largest packet a link or tunnel carries | Concepts, Part 4 |

## Verify

```console
labctl check calico-fabric-encap
```

## Security lens

- VXLAN and IP-in-IP carry no authentication: anyone who can send UDP to port 4789 or protocol 4 to
  a node can inject a frame that seems to come from a pod. Notice it: `tcpdump -ni eth1 udp port
  4789` on a node, and look for outer sources that aren't cluster nodes. Stop it: allow port 4789
  and protocol 4 at the leaves only between node addresses.
- With no encapsulation, pod addresses are visible to the fabric. That lets the leaves filter pod
  traffic like any other, and it also means a leaf that learns a wrong pod route sends pod traffic
  the wrong way. Notice it: `show ip route 10.42.0.0/16 longer-prefixes` on the leaves.
- The pool annotation lets whoever creates a pod pick the range its address comes from, so a
  firewall that trusts a pod range trusts that choice. Notice it: `kubectl get pod -A -o wide`.
- Changing a pool's mode changes every node's routes at once and can break open connections. Stop
  it: only cluster administrators may edit IP pools, and change them in a maintenance window.

## Further consideration

1. CrossSubnet treats "same subnet" as "no router in between". What would happen in a network where
   two nodes are in the same subnet but a firewall stands between them?
2. VXLAN-only pools need no BGP at all. What does a cluster lose, and what does it gain, by turning
   BIRD off completely?
3. This lab added new pools instead of switching the old one. How would you use that to move a
   running cluster's workloads from IP-in-IP to VXLAN without breaking open connections?

## Reference

- [Calico: overlay networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip): all, none or cross-subnet encapsulation, the CrossSubnet recommendation, VXLAN-only pools need no BGP, IP-in-IP and no-encapsulation routes distributed by BGP, switching modes can disrupt connections (Concepts, Going deeper)
- [Calico: IP pool resource](https://docs.tigera.io/calico/latest/reference/resources/ippool): `ipipMode` and `vxlanMode` values, never both on, CrossSubnet compares the destination node's subnet, `blockSize`, `natOutgoing`, `nodeSelector` (Concepts, Parts 1 and 2)
- [Calico: configure the CNI plugins](https://docs.tigera.io/calico/latest/reference/configure-cni-plugins): the `cni.projectcalico.org/ipv4pools` annotation and its list of pool names, its precedence over the CNI configuration and node selectors, assignment from all available pools by default (Concepts, Tasks 1–3)
- [Calico: node resource](https://docs.tigera.io/calico/latest/reference/resources/node): `spec.bgp.ipv4Address` with its subnet, `ipv4VXLANTunnelAddr`, `vxlanTunnelMACAddr` (Concepts, Part 2)
- [Calico v3.33.1 source: `felix/calc/vxlan_resolver.go`](https://github.com/projectcalico/calico/blob/v3.33.1/felix/calc/vxlan_resolver.go): a VXLAN device's MAC address comes from the node object, or from a hash of the node's name when none is set there (Going deeper)
- [Calico: FelixConfiguration](https://docs.tigera.io/calico/latest/reference/resources/felixconfig): `vxlanVNI` 4096, `vxlanPort` 4789, `vxlanMTU` auto-detected (Concepts, Going deeper)
- [Calico: configure MTU](https://docs.tigera.io/calico/latest/networking/configuring/mtu): 20 bytes for IP-in-IP, 50 for VXLAN, 1480 and 1450 on 1500-byte links (Concepts, Part 1)
- [Calico: calicoctl apply](https://docs.tigera.io/calico/latest/reference/calicoctl/apply): create or update a resource, `-f -` from standard input (Tasks 1 and 2)
- [Calico: calicoctl patch](https://docs.tigera.io/calico/latest/reference/calicoctl/patch): patching a resource with `-p` (Task 3)
- [Kubernetes: kubectl run](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_run/): `--annotations`, `--overrides` (Tasks 1–3)
- [RFC 2003 §3.1](https://www.rfc-editor.org/rfc/rfc2003.html#section-3.1): IP-in-IP, protocol 4 (Concepts)
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the VXLAN header, VTEP, UDP port 4789, the source port from a hash (Concepts, Going deeper)
- [FRR: IPv4 routes, show ip route](https://docs.frrouting.org/en/latest/zebra.html): `show ip route … longer-prefixes` (Part 3)
- [RFC 2003 §2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2), Perkins, October 1996: Mobile IP's need for encapsulation; reasons to prefer it over loose source routing (Concepts)
- [RFC 7348 §3, §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-3), August 2014: the problem statement (VM MAC tables, the 4094-VLAN limit, STP), early implementations using other destination ports (Concepts, Going deeper)
- [Calico: overlay networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip): no encapsulation recommended in general, highest performance and simplest network, selective encapsulation; VXLAN's slightly higher overhead rarely noticed; CrossSubnet better in AWS multi-zone deployments and Azure virtual networks (Concepts)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html) and [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): `-n`, `-i`, `-c`, `ip proto 4`, `udp port 4789`, `icmp` (Parts 1–3)
