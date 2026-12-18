# BGP into the fabric with MetalLB

## Scenario

`client` can reach the shop through a NodePort, but only by naming one node's address and an odd
port, and every request lands on cp first. Real users need one address on port 80 that the data
center network itself knows how to reach. In this lab the cluster becomes a Border Gateway Protocol
(BGP) speaker: each node peers with its top-of-rack leaf and announces the Service's address into
the fabric, and you read the result on the FRR routers.

| Node | Role | Address | BGP |
|---|---|---|---|
| `spine1` | spine router | `10.0.1.1/31` eth1, `10.0.2.1/31` eth2 | autonomous system (AS) 65001 |
| `leaf1` | rack 1 leaf | `192.168.1.1/24` br0 | AS 65101, peers cp and w1 (Task 1) |
| `leaf2` | rack 2 leaf | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | AS 65102, peers w2 (Task 1) |
| `cp` | control plane, rack 1 | `192.168.1.10/24` eth1 | AS 64512 (MetalLB) |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | AS 64512 (MetalLB) |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | AS 64512 (MetalLB) |
| `client` | users' Local Area Network (LAN) | `192.168.20.100/24` eth1 | — |

The `web` pods run on w1 and w2. The Service address pool is `198.51.100.10`–`198.51.100.19`.

## Concepts for this lab

**LoadBalancer Services need someone to provide the address.** A Service of type `LoadBalancer`
asks for an external address. In a public cloud, the cloud's controller creates a load balancer
and fills in that address. On your own hardware nothing does, and the Service sits at
`EXTERNAL-IP <pending>` forever. **MetalLB** fills the gap with two parts:

| Part | Runs as | Job |
|---|---|---|
| controller | one Deployment | hands out addresses from an `IPAddressPool` to LoadBalancer Services |
| speaker | a DaemonSet: one pod per node, `hostNetwork` | tells the network where those addresses are |

kube-proxy already does the rest: it writes rules on every node that rewrite the destination of a packet for the
Service's external address to a pod (Destination NAT, DNAT, in Network Address Translation (NAT) terms), the way it does for a ClusterIP (`platform-kubernetes-services`).
So any node that receives such a packet can deliver it.

**Two ways to tell the network.** In Layer 2 mode one speaker answers Address Resolution Protocol
(ARP) requests for the address on the local LAN, so all traffic enters through one node and the
address can only live in one subnet. In **BGP mode** every speaker opens a BGP session to a router
and announces the address as a `/32` route with its own node address as next hop. The routers then
spread traffic over all announcing nodes with Equal-Cost Multi-Path (ECMP) routing, and the address
can be reached from anywhere the routes go. Our nodes sit in two racks behind routers, so BGP mode
is the only one that works here.

**The cluster is just another AS.** All speakers use AS 64512 (a private AS number). Each node peers
with the leaf in its own rack over external BGP (eBGP), exactly as a server or firewall would. From
`dc-leaf-spine-underlay` you know the rest: leaf1 hears the same `/32` from cp and w1 with the same
AS path (`64512`), so it keeps both as equal-cost paths; the spine hears it from both leaves with
paths `65101 64512` and `65102 64512`, equal in length but through different neighbour ASes, which
only counts as multipath because `bgp bestpath as-path multipath-relax` is set on spine1.

**Trust nothing a server tells you.** A leaf that accepts any route from a Kubernetes node lets
one misconfigured cluster announce a default route or someone else's prefix into the whole data
center. So the leaf's side gets an inbound filter: only `/32`s inside the Service pool, and at most
20 of them.

**externalTrafficPolicy.** With the default, `Cluster`, every node announces the address and
forwards each connection to any ready pod, on any node; kube-proxy then replaces the client's source
address with one of the node's own (Source NAT, SNAT) on every such connection, as with the NodePort,
even when the chosen pod is on the same node. With **`Local`**, a node only accepts traffic for pods on
itself, and MetalLB only announces the address from nodes that have a ready pod for it. Traffic goes
straight to a node with a pod, and the pod sees the real client address.

## Part 1 — BGP sessions between the racks and the cluster

