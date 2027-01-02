# Dual stack: IPv6 pod blocks over BGP

## Introduction

**Where this module is.** `calico-primer` tells Calico's story: each node routes for its own pods and shares their blocks with the Border Gateway Protocol (BGP). The `calico-fabric` series built that on an IPv4 fabric, ending in `calico-fabric-bgp-tor` with every node peering with its own rack's leaf, so the fabric carries every pod block.

**The problem this lab solves.** A dual-stack cluster gives every pod and Service an address of each family, IPv4 and IPv6, so the fabric must learn the pods' IPv6 blocks as well. BGP-4 was written for IPv4: Request for Comments (RFC) 4760 finds three things in it specific to IPv4, the NEXT_HOP attribute, the AGGREGATOR attribute and the prefixes themselves, and its multiprotocol extensions tie a protocol to each ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)). RFC 2545 then says how to carry IPv6 routes over them, with IPv6's scoped addresses in mind ([RFC 2545](https://www.rfc-editor.org/rfc/rfc2545.html)).

**Where the extensions came from.** RFC 4760, Multiprotocol Extensions for BGP-4, is by T. Bates, R. Chandra, D. Katz and Y. Rekhter, in January 2007 ([RFC 4760](https://www.rfc-editor.org/rfc/rfc4760.html)). RFC 2545, on BGP for IPv6, is by P. Marques and F. Dupont, in March 1999 ([RFC 2545](https://www.rfc-editor.org/rfc/rfc2545.html)).

**Where this lab fits.** This lab comes after the `calico-fabric` series and rebuilds its cluster dual-stack: you install Calico for both families, carry the IPv6 blocks through the fabric over BGP, and give a Service a ClusterIP of each family. `calico-troubleshooting`, the module's last lab, goes back to the IPv4 cluster.

## Before you start

- `calico-primer`: Calico's parts, Internet Protocol (IP) pools and blocks, and the ways Calico shares blocks over the Border Gateway Protocol (BGP).
- The `calico-fabric` series, above all `calico-fabric-install` (installing Calico from the manifest) and `calico-fabric-bgp-tor` (each node peering with its own leaf, the leaves' inbound filter and `as-override`). This lab builds the same cluster again, with IPv6 next to IPv4, and does the IPv6 half of each step.
- `bgp-frr-ipv6-mpbgp` (recommended): Multiprotocol BGP (MP-BGP) for IPv6 on Free Range Routing (FRR), the leaves' routing software; address families and IPv6 next hops.

The lab also assumes that you can read an IPv6 address and prefix, and that you know what a Kubernetes Service and its ClusterIP are.

## Scenario

The platform team has been asked for IPv6 in the cluster: new services must be reachable over IPv6 from the users' Local Area Network (LAN), and the old ones over IPv4 as before. The cluster is the one from the `calico-fabric` series, three k3s nodes in two racks of an FRR leaf-spine fabric, but rebuilt **dual-stack**: k3s was started with an IPv4 and an IPv6 range for pods and for Services, and every node with an address of each family.

The fabric already routes IPv6 between its own links and LANs, and the leaves already peer with the nodes over IPv4. No network plugin is installed yet, so every node is `NotReady`.

In this lab you install Calico for both families, so every pod gets two addresses, carry the new IPv6 pod blocks through the fabric over BGP, and give a Service a ClusterIP of each family.

| Node | Role | IPv4 | IPv6 | Autonomous system (AS) |
|---|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | `2001:db8:0:1::1/127` eth1, `2001:db8:0:2::1/127` eth2 | 65001 |
| `leaf1` | rack 1 leaf; `br0` bridges cp (eth2), w1 (eth3) and reg (eth4) | `192.168.1.1/24` br0, `10.0.1.0/31` eth1 | `2001:db8:1::1/64` br0, `2001:db8:0:1::/127` eth1 | 65101 |
| `leaf2` | rack 2 leaf | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3, `10.0.2.0/31` eth1 | `2001:db8:2::1/64` eth2, `2001:db8:20::1/64` eth3, `2001:db8:0:2::/127` eth1 | 65102 |
| `cp` | k3s control plane, rack 1 (`topology.kubernetes.io/zone=rack1`); pod `c` | `192.168.1.10/24` eth1 | `2001:db8:1::10/64` eth1 | 64512 (Calico) |
| `w1` | worker, rack 1 (`zone=rack1`); pod `a` | `192.168.1.11/24` eth1 | `2001:db8:1::11/64` eth1 | 64512 (Calico) |
| `w2` | worker, rack 2 (`zone=rack2`); pod `b` | `192.168.2.12/24` eth1 | `2001:db8:2::12/64` eth1 | 64512 (Calico) |
| `reg` | lab registry: Calico's images, port 5000 | `192.168.1.5/24` eth1 | — | — |
| `client` | a user's machine outside the cluster | `192.168.20.100/24` eth1 | `2001:db8:20::100/64` eth1 | — |

The routers' loopbacks are `10.255.0.1`, `.11` and `.12`, and `2001:db8:ffff::1`, `::11` and `::12`.

| Range | Use |
|---|---|
| `10.42.0.0/16` | IPv4 pod addresses: Calico's IPv4 pool, in `/26` blocks |
| `2001:db8:42::/56` | IPv6 pod addresses: Calico's IPv6 pool, in `/122` blocks |
| `10.43.0.0/16` | IPv4 Service addresses (ClusterIPs) |
| `2001:db8:43::/112` | IPv6 Service addresses (ClusterIPs) |

All IPv6 addresses are from `2001:db8::/32`, the range set aside for documentation (Request for Comments (RFC) 3849).

## Concepts for this lab

### What dual stack means in Kubernetes

A **dual-stack** cluster gives pods and Services an address of each family, IPv4 and IPv6, instead of one. Kubernetes supports it when every layer is told about both families:

| Layer | What it needs | In this lab |
|---|---|---|
| the cluster (k3s) | an IPv4 and an IPv6 range for pods (`--cluster-cidr`) and for Services (`--service-cidr`), comma-separated | `10.42.0.0/16,2001:db8:42::/56` and `10.43.0.0/16,2001:db8:43::/112` |
| each node | an address of each family (`--node-ip`) | for example `192.168.1.10,2001:db8:1::10` on cp |
| the network plugin | an address of each family for every pod, and routes for both | Calico, which you install in Task 1 |
| kube-proxy, which turns Service addresses into pod addresses on each node | rules for both families | it writes an IPv4 and an IPv6 table of its own |

The k3s documentation says dual-stack networking must be configured when the cluster is first created: a running IPv4 cluster can't be switched over. That is why this cluster was rebuilt rather than changed, and why the start scripts already hold both ranges. The first range given is the cluster's **primary** family, here IPv4.

Dual stack is a stable Kubernetes feature since version 1.23, and enabled by default from 1.21 ([Kubernetes: IPv4/IPv6 dual-stack](https://kubernetes.io/docs/concepts/services-networking/dual-stack/)). Here it is what lets the platform team add IPv6 services, as the Scenario asks, while the IPv4 ones keep working. The cost is that every piece of the path, from the pod's addresses to the fabric's filters, now exists twice, as this lab shows step by step.

### Calico with two families

From the `calico-fabric` series you know one IP pool, `default-ipv4-ippool`. With dual stack Calico keeps a second one, `default-ipv6-ippool`, and its IP address management (IPAM) plugin gives each pod one address from a pool of each family. Calico's manifest is IPv4 only as shipped. Calico's IPv6 guide lists what to change for a manifest install:

| Setting | Where | Does |
|---|---|---|
| `"assign_ipv4": "true"`, `"assign_ipv6": "true"` | the Container Network Interface (CNI) configuration's `ipam` section, in the `calico-config` ConfigMap | asks calico-ipam for an address of each family for every pod |
| `IP6=autodetect` | calico-node's environment | gives each node an IPv6 address for BGP, found the way `IP` finds the IPv4 one |
| `IP6_AUTODETECTION_METHOD=interface=eth1` | calico-node's environment | the IPv6 address comes from `eth1`, like the IPv4 one (`IP_AUTODETECTION_METHOD`) |
| `CALICO_IPV6POOL_CIDR=2001:db8:42::/56` | calico-node's environment | the IPv6 pool's range, the cluster's IPv6 pod range; needed when the cluster wasn't built with kubeadm |
| `FELIX_IPV6SUPPORT=true` | calico-node's environment | lets Felix, Calico's agent on the node, program IPv6 routes and rules (the manifest sets it to `false`) |

Calico's guide also says this is for new clusters, like k3s's. Here the cluster is new: Calico is installed for the first time.

### IPv6 blocks

An IPv6 pool is carved into blocks just like an IPv4 pool. Calico's IP pool reference gives the IPv6 block size as 116 to 128, with a default of **122**. A /122 holds $2^{128-122} = 64$ addresses, the same number as an IPv4 /26: one block per node per family, and a node claims more when it runs out. Each node keeps a blackhole route for each of its IPv6 blocks and a /128 route per pod, the IPv6 versions of the /26 blackhole and the /32 per pod.

The encapsulation modes are not symmetric. Calico's overlay guide lists IP-in-IP as IPv4 only; an IPv6 pool can use Virtual Extensible LAN (VXLAN) or no encapsulation. In this lab both pools use none: the IPv4 pool's `CALICO_IPV4POOL_IPIP` is set to `Never`, and the manifest's IPv6 pool already has VXLAN `Never`. So the fabric must carry both families' blocks.

### BGP for IPv6

BGP carries IPv6 routes as its own **address family**, IPv6 unicast (Multiprotocol BGP, RFC 4760; IPv6 routes over it, RFC 2545). A session can carry one family or several; this lab keeps them apart, as `bgp-frr-ipv6-mpbgp` does: IPv4 routes over sessions between IPv4 addresses, IPv6 routes over sessions between IPv6 addresses.

**Why BGP needed only two new attributes.** RFC 4760 observes that only three things in BGP-4 are specific to IPv4: the NEXT_HOP attribute, the AGGREGATOR attribute and the prefixes themselves. So to carry other protocols, BGP only has to tie a protocol to the next hop and to the prefixes, which it does with an Address Family Identifier and a Subsequent Address Family Identifier ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).

For backward compatibility, the two new attributes, MP_REACH_NLRI and MP_UNREACH_NLRI (NLRI is Network Layer Reachability Information), are optional and non-transitive: a speaker that doesn't support them simply ignores them and doesn't pass them on.

**Why IPv6 next hops come in pairs.** RFC 2545 names the main difference between IPv6 and IPv4 for routing: IPv6 has scoped addresses. A router needs a link-local next hop for routes to directly connected neighbors, yet link-local addresses don't suit BGP's NEXT_HOP rules, so BGP for IPv6 announces a global next hop, followed by a link-local one when the speaker, the next hop and the peer share a subnet ([RFC 2545 §1–3](https://www.rfc-editor.org/rfc/rfc2545.html#section-1)).

You see the effect in Part 2, where the routers' routes point at fe80 addresses.

- **Calico's side.** BIRD (the BIRD Internet Routing Daemon) in calico-node peers with every BGPPeer whose `peerIP` is an address of either family, from the node's own address of that family. So one more BGPPeer per rack, to the leaf's IPv6 address, gives each node an IPv6 session; `calicoctl node status` lists those under its **IPv6 BGP status** heading.
- **The leaf's side.** In FRR a neighbor is activated per address family. The leaves have an IPv6 peer group (neighbors that share settings) for the nodes, `K8S6`:
  - It is activated under `address-family ipv6 unicast`, and turned off under IPv4, which FRR's `traditional` defaults would otherwise activate it in.
  - It has its own inbound filter: an `ipv6 prefix-list` for blocks inside `2001:db8:42::/56` of length 122 or longer, matched by `match ipv6 address prefix-list` in a route map.
  - The same-AS problem from `calico-fabric-bgp-tor` is there in IPv6 too, so the peer group gets `as-override` as well.

| FRR line | Means |
|---|---|
| `ipv6 prefix-list K8S6-PODS seq 10 permit 2001:db8:42::/56 ge 122` | IPv6 prefixes inside the pod range, /122 or longer |
| `route-map K8S6-IN permit 10` / `match ipv6 address prefix-list K8S6-PODS` | let those in; deny everything else |
| `neighbor K8S6 peer-group` / `neighbor K8S6 remote-as 64512` | one group for the rack's nodes, by their IPv6 addresses |
| `address-family ipv4 unicast` / `no neighbor K8S6 activate` | no IPv4 routes over the IPv6 sessions |
| `address-family ipv6 unicast` / `neighbor K8S6 activate` | IPv6 routes over them |
| `neighbor K8S6 route-map K8S6-IN in`, `as-override`, `maximum-prefix 50` | the filter, the AS rewrite and the limit, as for IPv4 |

### A dual-stack Service

A Service says which families it wants with two fields:

| Field | Values | Means |
|---|---|---|
| `ipFamilyPolicy` | `SingleStack` (the default), `PreferDualStack`, `RequireDualStack` | one ClusterIP; one of each family if the cluster is dual-stack; one of each, or the Service is refused |
| `ipFamilies` | `[IPv4]`, `[IPv6]`, `[IPv4, IPv6]`, `[IPv6, IPv4]` | which families, in order; the first is the Service's primary family |

The Service's `.spec.clusterIPs` holds one address per family, in that order, and the older `.spec.clusterIP` is the first of them. A Service's primary family can't be changed once it is made.

Its EndpointSlices, the objects that list a Service's pod addresses, come one per family, and kube-proxy writes the Service into the rules of each family: in this lab kube-proxy runs in its `nftables` mode, with one table per family, `ip kube-proxy` and `ip6 kube-proxy`.

## Part 1 — Calico for both families

**Why.** Every pod is about to get two addresses, so everything Calico does for one family it now does twice: two pools, two blocks per node, two routes per pod, and two node addresses for BGP. The settings that turn the IPv6 half on are few, but each is in a different place, and leaving one out gives a cluster that looks dual-stack and isn't.

**How.** calico-ipam answers the CNI plugin's call for a pod with an address from each family's pool, out of a block of that family that the node owns (claiming one if it has none). The node writes a route per pod for both addresses to the pod's veth, and both families' blocks get a blackhole route.

```show
title: One pod, two addresses
text: Step through the CNI call that gives pod a on w1 an IPv4 and an IPv6 address.
simplifies: One pod and one node; the veth, the routes and the calls to the datastore are folded into one step each.
scene:
  type: ladder
  parties: [{ctrd: "containerd (w1)"}, {cni: "calico CNI plugin"}, {ipam: "calico-ipam"}, {ds: "Calico datastore"}]
  from: "Calico IPv6 guide; IP pool reference; this lab's configuration"
simulate:
  - caption: containerd on w1 asks the CNI plugin to wire pod a into the network (an ADD call). The plugin reads its configuration, whose ipam section now says assign_ipv4 and assign_ipv6.
    send:
      - {from: ctrd, to: cni, label: "ADD pod a"}
  - caption: The plugin asks calico-ipam for addresses. With both assign settings true, calico-ipam asks for one of each family.
    send:
      - {from: cni, to: ipam, label: "one IPv4, one IPv6"}
  - caption: calico-ipam looks for room in w1's blocks of each family, and claims a new block from the pool where w1 has none - a /26 from default-ipv4-ippool, a /122 from default-ipv6-ippool - writing a block affinity for each.
    send:
      - {from: ipam, to: ds, label: "claim /26 and /122 for w1"}
      - {from: ds, to: ipam, label: "blocks w1's", at: 0.5}
    mark: {ipam: "two pools"}
  - caption: It hands the plugin one address from each block. The plugin gives both to the pod's eth0, routes both through the gateway the pod sees, and writes a /32 and a /128 route on w1 to the pod's veth.
    send:
      - {from: ipam, to: cni, label: "10.42.x.y and 2001:db8:42:…"}
    mark: {cni: "both on eth0"}
  - caption: containerd gets both addresses back, and the kubelet reports them in the pod's status.podIPs, primary family first. kubectl get pod -o wide shows only the first.
    send:
      - {from: cni, to: ctrd, label: "result: two IPs"}
    mark: {ctrd: {text: "two IPs", tone: ok}}
```

**Predict.** Before you install anything, `kubectl get nodes -o wide` lists each node's `INTERNAL-IP`. What will `kubectl get node cp -o jsonpath='{.status.addresses}'` show that `-o wide` doesn't?

**Task 1.** Install Calico for both families from `/opt/pyite/calico.yaml`: assign both families in the CNI configuration, give calico-node both node addresses from `eth1`, the IPv6 pool `2001:db8:42::/56` and IPv6 support in Felix, and turn IP-in-IP off in the IPv4 pool. Then apply Calico's BGP settings for IPv4 (`/root/calico-bgp.yaml`) and the three pods (`/root/pods.yaml`).

```bash on:cp
sed -e 's|"type": "calico-ipam"|"type": "calico-ipam", "assign_ipv4": "true", "assign_ipv6": "true"|' \
    -e 's|# - name: CALICO_IPV4POOL_CIDR|- name: CALICO_IPV4POOL_CIDR|' \
    -e 's|#   value: "192.168.0.0/16"|  value: "10.42.0.0/16"|' /opt/pyite/calico.yaml |
  awk '/^            - name: IP$/ {
         print "            - name: IP_AUTODETECTION_METHOD"; print "              value: interface=eth1"
         print "            - name: IP6"; print "              value: autodetect"
         print "            - name: IP6_AUTODETECTION_METHOD"; print "              value: interface=eth1"
         print "            - name: CALICO_IPV6POOL_CIDR"; print "              value: 2001:db8:42::/56" }
       /^            - name: (FELIX_IPV6SUPPORT|CALICO_IPV4POOL_IPIP)$/ { print; want = $3; next }
       want == "FELIX_IPV6SUPPORT" { print "              value: \"true\""; want = ""; next }
       want == "CALICO_IPV4POOL_IPIP" { print "              value: \"Never\""; want = ""; next }
       { print }' >/root/calico.yaml
kubectl apply --server-side -f /root/calico.yaml
```

| Piece | Does |
|---|---|
| the first `sed -e` | adds `assign_ipv4` and `assign_ipv6` to the CNI configuration's `ipam` object, which the manifest ships with only `"type": "calico-ipam"` |
| the next two `-e` | uncomment `CALICO_IPV4POOL_CIDR` and set it to the cluster's IPv4 pod range, as in `calico-fabric-install` |
| `awk`, the first rule | before the line `- name: IP`, adds four environment variables: both autodetection methods on `eth1`, `IP6=autodetect`, and the IPv6 pool's range |
| `awk`, the next three rules | find the entries `FELIX_IPV6SUPPORT` and `CALICO_IPV4POOL_IPIP` and replace the `value:` line under each: `"true"` and `"Never"` |
| `kubectl apply --server-side` | applies the manifest; server-side apply, because some of Calico's resource definitions are too big for the annotation a client-side apply writes |

Calico's resources exist once calico-node has started. Wait for the IPv6 pool, then add the BGP settings and the pods:

```bash on:cp
until calicoctl get ippool default-ipv6-ippool >/dev/null 2>&1; do sleep 3; done
calicoctl apply -f /root/calico-bgp.yaml
kubectl -n kube-system rollout status daemonset/calico-node --timeout=480s
kubectl apply -f /root/pods.yaml
kubectl wait --for=condition=Ready pod/a pod/b pod/c --timeout=180s
```

`/root/calico-bgp.yaml` is the IPv4 BGP from `calico-fabric-bgp-tor`: the full mesh off, AS 64512, and the BGPPeers `rack1-leaf` (`192.168.1.1`, AS 65101) and `rack2-leaf` (`192.168.2.1`, AS 65102). The leaves' IPv4 side, the peer group `K8S` with `K8S-IN` and `as-override`, is already configured. `/root/pods.yaml` starts `a` on w1 and `b` on w2, each serving its own name on port 80 with the label `app=web`, and `c` on cp.

**Observe.** First the node's addresses, the answer to the prediction: the node object lists an `InternalIP` of each family, though `-o wide` shows only the first.

```bash on:cp
kubectl get node cp -o jsonpath='{.status.addresses}'; echo
```

```text
[{"address":"192.168.1.10","type":"InternalIP"},{"address":"2001:db8:1::10","type":"InternalIP"},{"address":"cp","type":"Hostname"}]
```

Then the two pools, the blocks of each family, and pod a's addresses:

```bash on:cp
calicoctl get ippool -o wide
```

```text
NAME                  CIDR               NAT     IPIPMODE   VXLANMODE   DISABLED   DISABLEBGPEXPORT   SELECTOR   ASSIGNMENTMODE
default-ipv4-ippool   10.42.0.0/16       true    Never      Never       false      false              all()      Automatic
default-ipv6-ippool   2001:db8:42::/56   false   Never      Never       false      false              all()      Automatic
```

```bash on:cp
kubectl get blockaffinities.crd.projectcalico.org -o custom-columns=NODE:.spec.node,CIDR:.spec.cidr
kubectl get pod a -o jsonpath='{.status.podIPs}'; echo
```

```text
NODE   CIDR
cp     10.42.242.64/26
cp     2001:db8:42:90:ecd2:ed0e:879c:5240/122
w1     10.42.190.64/26
w1     2001:db8:42:4a:f24d:df93:6f61:f2c0/122
w2     10.42.80.192/26
w2     2001:db8:42:e3:b143:91b7:6f3b:4d80/122
[{"ip":"10.42.190.64"},{"ip":"2001:db8:42:4a:f24d:df93:6f61:f2c0"}]
```

Your blocks differ: Calico picks them from anywhere in the pool. On w1, the routes of each family:

```bash on:w1
ip route | grep 10.42
ip -6 route | grep 2001:db8:42
```

```text
10.42.80.192/26 via 192.168.1.1 dev eth1 proto bird metric 2147483547
10.42.190.64 dev caliacd53aa4120 scope link metric 1024
blackhole 10.42.190.64/26 proto bird
10.42.242.64/26 via 192.168.1.10 dev eth1 proto bird metric 2147483547
2001:db8:42:4a:f24d:df93:6f61:f2c0 dev caliacd53aa4120 metric 1024 pref medium
blackhole 2001:db8:42:4a:f24d:df93:6f61:f2c0/122 dev lo proto bird metric 1024 pref medium
```

And BGP, from cp:

```bash on:cp
calicoctl node status
```

```text
Calico process is running.

IPv4 BGP status
+--------------+---------------+-------+----------+-------------+
| PEER ADDRESS | PEER TYPE     | STATE | SINCE    | INFO        |
+--------------+---------------+-------+----------+-------------+
| 192.168.1.1  | node specific | up    | 01:32:25 | Established |
+--------------+---------------+-------+----------+-------------+

IPv6 BGP status
No IPv6 peers found.
```

### What happened

`calicoctl get ippool -o wide` lists two pools, `default-ipv4-ippool` (`10.42.0.0/16`) and `default-ipv6-ippool` (`2001:db8:42::/56`), both with IP-in-IP and VXLAN `Never`. Each node owns a block of each family, a /26 and a /122, and pod a has two addresses in `status.podIPs`, IPv4 first because it is the cluster's primary family.

On w1, the IPv4 and the IPv6 table each have a blackhole for w1's own block and a route per pod to its veth, a /32 and a /128 through the same interface, `caliacd53aa4120`. w1 already has IPv4 routes for the other nodes' /26s, over its IPv4 session, but none for their /122s.

Inside a pod the IPv6 gateway works like the IPv4 one: `kubectl exec b -- ip -6 route` reads `default via fe80::ecee:eeff:feee:eeee dev eth0`, a link-local address made from the veth's Media Access Control (MAC) address `ee:ee:ee:ee:ee:ee`, which the node answers for.

`calicoctl node status` now has two headings. Under **IPv4 BGP status** the node's session with its leaf is `Established`, as in `calico-fabric-bgp-tor`. Under **IPv6 BGP status** there is no peer yet: nothing tells BIRD about an IPv6 router, so the IPv6 blocks exist only on their nodes. That is Part 2.

```quiz
question: "You forget FELIX_IPV6SUPPORT=true but set everything else. What would you expect?"
choices:
  - text: "Pods get no IPv6 address at all"
    why: "The addresses come from calico-ipam, which the CNI configuration's assign_ipv6 asks for; Felix doesn't hand out addresses."
  - text: "Pods may get IPv6 addresses, but the node doesn't program IPv6 routes and rules for them, so IPv6 to and from the pods doesn't work"
    correct: true
    why: "Felix programs the node's routes and rules, and the manifest's FELIX_IPV6SUPPORT=false keeps it to IPv4."
  - text: "calico-node refuses to start"
    why: "The manifest ships with IPv6 support off, and calico-node runs that way in every IPv4 cluster."
```

```quiz
question: "Why is each node's IPv6 block a /122 and not a /64, the usual size of an IPv6 subnet?"
choices:
  - text: "Calico can't route a /64"
    why: "Block size is a pool setting from 116 to 128; it has nothing to do with what can be routed."
  - text: "A block is a node's share of the pool, and /122 is Calico's default IPv6 block size: 64 addresses, like an IPv4 /26"
    correct: true
    why: "Blocks aren't subnets on a link: pods are routed by /128, and the block only groups them into one route per node."
  - text: "k3s's --cluster-cidr sets it"
    why: "The cluster's range bounds the pool, but the block size is the IP pool's blockSize."
```

## Part 2 — IPv6 blocks across the fabric

**Why.** With no encapsulation, an IPv6 pod address is reachable from another rack only if every router on the way has a route for its /122, exactly as for IPv4. The fabric already has IPv6 sessions between the leaves and the spine; what is missing is the first hop, a session from each node to its leaf that carries the node's IPv6 blocks.

**How.** One more BGPPeer per rack, to the leaf's IPv6 address on the rack LAN, makes BIRD open an IPv6 session from each selected node's IPv6 address. On the leaves, a peer group for the nodes' IPv6 addresses, activated only for IPv6 unicast, takes the blocks in through its own filter, and passes them on to the spine with the other IPv6 routes.

```show
title: w2's IPv6 block travels to rack 1
text: Step through w2's /122 going from w2 to leaf2, across spine1, to leaf1 and rack 1's nodes, over IPv6 sessions.
simplifies: One block, one direction; the IPv4 sessions beside these and the other nodes' blocks are left out. The block stands for whichever /122 w2 claimed.
stage:
  nodes:
    cp: {at: [40, 40], kind: router, label: "cp 2001:db8:1::10"}
    w1: {at: [40, 240], kind: router, label: "w1 2001:db8:1::11"}
    leaf1: {at: [300, 140], kind: router, label: "leaf1 AS 65101"}
    spine1: {at: [540, 40], kind: router, label: "spine1 AS 65001"}
    leaf2: {at: [780, 140], kind: router, label: "leaf2 AS 65102"}
    w2: {at: [980, 240], kind: router, label: "w2 2001:db8:2::12"}
  links: [cp-leaf1, w1-leaf1, leaf1-spine1, spine1-leaf2, leaf2-w2]
tables:
  "w2's /122":
    columns: [where, learned from]
    rows: [[w2, "its own block (blackhole)"]]
simulate:
  - caption: The BGPPeer rack2-leaf-v6 selects w2, so BIRD on w2 opens a session from 2001:db8:2::12 to leaf2's 2001:db8:2::1, in leaf2's peer group K8S6, and announces w2's /122 in the IPv6 unicast family.
    send:
      - from: w2
        to: leaf2
        label: "UPDATE w2's /122"
        pdu: {proto: BGP UPDATE, AFI/SAFI: IPv6 unicast, NLRI: "w2's /122", AS_PATH: "64512", NEXT_HOP: "2001:db8:2::12"}
    ports: {w2:leaf2: {text: "IPv6 session", tone: info}}
  - caption: leaf2 lets it in through K8S6-IN (inside 2001:db8:42::/56, length 122) and passes it to spine1 over their IPv6 session, its own AS in front and itself as the next hop.
    send:
      - {from: leaf2, to: spine1, label: "65102 64512", pdu: {proto: BGP UPDATE, AFI/SAFI: IPv6 unicast, AS_PATH: "65102 64512", NEXT_HOP: "leaf2 (global and link-local)"}}
    ports: {leaf2:w2: {text: "K8S6-IN", tone: info}}
    tables: {"w2's /122": {set: [[leaf2, "w2, 2001:db8:2::12"], [spine1, "leaf2, by its link-local address"]]}}
  - caption: spine1 passes it to leaf1, and leaf1, with as-override, to cp and w1, so they don't find their own AS 64512 in the path.
    send:
      - {from: spine1, to: leaf1, label: "65001 65102 64512"}
      - {from: leaf1, to: w1, label: "as-override", at: 0.5}
    tables: {"w2's /122": {set: [[leaf1, "spine1, by its link-local address"], [w1, "leaf1, by its link-local address"]]}}
  - caption: Now pod b on w2 can reach pod a on w1 over IPv6, with no tunnel - and the replies take the same kind of route back.
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "ICMPv6 b → a", color: "#e8590c"}
    ports: {w1:leaf1: {text: "route installed", tone: ok}}
```

**Predict.** Before Task 2, `kubectl exec b -- ping -6 -c 2 <a's IPv6 address>` fails. Where does the packet stop: on w2, on leaf2, or on the spine?

**Task 2.** Peer every node with its leaf over IPv6: add a BGPPeer per rack to the leaf's IPv6 address, and on each leaf an IPv6 peer group for the rack's nodes with an inbound filter for the IPv6 pod blocks, `as-override` and `maximum-prefix 50`.

```bash on:cp
calicoctl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata: {name: rack1-leaf-v6}
spec: {nodeSelector: "topology.kubernetes.io/zone == 'rack1'", peerIP: "2001:db8:1::1", asNumber: 65101}
---
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata: {name: rack2-leaf-v6}
spec: {nodeSelector: "topology.kubernetes.io/zone == 'rack2'", peerIP: "2001:db8:2::1", asNumber: 65102}
Y
```

On leaf1:

```on:leaf1
configure terminal
ipv6 prefix-list K8S6-PODS seq 10 permit 2001:db8:42::/56 ge 122
route-map K8S6-IN permit 10
 match ipv6 address prefix-list K8S6-PODS
exit
router bgp 65101
 neighbor K8S6 peer-group
 neighbor K8S6 remote-as 64512
 neighbor K8S6 description Kubernetes nodes in rack 1 (Calico, IPv6)
 neighbor 2001:db8:1::10 peer-group K8S6
 neighbor 2001:db8:1::11 peer-group K8S6
 address-family ipv4 unicast
  no neighbor K8S6 activate
 exit-address-family
 address-family ipv6 unicast
  neighbor K8S6 activate
  neighbor K8S6 route-map K8S6-IN in
  neighbor K8S6 as-override
  neighbor K8S6 maximum-prefix 50
 exit-address-family
end
```

```vendors
ios-xe:
  cmd: |
    ipv6 prefix-list K8S6-PODS seq 10 permit 2001:db8:42::/56 ge 122
    route-map K8S6-IN permit 10
     match ipv6 address prefix-list K8S6-PODS
    router bgp 65101
     neighbor K8S6 peer-group
     neighbor K8S6 remote-as 64512
     neighbor 2001:db8:1::10 peer-group K8S6
     neighbor 2001:db8:1::11 peer-group K8S6
     address-family ipv6 unicast
      neighbor K8S6 activate
      neighbor K8S6 route-map K8S6-IN in
      neighbor K8S6 as-override
      neighbor K8S6 maximum-prefix 50
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-15/configuration_guide/rtng/b_1715_rtng_9400_cg/configuring_bgp.html
```

And the same on leaf2, with its AS and its one node:

```on:leaf2
configure terminal
ipv6 prefix-list K8S6-PODS seq 10 permit 2001:db8:42::/56 ge 122
route-map K8S6-IN permit 10
 match ipv6 address prefix-list K8S6-PODS
exit
router bgp 65102
 neighbor K8S6 peer-group
 neighbor K8S6 remote-as 64512
 neighbor K8S6 description Kubernetes nodes in rack 2 (Calico, IPv6)
 neighbor 2001:db8:2::12 peer-group K8S6
 address-family ipv4 unicast
  no neighbor K8S6 activate
 exit-address-family
 address-family ipv6 unicast
  neighbor K8S6 activate
  neighbor K8S6 route-map K8S6-IN in
  neighbor K8S6 as-override
  neighbor K8S6 maximum-prefix 50
 exit-address-family
end
```

**Observe.** The sessions and the routes, at every level:

```on:leaf1
show bgp ipv6 unicast summary
show ipv6 route 2001:db8:42::/56 longer-prefixes
```

```text
…
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
2001:db8:1::10  4      64512        11        19        9    0    0 00:03:12            1        9 N/A
2001:db8:1::11  4      64512        11        19        9    0    0 00:03:12            1        9 N/A
2001:db8:0:1::1 4      65001        23        23        9    0    0 00:13:37            5        9 N/A
…
IPv6 unicast VRF default:
B>* 2001:db8:42:4a:f24d:df93:6f61:f2c0/122 [20/0] via 2001:db8:1::11, br0, weight 1, 00:03:23
B>* 2001:db8:42:90:ecd2:ed0e:879c:5240/122 [20/0] via 2001:db8:1::10, br0, weight 1, 00:03:23
B>* 2001:db8:42:e3:b143:91b7:6f3b:4d80/122 [20/0] via fe80::a8c1:abff:fe93:3962, eth1, weight 1, 00:03:23
```

```on:spine1
show bgp ipv6 unicast
```

```text
…
     Network          Next Hop            Metric LocPrf Weight Path
…
 *>  2001:db8:42:4a:f24d:df93:6f61:f2c0/122
                    fe80::a8c1:abff:fe9d:3394
                                                           0 65101 64512 i
 *>  2001:db8:42:90:ecd2:ed0e:879c:5240/122
                    fe80::a8c1:abff:fe9d:3394
                                                           0 65101 64512 i
 *>  2001:db8:42:e3:b143:91b7:6f3b:4d80/122
                    fe80::a8c1:abff:fee2:5df2
                                                           0 65102 64512 i
…
```

```bash on:cp
calicoctl node status
a6=$(kubectl get pod a -o jsonpath='{.status.podIPs[1].ip}')
kubectl exec b -- ping -6 -c 2 -W 2 $a6
```

```text
…
IPv6 BGP status
+---------------+---------------+-------+----------+-------------+
| PEER ADDRESS  | PEER TYPE     | STATE | SINCE    | INFO        |
+---------------+---------------+-------+----------+-------------+
| 2001:db8:1::1 | node specific | up    | 01:40:52 | Established |
+---------------+---------------+-------+----------+-------------+
PING 2001:db8:42:4a:f24d:df93:6f61:f2c0 (2001:db8:42:4a:f24d:df93:6f61:f2c0): 56 data bytes
64 bytes from 2001:db8:42:4a:f24d:df93:6f61:f2c0: seq=0 ttl=59 time=2.487 ms
64 bytes from 2001:db8:42:4a:f24d:df93:6f61:f2c0: seq=1 ttl=59 time=0.337 ms
…
```

`podIPs[1]` is the pod's second address, the IPv6 one here because IPv4 is the primary family.

### What happened

leaf1's IPv6 summary has two new neighbors, `2001:db8:1::10` and `2001:db8:1::11`, each sending one prefix, its /122, next to the spine. spine1's IPv6 table holds a /122 for every node, each with the AS path of its rack's leaf, just as its IPv4 table holds the /26s.

`calicoctl node status` on cp now lists leaf1 at `2001:db8:1::1` under **IPv6 BGP status**, and b reaches a over IPv6: the prediction's answer is leaf2, which had no route for a's /122 before, though w2 sent the packet there by its route for `2001:db8::/32`.

The next hops between routers are link-local addresses (`fe80::…`), not the links' `2001:db8:0:…` addresses. RFC 2545 lets a BGP speaker send a link-local next hop next to the global one when the peer is on the same link, and FRR installs the link-local one. leaf1 reaches its own nodes by their global addresses, `via 2001:db8:1::11, br0`, the next hops BIRD announced.

Nothing in the IPv6 half was new: the same BGPPeer selection by zone label, the same filter idea, the same loop rule and the same `as-override`. Only the address family and the prefix lengths changed. That is the point of running both families side by side: each needs its own sessions or its own family on a session, its own filter and its own limit, and forgetting one leaves half the cluster unreachable while the other half works.

```quiz
question: "You add the IPv6 BGPPeers but forget `neighbor K8S6 activate` under address-family ipv6 unicast on leaf2. What do you expect?"
choices:
  - text: "The session with w2 never comes up"
    why: "The session can still be set up; what is missing is the family it should carry."
  - text: "leaf2 and w2 exchange no IPv6 routes, so rack 2's IPv6 block never reaches the fabric"
    correct: true
    why: "In FRR a neighbor carries only the address families it is activated in."
  - text: "leaf2 accepts w2's IPv6 block but doesn't filter it"
    why: "No routes of a family that isn't activated are exchanged at all, filtered or not."
```

```quiz
question: "Why does the IPv6 peer group need as-override too?"
choices:
  - text: "Because IPv6 BGP has no loop prevention of its own"
    why: "The AS path and its loop rule are the same in every address family."
  - text: "Because every node is in AS 64512, so a block from the other rack arrives with the receiver's own AS in its path and would be dropped as a loop"
    correct: true
    why: "As in calico-fabric-bgp-tor, the leaf rewrites 64512 with its own AS before it sends the routes to its nodes."
  - text: "Because IPv6 next hops must be rewritten"
    why: "as-override changes the AS path, not the next hop."
```

## Part 3 — A Service with an address of each family

**Why.** A client that only speaks IPv6 needs a Service address it can reach, and the old IPv4 clients still need theirs. A dual-stack Service gives one name two ClusterIPs, one per family, and kube-proxy has to translate both to the pods' addresses of the same family.

**How.** `ipFamilyPolicy: RequireDualStack` asks for one ClusterIP of each family, and `ipFamilies: [IPv6, IPv4]` makes IPv6 the Service's primary family. The EndpointSlice controller writes one EndpointSlice per family, and kube-proxy writes the Service into its `ip kube-proxy` table with the pods' IPv4 addresses and into `ip6 kube-proxy` with their IPv6 addresses.

```show
title: One Service, two ClusterIPs
text: Step through pod c on cp opening the Service web on its IPv6 ClusterIP.
simplifies: One request; the IPv4 ClusterIP works the same way through kube-proxy's ip table, and the reply's translation back is one step.
scene:
  type: ladder
  parties: [{c: "pod c (cp)"}, {kp: "cp: ip6 kube-proxy"}, {a: "pod a (w1)"}]
  from: "Kubernetes dual-stack and virtual IPs docs; this lab's Service web"
simulate:
  - caption: The Service web has two ClusterIPs, one from 2001:db8:43::/112 and one from 10.43.0.0/16, IPv6 first. Its EndpointSlices list a and b, one slice per family.
    mark: {kp: "web: 2 ClusterIPs"}
  - caption: Pod c sends a request to the IPv6 ClusterIP, port 80. It leaves c's eth0 and enters cp's own network stack, where kube-proxy's nftables rules see it.
    send:
      - {from: c, to: kp, label: "TCP [ClusterIP v6]:80"}
  - caption: In the table ip6 kube-proxy, the Service's rule picks one of its IPv6 endpoints and rewrites the destination to it (DNAT). The IPv4 table is never consulted for an IPv6 packet.
    mark: {kp: "DNAT to a's IPv6"}
    send:
      - {from: kp, to: a, label: "TCP [a's IPv6]:80"}
  - caption: Pod a answers; on the way back cp's connection tracking puts the ClusterIP back as the source, so c sees the reply come from the address it asked.
    send:
      - {from: a, to: c, label: "reply from [ClusterIP v6]"}
    mark: {c: {text: "page received", tone: ok}}
```

**Predict.** With `ipFamilies: [IPv6, IPv4]`, which address will `kubectl get svc web` show in its `CLUSTER-IP` column, and where is the other one?

**Task 3.** Make the Service `web` for the pods with `app=web` on port 80, with an address of each family and IPv6 first.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: v1
kind: Service
metadata: {name: web}
spec:
  ipFamilyPolicy: RequireDualStack
  ipFamilies: [IPv6, IPv4]
  selector: {app: web}
  ports: [{port: 80, targetPort: 80}]
Y
```

**Observe.** The Service's addresses and its EndpointSlices:

```bash on:cp
kubectl get svc web -o wide
kubectl get svc web -o jsonpath='{.spec.ipFamilyPolicy} {.spec.ipFamilies} {.spec.clusterIPs}'; echo
kubectl get endpointslices -l kubernetes.io/service-name=web
```

```text
NAME   TYPE        CLUSTER-IP          EXTERNAL-IP   PORT(S)   AGE   SELECTOR
web    ClusterIP   2001:db8:43::5dbc   <none>        80/TCP    20s   app=web
RequireDualStack ["IPv6","IPv4"] ["2001:db8:43::5dbc","10.43.9.124"]
NAME        ADDRESSTYPE   PORTS   ENDPOINTS                                                               AGE
web-bvlc4   IPv4          80      10.42.190.64,10.42.80.192                                               30s
web-vzbdr   IPv6          80      2001:db8:42:e3:b143:91b7:6f3b:4d80,2001:db8:42:4a:f24d:df93:6f61:f2c0   30s
```

Then kube-proxy's two tables, each searched for the ClusterIP of its family:

```bash on:cp
v6=$(kubectl get svc web -o jsonpath='{.spec.clusterIPs[0]}')
v4=$(kubectl get svc web -o jsonpath='{.spec.clusterIPs[1]}')
nft list table ip6 kube-proxy | grep "$v6"
nft list table ip kube-proxy | grep "$v4"
```

```text
			     2001:db8:43::5dbc }
			     2001:db8:43::5dbc . tcp . 80 : goto service-PFISGYVC-default/web/tcp/,
			     10.43.9.124 }
			     10.43.9.124 . tcp . 80 : goto service-PFISGYVC-default/web/tcp/,
```

And the Service from pod c, once per family:

```bash on:cp
kubectl exec c -- wget -qO- -T 3 "http://[$v6]/"
kubectl exec c -- wget -qO- -T 3 "http://$v4/"
```

```text
b
a
```

An IPv6 address in a Uniform Resource Locator (URL) goes in square brackets, so the colons aren't read as a port.

### What happened

`CLUSTER-IP` shows only the primary address, the IPv6 one; `.spec.clusterIPs` holds both, IPv6 first, as `ipFamilies` asked. There are two EndpointSlices, one with `ADDRESSTYPE` `IPv6` and one with `IPv4`, each listing a and b by their addresses of that family.

kube-proxy wrote the Service into both of its tables, `ip6 kube-proxy` with the IPv6 ClusterIP and `ip kube-proxy` with the IPv4 one, each mapping the address and port to the same Service chain name. `nft list tables` on cp lists them next to Calico's own `ip calico` and `ip6 calico`. From c, both addresses answer with `a` or `b`, whichever endpoint the rule picked.

The Service is one object, but for the data path it is two Services that share a name and endpoints. A family missing anywhere along the chain (no IPv6 on the pods, no IPv6 routes in the fabric, a `SingleStack` Service) removes it from the whole path without touching the other.

```quiz
question: "The Service web was made with ipFamilies [IPv6, IPv4]. You now want IPv4 as its primary family. What can you do?"
choices:
  - text: "Edit ipFamilies to [IPv4, IPv6]"
    why: "Kubernetes doesn't allow changing a Service's primary family once it is made."
  - text: "Delete the Service and make it again with ipFamilies [IPv4, IPv6]"
    correct: true
    why: "The primary family is fixed at creation, so the Service has to be made again, with new ClusterIPs."
  - text: "Set ipFamilyPolicy to PreferDualStack"
    why: "The policy decides how many families, not their order."
```

## Implementation notes

- k3s is v1.37.4 with `--flannel-backend=none` and `--disable-network-policy`, both families in `--cluster-cidr`, `--service-cidr` and `--node-ip`, and kube-proxy in its `nftables` mode (`--kube-proxy-arg proxy-mode=nftables`). Each node's start script `/pyite-init.sh` starts k3s and logs it to `/var/log/k3s.log`.
- The nodes' IPv6 addresses are static, with router advertisements off on both ends (`accept_ra=0` on the nodes, `ipv6 nd suppress-ra` on the leaves), so the only IPv6 routes are the ones in this lab. Each node has `2001:db8::/32` through its leaf.
- The registry node `reg` speaks IPv4 only: images come from it over IPv4, which is fine in a dual-stack cluster.
- The routers run FRR 10.4 with `bgpd` and `staticd`; their IPv4 and IPv6 sessions with the spine are separate neighbors, each activated in its own family only.

## Summary

- A dual-stack cluster gives every pod, and every Service that asks for it, an address of each family. The cluster's ranges, the nodes, the network plugin and kube-proxy must all be told about both.
- k3s dual stack has to be configured when the cluster is first created. The first range given sets the cluster's primary family.
- Calico keeps one IP pool per family. Each node takes a /26 from the IPv4 pool and a /122 from the IPv6 pool, 64 addresses each, and has a blackhole route for each block and one route per pod in each family.
- IP-in-IP carries IPv4 only, so an IPv6 pool uses VXLAN or no encapsulation. With none, as here, every router on the way needs a route for the /122s too.
- BGP carries IPv6 routes as an address family of its own. You added a second session from each node to its leaf, with its own filter, its own AS override and its own prefix limit.
- Between the routers, the IPv6 routes point at link-local next hops, which BGP announces beside the global ones when the peers share a link.
- A dual-stack Service has one ClusterIP and one set of EndpointSlices per family, and kube-proxy keeps a separate table for each. Its primary family can't be changed once it is made.
- Each family works or fails on its own, so a missing piece in one leaves the other working.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dual stack | pods and Services with an address of each family, IPv4 and IPv6 | What dual stack means in Kubernetes |
| Primary family | the family listed first, for the cluster or for a Service | What dual stack means in Kubernetes; A dual-stack Service |
| IPv6 block | a node's share of the IPv6 pool, a /122 of 64 addresses by default | IPv6 blocks |
| Address family | the kind of route a BGP session carries, such as IPv4 unicast or IPv6 unicast | BGP for IPv6 |
| Multiprotocol BGP (MP-BGP) | the BGP extension that carries routes of other address families than IPv4 | BGP for IPv6 |
| Link-local next hop | a next-hop address valid only on one link, announced beside the global one | BGP for IPv6, Part 2 |
| Activation | turning an address family on for a neighbor in FRR; without it no routes of that family are exchanged | BGP for IPv6, Part 2 |
| IP family policy | the Service field that asks for one family, both if possible, or both or nothing | A dual-stack Service, Part 3 |
| EndpointSlice | the object that lists a Service's pod addresses, one family per slice | A dual-stack Service, Part 3 |

## Verify

```console
labctl check calico-dual-stack
```

## Security lens

- Every filter now exists twice. A leaf with a tight IPv4 filter and none for IPv6 (or an IPv6 peer group with no `maximum-prefix`) lets a node announce anything in IPv6. Review both families together, and alarm on a node session with no inbound policy in either.
- IPv6 brings router advertisements. A host that accepts them can be given a default route by anyone on its LAN; the nodes here turn them off, and the leaves send none. Keep that on server LANs, or protect it with RA Guard on the switch.
- Kubernetes NetworkPolicy rules match addresses per family. A policy written with IPv4 blocks (`ipBlock`) only says nothing about the pods' IPv6 addresses, so check every policy and firewall rule for both families once a cluster goes dual-stack.

## Further consideration

1. This cluster's primary family is IPv4. What would change for users and for operators if it were IPv6, and what would you have to rebuild to get there?
2. Each node now has two BGP sessions with its leaf, one per family. What would you gain and lose by carrying both families over one session (IPv6 routes over an IPv4 session, or IPv4 over IPv6 with extended next hops)?
3. The IPv6 pod range is a /56 of documentation space here. How would you plan real IPv6 pod and Service ranges for several clusters in several data centers, and how would that plan let the leaves aggregate?
4. Some clients reach the Service over IPv6 and some over IPv4. How would you notice that one family is broken while the other still works?

## Reference

- [k3s: Basic network options, dual-stack](https://docs.k3s.io/networking/basic-network-options): `--cluster-cidr` and `--service-cidr` with both families, configured when the cluster is first created, `--flannel-backend=none` for another CNI (Scenario, Concepts).
- [k3s: Server CLI](https://docs.k3s.io/cli/server) and [agent CLI](https://docs.k3s.io/cli/agent): `--node-ip`, `--kube-proxy-arg`, `--node-label` (Concepts, Implementation notes).
- [Kubernetes: IPv4/IPv6 dual-stack](https://kubernetes.io/docs/concepts/services-networking/dual-stack/): `ipFamilyPolicy`, `ipFamilies`, the primary family, `.spec.clusterIPs` and `.spec.clusterIP`, the primary family fixed after creation (Concepts, Part 3).
- [Kubernetes: Virtual IPs and service proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): kube-proxy's `nftables` mode (Concepts, Part 3).
- [Calico: Configure dual stack or IPv6 only](https://docs.tigera.io/calico/latest/networking/ipam/ipv6): `assign_ipv4` and `assign_ipv6` in the CNI configuration, `IP6=autodetect`, `FELIX_IPV6SUPPORT`, `CALICO_IPV6POOL_CIDR` for non-kubeadm clusters, new clusters only (Concepts, Part 1).
- [Calico: IP autodetection](https://docs.tigera.io/calico/latest/networking/ipam/ip-autodetection): `IP_AUTODETECTION_METHOD` and `IP6_AUTODETECTION_METHOD`, `interface=` (Concepts, Task 1).
- [Calico: IP pool resource](https://docs.tigera.io/calico/latest/reference/resources/ippool): IPv6 `blockSize` 116 to 128, default 122 (Concepts, Part 1).
- [Calico: overlay networking](https://docs.tigera.io/calico/latest/networking/configuring/vxlan-ipip): IP-in-IP for IPv4 only (Concepts).
- [Calico: BGP peer resource](https://docs.tigera.io/calico/latest/reference/resources/bgppeer) and [configure BGP peering](https://docs.tigera.io/calico/latest/networking/configuring/bgp): `peerIP`, `asNumber`, `nodeSelector` (Part 2).
- [Calico: calicoctl node status](https://docs.tigera.io/calico/latest/reference/calicoctl/node/status): the IPv4 and IPv6 peer tables (Parts 1 and 2).
- [FRR 10.4: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): address families, `neighbor … activate`, peer groups, `route-map … in`, `as-override`, `maximum-prefix`, `show bgp ipv6 unicast summary` (Concepts, Task 2).
- [FRR 10.4: Filtering](https://docs.frrouting.org/en/stable-10.4/filter.html): `ipv6 prefix-list … ge` (Concepts, Task 2).
- [FRR 10.4: Route maps](https://docs.frrouting.org/en/stable-10.4/routemap.html): `match ipv6 address prefix-list` (Concepts, Task 2).
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760.html): Multiprotocol Extensions for BGP-4, address families (Concepts).
- [RFC 2545](https://www.rfc-editor.org/rfc/rfc2545.html): BGP for IPv6 inter-domain routing, IPv6 next hops (Concepts).
- [Kubernetes: IPv4/IPv6 dual-stack](https://kubernetes.io/docs/concepts/services-networking/dual-stack/), feature state: stable since v1.23, enabled by default from 1.21 (Concepts).
- [RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1), Bates, Chandra, Katz and Rekhter, January 2007: the three IPv4-specific pieces of BGP-4, Address Family and Subsequent Address Family, MP_REACH_NLRI and MP_UNREACH_NLRI optional and non-transitive for backward compatibility (Introduction, Concepts).
- [RFC 2545 §1–3](https://www.rfc-editor.org/rfc/rfc2545.html#section-2), Marques and Dupont, March 1999: IPv6 scoped addresses, link-local next hops for directly connected routes, a global next hop followed by a link-local one on a shared subnet (Introduction, Concepts, Part 2).
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): routes whose AS path holds the receiver's AS (Part 2).
- [RFC 3849](https://www.rfc-editor.org/rfc/rfc3849.html): the IPv6 documentation prefix `2001:db8::/32` (Scenario).
