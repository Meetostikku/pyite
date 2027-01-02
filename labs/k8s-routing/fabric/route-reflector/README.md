# A route reflector instead of the full mesh

## Introduction

**Where this series is.** `calico-primer` tells Calico's story: each node routes for its own pods and shares their blocks with the Border Gateway Protocol (BGP). So far in the `calico-fabric` series every node has had a BGP session with every other node, and `calico-fabric-encap` ended with no envelope in the default pool, so those sessions now carry the routes the pods depend on.

**The problem this lab solves.** All of Calico's nodes share one autonomous system (AS) by default, so their sessions are internal BGP (iBGP), and BGP doesn't pass a route learned from one iBGP peer on to another. Every pair of nodes needs its own session, a *full mesh*, and for $n$ nodes that is $n(n-1)/2$ sessions. Calico's documentation calls the mesh fine for about 100 nodes or fewer and recommends route reflectors beyond that. Concepts explains the rule and the arithmetic.

**The full mesh is as old as BGP.** The very first BGP specification, Request for Comments (RFC) 1105 by K. Lougheed and Y. Rekhter in June 1989, already said that BGP gateways inside one AS must have direct sessions with each other, forming a complete graph ([RFC 1105 §2](https://www.rfc-editor.org/rfc/rfc1105.html#section-2)). RFC 4271 keeps the assumption that every BGP speaker in an AS keeps iBGP with every other ([RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3)).

**Who designed route reflection.** T. Bates and R. Chandra of Cisco first published it in 1996, and it became RFC 4456 in 2006; `calico-primer`, "BGP inside the cluster: the full mesh and route reflectors", tells that story.

**Where this lab fits.** This is the third of four labs in the `calico-fabric` series. You make cp a route reflector, move every node onto it and switch the full mesh off, with the same routes as before. `calico-fabric-bgp-tor` starts from there and moves the nodes' sessions to their own racks' leaves, so the fabric learns the blocks too. `bgp-ibgp-route-reflection-route-reflection` covers route reflection between routers in more depth.

## Before you start

- `calico-fabric-encap` ended with no encapsulation in the default pool; this lab starts there, with pods `a` (w1), `b` (w2) and `c` (cp). Its other two pools, `vxlan` and `cross`, and their pods `va`, `vb`, `xa` and `xb` are still there until Task 1 removes them.
- `bgp-ibgp-route-reflection-route-reflection` teaches route reflection between routers in depth: reflectors, clients and clusters.

This lab explains again everything it uses from those lessons, starting with what a full mesh of sessions is and why the nodes need one.

## Scenario

Every node now learns the other nodes' pod blocks over the Border Gateway Protocol (BGP), from a
session with every other node. Three nodes need three sessions; the cluster is planned to grow to
hundreds of nodes, and the session count grows much faster than the node count. In this lab you make
the control-plane node `cp` a route reflector, peer every node with it, and then switch the full mesh
off. The routes stay the same, with one session per node.

| Node | Role | Address | Autonomous system (AS) |
|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | 65001 |
| `leaf1` | rack 1 leaf; bridge `br0` for cp, w1 and reg | `192.168.1.1/24` br0, `10.0.1.0/31` eth1 | 65101 |
| `leaf2` | rack 2 leaf | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3, `10.0.2.0/31` eth1 | 65102 |
| `cp` | control plane, rack 1; pod `c`; the route reflector (Task 2) | `192.168.1.10/24` eth1 | 64512 (Calico) |
| `w1` | worker, rack 1; pod `a` | `192.168.1.11/24` eth1 | 64512 (Calico) |
| `w2` | worker, rack 2; pod `b` | `192.168.2.12/24` eth1 | 64512 (Calico) |
| `reg` | lab registry | `192.168.1.5/24` eth1 | — |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — |

Pod blocks are `/26`s from `10.42.0.0/16`, for example cp `10.42.242.64/26`, w1 `10.42.190.64/26`
and w2 `10.42.80.192/26` (yours differ). This default Internet Protocol (IP) pool uses no encapsulation.

## Concepts for this lab

**The node-to-node mesh is internal BGP.** By default every Calico node is in AS 64512, so every
session between two nodes is internal BGP (iBGP): both ends are in the same AS. BGP has a rule for
that case (Request for Comments (RFC) 4271 §9.2): a router never passes a route it learned from one
iBGP peer on to another iBGP peer.

RFC 4271 states the rule without giving a reason. Its effect is that no route takes a
second iBGP hop, which matters because a speaker never changes the AS path between iBGP peers
(RFC 4271 §5.1.2), so the path alone couldn't show a route going in a circle.

The cost: every node must hear every other node's blocks first-hand, so every
pair needs its own session. That is a *full mesh*; Calico's own name for it is the node-to-node mesh.

The full mesh isn't a Calico quirk: the first BGP specification, RFC 1105, already asked for direct sessions between all BGP gateways inside one AS ([RFC 1105 §2](https://www.rfc-editor.org/rfc/rfc1105.html#section-2)).

**It grows with the square.** For n nodes a full mesh is $n(n-1)/2$ sessions (RFC 4456 §1), and
each node keeps $n-1$ of them:

| Nodes | Sessions in the mesh | Sessions on each node |
|---|---|---|
| 3 | 3 | 2 |
| 10 | 45 | 9 |
| 100 | 4950 | 99 |

Calico's documentation calls the full mesh fine for "say 100 nodes or less" and recommends route
reflectors beyond that.

**A route reflector** (RFC 4456) is an iBGP router allowed to break the rule for its *clients*. A route
from a client is reflected to all other clients (and to non-clients); a route from a non-client is
reflected to the clients.

Think of a group chat with a moderator: instead of everyone phoning
everyone, each person phones the moderator, who repeats each message to the rest. Unlike a real
moderator, the reflector changes nothing that matters for forwarding: the next hop stays the node that
owns the block, so pod packets never pass through the reflector.

**What it was designed for.** RFC 4456 lists three design criteria: it must be simple to configure
and understand, a network must be able to move to it from a full mesh without changing its topology
or AS, and routers that don't understand reflection must keep working in the same AS without losing routes ([RFC 4456 §3](https://www.rfc-editor.org/rfc/rfc4456.html#section-3)). The easy transition
is what Task 2 and Task 3 rely on: the reflector is added beside the mesh, and the mesh goes last.

**Why the next hop is left alone.** RFC 4456 says a reflector should not change the NEXT_HOP (the router to send the traffic to), AS_PATH, LOCAL_PREF or Multi-Exit Discriminator (MED) attributes of the routes it reflects, because
changing them could cause routing loops ([RFC 4456 §10](https://www.rfc-editor.org/rfc/rfc4456.html#section-10)).

It also names the trade-off of the design: a reflector passes on only its best path, so each client
sees one path per prefix, and in some topologies the clients may choose differently than a full mesh
would have ([RFC 4456 §11](https://www.rfc-editor.org/rfc/rfc4456.html#section-11)).

**Loop protection for reflected routes.** A reflector adds two attributes to a route it reflects:

| Attribute | Holds | A router drops the route if |
|---|---|---|
| ORIGINATOR_ID | the BGP Identifier of the router the route came from inside the AS | it is its own identifier (RFC 4456 §8) |
| CLUSTER_LIST | the cluster IDs of every reflector the route passed | its own cluster ID is already in it |

A *cluster* is a reflector and its clients. Its 4-byte cluster ID is set on the reflector; reflectors
that serve the same clients share one ID, so they discard each other's copies (RFC 4456 §7).

**Calico's three settings.** In Calico a node becomes a route reflector when its node object has
`spec.bgp.routeReflectorClusterID`, typically an unused IPv4 address. Who peers with whom is a
`BGPPeer` object with two selectors:

| `BGPPeer` field | Value here | Means |
|---|---|---|
| `nodeSelector` | `all()` | every node gets this peering |
| `peerSelector` | `route-reflector == 'true'` | its peers are the nodes with that label |

A selector is a small expression over node labels, and Calico's node labels are the Kubernetes node
labels. The full mesh is a switch in the `BGPConfiguration` named `default`: `nodeToNodeMeshEnabled`.
Calico's documentation warns that turning the mesh off breaks pod networking until other peerings
exist, which is why Task 2 builds the new sessions first.

## Part 1 — Remove the encap step's extra pools

**Why.** The `vxlan` and `cross` pools served their purpose in `calico-fabric-encap`. Left in place, their blocks and routes (`10.44.` and `10.45.`) sit in every node's table next to the default pool's, and the rest of the series works with `10.42.0.0/16` only. Removing what an experiment added, and checking that it is gone, is good practice on any cluster.

**How.** Calico's guide to migrating between IP pools removes the pods that use a pool before deleting it: a running pod keeps its address. Once a pool is deleted, Calico releases its blocks, and Felix, Calico's agent on each node, removes the routes to them.

```show
title: Two pools go away
text: Simulated. The pods of the vxlan and cross pools are deleted, then the pools themselves.
simplifies: Three of w2's five routes into the two pools stand for all of them, on every node. Blocks are from one run.
tables:
  "w2: routes outside 10.42.0.0/16":
    columns: [block, pool]
    rows:
      - [10.44.80.192/26, vxlan]
      - [10.45.80.192/26, cross]
      - [10.44.190.64/26, vxlan]
simulate:
  - caption: kubectl deletes va, vb, xa and xb. Their addresses go back to the blocks, but the blocks still belong to the nodes.
    ports:
      w2:eth1: {text: "pods gone", tone: info}
  - caption: calicoctl deletes the pools vxlan and cross. Calico releases their blocks, and Felix removes the routes to them.
    tables:
      "w2: routes outside 10.42.0.0/16":
        del: [10.44.80.192/26, 10.45.80.192/26, 10.44.190.64/26]
        set:
          - [none, —]
```

**Predict.** After the pools are gone, which pools will `calicoctl get ippool` list?

**Task 1.** Delete the encap step's pods `va`, `vb`, `xa` and `xb`, then its pools `vxlan` and `cross`.

```bash on:cp
kubectl delete pod va vb xa xb
calicoctl delete ippool vxlan
calicoctl delete ippool cross
```

`kubectl delete pod` takes several names at once and waits until each pod has stopped. `calicoctl delete ippool <name>` deletes one pool by its name.

**Observe.** Read the pools, then a node's routes outside the default pool:

```bash on:cp
calicoctl get ippool -o wide
```

```text
NAME                  CIDR           NAT    IPIPMODE   VXLANMODE   DISABLED   DISABLEBGPEXPORT   SELECTOR   ASSIGNMENTMODE
default-ipv4-ippool   10.42.0.0/16   true   Never      Never       false      false              all()      Automatic
```

```bash on:w2
ip route | grep -E '10[.]4[45][.]'
ip -o link show | grep -c vxlan.calico
```

```text
0
```

`grep -E '10[.]4[45][.]'` matches `10.44.` and `10.45.` (`[.]` is a literal dot, `[45]` either digit); it prints nothing here. `grep -c` counts the matching lines instead of printing them.

### What happened

`calicoctl get ippool` lists only `default-ipv4-ippool`, and `grep` finds nothing on w2: no block, blackhole or Virtual Extensible LAN (VXLAN) route of the two pools is left, and with no VXLAN pool any more, Felix removed the `vxlan.calico` interface too (the count is `0`). The default pool's routes are untouched, so pods a, b and c kept their addresses and their reach.

## Part 2 — Read the mesh, then add a route reflector

**Why.** Before you change the sessions, count them where they live: in BIRD, the BIRD Internet
Routing Daemon inside each `calico-node` pod.

```bash on:w2
calicoctl node status
```

`calicoctl node status` asks the local calico-node for its BGP sessions, so it shows only the node
you run it on; that is why this block runs on w2.

```text
Calico process is running.

IPv4 BGP status
+--------------+-------------------+-------+----------+-------------+
| PEER ADDRESS | PEER TYPE         | STATE | SINCE    | INFO        |
+--------------+-------------------+-------+----------+-------------+
| 192.168.1.10 | node-to-node mesh | up    | 03:01:48 | Established |
| 192.168.1.11 | node-to-node mesh | up    | 03:01:48 | Established |
+--------------+-------------------+-------+----------+-------------+

IPv6 BGP status
No IPv6 peers found.
```

The same sessions, as BIRD itself lists them. `birdcl` is BIRD's command-line client in the
`calico-node` container, talking to BIRD over its control socket:

```bash on:cp
pod=$(kubectl -n kube-system get pod -l k8s-app=calico-node --field-selector spec.nodeName=w2 -o name)
kubectl -n kube-system exec $pod -c calico-node -- birdcl -s /var/run/calico/bird.ctl show protocols
```

| Piece | Does |
|---|---|
| `-l k8s-app=calico-node --field-selector spec.nodeName=w2 -o name` | finds the one calico-node pod running on w2 and prints it as `pod/<name>` |
| `exec $pod -c calico-node --` | runs the rest inside that pod's `calico-node` container |
| `birdcl -s /var/run/calico/bird.ctl` | BIRD's client, pointed at the control socket Calico's BIRD listens on |
| `show protocols` | one line per BIRD protocol: the BGP sessions, plus BIRD's own helpers for static routes, the kernel's routing table and interfaces |

```text
BIRD v0.3.3+birdv1.6.8 ready.
name     proto    table    state  since       info
static1  Static   master   up     03:01:45
kernel1  Kernel   master   up     03:01:45
device1  Device   master   up     03:01:45
direct1  Direct   master   up     03:01:45
Mesh_192_168_1_10 BGP      master   up     03:01:47    Established
Mesh_192_168_1_11 BGP      master   up     03:01:47    Established
```

**How.** Three changes, all on cp: give cp a cluster ID, label it, and add one `BGPPeer` that peers
every node with every node carrying the label. Calico's documentation notes that a node with a cluster
ID leaves the full mesh at once, so for a moment cp has sessions only through the new peering.

```show
title: From a full mesh to a route reflector
text: The BGP sessions between the three nodes; each session is a TCP connection to port 179 that crosses the fabric like any other traffic.
simplifies: Sessions only; the OPEN and KEEPALIVE messages are left out. The table lists each session once.
tables:
  "BGP sessions":
    columns: [session, type]
    rows:
      - ["cp – w1", node-to-node mesh]
      - ["cp – w2", node-to-node mesh]
      - ["w1 – w2", node-to-node mesh]
simulate:
  - caption: Today every pair of nodes has its own iBGP session, 3 for 3 nodes. Each node tells the other two its block directly.
    send:
      - {path: [w2, leaf2, spine1, leaf1, cp], label: "BGP · mesh", color: "#1c7ed6"}
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "BGP · mesh", color: "#1c7ed6", at: 0.4}
      - {path: [cp, leaf1, w1], label: "BGP · mesh", color: "#1c7ed6", at: 0.8}
  - caption: cp gets routeReflectorClusterID 244.0.0.1. A node with a cluster ID leaves the mesh, so its two mesh sessions close.
    tables: {"BGP sessions": {del: ["cp – w1", "cp – w2"]}}
    ports:
      cp:eth1: {text: "RR · 244.0.0.1", tone: info}
  - caption: The label route-reflector=true and the BGPPeer peer-with-route-reflectors give every node a session with cp. w1 and w2 are now cp's clients.
    send:
      - {path: [w2, leaf2, spine1, leaf1, cp], label: "BGP · node specific", color: "#2b8a3e"}
      - {path: [w1, leaf1, cp], label: "BGP · node specific", color: "#2b8a3e", at: 0.4}
    tables: {"BGP sessions": {set: [["cp – w1", node specific (reflector)], ["cp – w2", node specific (reflector)]]}}
  - caption: w1 and w2 still have their mesh session with each other. Switching the mesh off is Task 3.
    ports:
      w2:eth1: {text: "2 sessions", tone: info}
```

**Predict.** After Task 2, how many BGP sessions will w2 have, and of which types?

**Task 2.** Make cp a route reflector, and peer every node with it.

```bash on:cp
calicoctl patch node cp -p '{"spec":{"bgp":{"routeReflectorClusterID":"244.0.0.1"}}}'
kubectl label node cp route-reflector=true --overwrite
calicoctl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata:
  name: peer-with-route-reflectors
spec:
  nodeSelector: all()
  peerSelector: route-reflector == 'true'
Y
```

| Piece | Does |
|---|---|
| `calicoctl patch node cp -p '…'` | sets one field in Calico's node object for cp: `spec.bgp.routeReflectorClusterID`. `244.0.0.1` is in the reserved `240.0.0.0/4` range, so it can never clash with a real address |
| `kubectl label node cp route-reflector=true --overwrite` | adds the label to the Kubernetes node, which Calico reads as a node label; `--overwrite` makes the command safe to run twice |
| `calicoctl apply -f - <<'Y' … Y` | creates (or updates) the object written between the two `Y` lines; `-f -` reads it from standard input |
| `apiVersion: projectcalico.org/v3`, `kind: BGPPeer` | the object's type, one of Calico's own |
| `name: peer-with-route-reflectors` | any name; Task 1 of the next lab deletes it by this name |

Now read the sessions again, on w2 and on cp:

```bash on:w2
calicoctl node status
```

```text
Calico process is running.

IPv4 BGP status
+--------------+-------------------+-------+----------+-------------+
| PEER ADDRESS | PEER TYPE         | STATE | SINCE    | INFO        |
+--------------+-------------------+-------+----------+-------------+
| 192.168.1.11 | node-to-node mesh | up    | 03:01:48 | Established |
| 192.168.1.10 | node specific     | up    | 03:03:01 | Established |
+--------------+-------------------+-------+----------+-------------+

IPv6 BGP status
No IPv6 peers found.
```

```bash on:cp
calicoctl node status
calicoctl get node cp -o yaml
```

```text
Calico process is running.

IPv4 BGP status
+--------------+---------------+-------+----------+-------------+
| PEER ADDRESS | PEER TYPE     | STATE | SINCE    | INFO        |
+--------------+---------------+-------+----------+-------------+
| 192.168.1.11 | node specific | up    | 03:03:01 | Established |
| 192.168.2.12 | node specific | up    | 03:03:01 | Established |
+--------------+---------------+-------+----------+-------------+

IPv6 BGP status
No IPv6 peers found.
```

```text
apiVersion: projectcalico.org/v3
kind: Node
metadata:
  annotations:
    ...
  creationTimestamp: "2026-12-24T03:01:11Z"
  labels:
    beta.kubernetes.io/arch: arm64
    beta.kubernetes.io/instance-type: k3s
    beta.kubernetes.io/os: linux
    failure-domain.beta.kubernetes.io/zone: rack1
    kubernetes.io/arch: arm64
    kubernetes.io/hostname: cp
    kubernetes.io/os: linux
    node-role.kubernetes.io/control-plane: "true"
    node.kubernetes.io/instance-type: k3s
    route-reflector: "true"
    topology.kubernetes.io/zone: rack1
  name: cp
  resourceVersion: "862"
  uid: f85868a0-4425-47f2-a740-6771e440256d
spec:
  addresses:
  - address: 192.168.1.10/24
    type: CalicoNodeIP
  - address: 192.168.1.10
    type: InternalIP
  bgp:
    ipv4Address: 192.168.1.10/24
    routeReflectorClusterID: 244.0.0.1
  interfaces:
  - addresses:
    - 172.20.20.35
    name: eth0
  - addresses:
    - 192.168.1.10
    name: eth1
  orchRefs:
  - nodeName: cp
    orchestrator: k8s
status:
  podCIDRs:
  - 10.42.0.0/24
```

### What happened

w2 lists two sessions, both `Established`: `node-to-node mesh` with w1 (`192.168.1.11`), up since
before the change, and `node specific` with cp (`192.168.1.10`), up only since Task 2. Calico calls a
peering from a `BGPPeer` with a `nodeSelector` `node specific`, even when the selector is `all()`.

cp left the mesh when it got its cluster ID, and the new `BGPPeer` brought it back as every node's
peer. cp's own list shows w1 and w2, both `node specific`; Calico skips the peering of cp with
itself, although `all()` selects cp too. Its node object now carries the label `route-reflector:
"true"` and `routeReflectorClusterID: 244.0.0.1` under `spec.bgp`.

cp's BIRD now reflects. w2 still hears w1's block twice, once from w1 over the mesh and once
reflected by cp, and both copies carry the same next hop, `192.168.1.11`. Nothing in the data plane
changed.

```quiz
question: "Why does Calico's mesh need a session between every pair of nodes in the first place?"
choices:
  - text: "BIRD can only hold two sessions per peer address"
    why: "BIRD has no such limit; the limit is a BGP rule."
  - text: "Within one AS, a router never passes a route learned from one iBGP peer to another, so every node must hear every block first-hand"
    correct: true
    why: "RFC 4271 §9.2 forbids re-advertising iBGP routes to iBGP peers, unless the router is a route reflector."
  - text: "Each session carries only one pod block"
    why: "One session carries every block a node has, in as many UPDATE messages as it needs."
```

## Part 3 — Switch the full mesh off

**Why.** With the reflector in place, the mesh sessions only repeat what cp already reflects. Turn
them off, and every node keeps a single session.

**How.** `nodeToNodeMeshEnabled: false` in the `BGPConfiguration` named `default` tells confd, which writes BIRD's configuration from Calico's settings, to drop
the mesh peers from every node's BIRD configuration. The object may not exist yet: Calico uses its
defaults when it is missing, such as AS 64512 for every node. Writing `asNumber: 64512` keeps that
default and makes it visible.

```show
title: w1's block reaches w2 through the reflector
text: The BGP UPDATE for w1's block once the mesh is off, with the attributes cp adds when it reflects it.
simplifies: One block and one UPDATE each way; the session setup and w2's own block going the other way are left out.
scene:
  type: ladder
  parties: [{w1: "w1 (client)"}, {cp: "cp (reflector)"}, {w2: "w2 (client)"}]
  from: "calico-fabric-route-reflector, route-reflector/solution, RFC 4456 §8; the block is an example"
simulate:
  - caption: The mesh is switched off. w1 and w2 lose their direct session; each keeps only its session with cp.
    mark: {w1: {text: "1 session", tone: info}, w2: {text: "1 session", tone: info}}
  - caption: w1 announces its own block to its one peer, cp, with itself as next hop.
    send:
      - {from: w1, to: cp, label: "UPDATE 10.42.190.64/26", pdu: {proto: BGP UPDATE, NLRI: 10.42.190.64/26, Next hop: 192.168.1.11, AS path: (empty)}}
  - caption: cp is a route reflector and w1 is its client, so cp passes the route on to its other client, w2. It adds ORIGINATOR_ID (w1) and its own cluster ID in CLUSTER_LIST, and leaves the next hop alone.
    send:
      - {from: cp, to: w2, label: "UPDATE 10.42.190.64/26 (reflected)", pdu: {proto: BGP UPDATE, NLRI: 10.42.190.64/26, Next hop: 192.168.1.11, Originator: w1, Cluster list: 244.0.0.1}, new: [Originator, Cluster list]}
  - caption: w2's BIRD keeps w1's address as the route's next hop. w2 reaches 192.168.1.11 through leaf2, so the kernel route reads via 192.168.2.1. Pod packets from w2 would go toward w1, never through cp.
    mark: {w2: {text: "via 192.168.2.1", tone: ok}}
```

**Predict.** Once the mesh is off, will w2 still have a route to w1's block, and which router's
address will be its next hop?

**Task 3.** Switch the node-to-node mesh off.

```bash on:cp
calicoctl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPConfiguration
metadata:
  name: default
spec:
  nodeToNodeMeshEnabled: false
  asNumber: 64512
Y
```

The name `default` matters: it is the one cluster-wide BGP configuration Calico reads. Give BIRD a
few seconds to close the mesh sessions, then look on w2:

```bash on:w2
calicoctl node status
ip route | grep 10.42
```

```text
Calico process is running.

IPv4 BGP status
+--------------+---------------+-------+----------+-------------+
| PEER ADDRESS | PEER TYPE     | STATE | SINCE    | INFO        |
+--------------+---------------+-------+----------+-------------+
| 192.168.1.10 | node specific | up    | 03:03:00 | Established |
+--------------+---------------+-------+----------+-------------+

IPv6 BGP status
No IPv6 peers found.
```

```text
blackhole 10.42.80.192/26 proto bird
10.42.80.193 dev califf6fc35a693 scope link metric 1024
10.42.190.64/26 via 192.168.2.1 dev eth1 proto bird metric 1024
10.42.242.64/26 via 192.168.2.1 dev eth1 proto bird metric 1024
```

And the reflector's view of the three blocks, in BIRD on cp:

```bash on:cp
pod=$(kubectl -n kube-system get pod -l k8s-app=calico-node --field-selector spec.nodeName=cp -o name)
kubectl -n kube-system exec $pod -c calico-node -- birdcl -s /var/run/calico/bird.ctl show route
```

`show route` lists BIRD's own routing table: each prefix, its next hop, and in brackets the BIRD
protocol it came from, with the time. `*` marks the route BIRD uses.

```text
BIRD v0.3.3+birdv1.6.8 ready.
0.0.0.0/0          via 172.20.20.1 on eth0 [kernel1 03:01:47] * (10)
10.42.190.64/26    via 192.168.1.11 on eth1 [Node_192_168_1_11 03:03:01] * (100/0) [i]
10.42.242.68/32    dev calidbc51878acf [kernel1 03:02:41] * (10)
10.42.242.64/26    blackhole [static1 03:01:46] * (200)
10.42.242.64/32    dev cali895327835a3 [kernel1 03:01:47] * (10)
10.42.242.65/32    dev cali11f8c36e61b [kernel1 03:01:47] * (10)
192.168.0.0/16     via 192.168.1.1 on eth1 [kernel1 03:01:47] * (10)
192.168.1.0/24     dev eth1 [direct1 03:01:46] * (240)
172.20.20.0/24     dev eth0 [direct1 03:01:46] * (240)
10.42.80.192/26    via 192.168.1.1 on eth1 [Node_192_168_2_12 03:03:01 from 192.168.2.12] * (100/?) [i]
10.255.0.0/24      via 192.168.1.1 on eth1 [kernel1 03:01:47] * (10)
```

### What happened

w2 has one session, `node specific`, to cp, and no `node-to-node mesh` line. Its routes to the
other two blocks are still there, `proto bird`, now learned through cp: `10.42.190.64/26` and
`10.42.242.64/26`, both `via 192.168.2.1 dev eth1`. That gateway is leaf2, not cp.

A route
reflector leaves the next hop alone, so the routes still name the owner nodes, `192.168.1.11` and
`192.168.1.10`; BIRD resolves those addresses through w2's own route to the fabric, which leads to
leaf2, the same as with the mesh.

cp's BIRD table shows the same thing from the reflector's side. w1's block came from the session
`Node_192_168_1_11` with next hop `192.168.1.11`, on cp's own Local Area Network (LAN).

w2's
block came from `Node_192_168_2_12` (`from 192.168.2.12`), but its next hop reads `192.168.1.1`, leaf1: BIRD
resolved w2's address through cp's route to `192.168.0.0/16`. The sessions are named `Node_…` now,
not `Mesh_…` as in Part 2. cp's own block is the blackhole from `static1`, and its pods' `/32`s come
from `kernel1`.

The number to remember: with a reflector, each client keeps one session per reflector, whatever the
cluster's size. The fabric still knows no pod block, so a pod packet from w2 to rack 1 still dies
at leaf2, the way c's packets to b died at leaf1 in the last lab; the reflector only changed how the
nodes learn from each other.

One reflector is also one point of failure (RFC 4456 §7): if cp stops, every client loses its only
session and, after BGP's hold time (how long a router waits without a message from its peer), its routes. RFC 4456 allows several reflectors in one cluster
with the same cluster ID, so a client keeps its routes while one of them is down.

```quiz
question: "w2's route to w1's block is now learned from cp. Where does a pod packet from w2 to a pod on w1 go first?"
choices:
  - text: "To cp, the route reflector, which forwards it to w1"
    why: "A reflector reflects routes, not packets; it doesn't change the next hop."
  - text: "To leaf2, because the route's next hop is still w1's address and w2 reaches that address through leaf2"
    correct: true
    why: "Route reflection keeps the original next hop, 192.168.1.11; w2's kernel route reads via 192.168.2.1 because that is w2's way to w1's address. The data path is the same as with the mesh."
  - text: "Straight to w1, over a direct link"
    why: "w1 is in the other rack; w2 has no link to it, only to leaf2."
```

```quiz
question: "You add a second reflector, w1, for the same clients. Why give it the same cluster ID, 244.0.0.1?"
choices:
  - text: "So each reflector discards copies reflected by the other, which would otherwise carry its own cluster ID in CLUSTER_LIST"
    correct: true
    why: "RFC 4456 §7: reflectors in one cluster share a CLUSTER_ID, so a route already reflected inside the cluster is ignored."
  - text: "Calico refuses two different cluster IDs in one cluster"
    why: "Different IDs are allowed; they just make each reflector a cluster of its own."
  - text: "The cluster ID must equal the AS number"
    why: "The cluster ID is a 4-byte value, written like an IPv4 address, independent of the AS number."
```

## Summary

- A route learned from one iBGP peer is never passed on to another iBGP peer, so nodes in one AS need a session between every pair: a full mesh.
- The mesh grows with the square of the node count, $n(n-1)/2$ sessions. Calico's documentation recommends route reflectors beyond about 100 nodes.
- A route reflector may pass its clients' routes on, so each client needs only one session per reflector.
- The reflector leaves the next hop alone. After you switched the mesh off, w2's routes still led through its own leaf toward the node that owns each block, not through cp.
- ORIGINATOR_ID and CLUSTER_LIST keep a reflected route from circling. Reflectors that serve the same clients share one cluster ID.
- The order matters: you added the reflector's sessions beside the mesh first and switched the mesh off last, because pod networking breaks when no peering is left.
- One reflector is a single point of failure, and it changes only how the nodes learn from each other. The fabric still knows no pod block.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| iBGP | internal BGP: a session between two routers in the same AS | Concepts |
| Full mesh | a session between every pair of nodes; Calico calls it the node-to-node mesh | Concepts, Part 2 |
| Route reflector | an iBGP router allowed to pass its clients' routes on to other iBGP peers | Concepts, Part 2 |
| Client | a router that peers with the reflector and gets the reflected routes | Concepts |
| Cluster ID | a 4-byte number that names a reflector and its clients | Concepts |
| ORIGINATOR_ID | the attribute that names the router a reflected route came from inside the AS | Concepts, Part 3 |
| CLUSTER_LIST | the attribute that lists the cluster IDs of the reflectors a route has passed | Concepts, Part 3 |
| Selector | an expression over node labels that picks which nodes a peering applies to | Concepts, Part 2 |

## Verify

```console
labctl check calico-fabric-route-reflector
```

## Security lens

- The reflector now tells every node where every pod block is. Whoever controls cp's BIRD, or can
  edit `BGPPeer` and `BGPConfiguration` objects, can reroute pod traffic across the cluster. Stop
  it: only cluster administrators may edit Calico's BGP objects.
- Labels pick the reflectors. Anyone who can label a node `route-reflector=true` adds a peer that
  every node trusts. Notice it: `kubectl get nodes -l route-reflector=true`. Stop it: restrict who may
  label nodes.
- BGP sessions between nodes have no password by default. Notice unexpected peers with
  `calicoctl node status` on each node. Stop it: set a password on the `BGPPeer` (its `password`
  field, from a Kubernetes Secret).

## Further consideration

1. cp is both the control plane and the only route reflector. What happens to pod routing when cp
   is rebooted for an upgrade, and how would you avoid it?
2. A route reflector never forwards pod packets. What does it need, then: processor time, memory, or bandwidth,
   and how does that grow with the number of nodes and blocks?

## Reference

- [Calico: configure BGP peering](https://docs.tigera.io/calico/latest/networking/configuring/bgp): the iBGP full mesh by default, "100 nodes or less", AS 64512 by default, route reflectors with `routeReflectorClusterID` (an unused IPv4 address), the `route-reflector=true` label and the `all()` / `route-reflector == 'true'` peering, leaving the mesh at once, disabling the mesh with `nodeToNodeMeshEnabled` only after replacement peerings exist (Concepts, Parts 2 and 3)
- [Calico: BGPPeer resource](https://docs.tigera.io/calico/latest/reference/resources/bgppeer): `nodeSelector`, `peerSelector`, global versus node-specific peerings, `password` (Concepts, Security lens)
- [Calico: BGPConfiguration resource](https://docs.tigera.io/calico/latest/reference/resources/bgpconfig): the `default` object, `nodeToNodeMeshEnabled`, `asNumber` (Part 3)
- [Calico: migrate from one IP pool to another](https://docs.tigera.io/calico/latest/networking/ipam/migrate-pools): remove the workloads that use a pool, then delete it (Task 1)
- [Calico: node resource](https://docs.tigera.io/calico/latest/reference/resources/node): `spec.bgp.routeReflectorClusterID` (Task 2)
- [Calico: calicoctl node status](https://docs.tigera.io/calico/latest/reference/calicoctl/node/status): runs against the local calico-node only (Part 2)
- [Calico: troubleshooting commands](https://docs.tigera.io/calico/latest/operations/troubleshoot/commands): `birdcl` and `show route` inside a calico-node pod, peer types in `calicoctl node status` (Parts 2 and 3)
- [RFC 4271 §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2): routes from internal peers are not re-advertised to internal peers (the RFC gives no reason); §5.1.2: the AS path is not modified toward internal peers (Concepts)
- [RFC 4456 §1, §6, §7, §8](https://www.rfc-editor.org/rfc/rfc4456.html): $n(n-1)/2$ sessions in a full mesh, reflection rules, the cluster and its CLUSTER_ID, a single reflector as a single point of failure, ORIGINATOR_ID and CLUSTER_LIST (Concepts, Parts 2 and 3)
- [RFC 1105 §2](https://www.rfc-editor.org/rfc/rfc1105.html#section-2), Lougheed and Rekhter, June 1989: BGP gateways in one AS forming a complete graph (Introduction, Concepts)
- [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): all BGP speakers in an AS assumed to keep iBGP with each other (Introduction)
- [RFC 4456 §3, §10, §11, §14](https://www.rfc-editor.org/rfc/rfc4456.html#section-3), Bates, Chen and Chandra, April 2006: the design criteria and their origin, attributes a reflector must leave unchanged, only the best path reflected; the earlier RFC 1966 (June 1996, Bates and Chandra) and RFC 2796 (April 2000) (Introduction, Concepts)
- [RFC 1112 §4](https://www.rfc-editor.org/rfc/rfc1112.html#section-4): the `240.0.0.0/4` class E range, reserved (Task 2)