**Predict.** A BGP session needs configuration on both ends. Which side will open the Transmission Control Protocol (TCP)
connection, the FRR leaf or the MetalLB speaker?

**Task 1.** Install MetalLB, create a `BGPPeer` per rack, and add the nodes as neighbours on the
leaves. First the cluster side:

```bash on:cp
kubectl apply -f /opt/pyite/metallb-native.yaml
kubectl -n metallb-system rollout status deployment/controller
kubectl -n metallb-system rollout status daemonset/speaker
kubectl apply -f - <<'YAML'
apiVersion: metallb.io/v1beta2
kind: BGPPeer
metadata:
  name: leaf1
  namespace: metallb-system
spec:
  myASN: 64512
  peerASN: 65101
  peerAddress: 192.168.1.1
  nodeSelectors:
    - matchLabels: {topology.kubernetes.io/zone: rack1}
---
apiVersion: metallb.io/v1beta2
kind: BGPPeer
metadata:
  name: leaf2
  namespace: metallb-system
spec:
  myASN: 64512
  peerASN: 65102
  peerAddress: 192.168.2.1
  nodeSelectors:
    - matchLabels: {topology.kubernetes.io/zone: rack2}
YAML
kubectl -n metallb-system get pods -o wide
```

If the last `apply` says the webhook isn't ready ("connection refused" to
`metallb-webhook-service`), the controller is still starting; run it again after a few seconds. The
`nodeSelectors` use the zone label each node was started with (`rack1` or `rack2`), so a speaker
only peers with its own rack's leaf.

```text
NAME                          READY   STATUS    RESTARTS   AGE   IP             NODE
controller-74b6dc8f85-q4fqp   1/1     Running   0          91s   10.42.2.4      w2
speaker-85mn7                 1/1     Running   0          91s   192.168.2.12   w2
speaker-8lbvj                 1/1     Running   0          91s   192.168.1.10   cp
speaker-gmkvc                 1/1     Running   0          91s   192.168.1.11   w1
```

The speakers have the nodes' own addresses: they are `hostNetwork` pods, so their BGP sessions
come from the nodes themselves. Now the leaves, with a peer group for the nodes and the inbound
filter:

```on:leaf1
configure terminal
ip prefix-list K8S-LB seq 10 permit 198.51.100.0/24 ge 32
route-map K8S-IN permit 10
 match ip address prefix-list K8S-LB
exit
router bgp 65101
 neighbor K8S peer-group
 neighbor K8S remote-as 64512
 neighbor K8S description Kubernetes nodes in rack 1 (MetalLB)
 neighbor 192.168.1.10 peer-group K8S
 neighbor 192.168.1.11 peer-group K8S
 address-family ipv4 unicast
  neighbor K8S route-map K8S-IN in
  neighbor K8S maximum-prefix 20
 exit-address-family
end
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: |
    ip prefix-list K8S-LB seq 10 permit 198.51.100.0/24 ge 32
    route-map K8S-IN permit 10
     match ip address prefix-list K8S-LB
    router bgp 65101
     neighbor K8S peer-group
     neighbor K8S remote-as 64512
     neighbor 192.168.1.10 peer-group K8S
     neighbor 192.168.1.11 peer-group K8S
     neighbor K8S route-map K8S-IN in
     neighbor K8S maximum-prefix 20
    show ip bgp summary
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-15/configuration_guide/rtng/b_1715_rtng_9400_cg/configuring_bgp.html
junos:
  cmd: |
    set routing-options autonomous-system 65101
    set protocols bgp group K8S type external
    set protocols bgp group K8S peer-as 64512
    set protocols bgp group K8S neighbor 192.168.1.10
    set protocols bgp group K8S neighbor 192.168.1.11
    set protocols bgp group K8S import K8S-IN
    # K8S-IN: a policy-statement under policy-options that
    # accepts only the /32s inside 198.51.100.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/basic-routing-policies.html
```

