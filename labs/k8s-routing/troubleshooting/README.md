# Calico troubleshooting

## Introduction

**Where this module is.** `calico-primer` tells Calico's story: each node routes for its own pods and shares their blocks with the Border Gateway Protocol (BGP). The `calico-fabric` series built a cluster that way, ending in `calico-fabric-bgp-tor` with each node peering with its own rack's leaf and no envelope around pod packets. This lab runs that cluster.

**What this lab is for.** A routed pod network has many layers and more than one owner: Kubernetes and the container runtime on each node, Calico's parts, the BGP sessions between the nodes and the leaves, and the fabric's own routing. A symptom shows up at one end, and its cause can sit in any of those layers. Here you practice working tickets on such a network: reproduce the problem from the side that reported it, read each layer's own evidence, and fix the cause where it lives, within the owners' house rules.

**Where this lab fits.** This is the module's last lab, after `calico-dual-stack`. `cni-troubleshooting` is a warm-up for the same method, one layer down, at the network plugin's call.

## Before you start

- `calico-primer`: how Calico routes pods' Internet Protocol (IP) traffic: its parts (Felix, the BIRD Internet Routing Daemon (BIRD), confd, the Container Network Interface (CNI) and IP address management (IPAM) plugins), IP pools carved into blocks, and the ways Calico shares blocks over the Border Gateway Protocol (BGP).
- The `calico-fabric` series: `calico-fabric-install`, `calico-fabric-encap`, `calico-fabric-route-reflector` and `calico-fabric-bgp-tor`. This lab runs the cluster you built there, in its last shape (each node peering with its own leaf, no encapsulation), and doesn't teach those steps again.
- `cni-troubleshooting` is a good warm-up for the method: start from the side that reported the ticket, read each layer's own error, fix the cause where it lives.

You should be comfortable with kubectl on the cluster side (pods, nodes, events, logs) and with reading BGP and routing tables on an FRR router. Concepts below repeats what each part does, how to read it and when a change takes effect.

## Scenario

You run the pod network of a three-node k3s cluster in two racks of a small FRR leaf-spine fabric. The platform team built it exactly as in the `calico-fabric` series: Calico v3.33.1 with its images from the lab registry node `reg`, one IP pool with no encapsulation, the full node-to-node mesh off, and each rack's nodes peering over BGP with their own top-of-rack leaf, so the fabric itself carries every pod block. Users on the client Local Area Network (LAN) behind leaf2 open pages served straight from pod addresses. This week three tickets came in:

1. **Ticket 1, team platform:** "We added w2 in rack 2 on Monday. It joined the cluster, but `kubectl get nodes` has shown it `NotReady` ever since, and pods scheduled on it never start. cp and w1 are fine."
2. **Ticket 2, team shop:** "Users on the client LAN can't open the shop page at `http://10.42.10.10/`. It just times out. The shop pod on w1 is `Running` and we didn't change it."
3. **Ticket 3, team reports:** "Users can't open the reports page at `http://10.42.20.20/` either. Our pod is on w2, so we waited for platform to sort w2 out, but now it's `Running` and the page still doesn't open for anyone."

Work Ticket 1 first: until w2 is healthy, the reports pod can't start, and Ticket 3 can't be seen for what it is.

Calico and the tickets' pods are set up in the background a minute or two after the nodes register (its log is `/var/log/pyite-tickets.log` on cp). Your job: find each fault at its cause, fix it there, and confirm the fix from the side that reported it. Every fault is a real misconfiguration of the kind a platform or network team makes when it adds a node or a rack; no image, program or pod definition is broken.

