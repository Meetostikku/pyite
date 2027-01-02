# OVN-Kubernetes: logical switches, routers and Geneve

## Introduction

**Where this lab starts.** `k8sops-reading-openshift` described Red Hat OpenShift's network: OVN-Kubernetes, the plugin that draws a logical network for the cluster and has Open Virtual Network (OVN) wire it, with pod traffic between nodes carried in Geneve tunnels. This lab runs upstream OVN-Kubernetes and reads that network from a live cluster.

**The problem it solves.** A software switch such as Open vSwitch (OVS) forwards by flow rules, and nobody wants to write those by hand for a thousand pods on many machines. OVN lets a program describe switches, routers and load balancers instead, and compiles them into flow rules on every machine that needs them (`ovn-architecture(7)`). OVN-Kubernetes is that program for a Kubernetes cluster.

**Where it came from.** OVN came from the people who wrote Open vSwitch. Justin Pettit, Ben Pfaff, Chris Wright and Madhu Venugopal announced it in January 2015 with a narrow aim: give the switch a light control plane of its own that speaks in virtual switches, routers and security groups ([OVN announcement](https://networkheresy.wordpress.com/2015/01/13/ovn-bringing-native-virtual-networking-to-ovs/)). They wrote that it was not a general controller on which others build applications. Their first integration was to be with OpenStack, a platform for virtual machines, and they named containers as a case that needed work of its own.

**Where this lab fits.** This is the last lesson of the packet walk and troubleshooting module. You read the logical network one zone per node, see what a Service becomes, trace a packet with `ovn-trace`, capture the same packet in Geneve on the wire, and measure what the tunnel costs against flannel's Virtual Extensible LAN (VXLAN).

## Before you start

- `k8sops-reading-openshift`: what OVN-Kubernetes is, why OpenShift uses it, and its logical network in pictures. This lab runs it and reads every piece of that picture from a live cluster.
- `cni-flannel-backends-vxlan`: flannel's Virtual Extensible LAN (VXLAN) overlay and the 50 bytes it costs each packet against the link's Maximum Transmission Unit (MTU). Part 5 compares Geneve with it.
- `platform-kubernetes-services`: ClusterIP Services and kube-proxy. Here there is no kube-proxy.

## Scenario

Your company is moving its clusters to Red Hat OpenShift, whose network plugin is OVN-Kubernetes. Before the first OpenShift cluster arrives, the platform team wants people who can read that plugin from the inside: where a pod's port lives, what a Service becomes, which way a packet goes, and what it looks like on the wire. You get a small k3s cluster, a server `cp` and an agent `w1`, that runs upstream OVN-Kubernetes 1.4 instead of k3s's own flannel and kube-proxy.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `leaf1` | FRR router, the server Local Area Network (LAN) | `br0` `192.168.1.1/24` over `eth1` cp, `eth2` w1, `eth3` reg | a switch with an address; no routing protocol |
| `cp` | k3s server | `eth1` `192.168.1.10/24` (moved onto the bridge `breth1` by OVN-Kubernetes) | pods from `10.42.0.0/16`, a `/24` per node; `kubectl`, `helm`, `ovn-exec` |
| `w1` | k3s agent | `eth1` `192.168.1.11/24` (moved onto `breth1`) | pods from the same range |
| `reg` | lab registry | `eth1` `192.168.1.5/24` | OVN-Kubernetes's image and its Helm chart |

Every Internet Protocol (IP) address above is fixed by the lab. Services use k3s's range `10.43.0.0/16`. Every link is a standard 1500-byte Ethernet. Your answers for Parts 3 and 5 go to `/root/answers/ovn` on cp, one `key=value` line each.

cp installs OVN-Kubernetes by itself when the lab starts: it pulls the chart from reg (`helm pull oci://192.168.1.5:5000/charts/ovn-kubernetes --version 1.4.0 --plain-http`) and installs it with one zone per node and the shared gateway on `eth1`. That takes a few minutes; `kubectl get nodes` shows both nodes `Ready` when it is done, and `/var/log/pyite-setup.log` on cp shows the steps.

## Concepts for this lab

### Open vSwitch, OVN and OVN-Kubernetes

**Open vSwitch (OVS)** is a software switch in the Linux kernel, programmed with OpenFlow rules: "a packet that matches this, do that". Rules are powerful but low level; nobody wants to write them by hand for a thousand pods.

**Open Virtual Network (OVN)** sits on top. You describe a *logical* network, made of switches, routers, load balancers and access control lists (ACLs), in a database, and OVN compiles it into OpenFlow rules on every machine that needs them (`ovn-architecture(7)`). The plain idea: you draw the network diagram, and OVN wires it.

OVN's aim is narrow by design: a light control plane for the switch, and not a general controller (the Introduction tells where it comes from). That shows in this lab. OVN has no idea what a pod or a Service is. It offers a small set of network objects, and something else, here OVN-Kubernetes, has to say what they should be.

**OVN-Kubernetes** is the Container Network Interface (CNI) plugin that draws that diagram from the objects in the Kubernetes application programming interface (API): a pod becomes a port on a logical switch, a Service becomes a load balancer, a NetworkPolicy becomes ACLs. It also replaces kube-proxy, so on this cluster no node has kube-proxy's iptables rules for Services.

### The databases and daemons, per node

OVN keeps two databases. The **northbound database** holds the logical network as OVN-Kubernetes wrote it: switches, ports, routers. The daemon **`ovn-northd`** turns it into **logical flows**, rules about logical ports, and writes them to the **southbound database**, which also lists every **chassis** (a machine that runs OVS) and how to tunnel to it. On each chassis, **`ovn-controller`** reads the southbound database and writes real OpenFlow rules into the local OVS (`ovn-architecture(7)`).

OVN-Kubernetes runs in **interconnect mode**: every node is a **zone** of its own, with its own northbound and southbound databases, `ovn-northd` and `ovn-controller` inside that node's `ovnkube-node` pod (OVN-Kubernetes, *Architecture*). A database problem then stays on one node. The zones meet on a **transit switch** that every node has a copy of. A small `ovnkube-control-plane` pod hands each node its pod subnet and its addresses on the join and transit subnets.

The project's architecture page gives its reasons for this design ([OVN-Kubernetes, Architecture](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/design/architecture.md)). A database that serves only its own node needs no replication protocol, so it can't split into halves that disagree. Each southbound database has one controller connected to it, however many nodes the cluster has.

Each node also processes mostly the objects that concern it, though some features, network policy among them, still need to know about pods elsewhere. And the traffic between a controller and its database never leaves the node. What you give up is one place to look, which Part 1 makes you feel.

| Pod (namespace `ovn-kubernetes`) | Container | What it does |
|---|---|---|
| `ovnkube-node-…` (one per node) | `nb-ovsdb` | the node's northbound database (`ovn-nbctl` reads it) |
| | `sb-ovsdb` | the node's southbound database (`ovn-sbctl`) |
| | `ovn-northd` | northbound to logical flows |
| | `ovnkube-controller` | Kubernetes objects to the northbound database; the CNI plugin; pod addresses |
| | `ovn-controller` | southbound to OpenFlow in the node's OVS |
| `ovs-node-…` (one per node) | `ovs-daemons` | Open vSwitch itself (`ovs-vsctl`) |
| `ovnkube-control-plane-…` | `ovnkube-cluster-manager` | node subnets, join and transit addresses |

On cp, `ovn-exec <node> <container> <command…>` runs a tool where it lives: it is `kubectl -n ovn-kubernetes exec` with that node's pod name filled in. `ovn-exec w1 nb-ovsdb ovn-nbctl show` reads w1's northbound database.

### Geneve

**Geneve** (Generic Network Virtualization Encapsulation, Request for Comments (RFC) 8926) carries a pod's whole Ethernet frame, media access control (MAC) addresses included, inside a User Datagram Protocol (UDP) packet between two nodes' addresses, to port 6081 (RFC 8926 §3.3). It has an 8-byte base header with a 24-bit Virtual Network Identifier (VNI), like VXLAN's, and room for **options**: typed, variable-length metadata (RFC 8926 §3.4, §3.5). OVN uses one option to tell the receiving node which logical port the packet came from and which it goes to (`ovn-architecture(7)`, *Tunnel Encapsulations*).

Why not VXLAN, which flannel uses? The OVN project answers with a count ([OVN frequently asked questions (FAQ)](https://docs.ovn.org/en/latest/faq/general.html)). OVN's processing has two halves: the ingress half runs where the packet starts, and the egress half runs on the machine it is sent to. The second half needs to know what the first one decided: the logical datapath, 24 bits, the port the packet came in by, 15 bits, and the port it goes out by, 16 bits.

That is 55 bits. GRE (Generic Routing Encapsulation) has room for 32, VXLAN for 24, and a Virtual LAN (VLAN) tag for 12. You could squeeze the numbers, for example by allowing fewer networks and ports, but the project judged that such compromises wouldn't suit every site. Geneve's options make the squeeze unnecessary.

## Part 1 — The logical network, one zone per node

**Why.** On flannel, a pod's network is a Linux bridge and some routes, and `ip route` tells you the story. On OVN-Kubernetes, `ip route` on a node shows almost nothing about pods: their network is a diagram in a database. To troubleshoot it, you first read the diagram.

**How.** `ovn-nbctl show` prints every logical switch and router in a northbound database, with their ports and addresses. In interconnect mode, each node's database holds that node's zone (OVN-Kubernetes, *Network Topology*):

- **Node switch** (named after the node, here `cp`): one port per pod on that node, plus `k8s-cp`, the **management port** that gives the node itself a leg into its pod network (the Linux interface `ovn-k8s-mp0`).
- **`ovn_cluster_router`**: routes between the node switch, the transit switch and the join switch.
- **`transit_switch`**: the switch every zone shares. A port of type `router` is this zone's own router port; a port of type `remote` stands for another zone's router, with its address.
- **`join`** and **`GR_cp`**, the gateway router: traffic that leaves the cluster goes through the join switch to the gateway router, which does Source Network Address Translation (SNAT) to the node's address.
- **`ext_cp`**: the external switch, whose `localnet` port is the OVS bridge `breth1` holding the node's real `eth1`. In shared gateway mode the node's IP address moves from `eth1` to `breth1` (OVN-Kubernetes, *Gateway Modes*).

```show
title: A pod starts, and its port appears in one zone
text: Step through what happens in cp's ovnkube-node pod when pod a is scheduled on cp.
simplifies: One pod on one node; the CNI call, the IP address annotation and the OVS port are one step each.
stage:
  nodes:
    api: {at: [80, 80], kind: server, label: "Kubernetes API"}
    ctl: {at: [340, 80], kind: host, label: "ovnkube-controller (cp)"}
    nb: {at: [600, 80], kind: host, label: "northbound DB (cp)"}
    northd: {at: [860, 80], kind: host, label: "ovn-northd (cp)"}
    sb: {at: [860, 300], kind: host, label: "southbound DB (cp)"}
    oc: {at: [600, 300], kind: host, label: "ovn-controller (cp)"}
    ovs: {at: [340, 300], kind: switch, label: "br-int (cp)"}
  links: [api-ctl, ctl-nb, nb-northd, northd-sb, sb-oc, oc-ovs, ctl-ovs]
simulate:
  - caption: "The scheduler puts pod a on cp. Only cp's ovnkube-controller acts on it: w1's zone never stores a port for a pod it doesn't host."
    send: [{from: api, to: ctl, label: "pod a on cp"}]
  - caption: "ovnkube-controller picks an address from cp's /24 and writes a logical switch port default_a, with its MAC and IP, on the switch cp in cp's northbound database."
    send: [{from: ctl, to: nb, label: "lsp default_a"}]
  - caption: "ovn-northd compiles the new port into logical flows in cp's southbound database."
    send: [{from: nb, to: northd, label: "change"}, {from: northd, to: sb, label: "logical flows"}]
  - caption: "The CNI plugin plugs the pod's veth into br-int; ovn-controller binds the port to this chassis and writes OpenFlow rules for it."
    send: [{from: ctl, to: ovs, label: "veth on br-int"}, {from: sb, to: oc, label: "flows for default_a"}, {from: oc, to: ovs, label: "OpenFlow"}]
```

**Predict.** Pod b will run on w1. In cp's `ovn-nbctl show`, will you find a port for pod b?

**Task 1.** Start two pods that just sleep: `a` on cp and `b` on w1. `spec.nodeName` puts a pod on a named node without asking the scheduler:

```bash on:cp
kubectl run a --image=busybox:1.36.1 --restart=Never --overrides='{"spec":{"nodeName":"cp"}}' -- sleep 86400
kubectl run b --image=busybox:1.36.1 --restart=Never --overrides='{"spec":{"nodeName":"w1"}}' -- sleep 86400
kubectl get pods -o wide
```

**Observe.** Read cp's zone, then the pod ports of each node's switch:

```bash on:cp
ovn-exec cp nb-ovsdb ovn-nbctl show
ovn-exec cp nb-ovsdb ovn-nbctl lsp-list cp
ovn-exec w1 nb-ovsdb ovn-nbctl lsp-list w1
```

From one run (cp's `ovn-nbctl show`, shortened: the gateway router `GR_cp` and the IPv6 link-local lines are left out; this run had already done Part 2, so `default_web-cp` is there too):

```text
switch 3663d738-503a-4ade-8dc6-81e3a5034601 (cp)
    port default_a
        addresses: ["0a:58:0a:2a:01:03 10.42.1.3"]
    port k8s-cp
        addresses: ["0a:58:0a:2a:01:02 10.42.1.2"]
    port stor-cp
        type: router
        router-port: rtos-cp
    port default_web-cp
        addresses: ["0a:58:0a:2a:01:04 10.42.1.4"]
switch 0f6c8589-052b-4718-9c00-43493722de9c (transit_switch)
    port tstor-w1
        type: remote
        addresses: ["0a:58:64:58:00:03 100.88.0.3/16"]
    port tstor-cp
        type: router
        router-port: rtots-cp
switch d419586a-ae5c-4f48-b057-24b208b3619b (join)
    port jtor-ovn_cluster_router
        type: router
        router-port: rtoj-ovn_cluster_router
    port jtor-GR_cp
        type: router
        router-port: rtoj-GR_cp
switch ed393147-1c80-457f-9f06-c419aa373d61 (ext_cp)
    port etor-GR_cp
        type: router
        addresses: ["aa:c1:ab:d5:f7:87"]
        router-port: rtoe-GR_cp
    port breth1_cp
        type: localnet
        addresses: ["unknown"]
router c2a0dbaf-8240-4042-9132-dc60197c0ef4 (ovn_cluster_router)
    port rtoj-ovn_cluster_router
        mac: "0a:58:64:40:00:01"
        networks: ["100.64.0.1/16"]
    port rtos-cp
        mac: "0a:58:0a:2a:01:01"
        networks: ["10.42.1.1/24"]
    port rtots-cp
        mac: "0a:58:64:58:00:02"
        networks: ["100.88.0.2/16"]
```

Then the two `lsp-list` lines, cp's switch and w1's (in this run Part 2's web pods are there too):

```text
28356896-d39f-4f99-8489-11aede003e23 (default_a)
38ca052a-be0d-41de-a2c1-d4fe006a48ac (default_web-cp)
3599a03c-d6b8-4c4d-8a90-ff34eadac992 (k8s-cp)
37eee2b3-096c-4dab-9b4c-a5ce8026a9e5 (stor-cp)
3d7920d9-466d-45e8-b226-2f8bfbe388fd (default_b)
d1f10534-211a-4dd4-b129-5603d74c8080 (default_web-w1)
e0ae7463-752d-4499-8eac-95388ebabf53 (k8s-w1)
4b782c36-2f7a-4917-b3e9-c5592f8458d2 (kube-system_coredns-b665f9f77-xsw7s)
a4505261-6c93-4b62-b9c6-c73090a05e6f (stor-w1)
```

**What happened.** Pod a is a port `default_a` (namespace, underscore, pod name) on the switch `cp`, with the MAC and IP its `eth0` has. Pod b is nowhere in cp's database: it is `default_b` on the switch `w1`, in w1's own database, next to CoreDNS's pod, which happens to run on w1.

All cp knows of w1 is one `remote` port on the transit switch, `tstor-w1`, at `100.88.0.3`, and later a route to w1's pod subnet through it. That is interconnect mode's trade: each database holds only its own node's objects, so it stays small and a failure stays local, but no single database shows you the whole cluster.

Notice what the picture is not: a list of devices. There is no process called the transit switch and no box called the cluster router. They are rows in a database, and they exist only as rules in the switch on each node. It is also why the usual ways of finding a fault, looking at an interface's counters or at a routing table, stop at the edge of the pod: past that point the network has to be asked through its database, or watched as real packets on a real port.

```quiz
question: "You run ovn-nbctl show in cp's nb-ovsdb container. Which of these will you not find there?"
choices:
  - text: "The logical switch port of a pod that runs on w1"
    correct: true
    why: "Each node is its own zone; w1's pods are ports in w1's northbound database. cp sees only w1's router port on the transit switch, as type remote."
  - text: "cp's management port k8s-cp"
    why: "The management port is a port on cp's own node switch."
  - text: "The transit switch"
    why: "Every zone has its copy of the transit switch; it is how the zones meet."
```

## Part 2 — A Service is a load balancer

**Why.** With kube-proxy, a ClusterIP Service is a chain of iptables or nftables rules on every node. OVN-Kubernetes has no kube-proxy. It still has to turn "send to `10.43.x.x:80`" into "send to one of these pods", and it does it inside OVN.

**How.** For each Service, `ovnkube-controller` writes an OVN **load balancer**: a virtual IP (VIP) and port mapped to a list of backend addresses and ports, taken from the Service's EndpointSlices. The load balancer is attached to the node switch and the gateway router (OVN-Kubernetes, *Network Topology*). OVN rewrites the destination statefully, so the backend it picks is kept for the rest of a Transmission Control Protocol (TCP) connection (`ovn-nb(5)`, *Load_Balancer*). `ovn-nbctl lb-list` lists them.

```show
title: A ClusterIP becomes a pod address on the client's own node
text: Step through a connection from pod a to the Service web.
simplifies: One TCP connection's first packet; the backend choice is shown, not the hash that makes it.
stage:
  nodes:
    a: {at: [80, 200], kind: host, label: "pod a (cp)"}
    sw: {at: [330, 200], kind: switch, label: "switch cp + LB web"}
    wcp: {at: [600, 80], kind: host, label: "web-cp :8080"}
    ww1: {at: [600, 320], kind: host, label: "web-w1 :8080"}
  links: [a-sw, sw-wcp, sw-ww1]
simulate:
  - caption: "Pod a sends to web's ClusterIP, port 80. Nothing in the network owns that address."
    send: [{from: a, to: sw, label: "dst ClusterIP:80"}]
  - caption: "The packet enters cp's node switch, where the load balancer for web is attached. It matches the VIP and picks a backend; connection tracking remembers the choice."
    ports: {a:sw: {text: "ct_lb_mark", tone: info}}
  - caption: "The destination is now a pod address and port 8080, here web-w1's. From here the packet is routed like any pod-to-pod packet; the reply is rewritten back to the ClusterIP."
    send: [{from: sw, to: ww1, label: "dst web-w1:8080"}]
```

**Task 2.** Run two web pods, one per node, serving the Hypertext Transfer Protocol (HTTP) on port 8080 with BusyBox's `httpd`, and a Service `web` on port 80 in front of them:

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: v1
kind: Pod
metadata: {name: web-cp, labels: {app: web}}
spec:
  nodeName: cp
  containers:
  - {name: httpd, image: "busybox:1.36.1", command: [httpd, -f, -p, "8080", -h, /etc]}
---
apiVersion: v1
kind: Pod
metadata: {name: web-w1, labels: {app: web}}
spec:
  nodeName: w1
  containers:
  - {name: httpd, image: "busybox:1.36.1", command: [httpd, -f, -p, "8080", -h, /etc]}
---
apiVersion: v1
kind: Service
metadata: {name: web}
spec:
  selector: {app: web}
  ports:
  - {port: 80, targetPort: 8080}
Y
kubectl get svc web
```

`httpd -f` stays in the foreground, `-p 8080` is the port, and `-h /etc` serves files from `/etc`, so `/hostname` returns the pod's name.

**Observe.** List the load balancers in cp's zone, and fetch from the Service:

```bash on:cp
ovn-exec cp nb-ovsdb ovn-nbctl lb-list
kubectl exec a -- wget -qO- http://web/hostname
```

From one run:

```text
NAME   TYPE        CLUSTER-IP    EXTERNAL-IP   PORT(S)   AGE
web    ClusterIP   10.43.74.34   <none>        80/TCP    5m4s
UUID                                    LB                  PROTO      VIP                IPs
e014c301-5ada-45df-a4eb-390c8935cf52    Service_default/    tcp        10.43.74.34:80     10.42.0.5:8080,10.42.1.4:8080
9ecf8d5c-3db9-41f0-9cad-f545aaebe368    Service_default/    tcp        10.43.0.1:443      192.168.1.10:6443
7a67f574-1609-4b10-bd23-7df184a968aa    Service_default/    tcp        10.43.0.1:443      169.254.0.2:6443
b03195ce-a611-4396-931d-79af6761d2d1    Service_kube-sys    udp        10.43.0.10:53      10.42.0.3:53
ece7b4e0-a54b-4902-8349-ddd628556f52    Service_kube-sys    tcp        10.43.0.10:53      10.42.0.3:53
                                                            tcp        10.43.0.10:9153    10.42.0.3:9153
```

Four fetches in a row (`for i in 1 2 3 4; do kubectl exec a -- wget -qO- http://web/hostname; done`) reached both pods:

```text
web-cp
web-cp
web-w1
web-w1
```

The load balancers' full names, with `ovn-exec cp nb-ovsdb ovn-nbctl --bare --columns=name,vips find Load_Balancer`:

```text
Service_default/kubernetes_TCP_node_switch_cp
10.43.0.1:443=192.168.1.10:6443

Service_default/kubernetes_TCP_node_router_cp
10.43.0.1:443=169.254.0.2:6443

Service_kube-system/kube-dns_TCP_cluster
10.43.0.10:53=10.42.0.3:53 10.43.0.10:9153=10.42.0.3:9153

Service_default/web_TCP_cluster
10.43.74.34:80=10.42.0.5:8080,10.42.1.4:8080

Service_kube-system/kube-dns_UDP_cluster
10.43.0.10:53=10.42.0.3:53
```

**What happened.** Every Service is a row: `kubernetes` (`10.43.0.1:443`, the API server) and `kube-dns` (`10.43.0.10`, port 53 over UDP and TCP), and now `web`: its ClusterIP `10.43.74.34:80` mapped to the two pods' addresses on port 8080, the same two the Service's EndpointSlice lists. The four fetches went to both.

The `LB` column is the load balancer's name, cut to 16 characters. No iptables rule did this (`iptables-save | grep -c KUBE-SVC` on cp prints `0`; there is no kube-proxy): the address rewrite happens in OVS, in the same pass that switches and routes the packet, on the node where the client runs.

The design pays off in what you don't have to keep in step. On a kube-proxy cluster, the plugin that routes pods and the program that translates Services are separate, and each writes its own rules into the kernel. Here one compiler produces both, so a packet's translation, policy and routing are decided from the same database.

The cost is on the other side: a tool that reads iptables tells you nothing about a pod's path to a Service. The question "is this Service translated on this node?" is the same as before, but the answer is now in the node's northbound database, and a Service that is right there and still fails has to be followed into the flows.

```quiz
question: "A Service gets a third ready pod. What changes on cp?"
choices:
  - text: "ovnkube-controller adds a third backend to the Service's OVN load balancer in cp's northbound database"
    correct: true
    why: "The load balancer's backends follow the Service's EndpointSlices; ovn-northd and ovn-controller turn the change into new flows."
  - text: "kube-proxy adds a rule to the KUBE-SERVICES chain"
    why: "This cluster runs no kube-proxy; OVN-Kubernetes implements Services itself."
  - text: "Nothing until the Service is deleted and created again"
    why: "The backends are kept up to date as endpoints come and go."
```

## Part 3 — Follow a packet with ovn-trace

**Why.** When a pod can't reach another, you want to know where in the logical network the packet goes wrong: the switch, the router, an ACL, the load balancer. Capturing on a dozen OVS ports is slow. OVN can tell you what it *would* do with a packet you describe.

**How.** `ovn-trace` reads the southbound database's logical flows and runs a packet you describe through them, stage by stage, printing what each stage does with it (`ovn-trace(8)`). You give it the datapath where the packet starts (the switch `cp`) and a match in OVN's expression language: the input port, the Ethernet and IP addresses, the time to live (TTL) and the protocol.

The default output, `--detailed`, names every table a packet passes; `--summary` and `--minimal` print less, down to the actions that change the packet and the ports it goes out of. The trace runs on one zone's database, so on cp it follows the packet until it leaves cp's zone.

Pod a's packet to b goes to its default gateway, `rtos-cp` on `ovn_cluster_router` (`10.42.1.1`), so its destination MAC is that port's MAC.

```show
title: From pod a to pod b, through cp's zone
text: Step through the datapaths a ping from a to b crosses before it leaves cp.
simplifies: The stages that only check or mark a packet (port security, ACLs, conntrack) are left out.
stage:
  nodes:
    a: {at: [60, 200], kind: host, label: "pod a 10.42.1.3"}
    sw: {at: [260, 200], kind: switch, label: "switch cp"}
    cr: {at: [480, 200], kind: router, label: "ovn_cluster_router"}
    ts: {at: [700, 200], kind: switch, label: "transit_switch"}
    w1: {at: [920, 200], kind: host, label: "chassis w1"}
  links: [a-sw, sw-cr, cr-ts, ts-w1]
simulate:
  - caption: "The packet enters the switch cp at port default_a. Its destination MAC is the router's, so the switch sends it to the port stor-cp, which is patched to the router port rtos-cp."
    send: [{from: a, to: sw, label: "dst 10.42.0.4"}, {from: sw, to: cr, label: "to rtos-cp"}]
  - caption: "ovn_cluster_router looks up 10.42.0.4: the route 10.42.0.0/24 via 100.88.0.3 matches. It lowers the TTL, sets the new MACs and the outport rtots-cp, its port on the transit switch."
    ports: {sw:cr: {text: "ip.ttl--", tone: info}}
    send: [{from: cr, to: ts, label: "via 100.88.0.3"}]
  - caption: "On the transit switch the destination is the remote port tstor-w1, bound to chassis w1. The packet leaves cp in a Geneve tunnel to w1's address."
    send: [{from: ts, to: w1, label: "Geneve to 192.168.1.11"}]
```

**Predict.** w1's pod subnet is `10.42.0.0/24`. Which router port and which next hop do you expect the trace to show where the packet leaves cp's router?

**Task 3.** Trace a ping from pod a to pod b on cp's zone, read the routes of `ovn_cluster_router`, and write two answers to `/root/answers/ovn`: `router_out=<the router port the packet leaves ovn_cluster_router by>` and `next_hop=<the route's next hop>`.

```bash on:cp
a=$(kubectl get pod a -o jsonpath='{.status.podIP}'); b=$(kubectl get pod b -o jsonpath='{.status.podIP}')
m=$(kubectl exec a -- cat /sys/class/net/eth0/address)
gw=$(ovn-exec cp nb-ovsdb ovn-nbctl get logical_router_port rtos-cp mac | tr -d '"')
ovn-exec cp nb-ovsdb ovn-trace --minimal cp "inport==\"default_a\" && eth.src==$m && eth.dst==$gw && ip4.src==$a && ip4.dst==$b && ip.ttl==64 && icmp4.type==8"
ovn-exec cp nb-ovsdb ovn-nbctl lr-route-list ovn_cluster_router
```

The match names the input port, pod a's MAC and the router's MAC, both IP addresses, a TTL of 64 and an Internet Control Message Protocol (ICMP) echo request (`icmp4.type==8`).

**Observe.** From one run, the trace, and the router's routes:

```text
# icmp,reg14=0x4,vlan_tci=0x0000,dl_src=0a:58:0a:2a:01:03,dl_dst=0a:58:0a:2a:01:01,nw_src=10.42.1.3,nw_dst=10.42.0.4,nw_tos=0,nw_ecn=0,nw_ttl=64,nw_frag=no,icmp_type=8,icmp_code=0
ct_lb_mark /* default (use --ct to customize) */ {
    ip.ttl--;
    eth.src = 0a:58:64:58:00:02;
    eth.dst = 0a:58:64:58:00:03;
    output("tstor-w1");
};
```

```text
IPv4 Routes
Route Table <main>:
               100.64.0.2                100.64.0.2 dst-ip
               100.64.0.3                100.88.0.3 dst-ip
             10.42.0.0/24                100.88.0.3 dst-ip
             10.42.1.0/24                100.64.0.2 src-ip
             10.42.0.0/16                100.64.0.2 src-ip
```

`--minimal` hides where each step happened. Run the same trace with `--summary` in place of `--minimal` to see the datapaths and ports (from the same run):

```text
ingress(dp="cp", inport="default_a") {
    ct_lb_mark;
    ct_lb_mark /* default (use --ct to customize) */ {
        outport = "stor-cp";
        output;
        egress(dp="cp", inport="default_a", outport="stor-cp") {
            output;
            /* output to "stor-cp", type "patch" */;
            ingress(dp="ovn_cluster_router", inport="rtos-cp") {
                xreg0[0..47] = 0a:58:0a:2a:01:01;
                mac_cache_use;
                ip.ttl--;
                eth.src = 0a:58:64:58:00:02;
                outport = "rtots-cp";
                flags.loopback = 1;
                eth.dst = 0a:58:64:58:00:03;
                flags.network_id = 0;
                output;
                egress(dp="ovn_cluster_router", inport="rtos-cp", outport="rtots-cp") {
                    output;
                    /* output to "rtots-cp", type "patch" */;
                    ingress(dp="transit_switch", inport="tstor-cp") {
                        outport = "tstor-w1";
                        output;
                        egress(dp="transit_switch", inport="tstor-cp", outport="tstor-w1") {
                            output;
                            /* output to "tstor-w1", type "remote" */;
                        };
                    };
                };
            };
        };
    };
};
```

**What happened.** The router decided everything on cp: the route `10.42.0.0/24` via `100.88.0.3` (w1's router on the transit switch) matched, so it set the outport `rtots-cp`, the source MAC of that port and the destination MAC of w1's router port, `0a:58:64:58:00:03`, the MAC of the remote port `tstor-w1` in Part 1.

The `src-ip` routes catch traffic from this node's pods to anything else and send it to the gateway router `GR_cp` (`100.64.0.2`) on the join switch, the way out of the cluster.

What cp's router chose is the way to w1's router, not pod b's own port, so one routing step is still ahead of the packet, in w1's zone. Part 5's ping shows it: the reply starts with a TTL of 64 and arrives with 62, one less for each of the two routers.

<details class="deeper"><summary>Going deeper: what a trace can't tell you</summary>

A trace is a calculation, not a test. The manual says that the tool simulates only the logical network and none of the physical parts beneath it, so it gives the same result whether or not the machines are running and reachable ([ovn-trace(8)](https://www.ovn.org/support/dist-docs/ovn-trace.8.html)). A blocked tunnel port or a link with a smaller MTU leaves the trace as clean as before.

It also has to guess at memory. Connection tracking depends on packets that came earlier, and the tool has none, so it assumes a state unless you give it one; the comment beside the load-balancer step in the output above is the tool telling you so. A policy that treats replies differently from new connections may therefore look different in a trace than on the wire.

So the two instruments divide the work. If the trace drops the packet, the fault is in the logical network, and you have the stage. If the trace delivers it and the pod still doesn't get it, a capture on the real interfaces is the next step.

</details>

```quiz
question: "ovn-trace on cp stops where the packet reaches the remote port tstor-w1. Why doesn't it show pod b's switch?"
choices:
  - text: "w1's switch and pod b's port are in w1's zone, whose logical flows are in w1's southbound database"
    correct: true
    why: "ovn-trace runs one database's logical flows; run it again in w1's nb-ovsdb container to follow the packet from tstor-w1 to pod b."
  - text: "Because ICMP is dropped on the transit switch"
    why: "The ping works; the trace simply has no flows for the other zone."
  - text: "Because ovn-trace follows only the first datapath"
    why: "It crossed three datapaths on cp: the switch cp, ovn_cluster_router and the transit switch."
```

## Part 4 — Chassis, tunnels and Geneve on the wire

**Why.** A logical network is a picture; the packet still has to cross a real cable. The southbound database says how: which chassis exist, and how to reach each one.

**How.** `ovn-sbctl show` lists each chassis with its **encapsulation**, the tunnel type and the address other chassis send to, and the ports bound to it. `ovs-vsctl show` shows OVS's side: the integration bridge `br-int` holds the pods' veths, the management port `ovn-k8s-mp0` and one Geneve port per remote chassis; `breth1` holds the node's `eth1`.

In the tunnel, OVN puts the **datapath's tunnel key** (which logical switch or router the packet is in) in the 24-bit VNI, and the logical ingress and egress ports in an option of class `0x0102`, type `0x80`, whose 32 bits are 1 reserved bit, a 15-bit ingress port key and a 16-bit egress port key (`ovn-architecture(7)`, *Tunnel Encapsulations*).

```bash on:cp
ovn-exec cp sb-ovsdb ovn-sbctl show
ovn-exec cp ovs-daemons ovs-vsctl show
```

From one run, the southbound database, and cp's two bridges:

```text
Chassis "2bafcdd5-eb92-4d4b-9449-30d9530119ab"
    hostname: w1
    Encap geneve
        ip: "192.168.1.11"
        options: {csum="true"}
    Port_Binding tstor-w1
Chassis "dc7c0bd9-ffa5-4db4-8af7-014f7f757ec2"
    hostname: cp
    Encap geneve
        ip: "192.168.1.10"
        options: {csum="true"}
    Port_Binding default_a
    Port_Binding etor-GR_cp
    Port_Binding cr-rtos-cp
    Port_Binding rtoe-GR_cp
    Port_Binding jtor-GR_cp
    Port_Binding default_web-cp
    Port_Binding rtoj-GR_cp
    Port_Binding cr-stor-cp
    Port_Binding k8s-cp
```

```text
    Bridge breth1
        fail_mode: standalone
        Port breth1
            Interface breth1
                type: internal
        Port patch-breth1_cp-to-br-int
            Interface patch-breth1_cp-to-br-int
                type: patch
                options: {peer=patch-br-int-to-breth1_cp}
        Port eth1
            Interface eth1
    Bridge br-int
        fail_mode: secure
        datapath_type: system
        Port ovn-2bafcd-0
            Interface ovn-2bafcd-0
                type: geneve
                options: {csum="true", key=flow, local_ip="192.168.1.10", remote_ip="192.168.1.11"}
        Port patch-br-int-to-breth1_cp
            Interface patch-br-int-to-breth1_cp
                type: patch
                options: {peer=patch-breth1_cp-to-br-int}
        Port c132d262695a4c5
            Interface c132d262695a4c5
        Port ovn-k8s-mp0
            Interface ovn-k8s-mp0
                type: internal
        Port b2788de08241925
            Interface b2788de08241925
        Port br-int
            Interface br-int
                type: internal
    ovs_version: "3.7.1"
```

w1 is a chassis reached by Geneve at `192.168.1.11`, and the transit switch's port `tstor-w1` is bound to it: that is how cp knows where to send a packet whose egress port is `tstor-w1`. The OVS port `ovn-2bafcd-0` (named after the start of w1's chassis ID, `2bafcdd5…`) is the tunnel to it; `key=flow` means the VNI isn't fixed on the port: the OpenFlow rules set it per packet (`ovs-vswitchd.conf.db(5)`, the tunnel `key` option).

```show
title: One Geneve packet from cp to w1
text: Step through the headers around pod a's ping as it leaves cp's eth1.
simplifies: One ICMP echo request; the outer Ethernet header that eth1 adds is left out.
stage:
  nodes:
    cp: {at: [120, 200], kind: host, label: "cp 192.168.1.10"}
    leaf1: {at: [480, 200], kind: switch, label: "leaf1 br0"}
    w1: {at: [840, 200], kind: host, label: "w1 192.168.1.11"}
  links: [cp-leaf1, leaf1-w1]
simulate:
  - caption: "OVS on cp takes pod a's frame as the router rewrote it: inner Ethernet header (14 bytes), IP 10.42.1.3 to 10.42.0.4, ICMP echo request."
  - caption: "It adds a Geneve header with the transit switch's tunnel key as VNI, and OVN's option with the ingress and egress port keys: 8 + 8 bytes."
  - caption: "Then UDP to port 6081 (8 bytes) and an outer IP header from cp to w1 (20 bytes). leaf1 switches it like any other packet between two hosts."
    send:
      - path: [cp, leaf1, w1]
        label: "UDP 6081 · Geneve"
        pdu: {proto: "Geneve (UDP 6081)", Outer src: 192.168.1.10, Outer dst: 192.168.1.11, VNI: transit switch key, Option: "class 0x0102 type 0x80", Inner: "10.42.1.3 > 10.42.0.4"}
```

**Task 4.** Capture pod a's ping to b where it leaves cp, on `eth1`, into `/root/geneve.pcap`, and read it back:

```bash on:cp
b=$(kubectl get pod b -o jsonpath='{.status.podIP}')
timeout 20 tcpdump -ni eth1 -c 4 -w /root/geneve.pcap udp port 6081 &
sleep 2
kubectl exec a -- ping -c 2 -W 2 $b
wait
tcpdump -nvvr /root/geneve.pcap
```

`-c 4` stops after two requests and two replies, `-w` writes a file, and the filter `udp port 6081` keeps only Geneve; `-vv` decodes Geneve's header and options.

**Observe.** From one run (the first request and reply):

```text
reading from file /root/geneve.pcap, link-type EN10MB (Ethernet), snapshot length 262144
07:01:01.215595 IP (tos 0x0, ttl 64, id 47751, offset 0, flags [DF], proto UDP (17), length 142)
    192.168.1.10.7891 > 192.168.1.11.6081: [udp sum ok] Geneve, Flags [C], vni 0xff0003, options [class Open Virtual Networking (OVN) (0x102) type 0x80(C) len 8 data 00020003]
	IP (tos 0x0, ttl 63, id 64933, offset 0, flags [DF], proto ICMP (1), length 84)
    10.42.1.3 > 10.42.0.4: ICMP echo request, id 8, seq 0, length 64
07:01:01.222264 IP (tos 0x0, ttl 64, id 57161, offset 0, flags [DF], proto UDP (17), length 142)
    192.168.1.11.7891 > 192.168.1.10.6081: [udp sum ok] Geneve, Flags [C], vni 0xff0003, options [class Open Virtual Networking (OVN) (0x102) type 0x80(C) len 8 data 00030002]
	IP (tos 0x0, ttl 63, id 5314, offset 0, flags [none], proto ICMP (1), length 84)
    10.42.0.4 > 10.42.1.3: ICMP echo reply, id 8, seq 0, length 64
```

To check what the VNI and the option's numbers point at, list the southbound database's datapaths and port bindings with their tunnel keys:

```bash on:cp
ovn-exec cp sb-ovsdb ovn-sbctl --format=csv --columns=tunnel_key,external_ids list Datapath_Binding
ovn-exec cp sb-ovsdb ovn-sbctl --format=csv --columns=logical_port,tunnel_key,type list Port_Binding
```

From the same run (the datapaths cut to their names, and the transit switch's ports):

```text
tunnel_key,external_ids
3,"{logical-switch=""3663d738-503a-4ade-8dc6-81e3a5034601"", name=cp}"
4,"{logical-switch=""ed393147-1c80-457f-9f06-c419aa373d61"", name=ext_cp}"
16711683,"{interconn-ts=transit_switch, logical-switch=""0f6c8589-052b-4718-9c00-43493722de9c"", name=transit_switch}"
2,"{logical-switch=""d419586a-ae5c-4f48-b057-24b208b3619b"", name=join}"
```

```text
tstor-cp,2,patch
tstor-w1,3,remote
```

**What happened.** The outer packet is node to node, `192.168.1.10` to `192.168.1.11`, UDP to 6081. The inner packet is pod to pod with TTL 63: the logical router on cp already lowered it, as the trace said.

The VNI `0xff0003` is 16711683, the tunnel key of `transit_switch` in the `Datapath_Binding` list: the datapath the packet is in when it leaves cp. The option's data `0002 0003` is ingress port key 2 and egress port key 3, which the `Port_Binding` list gives as `tstor-cp` and `tstor-w1`, the transit switch's ports for cp's and w1's routers; the reply carries them the other way round, `0003 0002`.

The `(C)` after the type is the type's top bit: the option is critical, so a receiver that doesn't understand it must drop the packet, and `Flags [C]` in the base header says such an option is present (RFC 8926 §3.4, §3.5).

The ports in the option deserve a second look, because they explain what the tunnel means here. They are not pods. In interconnect mode the zones share only the transit switch, so the ports both sides can name are that switch's own, one per node, and the packet crosses from the one for cp to the one for w1. Which pod it is for stays a matter between the inner address and w1's zone. The format of the option is OVN's in every deployment; what its numbers can say depends on how much the two ends have in common.

```quiz
question: "What does the VNI tell w1 about a Geneve packet from cp?"
choices:
  - text: "Which logical datapath the packet is in, here the transit switch"
    correct: true
    why: "OVN puts the datapath's tunnel key in the VNI; the logical ports go in the option."
  - text: "Which pod sent it"
    why: "The ingress port is in OVN's option, not the VNI; the VNI is the same for every pod on the path."
  - text: "Which Kubernetes namespace the pods are in"
    why: "OVN knows nothing of namespaces in the tunnel; the VNI is a datapath key."
```

## Part 5 — What the tunnel costs: the MTU, against flannel's VXLAN

**Why.** Every Geneve packet carries extra headers inside the link's 1500 bytes, so a pod's packets must be smaller than the link's. If they aren't, large packets are dropped or split, and small ones work: the hardest kind of fault to see.

**How.** OVN-Kubernetes gives every pod the MTU it is configured with; its Helm chart's default, and this lab's, is 1400 (the chart's `values-single-node-zone.yaml`). OpenShift documents the same rule: the cluster network MTU is the hardware MTU less 100 (OpenShift, *About the OVN-Kubernetes network plugin*).

A ping's IP packet is its payload (`-s`) plus 8 bytes of ICMP header and 20 of IP header. `ping -M do` sets the Don't Fragment (DF) bit and refuses to fragment. BusyBox's `ping` in the pods has no `-M`, so run the node's own ping inside pod a's network namespace: `podns a` prints that namespace, and `nsenter --net=` enters it.

```show
title: Where the 58 bytes go
text: Step through the headers on one 1400-byte pod packet as it leaves cp's eth1.
simplifies: One packet, header sizes only; the outer Ethernet header eth1 adds doesn't count against the MTU and is left out.
tables:
  "One packet on cp's eth1":
    columns: [header, bytes]
    rows:
      - [pod packet (IP + ICMP + 1372 payload), 1400]
simulate:
  - caption: "The pod's packet is 1400 bytes: 20 of IP, 8 of ICMP and 1372 of payload, exactly pod a's MTU."
  - caption: "OVS puts the pod's own Ethernet header (14) in front of it, then OVN's option (8) and the Geneve base header (8)."
    tables: {"One packet on cp's eth1": {set: [[inner Ethernet, 14], [OVN option, 8], [Geneve, 8]]}}
  - caption: "Then UDP to port 6081 (8) and the outer IP header from cp to w1 (20): 1400 + 58 = 1458 bytes, 42 under eth1's 1500. VXLAN's 50 would make it 1450."
    tables: {"One packet on cp's eth1": {set: [[UDP, 8], [outer IP, 20]]}}
```

**Predict.** The largest payload that fits a 1400-byte packet is 1372 bytes. What happens to 1373 with DF set: does it leave the pod?

**Task 5.** Read pod a's MTU, send the largest ping that fits with DF set and one byte more, then write three answers to `/root/answers/ovn`: `pod_mtu=`, `max_df_payload=` (the largest `-s` that crosses) and `geneve_bytes=` (from Part 4's capture: the outer IP packet's length less the inner IP packet's).

```bash on:cp
b=$(kubectl get pod b -o jsonpath='{.status.podIP}')
kubectl exec a -- cat /sys/class/net/eth0/mtu
nsenter --net=$(podns a) ping -M do -s 1372 -c 1 -W 2 $b
nsenter --net=$(podns a) ping -M do -s 1373 -c 1 -W 2 $b
```

**Observe.** From one run:

```text
1400
PING 10.42.0.4 (10.42.0.4) 1372(1400) bytes of data.
1380 bytes from 10.42.0.4: icmp_seq=1 ttl=62 time=5.23 ms

--- 10.42.0.4 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 5.231/5.231/5.231/0.000 ms
ping: local error: message too long, mtu=1400
PING 10.42.0.4 (10.42.0.4) 1373(1401) bytes of data.

--- 10.42.0.4 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
[exit 1]
```

**What happened.** Part 4's capture says it all: the outer IP packet is 142 bytes for an 84-byte inner one, 58 bytes of tunnel: outer IP 20, UDP 8, Geneve 8, OVN's option 8 and the pod's own Ethernet header 14. A 1400-byte pod packet becomes a 1458-byte packet on eth1, well inside 1500, and the 1372-byte ping crossed.

The 1373-byte one never left pod a: the kernel refused it at once (`message too long, mtu=1400`), because DF forbids splitting it and it is larger than `eth0`'s MTU. The 100 bytes OpenShift sets aside leave room for longer options and an IPv6 underlay (40 bytes of outer IP instead of 20).

Forty-two bytes of every full-size packet are left unused here, and that is the safer side to err on. An MTU that is too small costs a little capacity on every large packet and breaks nothing. One that is too large passes every small test and then stops large transfers. If you want the bytes back, another way is to raise the MTU of the network under the nodes, so that the fixed cost of the tunnel becomes a small share of a larger packet.

| | flannel VXLAN (`cni-flannel-backends-vxlan`) | OVN-Kubernetes Geneve (this lab) |
|---|---|---|
| UDP port | 8472, the Linux kernel's default (flannel's documentation) | 6081 (RFC 8926) |
| VNI | 1 for every packet | the datapath's tunnel key, per packet |
| Metadata | none: 8 fixed bytes | OVN's option: ingress and egress logical port |
| Bytes per packet | 50 | 58 here |
| Pod MTU on a 1500 link | 1450 | 1400 (set, with room to spare) |
| Who decides where it goes | the receiving node routes the inner packet again | both nodes: the sender's logical router picks the transit switch's port for w1, and w1's router then finds the pod |

The option is what the extra 8 bytes buy: w1 learns from it which logical port the packet came in by and which it goes out by, here the transit switch's ports for the two routers, and doesn't have to work them out from addresses. Then w1's own router takes over and finds pod b.

```quiz
question: "On a 1500-byte network, a pod on this cluster sends a 1400-byte packet to a pod on another node. How long is the outer IP packet on the link?"
choices:
  - text: "1458 bytes: 1400 plus 58 of outer IP, UDP, Geneve, OVN's option and the inner Ethernet header"
    correct: true
    why: "20 + 8 + 8 + 8 + 14 = 58, the difference you read in the capture (142 − 84)."
  - text: "1500 bytes, because the pod MTU is chosen to fill the link exactly"
    why: "1400 leaves 42 bytes unused here; the 100-byte rule leaves room for more options or IPv6."
  - text: "1450 bytes, as on flannel's VXLAN"
    why: "VXLAN has no options and costs 50; Geneve with OVN's option costs 58."
```

## Implementation notes

- This lab runs upstream OVN-Kubernetes 1.4 on k3s, not OpenShift. The logical topology, the databases and the tunnel are the same design; OpenShift's bridge is named `br-ex` where this lab's is `breth1` (shared gateway mode names it after the interface it takes over), and OpenShift installs and configures the plugin through its Cluster Network Operator instead of Helm.
- The lab's nodes are containers, so cp and w1 load the kernel module `openvswitch` by asking the kernel for its generic netlink family, make `/run/netns` a shared mount, and point OVN-Kubernetes's `iptables` at k3s's own copy (`configs/cp.sh`). A real node does none of this.

## Summary

- You read OVN-Kubernetes from the inside: a pod's port in its node's database, a Service as a load balancer, a packet traced through the logical network, and the same packet in Geneve on the wire.
- OVN-Kubernetes writes the logical network, northd turns it into logical flows, and the controller on each node turns those into OpenFlow rules.
- Every node is a zone with its own databases. A pod's port exists only in its own node's zone, and the zones meet on the transit switch.
- A Service is a row that maps a virtual address to backends. The rewrite happens in OVS on the client's own node, with no kube-proxy.
- A trace calculates what the logical flows would do and stops at the edge of its zone. It can't see a blocked tunnel or a link that is too small; a capture can.
- The Geneve header names the transit switch, and OVN's option names the ports of the two routers on it. The receiving node's own router still finds the pod.
- The tunnel costs 58 bytes per packet here, against 50 for flannel's VXLAN. The pod MTU of 1400 leaves 42 bytes unused on a 1500-byte link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Northbound database | The logical network as OVN-Kubernetes wrote it | The databases and daemons, per node |
| Southbound database | The logical flows, and every chassis with how to tunnel to it | The databases and daemons, per node |
| Logical flow | A rule about logical ports, made from the northbound database | The databases and daemons, per node |
| Chassis | A machine that runs Open vSwitch | The databases and daemons, per node |
| Zone | One node with databases and daemons of its own | The databases and daemons, per node |
| Transit switch | The logical switch every zone has a copy of, where the zones meet | Part 1 — The logical network, one zone per node |
| Management port | The port that gives the node itself a leg into its pod network | Part 1 — The logical network, one zone per node |
| Load balancer | A virtual IP and port mapped to a Service's backends | Part 2 — A Service is a load balancer |
| Tunnel key | The number that stands for a logical datapath or port in the tunnel | Part 4 — Chassis, tunnels and Geneve on the wire |
| Geneve option | Typed metadata in the tunnel header; OVN's holds the ingress and egress ports | Geneve |

## Verify

```console
$ labctl check k8sops-ovn-kubernetes
```

## Security lens

- The northbound database is the network: whoever can write to it can move a pod's port, add a route or remove an ACL. In this design it is a Unix socket inside the `ovnkube-node` pod, so `pods/exec` on the `ovn-kubernetes` namespace is as good as control of the node's network. Grant it as narrowly as cluster-admin.
- Geneve is not encrypted. Anyone on the node network who can capture UDP 6081 reads every pod's traffic, as you did in Part 4. OVN-Kubernetes can encrypt node-to-node traffic with IPsec (the chart's `ovn-ipsec` subchart, off here); where the node network isn't trusted, plan for it, and its MTU cost.
- The gateway router SNATs pod traffic that leaves the cluster to the node's address, so outside logs show nodes, not pods. Keep a record of which pod ran where, or use egress IPs, if you need to trace a connection back.

## Further consideration

1. Interconnect mode keeps each node's database small and failures local. What do you lose when you troubleshoot, and how would you collect `ovn-nbctl show` from every node of a 200-node cluster at once?
2. The pod MTU is 1400 and the tunnel costs 58 here. When would you raise the pod MTU, and what must be true of every link between every pair of nodes first?
3. `ovn-trace` predicts what the logical flows do. What can it not see that a capture can, and in which order would you use the two?
4. The transit switch makes every node a hop on one shared switch. How does that compare with Calico or Cilium routing pod subnets with the Border Gateway Protocol (BGP), for a network team that wants to see pod routes in the fabric?

## Reference

- [ovn-architecture(7)](https://www.ovn.org/support/dist-docs/ovn-architecture.7.html): northbound and southbound databases, `ovn-northd`, `ovn-controller`, chassis and encapsulations, the logical network compiled into OpenFlow (Introduction); *Tunnel Encapsulations*: the datapath in the Geneve VNI, the option class `0x0102`, type `0x80`, and its 1 + 15 + 16-bit layout (Concepts, Part 4)
- [ovn-nb(5)](https://www.ovn.org/support/dist-docs/ovn-nb.5.html), *Load_Balancer*: VIPs and backends, the stateful rewrite (Part 2)
- [ovn-nbctl(8)](https://www.ovn.org/support/dist-docs/ovn-nbctl.8.html) and [ovn-sbctl(8)](https://www.ovn.org/support/dist-docs/ovn-sbctl.8.html): `show`, `lsp-list`, `lb-list`, `lr-route-list` (Parts 1–4)
- [ovn-trace(8)](https://www.ovn.org/support/dist-docs/ovn-trace.8.html): tracing a described packet through the logical flows, `--minimal` and `--summary` (Part 3)
- [OVN-Kubernetes, *Architecture*](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/design/architecture.md): interconnect mode, one zone per node, the containers of `ovnkube-node`, `ovs-node` and `ovnkube-control-plane` and what each does (Concepts)
- [OVN-Kubernetes, *Network Topology*](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/design/topology.md): node switch, cluster router, join switch, gateway router, external switch, transit switch; load balancers on the node switch and gateway router (Parts 1 and 2)
- [OVN-Kubernetes, *Gateway Modes*](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/design/gateway-modes.md): shared gateway mode, the node's interface on an OVS bridge, `ovn-k8s-mp0` (Part 1)
- OVN-Kubernetes v1.4.0's Helm chart, `helm/ovn-kubernetes/values-single-node-zone.yaml`: `mtu: 1400`, the join subnet `100.64.0.0/16`, the transit subnet `100.88.0.0/16`, encapsulation port 6081 (Scenario, Part 5)
- [ovs-vswitchd.conf.db(5)](https://www.openvswitch.org/support/dist-docs/ovs-vswitchd.conf.db.5.html), *Interface* tunnel options: `remote_ip`, `local_ip`, `key=flow`, `csum` (Part 4)
- [RFC 8926](https://www.rfc-editor.org/rfc/rfc8926.html): §3.3 UDP port 6081, §3.4 the 8-byte base header and 24-bit VNI, §3.5 options and the critical bit (Concepts, Parts 4 and 5)
- [OpenShift Container Platform 4 documentation, *About the OVN-Kubernetes network plugin*](https://docs.redhat.com/en/documentation/openshift_container_platform/): the cluster network MTU as the hardware MTU less 100 (Part 5)
- [flannel, *Backends*](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): VXLAN's VNI 1 and the kernel's default port 8472 (Part 5)
- [OVN, Bringing Native Virtual Networking to OVS](https://networkheresy.wordpress.com/2015/01/13/ovn-bringing-native-virtual-networking-to-ovs/), by Justin Pettit, Ben Pfaff, Chris Wright and Madhu Venugopal, Network Heresy, 13 January 2015: OVN's origin and its narrow aim (Introduction)
- [OVN FAQ, *Why does OVN use Geneve instead of VLANs or VXLAN (or GRE)?*](https://docs.ovn.org/en/latest/faq/general.html): the 55 bits of metadata and what other tunnels can carry (Concepts)