```on:leaf2
configure terminal
ip prefix-list K8S-LB seq 10 permit 198.51.100.0/24 ge 32
route-map K8S-IN permit 10
 match ip address prefix-list K8S-LB
exit
router bgp 65102
 neighbor K8S peer-group
 neighbor K8S remote-as 64512
 neighbor K8S description Kubernetes nodes in rack 2 (MetalLB)
 neighbor 192.168.2.12 peer-group K8S
 address-family ipv4 unicast
  neighbor K8S route-map K8S-IN in
  neighbor K8S maximum-prefix 20
 exit-address-family
end
show bgp ipv4 unicast summary
```

```show
title: BGP between cp and leaf1
text: TCP port 179 on the cp–leaf1 link. Simulate steps through how the session comes up; Live shows the real one, where after the `OPEN` exchange you see only a KEEPALIVE now and then, until there is something to announce.
simulate:
  - caption: Both ends are configured, and both try to open TCP to port 179. leaf1's attempt to cp is refused, because the MetalLB speaker doesn't listen for BGP.
    send:
      - {from: leaf1, to: cp, label: "SYN → 179", color: "#1c7ed6", drop: "not listening"}
  - caption: The speaker on cp connects to leaf1's port 179 instead, and that TCP connection completes. It is the only one, so there is no collision to resolve.
    send:
      - {from: cp, to: leaf1, label: SYN, color: "#1c7ed6"}
      - {from: leaf1, to: cp, label: SYN-ACK, color: "#1c7ed6", at: 0.6}
      - {from: cp, to: leaf1, label: ACK, color: "#1c7ed6", at: 1.2}
  - caption: Each side sends an OPEN with its AS number and proposed hold time; each then uses the smaller of the two. MetalLB proposes 90 seconds, as no holdTime is set in the BGPPeer.
    send:
      - from: cp
        to: leaf1
        label: OPEN AS64512
        color: "#1c7ed6"
        pdu: {proto: BGP OPEN, My AS: 64512, Hold time: 90 s}
      - from: leaf1
        to: cp
        label: OPEN AS65101
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: BGP OPEN, My AS: 65101, BGP ID: 10.255.0.11}
  - caption: A KEEPALIVE each way confirms the OPENs, and the session is Established. leaf1 sends its fabric routes; cp sends none yet, because no Service has an address to announce.
    send:
      - {from: cp, to: leaf1, label: KEEPALIVE, color: "#2b8a3e"}
      - {from: leaf1, to: cp, label: KEEPALIVE, color: "#2b8a3e", at: 0.4}
      - {from: leaf1, to: cp, label: UPDATE · fabric routes, color: "#2b8a3e", at: 1.0}
live:
  link: cp:eth1
  filter: tcp port 179
  color: "#2b8a3e"
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
192.168.1.10    4      64512         4         8        6    0    0 00:01:03            0        6 N/A
192.168.1.11    4      64512         4         8        6    0    0 00:01:03            0        6 N/A
10.0.1.1        4      65001        12        12        6    0    0 00:06:37            4        6 N/A
```

The speakers' logs record their side. With a label selector `kubectl logs` shows only the last 10
lines of each pod unless you add `--tail=-1`, and the speakers have logged about a hundred by now:

```bash on:cp
kubectl -n metallb-system logs -l component=speaker --tail=-1 | grep -E 'sessionUp|peerAdded'
```

```text
{"caller":"bgp_controller.go:229","event":"peerAdded","level":"info","msg":"peer configured, starting BGP session","peer":"192.168.1.1","ts":"2026-12-10T02:01:18Z"}
{"caller":"native.go:117","event":"sessionUp","level":"info","localASN":64512,"msg":"BGP session established","peer":"192.168.1.1:179","peerASN":65101,"ts":"2026-12-10T02:01:33Z"}
{"caller":"bgp_controller.go:229","event":"peerAdded","level":"info","msg":"peer configured, starting BGP session","peer":"192.168.2.1","ts":"2026-12-10T02:01:18Z"}
{"caller":"native.go:117","event":"sessionUp","level":"info","localASN":64512,"msg":"BGP session established","peer":"192.168.2.1:179","peerASN":65102,"ts":"2026-12-10T02:01:33Z"}
{"caller":"bgp_controller.go:229","event":"peerAdded","level":"info","msg":"peer configured, starting BGP session","peer":"192.168.1.1","ts":"2026-12-10T02:01:18Z"}
{"caller":"native.go:117","event":"sessionUp","level":"info","localASN":64512,"msg":"BGP session established","peer":"192.168.1.1:179","peerASN":65101,"ts":"2026-12-10T02:01:33Z"}
```

