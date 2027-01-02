# BGP into the fabric with MetalLB
## Introduction

**The problem.** A Service's address lives only inside the cluster. To let users outside reach it, Kubernetes has a Service type that asks for an external address, and in a public cloud the cloud's own load balancer provides one. On your own hardware nothing does, so the users are left with a node's address and an odd port. The data center's routers should know where the Service is, the way they know every other subnet.

**The answer here: the cluster speaks BGP.** MetalLB gives such Services addresses, and its speaker on every node announces them to the rack's router over the Border Gateway Protocol (BGP), so the fabric routes to the Service like to any other prefix. Concepts gives MetalLB's own account of why it was written.

**Where it came from.** Running BGP inside a data center, and not only between networks, is a design large operators wrote down. Request for Comments (RFC) 7938 (August 2016) was written by Petr Lapukhov, Ariff Premji and Jon Mitchell from their experience running large data centers, and argues for a fabric that runs only external BGP (eBGP) ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)). The fabric in this lab is that design, and a node announcing a Service address joins it as one more BGP speaker.

**Where this lab fits.** `platform-reading-kubernetes`, this module's first lesson, names the four jobs a cluster network does, and the first four labs of the `platform-kubernetes` series took them apart, the last being policy in `platform-kubernetes-network-policy`. This fifth lab takes Service addresses out of the cluster and into the fabric, and keeps them only where the pods are. The last lab of the series, `platform-kubernetes-ingress`, puts one web entry point in front of many applications.

## Before you start

- **Border Gateway Protocol (BGP) basics:** an autonomous system (AS), an external session between two of them, the AS path, and how a router picks the best path. Prefix lists and route maps are explained where you use them.
- **A leaf-spine fabric with an external BGP underlay:** the fabric here is that design, already running.
- **The Services lab:** what a NodePort does, how kube-proxy rewrites a packet for a Service, and why the client's address gets lost on the way.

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

MetalLB's project page states the problem it was written for.

The load balancer implementations
Kubernetes ships are "glue code" that calls out to cloud platforms, so on bare metal a LoadBalancer
Service stays pending, and operators are left with NodePort and externalIPs Services, both with
significant downsides in production, which made bare-metal clusters "second-class citizens".

