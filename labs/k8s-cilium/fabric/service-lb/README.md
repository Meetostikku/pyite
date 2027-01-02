# Services without kube-proxy

## Introduction

**What this lab is about.** `cilium-primer` tells Cilium's story: an open-source network plugin for Kubernetes that writes its rules for a pod's identity and does its work in small extended Berkeley Packet Filter (eBPF) programs in the Linux kernel. `cilium-fabric-install` installed it on this cluster with kube-proxy switched off. This lab is about the job kube-proxy would have done: Services.

**The problem.** A Service gives a changing set of pods one stable address, and something on every node has to turn that address into the address of one pod, and the reply back again. kube-proxy does it with iptables rules that rewrite every packet. Cilium's *kube-proxy replacement* keeps the Services in eBPF maps instead, and for a pod's own connections it picks the pod once, when the connection is opened.

**Where it came from.** Cilium first replaced kube-proxy in version 1.6, in August 2019; who built it, and when Maglev followed, is in `cilium-primer`, "Going deeper: who removed kube-proxy".

**Where this lab fits.** This is the second of the seven labs of the `cilium-fabric` series, in the Cilium module, and it starts from `cilium-fabric-install` solved. Next, `cilium-fabric-routing` changes how pod packets cross the fabric, and `cilium-fabric-datapath-options` later sends NodePort replies straight from the backend.

## Before you start

- `cilium-fabric-install`: this step starts from it solved. Cilium 1.20.6 runs on all three nodes with kube-proxy replacement on eth1, and pods a (w1) and b (w2) exist.
- `platform-kubernetes-services` built the same web Service with kube-proxy and read its iptables chains; this lab compares the two.
- `cilium-primer`, Part "Services without kube-proxy", explains socket load balancing and Maglev in plain words.

This lab explains again everything it uses.

## Scenario

The web team deploys its page as two pods in rack 2, behind a Service. On a cluster with kube-proxy,
every node would get a chain of iptables rules for it. This cluster has none: Cilium's agents keep
each Service in eBPF maps and translate the address in two places, at a pod's socket and at the
node's eth1.

In this lab you find the Service in those maps, prove from a capture on the spine that
no packet ever carries the Service's address between the racks, reach it from outside the cluster
through a NodePort, and change how a backend is chosen.

| Object | Kind | Address and port | Backends |
|---|---|---|---|
| `web` | Deployment, 2 replicas, both on w2 | pod addresses from w2's PodCIDR, port 80 | — |
| `web` | Service, ClusterIP | a `10.43.x.x` address, port 80 (and 8080, used in the `hubble` lab) | the two web pods |
| `web-np` | Service, NodePort | port 30080 on every node's address | the two web pods |

## Concepts for this lab

**What a Service needs from the network.** A Service is a stable name and a virtual address for a
changing set of pods, its *backends*. Kubernetes lists them in EndpointSlice objects, which every
agent watches. Something must turn "to the Service" into "to one backend",
and turn the reply back, so the client never notices. kube-proxy does it per packet with iptables
rules and the kernel's connection tracking: each packet to the ClusterIP is rewritten by
Destination Network Address Translation (DNAT) on the client's node.

**The two classic ways, and what each costs.** Cilium's 1.6 release post starts from this comparison. The application can choose a server itself: the choice is made once per connection and costs nothing afterwards, but the application has to know how. Or something in the middle translates: the application notices nothing, but every packet must be rewritten, on the way out and on the way back ([Cilium 1.6 release post](https://cilium.io/blog/2019/08/20/cilium-16/)). kube-proxy is the second kind.

**Where Cilium does it.** Cilium keeps the Services in eBPF maps, which its programs read in two
places:

| Place | When | What happens |
|---|---|---|
| the socket (socket load balancing) | a program attached at the root of the control group (cgroup) v2 tree Cilium uses (`cgroup.hostRoot`, here `/sys/fs/cgroup`) runs for every process below that root, pods included: at `connect()` for Transmission Control Protocol (TCP), at `sendmsg()` and `recvmsg()` for User Datagram Protocol (UDP) | the backend is picked once and the socket is connected straight to it: every packet already carries the pod's address, and nothing is rewritten per packet |
| the node's devices (eth1 here) | a packet from outside arrives for a NodePort or LoadBalancer address | the program at tc on eth1 picks a backend and translates the packet |