Two lines per speaker, one for each of cp, w1 and w2. The time from `peerAdded` to `sessionUp`
depends on how long after the `BGPPeer` you configured the leaves (15 seconds in this run).

### What happened

Both ends try to connect to TCP port 179. The speaker doesn't listen for BGP, so the leaf's
attempts are refused and the speaker's own connection wins; once the leaf knew the neighbour
address (and the speaker kept retrying), the `OPEN` messages were exchanged and the session came up.
`State/PfxRcd` is `0`: the sessions are up, but MetalLB has nothing to announce yet, because no
Service has an address. `PfxSnt 6` shows the leaf sending its fabric routes to each node; MetalLB
ignores routes it receives (it only announces), so they do no harm here.

```quiz
question: "The BGP sessions are Established but leaf1 shows PfxRcd 0 for cp and w1. Why?"
choices:
  - text: "The K8S-IN filter is dropping everything"
    why: "The filter permits /32s in the pool; there is simply nothing to announce yet."
  - text: "No Service has a LoadBalancer address yet, so MetalLB has nothing to announce"
    correct: true
    why: "MetalLB announces only addresses it has assigned from a pool with an advertisement."
  - text: "The speakers are hostNetwork pods and can't send routes"
    why: "hostNetwork is why they can peer at all: the sessions come from the nodes' own addresses."
```

<details class="deeper"><summary>Going deeper: how the session comes up, message by message</summary>

A BGP session is one TCP connection to port 179 and a small state machine on each side (Request for Comments (RFC) 4271 §8.2.2). Four message types drive it: the BGP OPEN message, KEEPALIVE, the UPDATE message and NOTIFICATION.

| State | Meaning | Leaves it when |
|---|---|---|
| Idle | Not trying | Configured and started |
| Connect | Waiting for its own TCP connection to complete | TCP is up: sends OPEN, goes to OpenSent |
| Active | Its own attempt failed; waiting to retry or for the peer to connect | A TCP connection completes |
| OpenSent | OPEN sent, waiting for the peer's | A valid OPEN arrives: sends KEEPALIVE |
| OpenConfirm | OPENs exchanged, waiting for the first KEEPALIVE | KEEPALIVE arrives |
| Established | UPDATEs may flow | An error, a NOTIFICATION, or the hold timer expiring |

**The OPEN message** carries the BGP version (4), the sender's AS number (two bytes; four-byte AS numbers travel in a capability, with 23456 in the two-byte field), the proposed **hold time**, the 4-byte BGP Identifier (usually an IPv4 address) and capabilities such as multiprotocol and route refresh. Each side uses the smaller of the two hold times (RFC 4271 §4.2) and sends KEEPALIVEs at about a third of it. MetalLB's native BGP mode, used here, proposes 90 seconds unless the `BGPPeer` sets `holdTime`.

**When both sides connect at once.** If two connections reach OpenConfirm, the side with the higher BGP Identifier keeps the connection it opened and the other is closed with a NOTIFICATION (connection collision, RFC 4271 §6.8). Here it never gets that far, because the speaker doesn't accept incoming connections.

**The UPDATE MetalLB sends** for `198.51.100.10/32` carries the BGP ORIGIN path attribute (set to IGP, Interior Gateway Protocol, meaning the route started inside the sender's AS), AS_PATH (`64512`) and NEXT_HOP (the node's own address). To withdraw, it sends another UPDATE listing the prefix as withdrawn.

</details>

## Part 2 — Announce a Service address into the fabric