Each router is its own Autonomous System (AS), and every IP address below is fixed by the lab.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `spine1` | FRR spine, AS 65001 | `eth1` `10.0.1.1/31` → leaf1, `eth2` `10.0.2.1/31` → leaf2; `lo` `10.255.0.1` | eBGP to both leaves |
| `leaf1` | FRR leaf, rack 1, AS 65101 | `eth1` `10.0.1.0/31` → spine1; `br0` `192.168.1.1/24` (rack 1 LAN over `eth2` cp, `eth3` w1, `eth4` reg); `lo` `10.255.0.11` | gateway for cp, w1 and reg; peer group `K8S` (remote AS 64512) with inbound route map `K8S-IN` |
| `leaf2` | FRR leaf, rack 2, AS 65102 | `eth1` `10.0.2.0/31` → spine1; `eth2` `192.168.2.1/24` (rack 2 LAN), `eth3` `192.168.20.1/24` (users' LAN); `lo` `10.255.0.12` | gateway for w2 and client; peer group `K8S` (remote AS 64512) with inbound route map `K8S-IN` |
| `cp` | k3s control plane, rack 1 (`topology.kubernetes.io/zone=rack1`) | `eth1` `192.168.1.10/24` | where you run `kubectl` and `calicoctl get …`; Calico AS 64512 |
| `w1` | k3s worker, rack 1 (`zone=rack1`) | `eth1` `192.168.1.11/24` | pod `shop` at `10.42.10.10` (Ticket 2); Calico AS 64512 |
| `w2` | k3s worker, rack 2 (`zone=rack2`) | `eth1` `192.168.2.12/24` | pod `reports` at `10.42.20.20` (Tickets 1 and 3); Calico AS 64512 |
| `reg` | lab registry node (the Distribution registry) | `eth1` `192.168.1.5/24` | serves Calico's images on Hypertext Transfer Protocol (HTTP) port 5000 |
| `client` | a user's machine outside the cluster | `eth1` `192.168.20.100/24` | routes `10.42.0.0/16` through leaf2 |

Pods get addresses from the pool `10.42.0.0/16`, handed out in blocks per node, with IP-in-IP and Virtual Extensible LAN (VXLAN) both `Never`. The cluster's BGP configuration (`default`) turns the node-to-node mesh off and gives every node AS 64512. Two BGPPeer resources pick the nodes by their zone label: `rack1-leaf` (nodes in `rack1`, peer `192.168.1.1`) and `rack2-leaf` (nodes in `rack2`, peer `192.168.2.1`).

Because both racks use the same AS, the leaves rewrite it with `as-override` on the way out, as in `calico-fabric-bgp-tor`. The shop and reports pods ask for their addresses with Calico's `cni.projectcalico.org/ipAddrs` annotation, so the users' bookmarks always point at the same place.

How the platform team builds a node, from one start script for all three:

- k3s with `--flannel-backend=none` and `--disable-network-policy`, its node address on `eth1`, a zone label for the rack, and a default route to the rack LAN's gateway on the leaf.
- Images: containerd is told, in `/etc/rancher/k3s/registries.yaml`, to fetch quay.io's images from the lab registry, and k3s runs with `--disable-default-registry-endpoint`, so it never falls back to quay.io itself (there is no internet here). The images the tickets' pods use (BusyBox) were imported when the node image was built, so they need no pull.
- Calico's manifest, unchanged except for the pool's prefix and `IP_AUTODETECTION_METHOD=interface=eth1`, so calico-node takes the node's address from `eth1`. The Maximum Transmission Unit (MTU) is left to Calico's auto-detection, and the kernel's `rp_filter` settings are the node image's defaults.
- The node container's mounts are made shared (`mount --make-rshared /`) before k3s starts, because calico-node mounts parts of `/sys` with bidirectional propagation.

**House rules.** The fabric and the cluster have owners, and every fix must keep their design:

- `reg`, its images and Calico's manifest serve cp and w1 as they are: leave them unchanged. The shop and reports pods keep their definitions, addresses and nodes.
- Each leaf keeps its AS (65101, 65102) and its peer group `K8S` for its rack's nodes in AS 64512, with `maximum-prefix 50`; spine1 keeps its configuration.
- Both leaves keep the inbound route map `K8S-IN` on the peer group, and from the nodes they let in only prefixes inside the pod pool `10.42.0.0/16`.
- Pod addresses are routed by BGP: no static routes for them on the routers.

> **What's real here.** k3s 1.37, containerd, Calico v3.33.1 (calico-node with Felix, BIRD and confd), the registry and FRR 10.4 are the real programs, and every command works as it would on real machines. What differs is where they run: every node is a privileged container in PYITE's virtual machine, and the nodes share its Linux kernel. Each ticket's pod is pinned to the node the ticket names, so one open ticket doesn't spill into the others.

## Concepts for this lab

### Calico's moving parts, by symptom

A Calico ticket gets shorter when the first question is "which part of Calico is this about?", because each part fails in its own way and writes about it in its own place. From `calico-primer`, the parts are:

- **calico-node**, one pod per node (a DaemonSet in `kube-system`). Before its main container starts, its init containers install Calico's CNI plugin and its configuration on the node. Its main container runs **Felix**, which programs the node's routes and rules, **BIRD**, which shares the node's routes with its BGP peers, and **confd**, which watches Calico's datastore for BGP configuration (BGPConfiguration, BGPPeer, the nodes) and writes BIRD's configuration from it, telling BIRD to reload when it changes.
- **The IP pool and its blocks.** Calico's IPAM plugin hands each node one or more blocks out of the pool (by default each block is a /26 for IPv4), and a node advertises its blocks over BGP. From `calico-fabric-install`: a node also has a blackhole route for each block it owns, and a route per local pod to the pod's own virtual Ethernet (veth) interface.
- **The fabric.** Every router between two pods, or between a user and a pod, needs a route for the pod's block, learned over BGP and kept by that router's policy, the rules for which routes it accepts and passes on.

| Symptom | Part to suspect | First places to read |
|---|---|---|
| a node stays `NotReady`; calico-node on it isn't `Running` | calico-node never started, or one of its init containers is stuck | `kubectl -n kube-system get pods -o wide`, `kubectl -n kube-system describe pod <calico-node pod>`, `kubectl describe node <node>`, the node's own logs |
| calico-node runs but stays `0/1` | its readiness probe asks Felix and BIRD whether they are ready, and BIRD whether its BGP sessions are up | `kubectl -n kube-system logs <calico-node pod> -c calico-node`, `calicoctl node status` on the node |
| pods on one node can't be reached from outside the rack | that node's BGP session, what it advertises, or what the routers keep | `calicoctl node status` on the node, the leaf's `show bgp ipv4 unicast summary` and `show bgp neighbors <node address>` |
| a session is up, but a block is missing somewhere along the path | what each router accepts and passes on | each hop's routing table, and each router's policy and limits |
| the route is everywhere, yet packets still don't arrive, or only small ones do | the data path: the way back, source checks, packet size | `ip route get` on each end, `ping -s` with a large size, a capture on each side of a hop |

### What a node needs before calico-node runs

A node can join the cluster and show up in `kubectl get nodes` long before it can run a pod. Kubernetes marks it `Ready` only once the container runtime reports its pod network ready, and on a Calico node that happens only after calico-node's init containers have put Calico's CNI plugin and configuration in place. So calico-node itself is the first thing to read on a node that stays `NotReady`, and it depends on several things, any one of which stops it:

- **Its images.** Every container in calico-node's pod starts from an image that containerd must pull first. The kubelet asks containerd, over the Container Runtime Interface (CRI), to pull it; containerd works out which registry to ask from the image's name (`quay.io/calico/node:v3.33.1` lives on the registry host `quay.io`) and from the node's registry configuration. In k3s that is `/etc/rancher/k3s/registries.yaml`: a `mirrors:` entry lists the endpoints containerd tries for a registry host, and with `--disable-default-registry-endpoint` it never falls back to the real registry. The k3s documentation says to configure the file on each node that should use the mirror.
- **Its host mounts.** calico-node mounts parts of the node's file system, some with bidirectional mount propagation, which needs the node's mounts to be shared. When a mount can't be made, the kubelet reports it as an event on the pod and the container never starts.
- **The API server.** calico-node reads and writes Calico's datastore through the Kubernetes application programming interface (API), at the `kubernetes` Service's address. A node that can't reach it runs calico-node but never finishes starting it.
- **Its own address.** calico-node picks the node's IP address by the method in `IP_AUTODETECTION_METHOD` (Calico's default is `first-found`, the first valid address on the first interface; this cluster uses `interface=eth1`). A node that picks the wrong address peers from it, and its peers don't know it.

When a pull fails, the kubelet records it as an event on the pod (`Failed`, with the error containerd returned), the container's waiting reason becomes `ErrImagePull` and then `ImagePullBackOff`, and the kubelet tries again with a back-off that grows up to five minutes. A status beginning with `Init:` means an init container is the one waiting.

Each layer keeps its own log: k3s (and its kubelet) in `/var/log/k3s.log` here, containerd in `/var/lib/rancher/k3s/agent/containerd/containerd.log`, and calico-node's containers in `kubectl logs` once they have started. You can also ask the lab registry directly, with its HTTP API: `curl -s http://192.168.1.5:5000/v2/_catalog` lists the repositories it holds. And `crictl pull <image>` on a node asks containerd for one image the way the kubelet does.

### A BGP session, from both ends

A BGP session is a Transmission Control Protocol (TCP) connection to port 179 between two configured peers, and it only carries routes once it reaches **Established**. Request for Comments (RFC) 4271 describes the way there as a state machine: Idle, Connect or Active (trying to open the TCP connection), OpenSent and OpenConfirm (exchanging BGP OPEN messages and the first KEEPALIVE), then Established.