That is why it is called kube-proxy *replacement*: the iptables rules are not there at all.

**Why two places and not one.** Socket load balancing takes the better half of each classic way: the program acts inside the connect call, so the choice is made once, and the application still sees an ordinary Service.

But it can only help a program whose socket is on a Cilium node. A user's machine outside the cluster opens its socket somewhere else, and only its packets arrive here, so for those the node has to translate after all. The 1.8 release post draws the same line: traffic between Cilium-managed nodes is handled at the socket layer, and inbound traffic from an external source close to the driver ([Cilium 1.8 release post](https://cilium.io/blog/2020/06/22/cilium-18/)).

When a Service works from a pod and not from outside, or the other way round, remember that two different programs answer the two cases.

**Frontends and backends.** `cilium-dbg service list` shows each Service as one or more
*frontends* (address, port, protocol) with their backends. A ClusterIP Service with two ports is two
frontends. A NodePort is a frontend on every node address the agent serves, plus `0.0.0.0` meaning
"any address of this node".

**NodePort traffic from outside: source NAT by default.** A request from client to w1's port 30080
lands on w1, but the backends are on w2. w1's program picks a backend, rewrites the destination to
that pod and, in the default mode `snat`, the source to w1's own address, so the reply comes back
through w1, which translates it back. The pod sees w1's address, not the client's.

**What the detour is for.** The documentation doesn't say why source NAT is the default, but it shows what the mode does. If the backend simply answered the client itself, the client would get a reply from an address it never contacted, and refuse it. Rewriting the source brings the reply back to the one node that can undo the translation.

Cilium's documentation names the good side, that no change to packet sizes is needed, and the bad side, an extra hop back for each reply ([Cilium: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/)). The second price shows up later, in an investigation: the pod's log holds a node's address where you wanted the client's.

**Maglev.** By default each agent picks a backend at random for traffic from outside. With
`loadBalancer.algorithm: maglev`, every agent builds a lookup table (16381 entries by default, from
the backends and a shared hash seed) and picks by a hash of the connection: two nodes
that receive packets of the same connection choose the same backend. It applies to traffic entering
the cluster from outside, not to pods' own connections.

**The problem Maglev solves.** Picking at random is fine while a connection stays on one node, which remembers its choice. If that node fails, the router in front sends the rest of the connection to another node, which knows nothing about it and picks again. A different backend answers, and the client's connection is reset. This was the reason Cilium gave when it added Maglev ([Cilium 1.9 release post](https://cilium.io/blog/2020/11/10/cilium-19/)).

With Maglev the second node computes the same answer as the first, without the two ever exchanging a word. The price is memory for the tables on every node.

<details class="deeper"><summary>Going deeper: how the Maglev table is filled, and why its size is a prime</summary>