**Predict.** Service `web-lb` gets `198.51.100.10`. With `externalTrafficPolicy: Cluster`, how many
next hops will leaf1 have for it, how many will leaf2 have, and how many will spine1 have?

**Task 2.** Create the pool, an advertisement for it, and Service `web-lb` of type LoadBalancer.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: public
  namespace: metallb-system
spec:
  addresses: [198.51.100.10-198.51.100.19]
---
apiVersion: metallb.io/v1beta1
kind: BGPAdvertisement
metadata:
  name: public
  namespace: metallb-system
spec:
  ipAddressPools: [public]
---
apiVersion: v1
kind: Service
metadata:
  name: web-lb
  annotations:
    metallb.universe.tf/loadBalancerIPs: 198.51.100.10
spec:
  type: LoadBalancer
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
YAML
kubectl get svc web-lb
```

```text
NAME     TYPE           CLUSTER-IP      EXTERNAL-IP     PORT(S)        AGE
web-lb   LoadBalancer   10.43.137.208   198.51.100.10   80:30352/TCP   62s
```

```show
title: One address, announced from every node
text: Simulated. Each speaker sends a BGP UPDATE for 198.51.100.10/32 with its own node address as next hop; the leaves pass it on to the spine.
tables:
  "best paths for 198.51.100.10/32":
    columns: [router, next hops]
    rows:
      - [leaf1, none]
      - [leaf2, none]
      - [spine1, none]
simulate:
  - caption: The controller gives web-lb the address 198.51.100.10 and writes it into the Service. kube-proxy on every node adds a rule to DNAT it to a web pod.
  - caption: cp and w1 each send leaf1 an UPDATE, AS path 64512, next hop their own address. Both pass the K8S-IN filter.
    send:
      - {from: cp, to: leaf1, label: "UPDATE /32 nh .1.10", color: "#2b8a3e"}
      - {from: w1, to: leaf1, label: "UPDATE /32 nh .1.11", color: "#2b8a3e"}
    tables: {"best paths for 198.51.100.10/32": {set: [[leaf1, "192.168.1.10, 192.168.1.11 (ECMP)"]]}}
  - caption: w2 sends leaf2 its UPDATE. leaf2 also hears the route through spine1 later, but its AS path (65001 65101 64512) is longer, so w2's direct path wins.
    send:
      - {from: w2, to: leaf2, label: "UPDATE /32 nh .2.12", color: "#2b8a3e"}
    tables: {"best paths for 198.51.100.10/32": {set: [[leaf2, "192.168.2.12"]]}}
  - caption: Both leaves announce the /32 to spine1. The paths have different neighbour ASes but equal length; multipath-relax makes them equal-cost.
    send:
      - {from: leaf1, to: spine1, label: "UPDATE 65101 64512", color: "#1c7ed6"}
      - {from: leaf2, to: spine1, label: "UPDATE 65102 64512", color: "#1c7ed6"}
    tables: {"best paths for 198.51.100.10/32": {set: [[spine1, "leaf1, leaf2 (ECMP)"]]}}
  - caption: client's request goes to its gateway leaf2, which forwards it towards w2. kube-proxy on w2 translates it to one of the two web pods, possibly the one on w1.
    send:
      - {path: [client, leaf2, w2], label: "GET 198.51.100.10", color: "#e8590c"}
```

```on:leaf1
show bgp ipv4 unicast 198.51.100.10/32
show ip route 198.51.100.10/32
```

```vendors
ios-xe:
  cmd: show ip bgp ipv4 unicast 198.51.100.10
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.100.10/32 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: |
    show router bgp routes 198.51.100.10/32
    show router route-table 198.51.100.10/32
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```text
BGP routing table entry for 198.51.100.10/32, version 7
Paths: (2 available, best #1, table default)
  Advertised to peers:
  192.168.1.10 192.168.1.11 10.0.1.1
  64512
    192.168.1.10 from 192.168.1.10 (192.168.1.10)
      Origin IGP, valid, external, multipath, best (Router ID)
  64512
    192.168.1.11 from 192.168.1.11 (192.168.1.11)
      Origin IGP, valid, external, multipath
Routing entry for 198.51.100.10/32
  Known via "bgp", distance 20, metric 0, best
  * 192.168.1.10, via br0, weight 1
  * 192.168.1.11, via br0, weight 1
```