Each side's OPEN carries its version, its own AS (My Autonomous System), its hold time and its BGP Identifier, plus the capabilities it offers. Each side checks the other's OPEN against what it was configured with for that peer; when a check fails, it sends a NOTIFICATION naming the error (an OPEN Message Error with a subcode for the field that was wrong) and closes the connection, and both sides start over a little later.

**Why the session rides on TCP.** BGP has used TCP since its first specification. RFC 4271 states what that buys: BGP needs no fragmentation, retransmission, acknowledgment or sequencing of its own, and its error notification assumes TCP closes gracefully, delivering all outstanding data first ([RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3)).

The flip side is that a BGP session lives inside a TCP connection, and the state machine above shows both layers: Connect and Active are about the TCP connection, OpenSent and OpenConfirm about the BGP messages that travel over it.

<details class="deeper"><summary>Going deeper: BGP and TCP, from the start</summary>

BGP has used TCP since its first specification, RFC 1105 by K. Lougheed and Y. Rekhter in June 1989, which chose it because TCP was present in virtually all commercial routers and hosts ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1)).

</details>

Even an Established session can carry nothing: FRR's `bgp ebgp-requires-policy` (RFC 8212) accepts no routes from an eBGP neighbor with no inbound policy and sends none to one with no outbound policy, and its summary shows `(Policy)` for such a neighbor.

So a session that never comes up, or comes up and carries nothing, usually leaves a reason behind on at least one end. Read both ends, because each one sees a different half:

| End | Command | What to look for |
|---|---|---|
| Calico node (BIRD) | `calicoctl node status`, on that node | one line per peer: its address, its type (a global or node-specific BGPPeer, or the mesh), `STATE`, `SINCE` and `INFO`. `INFO` is BIRD's own word for where the session is; anything but `Established` is worth reading with the other end beside it |
| Calico's configuration | `calicoctl get bgpconfiguration default -o yaml`, `calicoctl get bgppeer -o yaml`, `calicoctl get node <node> -o yaml`, `kubectl get nodes --show-labels`, on cp | the node's own AS and address, and for each BGPPeer which nodes its `nodeSelector` picks, the `peerIP` they connect to, the `asNumber` they expect that peer to have, and any `password` |
| FRR leaf | `show bgp ipv4 unicast summary` | one line per neighbor: its AS as configured on the leaf, Up/Down, and State/PfxRcd: a state name while it isn't up, a prefix count once it is, `(Policy)` when policy keeps it from exchanging routes |
| FRR leaf | `show bgp neighbors <node address>` | `BGP state`, the remote and local AS, the peer group, the hold time, the message counters (OPENs and NOTIFICATIONs sent and received), and the lines about the last reset and the last notification, with their reason |

A checklist for a session, in the order the session itself needs them:

1. Does the node try to peer at all, from the right address? Which BGPPeer selects it (its labels against the `nodeSelector`), what `peerIP` does that peer name, and which address did calico-node pick for the node?
2. Can the two addresses reach each other (`ping` from the node to the peer address), and does anything stop TCP port 179 in either direction?
3. Is the node configured as a neighbor on the router (here, a member of the `K8S` peer group)? A router refuses connections from addresses it doesn't know.
4. Do the OPENs pass on both ends: the AS each side expects of the other, the hold time, the BGP Identifier? If one end has a password, does the other have the same one?
5. Once the session is up, does it carry routes? Is there policy where the router requires it, and does each side send what the other expects?
6. Does it stay up? A neighbor that crosses a router's `maximum-prefix` limit is torn down, and comes back only after a timer or a clear.

### Following a pod block across the fabric

A pod's address is reachable from outside its node only where some router has a route that covers it. With no encapsulation, the fabric itself must carry the node's block, hop by hop:

1. **The node** owns the block (its blackhole route and per-pod routes in `ip route`), and BIRD advertises it to the node's BGP peer, unless the pool says not to (an IP pool's `disableBGPExport`).
2. **The leaf** receives it from the node. The route first lands in what RFC 4271 calls the Adj-RIB-In, the routes learned from that neighbor, before any policy. The leaf's **inbound policy** (here, the route map `K8S-IN` on the peer group) decides which of them it accepts. Only accepted routes take part in the decision process, reach the leaf's routing table, and are passed on.
3. **The spine** learns it from that leaf, over eBGP, if its own policy and BGP's loop check let it.
4. **The other leaf** learns it from the spine, and gives it to its own nodes, which also run BGP's loop check on it.

Along the way, a route can stop for more reasons than policy: a router that finds its own AS in the AS path drops it as a loop, a neighbor that sent too many prefixes loses its session, and a route that does arrive may lose to a longer prefix for the same addresses (if the pool overlaps a prefix the fabric already routes elsewhere, the longest match wins).

A user's packet then follows those routes the other way: client to leaf2, to the spine and on to leaf1 if the pod is in rack 1, or straight from leaf2 to w2 if it is in rack 2. The replies need the way back too, which here is the nodes' route to `192.168.0.0/16` through their leaf.

FRR gives you a command for each hop:

| Hop | Command | Shows |
|---|---|---|
| node | `ip route` on the node; `calicoctl ipam show --show-blocks` on cp | the node's own pod routes; the pool's blocks |
| leaf, before policy | `show ip bgp neighbors <node> received-routes` | what the node sent, all of it |
| leaf, after policy | `show ip bgp neighbors <node> routes` | what the leaf accepted from it |
| leaf, spine | `show ip route <pod address>`, `show ip route 10.42.0.0/16 longer-prefixes` | the route the router really uses for that address, and every pod route it has |
| leaf, to the nodes | `show ip bgp neighbors <node> advertised-routes` | what the leaf sends a node, with the AS path the node will check |

FRR keeps a neighbor's routes from before policy only when the neighbor has `soft-reconfiguration inbound`; without it, `received-routes` tells you inbound soft reconfiguration isn't enabled. Turning it on for a peer group (`neighbor K8S soft-reconfiguration inbound` under `address-family ipv4 unicast`) is a harmless change for troubleshooting: it costs memory, not routes.

**Three tables, in RFC 4271's model.** The specification splits a speaker's routing information into three parts: the Adj-RIBs-In, holding the unprocessed routes learned from each peer; the Loc-RIB, holding the routes the speaker selected by applying its local policies to them; and the Adj-RIBs-Out, holding what it selected to advertise to each peer ([RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2)).

The RFC adds that this is a conceptual model, which neither implies nor requires three separate copies of the data. So whether a router can show you a neighbor's routes from before its policy is up to the implementation; FRR, as above, keeps them only with soft reconfiguration inbound.

### Reading a router's policy

