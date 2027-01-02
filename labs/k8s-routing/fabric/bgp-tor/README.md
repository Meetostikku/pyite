# Peer each node with its top-of-rack leaf

## Introduction

**Where this series is.** `calico-primer` tells Calico's story: each node routes for its own pods and shares their blocks with the Border Gateway Protocol (BGP). In `calico-fabric-route-reflector` the nodes moved their sessions onto one route reflector, so they all know every pod block, and the default pool sends pod packets with no envelope.

**The problem this lab solves.** With no envelope, a pod's packet crosses the fabric with the pods' own addresses, and every router on the way needs a route to the destination block. The route reflector shares the blocks among the nodes only, so the leaves and the spine have never heard of them. Calico's answer for routed data centers is to peer each node with the router at the top of its rack, so the node that owns each block teaches it to the fabric ([Calico: configure BGP peering](https://docs.tigera.io/calico/latest/networking/configuring/bgp)).

**Where the design came from.** The fabric this lab joins, leaves and spines that each have their own autonomous system (AS) and speak external BGP (eBGP), is the design Request for Comments (RFC) 7938 describes from running large data centers with BGP as the only routing protocol ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)). That RFC is by Petr Lapukhov of Facebook, Ariff Premji of Arista Networks and Jon Mitchell, in August 2016 ([RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html)).

**Where this lab fits.** This is the last of four labs in the `calico-fabric` series. You peer each node with its own leaf, find out from the routes alone why one rack is still cut off, then advertise Service addresses and restart a node without disturbing the routes. `calico-dual-stack` does the same for IPv6, and `calico-troubleshooting` runs this lab's final cluster with faults to find.

## Before you start

- `calico-fabric-route-reflector` made cp a route reflector with no full mesh, and ended with a fabric that knows no pod block; this lab starts there.
- `platform-kubernetes-bgp-fabric` peered the same nodes with the same leaves for Service addresses, with MetalLB, an add-on that hands out and announces them.
- `dc-leaf-spine-underlay-valley-routes` covers autonomous system (AS) number design in a leaf-spine fabric.

This lab explains again everything it uses from those lessons. It assumes that you can read a routing table, and that you know what a Border Gateway Protocol (BGP) session and a neighbor are.

## Scenario

The nodes know every pod block, but the fabric knows none, so with no encapsulation pod `c` on cp
can't reach pod `b` in rack 2. In this lab every node drops its session with the route reflector and
peers instead with the leaf in its own rack, over external Border Gateway Protocol (eBGP), the way a
server or firewall would. The fabric then carries every block itself. One rack will still be cut off
from the other, and you find out why from the routes alone.

| Node | Role | Address | AS |
|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | 65001 |
| `leaf1` | rack 1 leaf; peers cp and w1 (Task 1) | `192.168.1.1/24` br0, `10.0.1.0/31` eth1 | 65101 |
| `leaf2` | rack 2 leaf; peers w2 (Task 1) | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3, `10.0.2.0/31` eth1 | 65102 |
| `cp` | control plane, rack 1 (`topology.kubernetes.io/zone=rack1`); pod `c` | `192.168.1.10/24` eth1 | 64512 (Calico) |
| `w1` | worker, rack 1 (`zone=rack1`); pod `a` | `192.168.1.11/24` eth1 | 64512 (Calico) |
| `w2` | worker, rack 2 (`zone=rack2`); pod `b` | `192.168.2.12/24` eth1 | 64512 (Calico) |
| `reg` | lab registry | `192.168.1.5/24` eth1 | — |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — |

Pod blocks are `/26`s from `10.42.0.0/16`, for example cp `10.42.242.64/26`, w1 `10.42.190.64/26`
and w2 `10.42.80.192/26` (yours differ). This default Internet Protocol (IP) pool uses no encapsulation.

The BGP sessions as they will be after Task 1:

```mermaid
flowchart TB
  S["spine1<br/>AS 65001"]
  L1["leaf1<br/>AS 65101"]
  L2["leaf2<br/>AS 65102"]
  subgraph R1["rack 1"]
    CP["cp<br/>AS 64512"]
    W1["w1<br/>AS 64512"]
  end
  subgraph R2["rack 2"]
    W2["w2<br/>AS 64512"]
  end
  S ---|"eBGP, in place"| L1
  S ---|"eBGP, in place"| L2
  L1 -.-|"eBGP, Task 1"| CP
  L1 -.-|"eBGP, Task 1"| W1
  L2 -.-|"eBGP, Task 1"| W2
```

Part 1 builds the sessions, Part 2 finds and repairs what keeps rack 2 cut off, and Part 3 follows one packet across. Parts 4 and 5 then add two things a production fabric needs: Service addresses, and a node restart that doesn't disturb the routes.

## Concepts for this lab

**The cluster as one more AS.** Calico's design guide for routed fabrics peers each node with the
router at the top of its rack. Here every node keeps Calico's default AS, 64512, and each leaf sees
its rack's nodes as one more external AS, like any customer network. Each node announces its own
blocks to its leaf; the leaf announces them to the spine, and the spine to the other leaf. Pod
packets then need no tunnel: every router on the path has a route to the destination block.

**Why the fabric speaks eBGP.** The leaves and spine already run external BGP with an AS each, the design Request for Comments (RFC) 7938 describes from running large data centers with BGP as the only routing protocol. It lists among BGP's advantages a simpler state machine than a link-state protocol, because BGP relies on the Transmission Control Protocol (TCP), and
loop detection through the AS path combined with a well-planned numbering of ASes ([RFC 7938
§5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)).