```on:spine1
show ip route 198.51.100.10/32
```

```vendors
ios-xe:
  cmd: show ip route 198.51.100.10
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book/iri_pi2.html
junos:
  cmd: show route 198.51.100.10/32
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: show router route-table 198.51.100.10/32
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```text
Routing entry for 198.51.100.10/32
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.0, via eth1, weight 1
  * 10.0.2.0, via eth2, weight 1
```

```bash on:client
for i in 1 2 3 4; do curl -s -m3 http://198.51.100.10/; done
```

```text
web-744959bc5c-sccdd
web-744959bc5c-d2h5x
web-744959bc5c-d2h5x
web-744959bc5c-d2h5x
```

### What happened

leaf1 holds two paths, both `multipath`, and installed both next hops in its forwarding table: cp
and w1. leaf2's best path is w2 (`best (AS Path)`: one AS against three through the spine), and
spine1 has two equal-cost next hops, one per leaf. The address now exists in the fabric's routing
tables like any server subnet, and `client` reaches it on port 80. Both web pods answered in the
run above (each connection picks one at random, so all four going to the same pod happens about
one run in eight), even though client's traffic always enters at w2: with `Cluster`, w2's kube-proxy picks any pod,
sometimes the one on w1, which costs another trip across the fabric through the Virtual Extensible LAN (VXLAN) overlay, and
an SNAT so the reply comes back through w2. cp announces too, although no web pod runs there.

### What if the cluster announces a prefix it shouldn't?

Play the careless cluster admin: a second pool with a whole `/24` from someone else's range
(`203.0.113.0/24`), announced as one aggregate, and a Service that takes an address from it.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: rogue
  namespace: metallb-system
spec:
  addresses: [203.0.113.0/24]
---
apiVersion: metallb.io/v1beta1
kind: BGPAdvertisement
metadata:
  name: rogue
  namespace: metallb-system
spec:
  ipAddressPools: [rogue]
  aggregationLength: 24
---
apiVersion: v1
kind: Service
metadata:
  name: rogue
  annotations:
    metallb.universe.tf/address-pool: rogue
spec:
  type: LoadBalancer
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
YAML
kubectl get svc rogue
```

```on:leaf1
show ip route 203.0.113.0/24
```

```text
NAME    TYPE           CLUSTER-IP     EXTERNAL-IP   PORT(S)        AGE
rogue   LoadBalancer   10.43.241.91   203.0.113.0   80:32472/TCP   5s
% Network not in table
```

MetalLB happily gave out the address and announced `203.0.113.0/24` to both leaves, but `K8S-IN`
only permits `/32`s inside `198.51.100.0/24`, so leaf1 dropped the route on arrival and the fabric
never heard of it. Without the filter, every router in the data center would now send that range to
the cluster. Clean up:

```bash on:cp
kubectl delete svc rogue
kubectl -n metallb-system delete ipaddresspool rogue
kubectl -n metallb-system delete bgpadvertisement rogue
```

```quiz
question: "With externalTrafficPolicy Cluster, why does leaf2 install only w2 as next hop for 198.51.100.10, while leaf1 has cp and w1?"
choices:
  - text: "w2's path has AS path 64512; the path through spine1 is 65001 65101 64512, longer, so it loses"
    correct: true
    why: "leaf2 only ever hears the /32 directly from w2, and the shorter AS path wins over the spine's copy."
  - text: "MetalLB only lets one node per rack announce"
    why: "Every speaker announces under Cluster; leaf1 shows two because rack 1 has two nodes."
  - text: "leaf2 doesn't support ECMP"
    why: "FRR does ECMP on leaf2 too; there is just one equal-best path there."
```

<details class="deeper"><summary>Going deeper: ECMP hashing, and what happens to connections when a path changes</summary>

ECMP spreads **flows**, not packets. The router hashes some header fields of each packet and uses the result to pick one of the equal-cost next hops, so every packet of one TCP connection takes the same path.