A route map is a list of numbered entries, tried in order. An entry with a `match` applies to the routes that match it; a `permit` entry accepts them (after any `set`), a `deny` entry drops them. FRR's documentation is explicit about the end of the list: if no entry matches, the route is denied, as if the route map ended with an empty deny entry. An entry can match on many things: a prefix list, an AS-path list, a community, the next hop.

A prefix list is its own numbered list of `permit` and `deny` entries, each with a prefix and, optionally, a range of lengths: with no `ge` or `le`, an entry `permit 203.0.113.0/24` matches exactly that /24 and nothing inside it; `ge N` (greater than or equal) and `le N` (less than or equal) widen it to the prefixes inside it with lengths in that range. A prefix no entry matches is denied.

FRR has commands for each of them, and they count hits:

| Command (on a router) | Shows |
|---|---|
| `show route-map <name>` | each entry of the route map, what it matches, and how often it was invoked |
| `show ip prefix-list detail` | each prefix list's entries with their `ge`/`le` and a hit count per entry |
| `show ip prefix-list <name> <prefix>` | the entry of a list written for exactly that prefix, if any |
| `show bgp neighbors <peer>` | which route maps, prefix lists and limits apply to that neighbor, and in which direction |

### The data path, once the routes are right

A route in every table is necessary, not sufficient. Three things on the hosts themselves can still drop packets:

- **The way back.** A reply follows the routing table of the host that sends it. If that table has no route back, or a different one, the reply goes elsewhere or nowhere.
- **Source checks.** Linux's `rp_filter` (reverse path filter) can drop a packet whose source address the host would not route back out of the interface it came in on (strict mode, RFC 3704), which bites when the way in and the way back differ. Its value is per interface: `sysctl net.ipv4.conf.all.rp_filter` and `net.ipv4.conf.<interface>.rp_filter`.
- **Packet size.** Every link has an MTU. With no encapsulation, Calico gives pods the node's MTU; with IP-in-IP or VXLAN it subtracts the tunnel's overhead. A mismatch somewhere on the path lets small packets (a ping, a TCP handshake) through and drops the full-size ones, so a page with a big body stalls while `ping` works. `ping -s <size> -M do` (busybox: `ping -s <size>`) and `ip route get <address>` (its `mtu`) find it.

### What takes effect when

Some fixes work the moment you make them, and some need something restarted or re-read. Knowing which saves you from "fixing" something twice:

| You change | Who reads it | Takes effect |
|---|---|---|
| a k3s file or flag on a node (`/etc/rancher/k3s/registries.yaml`, the start script) | k3s, which writes containerd's and the kubelet's configuration from it | when k3s starts on that node (see Implementation notes for how) |
| calico-node's environment, in its DaemonSet (for example `IP_AUTODETECTION_METHOD`) | each calico-node pod, when it starts | when the DaemonSet's rolling update has replaced the pods |
| a Calico resource (BGPConfiguration, BGPPeer, IPPool, a node's labels or Calico node object) with `calicoctl` or `kubectl` | confd and Felix in each calico-node, which watch the datastore | shortly, with no restart of anything (an IP pool's block size can only be set when the pool is made) |
| a kernel setting (`sysctl`) on a node | the kernel | at once, for the next packet |
| an FRR setting in `vtysh` (`configure terminal`) | bgpd, at once | at once for neighbors and new updates; for routes already received, `clear bgp ipv4 unicast <peer> soft in` runs them through the inbound policy again now, without resetting the session |

Changes in `vtysh` live in the running configuration; `write memory` keeps them across an FRR restart.

## How to work a ticket

The **Tests** panel has a scenario for each kind of evidence: **Nodes and Calico's pods**, **Recent events**, **BGP on leaf1**, **BGP on leaf2** and **Pod blocks on spine1**.

```mermaid
flowchart TD
  A[Reproduce from the side that reported it] --> B{Is calico-node Running and 1/1 on the pod's node?}
  B -- No --> C[describe pod, events, node conditions: which container waits, and why?]
  C --> D[Read the log of the layer the error names, and compare with a node that works]
  B -- Yes --> E{calicoctl node status on that node: Established?}
  E -- No --> F[Read the router's end: show bgp neighbors, last reset and notification]
  F --> G[Compare what each end expects of the other, in both directions]
  E -- Yes --> H[Follow the pod's block: node, leaf before and after policy, spine, other leaf]
  H --> I{Is the route on every hop?}
  I -- No --> I2[Where it stops: read what that hop does with it]
  I -- Yes --> P[Walk the packet: the way back, source checks, size]
  D --> J[Fix the cause where it lives, within the house rules]
  G --> J
  I2 --> J
  P --> J
  J --> K{Does the fix need a restart to be read?}
  K -- yes --> L[Restart what reads it]
  K -- no --> M[Test again from the reporting side]
  L --> M
```

1. Reproduce it from the side that reported it, and note the exact symptom: a node that is `NotReady`, a page that times out.
2. Find the pod's node, and check calico-node there first: nothing else of Calico works on a node where calico-node doesn't run.
3. If calico-node runs, read the node's BGP sessions from both ends.
4. If the sessions are up, follow the pod's block hop by hop, and keep the half of the path where it goes missing.
5. If every hop has the route, walk the packet itself, and its reply.
6. Compare things that were built from one plan: cp, w1 and w2 got the same start script, and leaf1 and leaf2 the same design. A difference between them is worth a look, though not every difference is a fault (the racks really do have different addresses and AS numbers).
7. Fix the cause where it lives, change one thing at a time, and test again from the reporting side. Then check that the tickets you already closed stay closed.

## Part 1 — Ticket 1: w2 never becomes Ready

**Why.** A node whose network add-on never starts can join the cluster, show up in `kubectl get nodes` and stay `NotReady` for good, and every pod scheduled on it waits behind it. The question is never "is the node broken?" but "what is calico-node waiting for?", and the answer is one of the several things in Concepts that calico-node needs.

**How.** Start from calico-node's pod on w2. On cp, `kubectl -n kube-system get pods -l k8s-app=calico-node -o wide` shows each node's calico-node, its `READY` count and its `STATUS`; a `STATUS` starting with `Init:` says which kind of container is waiting. `kubectl -n kube-system describe pod <the pod on w2>` shows each container's state and waiting reason, and the Events at the bottom repeat the kubelet's latest error in full: read the whole message, it usually names what was tried. `kubectl describe node w2` shows the node's `Ready` condition with the runtime's own reason.

Then go to w2 and read the layer that the error points at, in its own log (Concepts lists where each one writes). Whatever you find, compare it with cp or w1, which were built from the same script and work.

