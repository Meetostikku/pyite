# Calico: routing pods with BGP

## Introduction

**The problem it solves.** Picture a large company with offices in several buildings. Each building hands out its own room numbers, and inside a building the mail room knows every room. The trouble starts between buildings: the city's postal service knows street addresses, not room numbers. So either you put every inter-building letter in an envelope addressed to the other building's mail room, or you teach the postal service which block of room numbers belongs to which building.

A Kubernetes cluster has the same choice. Every pod gets its own Internet Protocol (IP) address, and every node knows the pods it runs. But the switches and routers between the nodes were built for the nodes' own addresses. A packet from a pod on one node to a pod on another must either travel inside a packet addressed to the other node (an **overlay**, the envelope), or the network itself must learn which pod addresses live behind which node (**native routing**, teaching the postal service).

**What Calico is.** Calico, an open-source network plugin for Kubernetes maintained by Tigera, can do both. Its signature is the second way: each node acts as a router for its own pods, and announces its pods' addresses with the **Border Gateway Protocol (BGP)**, the same protocol the internet and most data center fabrics use.

**What the project says it is solving.** Calico began in 2014 with the idea of turning each server into a router for its own workloads; the paragraphs below tell that story. Calico's own frequently asked questions (FAQ) state the problem as networking workloads at high scale, where, it says, the existing Layer 2 methods have problems.