**On Linux (FRR's data plane).** `net.ipv4.fib_multipath_hash_policy` chooses the fields: 0 (the default) hashes source and destination address only; 1 adds the protocol and ports, which spreads many connections from one client. Hardware switches have similar settings.

**When the set of next hops changes.** If a node withdraws its route, or a new node announces, the router re-runs the hash over a different set. With plain modulo hashing, many flows that weren't on the changed path move too. A moved TCP connection now arrives at a node that has no conntrack entry for it; kube-proxy doesn't translate a mid-connection packet, and the connection is reset or hangs. MetalLB's documentation lists this as the main limitation of BGP mode.

**How it is softened.** Routers that support **resilient hashing** keep existing flows on their old next hop when the set changes (Linux has resilient next-hop groups since 5.13). Services whose clients reconnect cheaply mind less; long-lived connections, such as large downloads, mind most.

**How fast a dead node disappears.** If a node dies without closing its session, the leaf keeps its route until the hold timer expires. Bidirectional Forwarding Detection (BFD) on the session, available in MetalLB's FRR mode, detects it after the configured number of missed BFD packets (detection time = receive interval × detect multiplier, RFC 5880 §6.8.4), so the speed depends on the intervals both sides agree, not on BGP's hold timer.

</details>

## Part 3 — Announce only where the pods are

**Predict.** You set `externalTrafficPolicy: Local` on `web-lb`. Which node stops announcing, and
what will leaf1's next hops be?

**Task 3.** Change the Service's traffic policy.

```bash on:cp
kubectl patch service web-lb -p '{"spec":{"externalTrafficPolicy":"Local"}}'
```

```on:leaf1
show ip route 198.51.100.10/32
```

```text
Routing entry for 198.51.100.10/32
  Known via "bgp", distance 20, metric 0, best
  * 192.168.1.11, via br0, weight 1
```

```show
title: Local announces only from nodes with a ready pod
text: Simulated. cp has no web pod, so its speaker withdraws the route.
tables:
  "leaf1: next hops for 198.51.100.10/32":
    columns: [next hop, node]
    rows:
      - [192.168.1.10, cp]
      - [192.168.1.11, w1]
simulate:
  - caption: The Service changes to Local. MetalLB's speaker on cp sees no ready web pod on cp, and sends leaf1 a BGP UPDATE that withdraws 198.51.100.10/32.
    send:
      - {from: cp, to: leaf1, label: "UPDATE: withdraw /32", color: "#c92a2a"}
    tables: {"leaf1: next hops for 198.51.100.10/32": {del: [192.168.1.10]}}
  - caption: w1 and w2 keep announcing; each has a web pod. kube-proxy on them now only sends this Service's external traffic to the local pod, without SNAT.
  - caption: client's request enters at w2 and is delivered to w2's own pod, keeping client's address as the source.
    send:
      - {path: [client, leaf2, w2], label: "GET from 192.168.20.100", color: "#2b8a3e"}
```

Now look at the connection on w2 (run the client loop again first):

```bash on:w2
conntrack -L -p tcp --dport 80 | grep 198.51
```

```text
tcp      6 119 TIME_WAIT src=192.168.20.100 dst=198.51.100.10 sport=46196 dport=80 src=10.42.2.2 dst=192.168.20.100 sport=80 dport=46196 [ASSURED] mark=0 use=1
```

### What happened

cp's speaker withdrew its route because cp has no ready web pod, so leaf1 now forwards only towards w1;
leaf2 and spine1 keep their paths because w1 and w2 still announce. In the conntrack entry the reply
goes to `dst=192.168.20.100`: the pod answers the real client address, only the destination was
translated. Under `Cluster`, kube-proxy had SNATed the client away: the reply went to
`dst=10.42.2.1`, w2's own `cni0` address, when the chosen pod was w2's, and to `dst=10.42.2.0`, w2's
`flannel.1` address, when it was w1's (masquerade takes the address of the interface the packet
leaves by).