```show
title: How a k3s node with Calico becomes Ready
text: Step through what has to happen on a new node before Kubernetes calls it Ready, and where a failure at each step shows up.
simplifies: One node and one calico-node pod; image layers, retries and Felix's own start-up are folded into one step each.
scene:
  type: ladder
  parties: [{kubelet: "kubelet"}, {ctrd: "containerd"}, {cnode: "calico-node"}, {api: "API server"}]
  from: "Kubernetes node conditions and images docs; k3s private registry docs; Calico component architecture"
simulate:
  - caption: k3s starts on the node and its kubelet registers the node with the API server. The node is listed at once, but NotReady, because the runtime reports no pod network yet. A node that never even registers shows up in k3s's own log.
    send:
      - {from: kubelet, to: api, label: "register node w2"}
    mark: {kubelet: "NotReady"}
  - caption: The scheduler gives the node its calico-node pod (a DaemonSet). Before each container can start, the kubelet asks containerd, over the CRI, to pull its image, from wherever the node's registry configuration says. A failed pull is an event on the pod (ErrImagePull, then ImagePullBackOff) and a line in containerd's log.
    send:
      - {from: kubelet, to: ctrd, label: "PullImage (each container)"}
      - {from: ctrd, to: kubelet, label: "image ready", at: 0.5}
  - caption: The init containers run first. They install Calico's CNI plugin and its configuration on the node, which needs the node's host mounts. A mount that can't be made is an event on the pod, and the pod's status stays Init.
    send:
      - {from: kubelet, to: cnode, label: "start init containers"}
    mark: {cnode: "installs CNI"}
  - caption: Now the runtime finds a CNI configuration and reports its network ready, and the kubelet sets the node Ready. Pods waiting for the node can start.
    send:
      - {from: ctrd, to: kubelet, label: "NetworkReady"}
      - {from: kubelet, to: api, label: "node Ready", at: 0.5}
    mark: {kubelet: {text: Ready, tone: ok}}
  - caption: The main container starts Felix, BIRD and confd. It picks the node's address by its autodetection method and reads Calico's datastore through the API server; confd writes BIRD's peers from the BGPPeers that select this node. Errors here are in calico-node's own log.
    send:
      - {from: cnode, to: api, label: "read Calico's datastore"}
    mark: {cnode: "Felix, BIRD, confd"}
  - caption: calico-node's readiness probe asks Felix and BIRD whether they are ready, BIRD included its BGP sessions. Only then does the pod count 1/1. A pod that stays 0/1 is running but not ready, so read its sessions next.
    mark: {cnode: {text: "1/1 Ready", tone: ok}}
```

**Predict.** cp and w1 run calico-node and w2 doesn't, though all three were built from one plan. What does that already rule out? What kinds of things can still differ on one node: its files, its flags, its network, its labels?

**Task 1.** Make w2 `Ready`, with its calico-node `1/1`. Fix the cause where it lives, within the house rules.

**Observe.** On cp, `kubectl get node w2` shows `Ready`, and `kubectl -n kube-system get pods -l k8s-app=calico-node -o wide` shows w2's calico-node `1/1 Running`. `kubectl get pod reports -o wide` now shows `reports` `Running` on w2 at `10.42.20.20` (that is Ticket 3's pod, which could not start before). On w2, `calicoctl node status` now works and lists its session with leaf2.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The kubelet never stopped retrying: every few minutes it tried the same step again, and as long as the cause was there, each attempt failed the same way. Each layer told part of the story in its own words: the kubelet's event said which step failed and what was tried, and the runtime's log said it again from its side, but neither could say why the node behaved differently from its neighbors; that answer was in the node's own configuration.

Once the step could succeed, the init containers ran, Calico's CNI configuration appeared on the node, the runtime reported its network ready, and the node went `Ready` without anyone touching Kubernetes.

Note too why `NotReady` was the symptom rather than an error: the node itself was fine, only the one thing that would have made it useful never started. And remember the table in Concepts: whether your fix took effect at once or only after a restart depended on who reads what you changed, and when.

</details>

> **Think about it:** What would your node build have to check before it hands a node over, so that a node that can't run its network add-on never joins the cluster looking healthy?

## Part 2 — Ticket 2: the shop page in rack 1 doesn't open

**Why.** With no encapsulation, a pod address is just another prefix in the fabric: users reach it only if every router on the way has a route for the pod's block, and the first router in that chain, the node's own leaf, can only learn it over a BGP session with the node. A pod can be `Running` and perfectly healthy while nobody outside its node can reach it. So the first question about a pod that times out from outside is: which hop is the first that doesn't know the way?

**How.** Reproduce it from client with `wget -qO- -T 3 http://10.42.10.10/`. Find the pod's node (`kubectl get pod shop -o wide` on cp), then ask the routers whether they know the address, starting from the client's side: `show ip route 10.42.10.10` on leaf2, on spine1 and on leaf1, or the **Pod blocks on spine1** scenario in **Tests**.

Where a router doesn't know it, read the session that should have told it, from both ends, with the tables and the checklist in Concepts: what the node says (`calicoctl node status` on the node), what the router says (its summary, then its neighbor detail with the last reset and notification and the message counters), and the configuration on each side that made the session. Another session built from the same design, in this rack or the other one, is a working example to compare with.

```show
title: A node's BGP session with its leaf, from TCP to routes
text: Step through w1's session with leaf1 the way RFC 4271 builds it, and what each end checks on the way.
simplifies: Shows the session coming up; TCP's handshake is one exchange, either side may open the connection, and the capabilities in the OPENs are left out.
scene:
  type: ladder
  parties: [{w1: "w1: BIRD"}, {leaf1: "leaf1: FRR bgpd"}]
  from: "RFC 4271 §4.2, §6.2, §8; RFC 8212; leaf1's peer group K8S and the BGPPeer rack1-leaf"
simulate:
  - caption: BIRD on w1 has a peer because a BGPPeer selects w1 by its labels, and confd wrote that peer into BIRD's configuration, with the node's own address as the source. BIRD opens a TCP connection to the peer address on port 179. leaf1 accepts it only from an address it has a neighbor for (here, a member of its peer group K8S), and only with the right password if one is set.
    send:
      - {from: w1, to: leaf1, label: "TCP connect 192.168.1.1:179"}
    mark: {w1: Connect, leaf1: "known neighbor?"}
  - caption: Each side sends an OPEN with its version, its own AS, its hold time and its BGP Identifier. leaf1 checks w1's OPEN against what it has configured for this neighbor.
    send:
      - {from: w1, to: leaf1, label: "OPEN from w1", pdu: {proto: BGP OPEN, Version: 4, My AS: 64512}}
    mark: {w1: OpenSent, leaf1: "checks the OPEN"}
  - caption: leaf1's OPEN goes the other way, and w1 checks it against what its BGPPeer told it to expect. RFC 4271 §6.2 says what a side does when a check fails, on either end - it sends a NOTIFICATION, OPEN Message Error with a subcode for the field, and closes the connection - and each side records it.
    send:
      - {from: leaf1, to: w1, label: "OPEN from leaf1", pdu: {proto: BGP OPEN, Version: 4, My AS: 65101, BGP ID: 10.255.0.11}}
    mark: {w1: "checks the OPEN", leaf1: OpenSent}
  - caption: Both OPENs were acceptable, so each side answers with a KEEPALIVE, and the session is Established. calicoctl node status on w1 now says Established, and leaf1's summary shows a prefix count instead of a state name.
    send:
      - {from: w1, to: leaf1, label: KEEPALIVE}
      - {from: leaf1, to: w1, label: KEEPALIVE}
    mark: {w1: {text: Established, tone: ok}, leaf1: {text: Established, tone: ok}}
  - caption: Only now do routes flow, and only as each side's policy allows. w1 advertises its pod blocks, leaf1 runs them through its inbound policy, and leaf1 sends w1 the fabric's routes. Until a session gets here, the node's blocks exist only on the node.
    send:
      - {from: w1, to: leaf1, label: "UPDATE: w1's pod blocks"}
      - {from: leaf1, to: w1, label: "UPDATE: the fabric's routes"}
```