Its core principle is that applications overwhelmingly need only IP connectivity, so Calico builds an IP-forwarded network: each host is the gateway router for the workloads it hosts, and BGP tells every node how to reach every endpoint ([Calico FAQ](https://docs.tigera.io/calico/latest/reference/faq)). The rest of this lesson is that principle, worked out part by part. The cost, which you meet in the BGP sections, is that a routed design needs the routers around it to cooperate.

**Where Calico came from.** Project Calico was started by Metaswitch Networks, a company best known for voice infrastructure for carriers, and announced in a press release dated July 8, 2014 ([Dern, Linux.com, 2015](https://www.linux.com/news/project-calico-open-source-high-scale-network-fabric-cloud/)). Christopher Liljenstolpe, then Metaswitch's Director of Solutions Architecture, described the idea in that profile: turn each compute server into a router for its own workloads, and use the same tool the internet uses, BGP, routing at the edge rather than in the core. The team set out to build what he called an internet-backbone style of architecture for the data center, instead of an overlay with its encapsulation steps and address translation.

**A protocol from two napkins.** BGP was sketched in 1989 by Kirk Lougheed of Cisco and Yakov Rekhter of IBM over lunch at an Internet Engineering Task Force (IETF) meeting; the notes they made on napkins gave it the nickname "the Two-Napkin Protocol" ([Jabloner, Computer History Museum, 2015](https://computerhistory.org/blog/the-two-napkin-protocol/)). Their Request for Comments (RFC) 1105, of June 1989, says BGP was built on experience with the Exterior Gateway Protocol (EGP) and its use in the National Science Foundation Network (NSFNET) backbone ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1)).

**One of BGP's first choices still shapes Calico.** BGP ran over the Transmission Control Protocol (TCP), which spared it its own retransmission and sequencing, and the RFC chose TCP because it was "present in virtually all commercial routers and hosts" ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1)).

**Where it's used today.** The project describes Calico Open Source as the most widely adopted solution for container networking and security, running on more than 8 million nodes a day in 166 countries; those figures are the project's own, not an independent count ([Project Calico on GitHub](https://github.com/projectcalico/calico)). Managed Kubernetes services offer it too: Microsoft's Azure Kubernetes Service creates a cluster with Calico as its network policy engine when you pass `--network-policy calico` ([Microsoft Learn: network policies in Azure Kubernetes Service](https://learn.microsoft.com/en-us/azure/aks/use-network-policies)). On premises, Calico's documentation describes peering each node with its top-of-rack router as the usual design, and that is the design this module builds ([Calico: configure BGP peering](https://docs.tigera.io/calico/latest/networking/configuring/bgp)).

**Where this lesson fits.** This lesson takes Calico 3.33 apart, as the labs install it: the manifest `manifests/calico.yaml`, with Kubernetes itself as Calico's datastore. You meet its parts on a node, how it hands out pod addresses in blocks, the route it writes for every pod, the four ways to get a packet to another node, and the three ways BIRD, its BGP daemon, shares the blocks. It is the first lesson of the module, after the `k8s-cni` module's `cni-primer`. The `calico-fabric` series (`calico-fabric-install`, `calico-fabric-encap`, `calico-fabric-route-reflector`, `calico-fabric-bgp-tor`), `calico-dual-stack` and `calico-troubleshooting` follow; Where you'll see this, at the end, says what each one does.

## Before you start

- `cni-primer` (required): the Container Network Interface (CNI) contract. Calico is a CNI plugin, and this lesson starts where that one ends: after the plugin's `ADD`.
- `cni-plugins-write-a-plugin` (recommended): you wrote a plugin in the routed style, with a /32 per pod, the gateway `169.254.1.1` and proxy ARP. Calico wires every pod exactly that way.
- `platform-kubernetes-pod-network` (recommended): flannel's Virtual Extensible LAN (VXLAN) overlay, one /24 per node. Calico can do that too, and it can also do without any overlay.
- `dc-leaf-spine-underlay` (required): leaf-spine fabrics, external Border Gateway Protocol (eBGP) sessions between every leaf and spine, and one autonomous system (AS) number per leaf. In the labs, Calico's nodes join such a fabric.

The lesson also assumes that you know what a Kubernetes pod, node and Service are, and that you can read a routing table. It explains the BGP rules it uses as they come up.

## The problem: pods on many nodes, and a network that has never heard of them

The Introduction named the two ways past a network that knows only the nodes' addresses: an envelope, or teaching the network the pod blocks. Step through both on two nodes.

```show
title: The same pod packet, three ways
text: Step through a pod on node A sending to a pod on node B across a router that knows only the nodes' addresses, then with an envelope, then with a router that has learned the pod block.
simplifies: Two nodes and one router in place of a whole fabric; replies and the routers' own sessions are left out. The addresses are the lab's (node A is cp, node B is w2).
stage:
  nodes:
    pa: {at: [40, 140], kind: host, label: "pod on A"}
    na: {at: [260, 140], kind: router, label: "node A 192.168.1.10"}
    r: {at: [500, 140], kind: router, label: "router"}
    nb: {at: [740, 140], kind: router, label: "node B 192.168.2.12"}
    pb: {at: [960, 140], kind: host, label: "pod on B"}
  links: [pa-na, na-r, r-nb, nb-pb]
tables:
  "router's routes":
    columns: [destination, next hop]
    rows: [["192.168.1.0/24", node A's LAN], ["192.168.2.0/24", node B's LAN]]
simulate:
  - caption: No help. The pod's packet leaves node A with the pods' own addresses. The router has routes for the nodes' LANs only, so it has nowhere to send a 10.42 destination.
    send: [{path: [pa, na, r], label: "10.42 → 10.42", drop: "router: no route"}]
    ports: {na:r: {text: "pod addresses", tone: warn}}
  - caption: An overlay. Node A puts the packet in an envelope addressed from node A to node B. The router forwards it like any packet between the nodes, and node B opens it and hands the inner packet to its pod.
    send:
      - path: [pa, na, r, nb, pb]
        label: "envelope A → B"
        pdu: {proto: outer IP, outer src addr: 192.168.1.10, outer dst addr: 192.168.2.12, inner dst addr: "pod on B"}
    ports: {na:r: {text: "node to node", tone: info}}
  - caption: Native routing. Node B tells the router over BGP which block of pod addresses lives behind it. Now the router has a route for the pod block, and the pod's packet travels as it was sent, with no envelope.
    send:
      - {from: nb, to: r, label: "BGP: 10.42.80.192/26 is here"}
      - {path: [pa, na, r, nb, pb], label: "10.42 → 10.42", at: 0.6}
    tables: {"router's routes": {set: [["10.42.80.192/26", node B]]}}
    ports: {na:r: {text: "pod addresses", tone: ok}}
```

## Concepts for this lesson

- **Datastore**: where Calico keeps its configuration and state. Here it is the Kubernetes application programming interface (API) itself: Calico's objects are Kubernetes custom resources, such as `ippools` and `blockaffinities` in the group `crd.projectcalico.org`.
- **IP pool**: a range of addresses Calico may give to pods, written in Classless Inter-Domain Routing (CIDR) notation, such as `10.42.0.0/16`, with its encapsulation settings.
- **Block**: a small, fixed-size piece of a pool, by default a /26 (64 addresses). Calico hands out pod addresses one block at a time.
- **Block affinity**: the record that says "this block belongs to that node". A node gives pods addresses from its own blocks first.
- **Encapsulation**: wrapping a pod's packet inside another packet addressed from node to node. Calico offers IP-in-IP and VXLAN.
- **Maximum Transmission Unit (MTU)**: the largest packet a link carries. An outer header uses up part of it, so a tunnel's MTU is smaller than the link's.
- **Proxy ARP**: a machine answering an Address Resolution Protocol (ARP) question for an address that isn't its own. Calico's nodes do it for their pods' gateway.
- **BGP session**: a long-lived Transmission Control Protocol (TCP) connection on port 179 between two BGP speakers, over which they announce and withdraw routes.
- **Autonomous system (AS)**: a network under one administration, named by a number. Two speakers in the same AS talk **internal BGP (iBGP)**; in different ASes, **external BGP (eBGP)**.
- **Route reflector**: a BGP speaker allowed to pass routes it learned over iBGP on to other iBGP speakers, so they need not all be connected to each other.
- **Top-of-rack (ToR) switch**: the switch, here a leaf router, that the servers of one rack connect to.

## Calico's parts on a node

**The plain idea.** A building's mail room has a few people with different jobs. One person assigns room numbers to new tenants. One person keeps the internal map of where every room is and fixes the signs in the corridors. One person phones the other buildings' mail rooms to tell them which room numbers are here. And someone at head office watches for buildings that close, to cross their rooms off the list. Calico splits its work the same way.

**What runs where.** The manifest installs five things. Two run only when a pod is created or deleted; three run all the time.

| Part | Runs as | Its job |
|---|---|---|
| `calico` CNI plugin | an executable in `/opt/cni/bin`, called by containerd for every pod `ADD` and `DEL` | makes the pod's veth pair (a virtual cable, one end in the pod and one on the node), puts the address on `eth0`, the routes inside the pod, and the host's route to the pod |
| `calico-ipam` | an executable in `/opt/cni/bin`, called by the `calico` plugin | picks the pod's address from one of this node's blocks, and claims a new block when it needs one |
| Felix | a daemon in the `calico-node` pod on every node | programs the node's kernel: routes, the firewall rules for network policy (iptables, or nftables), and interface settings such as proxy ARP and forwarding. It reports its state to the datastore |
| BIRD | a daemon in the same `calico-node` pod | the BGP speaker: it announces this node's blocks to its peers and learns theirs |
| confd | a daemon in the same `calico-node` pod | watches the datastore for BGP settings (the AS number, peers, the blocks) and writes BIRD's configuration from them, then has BIRD reload it |
| `calico-kube-controllers` | one pod for the whole cluster | watches the Kubernetes API and cleans up Calico's records for nodes that no longer exist; here it also runs the controller that hands out addresses for Services of type `LoadBalancer` |

BIRD's name is a recursive acronym, BIRD Internet Routing Daemon; it is an open-source routing daemon in its own right, which Calico ships and configures. The `calico-node` pod runs as a DaemonSet, a Kubernetes object that runs one copy of a pod on every node. Its readiness check asks both Felix and BIRD, so a node whose BIRD is down shows `calico-node` as not ready.

**A BGP daemon from outside.** Calico didn't write a BGP speaker of its own; it ships this one and generates its configuration through confd. The effect is a clean split: Felix and the CNI plugin own the node's kernel state, and a general-purpose routing daemon owns the conversation with the network, in the same protocol a router on the other end already speaks.

<details class="deeper"><summary>Going deeper: where BIRD came from</summary>

BIRD began as a school project at the Faculty of Mathematics and Physics of Charles University in Prague, and today it is developed and supported by CZ.NIC Labs ([BIRD project page](https://bird.network.cz/)).

</details>

**Three images.** Calico 3.33.1's manifest uses three container images, and you see all three in the lab's registry node `reg` (`192.168.1.5`), which holds them so nothing comes from the internet:

| Image | What the manifest runs from it |
|---|---|
| `quay.io/calico/node` | the `calico-node` container itself: Felix, BIRD and confd |
| `quay.io/calico/calico` | the init containers that install the CNI plugin and its configuration on each node and upgrade old address records; `calico-kube-controllers`; and `calicoctl`, the command-line tool |
| `quay.io/calico/third-party-cni-plugins` | the reference CNI plugins Calico's configuration also needs (`portmap`, `host-local`, `loopback`, `tuning`, `flannel`), staged for the installer to copy |

The installer writes the configuration `/etc/cni/net.d/10-calico.conflist`: a list of two plugins, `calico` with `"ipam": {"type": "calico-ipam"}`, then `portmap` with the `portMappings` capability. You read lists like that in `cni-primer`.

```mermaid
flowchart LR
  API["Kubernetes API<br/>(Calico's datastore)"]
  subgraph N["one node"]
    C["containerd"] -->|"CNI ADD"| P["calico plugin"]
    P -->|"delegates"| I["calico-ipam"]
    subgraph CN["calico-node pod"]
      F["Felix"]
      D["confd"] -->|"bird.cfg"| B["BIRD"]
    end
    F -->|"routes, rules,<br/>proxy ARP"| K["Linux kernel"]
    P -->|"veth, /32 route"| K
  end
  I <-->|"blocks, addresses"| API
  F <-->|"watch, status"| API
  D <-->|"watch BGP config"| API
  B <-->|"BGP, TCP 179"| O["other nodes or the leaf"]
```

**calicoctl in this platform.** `calicoctl` reads and changes Calico's resources (`calicoctl get ippool`, `calicoctl patch node …`), and `calicoctl node status` shows the node's BGP sessions. On each lab node, `calicoctl` is a small wrapper script: it runs the `calicoctl` binary from the `calico/calico` image that the node already pulled, with the node's kubeconfig and Calico's run folder `/var/run/calico`, where BIRD's control socket lives.

That is how `calicoctl node status` can ask BIRD for its sessions. Because it asks the local BIRD, it shows only that node's view: run it on the node you are asking about.

```show
title: A new pod, from the CNI call to a BGP route
text: Step through what each of Calico's parts does when a pod starts on cp, the control-plane node of the calico-fabric labs.
simplifies: Felix's policy rules and the CNI result's details are left out, and confd's work is shown once, though it runs whenever the datastore changes. The block, address and interface name are from a trial run of calico-fabric-install.
scene:
  type: ladder
  from: "calico-fabric-install trial on node cp, Calico 3.33.1 on k3s"
  parties: [{ctrd: containerd}, {cni: "calico + calico-ipam"}, {api: Kubernetes API}, {felix: Felix}, {confd: confd}, {bird: BIRD}]
simulate:
  - caption: containerd has made the new pod's network namespace and calls the calico plugin with ADD, as the conflist says.
    send:
      - from: ctrd
        to: cni
        label: "CNI ADD, eth0"
        pdu: {proto: CNI call, CNI_COMMAND: ADD, CNI_IFNAME: eth0, ipam: calico-ipam}
  - caption: The calico plugin delegates the address to calico-ipam, which looks in the datastore for a block affine to cp with a free address.
    send: [{from: cni, to: api, label: "free address in a block of cp's?"}]
  - caption: cp owns 10.42.242.64/26, and 10.42.242.65 is free. calico-ipam records it as used in that block.
    send: [{from: api, to: cni, label: "10.42.242.65 in 10.42.242.64/26"}]
  - caption: The plugin makes a veth pair. The pod's end is eth0 with 10.42.242.65/32; the host's end is calic73609d8fb6, and the host gets a route to the /32 through it. It answers containerd with the result.
    send: [{from: cni, to: ctrd, label: "result: 10.42.242.65/32"}]
    mark: {cni: "calic73609d8fb6, /32"}
  - caption: Felix watches the datastore, sees the new pod and its address, and programs cp's kernel for it, including proxy ARP on calic73609d8fb6 and the policy rules for the pod.
    send: [{from: api, to: felix, label: "pod and address"}]
    mark: {felix: "proxy ARP, rules"}
  - caption: confd writes BIRD's configuration from the datastore, with cp's blocks in it. BIRD announces the whole block 10.42.242.64/26, not one route per pod, so the other nodes learn one route for up to 64 pods.
    send: [{from: api, to: confd, label: "BGP config, cp's blocks"}, {from: confd, to: bird, label: "bird.cfg, reload"}]
    mark: {bird: "announce /26 to peers"}
```

```quiz
question: "On w1, Felix runs but BIRD has stopped. What does kubectl -n kube-system get pods -o wide show for w1's calico-node, and why?"
choices:
  - text: "1/1 Running: Felix still programs the routes"
    why: "The readiness check asks BIRD as well as Felix, so a stopped BIRD makes the pod not ready."
  - text: "0/1 Running: the pod runs, but its readiness check, which asks both Felix and BIRD, fails"
    correct: true
    why: "The manifest's readiness check runs with --felix-ready and --bird-ready; either one failing makes the pod not ready."
  - text: "CrashLoopBackOff: Kubernetes restarts the whole pod"
    why: "A failing readiness check only marks the pod not ready; restarts come from the liveness check."
```

## IP pools and blocks: addresses handed out in /26s

**The plain idea.** A hotel chain doesn't book every room through head office. Head office gives each hotel a range of room numbers, and the hotel's own front desk books them. Head office only steps in when a hotel runs out. Calico's address management (IPAM, IP address management) works like that: the pool is the chain's whole range, a block is one hotel's range, and each node is a hotel.

**The pool.** An `IPPool` resource names the range and how traffic from it travels. In the labs it is `default-ipv4-ippool` with `cidr: 10.42.0.0/16`: calico-node creates it at first start from the manifest's `CALICO_IPV4POOL_CIDR`, which you set in `calico-fabric-install`. Its fields that matter here:

| Field | What it means | Default |
|---|---|---|
| `cidr` | the pool's range | none; the manifest's `CALICO_IPV4POOL_CIDR` sets the first pool's |
| `blockSize` | the size of each block, as a prefix length, from 20 to 32 for IPv4; fixed once the pool is made | 26 (64 addresses) |
| `ipipMode` | when to use IP-in-IP: `Always`, `CrossSubnet` or `Never` | `Never` in the resource; the manifest sets the first pool to `Always` |
| `vxlanMode` | when to use VXLAN, the same three values; never on together with `ipipMode` | `Never` |
| `natOutgoing` | rewrite a pod's source address to the node's when it leaves the pools | `false` in the resource |
| `nodeSelector` | which nodes may take blocks from this pool | `all()` |

**Blocks and affinity.** When a node needs an address and has no block with room, calico-ipam claims a free /26 from the pool and writes a **block affinity**: block, node, state. From then on, that node's pods get addresses from that block. On the lab's three-node cluster, built with the small Kubernetes distribution k3s, each node got one /26 in the trial run:

| Node | Rack | Its block |
|---|---|---|
| `cp` | rack 1, `192.168.1.10` | `10.42.242.64/26` |
| `w1` | rack 1, `192.168.1.11` | `10.42.190.64/26` |
| `w2` | rack 2, `192.168.2.12` | `10.42.80.192/26` |

The blocks are scattered through the pool, not lined up from the start, and your run will show different ones. What matters is the shape: one /26 per node, so every other node and router needs one route per node, not one per pod. A busy node claims a second block when the first fills up, up to `maxBlocksPerHost` (20 by default) in the `IPAMConfig` resource.

**Why blocks, and not one address at a time.** Calico's IPAM guide gives the reason directly: blocks let Calico aggregate the addresses of pods on the same node, which reduces the size of the routing table ([Calico: get started with IP address management](https://docs.tigera.io/calico/latest/networking/ipam/get-started-ip-addresses)).

Without blocks, every pod start and stop anywhere would be a route change on every other node and router. With them, a pod that starts inside an existing block changes nothing outside its node; only claiming or releasing a whole block does. The trade-off is waste: a node that runs three pods still holds a whole block of 64 addresses. The first fold below shows how a pool's block size trades that waste against the number of routes.

**The blackhole route.** For each block it owns, a node keeps a **blackhole route**: a route for the whole /26 whose action is "drop". Felix writes it, with the route protocol number 80 that marks Felix's routes. The pod routes are /32s, so the kernel's longest-match rule (the most specific route wins) picks a pod's own route whenever the address is in use; only addresses nobody holds fall through to the blackhole.

Without it, a packet for an unused address in the block would follow a less specific route, such as the node's default route, back out into the network. Once the network has learned that the whole /26 lives behind this node, as it does when nodes peer with their leaf, the network would send it straight back: a loop until the packet's time to live (TTL) runs out. The blackhole makes the node the end of the line for its own block.

<details class="deeper"><summary>Going deeper: borrowing and strict affinity</summary>

- If a node can't claim a new block (the pool is used up, or it reached `maxBlocksPerHost`), Calico IPAM may give a pod a single address from another node's block. That address is then a /32 the owning node doesn't serve. Felix's route code deals with this case: it never installs a block's blackhole over a /32, which could be a borrowed address or a new pod.
- `IPAMConfig`'s `strictAffinity: true` forbids borrowing. Calico's documentation describes it as the setting under which "borrowing IP addresses is not allowed".
- What a borrowed address costs: it sits inside another node's block, so every route for that block leads to the wrong node. Only a route more specific than the block, a /32 for that one address toward the node that really holds it, gets its packets to the right place, and a leaf's inbound filter must then allow lengths from the block size up to /32 (`ge 26`), not exactly /26.
- What `strictAffinity: true` costs: a node that can't claim a block of its own can't give its pods addresses at all, so its new pods fail to start instead. Watch the pool's use (`calicoctl ipam show`) before it runs out.
- `blockSize` can be smaller (a /28, 16 addresses, for small nodes) or larger. A smaller block wastes fewer addresses per node but means more routes in the network.
- `calico-kube-controllers`' node controller cleans up the records of a node that no longer exists, so its blocks go back to the pool.

</details>

<details class="deeper"><summary>Going deeper: IPv6 pools and blocks</summary>

- A dual-stack cluster has a second pool, `default-ipv6-ippool`, and every pod gets one address from each. Calico's IP pool reference gives the IPv6 block size as 116 to 128, with a default of 122: a /122 holds $2^{128-122} = 64$ addresses, as many as an IPv4 /26.
- The manifest is IPv4 only as shipped. Calico's IPv6 guide lists what to change: `assign_ipv6` (and `assign_ipv4`) in the CNI configuration's `ipam` section, `IP6=autodetect` and `FELIX_IPV6SUPPORT=true` in calico-node's environment, and `CALICO_IPV6POOL_CIDR` for a cluster not built with kubeadm. The guide, like k3s's, says dual stack is for new clusters.
- IP-in-IP is IPv4 only, so an IPv6 pool uses VXLAN (70 bytes of overhead over IPv6, in Calico's MTU guide) or no encapsulation. With none, the nodes announce their /122s over BGP sessions of their own, IPv6 unicast between IPv6 addresses, and the leaves need an IPv6 filter next to the IPv4 one.
- `calico-dual-stack` builds all of this on the lab fabric.

</details>

```show
title: cp's routing table, read line by line
text: Step through the three kinds of Calico route on cp after the install, as ip route prints them.
simplifies: Trimmed to three of cp's routes; the route to w1's block, which looks like the one to w2's, and the node's own LAN and default routes are left out.
scene: {type: terminal, host: "root@cp", prompt: "#", from: "calico-fabric-install trial on cp, Calico 3.33.1 on k3s, IP-in-IP"}
simulate:
  - caption: The first line is the route to w2's whole block, 64 addresses in one route. It goes through the IP-in-IP tunnel device tunl0 to w2's own address. Felix wrote it (proto 80); the tunnel's MTU is 1480, 20 bytes less than the LAN's 1500.
    run:
      cmd: ip route
      out: |
        10.42.80.192/26 via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480
        blackhole 10.42.242.64/26 proto 80
        10.42.242.65 dev calic73609d8fb6 scope link
      hl: {"10.42.80.192/26 via 192.168.2.12 dev tunl0": info}
  - caption: The second line is cp's own block, as a blackhole. A packet to an address in 10.42.242.64/26 that no pod holds stops here and is dropped.
    run: {hl: {"blackhole 10.42.242.64/26": warn}}
  - caption: The third line is one pod, 10.42.242.65, a /32 with no via, so it is directly on the host's end of its veth, calic73609d8fb6. It is more specific than the blackhole, so packets for this pod reach it.
    run: {hl: {"10.42.242.65 dev calic73609d8fb6 scope link": ok}}
```

```show
title: A packet for an address no pod holds
text: Step through a pod on w2 reaching a real pod in cp's block, and then an address in that block that nobody holds.
simplifies: The IP-in-IP tunnel is drawn as one link from w2 to cp; the leaves and the spine it crosses, and the replies, are left out. The block and pod address are from a calico-fabric-install trial run.
stage:
  nodes:
    pb: {at: [40, 140], kind: host, label: "pod on w2"}
    w2: {at: [280, 140], kind: router, label: "w2"}
    cp: {at: [560, 140], kind: router, label: "cp"}
    pc: {at: [840, 140], kind: host, label: "10.42.242.65"}
  links: [pb-w2, {w2-cp: IP-in-IP}, cp-pc]
tables:
  cp's routes:
    columns: [destination, action]
    rows: [["10.42.242.65", "dev calic73609d8fb6"], ["10.42.242.64/26", "blackhole: drop"]]
simulate:
  - caption: The pod on w2 sends to 10.42.242.65. w2's route for 10.42.242.64/26 sends it through the tunnel to cp.
    send: [{path: [pb, w2, cp], label: "→ 10.42.242.65"}]
    ports: {w2:cp: {text: "→ cp's block", tone: info}}
  - caption: cp looks up 10.42.242.65. Both of its routes match, and the longest, the /32, wins, so the packet goes to the pod's veth.
    send: [{from: cp, to: pc, label: "/32 route"}]
    ports: {cp:pc: {text: delivered, tone: ok}}
  - caption: Now the pod sends to an address in the same block that no pod holds. w2 can't tell; its one route covers the whole /26, so the packet goes to cp all the same.
    send: [{path: [pb, w2, cp], label: "→ unused address"}]
    ports: {cp:pc: null}
  - caption: At cp only the /26 blackhole matches. cp drops the packet, instead of sending it out by a less specific route, where a fabric that routes the block to cp would hand it straight back.
    send: [{path: [cp, pc], label: "→ unused address", drop: "blackhole /26"}]
    ports: {cp:pc: {text: dropped here, tone: bad}}
```

You read the pool, each node's block affinity and these routes in `calico-fabric-install`.

```quiz
question: "A node runs 30 pods, all from one /26 block. How many routes to those pods does another node need, and what changes with a /28 block size?"
choices:
  - text: "30, one per pod; the block size doesn't matter"
    why: "Other nodes route the whole block; only the owning node has a route per pod, to each veth."
  - text: "One, for the whole /26; with /28 blocks (16 addresses) the node needs two blocks, so every other node and router needs two routes for it"
    correct: true
    why: "A block is announced (or programmed) as one route, so the number of routes per node is the number of blocks it owns."
  - text: "None: the pods are reached through the node's own address"
    why: "That is true inside a tunnel, but the other nodes still need a route saying which node owns the block."
```

```quiz
question: "You delete cp's blackhole route for its own block, and leaf1 has a BGP route for that block pointing at cp. What happens to a packet for an unused address in the block?"
choices:
  - text: "cp drops it anyway, because no pod has the address"
    why: "Without the blackhole nothing on cp matches the address more specifically than its default route."
  - text: "cp sends it to leaf1 by its default route, leaf1 sends it back to cp by its block route, and so on until its time to live runs out"
    correct: true
    why: "The blackhole is what makes cp the end of the line for its own block."
  - text: "leaf1 answers with an ICMP unreachable at once"
    why: "leaf1 has a valid route for the block, toward cp, so it forwards the packet."
```

## A route per pod, and the gateway that isn't there

**The plain idea.** Every pod has a private phone line straight to the node's switchboard, and nothing else. It doesn't matter who the pod wants to call; it dials the switchboard, and the switchboard connects it. Calico's pods have no neighbors on their own network at all; every packet goes through the node.

**How a pod is wired.** You built this by hand in `cni-plugins-write-a-plugin`, and Calico does exactly the same:

| Where | What Calico sets | Why |
|---|---|---|
| inside the pod | `eth0` with the pod's address as a /32, such as `10.42.242.65/32` | a /32 has no subnet, so every destination is "somewhere else" |
| inside the pod | `169.254.1.1 dev eth0 scope link` and `default via 169.254.1.1 dev eth0` | the gateway is "on the link", and everything goes to it |
| on the node | proxy ARP on the host's end of the veth (`calic73609d8fb6`) | the node answers the ARP question for `169.254.1.1` with its own Media Access Control (MAC) address, without owning the address |
| on the node | `10.42.242.65 dev calic73609d8fb6 scope link` | the way back to the pod |

`169.254.1.1` is a link-local address: Calico's documentation calls it the address of "the Calico router", and it costs no address from the pool. No interface anywhere has it. The host-side veth names start with `cali`, followed by 11 hexadecimal characters of a SHA-1 hash of the pod's namespace and name, so the name is the same every time for the same pod.

Because every packet, even between two pods on the same node, passes through the node's routing, Felix's policy rules see all of it. A shared bridge would let two pods talk past the host's rules.

**Why a link-local gateway.** Calico's FAQ explains the choice of 169.254.1.1: a link-local address saves IP addresses and spares the user from configuring a suitable one, and while the pod's routing table may look odd to someone used to LANs, explicit routes instead of a gateway on the local subnet are, it notes, fairly common in WAN networking ([Calico FAQ](https://docs.tigera.io/calico/latest/reference/faq)).

The 169.254.0.0/16 range was registered with the Internet Assigned Numbers Authority (IANA) for link-local use, and RFC 3927 describes how hosts use it ([RFC 3927 §1](https://www.rfc-editor.org/rfc/rfc3927.html#section-1)). Such an address is only meaningful on one link, which is exactly the scope of a pod's veth.

**Proxy ARP, turned around.** Proxy ARP, written down in 1987, let a gateway answer for hosts on other subnets with its own address and route the packets on ([RFC 1027](https://www.rfc-editor.org/rfc/rfc1027.html)). Calico turns the same mechanism around: the pod is told nothing about any subnet at all, and the node answers for the one address the pod ever asks about.

The consequence to remember is that proxy ARP is a setting on the host's veth; if it is off, the pod's ARP for 169.254.1.1 goes unanswered and the pod can reach nothing.

<details class="deeper"><summary>Going deeper: who wrote down proxy ARP and link-local addresses</summary>

**Proxy ARP, in 1987.** Proxy ARP was written down in October 1987 by Smoot Carl-Mitchell and John Quarterman, from work at the University of Texas at Austin ([RFC 1027](https://www.rfc-editor.org/rfc/rfc1027.html)). Their campus Ethernet had been split into subnets, but many hosts' operating systems didn't support subnets yet, so the gateways answered ARP for hosts on other subnets with their own address and routed the packets on.

**Link-local addresses.** RFC 3927, which describes how hosts use the 169.254.0.0/16 range, was written by Stuart Cheshire, Bernard Aboba and Erik Guttman in May 2005 ([RFC 3927 §1](https://www.rfc-editor.org/rfc/rfc3927.html#section-1)).

</details>

```show
title: A Calico pod sends its first packet off the node
text: Step through pod 10.42.242.65 on cp sending to a pod on w2, from the pod's point of view and then the node's.
simplifies: The reply, the node's own ARP toward the pod and the leaves between cp and w2 are left out. The address, veth and routes are from a calico-fabric-install trial run with IP-in-IP.
stage:
  nodes:
    pc: {at: [40, 140], kind: host, label: "10.42.242.65/32"}
    cp: {at: [340, 140], kind: router, label: "cp"}
    w2: {at: [640, 140], kind: router, label: "w2 192.168.2.12"}
  links: [pc-cp, {cp-w2: tunl0}]
tables:
  the pod's routes:
    columns: [destination, via]
    rows: [["169.254.1.1", "dev eth0, scope link"], [default, "169.254.1.1"]]
  cp's routes:
    columns: [destination, via]
    rows: [["10.42.242.65", "dev calic73609d8fb6"], ["10.42.80.192/26", "192.168.2.12 dev tunl0"]]
simulate:
  - caption: The pod sends to an address in w2's block. With a /32, nothing is on its own subnet, so its default route applies, via 169.254.1.1.
    ports: {pc:cp: {text: "next hop .1.1", tone: info}}
  - caption: The pod needs 169.254.1.1's MAC address and asks with ARP. No interface owns that address.
    send: [{from: pc, to: cp, label: "ARP: who has 169.254.1.1?"}]
  - caption: Felix switched proxy ARP on for calic73609d8fb6, so cp's kernel answers with that veth's own MAC address.
    send: [{from: cp, to: pc, label: "ARP: at the veth's MAC"}]
    ports: {pc:cp: {text: proxy ARP, tone: ok}}
  - caption: The pod sends its packet to that MAC. cp is now an ordinary router, and its route for w2's block points through tunl0, so the packet leaves for w2 inside an IP-in-IP packet.
    send: [{from: pc, to: cp, label: "→ pod in 10.42.80.192/26"}, {from: cp, to: w2, label: "IP-in-IP to 192.168.2.12"}]
    ports: {cp:w2: {text: "tunl0", tone: ok}}
```

```quiz
question: "Pod 10.42.242.65 on cp sends a packet to another pod on cp. Does cp's routing see it?"
choices:
  - text: "No: the two pods are on the same node, so they talk over a shared bridge"
    why: "Calico gives pods no shared bridge; each pod has only its own veth to the node."
  - text: "Yes: the pod's /32 has no subnet, so it sends everything to 169.254.1.1, which is the node, and cp routes the packet to the other pod's veth by its /32 route"
    correct: true
    why: "That is also why Felix's policy rules see traffic between pods on the same node."
  - text: "Only if IP-in-IP is on"
    why: "Encapsulation only matters between nodes; inside a node, routing is the same in every mode."
```

## Getting to another node: IP-in-IP, VXLAN, CrossSubnet or none

**The plain idea.** Back to the buildings. Envelope or no envelope is the question: either the inter-building letter goes inside an envelope addressed to the other building's mail room, or the postal service learns the room numbers and the letter travels as it is. The envelope works everywhere but takes up space; going without needs a postal service that knows your rooms.

**IP-in-IP.** The node puts the pod's whole IP packet inside a new IP packet, from its own address to the other node's (RFC 2003). The outer header is 20 bytes and carries IP protocol number 4, so you filter for it with `proto 4`.

In the trial, cp's route to w2's block is `10.42.80.192/26 via 192.168.2.12 dev tunl0 proto 80 onlink mtu 1480`: the tunnel device `tunl0`, next hop w2's address (`onlink` tells the kernel to treat it as directly reachable through the tunnel), and an MTU of 1480, the LAN's 1500 minus the 20-byte header. Calico's documentation lists IP-in-IP as IPv4 only.

**VXLAN.** The node puts the pod's packet inside an Ethernet frame, inside a VXLAN header, inside a User Datagram Protocol (UDP) packet to port 4789 (RFC 7348). That costs 50 bytes for IPv4: an inner Ethernet header of 14, the 8-byte VXLAN header, 8 bytes of UDP and a 20-byte outer IP header. Calico's MTU table gives 1450 for a 1500-byte network. The device is `vxlan.calico`, and Felix uses the VXLAN Network Identifier (VNI) 4096 by default. VXLAN runs where IP-in-IP is blocked: Calico's documentation names Microsoft Azure.

**What VXLAN was solving.** Neither envelope was designed for containers: IP-in-IP was written for Mobile IP in 1996 (the fold below has both stories), and VXLAN's problem statement is about data centers full of virtual machines (VMs): switches' tables filling with VM MAC addresses, the limit of 4094 virtual LANs (VLANs) set by the 12-bit VLAN ID, and the Spanning Tree Protocol (STP) leaving links unused ([RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)). Its answer is to carry Layer 2 frames over an IP network, which is why it wraps a whole Ethernet frame and costs 30 bytes more than IP-in-IP.

In Calico the practical gain is the one above: VXLAN is supported in places where IP-in-IP is not supported. Calico's guide calls the extra overhead slight, and says that unless workloads are very network intensive, the difference is not something you would typically notice ([Calico: overlay networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip)).

<details class="deeper"><summary>Going deeper: where the two envelopes came from</summary>

**Where the two envelopes came from.** Neither was designed for containers. IP-in-IP, RFC 2003, was written by C. Perkins of IBM in October 1996, and its motivation section opens with the Mobile IP working group's need to deliver packets from a mobile node's home network to an agent that can reach the node where it is ([RFC 2003 §2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2)). Its stated reason for an outer header rather than IP's loose source routing option was practical: source routing had unsolved security problems, routers forwarded packets with options slowly, and firewalls might drop them.

VXLAN, RFC 7348 of August 2014, came from eight authors at Storvisor, Cumulus Networks, Arista, Broadcom, Cisco, VMware, Intel and Red Hat, and documents the VXLAN protocol as it was already deployed ([RFC 7348, abstract](https://www.rfc-editor.org/rfc/rfc7348.html)).

</details>

**CrossSubnet.** Set `ipipMode` or `vxlanMode` to `CrossSubnet`, and a node encapsulates only toward nodes in a different IP subnet. Inside one subnet the nodes are on one LAN, so a plain route through the other node's address works. In the labs, cp and w1 share rack 1's `192.168.1.0/24`, and w2 is alone in `192.168.2.0/24`: cp reaches w1's block straight `via 192.168.1.11 dev eth1`, and w2's through the tunnel.

**No encapsulation.** With both modes `Never`, a pod's packet leaves the node with its own pod addresses: this is the native routing from the start of the lesson. Calico's documentation calls this "the highest performance and simplest network", but every router in the path must know where each block lives. A leaf that has never heard of `10.42.0.0/16` drops the packet, or sends it the wrong way. This is what BGP with the fabric, two sections down, is for.

| Mode | On the wire between racks | MTU on a 1500-byte network | What the network must do |
|---|---|---|---|
| IP-in-IP `Always` | IP protocol 4, outer addresses the nodes' | 1480 | route the nodes' addresses, and pass protocol 4 |
| VXLAN `Always` | UDP port 4789, outer addresses the nodes' | 1450 | route the nodes' addresses, and pass UDP 4789 |
| `CrossSubnet` (either kind) | plain inside a subnet, encapsulated across subnets | 1480 or 1450: pods are sized for the tunnel | the same as its kind, for traffic across subnets |
| `Never` | the pod's own packet | 1500 | route every pod block |

**Who writes the routes.** Which program writes the routes to other nodes' blocks is a setting, `programClusterRoutes`, in both the `FelixConfiguration` and the `BGPConfiguration` resources, and the two must agree. In Calico 3.33's manifest the defaults are `EnabledIPIPOnly` for Felix and `EnabledNoEncapOnly` for BGP: Felix programs the routes for IP-in-IP pools (that is the `proto 80` above) and for VXLAN pools, which Felix always handles, from what the datastore says about blocks and nodes; for a pool with no encapsulation, BIRD writes them from what BGP learned, and they show as `proto bird`.

A cluster can change the split, and if both or neither claim a kind of pool, Calico's reference warns, they fight over the routes or there are none. Either way, BIRD still announces the blocks over BGP whenever BGP is on.

<details class="deeper"><summary>Going deeper: MTU detection and what changes on a switch</summary>

- The manifest's `veth_mtu: "0"` means "auto-detect": Felix reads the MTU of the node's interfaces and subtracts the overhead of the encapsulation in use. Calico's documentation suggests turning off encapsulations you don't use, so the detection picks the right overhead.
- A pod's `eth0` gets the same MTU as the tunnel, so the pod never builds a packet too big to wrap.
- Switching a pool from one mode to another can break connections that are open at that moment, Calico's documentation warns. In `calico-fabric-encap` you switch with `calicoctl patch ippool default-ipv4-ippool`, and read the routes on the nodes after each change.

</details>

```show
title: One pod packet, four ways across the fabric
text: Step through cp's pod 10.42.242.65 sending to a pod on w1 (same rack) and on w2 (rack 2), under each encapsulation mode.
simplifies: leaf1's bridge, which is rack 1's LAN, is drawn as the leaf itself, and replies are left out. Addresses, blocks and MTUs are the lab's and the trial run's; the pods on w1 and w2 are given by their blocks.
stage:
  nodes:
    cp: {at: [40, 40], kind: router, label: "cp 192.168.1.10"}
    w1: {at: [40, 240], kind: router, label: "w1 192.168.1.11"}
    leaf1: {at: [300, 140], kind: router, label: "leaf1 AS 65101"}
    spine1: {at: [540, 40], kind: router, label: "spine1 AS 65001"}
    leaf2: {at: [780, 140], kind: router, label: "leaf2 AS 65102"}
    w2: {at: [980, 240], kind: router, label: "w2 192.168.2.12"}
  links: [cp-leaf1, w1-leaf1, leaf1-spine1, spine1-leaf2, leaf2-w2]
tables:
  the pool:
    columns: [field, value]
    rows: [[ipipMode, Always], [vxlanMode, Never], ["cp → w2's block", "tunl0, MTU 1480"]]
simulate:
  - caption: IP-in-IP, Always. cp wraps the pod's packet in an outer IP header from its own address to w2's. The fabric only routes node addresses and never sees 10.42.
    send:
      - path: [cp, leaf1, spine1, leaf2, w2]
        label: IP-in-IP
        pdu: {proto: IP-in-IP (protocol 4), outer src addr: 192.168.1.10, outer dst addr: 192.168.2.12, inner src addr: 10.42.242.65, inner dst addr: "pod in 10.42.80.192/26"}
        tag: [outer dst addr, inner dst addr]
    ports: {cp:leaf1: {text: "proto 4", tone: info}}
  - caption: VXLAN, Always. The same packet travels in UDP to port 4789 with VNI 4096, 30 bytes more than IP-in-IP, so the tunnel's MTU drops to 1450.
    send:
      - path: [cp, leaf1, spine1, leaf2, w2]
        label: VXLAN
        pdu: {proto: VXLAN in UDP, outer src addr: 192.168.1.10, outer dst addr: 192.168.2.12, UDP dst port: 4789, VNI: 4096, inner dst addr: "pod in 10.42.80.192/26"}
        new: [UDP dst port, VNI]
    ports: {cp:leaf1: {text: "UDP 4789", tone: info}}
    tables: {the pool: {set: [[ipipMode, Never], [vxlanMode, Always], ["cp → w2's block", "vxlan.calico, MTU 1450"]]}}
  - caption: VXLAN, CrossSubnet. w1 is in cp's own subnet, 192.168.1.0/24, so cp sends that packet unwrapped, straight to w1's address on the rack LAN.
    send:
      - path: [cp, leaf1, w1]
        label: plain, same subnet
        pdu: {proto: IPv4 (no tunnel), src addr: 10.42.242.65, dst addr: "pod in 10.42.190.64/26"}
    ports: {cp:leaf1: {text: "plain to w1", tone: ok}}
    tables: {the pool: {set: [[vxlanMode, CrossSubnet], ["cp → w1's block", "via 192.168.1.11 dev eth1"]]}}
  - caption: w2 is in another subnet, 192.168.2.0/24, so the packet to w2's pod is still wrapped in VXLAN.
    send: [{path: [cp, leaf1, spine1, leaf2, w2], label: "VXLAN, across subnets"}]
  - caption: Never. Both modes off; the packet leaves cp with its pod addresses. leaf1 has routes to the node LANs but none to 10.42.80.192/26, so the packet dies at leaf1, until the fabric learns the blocks.
    send: [{path: [cp, leaf1, spine1], label: "→ pod in 10.42.80.192/26", drop: "leaf1: no route"}]
    ports: {cp:leaf1: {text: "pod addresses", tone: warn}}
    tables: {the pool: {set: [[vxlanMode, Never], ["cp → w2's block", "BGP-learned, no tunnel"]], del: ["cp → w1's block"]}}
```

```quiz
question: "Your nodes are in two subnets joined by a router you don't control, which passes IP protocol 4 but knows nothing of your pods. Which pool setting works and avoids encapsulation between nodes of the same subnet?"
choices:
  - text: "ipipMode Never, vxlanMode Never"
    why: "With no encapsulation the router would need routes to every block, and it has none."
  - text: "ipipMode CrossSubnet"
    correct: true
    why: "IP-in-IP crosses the router between node addresses, and inside a subnet the packets go unwrapped."
  - text: "ipipMode Always"
    why: "It works, but wraps every packet, even between nodes on the same LAN."
```

## BGP inside the cluster: the full mesh and route reflectors

**The plain idea.** Ten friends planning a trip could each phone each of the others: that is 45 calls, and every new friend adds a call to everyone. Or they could all phone one organizer, who passes on what each said: ten calls. BGP inside a cluster has the same two options.

**Why a server can speak BGP.** BGP runs over TCP, and its first specification already said that hosts running it "need not be routers" ([RFC 1105 §2](https://www.rfc-editor.org/rfc/rfc1105.html#section-2)). A Calico node is a host that routes for its own pods.

<details class="deeper"><summary>Going deeper: hosts that speak BGP without being routers</summary>

RFC 1105 §2, quoted above, had a non-routing host in mind, one that gathers routes from routers and speaks BGP to a border gateway in another AS. A Calico node is the reverse case, a host that does route for its pods, but both rest on the same idea: speaking BGP doesn't require being a dedicated router.

</details>

**Why iBGP needs a mesh.** All of Calico's nodes share one AS by default, **64512**, so they talk iBGP to each other. BGP has a strict rule for that case: a route learned from one iBGP peer is not passed on to another iBGP peer (RFC 4271, section 9.2; RFC 4456 explains the consequence). So every node must hear every other node's blocks directly: a **full mesh**. Calico builds it by itself, from the list of nodes, with `nodeToNodeMeshEnabled: true` in the `BGPConfiguration` resource named `default`.

**The mesh is as old as BGP.** The requirement was there from the start: RFC 1105 already said that when BGP is used inside one AS, those gateways must have direct BGP sessions with each other, forming a complete graph ([RFC 1105 §2](https://www.rfc-editor.org/rfc/rfc1105.html#section-2)). RFC 4271 keeps the rule, though it doesn't spell out the reasoning; it simply assumes that a consistent view of routes outside the AS comes from all BGP speakers in the AS keeping iBGP with each other ([RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3)).

One mechanical fact sits next to it: a speaker passing a route to an internal peer must not change its AS path, the list of ASes the route has crossed (RFC 4271 §5.1.2), so inside one AS the path gains nothing that could show a route going round in a circle.

**The arithmetic.** A full mesh of $n$ nodes needs $n(n-1)/2$ sessions, and each node keeps $n-1$ of them:

$$\frac{n(n-1)}{2}$$

| Nodes | Sessions in the mesh | Sessions per node |
|---|---|---|
| 3 (the lab) | 3 | 2 |
| 10 | 45 | 9 |
| 100 | 4,950 | 99 |

Calico's documentation says the full mesh "works great for small and medium-size deployments of say 100 nodes or less", and recommends route reflectors beyond that.

**Route reflectors.** RFC 4456 lets a chosen speaker, the **route reflector**, break the rule above on purpose: it passes routes from one of its clients to the others. Each client keeps one session to the reflector instead of one to every node.

To stop a reflected route from circling back, the reflector adds two attributes. `ORIGINATOR_ID` names the router that first announced the route, so that router ignores the route if it comes back. `CLUSTER_LIST` collects the **cluster ID** of every reflector that passed the route on, so a reflector that sees its own ID drops it. A reflector leaves the next hop alone, so traffic still goes straight from node to node; only the routes take the detour.

**What reflection was designed for.** Reflection's stated design criteria were simplicity, an easy move from a full mesh without changing topology or AS, and compatibility with speakers that don't understand reflection ([RFC 4456 §3](https://www.rfc-editor.org/rfc/rfc4456.html#section-3)).

**Why the next hop stays put.** RFC 4456 says a reflector should not modify a route's NEXT_HOP (the router to send its traffic to), AS_PATH, LOCAL_PREF or Multi-Exit Discriminator (MED) attributes, because changing them could lead to routing loops ([RFC 4456 §10](https://www.rfc-editor.org/rfc/rfc4456.html#section-10)). For Calico that rule is what keeps the data path unchanged. The RFC names a cost too: a reflector reflects only its best path, so its clients see one path per prefix, and in some topologies the result may differ from what a full mesh would have chosen ([RFC 4456 §11](https://www.rfc-editor.org/rfc/rfc4456.html#section-11)).

<details class="deeper"><summary>Going deeper: who designed route reflection</summary>

Route reflection was first published in June 1996 as the experimental RFC 1966 by T. Bates and R. Chandra of Cisco, revised in April 2000 with Enke Chen as a third author, and replaced by the standards-track RFC 4456 in April 2006 ([RFC 4456, references](https://www.rfc-editor.org/rfc/rfc4456.html#section-14)). Its introduction calls the full mesh a scaling problem that "has been well documented", with several alternatives proposed; one it cites is AS confederations (RFC 3065). The design was motivated by experience with a very large network with many external connections ([RFC 4456 §3](https://www.rfc-editor.org/rfc/rfc4456.html#section-3)).

</details>

**In Calico.** Three steps make a node a reflector, and you do all three in `calico-fabric-route-reflector`:

1. Give the node a cluster ID: `spec.bgp.routeReflectorClusterID` on its Calico `Node` resource. It is written like an IPv4 address; the lab uses `244.0.0.1`, the value in Calico's own example. Setting it takes the node out of the full mesh at once.
2. Label the node, for example `route-reflector=true`, so a selector can find it.
3. Add a `BGPPeer` with `nodeSelector: all()` and `peerSelector: route-reflector == 'true'`: every node peers with every node that has the label.

Then set `nodeToNodeMeshEnabled: false`. Calico's documentation warns to bring the new sessions up first: with the mesh off and nothing in its place, pod networking breaks. A reflector is a single point of failure for the routes, so production clusters run at least two.

**Reading it.** `calicoctl node status` on a node prints whether Calico is running, then a table of IPv4 BGP peers: the peer's address, the **peer type** (`node-to-node mesh`, `global` for a `BGPPeer` with no node selector, or `node specific`), the state, since when, and BIRD's info, `Established` when the session is up.

```show
title: From a full mesh to one route reflector
text: Step through w2's block reaching cp and w1, first over the full mesh, then through cp as a route reflector.
simplifies: Three nodes, one route; the session setup (OPEN and KEEPALIVE) and the routes the other nodes announce are left out. The AS, block, addresses and cluster ID are the lab's and the trial run's.
stage:
  nodes:
    cp: {at: [300, 40], kind: router, label: "cp AS 64512"}
    w1: {at: [40, 240], kind: router, label: "w1 AS 64512"}
    w2: {at: [560, 240], kind: router, label: "w2 AS 64512"}
  links: [cp-w1, cp-w2, w1-w2]
tables:
  BGP sessions:
    columns: [node, sessions]
    rows: [[cp, "2: w1, w2 (mesh)"], [w1, "2: cp, w2 (mesh)"], [w2, "2: cp, w1 (mesh)"]]
simulate:
  - caption: Full mesh. w2 announces its block to both other nodes itself, because neither may pass an iBGP route on. Three nodes need three sessions.
    send:
      - from: w2
        to: cp
        label: "UPDATE 10.42.80.192/26"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.80.192/26, NEXT_HOP: 192.168.2.12, AS_PATH: "(empty: iBGP)"}
      - {from: w2, to: w1, label: "UPDATE 10.42.80.192/26"}
  - caption: You give cp the cluster ID 244.0.0.1 and the label route-reflector=true, and add a BGPPeer that peers all() with it. cp leaves the mesh and becomes a reflector, with w1 and w2 as its clients.
    ports: {cp:w1: {text: "RR 244.0.0.1", tone: info}, cp:w2: {text: "RR 244.0.0.1", tone: info}}
  - caption: You switch the full mesh off. The w1–w2 session goes away; each worker keeps one session, to cp.
    links: {w1:w2: down}
    tables: {BGP sessions: {set: [[cp, "2: w1, w2 (clients)"], [w1, "1: cp"], [w2, "1: cp"]]}}
  - caption: w2 announces its block to cp only.
    send:
      - from: w2
        to: cp
        label: "UPDATE 10.42.80.192/26"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.80.192/26, NEXT_HOP: 192.168.2.12}
  - caption: cp reflects it to w1, adding w2 as ORIGINATOR_ID and its cluster ID to CLUSTER_LIST. The next hop is still w2, so w1's packets go straight to w2, not through cp. Same routes, fewer sessions.
    send:
      - from: cp
        to: w1
        label: "reflected UPDATE"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.80.192/26, NEXT_HOP: 192.168.2.12, ORIGINATOR_ID: w2, CLUSTER_LIST: 244.0.0.1}
        new: [ORIGINATOR_ID, CLUSTER_LIST]
    ports: {cp:w1: {text: "reflected", tone: ok}}
```

```quiz
question: "A cluster grows from 10 to 40 nodes, all in the full mesh. How many BGP sessions does each node keep before and after, and what would one pair of route reflectors change?"
choices:
  - text: "9 and 39; with two reflectors each ordinary node keeps 2, however large the cluster grows"
    correct: true
    why: "Each node in a full mesh keeps n-1 sessions, and n(n-1)/2 in all grows from 45 to 780; a client keeps one session per reflector."
  - text: "10 and 40; reflectors halve that"
    why: "A node doesn't peer with itself, so it keeps n-1; and a client's sessions don't depend on the cluster's size at all."
  - text: "9 and 39; reflectors change nothing, because traffic still flows node to node"
    why: "The next hop stays the node, but the sessions are what the reflectors cut."
```

## BGP with the fabric: peering with the top-of-rack switch

**The plain idea.** Instead of the buildings phoning each other, each building tells the post office on its own street which room numbers it has, and the post offices tell each other. Then the postal service itself knows every room, and letters need no envelope. In a data center, the post office on the street is the rack's leaf.

**Why peer with the leaf.** In an on-premises data center the leaves are already routers, already running BGP with the spines. If each node announces its blocks to its own leaf, the whole fabric learns where every block lives.

Pods then reach each other with no encapsulation (the `Never` mode above), and so can machines outside the cluster: a server elsewhere in the data center can reach a pod at its own address, with no tunnel and no address translation. Calico's documentation describes this as the usual on-premises design: switch the full mesh off and peer with the top-of-rack routers.

**Why BGP inside a data center at all.** BGP was built for routing between autonomous systems, and RFC 7938 notes that it was not generally deployed as the main routing protocol inside data centers, where an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) was the common choice. That RFC reports the operational experience of running large data centers with external BGP as the only routing protocol ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)). Its arguments are:

- BGP's state machine is simpler than a link-state IGP's, because it relies on TCP.
- A speaker passes on only its best path, so a failure is masked as soon as it finds another.
- With a planned AS numbering scheme, AS path loop detection keeps unwanted long paths out.

Calico's ToR design joins such a fabric.

**Where 64512 comes from.** Calico's default AS is the first number of the 16-bit Private Use range, 64512 to 65534, which RFC 7938 also uses for its fabric ([RFC 7938 §5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1)). RFC 6996 documents that original block of 1023 numbers and adds a much larger one from the four-octet AS space, noting that new uses of BGP such as data center networks needed more private numbers ([RFC 6996 §1](https://www.rfc-editor.org/rfc/rfc6996.html#section-1)).

Private numbers are never registered to anyone, which is why every Calico cluster can default to the same one, and why two networks can pick the same number.

**How it is configured.** A `BGPPeer` with a `peerIP` and an `asNumber` names a router outside Calico. Without a node selector it is a **global** peer: every node peers with it. With `nodeSelector` only matching nodes do, which is what a rack needs. The lab's nodes carry the label `topology.kubernetes.io/zone`, `rack1` or `rack2`:

| BGPPeer | Selects | Peers with |
|---|---|---|
| rack 1 | `topology.kubernetes.io/zone == 'rack1'`: cp and w1 | leaf1, `192.168.1.1`, AS 65101 |
| rack 2 | `topology.kubernetes.io/zone == 'rack2'`: w2 | leaf2, `192.168.2.1`, AS 65102 |

On the leaf's side, the rack's nodes are ordinary eBGP neighbors in AS 64512. In `calico-fabric-bgp-tor` you set them up as a Free Range Routing (FRR) peer group with a filter that lets in only blocks from the pod pool, `10.42.0.0/16`, and nothing else: a leaf shouldn't trust a server to announce, say, a default route.

<details class="deeper"><summary>Going deeper: a pool per rack, so the leaves can aggregate</summary>

- An IP pool's `nodeSelector` chooses which nodes may take blocks from it. Calico's guide to assigning addresses by topology uses it for exactly this: a pool per rack or zone, selected by a node label, so every block in a rack comes from that rack's range.
- With one pool for the whole cluster, a rack's blocks are scattered through `10.42.0.0/16`, and every leaf and spine carries one route per block. With a pool per rack, say `10.42.0.0/17` for rack 1 and `10.42.128.0/17` for rack 2, a leaf could announce its rack's range as one route to the spine (FRR's `aggregate-address … summary-only`), and the spine's table no longer grows with the number of nodes.
- The price: a pod's address now says which rack it is in, a node moved to another rack must get its blocks from the other pool, and Calico's guide notes that IPAM doesn't change the addresses of workloads already running.

</details>

**Something to watch for: one AS in several places.** BGP's oldest loop guard is in the AS path. Every eBGP speaker adds its own AS to the `AS_PATH` attribute when it passes a route on, and a speaker that receives a route whose `AS_PATH` already holds its own AS treats it as a loop and doesn't use it (RFC 4271, section 9.1.2). In a fabric where every leaf and spine has its own AS, that guard is exactly right.

But Calico gives every node the same AS, 64512, in every rack. Follow a block from rack 1 across the fabric to rack 2, and read its `AS_PATH` when it arrives: the card below does that.

**Ways out, in outline.** Operators know three ways out of this situation:

- Let the leaf replace the cluster's AS in the path (FRR's `as-override`).
- Let the node accept its own AS a given number of times (`allowas-in`). Calico's `BGPPeer` has `numAllowedLocalASNumbers`, and its documentation warns that it disables loop prevention.
- Give each rack its own AS (Calico can set `spec.bgp.asNumber` per node).

Which fits, and what each costs, is what `calico-fabric-bgp-tor` has you work out on the running fabric.

**What the specifications say about it.** RFC 4271 defines only the strict check: a route whose AS path holds the local AS is excluded, and how a speaker set to accept its own AS behaves is, in its words, outside the document's scope ([RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)).

RFC 7938 meets the same problem when it reuses private AS numbers on ToR switches. It calls the allowas-in feature not standardized but widely available, and argues that in its Clos (leaf-spine) design loops are no more likely, since every tier adds to the AS path and the top tier still rejects its own AS ([RFC 7938 §5.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.2)).

Calico's own fabric design guide puts the underlying rule plainly: two networks that share an AS number are, to BGP, in the same AS, and BGP has no way to tell a local AS from a foreign one except by its number ([Calico: IP fabric design](https://docs.tigera.io/calico/latest/reference/architecture/design/l3-interconnect-fabric)).

<details class="deeper"><summary>Going deeper: the fabric's own design, and what route reflection doesn't change</summary>

- The spine, `spine1` in AS 65001, peers only with leaves. It never talks to a Kubernetes node, yet with the ToR design it carries every pod block: `show ip route 10.42.0.0/16 longer-prefixes` on it lists them. That is the test the lab grades.
- The ToR design and the route reflector solve different problems. A reflector cuts the number of sessions inside one AS; ToR peering teaches the network outside the cluster where the pods are.
- **BGP in the data center, and private AS numbers.** RFC 7938 was written in August 2016 by Petr Lapukhov of Facebook, Ariff Premji of Arista Networks and Jon Mitchell ([RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html)). RFC 6996, on private AS numbers, is by Jon Mitchell of Microsoft, in July 2013 ([RFC 6996 §1](https://www.rfc-editor.org/rfc/rfc6996.html#section-1)).

</details>

```show
title: rack 1's block travels the fabric to rack 2
text: Step through cp's block 10.42.242.64/26 going from cp to its leaf, across the spine, and down to w2 in rack 2, and watch the AS path grow.
simplifies: One block, one direction; the full mesh is off, the leaves' inbound filters let the block in, and w1's and w2's own blocks travel the same way. The ASes, addresses and block are the lab's and the trial run's.
stage:
  nodes:
    cp: {at: [40, 40], kind: router, label: "cp AS 64512"}
    w1: {at: [40, 240], kind: router, label: "w1 AS 64512"}
    leaf1: {at: [300, 140], kind: router, label: "leaf1 AS 65101"}
    spine1: {at: [540, 40], kind: router, label: "spine1 AS 65001"}
    leaf2: {at: [780, 140], kind: router, label: "leaf2 AS 65102"}
    w2: {at: [980, 240], kind: router, label: "w2 AS 64512"}
  links: [cp-leaf1, w1-leaf1, leaf1-spine1, spine1-leaf2, leaf2-w2]
tables:
  "AS_PATH of 10.42.242.64/26":
    columns: [where, AS_PATH]
    rows: [[at leaf1, "-"], [at spine1, "-"], [at leaf2, "-"], [at w2, "-"]]
simulate:
  - caption: cp's BGPPeer for rack 1 peers it with leaf1 over eBGP. cp announces its block with its own AS in the path and itself as next hop.
    send:
      - from: cp
        to: leaf1
        label: "UPDATE 10.42.242.64/26"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.242.64/26, AS_PATH: "64512", NEXT_HOP: 192.168.1.10}
    tables: {"AS_PATH of 10.42.242.64/26": {set: [[at leaf1, "64512"]]}}
  - caption: leaf1 passes it to the spine, adding its own AS 65101 in front.
    send:
      - from: leaf1
        to: spine1
        label: "UPDATE, AS_PATH 65101 64512"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.242.64/26, AS_PATH: "65101 64512"}
    tables: {"AS_PATH of 10.42.242.64/26": {set: [[at spine1, "65101 64512"]]}}
  - caption: spine1 now knows where cp's pods are, though it never talked to cp. It passes the route to leaf2 with 65001 in front.
    send:
      - from: spine1
        to: leaf2
        label: "UPDATE, AS_PATH 65001 65101 64512"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.242.64/26, AS_PATH: "65001 65101 64512"}
    ports: {spine1:leaf2: {text: "carries the /26", tone: ok}}
    tables: {"AS_PATH of 10.42.242.64/26": {set: [[at leaf2, "65001 65101 64512"]]}}
  - caption: leaf2 sends it to w2 with 65102 in front. Read the end of the path, 64512, and w2's own AS. RFC 4271's loop rule decides what w2 does with this route; in calico-fabric-bgp-tor you see what that means for rack 2's pods.
    send:
      - from: leaf2
        to: w2
        label: "UPDATE, AS_PATH ends in 64512"
        pdu: {proto: BGP UPDATE, NLRI: 10.42.242.64/26, AS_PATH: "65102 65001 65101 64512"}
        new: [AS_PATH]
    ports: {leaf2:w2: {text: "own AS in path?", tone: warn}}
    tables: {"AS_PATH of 10.42.242.64/26": {set: [[at w2, "65102 65001 65101 64512"]]}}
```

```quiz
question: "Every node is in AS 64512 and peers with its own rack's leaf. A route from rack 1 is in leaf2's table but not in w2's. What do you check first?"
choices:
  - text: "Whether leaf2's inbound filter accepts it"
    why: "The route is already in leaf2's table, so leaf2 accepted it; what w2 does with it is the question."
  - text: "Whether the AS_PATH w2 receives holds w2's own AS, 64512: then BGP's loop rule makes w2 drop it"
    correct: true
    why: "RFC 4271 section 9.1.2: a route whose path holds the speaker's own AS is not used."
  - text: "Whether w2's session with leaf2 is up"
    why: "Worth a look, but w2's own block reaching the fabric through that session already says it is."
```

## Summary

- Calico makes each node the router for its own pods. Felix and the CNI plugin program the node's kernel, BIRD speaks BGP with the neighbors, and confd writes BIRD's configuration from the datastore.
- Nodes take pod addresses from the IP pool in blocks, by default a /26 of 64 addresses, so other nodes and routers need one route per block instead of one per pod.
- A node keeps a blackhole route for each block it owns, so a packet for an unused address is dropped there instead of looping between the node and the network.
- A pod has a /32 address and sends everything to 169.254.1.1, an address no interface has. The node answers for it with proxy ARP and routes the packet.
- IP-in-IP adds 20 bytes and VXLAN over IPv4 adds 50, and both cross a network that knows only the nodes' addresses. CrossSubnet wraps only traffic between subnets. With no encapsulation, every router on the path needs a route to the pod block.
- A route learned from one iBGP peer is not passed on to another, so nodes in one AS need a full mesh of $n(n-1)/2$ sessions. With route reflectors, each client keeps one session per reflector, and the next hop, and so the data path, stays the same.
- When each node peers with its top-of-rack leaf, the whole fabric learns where every block lives. Pods then need no tunnel, and machines outside the cluster can reach them.
- With every node in the same AS, a block that crosses the fabric reaches the other rack with the receiver's own AS in its path, and BGP's loop rule makes the receiver drop it. The leaf can rewrite the path, the node can accept its own AS, or each rack can have its own number.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Felix | Calico's daemon that programs a node's routes, policy rules and interface settings | Calico's parts on a node |
| BIRD | the BGP daemon on each node; it announces the node's blocks and learns the others' | Calico's parts on a node |
| confd | the daemon that writes BIRD's configuration from the datastore | Calico's parts on a node |
| IP pool | a range of addresses Calico may give to pods, with its encapsulation settings | IP pools and blocks |
| Block | a fixed-size piece of a pool, by default a /26, that belongs to one node | IP pools and blocks |
| Blackhole route | a route for a node's whole block that drops packets for addresses no pod holds | IP pools and blocks |
| Proxy ARP | the node answering ARP for the pods' gateway, an address it doesn't own | A route per pod |
| CrossSubnet | encapsulating only toward nodes in a different IP subnet | Getting to another node |
| Full mesh | an iBGP session between every pair of nodes | BGP inside the cluster |
| Route reflector | a BGP speaker allowed to pass iBGP routes on to its iBGP clients | BGP inside the cluster |
| Top-of-rack (ToR) peering | an eBGP session from each node to its own rack's leaf | BGP with the fabric |
| AS path | the list of ASes a route has crossed; a speaker that finds its own AS in it doesn't use the route | BGP with the fabric |

## Check your understanding

1. A leaf's inbound filter for the nodes reads `permit 10.42.0.0/16 ge 26 le 26`: exactly /26, nothing longer. Everything works for months. What breaks first, and when?

   <details class="deeper"><summary>Answer</summary>

   Nothing, until an address is borrowed: a node that can't claim a block of its own gives a pod an address from another node's block, and only a /32 for that address can lead to the right node. The leaf drops the /32, so traffic for that pod follows the block's route to the node that doesn't hold it. A pool made later with another block size breaks the same way. `ge 26` alone, as in the labs, allows every length from 26 to 32.

   </details>

2. The default pool has `ipipMode: Always`, and a team asks to reach its pods from a server elsewhere in the data center at the pods' own addresses. What has to change, and is CrossSubnet enough?

   <details class="deeper"><summary>Answer</summary>

   The server's routers must know which node owns each block, so the nodes must announce their blocks to the fabric (peering with the leaves), and the pool must stop wrapping the replies: `Never`. CrossSubnet isn't enough on its own: it only decides whether to wrap traffic between nodes, and it still leaves the fabric with no routes to the blocks.

   </details>

## Where you'll see this

- The `calico-fabric` series, four labs on one three-node k3s cluster in two racks of an FRR leaf-spine fabric (spine1 in AS 65001; leaf1 in AS 65101 with cp and w1 on `192.168.1.0/24`; leaf2 in AS 65102 with w2 on `192.168.2.0/24`; the registry node `reg` at `192.168.1.5` holding Calico's images):
  - `calico-fabric-install`: install Calico from the lab registry, set the pool to `10.42.0.0/16` and the address detection to `eth1`, read the blocks, the blackhole routes, the routes to each pod and the IP-in-IP tunnel.
  - `calico-fabric-encap`: switch the pool to VXLAN, to `CrossSubnet` and to no encapsulation, and capture each on the fabric's links.
  - `calico-fabric-route-reflector`: read the full mesh with `calicoctl node status`, make cp a route reflector, and switch the mesh off.
  - `calico-fabric-bgp-tor`: peer each node with its own leaf, so the fabric carries every pod block, and find out why rack 2 still can't reach rack 1's pods.
- `calico-dual-stack`: the same cluster with an IPv6 pool next to the IPv4 one, its /122 blocks carried over BGP to the leaves and the spine, and a dual-stack Service.
- `calico-troubleshooting`: broken Calico clusters to diagnose with what this module taught.
- Earlier labs the ideas come from: `cni-primer` and `cni-plugins-write-a-plugin` (the CNI call and the routed pod), `platform-kubernetes-pod-network` (flannel's VXLAN overlay) and `dc-leaf-spine-underlay` (the fabric and its eBGP design).

## Reference

- [Calico 3.33: component architecture](https://docs.tigera.io/calico/latest/reference/architecture/overview): Felix (interface management, ARP responses and forwarding, routes, access control lists, state reporting), BIRD (the BGP client, route reflection), confd (writes BIRD's configuration from the datastore), the CNI and IPAM plugins, kube-controllers, the Kubernetes datastore, calicoctl.
- [Calico v3.33.1 manifest `manifests/calico.yaml`](https://github.com/projectcalico/calico/blob/v3.33.1/manifests/calico.yaml): the three images `quay.io/calico/node`, `quay.io/calico/calico` and `quay.io/calico/third-party-cni-plugins` and what runs from each; `10-calico.conflist` with `calico`, `calico-ipam` and `portmap`; `veth_mtu: "0"`; `CALICO_IPV4POOL_IPIP: Always`, `CALICO_IPV4POOL_VXLAN: Never`; the readiness check on Felix and BIRD; kube-controllers' `node,loadbalancer` controllers; the custom resource definitions, including `FelixConfiguration`'s `programClusterRoutes` (default `EnabledIPIPOnly`), `vxlanPort` (4789) and `vxlanVNI` (4096), `BGPConfiguration`'s `asNumber` (default 64512) and `BGPPeer`'s `numAllowedLocalASNumbers`.
- [Calico: IP pool resource](https://docs.tigera.io/calico/latest/reference/resources/ippool): `cidr`, `blockSize` (default 26, 20–32, fixed at creation; for IPv6 default 122, 116–128), `ipipMode` and `vxlanMode` (`Always`, `CrossSubnet`, `Never`), `natOutgoing`, `nodeSelector`.
- [Calico: IPAM configuration resource](https://docs.tigera.io/calico/latest/reference/resources/ipamconfig): `strictAffinity` (no borrowing) and `maxBlocksPerHost` (default 20); [change IP pool block size](https://docs.tigera.io/calico/latest/networking/ipam/change-block-size): blocks of 64 addresses by default.
- [Calico Felix route manager, v3.33.1](https://github.com/projectcalico/calico/blob/v3.33.1/felix/dataplane/linux/route_mgr.go) and [dataplane defaults](https://github.com/projectcalico/calico/blob/v3.33.1/felix/dataplane/linux/dataplanedefs/dataplane_defs.go): blackhole routes for the node's local IPAM blocks, never over a /32, and Felix's route protocol 80.
- [Calico FAQ: why does my container have a route to 169.254.1.1?](https://docs.tigera.io/calico/latest/reference/faq): the link-local gateway, proxy ARP on the host's interface, a /32 per pod.
- [Calico: overlay networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip): IP-in-IP and VXLAN, `CrossSubnet`, IP-in-IP IPv4 only, VXLAN where IP-in-IP is blocked (Azure), no encapsulation as the highest performance, who programs the cluster routes, mode changes disrupting connections.
- [Calico: configure MTU](https://docs.tigera.io/calico/latest/networking/configuring/mtu): overhead of 20 bytes for IP-in-IP and 50 bytes for VXLAN over IPv4; 1480 and 1450 on a 1500-byte network; auto-detection.
- [Calico: configure BGP peering](https://docs.tigera.io/calico/latest/networking/configuring/bgp): the full mesh and "100 nodes or less", route reflectors (`routeReflectorClusterID` `244.0.0.1`, the label, the `peerSelector` peer), turning off `nodeToNodeMeshEnabled` safely, ToR peers global and per rack, the default AS 64512 and per-node AS, `calicoctl node status`.
- [Calico: BGP configuration resource](https://docs.tigera.io/calico/latest/reference/resources/bgpconfig) and [BGP peer resource](https://docs.tigera.io/calico/latest/reference/resources/bgppeer): `asNumber`, `nodeToNodeMeshEnabled`; `peerIP`, `asNumber`, `nodeSelector`, `peerSelector`, global and node-specific peers, `numAllowedLocalASNumbers` ("disables BGP loop prevention").
- [calicoctl node status](https://docs.tigera.io/calico/latest/reference/calicoctl/node/status): the output's columns, run on the node itself.
- [Calico: IP autodetection](https://docs.tigera.io/calico/latest/networking/ipam/ip-autodetection) and [kube-controllers configuration](https://docs.tigera.io/calico/latest/reference/resources/kubecontrollersconfig): `first-found` and `interface=`; the node controller cleaning up after deleted nodes, the load balancer controller.
- [RFC 4271, A Border Gateway Protocol 4 (BGP-4)](https://www.rfc-editor.org/rfc/rfc4271.html): the `AS_PATH` attribute and its prepending (section 5.1.2), routes whose path holds the speaker's own AS excluded (section 9.1.2), iBGP routes not passed to other iBGP peers (section 9.2).
- [RFC 4456, BGP Route Reflection](https://www.rfc-editor.org/rfc/rfc4456.html): the full mesh and its $n(n-1)/2$ sessions, reflectors and clients, `ORIGINATOR_ID`, `CLUSTER_LIST` and the cluster ID, the next hop left unchanged.
- [RFC 2003, IP Encapsulation within IP](https://www.rfc-editor.org/rfc/rfc2003.html): the 20-byte outer header, IP protocol 4.
- [RFC 7348, Virtual eXtensible Local Area Network (VXLAN)](https://www.rfc-editor.org/rfc/rfc7348.html): the 8-byte VXLAN header and the 24-bit VNI, inside UDP to port 4789, with the inner Ethernet frame.
- [Calico: configure dual stack or IPv6 only](https://docs.tigera.io/calico/latest/networking/ipam/ipv6): `assign_ipv6`, `IP6`, `FELIX_IPV6SUPPORT`, `CALICO_IPV6POOL_CIDR`, new clusters only (Going deeper: IPv6).
- [Calico: assign IP addresses based on topology](https://docs.tigera.io/calico/latest/networking/ipam/assign-ip-addresses-topology): a pool per rack or zone with `nodeSelector`, running workloads keep their addresses (Going deeper: a pool per rack).
- [Calico: FelixConfiguration resource](https://docs.tigera.io/calico/latest/reference/resources/felixconfig): `programClusterRoutes`, kept consistent with the BGP configuration's, and what happens when both or neither program a kind of route (Getting to another node).
- Daniel P. Dern, ["Project Calico: Open Source, High-Scale Network Fabric for the Cloud"](https://www.linux.com/news/project-calico-open-source-high-scale-network-fabric-cloud/), Linux.com, September 2, 2015: Calico started by Metaswitch Networks, the July 8, 2014 announcement, Christopher Liljenstolpe (Director, Solutions Architecture) on making each compute server a router with BGP, an internet-backbone style of data center design, overlays' encapsulation and translation steps (Introduction).
- [Calico FAQ](https://docs.tigera.io/calico/latest/reference/faq), "Why use Calico?", "I heard Calico is suggesting layer 2", "Why does my container have a route to 169.254.1.1?": high-scale workload networking, Layer 2 methods' problems at scale, IP connectivity as the core principle, each host a gateway router, BGP distributing the topology, the link-local gateway saving addresses and configuration, explicit routes as in WAN networking.
- [BIRD project page](https://bird.network.cz/): a school project at the Faculty of Mathematics and Physics, Charles University Prague; developed and supported by CZ.NIC Labs.
- [Calico: get started with IP address management](https://docs.tigera.io/calico/latest/networking/ipam/get-started-ip-addresses): blocks aggregate a node's pod addresses and reduce the routing table's size (Why blocks).
- [RFC 3927, Dynamic Configuration of IPv4 Link-Local Addresses](https://www.rfc-editor.org/rfc/rfc3927.html), Cheshire, Aboba and Guttman, May 2005, §1: 169.254/16 registered with IANA for link-local use.
- [RFC 1027, Using ARP to Implement Transparent Subnet Gateways](https://www.rfc-editor.org/rfc/rfc1027.html), Carl-Mitchell and Quarterman, October 1987: proxy ARP at the University of Texas at Austin, hosts whose systems didn't support subnets, the gateway answering for hosts on other subnets.
- [RFC 2003](https://www.rfc-editor.org/rfc/rfc2003.html#section-2), Perkins (IBM), October 1996, §2 Motivation: Mobile IP's need for encapsulation; reasons to prefer encapsulation over the loose source routing option.
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html), Mahalingam et al., August 2014: the authors' organizations, an independent submission documenting the deployed protocol (abstract), and the problem statement: MAC table sizes, the 4094-VLAN limit, STP, multiple tenants (§3).
- [Calico: overlay networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip): VXLAN's slightly larger header, a difference not typically noticed unless workloads are very network intensive.
- Paula Jabloner, ["The Two-Napkin Protocol"](https://computerhistory.org/blog/the-two-napkin-protocol/), Computer History Museum, March 4, 2015: Kirk Lougheed (Cisco) and Yakov Rekhter (IBM), lunch at an IETF meeting in 1989, the napkins, RFC 1105.
- [RFC 1105, A Border Gateway Protocol (BGP)](https://www.rfc-editor.org/rfc/rfc1105.html), Lougheed and Rekhter, June 1989: built on experience with EGP and NSFNET, TCP chosen because it is in virtually all routers and hosts (§1); hosts running BGP need not be routers, BGP gateways inside one AS forming a complete graph (§2).
- [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): a consistent view of exterior routes assumed from all BGP speakers in the AS keeping iBGP with each other; §5.1.2, the AS path unchanged toward internal peers; §9.1.2, accepting one's own AS outside the document's scope.
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html): the full mesh's scaling problem and alternatives (§1, references RFC 1966 of June 1996 by Bates and Chandra, RFC 2796 of April 2000 by Bates, Chandra and Chen, and RFC 3065 on confederations); design criteria (§3); NEXT_HOP, AS_PATH, LOCAL_PREF and MED left unchanged (§10); only the best path reflected, selection that may differ from a full mesh (§11).
- [RFC 7938, Use of BGP for Routing in Large-Scale Data Centers](https://www.rfc-editor.org/rfc/rfc7938.html), Lapukhov (Facebook), Premji (Arista Networks) and Mitchell, August 2016: BGP rarely the primary data center protocol, IGPs such as OSPF, the arguments for external BGP (§4.3, §5.1); the Private Use range 64512–65534 (§5.2.1); allowas-in for reused ASNs, not standardized, loops no more likely in a Clos (§5.2.2).
- [RFC 6996, Autonomous System (AS) Reservation for Private Use](https://www.rfc-editor.org/rfc/rfc6996.html), Mitchell (Microsoft), July 2013, §1: the original block of 1023 private ASNs, data center networks needing more, a second range from the four-octet space, private ASNs not registered.
- [Calico: IP fabric design](https://docs.tigera.io/calico/latest/reference/architecture/design/l3-interconnect-fabric), IP fabric design considerations: two regions sharing an AS number are in the same AS; BGP tells local from foreign ASes only by number.
- [FRR 10.4: BGP, route aggregation](https://docs.frrouting.org/en/stable-10.4/bgp.html): `aggregate-address … summary-only` (Going deeper: a pool per rack).
- [Project Calico on GitHub](https://github.com/projectcalico/calico), the project's README: Calico Open Source as, in the project's words, the most widely adopted solution for container networking and security, on 8M+ nodes daily across 166 countries (Introduction).
- [Microsoft Learn: secure traffic between pods by using network policies in Azure Kubernetes Service](https://learn.microsoft.com/en-us/azure/aks/use-network-policies): Calico as a network policy engine in Azure Kubernetes Service, `--network-policy calico` on Linux and Windows node pools (Introduction).