Its numbering uses the Private Use
range 64512 to 65534, the range Calico's default 64512 comes from ([RFC 7938
§5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1); [RFC 6996](https://www.rfc-editor.org/rfc/rfc6996.html)).

**The AS path.** Each time a route leaves an AS over eBGP, the sending router puts its own AS number
at the front of the route's AS_PATH attribute (RFC 4271 §5.1.2). Read from left
to right, the path lists the ASes back to the one where the route started:

| Where | AS path of w2's block |
|---|---|
| w2 announces it to leaf2 | `64512` |
| leaf2 to spine1 | `65102 64512` |
| spine1 to leaf1 | `65001 65102 64512` |
| leaf1 to cp and w1 | `65101 65001 65102 64512` |

**Loop prevention.** A router that finds its own AS number anywhere in a route's AS path treats the
route as a loop and doesn't use it (RFC 4271 §9.1.2). This is how BGP keeps a route from going around
in circles between ASes, and it needs no extra state: the path itself is the proof.

RFC 4271 defines only
the strict check: how a speaker configured to accept its own AS should behave is, in its words,
outside the scope of the document (§9.1.2).

<details class="deeper"><summary>Going deeper: pruning loops with the AS list, since 1989</summary>

The idea goes back to BGP's beginning: RFC 1105 in 1989 and RFC 4271 today both say that the list of ASes a route has crossed is enough to build a graph of AS connectivity from which routing loops may be pruned ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1); [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3)).

</details>

**Calico's side: a `BGPPeer` per rack.** A `BGPPeer` with `peerIP` and `asNumber` names a router
outside the cluster, and BIRD, the BIRD Internet Routing Daemon in each `calico-node` pod, opens
the session; its `nodeSelector` says which nodes peer with it. The k3s start scripts gave
every node a `topology.kubernetes.io/zone` label (`rack1` or `rack2`), so one peering per rack picks
exactly that rack's nodes:

| `BGPPeer` | `nodeSelector` | `peerIP` | `asNumber` |
|---|---|---|---|
| `rack1-leaf` | `topology.kubernetes.io/zone == 'rack1'` | `192.168.1.1` (leaf1) | 65101 |
| `rack2-leaf` | `topology.kubernetes.io/zone == 'rack2'` | `192.168.2.1` (leaf2) | 65102 |

**The leaf's side: trust nothing a server sends.** A leaf that accepts any route from a node lets one
mistake in the cluster pull data-center traffic into it. Each leaf gets a peer group for its rack's nodes, a named set of neighbors that share their settings, and an inbound filter. The leaves and the spine run Free Range Routing (FRR), whose lines for this are:

| FRR line | Means |
|---|---|
| `ip prefix-list K8S-PODS seq 10 permit 10.42.0.0/16 ge 26` | matches prefixes inside `10.42.0.0/16` that are `/26` or longer (`ge 26`: length greater than or equal to 26) |
| `route-map K8S-IN permit 10` / `match ip address prefix-list K8S-PODS` | a policy that lets those prefixes in; a route map denies everything it doesn't permit |
| `neighbor K8S peer-group` / `neighbor K8S remote-as 64512` | one group for all the rack's nodes, all in AS 64512 |
| `neighbor 192.168.1.10 peer-group K8S` | puts a node in the group, so it gets the group's settings |
| `neighbor K8S route-map K8S-IN in` | applies the filter to every route the nodes send |
| `neighbor K8S maximum-prefix 50` | at most 50 prefixes from each node; FRR closes the session if a node sends more |

## Part 1 — Peer the nodes with their leaves

**Why.** The route reflector shares the blocks among the nodes only. Routers between the racks need
them too, and the simplest teacher is the node that owns each block.

```show
title: Pod blocks spread through the fabric
text: Simulated. Each node announces its block to its own leaf, and the leaves pass them up and across.
simplifies: One UPDATE per block on each hop; the leaves' own routes to the nodes are left out. Blocks are from one run.
tables:
  "spine1: pod blocks":
    columns: [block, AS path, next hop]
    rows:
      - [none yet, —, —]
simulate:
  - caption: The route reflector's peering is gone, and each node opens an eBGP session with its own leaf. cp and w1 peer with leaf1, w2 with leaf2.
    ports:
      cp:eth1: {text: "AS 64512", tone: info}
      w1:eth1: {text: "AS 64512", tone: info}
      w2:eth1: {text: "AS 64512", tone: info}
  - caption: Each node announces its own block with AS path 64512. The leaf's inbound filter lets /26s inside 10.42.0.0/16 in.
    send:
      - {from: cp, to: leaf1, label: "UPDATE 10.42.242.64/26", color: "#2b8a3e"}
      - {from: w1, to: leaf1, label: "UPDATE 10.42.190.64/26", color: "#2b8a3e", at: 0.3}
      - {from: w2, to: leaf2, label: "UPDATE 10.42.80.192/26", color: "#2b8a3e", at: 0.6}
  - caption: The leaves announce the blocks to spine1, each with its own AS in front.
    send:
      - {from: leaf1, to: spine1, label: "65101 64512", color: "#1c7ed6"}
      - {from: leaf2, to: spine1, label: "65102 64512", color: "#1c7ed6", at: 0.4}
    tables:
      "spine1: pod blocks":
        del: [none yet]
        set:
          - [10.42.242.64/26, 65101 64512, 10.0.1.0 (leaf1)]
          - [10.42.190.64/26, 65101 64512, 10.0.1.0 (leaf1)]
          - [10.42.80.192/26, 65102 64512, 10.0.2.0 (leaf2)]
  - caption: spine1 passes each block on to the other leaf, so leaf1 now knows w2's block and leaf2 knows rack 1's.
    send:
      - {from: spine1, to: leaf2, label: "65001 65101 64512", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "65001 65102 64512", color: "#1c7ed6", at: 0.4}
```

**Predict.** Once every session is up, which routers will have a route to w2's block?

**Task 1.** Replace the route reflector with one peering per rack on the Calico side, then configure
the nodes as neighbors on both leaves.

```bash on:cp
calicoctl delete bgppeer peer-with-route-reflectors
calicoctl patch node cp -p '{"spec":{"bgp":{"routeReflectorClusterID":""}}}'
kubectl label node cp route-reflector-
calicoctl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata:
  name: rack1-leaf
spec:
  nodeSelector: topology.kubernetes.io/zone == 'rack1'
  peerIP: 192.168.1.1
  asNumber: 65101
---
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata:
  name: rack2-leaf
spec:
  nodeSelector: topology.kubernetes.io/zone == 'rack2'
  peerIP: 192.168.2.1
  asNumber: 65102
Y
```

| Piece | Does |
|---|---|
| `calicoctl delete bgppeer peer-with-route-reflectors` | removes the last lab's peering, so the nodes stop peering with cp |
| `patch node cp -p '…"routeReflectorClusterID":""…'` | clears cp's cluster ID: cp is an ordinary node again |
| `kubectl label node cp route-reflector-` | a label name ending in `-` removes that label |
| `---` | separates two objects in one YAML (YAML Ain't Markup Language) document stream |
| `peerIP`, `asNumber` | the leaf's address on the rack's Local Area Network (LAN) and its AS; the node peers from its own eth1 address |

The mesh stays off, as the last lab left it: the leaves are now the only peers. Next, leaf1:

```on:leaf1
configure terminal
ip prefix-list K8S-PODS seq 10 permit 10.42.0.0/16 ge 26
route-map K8S-IN permit 10
 match ip address prefix-list K8S-PODS
exit
router bgp 65101
 neighbor K8S peer-group
 neighbor K8S remote-as 64512
 neighbor K8S description Kubernetes nodes in rack 1 (Calico)
 neighbor 192.168.1.10 peer-group K8S
 neighbor 192.168.1.11 peer-group K8S
 address-family ipv4 unicast
  neighbor K8S route-map K8S-IN in
  neighbor K8S maximum-prefix 50
 exit-address-family
end
```

```vendors
ios-xe:
  cmd: |
    ip prefix-list K8S-PODS seq 10 permit 10.42.0.0/16 ge 26
    route-map K8S-IN permit 10
     match ip address prefix-list K8S-PODS
    router bgp 65101
     neighbor K8S peer-group
     neighbor K8S remote-as 64512
     neighbor 192.168.1.10 peer-group K8S
     neighbor 192.168.1.11 peer-group K8S
     neighbor K8S route-map K8S-IN in
     neighbor K8S maximum-prefix 50
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-15/configuration_guide/rtng/b_1715_rtng_9400_cg/configuring_bgp.html
```

`exit` leaves the route map before `router bgp`. `end` leaves configuration mode. leaf1 already has
`no bgp ebgp-requires-policy`, so it accepts eBGP sessions without a policy in both directions; the
inbound filter here is your own choice. Then the mirror image on leaf2, with one node:

```on:leaf2
configure terminal
ip prefix-list K8S-PODS seq 10 permit 10.42.0.0/16 ge 26
route-map K8S-IN permit 10
 match ip address prefix-list K8S-PODS
exit
router bgp 65102
 neighbor K8S peer-group
 neighbor K8S remote-as 64512
 neighbor K8S description Kubernetes nodes in rack 2 (Calico)
 neighbor 192.168.2.12 peer-group K8S
 address-family ipv4 unicast
  neighbor K8S route-map K8S-IN in
  neighbor K8S maximum-prefix 50
 exit-address-family
end
```

Now the sessions and the routes, at every level:

```on:leaf1
show bgp ipv4 unicast summary
show ip route 10.42.0.0/16 longer-prefixes
```

```text
BGP router identifier 10.255.0.11, local AS number 65101 VRF default vrf-id 0
BGP table version 11
RIB entries 17, using 2176 bytes of memory
Peers 3, using 50 KiB of memory
Peer groups 1, using 64 bytes of memory

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
192.168.1.10    4      64512         8        15       11    0    0 00:00:07            1        9 N/A
192.168.1.11    4      64512         8        15       11    0    0 00:00:07            1        9 N/A
10.0.1.1        4      65001        12        12       11    0    0 00:02:57            5        9 N/A

Total number of neighbors 3
```

```text
IPv4 unicast VRF default:
B>* 10.42.80.192/26 [20/0] via 10.0.1.1, eth1, weight 1, 00:00:01
B>* 10.42.190.64/26 [20/0] via 192.168.1.11, br0, weight 1, 00:00:06
B>* 10.42.242.64/26 [20/0] via 192.168.1.10, br0, weight 1, 00:00:06
```

```on:spine1
show ip route 10.42.0.0/16 longer-prefixes
```

```text
IPv4 unicast VRF default:
B>* 10.42.80.192/26 [20/0] via 10.0.2.0, eth2, weight 1, 00:00:01
B>* 10.42.190.64/26 [20/0] via 10.0.1.0, eth1, weight 1, 00:00:06
B>* 10.42.242.64/26 [20/0] via 10.0.1.0, eth1, weight 1, 00:00:06
```

```bash on:cp
calicoctl node status
```

```text
Calico process is running.

IPv4 BGP status
+--------------+---------------+-------+----------+-------------+
| PEER ADDRESS | PEER TYPE     | STATE | SINCE    | INFO        |
+--------------+---------------+-------+----------+-------------+
| 192.168.1.1  | node specific | up    | 03:03:43 | Established |
+--------------+---------------+-------+----------+-------------+

IPv6 BGP status
No IPv6 peers found.
```

### What happened

leaf1 has two new neighbors in AS 64512, cp and w1, each sending one prefix (`PfxRcd` 1), its
block, and receiving 9 from leaf1. Its routing table shows the blocks of its own rack through the
nodes, such as `10.42.190.64/26 via 192.168.1.11, br0`, and w2's through the spine,
`10.42.80.192/26 via 10.0.1.1, eth1`.

spine1 holds all three blocks, each learned over BGP from the
leaf of the rack that owns it: rack 1's via `10.0.1.0` (leaf1) on eth1, w2's via `10.0.2.0` (leaf2)
on eth2. On cp, `calicoctl node status` lists one peer, leaf1 at `192.168.1.1`, as `node specific`:
the `rack1-leaf` peering, which selects nodes by their zone label.

For the first time, the fabric itself knows where every pod block is. A packet with a pod address
can now be routed hop by hop, with no tunnel. Try it in Part 2.

```quiz
question: "A bug in the cluster makes w1 announce 0.0.0.0/0 to leaf1. What does leaf1 do with it?"
choices:
  - text: "Installs it, since w1 is a trusted BGP neighbor"
    why: "`K8S-IN` only permits prefixes inside 10.42.0.0/16 of length 26 or longer."
  - text: "Drops it on arrival: the route map denies everything the prefix list doesn't match"
    correct: true
    why: "A default route is not inside 10.42.0.0/16 with length 26 or more, so `K8S-IN` rejects it."
  - text: "Closes the session with w1 at once"
    why: "Only maximum-prefix closes the session, and one extra prefix is far below 50."
```

## Part 2 — Why rack 2 still can't reach rack 1

**Why.** Every router has the blocks now. Test the path from rack 2 before you trust it:

```bash on:cp
for p in a c; do
  kubectl exec b -- ping -c 2 -W 2 $(kubectl get pod $p -o jsonpath='{.status.podIP}')
done
```

```text
PING 10.42.190.65 (10.42.190.65): 56 data bytes

--- 10.42.190.65 ping statistics ---
2 packets transmitted, 0 packets received, 100% packet loss
command terminated with exit code 1
PING 10.42.242.68 (10.42.242.68): 56 data bytes

--- 10.42.242.68 ping statistics ---
2 packets transmitted, 0 packets received, 100% packet loss
command terminated with exit code 1
```

Something between b and rack 1 is missing. Compare what w2's leaf knows with what w2 installed:

```on:leaf2
show ip bgp
```

```text
BGP table version is 9, local router ID is 10.255.0.12, vrf id 0
Default local pref 100, local AS 65102
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.42.80.192/26  192.168.2.12                           0 64512 i
 *>  10.42.190.64/26  10.0.2.1                               0 65001 65101 64512 i
 *>  10.42.242.64/26  10.0.2.1                               0 65001 65101 64512 i
 *>  10.255.0.1/32    10.0.2.1                 0             0 65001 i
 *>  10.255.0.11/32   10.0.2.1                               0 65001 65101 i
 *>  10.255.0.12/32   0.0.0.0                  0         32768 i
 *>  192.168.1.0/24   10.0.2.1                               0 65001 65101 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  192.168.20.0/24  0.0.0.0                  0         32768 i

Displayed 9 routes and 9 total paths
```

```bash on:w2
ip route | grep 10.42
```

```text
blackhole 10.42.80.192/26 proto bird
10.42.80.193 dev califf6fc35a693 scope link metric 1024
```

leaf2 has all three blocks. Does it send rack 1's to w2? `advertised-routes` lists what leaf2 sends
one neighbor. Two details of FRR's output: `Next Hop` reads `0.0.0.0`, meaning leaf2 itself, and
the `Path` column leaves out the AS that leaf2 puts in front as the route leaves AS 65102, so w2
receives each path with one more `65102` at the start:

```on:leaf2
show ip bgp neighbors 192.168.2.12 advertised-routes
```

```text
BGP table version is 9, local router ID is 10.255.0.12, vrf id 0
Default local pref 100, local AS 65102
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.42.80.192/26  0.0.0.0                                0 64512 i
 *>  10.42.190.64/26  0.0.0.0                                0 65001 65101 64512 i
 *>  10.42.242.64/26  0.0.0.0                                0 65001 65101 64512 i
 *>  10.255.0.1/32    0.0.0.0                                0 65001 i
 *>  10.255.0.11/32   0.0.0.0                                0 65001 65101 i
 *>  10.255.0.12/32   0.0.0.0                  0         32768 i
 *>  192.168.1.0/24   0.0.0.0                                0 65001 65101 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  192.168.20.0/24  0.0.0.0                  0         32768 i

Total number of prefixes 9
```

**Investigate.** Read the `Path` column for w1's block on leaf2. Which AS did the route start in?
Which AS is w2 in? Use the rule from Concepts to decide what w2's BIRD does with it, and compare with
w2's `ip route` above.

```show
title: What w2 does with rack 1's blocks
text: Simulated. The UPDATE leaf2 sends w2 for w1's block, before and after the fix.
simplifies: One block; cp's block travels the same way. The AS paths follow RFC 4271 §5.1.2; the block is from one run.
tables:
  "w2: routes to rack 1's blocks":
    columns: [block, route]
    rows:
      - [10.42.190.64/26, none]
simulate:
  - caption: leaf2 sends w2 the route for w1's block. Leaving AS 65102 it puts 65102 in front, so the path reads 65102 65001 65101 64512.
    send:
      - from: leaf2
        to: w2
        label: "UPDATE 10.42.190.64/26"
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.190.64/26, AS path: 65102 65001 65101 64512}
        bad: [AS path]
        drop: "own AS 64512 in path"
  - caption: w2 is in AS 64512 too, and finds 64512 in the path. To BGP that is a loop, so BIRD discards the route. b's packets to a have no route on w2.
    ports:
      w2:eth1: {text: "no route to a", tone: bad}
  - caption: With as-override, leaf2 replaces each 64512 in the path with its own AS before it sends the route to the nodes in its peer group.
    send:
      - from: leaf2
        to: w2
        label: "UPDATE 10.42.190.64/26"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.190.64/26, AS path: 65102 65001 65101 65102}
        new: [AS path]
    tables: {"w2: routes to rack 1's blocks": {set: [[10.42.190.64/26, "via leaf2 (192.168.2.1)"]]}}
    ports:
      w2:eth1: {text: route installed, tone: ok}
  - caption: leaf1 does the same for cp and w1, so the replies find their way back. b reaches a across the fabric with no tunnel.
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "ICMP b → a", color: "#e8590c"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "reply a → b", color: "#c2255c", at: 2.2}
```

**How.** BIRD on w2 is right: by BGP's rules a route whose path already holds the receiver's AS is a
loop. Here it isn't one, because "AS 64512" is not one network but three separate nodes that happen
to share a number. You can fix it from either end:

| Fix | Where | What it does |
|---|---|---|
| `neighbor K8S as-override` | each leaf, for its `K8S` peer group | replaces the neighbor's AS (64512) in the path with the leaf's own AS before sending, so no node sees its own number |
| `numAllowedLocalASNumbers` | each Calico `BGPPeer` | lets BIRD accept routes with its own AS in the path that many times: FRR calls it `allowas-in`; Calico warns it switches loop prevention off |
| an AS per node or per rack | Calico node objects, `spec.bgp.asNumber` | gives nodes different AS numbers, so a block from one carries an AS the others don't have |

This lab uses the first: the leaves are the operator's routers, and the change stays out of the
cluster.

**Predict.** With the fix, which AS path will w2 receive for w1's block, and will w2 find a loop in it?

**Task 2.** Make each leaf override AS 64512 in the routes it sends to its rack's nodes.

```on:leaf1
configure terminal
router bgp 65101
 address-family ipv4 unicast
  neighbor K8S as-override
 exit-address-family
end
```

```on:leaf2
configure terminal
router bgp 65102
 address-family ipv4 unicast
  neighbor K8S as-override
 exit-address-family
end
```

`as-override` is a setting per neighbor and address family, so it goes under `address-family ipv4
unicast`, and naming the peer group sets it for every node in it. If w2's routes don't change within
a few seconds, `clear bgp ipv4 unicast * soft out` on the leaf sends every neighbor its routes again
without closing the sessions. Now look again:

```on:leaf2
show ip bgp neighbors 192.168.2.12 advertised-routes
```

```text
BGP table version is 9, local router ID is 10.255.0.12, vrf id 0
Default local pref 100, local AS 65102
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.42.80.192/26  0.0.0.0                                0 65102 i
 *>  10.42.190.64/26  0.0.0.0                                0 65001 65101 65102 i
 *>  10.42.242.64/26  0.0.0.0                                0 65001 65101 65102 i
 *>  10.255.0.1/32    0.0.0.0                                0 65001 i
 *>  10.255.0.11/32   0.0.0.0                                0 65001 65101 i
 *>  10.255.0.12/32   0.0.0.0                  0         32768 i
 *>  192.168.1.0/24   0.0.0.0                                0 65001 65101 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  192.168.20.0/24  0.0.0.0                  0         32768 i

Total number of prefixes 9
```

```bash on:w2
ip route | grep 10.42
```

```text
blackhole 10.42.80.192/26 proto bird
10.42.80.193 dev califf6fc35a693 scope link metric 1024
10.42.190.64/26 via 192.168.2.1 dev eth1 proto bird metric 2147483547
10.42.242.64/26 via 192.168.2.1 dev eth1 proto bird metric 2147483547
```

```bash on:cp
for p in a c; do
  kubectl exec b -- ping -c 2 -W 2 $(kubectl get pod $p -o jsonpath='{.status.podIP}')
done
```

```text
PING 10.42.190.65 (10.42.190.65): 56 data bytes
64 bytes from 10.42.190.65: seq=0 ttl=59 time=0.709 ms
64 bytes from 10.42.190.65: seq=1 ttl=59 time=0.318 ms

--- 10.42.190.65 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.318/0.513/0.709 ms
PING 10.42.242.68 (10.42.242.68): 56 data bytes
64 bytes from 10.42.242.68: seq=0 ttl=59 time=0.452 ms
64 bytes from 10.42.242.68: seq=1 ttl=59 time=0.405 ms

--- 10.42.242.68 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.405/0.428/0.452 ms
```

### What happened

Before the fix, leaf2's table held rack 1's blocks with path `65001 65101 64512`, learned from the
spine (`10.0.2.1`), and `advertised-routes` listed the same path for w2, so w2 received `65102 65001
65101 64512`. w2 is in AS 64512, so BIRD threw them away as loops, and w2 had only its own block's
blackhole and pod b's `/32`: b's pings to a and c got no reply.

Every router carried the route;
only the last one refused it. The same rule hit rack 1 inside the leaf: leaf1 sent cp's block to
w1 with 64512 in the path, so w1 dropped it too.

With `as-override`, `advertised-routes` lists rack 1's blocks as `65001 65101 65102`: leaf2 wrote
its own AS in place of 64512, and w2 receives `65102 65001 65101 65102`, which no longer holds
64512. (w2's own block shows as `65102` instead of `64512`.) w2 installs routes for rack 1's blocks
`via 192.168.2.1 dev eth1 proto bird`, and b reaches both a and c.

The replies arrive with `ttl=59`: five routers (the far node, leaf1,
spine1, leaf2 and w2) each took one off Linux's starting value of 64. A real
loop is still caught: if a route came back to leaf2, it would find 65102 in the path.

**Comparing the fixes.** Each one pays somewhere else:

- `as-override` keeps loop prevention everywhere except for the one AS you chose to hide, and it lives on the routers the network team owns.
- `numAllowedLocalASNumbers` on the nodes works the same way from the other side, but it switches the check off in every node's BIRD for those peers, which Calico's reference warns against using unless needed.
- Giving each node its own AS (`spec.bgp.asNumber`) needs no exception at all, at the price of many AS numbers to plan.
- One AS per rack is a middle way, but nodes in the same rack would still drop each other's blocks unless they also peer with each other.

Calico's design guide describes a "downward default" variant that strips
AS numbers on the way down for the same reason.

**What the RFCs and Calico's guide say about the trade.** RFC 7938 runs into the same problem when
it reuses private AS numbers on top-of-rack (ToR) switches, and chooses allowas-in on the
ToRs' upstream sessions. It notes that the feature is not standardized but widely available, and
argues that in its Clos (leaf-spine) fabric loops are no more likely, since every tier adds to the AS path and the top tier still refuses
routes with its own AS ([RFC 7938
§5.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.2)).

Calico's IP fabric guide states the
rule behind this: two networks that share an AS number are, to BGP, in the same AS, because
BGP can tell a local AS from a foreign one only by its number, and reusing a number for networks
that are not directly connected won't work without a lot of policy changes ([Calico: IP fabric
design](https://docs.tigera.io/calico/latest/reference/architecture/design/l3-interconnect-fabric)).
Part 2 showed exactly this: three nodes, one number.

```quiz
question: "Before the fix, leaf2's table had w1's block, but w2 had no route for it. Why?"
choices:
  - text: "`K8S-IN` on leaf2 filtered it out"
    why: "`K8S-IN` is inbound, on routes from the nodes; it doesn't filter what leaf2 sends to w2."
  - text: "The AS path w2 received held 64512, w2's own AS, so BIRD treated it as a loop and dropped it"
    correct: true
    why: "RFC 4271 §9.1.2: a route whose AS path contains the receiver's own AS is not used."
  - text: "w2 can't reach leaf2's address"
    why: "w2's session with leaf2 is up, and w2's own block reached the spine through it."
```

```quiz
question: "Instead of as-override, you give every node its own AS with spec.bgp.asNumber. Why does w2 now accept w1's block?"
choices:
  - text: "Because eBGP routes are never checked for loops"
    why: "Every BGP speaker checks the AS path for its own AS."
  - text: "Because the path now holds w1's AS, not w2's, so w2 finds no loop"
    correct: true
    why: "With distinct AS numbers, the receiver's own AS appears in a path only after a real loop."
  - text: "Because the leaves then strip the AS path"
    why: "Nothing strips the path; the numbers in it are just different from w2's."
```

## Part 3 — Walk one packet from rack 2 to rack 1

**Why.** Every router now has a route for every block, but a route table says where a packet would go, not that it went there. Following one packet from pod b to pod a, with a command that proves each hop, is how you find the hop that's wrong when one is.

```show
title: One packet from pod b to pod a
text: Simulated. Pod b on w2 pings pod a on w1; each router forwards by its longest matching route.
simplifies: The reply takes the same hops back and is left out. Addresses are from one run.
simulate:
  - caption: Pod b has only a default route, via 169.254.1.1, which w2 answers for with proxy ARP. The packet reaches w2 through b's veth.
    ports:
      w2:eth1: {text: "via 192.168.2.1", tone: info}
  - caption: w2's route for w1's block 10.42.190.64/26 points to its leaf. leaf2 learned the block from the spine, and the spine from leaf1.
    send:
      - {from: w2, to: leaf2, label: "→ 10.42.190.67", color: "#e8590c"}
      - {from: leaf2, to: spine1, label: "via 10.0.2.1", color: "#e8590c", at: 0.35}
      - {from: spine1, to: leaf1, label: "via 10.0.1.0", color: "#e8590c", at: 0.7}
  - caption: leaf1 has the block via w1 itself, 192.168.1.11. On w1, the /32 for pod a leads to a's veth.
    send:
      - {from: leaf1, to: w1, label: "via 192.168.1.11", color: "#e8590c"}
    ports:
      w1:eth1: {text: "/32 → a's veth", tone: ok}
```

Pod a is `10.42.190.67` in this run. Each hop and the command that proves it:

| Hop | Proof | Reads |
|---|---|---|
| pod b | `kubectl exec b -- ip route` and `ip neigh` | `default via 169.254.1.1`, and `169.254.1.1` at `ee:ee:ee:ee:ee:ee`, the address of every `cali…` veth: the node answers |
| w2 | `ip route get 10.42.190.67` on w2 | `via 192.168.2.1 dev eth1` |
| leaf2 | `show ip route 10.42.0.0/16 longer-prefixes` | `B>* 10.42.190.64/26 … via 10.0.2.1` |
| spine1 | the same | `B>* 10.42.190.64/26 … via 10.0.1.0` |
| leaf1 | the same | `B>* 10.42.190.64/26 … via 192.168.1.11, br0` |
| w1 | `ip route \| grep 10.42` on w1 | `10.42.190.67 dev caliacd53aa4120 scope link` |

**Observe.** `traceroute` asks each hop to answer in turn (each probe has a time to live one larger), so it lists the same path in one command:

```bash on:cp
kubectl exec b -- traceroute -n -w 2 -q 1 $(kubectl get pod a -o jsonpath='{.status.podIP}')
```

```text
traceroute to 10.42.190.67 (10.42.190.67), 30 hops max, 46 byte packets
 1  172.20.20.18  0.142 ms
 2  192.168.2.1  0.012 ms
 3  10.0.2.1  0.017 ms
 4  10.0.1.0  0.017 ms
 5  192.168.1.11  0.015 ms
 6  10.42.190.67  0.013 ms
```

`-n` prints addresses without looking up names, `-w 2` waits 2 seconds for each answer, and `-q 1` sends one probe per hop. Hop 1 is w2. It answers from `172.20.20.18`, its address on the lab's management network (eth0), because Linux picks the source address of its error message itself. Hops 2 to 5 are leaf2, spine1, leaf1 and w1, each with the address of the interface the probe came in on. No hop is a tunnel: the packet keeps pod b's and pod a's addresses all the way.

```quiz
question: "traceroute from b stops after hop 3 (10.0.2.1, spine1). Which table do you read first?"
choices:
  - text: "spine1's route for w1's block"
    correct: true
    why: "spine1 answered, so the packet got there; the next hop is spine1's choice, from its route to 10.42.190.64/26."
  - text: "w2's route for w1's block"
    why: "w2 already sent the packet on correctly: leaf2 and spine1 answered."
  - text: "Pod a's routes"
    why: "The packet never reached rack 1, so pod a hasn't been involved yet."
```

## Part 4 — Advertise Service addresses to the fabric

**Why.** Machines outside the cluster can now reach pods by their own addresses, but pods come and go. Clients want a Service address that stays the same. Calico can announce Service ranges over the same sessions, and for a Service with `externalTrafficPolicy: Local` it announces the exact address only from nodes that run one of its pods.

**How.** Calico's guide to advertising Service IPs uses three fields of the `default` BGPConfiguration:

| Field | Calico advertises |
|---|---|
| `serviceClusterIPs` | the ClusterIP range, from every node |
| `serviceExternalIPs` | ranges of external IPs, the same way |
| `serviceLoadBalancerIPs` | ranges of LoadBalancer addresses: the range from every node, and a `/32` for a Service with `externalTrafficPolicy: Local` only from nodes with an endpoint |

For `Local` Services the guide says the nodes advertise a `/32` (`/128` for IPv6) for the address; for `Cluster` every node advertises the range, and any node may forward to a pod on another node. Calico's kube-controllers also hand out LoadBalancer addresses (Calico's LoadBalancer IP address management) from an IP pool with `allowedUses: [LoadBalancer]`; the annotation `projectcalico.org/loadBalancerIPs` asks for a fixed one.

<details class="deeper"><summary>Going deeper: externalTrafficPolicy, and why the leaf needs the /32</summary>

- With `Cluster`, a node that gets a packet for the Service may send it on to a pod on another node, and translates the source address so the reply comes back through it. The client's address is lost, and the traffic may cross the fabric twice.
- With `Local`, a node forwards only to pods on itself, so a node with no endpoint would drop the packet. Kubernetes documents this; that's why Calico announces the `/32` only from nodes with an endpoint, and the fabric's longest match then picks one of those.
- The range (`/24` here) is still announced by every node, because the BGPConfiguration's `serviceLoadBalancerAggregation` is `Enabled` by default. With it `Disabled`, Calico announces each address on its own instead.

</details>

```show
title: Where 198.51.100.10 is announced from
text: Simulated. The LoadBalancer Service web has one pod, on w2, and externalTrafficPolicy Local.
simplifies: The ClusterIP range is left out; it is announced like the /24. Addresses are from one run.
tables:
  "spine1: 198.51.100.0/24":
    columns: [prefix, next hop]
    rows:
      - [none yet, —]
simulate:
  - caption: Every node announces the LoadBalancer range 198.51.100.0/24 to its leaf; the leaves pass it to spine1.
    send:
      - {from: cp, to: leaf1, label: "198.51.100.0/24", color: "#2b8a3e"}
      - {from: w1, to: leaf1, label: "198.51.100.0/24", color: "#2b8a3e", at: 0.2}
      - {from: w2, to: leaf2, label: "198.51.100.0/24", color: "#2b8a3e", at: 0.4}
    tables:
      "spine1: 198.51.100.0/24":
        del: [none yet]
        set:
          - [198.51.100.0/24, "10.0.1.0 and 10.0.2.0"]
  - caption: Only w2 runs a pod of web, so only w2 announces 198.51.100.10/32.
    send:
      - {from: w2, to: leaf2, label: "198.51.100.10/32", color: "#e8590c"}
      - {from: leaf2, to: spine1, label: "65102 64512", color: "#e8590c", at: 0.5}
    tables:
      "spine1: 198.51.100.0/24":
        set:
          - [198.51.100.10/32, 10.0.2.0 (leaf2)]
  - caption: The client sends to 198.51.100.10. The /32 is the longest match, so every router sends it toward w2.
    send:
      - {from: client, to: leaf2, label: "→ 198.51.100.10:80"}
      - {from: leaf2, to: w2, label: "/32 via w2", at: 0.5}
    ports:
      w2:eth1: {text: "pod web", tone: ok}
```

**Predict.** If the pod moves to w1, which router's route for `198.51.100.10/32` changes, and what happens to the `/24`?

**Task 3.** Advertise the ClusterIP range `10.43.0.0/16` and the LoadBalancer range `198.51.100.0/24`, give Calico a LoadBalancer pool, and run a Service `web` on `198.51.100.10` for a pod on w2. Then let the Service ranges in on both leaves.

```bash on:cp
calicoctl patch bgpconfiguration default -p '{"spec":{"serviceClusterIPs":[{"cidr":"10.43.0.0/16"}],"serviceLoadBalancerIPs":[{"cidr":"198.51.100.0/24"}]}}'
calicoctl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: IPPool
metadata: {name: lb}
spec: {cidr: 198.51.100.0/24, allowedUses: [LoadBalancer], ipipMode: Never, vxlanMode: Never}
Y
kubectl run web --image=busybox:1.36.1 --labels=app=web --overrides='{"spec":{"nodeName":"w2"}}' \
  -- sh -c 'mkdir -p /www && echo web > /www/index.html && exec httpd -f -p 80 -h /www'
kubectl apply -f - <<'Y'
apiVersion: v1
kind: Service
metadata:
  name: web
  annotations: {projectcalico.org/loadBalancerIPs: '["198.51.100.10"]'}
spec:
  type: LoadBalancer
  externalTrafficPolicy: Local
  selector: {app: web}
  ports: [{port: 80, targetPort: 80}]
Y
```

| Piece | Does |
|---|---|
| `calicoctl patch … -p '{…}'` | merges the JavaScript Object Notation (JSON) into the BGPConfiguration named `default` |
| `allowedUses: [LoadBalancer]` | the pool gives addresses only to LoadBalancer Services, never to pods |
| `--overrides='{"spec":{"nodeName":"w2"}}'` | places the pod on w2, skipping the scheduler |
| `httpd -f -p 80 -h /www` | busybox's web server, in the foreground (`-f`), on port 80, serving `/www` |

`K8S-IN` still lets only pod blocks in, so the leaves drop the Service routes. Add a second entry on both leaves (on leaf2 the same lines):

```on:leaf1
configure terminal
ip prefix-list K8S-SVC seq 10 permit 10.43.0.0/16
ip prefix-list K8S-SVC seq 20 permit 198.51.100.0/24 le 32
route-map K8S-IN permit 20
 match ip address prefix-list K8S-SVC
end
clear bgp ipv4 unicast * soft in
```

`le 32` allows every length from `/24` up to `/32` inside the range. `clear bgp … soft in` asks every neighbor to send its routes again (a route refresh), so the new policy is applied without closing a session.

**Observe.** The Service, then the routes:

```bash on:cp
kubectl get svc web -o wide
```

```text
NAME   TYPE           CLUSTER-IP      EXTERNAL-IP     PORT(S)        AGE   SELECTOR
web    LoadBalancer   10.43.231.254   198.51.100.10   80:32711/TCP   21s   app=web
```

```on:spine1
show ip route 198.51.100.0/24 longer-prefixes
```

```text
…
IPv4 unicast VRF default:
B>* 198.51.100.0/24 [20/0] via 10.0.1.0, eth1, weight 1, 00:00:45
  *                        via 10.0.2.0, eth2, weight 1, 00:00:45
B>* 198.51.100.10/32 [20/0] via 10.0.2.0, eth2, weight 1, 00:00:45
```

```on:leaf1
show ip bgp 10.43.0.0/16
```

```text
BGP routing table entry for 10.43.0.0/16, version 16
Paths: (2 available, best #1, table default)
  Advertised to peers:
  192.168.1.10 192.168.1.11 10.0.1.1
  64512
    192.168.1.10 from 192.168.1.10 (192.168.1.10)
      Origin IGP, valid, external, multipath, best (Older Path)
…
  64512
    192.168.1.11 from 192.168.1.11 (192.168.1.11)
      Origin IGP, valid, external, multipath
…
```

```bash on:client
wget -qO- -T 3 http://198.51.100.10/
```

```text
web
```

### What happened

The spine has the `/24` from both leaves and the `/32` only from leaf2, so the client's request went to w2, the one node with a pod of `web`. 

No task here moves the pod or changes the policy, so this is what a separate trial run of the lab showed. Moving the pod to w1 moved the `/32` to `via 10.0.1.0` within seconds, and the page then read `web-w1`. Switching the Service to `externalTrafficPolicy: Cluster` withdrew the `/32` and left only the `/24`.

leaf1 has two paths for `10.43.0.0/16`, from cp and from w1, both marked `multipath`, and installs both: an equal-cost multipath (ECMP) route.

<details class="deeper"><summary>Going deeper: reading <code>=</code> and <code>multipath</code> in FRR</summary>

- In `show ip bgp`, `*>` is the best path and `*=` a path that FRR also uses for multipath. leaf1 showed `*> 10.43.0.0/16 192.168.1.10` and `*= 192.168.1.11`; the route table then lists both next hops with `*`, the forwarding information base (FIB) flag.
- Paths tie for multipath when they are equal through BGP's decision steps up to the tie-breakers (same weight, local preference, AS path length, origin and Multi-Exit Discriminator (MED)). Without `bgp bestpath as-path multipath-relax`, FRR also wants the whole AS path to be the same; with it, an equal length is enough.
- leaf2 had `10.43.0.0/16` from w2 (`64512`) and from the spine (`65001 65101 64512`) with no `=`: the longer AS path lost, so rack 2's traffic stays in rack 2.
- `maximum-paths` under the address family limits how many paths are installed.

</details>

<details class="deeper"><summary>Going deeper: tagging Calico's routes with communities</summary>

- A BGP community is a tag on a route (RFC 1997: two 16-bit numbers written `aa:nn`; RFC 8092 large communities: `aa:nn:mm`). Routers match on it instead of on prefixes.
- Why communities exist: RFC 1997, by Ravi Chandra and Paul Traina of Cisco and Tony Li, August 1996, says control over which routes go where was then based only on prefixes or the AS path, and proposes grouping destinations so that routing decisions can use a group's identity, which it expects to simplify a speaker's configuration considerably ([RFC 1997, Introduction](https://www.rfc-editor.org/rfc/rfc1997.html)).
- Calico's BGPConfiguration has `communities` (a list of `name` and `value`) and `prefixAdvertisements` (a `cidr` and the communities to attach to routes in it). For example, tagging `198.51.100.0/24` with `65102:100` lets the leaves treat every Service route alike.
- On FRR, `bgp community-list standard SVC permit 65102:100` and `match community SVC` in a route map pick those routes up, for example to set a local preference or to keep them from leaving the data center.

</details>

```quiz
question: "You switch web to externalTrafficPolicy Cluster. What does spine1 hold for 198.51.100.0/24 and longer?"
choices:
  - text: "Only the /24, through both leaves"
    correct: true
    why: "With Cluster every node may forward to the pod, so Calico announces no /32; the trial showed the /32 gone and the /24 left."
  - text: "The /24, and a /32 from every node"
    why: "Calico announces the /32 only for Local Services, from nodes with an endpoint."
  - text: "Nothing: Cluster Services aren't advertised"
    why: "The range in serviceLoadBalancerIPs is advertised by every node either way."
```

## Part 5 — A node restarts: graceful restart

**Why.** calico-node restarts for an upgrade or a crash. When its BGP session drops, the leaf would normally withdraw every route the node sent, and the whole fabric would recalculate, though the node's pods kept running. BGP graceful restart (RFC 4724) lets the leaf keep those routes, marked stale, while the node's BGP speaker comes back.

**The problem the RFC names.** RFC 4724 starts from what a plain restart does: every peer sees the session go down and up, a "routing flap" that makes routers recompute routes, send updates and churn their forwarding tables, can spread across routing domains, and may cause brief forwarding blackholes or loops ([RFC 4724 §1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1)).

Its answer rests on one observation: a speaker can often keep forwarding while its BGP process restarts, as calico-node's pods keep running here. The cost is in the other direction: for up to the restart time, the router that waits forwards on routes it can't confirm.

<details class="deeper"><summary>Going deeper: who wrote graceful restart</summary>

RFC 4724, on graceful restart, was published in January 2007 by Srihari Sangli, Enke Chen, Rex Fernando, John Scudder and Yakov Rekhter ([RFC 4724](https://www.rfc-editor.org/rfc/rfc4724.html)).

</details>

**How.** Each side announces the Graceful Restart capability in its `OPEN` message, with a **restart time**: how long the peer should wait for it to come back. When the session drops, the other side, the **helper**, keeps the routes as stale. When the session is up again, the restarting speaker sends its routes and an End-of-RIB marker; routes not sent again are then removed. If it isn't back within the restart time, the helper removes them all.

| Side | Setting | Here |
|---|---|---|
| Calico (BIRD) | `maxRestartTime` on the BGPPeer, default 120 s | the restart time w2 announces to leaf2 |
| FRR | global GR mode | `Helper`, FRR's default: it keeps a peer's routes but doesn't restart gracefully itself |
| FRR | `bgp graceful-restart stalepath-time` | how long stale routes are kept after the session is back, 360 s here |

```show
title: leaf2 keeps w2's routes while calico-node restarts
text: Simulated. The calico-node pod on w2 is deleted, and the DaemonSet starts a new one.
simplifies: One route stands for w2's three. Times are from one run.
tables:
  "leaf2: 10.42.80.192/26":
    columns: [state, next hop]
    rows:
      - ["*> valid, best", 192.168.2.12]
simulate:
  - caption: The session between w2 and leaf2 drops. leaf2 is a helper, and w2 announced a restart time, so leaf2 keeps the route and marks it stale.
    ports:
      w2:eth1: {text: "session down", tone: bad}
    tables:
      "leaf2: 10.42.80.192/26":
        set:
          - ["S> stale, still used", 192.168.2.12]
  - caption: The new calico-node's BIRD opens the session again, with the R bit set (it has restarted) and the F bit (it kept forwarding).
    ports:
      w2:eth1: {text: "session up", tone: ok}
    send:
      - {from: w2, to: leaf2, label: "OPEN, GR: R, F", color: "#1c7ed6"}
  - caption: w2 sends its routes and End-of-RIB. leaf2 clears the stale mark; nothing was withdrawn in the fabric.
    send:
      - {from: w2, to: leaf2, label: "UPDATEs, End-of-RIB", color: "#2b8a3e"}
    tables:
      "leaf2: 10.42.80.192/26":
        set:
          - ["*> valid, best", 192.168.2.12]
```

**Predict.** After Task 4, what will leaf2 report as the restart time it received from w2?

**Task 4.** Make rack 2's node ask its leaf to wait up to 300 seconds:

```bash on:cp
calicoctl patch bgppeer rack2-leaf -p '{"spec":{"maxRestartTime":"300s"}}'
```

The capability travels in the `OPEN` message, so BIRD opens the session again to announce the new time. Then restart calico-node on w2 and read leaf2 straight away:

```bash on:cp
kubectl -n kube-system delete pod -l k8s-app=calico-node --field-selector spec.nodeName=w2 --wait=false
```

`-l` picks the pod by label and `--field-selector spec.nodeName=w2` the one on w2; `--wait=false` returns at once.

```on:leaf2
show ip bgp
show bgp neighbors 192.168.2.12 graceful-restart
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 S>  10.42.80.192/26  192.168.2.12                           0 64512 i
 *>  10.42.190.64/26  10.0.2.1                               0 65001 65101 64512 i
 *>  10.42.242.64/26  10.0.2.1                               0 65001 65101 64512 i
 S>  10.43.0.0/16     192.168.2.12                           0 64512 i
…
 S>  198.51.100.0/24  192.168.2.12                           0 64512 i
…
```

```text
…
Global BGP GR Mode :  Helper

BGP neighbor is 192.168.2.12
    Local GR Mode: Helper*
    Remote GR Mode: Restart
    R bit: True
    N bit: False
    Timers:
      Configured Restart Time(sec): 120
      Received Restart Time(sec): 300
…
    IPv4 Unicast:
      F bit: True
…
```

### What happened

leaf2 kept w2's three routes with `S>`: stale, and still the best, so still used for forwarding. The new session was already up (the summary read `00:00:01`), with the R bit set because w2's speaker had restarted and the F bit because it says it kept its forwarding state. Read again a minute later, the routes were back to `*>` once w2 had sent them and End-of-RIB.

Before the restart, both bits were `False`, and the received restart time was `120`, Calico's default, until Task 4 made it `300`. `Helper*` means leaf2 inherits the global mode.

```quiz
question: "w2's calico-node crashes and stays down for 10 minutes, with maxRestartTime 300s. What does leaf2 do?"
choices:
  - text: "Keeps w2's routes as stale for the whole 10 minutes"
    why: "The helper waits only as long as the announced restart time for the session to return."
  - text: "Keeps them as stale for up to 300 seconds, then removes them, since no session came back"
    correct: true
    why: "RFC 4724: if the session isn't re-established within the restart time, the helper deletes the stale routes."
  - text: "Removes them at once, because the pods are gone"
    why: "The pods keep running; graceful restart is there because the data path can outlive the BGP speaker."
```

## Summary

- Peering each node with its own leaf over eBGP teaches the whole fabric where every pod block lives, so pod packets cross the racks with no tunnel.
- A leaf doesn't trust what a server announces. Yours let in only prefixes inside the pod pool, from the length of a block upward, and at most 50 of them per node.
- Each AS adds its own number to the front of the AS path, and a router that finds its own number in a route's path drops the route as a loop.
- All nodes share one AS, so rack 1's blocks reached w2 with w2's own AS in the path, and w2 dropped routes that every router in the fabric carried.
- You fixed it on the leaves, which now replace the nodes' AS with their own before sending. Accepting the local AS on the nodes, or giving nodes different AS numbers, are the other two ways, each with its own cost.
- A path is proved hop by hop: read each router's route for the block, then follow one packet with traceroute.
- Calico can announce Service ranges over the same sessions. For a Service whose external traffic policy is Local, only nodes with one of its pods announce the exact address, and the longest match sends clients there.
- With graceful restart a leaf keeps a restarting node's routes, marked stale, until the node has sent them again or the restart time runs out.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Top-of-rack leaf | the router at the top of a rack that the rack's nodes connect to and peer with | Concepts |
| Peer group | a named set of BGP neighbors on a router that share their settings | Concepts, Part 1 |
| Inbound filter | the route map and prefix list that decide which of a neighbor's routes are accepted | Concepts, Part 1 |
| Maximum prefix | the number of prefixes a neighbor may send before the router closes the session | Concepts, Part 1 |
| AS path | the list of ASes a route has crossed, the newest first | Concepts |
| Loop prevention | not using a route whose AS path holds the router's own AS | Concepts, Part 2 |
| AS override | a leaf replacing the neighbor's AS in the path with its own before it sends a route | Part 2 |
| Allowas-in | accepting routes that hold the router's own AS, up to a set number of times | Part 2 |
| External traffic policy | the Service setting that decides whether any node or only nodes with a pod of the Service handle outside traffic | Part 4 |
| Equal-cost multipath (ECMP) | installing several equally good paths to one prefix at once | Part 4 |
| Graceful restart | keeping a peer's routes while its BGP speaker restarts | Part 5 |
| Helper | the side that keeps the restarting peer's routes as stale | Part 5 |

## Verify

```console
labctl check calico-fabric-bgp-tor
```

## Security lens

- Every node is now a BGP speaker into the fabric. Without `K8S-IN`, anyone who can edit Calico's
  IP pools or BGP settings could announce `0.0.0.0/0` or another team's prefix and pull its traffic into the
  cluster. Notice it: `show ip bgp neighbors 192.168.1.10 received-routes` on a leaf (with `neighbor
  K8S soft-reconfiguration inbound`) shows what a node tried to announce, filtered or not.
- `as-override` hides AS 64512 from the nodes. Use it only on the peer group of your own cluster,
  never on sessions with other networks, where the loop check protects you.
- Service advertisement widens what a node may announce. Keep the Service ranges in their own prefix list (`K8S-SVC`), exactly the ranges in the BGPConfiguration, so a wrong LoadBalancer pool can't announce someone else's addresses.
- Stop surprises: keep `maximum-prefix` on every node session, set a BGP password on both ends (the
  `BGPPeer`'s `password` and FRR's `neighbor … password`), and limit who may edit `BGPPeer` objects.

## Further consideration

1. Pod addresses are now real routes in the data center. What would you filter, and where, so that
   only some networks can reach the pods directly?
2. Each node announces one `/26` per block. With 500 nodes and several blocks each, what does that
   do to the leaves' and the spine's tables, and how could the leaves aggregate them?
3. With `externalTrafficPolicy: Local`, two pods on w1 and one on w2 each get an equal share of the fabric's traffic per node, not per pod. How would that skew the load, and what could even it out?
4. Graceful restart keeps routes that may no longer be true. When would you rather the leaf withdrew them at once, and which setting would you change?

**Answers.** These restate what the lesson taught; the lab itself doesn't test them.

1. Traffic can only reach a pod through a router that has a route to its block, so the places to filter are the routers that carry the blocks, the leaves and the spine. The lab builds only the inbound side: the leaves' inbound route map, which decides what they accept from the nodes. The lab doesn't build the other direction, which would limit what the leaves and the spine pass on.
2. Each block is one route on every leaf and on the spine, so the tables grow with the number of blocks, not pods. The lesson doesn't cover aggregating on the leaves. What it does show is the first defense: a block already stands for many pods, which is why Calico hands out blocks and not single addresses.
3. A node that has a pod of the Service announces the address, and the fabric's equal-cost multipath spreads traffic over the nodes announcing it. With Local, a node forwards only to pods on itself, so the two pods on w1 share what w1 gets while the one pod on w2 gets all of what w2 gets: each of w1's pods carries half the load of w2's. Spreading the pods evenly over the nodes evens it out. With the Cluster policy any node may forward to a pod on another node, but it translates the client's source address and the traffic may cross the fabric twice.
4. When the node can't be trusted to come back, or its routes are known to be wrong: while the leaf waits, it forwards on routes it can't confirm for up to the restart time. A shorter restart time is the setting to change: Calico's maxRestartTime on the BGPPeer, which the node announces to the leaf, as Task 4 raised it to 300 seconds from the default of 120.

## Reference

- [Calico: configure BGP peering](https://docs.tigera.io/calico/latest/networking/configuring/bgp): peering with top-of-rack routers through a `BGPPeer` with `peerIP`, `asNumber` and `nodeSelector`, disabling the mesh, a per-node AS with `spec.bgp.asNumber`, default AS 64512 (Concepts, Parts 1 and 2)
- [Calico: BGPPeer resource](https://docs.tigera.io/calico/latest/reference/resources/bgppeer): `peerIP`, `asNumber`, `nodeSelector`, `numAllowedLocalASNumbers` and its loop-prevention warning, `password` (Concepts, Part 2, Security lens)
- [Calico: node resource](https://docs.tigera.io/calico/latest/reference/resources/node): `spec.bgp.asNumber`, `routeReflectorClusterID` (Task 1, Part 2)
- [Calico: IP fabric design](https://docs.tigera.io/calico/latest/reference/architecture/design/l3-interconnect-fabric): the AS per rack and AS per compute server models, the downward default model that removes AS numbers so routes are installed, BGP's AS path loop behavior (Concepts, Part 2)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor PEER as-override`, `allowas-in`, `maximum-prefix`, peer groups, `route-map … in`, `bgp ebgp-requires-policy`, `clear bgp … soft out` (Concepts, Tasks 1 and 2)
- [FRR: filtering](https://docs.frrouting.org/en/latest/filter.html): `ip prefix-list … ge` (Concepts)
- [RFC 4271 §5.1.2, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html): prepending the AS to AS_PATH on eBGP, excluding routes whose path contains the local AS (Concepts, Part 2)
- [k3s: server and agent options](https://docs.k3s.io/cli/agent): `--node-label`, used for the zone labels (Concepts)
- [Calico: advertise Kubernetes service IP addresses](https://docs.tigera.io/calico/latest/networking/configuring/advertise-service-ips): `serviceClusterIPs`, `serviceExternalIPs`, `serviceLoadBalancerIPs`, `/32` from nodes with an endpoint for `externalTrafficPolicy: Local` (Part 4)
- [Calico: BGP configuration resource](https://docs.tigera.io/calico/latest/reference/resources/bgpconfig): the service fields, `serviceLoadBalancerAggregation`, `communities` and `prefixAdvertisements` (Part 4)
- [Calico: LoadBalancer IP address management](https://docs.tigera.io/calico/latest/networking/ipam/service-loadbalancer): an IP pool with `allowedUses: [LoadBalancer]`, the `projectcalico.org/loadBalancerIPs` annotation (Task 3)
- [Kubernetes: external traffic policy](https://kubernetes.io/docs/reference/networking/virtual-ips/#external-traffic-policy): `Local` and `Cluster` (Part 4)
- [Calico: BGPPeer resource, maxRestartTime](https://docs.tigera.io/calico/latest/reference/resources/bgppeer): the graceful-restart time, default 120 s (Part 5)
- [FRR: BGP graceful restart and multipath](https://docs.frrouting.org/en/stable-10.4/bgp.html): helper mode, `show bgp neighbors … graceful-restart`, `stalepath-time`, `bgp bestpath as-path multipath-relax`, `maximum-paths`, `bgp community-list`, `clear bgp … soft in` (Parts 4 and 5)
- [RFC 4724](https://www.rfc-editor.org/rfc/rfc4724.html): Graceful Restart for BGP, the restart time, R and F bits, End-of-RIB, stale routes (Part 5)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html) and [RFC 8092](https://www.rfc-editor.org/rfc/rfc8092.html): BGP communities and large communities (Part 4)
- [RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1), Lougheed and Rekhter, June 1989: the AS list enough to build a graph of AS connectivity and prune loops (Concepts, Going deeper)
- [RFC 4271 §3, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): the AS list enough to build a graph of AS connectivity and prune loops; accepting one's own AS outside the document's scope (Concepts, Going deeper)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html), Lapukhov (Facebook), Premji (Arista Networks) and Mitchell, August 2016: external BGP as the only data center routing protocol and its advantages (§5.1), Private Use ASNs 64512–65534 (§5.2.1), allowas-in for reused ASNs, not standardized, loops no more likely in a Clos (§5.2.2) (Introduction, Concepts, Part 2)
- [RFC 6996](https://www.rfc-editor.org/rfc/rfc6996.html), Mitchell, July 2013: the Private Use AS ranges (Concepts)
- [Calico: IP fabric design, IP fabric design considerations](https://docs.tigera.io/calico/latest/reference/architecture/design/l3-interconnect-fabric): AS puddling, two regions with one AS number are one AS, reuse needing many policy changes (Part 2)
- [RFC 4724 §1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1), Sangli, Chen, Fernando, Scudder and Rekhter, January 2007: routing flaps on restart, churn, transient blackholes and loops, preserving forwarding state (Part 5, Going deeper)
- [RFC 1997, Introduction](https://www.rfc-editor.org/rfc/rfc1997.html), Chandra, Traina and Li, August 1996: policy by prefix or AS path, grouping destinations to simplify configuration (Part 4)
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html): `-n`, `-w`, `-q` (Part 3)