**Predict.** Ticket 2 names only w1, but cp sits in the same rack, peers with the same leaf and is selected by the same BGPPeer. Before you look, would you expect cp's session to be in the same state as w1's? What would it tell you if it were, and what if it weren't?

**Task 2.** Make the shop page open from client at `http://10.42.10.10/`. Fix the cause where it was caused, within the house rules.

**Observe.** On w1 (and on cp), `calicoctl node status` shows the peer `192.168.1.1` as `up` and `Established`. On leaf1, `show bgp ipv4 unicast summary` shows a prefix count for `192.168.1.10` and `192.168.1.11`, and `show ip route 10.42.10.10` on spine1 and on leaf2 shows a BGP route. From client, `wget -qO- -T 3 http://10.42.10.10/` prints `shop`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

A BGP session that never reaches Established never carries a single route, so leaf1 had nothing to give the spine and leaf2 had nothing to give client: every hop after the first was silent because the first had nothing to say. That is why the ticket looked like a reachability problem on the far side of the fabric, while the cause was at the very first session.

Both ends kept a record of what went wrong, in their own words: the leaf in its neighbor detail and BIRD in `calicoctl node status`, and reading the two side by side is what turns "it's down" into "this is why". Once the cause was gone, nobody had to bring the session up by hand: BGP speakers keep trying, and the next attempt simply got through.

</details>

## Part 3 — Ticket 3: the reports page in rack 2 doesn't open

**Why.** A session that is `Established` says only that two routers agree to talk. Whether a route crosses it is a second question, decided at every hop: what the sender advertises, what the receiver accepts, what it passes on, and whether the packet itself then gets through. A pod block can be advertised perfectly and still stop somewhere on the way, and from the user's side that looks exactly like a session that is down.

**How.** Reproduce it from client with `wget -qO- -T 3 http://10.42.20.20/`. Check the session first, from both ends (`calicoctl node status` on w2, **BGP on leaf2** in **Tests**): if it is up, the question has moved from "do they talk?" to "what do they say, and what is kept?"

Then follow the block from w2 outward, with the hop table from Concepts, one command per hop, and keep the half of the path where it goes missing: what w2 owns and advertises, what leaf2 received from w2 before policy (after turning on `soft-reconfiguration inbound` for the peer group if FRR asks for it), what leaf2 kept after policy, what leaf2 uses for the address, and what spine1 and leaf1 have.

Compare each count and each table with rack 1's, which carries its blocks. If the route turns out to be everywhere, walk the packet and its reply instead, as in Concepts.

```show
title: Where w2's pod block should appear, hop by hop
text: Step through w2's block from the node to the fabric, and the command that proves each hop.
simplifies: One block and the reports request; the BGP sessions are already Established, and leaf2's routes to w2 and the reply's way back are not shown.
tables:
  "Where w2's block should be":
    columns: [hop, command, look for]
    rows:
      - [w2, "ip route (on w2)", "a blackhole route for the block"]
simulate:
  - caption: w2 owns a block of the pool, and BIRD on w2 advertises it to its BGP peer, leaf2, over the session the BGPPeer rack2-leaf made. calicoctl node status on w2 shows that session.
    send:
      - {from: w2, to: leaf2, label: "UPDATE: w2's pod block", color: "#1c7ed6"}
    ports: {w2:eth1: {text: "advertises", tone: info}}
    tables: {"Where w2's block should be": {set: [[leaf2 received, "show ip bgp neighbors 192.168.2.12 received-routes", "the block, before policy"]]}}
  - caption: leaf2 runs everything w2 sent through the peer group's inbound policy and its limits, then through BGP's decision process. Only what is kept reaches the routing table and is passed on.
    ports: {leaf2:eth2: {text: "inbound policy", tone: info}}
    tables: {"Where w2's block should be": {set: [[leaf2 accepted, "show ip bgp neighbors 192.168.2.12 routes", "the block, after policy"], [leaf2 table, "show ip route 10.42.20.20", "a bgp route via 192.168.2.12"]]}}
  - caption: What leaf2 kept it passes on to spine1 over eBGP; with as-override, the cluster's AS in the path is rewritten on the way to the nodes.
    send:
      - {from: leaf2, to: spine1, label: "UPDATE: w2's pod block", color: "#1c7ed6"}
    ports: {spine1:eth2: {text: "learned", tone: info}}
    tables: {"Where w2's block should be": {set: [[spine1, "show ip route 10.42.0.0/16 longer-prefixes", "the block via 10.0.2.0"]]}}
  - caption: spine1 passes it to leaf1, which gives it to rack 1's nodes. A block that stops at any hop is missing on every hop after it, so the first hop where it is missing is the one to read.
    send:
      - {from: spine1, to: leaf1, label: "UPDATE: w2's pod block", color: "#1c7ed6"}
    ports: {leaf1:eth1: {text: "learned", tone: info}}
    tables: {"Where w2's block should be": {set: [[leaf1, "show ip route 10.42.20.20", "a bgp route via 10.0.1.1"]]}}
  - caption: A user's request takes the other direction. client sends it to its gateway leaf2, and leaf2 forwards it to w2 only if its own routing table has a route that covers 10.42.20.20; the reply needs w2's way back.
    send:
      - {path: [client, leaf2, w2], label: "HTTP GET 10.42.20.20", color: "#e8590c"}
    ports: {client:eth1: {text: "wget", tone: info}}
    tables: {"Where w2's block should be": {set: [[client, "wget -qO- -T 3 http://10.42.20.20/", "reports"]]}}
```