MetalLB
answers with a load balancer that works with standard network equipment and standard routing
protocols ([MetalLB, "Why?"](https://metallb.io/)).

kube-proxy already does the rest: it writes rules on every node that rewrite the destination of a packet for the
Service's external address to a pod (Destination NAT, DNAT, in Network Address Translation (NAT) terms), the way it does for a ClusterIP (`platform-kubernetes-services`).
So any node that receives such a packet can deliver it.

**Two ways to tell the network.** In Layer 2 mode one speaker answers Address Resolution Protocol
(ARP) requests for the address on the local LAN, so all traffic enters through one node and the
address can only live in one subnet.

In **BGP mode** every speaker opens a BGP session to a router
and announces the address as a `/32` route with its own node address as next hop. The routers then
spread traffic over all announcing nodes with Equal-Cost Multi-Path (ECMP) routing, and the address
can be reached from anywhere the routes go.

Our nodes sit in two racks behind routers, so BGP mode
is the only one that works here.

**What BGP mode buys, and what it costs.** MetalLB's documentation weighs it plainly. The gain is
that ordinary routers do the load balancing, with no special load balancer appliance.

The cost is
that routers balance statelessly, by hashing packet headers over the set of next hops, and those
hashes are usually not stable: when a node's session goes down or a new node announces, most
existing connections are rehashed to a node that has never seen them and break, "a one-time clean
break" ([MetalLB: BGP mode, "Limitations"](https://metallb.io/concepts/bgp/)). The Going deeper fold
in Part 2 shows how resilient hashing softens this.

**The cluster is just another AS.** All speakers use AS 64512 (a private AS number). Each node peers
with the leaf in its own rack over external BGP (eBGP), exactly as a server or firewall would.

From
`dc-leaf-spine-underlay` you know the rest: leaf1 hears the same `/32` from cp and w1 with the same
AS path (`64512`), so it keeps both as equal-cost paths; the spine hears it from both leaves with
paths `65101 64512` and `65102 64512`, equal in length but through different neighbor ASes, which
only counts as multipath because `bgp bestpath as-path multipath-relax` is set on spine1.

**Why BGP inside a data center at all.** Request for Comments (RFC) 7938 argues for an eBGP-only
fabric (Introduction). Its reasons apply directly to this lab: BGP's protocol is simpler than a link-state protocol
such as Open Shortest Path First (OSPF), relying on the Transmission Control Protocol (TCP) instead of its own adjacency machinery; it
floods less, because each router passes on only its best path; and it supports third-party next hops, which
lets an application controller peer with the fabric and inject routing information
([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)).

A MetalLB speaker plays a similar
role, peering with the fabric to add prefixes. The cluster's AS 64512 comes from the range the Internet Assigned Numbers Authority (IANA) reserves for private use,
64512 to 65534 ([RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)).

**Trust nothing a server tells you.** A leaf that accepts any route from a Kubernetes node lets
one misconfigured cluster announce a default route or someone else's prefix into the whole data
center. So the leaf's side gets an inbound filter: only `/32`s inside the Service pool, and at most
20 of them.

Both halves of that filter follow published operator guidance. The Internet Engineering Task Force's (IETF's) Best Current Practice for BGP
operations and security (RFC 7454, February 2015) describe filtering the prefixes a peer may send, and
recommend a limit on how many routes a router accepts from a peer, set to the number the peer is
supposed to advertise plus some headroom, so that a peer that suddenly sends far more is shut down
instead of believed ([RFC 7454 §6 and §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)). Part
2's rogue pool shows the filter doing its job.

**externalTrafficPolicy.** With the default, `Cluster`, every node announces the address and
forwards each connection to any ready pod, on any node; kube-proxy then replaces the client's source
address with one of the node's own (Source NAT, SNAT) on every such connection, as with the NodePort,
even when the chosen pod is on the same node.

With **`Local`**, a node only accepts traffic for pods on
itself, and MetalLB only announces the address from nodes that have a ready pod for it. Traffic goes
straight to a node with a pod, and the pod sees the real client address.

## Part 1 — BGP sessions between the racks and the cluster

**Predict.** A BGP session needs configuration on both ends. Which side will open the Transmission Control Protocol (TCP)
connection, the FRR leaf or the MetalLB speaker?

**Task 1.** Install MetalLB, create a `BGPPeer` per rack, and add the nodes as neighbors on the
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

If the last `apply` says the webhook (a check of MetalLB's that the control plane calls before it stores one of
MetalLB's objects) isn't ready ("connection refused" to
`metallb-webhook-service`), the controller is still starting; run it again after a few seconds. The
`nodeSelectors` use the zone label each node was started with (`rack1` or `rack2`), so a speaker
only peers with its own rack's leaf.

| Command or field | What it does |
|---|---|
| `kubectl apply -f /opt/pyite/metallb-native.yaml` | creates every object in that file (namespace, Custom Resource Definitions (CRDs), which add MetalLB's own object types to Kubernetes, controller Deployment, speaker DaemonSet, webhook), or updates the ones that exist; `-f -` reads the objects from standard input, here the here-document between `<<'YAML'` and `YAML` |
| `kubectl -n metallb-system rollout status deployment/controller` | `-n` picks the namespace; `rollout status` waits until the Deployment's (or DaemonSet's) new pods are all ready, then returns |
| `myASN` / `peerASN` / `peerAddress` | the cluster's own AS, the leaf's AS and the leaf's address on the rack LAN, the three things a BGP neighbor statement needs |
| `nodeSelectors` | which nodes' speakers open this session; a node that matches no `BGPPeer` peers with nobody |
| `get pods -o wide` | `-o wide` adds the pod's Internet Protocol (IP) address and node to the listing |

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

What each line of the leaf configuration does:

| Line | Meaning |
|---|---|
| `ip prefix-list K8S-LB seq 10 permit 198.51.100.0/24 ge 32` | a list named `K8S-LB` with one entry (sequence number 10): permit any prefix inside `198.51.100.0/24` whose length is greater than or equal to (`ge`) 32, so only single-address `/32` routes from the pool; anything not permitted by an entry is denied |
| `route-map K8S-IN permit 10` / ` match ip address prefix-list K8S-LB` | a policy whose only clause (10) permits a route that the prefix list permits; a route no clause matches is denied |
| `neighbor K8S peer-group` | a template that holds settings shared by several neighbors |
| `neighbor K8S remote-as 64512` | members of the group are in AS 64512, a different AS from the leaf's, so these are eBGP sessions |
| `neighbor 192.168.1.10 peer-group K8S` | cp's node address becomes a neighbor with the group's settings |
| `neighbor K8S route-map K8S-IN in` | apply the policy to every route the nodes send (`in`) |
| `neighbor K8S maximum-prefix 20` | if a node sends more than 20 prefixes, tear the session down |
| `end` | leave configuration mode, back to the `#` prompt where `show` commands run |

**Why the fabric's own sessions have no policy.** Request for Comments (RFC) 8212 says an eBGP
speaker must not accept or announce any route on a session that has no explicit policy, so a router
that is plugged in but not yet configured leaks nothing. FRR implements it as
`bgp ebgp-requires-policy`, on by default with `frr defaults traditional`, the profile this lab's
routers use.

The leaf–spine sessions in
`configs/leaf1.conf`, `leaf2.conf` and `spine1.conf` carry no route-maps, so each router turns the
rule off with `no bgp ebgp-requires-policy`, which keeps the underlay configuration short enough to
read. With the rule left on, those sessions would come up and exchange nothing; FRR's
`show bgp neighbors` would say so on the neighbor ("Inbound updates discarded due to missing
policy"). A production fabric keeps it on and writes an explicit import and export policy for every
eBGP session, the way `K8S-IN` is written for the nodes here: the default then protects you from the
session you forgot.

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

The speakers' logs record their side. `-l component=speaker` selects pods by label instead of by
name, so one command reads all three speakers. With a label selector `kubectl logs` shows only the
last 10 lines of each pod unless you add `--tail=-1` (all lines), and the speakers have logged about a
hundred by now. `grep -E` keeps only the lines that match the extended regular expression, here either
event name:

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

```show
title: The session as the two ends recorded it
text: The same bring-up as a ladder, with the times from cp's speaker log and the counts from leaf1's summary.
simplifies: One of the three node sessions (five BGP sessions in all, with leaf1–spine1 and leaf2–spine1), cp's with leaf1. The TCP handshake is one message each way, and the times are the log's whole seconds.
scene:
  type: ladder
  parties: [{leaf1: "leaf1 (AS 65101)"}, {cp: "cp (MetalLB speaker)"}]
  from: "platform-kubernetes-bgp-fabric, speaker log on cp, show bgp ipv4 unicast summary on leaf1 (Part 1)"
simulate:
  - caption: At 02:01:18 the speaker on cp logs peerAdded for 192.168.1.1, leaf1, as soon as the BGPPeer exists. leaf1 isn't configured yet, so nothing answers.
    mark: {cp: {text: "peerAdded 02:01:18", tone: info}}
  - caption: Once leaf1 has its neighbor lines, it tries TCP to cp's port 179 too. The speaker doesn't listen for BGP, so that attempt is refused.
    send:
      - {from: leaf1, to: cp, label: "connect to port 179 (SYN)", drop: "refused"}
  - caption: The speaker keeps retrying, and its own connection to leaf1's port 179 completes. It is the only one, so there is no collision to settle.
    send:
      - {from: cp, to: leaf1, label: "SYN"}
      - {from: leaf1, to: cp, label: "SYN-ACK", at: 0.6}
  - caption: "Each side introduces itself with an OPEN: its AS number and a proposed hold time. MetalLB proposes 90 s, as the BGPPeer sets no holdTime; each side uses the smaller one."
    send:
      - {from: cp, to: leaf1, label: "hello, AS 64512 (OPEN)", pdu: {proto: BGP OPEN, My AS: "64512", Hold time: 90 s}}
      - {from: leaf1, to: cp, label: "hello, AS 65101 (OPEN)", at: 0.6, pdu: {proto: BGP OPEN, My AS: "65101", BGP ID: 10.255.0.11}}
  - caption: A KEEPALIVE each way accepts the OPENs. At 02:01:33 the speaker logs sessionUp, peerASN 65101, 15 s after peerAdded.
    send:
      - {from: cp, to: leaf1, label: "OK (KEEPALIVE)"}
      - {from: leaf1, to: cp, label: "OK (KEEPALIVE)", at: 0.4}
    mark: {cp: {text: "sessionUp 02:01:33", tone: ok}}
  - caption: leaf1 sends its fabric routes, PfxSnt 6. cp sends none, PfxRcd 0, because no Service has an address to announce yet.
    send:
      - {from: leaf1, to: cp, label: "6 fabric routes (UPDATE)"}
    mark: {leaf1: {text: "PfxRcd 0, PfxSnt 6", tone: info}, cp: {text: "nothing to announce", tone: muted}}
```

### What happened

Both ends try to connect to TCP port 179. The speaker doesn't listen for BGP, so the leaf's
attempts are refused and the speaker's own connection wins; once the leaf knew the neighbor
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

A BGP session is one TCP connection to port 179 and a small state machine on each side (RFC 4271 §8.2.2). Four message types drive it: the BGP OPEN message, KEEPALIVE, the UPDATE message and NOTIFICATION.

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
    metallb.io/loadBalancerIPs: 198.51.100.10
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

`addresses` takes ranges or Classless Inter-Domain Routing (CIDR) blocks; `ipAddressPools` in the `BGPAdvertisement` says which pools
are announced over BGP (a pool with no advertisement hands out addresses that nobody announces).

The
annotation `metallb.io/loadBalancerIPs` asks the controller for one particular address from a pool
instead of the next free one. Older guides use an older prefix for this
annotation (see the fold below).

<details class="deeper"><summary>Going deeper: MetalLB's old annotation prefix</summary>

MetalLB 0.14.9 renamed its annotation prefix from `metallb.universe.tf/` to `metallb.io/`; the old prefix still works in v0.16.2, the version installed here, but is deprecated and may be removed in a later release, so new manifests use `metallb.io/`. You will still meet the old one in older guides and in clusters set up before the change.

</details>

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
  - caption: Both leaves announce the /32 to spine1. The paths have different neighbor ASes but equal length; multipath-relax makes them equal-cost.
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

Now look at the connections on w2, where they entered the cluster (the entries below are from another run of the same loop). `conntrack -L` lists the kernel's
connection-tracking table; `-p tcp --dport 80` keeps only TCP entries whose original destination port
is 80, and `grep 198.51` keeps the ones for the Service address:

```bash on:w2
conntrack -L -p tcp --dport 80 2>/dev/null | grep 198.51
```

```text
tcp      6 109 TIME_WAIT src=192.168.20.100 dst=198.51.100.10 sport=39074 dport=80 src=10.42.1.3 dst=10.42.2.0 sport=80 dport=31744 [ASSURED] mark=0 use=1
tcp      6 109 TIME_WAIT src=192.168.20.100 dst=198.51.100.10 sport=39084 dport=80 src=10.42.2.2 dst=10.42.2.1 sport=80 dport=26053 [ASSURED] mark=0 use=1
tcp      6 109 TIME_WAIT src=192.168.20.100 dst=198.51.100.10 sport=39056 dport=80 src=10.42.2.2 dst=10.42.2.1 sport=80 dport=14626 [ASSURED] mark=0 use=1
tcp      6 109 TIME_WAIT src=192.168.20.100 dst=198.51.100.10 sport=39058 dport=80 src=10.42.1.3 dst=10.42.2.0 sport=80 dport=64414 [ASSURED] mark=0 use=1
```

Each entry has two halves: the original direction (`src=192.168.20.100 dst=198.51.100.10`, as client
sent it) and the reply direction kube-proxy expects back. The reply's `dst=` is not client's address:
it is one of w2's own addresses, the source kube-proxy put on the forwarded packet (SNAT), so the
pod's answer comes back through w2 to be translated back.

Masquerade takes the address of the
interface the packet leaves by: in this run the replies from `10.42.2.2`, the web pod on w2, go to
`10.42.2.1`, w2's `cni0` address, and those from `10.42.1.3`, the pod on w1, go to `10.42.2.0`, w2's
`flannel.1` address. The reply's `dport` differs from client's `sport` too: here the SNAT rewrote the
source port as well.

### What happened

leaf1 holds two paths, both `multipath`, and installed both next hops in its forwarding table: cp
and w1. leaf2's best path is w2 (`best (AS Path)`: one AS against three through the spine), and
spine1 has two equal-cost next hops, one per leaf.

The address now exists in the fabric's routing
tables like any server subnet, and `client` reaches it on port 80. Both web pods answered in the
run above (each connection picks one at random, so all four going to the same pod happens about
one run in eight), even though client's traffic always enters at w2: with `Cluster`, w2's kube-proxy picks any pod,
sometimes the one on w1, which costs another trip across the fabric through the Virtual Extensible LAN (VXLAN) overlay, and
an SNAT so the reply comes back through w2.

cp announces too, although no web pod runs there.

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
    metallb.io/address-pool: rogue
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

**On Linux (FRR's data plane).** FRR installs its routes in the Linux kernel, and the kernel sysctl `net.ipv4.fib_multipath_hash_policy` chooses the fields: 0, the default, is a Layer 3 hash (the addresses only); 1 is a Layer 4 hash, which adds the protocol and ports and so spreads many connections from one client over several next hops (2 and 3 add inner headers and a custom field list). Routers from other vendors have their own load-balancing hash settings; their documentation says which fields they use.

**When the set of next hops changes.** If a node withdraws its route, or a new node announces, the router re-runs the hash over a different set. With plain modulo hashing, many flows that weren't on the changed path move too. A moved TCP connection now arrives at a node that has no conntrack entry for it; kube-proxy doesn't translate a mid-connection packet, and the connection is reset or hangs. MetalLB's documentation lists this as the main limitation of BGP mode.

**How it is softened.** Routers that support **resilient hashing** keep existing flows on their old next hop when the set changes. Linux has this as **resilient next-hop groups**, documented in the kernel from version 5.13: the group is a table of hash buckets, and when a next hop leaves, only its own buckets move to the others. Whether a router uses them depends on how its routing software installs the routes; this lab doesn't. Services whose clients reconnect cheaply mind less; long-lived connections, such as large downloads, mind most.

**How fast a dead node disappears.** If a node dies without closing its session, the leaf keeps its route until the hold timer expires. Bidirectional Forwarding Detection (BFD) on the session, available in MetalLB's FRR mode, detects it after the configured number of missed BFD packets (detection time = receive interval × detect multiplier, RFC 5880 §6.8.4), so the speed depends on the intervals both sides agree, not on BGP's hold timer.

</details>

## Part 3 — Announce only where the pods are

**Predict.** You set `externalTrafficPolicy: Local` on `web-lb`. Which node stops announcing, and
what will leaf1's next hops be?

**Task 3.** Change the Service's traffic policy.

```bash on:cp
kubectl patch service web-lb -p '{"spec":{"externalTrafficPolicy":"Local"}}'
```

`kubectl patch` changes only the fields you give, instead of replacing the whole object; `-p` is the
patch itself, a JavaScript Object Notation (JSON) fragment shaped like the object (`spec` → `externalTrafficPolicy`). For built-in
objects such as a Service, kubectl sends it as a strategic merge patch by default, so every other
field of `web-lb` stays as it was.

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
translated. Compare it with the entries from Part 2: under `Cluster`, kube-proxy had SNATed the client away, and
the reply went to one of w2's own addresses instead.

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

- MetalLB 0.16 has three BGP implementations: the native one used here (Go, in the speaker, which
  `metallb-native.yaml` installs); "FRR mode", where each speaker runs an FRR container (deprecated
  in 0.16); and frr-k8s, FRR in a daemon set of its own, the default backend since 0.16.0. The FRR
  backends add Bidirectional Forwarding Detection (BFD) and IPv6 sessions.
- The leaves' `PfxSnt 6`: FRR sends its routes to every eBGP neighbor. Add an outbound route-map
  denying everything if the cluster should learn nothing.
- Calico, Cilium and kube-router can also announce **pod subnets** over BGP to the same leaves,
  which turns the overlay of `platform-kubernetes-pod-network` into native routing.
## Summary

- On your own hardware nothing gives a LoadBalancer Service its address. MetalLB's controller hands one out from a pool, and its speakers tell the network where it is.
- Each speaker opens a BGP session to its rack's leaf and announces the address with its own node as next hop. A speaker doesn't listen for BGP, so the leaf's own attempts to connect are refused.
- The fabric treats the address like any other route. leaf1 had two equal-cost next hops, cp and w1, and the spine had one through each leaf.
- With the default policy, every node announces the address and forwards to any pod, and the source address is rewritten on the way.
- With the Local policy, only nodes with a ready pod announce the address, and the pod sees the client's own address. The load then spreads per node, not per pod.
- Routers balance by hashing packet headers, so when the set of next hops changes, existing connections can move to another node and break.
- The leaf filters what the cluster may announce. Your rogue prefix was dropped on arrival, and a limit caps how many routes one node may send.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| LoadBalancer Service | A Service that asks for an address reachable from outside the cluster | Concepts for this lab |
| MetalLB controller | The part that hands out addresses from a pool to LoadBalancer Services | Concepts for this lab |
| Speaker | The part on every node that tells the network where those addresses are | Concepts for this lab |
| BGP mode | Speakers announce each address to routers over BGP sessions | Concepts for this lab |
| Layer 2 mode | One speaker answers ARP for the address on the local LAN | Concepts for this lab |
| ECMP | Spreading traffic over several next hops with equal-cost paths | Concepts for this lab |
| Prefix list | A list of the prefixes a policy permits, here only single addresses from the pool | Part 1 — BGP sessions between the racks and the cluster |
| Maximum prefix | The number of routes a neighbor may send before its session is torn down | Part 1 — BGP sessions between the racks and the cluster |
| External traffic policy | Whether a node may forward outside traffic to pods on other nodes | Concepts for this lab |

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
- [RFC 4271 §4.2, §6.8, §8.2.2](https://www.rfc-editor.org/rfc/rfc4271.html): OPEN message and hold time negotiation, connection collision, the finite state machine (Going deeper).
- [MetalLB `internal/bgp/native/native.go`](https://github.com/metallb/metallb/blob/main/internal/bgp/native/native.go): native mode sets a 90-second hold time when none is given (Going deeper).
- [RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4): BFD detection time (Going deeper).
- [iptables-extensions(8)](https://ipset.netfilter.org/iptables-extensions.man.html): MASQUERADE uses the address of the outgoing interface (Part 3)
- [kubectl logs](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_logs/): `--tail` defaults to 10 lines per pod when a selector is given (Part 1)
- [MetalLB configuration](https://metallb.io/configuration/): IPAddressPool, BGPPeer with nodeSelectors, BGPAdvertisement (Tasks 1–2)
- [MetalLB release notes](https://metallb.io/release-notes/): v0.16.0 makes frr-k8s the default BGP backend and deprecates FRR mode; native BGP stays (Implementation notes)
- [Kubernetes: external traffic policy](https://kubernetes.io/docs/reference/networking/virtual-ips/#external-traffic-policy): Cluster versus Local (Part 3)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): BGP decision process (Part 2)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html): BGP in large data centers, private ASes per tier (Concepts)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): peer groups, `maximum-prefix`, `bestpath as-path multipath-relax`; `bgp ebgp-requires-policy` and its default per profile (Tasks 1–2, Part 1)
- [FRR filtering](https://docs.frrouting.org/en/latest/filter.html): prefix lists, `ge` and `le` (Part 1)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): eBGP routes are neither accepted nor announced without an explicit policy (Part 1)
- [FRR `bgpd/bgp_vty.c` (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): the neighbor JSON fields the checks read (`routeMapForIncomingAdvertisements`, `prefixAllowedMax`, `pfxRcd`) and the "missing policy" message (Part 1, Verify)
- [MetalLB release notes, 0.14.9](https://metallb.io/release-notes/): the `metallb.universe.tf` annotation prefix is deprecated in favor of `metallb.io`, the old one still supported (Part 2, Going deeper)
- [MetalLB `controller/service.go` (v0.16.2)](https://github.com/metallb/metallb/blob/v0.16.2/controller/service.go): v0.16.2 reads `metallb.io/loadBalancerIPs` and `metallb.io/address-pool`, falling back to the deprecated names (Part 2)
- [kubectl patch](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_patch/) and [Update API objects in place using kubectl patch](https://kubernetes.io/docs/tasks/manage-kubernetes-objects/update-api-object-kubectl-patch/): `-p`, the strategic merge patch default (Part 3)
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L`, `-p`, `--dport` (Parts 2–3)
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` values and default (Going deeper, Part 2)
- [Linux kernel: resilient next-hop groups](https://docs.kernel.org/networking/nexthop-group-resilient.html), also in the [5.13 documentation](https://kernel.org/doc/html/v5.13/networking/nexthop-group-resilient.html): buckets that keep flows on their next hop (Going deeper, Part 2)
- [MetalLB, "Why?"](https://metallb.io/): Kubernetes' load balancers are glue code for cloud platforms; NodePort and externalIPs as lesser tools; MetalLB for standard network equipment (Concepts)
- [MetalLB: BGP mode, "Limitations"](https://metallb.io/concepts/bgp/): standard routers instead of bespoke load balancers; stateless, unstable hashing breaks connections when the backend set changes (Concepts)
- P. Lapukhov, A. Premji and J. Mitchell (Ed.), [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1), "Use of BGP for Routing in Large-Scale Data Centers", August 2016: why an eBGP-only design; simpler protocol over TCP, less flooding, third-party route injection (Introduction, Concepts)
- [RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5): ASNs 64512–65534 reserved for private use (Concepts)
- [RFC 7454 §6, §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8): prefix filtering, and a recommended limit on the routes accepted from a peer (Concepts)