Maglev is Google's load balancer, described in 2016 by Danielle Eisenbud and colleagues; it had carried Google's traffic since 2008 ([Eisenbud et al., 2016](https://www.usenix.org/conference/nsdi16/technical-sessions/presentation/eisenbud)). Section 3.4 of the paper explains the hashing.

- **The idea.** Each backend gets its own preference order over all the slots of the table. The backends then take turns, each claiming its favorite slot that is still free, until the table is full. Because they take turns, their shares differ by at most one slot.
- **Why a prime number.** The preference order is made by starting at one slot and jumping ahead by a fixed step, both derived from the backend's name. Only if the table's size is a prime number does every possible step visit every slot. Cilium's default, 16381, is one.
- **Why so large.** The authors keep the table more than 100 times the number of backends, so that shares differ by at most 1%.
- **What they gave up.** Earlier consistent hashing disturbed fewer connections when a backend came or went. Maglev puts even load first, since uneven load means paying for spare servers, and accepts a small number of moved connections.

</details>

**Changing a setting with Helm.** The release from the install step is changed with `helm upgrade`,
giving the base values file and the file for the new state. PYITE keeps one small file per state in
`/opt/pyite/cilium/`; `maglev.yaml` sets the algorithm and a fixed seed. `rollOutCiliumPods: true`
in the base makes the chart restart the agents when their configuration changes.

## Part 1 — The Service in Cilium's maps

**Why.** On a kube-proxy cluster you would look for `KUBE-SVC-…` chains. Here the same facts are in
an eBPF map that every packet's program can read in one lookup.

```show
title: One Service, two places it lives
text: The Service object on cp, and the frontend in every agent's map.
simulate:
  - caption: "You apply web.yaml on cp. The API server stores the Deployment, the Services and, once the pods run, their EndpointSlice."
    ports:
      cp:eth1: {text: "Service web", tone: info}
  - caption: "Every agent watches Services and EndpointSlices, and writes the frontend and its two backends into its own Service map."
    send:
      - {path: [cp, leaf1, w1], label: "Service + endpoints", color: "#1c7ed6"}
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "Service + endpoints", color: "#1c7ed6", at: 0.4}
  - caption: "w1's map now says: web's ClusterIP port 80 goes to either web pod on w2. No iptables rule exists for it."
    ports:
      w1:eth1: {text: "2 backends", tone: ok}
```

**Predict.** How many lines will `cilium-dbg service list` print for the `web` Service, which has
two ports and two pods?

**Task 1.** Deploy web and read the Service on w1.

```bash on:cp
cat /root/k8s/web.yaml
kubectl apply -f /root/k8s/web.yaml
kubectl rollout status deploy/web --timeout=180s
kubectl get svc web web-np
kubectl get pods -l app=web -o wide
```

```text
NAME     TYPE        CLUSTER-IP     EXTERNAL-IP   PORT(S)           AGE
web      ClusterIP   10.43.45.225   <none>        80/TCP,8080/TCP   3m25s
web-np   NodePort    10.43.61.200   <none>        80:30080/TCP      3m25s
```

```text
NAME                   READY   STATUS    RESTARTS   AGE     IP            NODE   NOMINATED NODE   READINESS GATES
web-7749448cdd-brn5p   1/1     Running   0          3m41s   10.42.2.111   w2     <none>           <none>
web-7749448cdd-vc5qz   1/1     Running   0          3m41s   10.42.2.233   w2     <none>           <none>
```

```bash on:w1
cilium-dbg service list
cilium-dbg bpf lb list | head -20
iptables-save | grep -c KUBE-SVC || true
```

`cilium-dbg service list` is the agent's view: each frontend with an ID and its backends.
`cilium-dbg bpf lb list` reads the eBPF map itself, as the datapath sees it. The last line counts
kube-proxy Service chains again.

```text
ID   Frontend                Service Type   Backend                               
1    10.43.0.10:53/TCP       ClusterIP      1 => 10.42.0.72:53/TCP (active)       
2    10.43.0.10:53/UDP       ClusterIP      1 => 10.42.0.72:53/UDP (active)       
3    10.43.0.10:9153/TCP     ClusterIP      1 => 10.42.0.72:9153/TCP (active)     
4    10.43.206.114:80/TCP    ClusterIP      1 => 10.42.0.113:4245/TCP (active)    
5    10.43.201.151:80/TCP    ClusterIP      1 => 10.42.0.204:8081/TCP (active)    
6    10.43.0.1:443/TCP       ClusterIP      1 => 192.168.1.10:6443/TCP (active)   
7    10.43.192.170:443/TCP   ClusterIP      1 => 192.168.1.11:4244/TCP (active)   
8    10.43.45.225:80/TCP     ClusterIP      1 => 10.42.2.111:80/TCP (active)      
                                            2 => 10.42.2.233:80/TCP (active)      
9    10.43.45.225:8080/TCP   ClusterIP      1 => 10.42.2.111:8080/TCP (active)    
                                            2 => 10.42.2.233:8080/TCP (active)    
10   0.0.0.0:30080/TCP       NodePort       1 => 10.42.2.111:80/TCP (active)      
                                            2 => 10.42.2.233:80/TCP (active)      
12   10.43.61.200:80/TCP     ClusterIP      1 => 10.42.2.111:80/TCP (active)      
                                            2 => 10.42.2.233:80/TCP (active)      
```

```text
SERVICE ADDRESS              BACKEND ADDRESS (REVNAT_ID) (SLOT)
10.43.0.10:0/ANY (0)         0.0.0.0:0 (0) (0) [ClusterIP, non-routable]                   
10.43.45.225:0/ANY (0)       0.0.0.0:0 (0) (0) [ClusterIP, non-routable]                   
10.43.45.225:8080/TCP (1)    10.42.2.111:8080/TCP (9) (1)                                  
0.0.0.0:30080/TCP (2)        10.42.2.233:80/TCP (10) (2)                                   
10.43.0.10:53/TCP (1)        10.42.0.72:53/TCP (1) (1)                                     
10.43.61.200:80/TCP (0)      0.0.0.0:0 (12) (0) [ClusterIP, non-routable]                  
10.43.45.225:8080/TCP (0)    0.0.0.0:0 (9) (0) [ClusterIP, non-routable]                   
0.0.0.0:30080/TCP (1)        10.42.2.111:80/TCP (10) (1)                                   
10.43.192.170:0/ANY (0)      0.0.0.0:0 (0) (0) [ClusterIP, non-routable]                   
192.168.1.11:30080/TCP (2)   10.42.2.233:80/TCP (11) (2)                                   
192.168.1.11:30080/TCP (1)   10.42.2.111:80/TCP (11) (1)                                   
10.43.61.200:80/TCP (1)      10.42.2.111:80/TCP (12) (1)                                   
10.43.0.10:53/TCP (0)        0.0.0.0:0 (1) (0) [ClusterIP, non-routable]                   
10.43.192.170:443/TCP (1)    192.168.1.11:4244/TCP (7) (1)                                 
192.168.1.11:30080/TCP (0)   0.0.0.0:0 (11) (0) [NodePort]                                 
10.43.0.10:9153/TCP (1)      10.42.0.72:9153/TCP (3) (1)                                   
10.43.201.151:80/TCP (0)     0.0.0.0:0 (5) (0) [ClusterIP, non-routable]                   
10.43.192.170:443/TCP (0)    0.0.0.0:0 (7) (0) [ClusterIP, InternalLocal, non-routable]    
10.43.206.114:80/TCP (1)     10.42.0.113:4245/TCP (4) (1)                                  
```

### What happened

The `web` Service shows as two frontends (ports 80 and 8080), each with the two web pods' addresses
on w2 as backends. `web-np` shows as its ClusterIP and as one NodePort frontend, `0.0.0.0:30080`,
which stands for the node's addresses. The eBPF map holds the same facts in the form the programs
read, the NodePort also under w1's own address, `192.168.1.11:30080`. The count of `KUBE-SVC` lines is still
0.

```quiz
question: "A web pod is deleted and its replacement gets a new address. What has to change on w1?"
choices:
  - text: "One backend entry in w1's Service map, written by w1's agent from the new EndpointSlice"
    correct: true
    why: "Each agent follows the EndpointSlices and updates its own map; nothing else on the node changes."
  - text: "An iptables chain on w1"
    why: "There are none: Services live in eBPF maps here."
  - text: "Nothing: the map holds the Service address only"
    why: "The map holds the backends too; that's what a lookup returns."
```

## Part 2 — Socket load balancing on the wire

**Why.** With socket load balancing, pod a's socket is connected to a web pod before the first
packet leaves. If that is true, no packet between the racks will ever carry the ClusterIP.

```show
title: "connect() to the ClusterIP, packets to a pod"
text: Pod a on w1 asks for web's page; the backend is picked at the socket.
simulate:
  - caption: "In pod a, wget calls connect() to web's ClusterIP, port 80. Cilium's program at the cgroup's connect hook looks the Service up and connects the socket to one web pod instead."
    ports:
      w1:eth1: {text: "connect() → pod", tone: info}
  - caption: "Every packet of the connection leaves with the web pod's address as destination. The fabric carries it in the tunnel to w2."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "SYN to pod :80", color: "#2f9e44"}
    ports:
      spine1:eth1: {text: "no ClusterIP", tone: ok}
  - caption: "The reply comes from the pod's address, the one the socket is connected to, so nothing has to translate it on the way back."
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "reply from pod", color: "#1c7ed6"}
```

**Predict.** The tunnel is Virtual Extensible LAN (VXLAN). Where in the captured packet will you find the web pod's address?

**Task 2.** Start a capture on spine1, then ask for the page from pod a a few times.

The pod traffic between the racks travels inside VXLAN, so on the fabric it is UDP to port 8472, the
port Cilium uses on Linux. Capture that:

```bash on:spine1
tcpdump -ni eth1 -c 60 -w /root/svc.pcap 'udp port 8472'
```

`-c 60` stops after sixty packets (other pod traffic between the nodes, such as Domain Name System (DNS) lookups, travels in the same tunnel); `-w /root/svc.pcap` saves them to a file instead of printing them.

While it runs, in a second terminal:

```bash on:cp
for i in 1 2 3; do kubectl exec a -- wget -qO- -T 2 http://web; done
```

Then read the file:

```bash on:spine1
tcpdump -nr /root/svc.pcap -T vxlan
tcpdump -nr /root/svc.pcap -T vxlan | grep -c '10\.43\.' || true
```

`-r` reads the file. tcpdump decodes VXLAN by itself only on the standard port 4789; `-T vxlan`
tells it to decode these packets as VXLAN, so it prints the outer header, then the inner one. The
second line counts lines with a Service address anywhere.

```text
06:38:18.794024 IP 192.168.1.11.37290 > 192.168.2.12.8472: VXLAN, flags [I] (0x08), vni 25195
IP 10.42.1.154.46102 > 10.42.2.233.80: Flags [S], seq 1170034232, win 56460, options [mss 9410,sackOK,TS val 1176249500 ecr 0,nop,wscale 7], length 0
06:38:18.794242 IP 192.168.2.12.46276 > 192.168.1.11.8472: VXLAN, flags [I] (0x08), vni 40480
IP 10.42.2.233.80 > 10.42.1.154.46102: Flags [S.], seq 3677774375, ack 1170034233, win 56388, options [mss 9410,sackOK,TS val 2840097708 ecr 1176249500,nop,wscale 7], length 0
…
06:38:20.810024 IP 192.168.1.11.39333 > 192.168.2.12.8472: VXLAN, flags [I] (0x08), vni 25195
IP 10.42.1.154.54032 > 10.42.2.111.80: Flags [S], seq 3900479816, win 56460, options [mss 9410,sackOK,TS val 1392193240 ecr 0,nop,wscale 7], length 0
…
```

### What happened

The outer header goes from w1's address to w2's on UDP port 8472; the inner one from pod a's
address to a web pod's address, port 80. No packet carries a `10.43.` address. Repeat the requests
and the inner destination switches between the two web pods: each connection is balanced at its own
`connect()`.

The `vni` field isn't a network number here: Cilium puts the sender's security identity in it,
the number that stands for the sender's set of labels. The
requests carry one number (25195 in this run), the replies another (40480). `kubectl get
ciliumendpoints` on cp prints each pod's identity in its `SECURITY IDENTITY` column: in your run,
a's number is the one on the requests, the web pods' on the replies. The receiving node reads the
sender's identity from the header, without looking its address up.

```quiz
question: "Why does no packet between the racks carry the ClusterIP?"
choices:
  - text: "The socket was connected to a backend at connect(), so every packet was addressed to the pod from the start"
    correct: true
    why: "Socket load balancing translates once, at the socket, not per packet."
  - text: "The ClusterIP is rewritten by leaf1"
    why: "The fabric knows nothing of Services."
  - text: "VXLAN hides it"
    why: "The capture shows the inner headers; the inner destination is the pod."
```

## Part 3 — A NodePort from outside the cluster

**Why.** client is not a pod: it has no socket Cilium can hook. Its packets arrive on w1's eth1,
and the program there does the translation.

```show
title: client to w1's NodePort, backend on w2
text: The default mode, snat.
simulate:
  - caption: "client sends a SYN to 192.168.1.11 port 30080."
    send:
      - {path: [client, leaf2, spine1, leaf1, w1], label: "SYN → w1:30080", color: "#e8590c"}
  - caption: "The program at tc on w1's eth1 finds the NodePort frontend, picks a web pod on w2, rewrites the destination to the pod and the source to w1."
    ports:
      w1:eth1: {text: "DNAT + SNAT", tone: info}
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "w1 → pod :80", color: "#1c7ed6", at: 0.6}
  - caption: "The pod answers w1. w1 translates the reply back and sends it to client from its own address and port 30080."
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: reply, color: "#2f9e44"}
      - {path: [w1, leaf1, spine1, leaf2, client], label: "w1:30080 → client", color: "#2f9e44", at: 1.2}
```

**Predict.** Which address will the web pod see as the request's source?

**Task 3.** Ask for the page from client through w1's NodePort, then read the frontend.

```bash on:client
curl -s http://192.168.1.11:30080/
curl -s http://192.168.2.12:30080/
```

```bash on:w1
cilium-dbg service list | grep -E ':30080|NodePort'
```

```text
10   0.0.0.0:30080/TCP       NodePort       1 => 10.42.2.111:80/TCP (active)      
```

### What happened

Both nodes answer on 30080 with a web pod's name: every agent serves the NodePort on its node's
address. Both web pods run on w2, so through w1 the request took the long way: to w1, then back
across the spine to w2.

w1 had replaced the source with its own address, so the web pod answers w1,
and in Cilium's documentation's words "replies from the backend need to make the extra hop back to
that node" for w1 to undo its translation before the reply goes to client. The
`datapath-options` lab removes that detour with Direct Server Return, and captures it.

```quiz
question: "In snat mode, why must the reply pass through w1 again?"
choices:
  - text: "The pod answers the address it saw as the source, which w1 made its own"
    correct: true
    why: "Only w1 has the translation state to turn the reply back into w1:30080 → client."
  - text: "The fabric always routes through rack 1"
    why: "The fabric routes by destination; the destination is w1 because of the source NAT."
  - text: "The client asked w1"
    why: "That alone wouldn't force it; without the SNAT the pod could answer the client directly."
```

## Part 4 — Choose backends by Maglev

**Why.** With random selection, if a connection's packets ever arrived at another node, that node
could pick another backend. Maglev makes every node pick the same backend for the same connection.

```show
title: Same hash, same backend, on every node
text: Every agent builds its Maglev table from the same backends and seed.
simulate:
  - caption: "helm upgrade adds maglev.yaml. The chart changes the agents' configuration, and the agents restart, at most two at a time."
    ports:
      cp:eth1: {text: "helm upgrade", tone: info}
  - caption: "Each agent fills a table of 16381 slots for the NodePort Service from its backends and the seed: a connection's hash names a slot, the slot names a backend."
    ports:
      w1:eth1: {text: "Maglev table", tone: ok}
      w2:eth1: {text: "Maglev table", tone: ok}
```

**Predict.** Will pod a's requests to the ClusterIP change behavior after the switch?

**Task 4.** Upgrade the release with the state file, then read the agent's selection.

```bash on:cp
cat /opt/pyite/cilium/maglev.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system \
  -f /opt/pyite/cilium-values.yaml -f /opt/pyite/cilium/maglev.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
helm history cilium -n kube-system
```

`helm history` lists the release's revisions: the install was revision 1, this upgrade is 2.

```bash on:w1
cilium-dbg status --verbose | grep -A3 -i 'backend selection'
```

```text
  Backend Selection:    Maglev (Table Size: 16381)
  Session Affinity:     Enabled
  NAT46/64 Support:     Disabled
  XDP Acceleration:     Disabled
```

Then look at the table itself, on w1, and at the backend IDs its slots hold, on both nodes:

```bash on:w1
cilium-dbg service list | grep -A1 ':30080'
cilium-dbg bpf lb list --backends
cilium-dbg bpf lb maglev list | head -c 900; echo
cilium-dbg bpf lb maglev list | md5sum
```

```bash on:w2
cilium-dbg bpf lb list --backends
cilium-dbg bpf lb maglev list | md5sum
```

`head -c 900` keeps the first 900 characters of the table's one long line; `md5sum` prints a
fingerprint of the whole table, to compare the two nodes without reading 16381 numbers.

For example, from one run, on w1:

```text
ID   Frontend                 Service Type   Backend
10   0.0.0.0:30080/TCP        NodePort       1 => 10.42.1.81:80/TCP (active)
                                             2 => 10.42.1.107:80/TCP (active)
```

```text
ID   BACKEND ADDRESS (REVNAT_ID) (SLOT)
7    TCP://10.42.2.195
11   TCP://10.42.1.107
1    TCP://192.168.1.10
10   TCP://10.42.1.81
4    UDP://10.42.2.165
6    TCP://10.42.2.211
9    TCP://10.42.1.107
8    TCP://10.42.1.81
3    TCP://10.42.2.165
5    TCP://10.42.2.165
2    TCP://192.168.1.11
```

```text
SVC ID    LOOKUP TABLE
[11]/v4   [8 9 8 9 9 9 8 8 9 8 8 8 9 8 9 9 9 8 8 9 8 8 8 9 8 9 9 9 8 8 9 8 8 8 9 8 9 9 8 8 8 9 9 9 8 9 8 9 9 8 8 8 9 9 9 8 9 8 9 9 8 8 8 9 9 9 8 9 8 9 9 8 8 8 9 9 9 8 9 8 9 9 8 8 8 9 9 9 8 9 8 8 9 8 8 8 9 9 9 8 9 8 8 9 8 8 8 9 9 9 8 9 8 8 9 8 8 8 9 9 9 8 9 8 8 9 8 8 8 9 9 9 8 9 9 8 9 8 8 8 9 9 9 8 8 9 8 9 9 8 8 9 9 9 8 8 9 8 9 9 8 8 9 9 9 8 8 9 8 9 9 8 8 9 9 9 8 8 9 8 9 9 8 8 9 9 9 8 8 9 8 9 9 8 8 9 9 8 8 8 9 8 9 9 8 8 9 9 8 8 8 9 8 9 9 8 8 9 9 8 8 8 9 8 9 9 9 8 9 9 8 8 8 9 8 9 9 9 8 9 9 8 8 8 9 8 9 9 9 8 8 9 8 8 8 9 8 9 9 9 8 8 9 8 9 8 9 8 9 9 9 8 8 9 8 9 8 9 8 9 9 9 8 8 9 8 9 8 9 8 9 9 8 8 8 9 8 9 8 9 8 9 9 8 8 8 9 8 9 8 9 8 9 9 8 8 8 9 8 9 8 9 8 9 9 8 8 8 9 9 9 8 9 8 9 9 8 8 8 9 9 9 8 9 8 8 9 8 8 8 9 9 9 8 9 8 8 9 8 8 8 9 9 9 8 9 8 8 9 8 8 8 9 9 9 8 9 8 8 9 9 8 8 9 9 9 8 9 8 8 9 9 8 8 9 9 9 8 8 8 8 9 9 8 8 9 9 9 8 8 8 8 9 9 8 8 9 9 9 8 8 9 8 9 9 8 8 9 9 9 8 8 9
32800
```

```text
30257201b582e189e34b620e4c2c5c2f  -
```

and on w2:

```text
ID   BACKEND ADDRESS (REVNAT_ID) (SLOT)
1    TCP://192.168.2.12
8    TCP://10.42.1.81
10   TCP://10.42.1.107
3    TCP://10.42.2.165
11   TCP://10.42.1.107
2    TCP://192.168.1.10
5    TCP://10.42.2.165
6    TCP://10.42.2.211
4    UDP://10.42.2.165
7    TCP://10.42.2.195
9    TCP://10.42.1.81
```

```text
5bf3e64d19ca1de6c25bd4a178344d9a  -
```

### What happened

`Backend Selection` now says Maglev. Pods' own connections are unchanged: Maglev applies to traffic
entering from outside the cluster, and the table list shows it: there is one table, `[11]/v4`,
for the NodePort Service on 30080 (11 is its reverse-NAT ID in the agent's maps), and none for the
ClusterIP Services.

Its slots hold backend IDs, `8` and `9`: on w1, 8 is `10.42.1.81` and 9 is `10.42.1.107`, the two
web pods (10 and 11 are the same two pods again, for the Services' other port).

The fingerprints of
w1's and w2's tables differ, and the backend lists show why: backend IDs are each agent's own
numbering, and on w2 `10.42.1.81` is 8 and 9, `10.42.1.107` 10 and 11. The same slot can't hold the
same number on both nodes; what Maglev keeps the same is the backend a connection gets.

The
documentation describes it as the nodes making the same choice for a flow without sharing any state,
on one condition: "Every Cilium agent in the cluster must use
the same hash seed for Maglev to work", which is why `maglev.yaml` fixes it. Every later step lists `maglev.yaml` again in its `helm upgrade`,
so the settings add up.

```quiz
question: "Why does every later helm upgrade in this series list maglev.yaml again?"
choices:
  - text: "helm upgrade renders the release from the files given now; a file left out means its settings go back to the defaults"
    correct: true
    why: "Without --reuse-values, values not given are the chart's defaults."
  - text: "Helm needs at least two files"
    why: "One is enough; the point is which settings you keep."
  - text: "maglev.yaml contains the routing mode"
    why: "It holds only the algorithm and its seed."
```

## Summary

- Cilium keeps every Service in eBPF maps on every node: each frontend with its backends. You found the web Service there, and no kube-proxy rule for it.
- For a pod's own connection, the backend is picked once, when the socket connects. Your capture showed pod addresses only and no Service address.
- A client outside the cluster has no socket that Cilium can hook, so the node that receives its packets translates them.
- In the default source NAT mode the node also puts its own address in as the source, so the reply comes back through it. The pod sees the node's address, not the client's.
- Two different programs serve pods and outside clients, so a Service can work for one and fail for the other.
- Maglev makes every node choose the same backend for a connection without sharing state, as long as every agent uses the same seed. It applies to traffic from outside only.
- A Helm upgrade uses only the files you give it now, so every later upgrade lists the earlier files again.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Backend | One of the pods behind a Service | Concepts for this lab |
| Frontend | An address, port and protocol at which a Service is reached | Concepts for this lab |
| Socket load balancing | Connecting a pod's socket straight to a backend, so no packet needs translating | Concepts for this lab |
| NodePort | A port on every node's address that leads to a Service | Concepts for this lab |
| Source NAT mode | The node rewrites the destination to a backend and the source to itself | Concepts for this lab |
| Maglev | Choosing a backend by looking up a connection's hash in a table each node builds alike | Concepts for this lab |
| Hash seed | The shared value every agent needs for its Maglev choices to match | Part 4 — Choose backends by Maglev |
| Backend ID | An agent's own number for a backend; it differs from node to node | Part 4 — Choose backends by Maglev |

## Verify

```console
labctl check cilium-fabric-service-lb
```

## Security lens

- A NodePort is open on every node's address. Notice it: `cilium-dbg service list` shows every
  frontend the node answers. Stop it: give only the Services that need it a NodePort, and filter
  30000–32767 at the edge of the fabric.
- In snat mode the pods see the node's address, not the client's, so their logs can't tell users
  apart. Notice it: read the web pod's log (`kubectl logs`). Stop it: `externalTrafficPolicy: Local`
  or DSR (the `datapath-options` lab) keep the client's address.

## Further consideration

1. Socket load balancing translates at `connect()`. What happens to an open connection when its
   backend pod is deleted?
2. A team runs a program in the host's own network namespace on a node. Does it get socket load
   balancing, and what does `socketLB.hostNamespaceOnly` change?

## Reference

- [Cilium 1.20: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/): Service types, socket-LB at `connect`, `sendmsg` and `recvmsg`, `cilium-dbg service list`, `loadBalancer.mode` `snat` default and its reply hop back through the node, Maglev (16381, external traffic only), `Backend Selection` in `cilium-dbg status --verbose` (Concepts, Parts 1–4)
- [Cilium 1.20: eBPF datapath introduction](https://docs.cilium.io/en/v1.20/network/ebpf/intro/): socket operations hooks, tc hooks on devices (Concepts)
- [Cilium 1.20: `cilium-dbg bpf lb list`](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_lb_list/): the load-balancing map (Part 1)
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): `loadBalancer.algorithm`, `maglev.hashSeed`, `rollOutCiliumPods` (Concepts, Part 4)
- [Cilium 1.20: routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): VXLAN on UDP 8472 (Part 2)
- [Helm: helm upgrade](https://helm.sh/docs/helm/helm_upgrade/) and [helm history](https://helm.sh/docs/helm/helm_history/): rendering with the values given, `--reuse-values`, revisions (Part 4)
- [Kubernetes: Service](https://kubernetes.io/docs/concepts/services-networking/service/): ClusterIP, NodePort range 30000–32767, `externalTrafficPolicy` (Concepts, Security lens)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-w`, `-r`, `-c`, filters (Part 2)
- [Cilium blog: Cilium 1.6](https://cilium.io/blog/2019/08/20/cilium-16/), August 20, 2019: client-side and middle-box load balancing compared, and socket-based load balancing as the combination (Concepts)
- [Cilium blog: Cilium 1.9](https://cilium.io/blog/2020/11/10/cilium-19/), November 10, 2020: Maglev added, the failure it prevents, the memory it costs (Concepts)
- [Cilium blog: Cilium 1.8](https://cilium.io/blog/2020/06/22/cilium-18/), June 22, 2020: east-west traffic at the socket layer, north-south traffic at the driver layer (Concepts)
- Danielle E. Eisenbud and nine co-authors, [Maglev: A Fast and Reliable Software Network Load Balancer](https://www.usenix.org/conference/nsdi16/technical-sessions/presentation/eisenbud), 13th USENIX Symposium on Networked Systems Design and Implementation (NSDI 16), 2016, section 3.4: the table, the prime size, 100 times the backends, even load before minimal disruption (Going deeper)