**Predict.** Once Ticket 1 was fixed, w2's session with leaf2 came up on its own. Before you look at any route, list the places between w2 and client where a block that w2 advertises, or a packet to it, could still stop. Which command shows each, and which would you read first?

**Task 3.** Make the reports page open from client at `http://10.42.20.20/`. Fix the cause where it was caused, within the house rules.

**Observe.** On leaf2, `show bgp ipv4 unicast summary` shows a prefix count for `192.168.2.12`, `show ip bgp neighbors 192.168.2.12 routes` lists w2's block, and `show ip route 10.42.20.20` shows a BGP route via `192.168.2.12`. spine1's **Pod blocks on spine1** shows the block too. From client, `wget -qO- -T 3 http://10.42.20.20/` prints `reports`. Check Ticket 2 again: `http://10.42.10.10/` still prints `shop`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

This time every session was up the whole time, and nothing in Kubernetes or Calico had an error to report: w2 advertised its block exactly as designed. The route stopped at the first router that didn't keep it, and a route that a router doesn't keep doesn't fail loudly, it just isn't there. The only places that told the truth were the ones that show a route both before and after policy, and the hit counters on the policy itself.

Notice how the questions narrowed: from "is the page up?" to "is the session up?" to "is the block received?" to "is it kept?" to "which entry, and why not?" Each step kept the half of the path where the answer changed.

</details>

> **Think about it:** Rack 2's leaf, its sessions and its policy belong to the network team, and the pods behind it to the platform team. Which of the commands you used today would you want both teams to be able to run, and which would you keep to one?

## Implementation notes

- k3s is v1.37.4 with `--flannel-backend=none` and `--disable-network-policy`, so the pod network is Calico's alone. Calico v3.33.1 is installed from its manifest (`calico.yaml`), with the pool's prefix set to `10.42.0.0/16`, the node address taken from `eth1` (`IP_AUTODETECTION_METHOD=interface=eth1`), and calico-node in `kube-system`.
- k3s isn't run by a service manager here: each node's start script `/pyite-init.sh` starts it if it isn't already running, and k3s logs to `/var/log/k3s.log`. To restart k3s on a worker, stop k3s and its containerd, then run the script again: `pkill -f "k3s agent"; pkill -f "containerd -c /var/lib/rancher/k3s"; bash /pyite-init.sh`. Watch `/var/log/k3s.log` on the node and `kubectl get nodes` on cp while it comes back.
- `calicoctl` on each node is a small PYITE wrapper: it runs the `calicoctl` that ships inside Calico's own `quay.io/calico/calico:v3.33.1` image through the node's containerd, with the node's network and BIRD's control sockets. On a node that hasn't pulled Calico's images yet it says so and stops, so on such a node use `kubectl` and `crictl` instead. On cp it uses the cluster admin's kubeconfig and can read and change every Calico resource; on a worker it has only the kubelet's, which is enough for `calicoctl node status`, so run `calicoctl get`, `apply` and `patch` on cp.
- `crictl` on each node is set up for k3s's containerd (`CRI_CONFIG_FILE=/var/lib/rancher/k3s/agent/etc/crictl.yaml`).
- The leaves keep pod routes only from the nodes in their peer group `K8S`; spine1 has no policy of its own. All three routers run FRR 10.4 with `bgpd` and `staticd`; their configuration is the running configuration in `vtysh`.

## Summary

- A Calico ticket gets shorter when you first ask which part it is about: calico-node and its containers, the IP pool and its blocks, or the fabric. Each part fails in its own way and writes about it in its own place.
- A node can join the cluster long before it can run a pod. It turns Ready only after calico-node's init containers have installed the network plugin, and calico-node itself needs its images, its host mounts, the API server and the right address of its own.
- A BGP session carries routes only once it is Established, and an Established session can still carry nothing. Each end sees a different half, so read both.
- A pod block travels hop by hop: the node advertises it, the leaf accepts it and passes it on, and so do the spine and the other leaf. The first hop where it is missing is the one to read.
- On a router, a neighbor's routes exist at several stages, from received to used; read the stage where the answer changes.
- A route in every table is necessary, not sufficient: the way back, source checks and packet size can still stop packets.
- Some fixes work at once and others only when the program that reads them starts again. Know which before you change something twice.
- Fix the cause where it lives, one change at a time, and test again from the side that reported the ticket.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| calico-node | the pod on each node that runs Felix, BIRD and confd after its init containers have installed the network plugin | Calico's moving parts, by symptom |
| Readiness probe | the check that asks Felix and BIRD whether they are ready; until it passes, the pod stays 0/1 | Calico's moving parts, by symptom |
| Established | the state in which a BGP session carries routes | A BGP session, from both ends |
| NOTIFICATION | a BGP message that reports an error before a session closes | A BGP session, from both ends |
| Adj-RIB-In | the routes learned from one neighbor, before any policy | Following a pod block across the fabric |
| Inbound policy | the rules a router applies to the routes it receives from a neighbor | Following a pod block across the fabric; Reading a router's policy |
| Route map | a numbered list of permit and deny entries, tried in order, that denies what no entry matches | Reading a router's policy |
| Source check | Linux dropping a packet whose source it would not route back out of the same interface | The data path, once the routes are right |

## Verify

```console
$ labctl check calico-troubleshooting
```

## Security lens

- The lab registry speaks plain HTTP with no authentication, which is fine on a lab LAN and nowhere else: anyone who can answer for that address can hand every node any image under Calico's name. k3s's registry configuration also has a `configs:` section for each registry host, with Transport Layer Security (TLS) certificates and credentials. A production mirror should use both, and the images should be pinned by digest, as the lab's own build does.
- Nodes built from one plan should stay identical except where the plan says they differ (addresses, labels, the rack). Build every node's files from one source, owned by root, and compare them automatically, so drift on one node is a report, not a ticket days later. The same goes for the leaves: one template per role, rendered per rack.
- A leaf that peers with servers is trusting each server's BGP to tell the truth about which addresses it owns. That is what the inbound policy and `maximum-prefix` on the `K8S` peer group are for: accept only pod routes out of the cluster's pool, and only so many. A filter that is too loose lets one node attract traffic for addresses that aren't its own, so keep it, and review it with the platform team whenever the pool changes.
- BGP sessions to the nodes can be authenticated: Calico's BGPPeer takes a `password` (from a Kubernetes Secret), and FRR's `neighbor <peer> password` sets the same TCP Message Digest 5 (MD5) key on the leaf. With it, a host on the rack LAN can't open a session by pretending to be a node.
- `calicoctl` on cp runs with the cluster admin's kubeconfig. Anyone who can change a BGPPeer or the BGP configuration can take every node it selects off the fabric; keep that right to the platform team, and keep Calico's changes in version control so each one leaves a trail.