The trade-off: `Local` spreads load per node, not per pod. leaf2 sends everything with a source address in client's LAN
towards w2; if w2 ran three web pods and w1 one, w1's pod would still get as many new connections from
leaf1's side as w2's three together. And if a node's last pod dies, the route is withdrawn within
seconds, so the fabric converges as BGP does in `dc-leaf-spine-underlay`.

```quiz
question: "After switching web-lb to externalTrafficPolicy Local, which source address does the web pod on w2 see for client's request?"
choices:
  - text: "10.42.2.1, w2's cni0 address"
    why: "That was the SNAT under Cluster; Local delivers only to local pods and needs no SNAT."
  - text: "192.168.20.100, client's own address"
    correct: true
    why: "The conntrack reply tuple goes to dst=192.168.20.100: only the destination was translated."
  - text: "198.51.100.10, the Service address"
    why: "That is the original destination, rewritten to the pod address by DNAT."
```

## Implementation notes

- MetalLB 0.14 has two BGP implementations: the native one used here (Go, in the speaker) and
  "FRR mode", where each speaker runs an FRR container; FRR mode adds Bidirectional Forwarding
  Detection (BFD) and IPv6 sessions.
- The leaves' `PfxSnt 6`: FRR sends its routes to every eBGP neighbour. Add an outbound route-map
  denying everything if the cluster should learn nothing.
- Calico, Cilium and kube-router can also announce **pod subnets** over BGP to the same leaves,
  which turns the overlay of `platform-kubernetes-pod-network` into native routing.

## Verify

```console
labctl check platform-kubernetes-bgp-fabric
```

## Security lens

- Every node is now a BGP speaker into the fabric. Without `K8S-IN`, anyone with permission to edit
  MetalLB pools in the cluster could announce `0.0.0.0/0` or another team's prefix and pull its
  traffic into the cluster.
- Notice it: `show bgp ipv4 unicast neighbors 192.168.1.10 received-routes` (with
  `soft-reconfiguration inbound`) on a leaf shows what a node tried to announce, filtered or not.
- Stop it: inbound prefix lists and `maximum-prefix` on every leaf, TCP authentication on the
  sessions (MetalLB's `password` field with FRR's `neighbor … password`), and Kubernetes access
  control on who may create `IPAddressPool` objects.

## Further consideration

1. A worker dies without warning. How long does the fabric keep sending traffic to it with the
   default BGP timers, and what would BFD (MetalLB's FRR mode) change?
2. With `Local`, a rack with one node and ten pods gets as large a share of the spine's traffic as a rack
   with five nodes and one pod each. How could you make the fabric's ECMP follow the number of
   pods instead?

## Reference

- [MetalLB concepts: BGP mode](https://metallb.io/concepts/bgp/): sessions, announcements, ECMP, limitations (Concepts, Part 2)
- [RFC 4271 §4.2, §6.8, §8.2.2](https://www.rfc-editor.org/rfc/rfc4271): OPEN message and hold time negotiation, connection collision, the finite state machine (Going deeper).
- [MetalLB `internal/bgp/native/native.go`](https://github.com/metallb/metallb/blob/main/internal/bgp/native/native.go): native mode sets a 90-second hold time when none is given (Going deeper).
- [RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880#section-6.8.4): BFD detection time (Going deeper).
- [iptables-extensions(8)](https://ipset.netfilter.org/iptables-extensions.man.html): MASQUERADE uses the address of the outgoing interface (Part 3)
- [kubectl logs](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_logs/): `--tail` defaults to 10 lines per pod when a selector is given (Part 1)
- [MetalLB configuration](https://metallb.io/configuration/): IPAddressPool, BGPPeer with nodeSelectors, BGPAdvertisement (Tasks 1–2)
- [Kubernetes: external traffic policy](https://kubernetes.io/docs/reference/networking/virtual-ips/#external-traffic-policy): Cluster versus Local (Part 3)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): BGP decision process (Part 2)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938): BGP in large data centers, private ASes per tier (Concepts)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): peer groups, `maximum-prefix`, `bestpath as-path multipath-relax` (Tasks 1–2)