## Further consideration

1. Ticket 1 was found by the team that owned the node, days after it joined. What check would a node build need to run before a node is handed over, so that a node that can't start its network add-on never joins the cluster as a member that looks healthy?
2. This cluster has one BGPPeer per rack, selected by a zone label. What are the advantages of that, compared with one BGPPeer per node or with an AS number per rack, and what does each choice do to the size of a single mistake?
3. Which monitoring would have caught each of today's tickets before a user did: node readiness alerts, a per-neighbor session and prefix-count alarm on the leaves, a probe from outside the cluster to one pod per node, or a comparison of each node's blocks with the fabric's routes? What does each miss?
4. The leaves' inbound policy is written by the network team, and the IP pool it has to agree with is owned by the platform team. How would you design that policy, and the process around changes on either side, so that a later change can't break reachability without someone noticing?

## Reference

- [k3s: Private registry configuration](https://docs.k3s.io/installation/private-registry): `/etc/rancher/k3s/registries.yaml`, mirrors and their endpoints, `--disable-default-registry-endpoint`, the file read at startup and the restart needed on each node after a change, the `configs:` section for TLS and credentials (Scenario, Concepts, Part 1, Security lens).
- [k3s: FAQ, "Where are the K3s logs?"](https://docs.k3s.io/faq): containerd's log at `/var/lib/rancher/k3s/agent/containerd/containerd.log` (Concepts, Part 1).
- [Kubernetes: Images, "ImagePullBackOff"](https://kubernetes.io/docs/concepts/containers/images/#imagepullbackoff): the waiting reason after a failed pull and the back-off of up to five minutes (Concepts, Part 1).
- [Distribution registry: HTTP API V2](https://distribution.github.io/distribution/spec/api/): listing repositories with `/v2/_catalog` and tags with `/v2/<name>/tags/list` (Concepts, Part 1).
- [Calico: Component architecture](https://docs.tigera.io/calico/latest/reference/architecture/overview): calico-node's Felix, BIRD and confd, and confd rewriting BIRD's configuration when the datastore changes (Concepts, Part 2).
- [Calico: IP pool resource](https://docs.tigera.io/calico/latest/reference/resources/ippool): `blockSize` (default 26 for IPv4, set only when the pool is made), `ipipMode` and `vxlanMode`, `disableBGPExport` (Scenario, Concepts).
- [Calico: BGP peer resource](https://docs.tigera.io/calico/latest/reference/resources/bgppeer): `peerIP`, `asNumber` as the peer's remote AS, `nodeSelector`, `password` (Concepts, Part 2, Security lens).
- [Calico: Configure BGP peering](https://docs.tigera.io/calico/latest/networking/configuring/bgp): the default AS 64512, turning the node-to-node mesh off, peering a rack's nodes with a top-of-rack router by node selector (Scenario, Concepts).
- [Calico: calicoctl node status](https://docs.tigera.io/calico/latest/reference/calicoctl/node/status): the peer table (address, type, state, since, info), run on the node itself (Concepts, Parts 2 and 3).
- [Calico: calicoctl ipam show](https://docs.tigera.io/calico/latest/reference/calicoctl/ipam/show): `--show-blocks` and `--ip` (Concepts, Part 3).
- [Calico: Use a specific IP address with a pod](https://docs.tigera.io/calico/latest/networking/ipam/use-specific-ip): the `cni.projectcalico.org/ipAddrs` annotation (Scenario).
- [Calico: Troubleshooting and diagnostics](https://docs.tigera.io/calico/latest/operations/troubleshoot/troubleshooting): `calicoctl node status` on each host, IP connectivity and TCP port 179 for a session that isn't Established (Concepts).
- [FRR 10.4: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `show bgp summary` and its State/PfxRcd column, `show bgp … neighbors PEER routes|received-routes` (before and after inbound policy), `soft-reconfiguration inbound`, `clear bgp … PEER soft in`, `maximum-prefix`, `as-override`, `neighbor PEER password` (Concepts, Parts 2 and 3, Security lens).
- [FRR 10.4: Filtering, IP prefix list](https://docs.frrouting.org/en/stable-10.4/filter.html): `ge` and `le`, exact length when neither is given, `show ip prefix-list` and its `detail` form (Concepts, Part 3).
- [FRR 10.4: Route maps](https://docs.frrouting.org/en/stable-10.4/routemap.html): entries in order, the default deny when no entry matches, `show route-map` (Concepts, Part 3).
- [RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): the OPEN message and its fields (Concepts, Part 2).
- [RFC 4271 §6.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.2): OPEN message error handling and its NOTIFICATION subcodes (Concepts, Part 2).
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): the BGP finite state machine, Idle to Established (Concepts, Part 2).
- [RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2): Adj-RIB-In, Loc-RIB and import policy; Adj-RIBs-Out; a conceptual model that requires no three separate copies (Concepts, Part 3).
- [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): BGP over TCP, no fragmentation, retransmission, acknowledgment or sequencing of its own, the graceful close its error notification assumes (Concepts).
- [RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1), Lougheed and Rekhter, June 1989: TCP chosen because it was present in virtually all commercial routers and hosts (Concepts, Going deeper).
- [Calico: Configure IP autodetection](https://docs.tigera.io/calico/latest/networking/ipam/ip-autodetection): `IP_AUTODETECTION_METHOD`, the default `first-found`, `interface=` (Scenario, Concepts).
- [Calico: Configure MTU](https://docs.tigera.io/calico/latest/networking/configuring/mtu): MTU auto-detection from the node's configuration and the encapsulation in use (Scenario, Concepts).
- [Kubernetes: Nodes, node status and conditions](https://kubernetes.io/docs/reference/node/node-status/): the `Ready` condition (Concepts, Part 1).
- [Kubernetes: Volumes, mount propagation](https://kubernetes.io/docs/concepts/storage/volumes/#mount-propagation): `Bidirectional` propagation and the shared mounts it needs (Scenario, Concepts).
- [Kubernetes: Perform a rolling update on a DaemonSet](https://kubernetes.io/docs/tasks/manage-daemon/update-daemon-set/): a changed pod template replaces the DaemonSet's pods (Concepts).
- [FRR 10.4: BGP, `bgp ebgp-requires-policy`](https://docs.frrouting.org/en/stable-10.4/bgp.html#require-policy-on-ebgp): no routes in or out of an eBGP session without policy, and `(Policy)` in the summary (Concepts).
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): default eBGP route propagation behavior without policies (Concepts).
- [Linux kernel: IP sysctl, `rp_filter`](https://docs.kernel.org/networking/ip-sysctl.html): strict and loose reverse path filtering, per interface (Concepts).
- [RFC 3704 §2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2): strict reverse path forwarding (Concepts).
