# Leaving the cluster: masquerading and an egress gateway

## Introduction

**What this lab is about.** `cilium-primer` tells Cilium's story: an open-source network plugin for Kubernetes that writes its rules for a pod's identity and does its work in small extended Berkeley Packet Filter (eBPF) programs in the Linux kernel. `cilium-fabric-encryption` encrypted pod traffic between the nodes. This lab is about pod traffic that leaves the cluster.

**The problem.** Pod addresses mean nothing outside the cluster, so Cilium *masquerades* traffic that leaves it: it rewrites the source address to the node's own. That gives every pod on a node the same source address, and a pod a different one each time it moves to another node. A firewall that should let in one team's pods, and nobody else, has nothing to hold on to. Cilium's **egress gateway** sends chosen pods' traffic out through one node, with one fixed address.

**Where it came from.** Version 1.8 (June 2020) brought masquerading in eBPF to Cilium's default datapath, by Martynas Pumputis; it had first appeared in 1.5 for the IPvlan datapath ([Cilium 1.8 release post](https://cilium.io/blog/2020/06/22/cilium-18/)).

**The egress gateway.** It came with version 1.10, in May 2021; who built it is in `cilium-primer`, "Going deeper: the people behind the egress gateway".

**Where this lab fits.** This is the sixth of the seven labs of the `cilium-fabric` series, in the Cilium module, and it starts from `cilium-fabric-encryption` solved. Next, `cilium-fabric-datapath-options` compares the datapath's options in measured runs.

## Before you start

- `cilium-fabric-encryption`: this step starts from it solved. Pods are natively routed: their packets cross the fabric without a tunnel, and the leaves learn the pod ranges over the Border Gateway Protocol (BGP). WireGuard encrypts pod traffic between the nodes.
- `cilium-primer`, Part "Leaving the cluster", explains masquerading and the egress gateway in plain words.

This lab explains again everything it uses.

## Scenario

The billing team's pod `pay` must call a partner's ledger service at `192.168.20.100`, Transmission Control Protocol (TCP) port
8080, on the users' Local Area Network (LAN) behind leaf2. The partner's firewall accepts that port
from one source address only, `192.168.2.50`, which the network team reserved for billing on the
rack 2 LAN. Every other source is dropped. Nobody wants to tell the partner "allow our whole
cluster": that would let every pod in, whatever team it belongs to.

You find out what source address a pod's traffic has when it leaves the cluster, and capture it on
the fabric. Then you switch on Cilium's egress gateway, give w2 the reserved address, and write a
policy that sends billing's traffic to the partner out through w2 with that address, while every
other pod keeps leaving as its own node. A second capture and the partner's own log prove it.

| Piece | Where | What it does |
|---|---|---|
| pod `pay` | namespace `billing`, on w1 (`/root/k8s/billing.yaml`) | calls the partner with `wget` |
| pod `a` | namespace `default`, on w1 | another team's pod, for comparison |
| the partner's ledger service | `client`, `192.168.20.100:8080` | answers `ledger ok`; logs each request's source address to `/var/log/partner.log` |
| the partner's firewall | `client`, nftables table `inet partner` | accepts port 8080 from `192.168.2.50`, counts and drops the rest |
| the egress Internet Protocol (IP) address | `192.168.2.50`, on the rack 2 LAN | the address billing's traffic should leave with |

> **What's real here.** k3s, Cilium 1.20.6, nftables and FRR 10.4 are the real programs. Every node is a privileged container in PYITE's virtual machine, and the nodes share its Linux kernel. The partner is a small Python web server on `client`.

## Concepts for this lab

**Why pods are masqueraded.** Pod addresses (`10.42.0.0/16` here) exist inside the cluster and its
fabric: the leaves and the spine learned them over BGP. The world beyond doesn't know them, and a
reply to one would go nowhere. So Cilium *masquerades*: in its documentation's words, it rewrites
"the source IP address of all traffic that is leaving the cluster to the IPv4 address of the node",
and the node turns the reply's destination back into the pod's address.

It is a form of
Source Network Address Translation (SNAT), the same idea as a home router that puts all the family's
devices behind one public address.

**Why Cilium does it in eBPF.** Cilium could leave this to iptables, and still can. Its 1.8 release post says that masquerading in eBPF makes it possible to run a cluster with iptables completely disabled ([Cilium 1.8 release post](https://cilium.io/blog/2020/06/22/cilium-18/)). It matters for troubleshooting: with eBPF masquerading, the translation is done by Cilium's program rather than by iptables, so this lab reads Cilium's own table of translations, as shown below.

**What counts as leaving.** Cilium doesn't masquerade traffic to destinations inside
`ipv4NativeRoutingCIDR` (here `10.42.0.0/16`, the pod network), nor, with eBPF masquerading, to the
other nodes' own addresses. Everything else is masqueraded, on the devices that run Cilium's
masquerading program: here `eth1` (the values file's `devices: eth1`). `bpf.masquerade: true` makes
it an eBPF program instead of iptables rules; `cilium-dbg status` shows the result on its
`Masquerading:` line, and `cilium-dbg bpf nat list` the translations in use.

**What the outside sees.** Every pod on w1 leaves as `192.168.1.11`, every pod on w2 as
`192.168.2.12`, and a pod that is rescheduled changes its outside address with its node. A firewall
outside the cluster can't tell one team's pods from another's.

**Two worlds that identify things differently.** Inside the cluster, a workload is its labels. Outside, for a firewall, it is an address. The release post that introduced the egress gateway calls connecting the two a significant pain point: older systems have a fixed address that a firewall can recognize, while pods come and go and mostly appear as whichever node they sit on. That makes it hard to set boundaries, and hard to audit ([Cilium 1.10 release post](https://cilium.io/blog/2021/05/20/cilium-110/)).

**The egress gateway.** A `CiliumEgressGatewayPolicy` picks pods (by labels; a namespace by the
label `io.kubernetes.pod.namespace`) and destinations (`destinationCIDRs`), and names a gateway
node (`egressGateway.nodeSelector`) and the source address to use there (`egressGateway.egressIP`).
The agent on the pod's node sends matching traffic to the gateway node instead of masquerading it;
the gateway's agent translates the source to the egress IP and sends it out. The policy is
cluster-scoped: it has no namespace of its own.

**What it buys, and what it costs.** You get one address that stands for a set of labels, so the partner's rule stays valid however often the pods move. In return the traffic takes a detour through the gateway node. The documentation draws a line that is easy to miss: Cilium uses addresses that are already on the gateway, and putting them there, and making the network route to them, is the operator's job, because it differs from one environment to the next ([Cilium: egress gateway](https://docs.cilium.io/en/v1.20/network/egress-gateway/egress-gateway/)).

| Requirement, from Cilium's egress gateway page | In this cluster |
|---|---|
| `egressGateway.enabled: true`, then a restart of the agents **and** the operator | `/root/k8s/egress-values.yaml`; the agents restart on the ConfigMap change (`rollOutCiliumPods`), the operator by hand |
| eBPF masquerading (`bpf.masquerade: true`) and kube-proxy replacement (Cilium handling Services itself) | both in `/opt/pyite/cilium-values.yaml` since install |
| the egress IP already assigned to a network device on the gateway node | you add `192.168.2.50` to w2's `eth1`: Cilium uses it, it doesn't add it |
| identities kept in Kubernetes resources (`identityAllocationMode: crd`, the default), no ClusterMesh, no CiliumEndpointSlice | as installed |

Two more points from the same page: `egressIP` and `interface` can't both be set (a policy that
sets both is ignored), and a pod that has only just started can send its first packets before the
policy covers it, with its node's address.

**Why the first packets matter.** Cilium's documentation says there is a delay after a pod starts before the egress policy applies to it, and that traffic in that window may leave with the pod's or node's address and is not redirected through the gateway ([Cilium: egress gateway](https://docs.cilium.io/en/v1.20/network/egress-gateway/egress-gateway/)).

The effect, which follows from that and isn't documented as such, is that a pod that calls the partner the moment it starts may arrive from an address the partner's firewall doesn't allow. A job that fails right after each start and works on the second try fits that pattern, and a program that waits a little before its first call, or retries, would get past the gap.

**Stacking states.** As in the earlier steps, the `helm upgrade` lists every earlier state file in
order, plus this step's, so nothing turns back to the chart's default.

## Part 1 — What source address the fabric sees

**Why.** Before you change how traffic leaves, find out what it looks like today, from the side
that has to accept it.

```show
title: pay calls the partner, masqueraded
text: The request leaves w1 with w1's own address, and the partner's firewall drops it.
simulate:
  - caption: "pay, on w1, opens a connection to 192.168.20.100:8080. The destination is outside 10.42.0.0/16, so Cilium's program on w1's eth1 rewrites the source to 192.168.1.11."
    send:
      - {path: [w1, leaf1, spine1, leaf2, client], label: "SYN from 192.168.1.11", color: "#e8590c"}
    ports:
      w1:eth1: {text: "masquerade", tone: info}
  - caption: "The partner's firewall accepts port 8080 only from 192.168.2.50: it counts the packet and drops it. pay's wget times out."
    ports:
      client:eth1: {text: "drop", tone: bad}
```

**Predict.** Pod `a` is in another namespace but on the same node. What source address would the
partner see from it?

**Task 1.** Create pay, read w1's masquerading state, and capture pay's attempts on leaf2's port
toward the users' LAN.

```bash on:cp
cat /root/k8s/billing.yaml
kubectl apply -f /root/k8s/billing.yaml
kubectl -n billing wait --for=condition=Ready pod/pay --timeout=180s
kubectl -n billing get pod pay -o wide
kubectl get pod a -o wide
```

```bash on:w1
cilium-dbg status | grep -E '^(Masquerading|KubeProxyReplacement):'
```

Start the capture on leaf2 (`-i eth3` is its port to the users' LAN, `-w` writes the packets to a
file instead of printing them):

```bash on:leaf2
timeout 25 tcpdump -ni eth3 -w /root/egress-before.pcap 'tcp port 8080'
```

Within those 25 seconds, on cp, let pay try a few times (`-T 2` gives up after two seconds):

```bash on:cp
for i in 1 2 3; do kubectl -n billing exec pay -- wget -qO- -T 2 http://192.168.20.100:8080/; done
```

Then read the capture, the NAT table on w1 and the partner's counters:

```bash on:leaf2
tcpdump -nr /root/egress-before.pcap | head -6
```

```bash on:cp
kubectl -n billing exec pay -- wget -qO- -T 2 http://192.168.20.100:8080/
```

```bash on:w1
cilium-dbg bpf nat list | grep 192.168.20.100 | head -6
```

```bash on:client
nft list table inet partner
tail -n 4 /var/log/partner.log
```

`tail -n 4` prints the last four lines of the partner's request log.

For example, from one run:

```text
KubeProxyReplacement:    True   [eth1   192.168.1.11 fe80::a8c1:abff:fee1:9156 (Direct Routing)]
Masquerading:            BPF   [eth1]   10.42.0.0/16  [IPv4: Enabled, IPv6: Disabled]
```

```text
NAME   READY   STATUS    RESTARTS   AGE     IP            NODE   NOMINATED NODE   READINESS GATES
pay    1/1     Running   0          3m53s   10.42.1.214   w1     <none>           <none>
NAME   READY   STATUS    RESTARTS   AGE   IP           NODE   NOMINATED NODE   READINESS GATES
a      1/1     Running   0          44m   10.42.1.57   w1     <none>           <none>
```

```text
05:40:52.682402 IP 192.168.1.11.33014 > 192.168.20.100.8080: Flags [S], seq 1316882583, win 56190, options [mss 9365,sackOK,TS val 512473110 ecr 0,nop,wscale 7], length 0
05:40:53.698603 IP 192.168.1.11.33014 > 192.168.20.100.8080: Flags [S], seq 1316882583, win 56190, options [mss 9365,sackOK,TS val 512474127 ecr 0,nop,wscale 7], length 0
05:40:55.689202 IP 192.168.1.11.33022 > 192.168.20.100.8080: Flags [S], seq 1493124826, win 56190, options [mss 9365,sackOK,TS val 3257436145 ecr 0,nop,wscale 7], length 0
05:40:56.705822 IP 192.168.1.11.33022 > 192.168.20.100.8080: Flags [S], seq 1493124826, win 56190, options [mss 9365,sackOK,TS val 3257437162 ecr 0,nop,wscale 7], length 0
05:40:58.697879 IP 192.168.1.11.33030 > 192.168.20.100.8080: Flags [S], seq 2148273388, win 56190, options [mss 9365,sackOK,TS val 2370452970 ecr 0,nop,wscale 7], length 0
05:40:59.714271 IP 192.168.1.11.33030 > 192.168.20.100.8080: Flags [S], seq 2148273388, win 56190, options [mss 9365,sackOK,TS val 2370453987 ecr 0,nop,wscale 7], length 0
```

```text
wget: download timed out
command terminated with exit code 1
```

```text
TCP OUT 10.42.1.214:59158 -> 192.168.20.100:8080 XLATE_SRC 192.168.1.11:59158 Created=152sec ago NeedsCT=0
TCP IN 192.168.20.100:8080 -> 192.168.1.11:52488 XLATE_DST 10.42.1.214:52488 Created=181sec ago NeedsCT=0
TCP IN 192.168.20.100:8080 -> 192.168.1.11:51292 XLATE_DST 10.42.1.57:51292 Created=194sec ago NeedsCT=0
TCP IN 192.168.20.100:8080 -> 192.168.1.11:47052 XLATE_DST 10.42.1.214:47052 Created=26sec ago NeedsCT=0
TCP OUT 10.42.1.214:56456 -> 192.168.20.100:8080 XLATE_SRC 192.168.1.11:56456 Created=136sec ago NeedsCT=0
TCP IN 192.168.20.100:8080 -> 192.168.1.11:33030 XLATE_DST 10.42.1.214:33030 Created=279sec ago NeedsCT=0
```

```text
table inet partner {
	chain input {
		type filter hook input priority filter; policy accept;
		tcp dport 8080 ip saddr 192.168.2.50 counter packets 0 bytes 0 accept
		tcp dport 8080 counter packets 100 bytes 6000 drop
	}
}

Serving HTTP on 0.0.0.0 port 8080 (http://0.0.0.0:8080/) ...
```

### What happened

`Masquerading: BPF [eth1] 10.42.0.0/16` is the whole rule in one line: eBPF masquerading on eth1,
for every destination outside `10.42.0.0/16`. pay is `10.42.1.214` on w1, yet leaf2 saw its
attempts come from `192.168.1.11`, w1's own address, and no pod address at all.

Each attempt is a
synchronize segment (SYN, the first packet of a connection) sent twice, a second apart, with no answer: the partner's firewall dropped them, and its `drop`
counter holds them (the `accept` rule for `192.168.2.50` has 0). wget gave up after its two
seconds, and the partner's log has only its start line.

The NAT table on w1 holds both directions of each translation: `OUT` from pay's address and port to
the partner, `XLATE_SRC 192.168.1.11` with the same port, and `IN` for the answers' way back,
`XLATE_DST` pay's address. One `IN` entry is for `10.42.1.57`, pod a: masquerading applies to
every pod on the node, whatever its namespace.

```quiz
question: "pay on w1 connects to 192.168.20.100. Which source address does leaf2's capture show, and why?"
choices:
  - text: "192.168.1.11, w1's address: the destination is outside ipv4NativeRoutingCIDR, so Cilium masquerades it on w1's eth1"
    correct: true
    why: "Traffic leaving the cluster gets the node's address; only destinations inside 10.42.0.0/16 (and the nodes) keep the pod's."
  - text: "pay's own pod address, because the fabric knows the pod ranges over BGP"
    why: "The fabric knows them, but Cilium decides by destination: client is outside the native routing range, so the source is rewritten."
  - text: "192.168.2.50, the address the network team reserved"
    why: "Nothing uses that address yet; it isn't on any node."
```

## Part 2 — Switch the egress gateway on

**Why.** The egress gateway is off by default: its eBPF maps and the operator's part of the work
only exist once the release says so.

```show
title: One more state file
text: The upgrade, the agents' restart and the operator's.
simulate:
  - caption: "helm upgrade with every state so far plus egress-values.yaml: cilium-config gets enable-egress-gateway true, and the agents restart."
    ports:
      cp:eth1: {text: "helm upgrade", tone: info}
  - caption: "The operator restarts too, as the egress gateway page says. Each agent now has an egress map, still empty."
    ports:
      w1:eth1: {text: "egress map", tone: ok}
      w2:eth1: {text: "egress map", tone: ok}
```

**Predict.** Will pay reach the partner once the feature is on, before you write any policy?

**Task 2.** Upgrade the release with the egress gateway, restart the operator, and read the new
map on w1.

```bash on:cp
cat /root/k8s/egress-values.yaml
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml \
  -f /root/k8s/egress-values.yaml
kubectl -n kube-system rollout restart deploy/cilium-operator
kubectl -n kube-system rollout status ds/cilium --timeout=900s
kubectl -n kube-system rollout status deploy/cilium-operator --timeout=300s
kubectl get crd ciliumegressgatewaypolicies.cilium.io
kubectl -n kube-system get cm cilium-config -o jsonpath='{.data.enable-egress-gateway}{"\n"}'
```

`rollout restart` replaces a Deployment's pods with new ones; `-o jsonpath='{.data.enable-egress-gateway}'`
prints that one key of the ConfigMap.

```bash on:w1
cilium-dbg bpf egress list
```

For example, from one run, before the upgrade and after it:

```text
Cannot find egress gateway bpf maps
```

```text
true
10      	Sat Dec 26 05:37:32 2026	superseded	cilium-1.20.6	1.20.6     	Upgrade complete
11      	Sat Dec 26 05:39:53 2026	superseded	cilium-1.20.6	1.20.6     	Upgrade complete
12      	Sat Dec 26 05:46:56 2026	deployed  	cilium-1.20.6	1.20.6     	Upgrade complete
```

```text
ciliumegressgatewaypolicies.cilium.io        Cluster      v2(storage)            2026-12-26T05:47:33Z
ciliumnodes.cilium.io                        Cluster      v2(storage)            2026-12-26T04:56:16Z
```

```text
No entries found.
```

### What happened

Before the upgrade, w1's agent had no egress map at all: `Cannot find egress gateway bpf maps`.
After it, `cilium-config` says `true`, the release has a new revision, and the map exists, empty:
`No entries found.` The `kubectl get crd` line shows the resource type the policy needs,
`ciliumegressgatewaypolicies.cilium.io`; in the run shown, the restarted operator created it
(its log says `Creating CRD`), which is why Task 4 can't come before this. Until a policy selects
pay, its traffic is masqueraded as in Part 1: the feature on its own changes nothing.

```quiz
question: "Why does the egress gateway need the operator restarted as well as the agents?"
choices:
  - text: "Cilium's documentation says to roll out both after enabling it: the agents read the setting when they start, and so does the operator, which has its own part in the feature"
    correct: true
    why: "Both read cilium-config at startup. The page's enabling steps restart the DaemonSet and the operator's Deployment."
  - text: "The operator forwards the gateway traffic"
    why: "No traffic goes through the operator; the agents' eBPF programs carry it."
  - text: "Helm can't change the operator's configuration"
    why: "The operator reads the same ConfigMap; it just doesn't restart by itself when it changes."
```

## Part 3 — A fixed egress IP for namespace billing

**Why.** The partner trusts one address. You give that address to one node, and tell Cilium which
pods' traffic, to which destination, should leave through that node with that address.

```show
title: billing's traffic through the gateway
text: pay's request goes to w2 first, and leaves w2 as 192.168.2.50.
simulate:
  - caption: "w1's agent finds pay's address and 192.168.20.100 in its egress map: instead of masquerading, it sends the packet to the gateway, w2."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "pay → partner, to the gateway", color: "#1c7ed6"}
    ports:
      w1:eth1: {text: "to gateway w2", tone: info}
  - caption: "w2's agent translates the source to 192.168.2.50, an address on its own eth1, and sends the packet to client. The firewall accepts it."
    send:
      - {path: [w2, leaf2, client], label: "SYN from 192.168.2.50", color: "#2f9e44"}
    ports:
      w2:eth1: {text: "SNAT .2.50", tone: ok}
      client:eth1: {text: "accept", tone: ok}
  - caption: "Pod a, in namespace default, matches no policy: it still leaves w1 as 192.168.1.11 and is still dropped."
    send:
      - {path: [w1, leaf1, spine1, leaf2, client], label: "a: from 192.168.1.11", color: "#e03131"}
```

**Predict.** If you apply the policy before w2 has the address, what happens to pay's traffic?

**Task 3.** Give w2 the egress IP. `ip addr add` puts a second address on the device; `/24` is the
rack 2 LAN's prefix, so leaf2 reaches it like any host there.

```bash on:w2
ip addr add 192.168.2.50/24 dev eth1
ip -4 addr show dev eth1
```

**Task 4.** Apply the policy, read it in the agents' egress maps, and call the partner from pay and
from pod a. Leave the partner's firewall as it is.

```bash on:cp
cat /root/k8s/egress-policy.yaml
kubectl apply -f /root/k8s/egress-policy.yaml
kubectl get ciliumegressgatewaypolicies
kubectl -n billing get pod pay -o jsonpath='{.status.podIP}{"\n"}'
for i in 1 2; do kubectl -n billing exec pay -- wget -qO- -T 3 http://192.168.20.100:8080/; done
kubectl exec a -- wget -qO- -T 3 http://192.168.20.100:8080/; echo a-rc=$?
```

`echo a-rc=$?` prints the exit code of the command before it: 0 if a got the page, 1 if wget gave
up. wget's own error messages go to a different stream than the page, so they may print first.

```bash on:w1
cilium-dbg bpf egress list
```

```bash on:w2
cilium-dbg bpf egress list
```

For example, from one run:

```text
NAME                 AGE
billing-to-partner   3m18s
10.42.1.214
```

```text
wget: download timed out
command terminated with exit code 1
ledger ok
ledger ok
a-rc=1
```

```text
Source IP     Destination CIDR    Egress IP   Gateway IP     Egress Ifindex
10.42.1.214   192.168.20.100/32   0.0.0.0     192.168.2.12   0
```

```text
Source IP     Destination CIDR    Egress IP      Gateway IP     Egress Ifindex
10.42.1.214   192.168.20.100/32   192.168.2.50   192.168.2.12   0
```

To see the leg between w1 and w2, start a second pod in billing on w1 that calls the partner once
a second, and capture on spine1's link to leaf1 meanwhile (`-c 12` stops after 12 packets):

```bash on:cp
kubectl -n billing run leg --image=busybox:1.36.1 --restart=Never --overrides='{"spec":{"nodeName":"w1"}}' -- sh -c 'sleep 5; for i in $(seq 1 25); do wget -qO- -T 2 http://192.168.20.100:8080/ >/dev/null; sleep 1; done'
```

```bash on:spine1
timeout 12 tcpdump -ni eth1 -c 12 'udp port 51871 or tcp port 8080'
```

```bash on:w2
cilium-dbg bpf nat list | grep 192.168.20.100 | head -6
```

```bash on:w1
cilium-dbg bpf nat list | grep 192.168.20.100 | head -6
```

When you're done: `kubectl -n billing delete pod leg`.

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
05:58:28.119400 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 144
05:58:28.121275 IP 192.168.2.12.51871 > 192.168.1.11.51871: UDP, length 144
05:58:28.123080 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 144
05:58:28.126177 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 224
05:58:28.127516 IP 192.168.2.12.51871 > 192.168.1.11.51871: UDP, length 144
05:58:28.133988 IP 192.168.2.12.51871 > 192.168.1.11.51871: UDP, length 320
05:58:28.134272 IP 192.168.2.12.51871 > 192.168.1.11.51871: UDP, length 144
05:58:28.137591 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 144
05:58:28.138012 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 144
05:58:28.138999 IP 192.168.2.12.51871 > 192.168.1.11.51871: UDP, length 144
05:58:28.687134 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 112
05:58:28.687412 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 112
12 packets captured
47 packets received by filter
0 packets dropped by kernel
```

```text
TCP OUT 10.42.1.235:48272 -> 192.168.20.100:8080 XLATE_SRC 192.168.2.50:48272 Created=28sec ago NeedsCT=1
TCP OUT 10.42.1.235:48300 -> 192.168.20.100:8080 XLATE_SRC 192.168.2.50:48300 Created=24sec ago NeedsCT=1
TCP OUT 10.42.1.235:39740 -> 192.168.20.100:8080 XLATE_SRC 192.168.2.50:39740 Created=10sec ago NeedsCT=1
TCP OUT 10.42.1.235:48314 -> 192.168.20.100:8080 XLATE_SRC 192.168.2.50:48314 Created=21sec ago NeedsCT=1
TCP IN 192.168.20.100:8080 -> 192.168.2.50:56938 XLATE_DST 10.42.1.235:56938 Created=16sec ago NeedsCT=1
TCP IN 192.168.20.100:8080 -> 192.168.2.50:48284 XLATE_DST 10.42.1.235:48284 Created=25sec ago NeedsCT=1
```

```text
TCP OUT 10.42.1.57:60102 -> 192.168.20.100:8080 XLATE_SRC 192.168.1.11:60102 Created=20sec ago NeedsCT=0
TCP IN 192.168.20.100:8080 -> 192.168.1.11:60102 XLATE_DST 10.42.1.57:60102 Created=20sec ago NeedsCT=0
```

### What happened

pay gets the partner's page, `ledger ok`, and pod a, in namespace `default`, still times out. Both
agents have one entry for pay's address, `10.42.1.214`, to `192.168.20.100/32`, with the gateway
`192.168.2.12`, w2's own address. Only w2's entry has an egress IP, `192.168.2.50`; w1's says
`0.0.0.0`, because w1 doesn't translate: it only sends the traffic to w2.

On spine1, the leg from w1 to w2 is User Datagram Protocol (UDP) traffic between `192.168.1.11` and `192.168.2.12` on port 51871:
WireGuard from the encryption step, so billing's packets cross the racks encrypted. The
translation is on w2: its NAT table maps the billing pod's address (`10.42.1.235` is the `leg` pod)
to `192.168.2.50`, with the same port. w1's table holds only pod a's translation to
`192.168.1.11`: a isn't selected by the policy.

```quiz
question: "In cilium-dbg bpf egress list, w1's line for pay shows Egress IP 0.0.0.0 and w2's shows 192.168.2.50. Why the difference?"
choices:
  - text: "Only the gateway node's agent translates the source; on every other node the entry only says where to send the traffic"
    correct: true
    why: "Cilium's page says the egress IP column shows 0.0.0.0 on every agent but the gateway's."
  - text: "w1's agent hasn't finished reading the policy"
    why: "w1's entry is complete: it names the gateway, which is all w1 needs."
  - text: "w1 has no address on the rack 2 LAN"
    why: "That's true but beside the point: w1 never translates billing's traffic, w2 does."
```

## Part 4 — On the wire, after

**Why.** The policy says what should happen; the fabric and the partner say what did.

```show
title: The second capture on leaf2
text: Both pods call the partner; leaf2's port toward client sees two source addresses.
simulate:
  - caption: "pay's packets arrive at leaf2's eth3 from 192.168.2.50, through w2."
    send:
      - {path: [w2, leaf2, client], label: "pay: 192.168.2.50", color: "#2f9e44"}
  - caption: "a's packets arrive from 192.168.1.11, as before, and the firewall drops them."
    send:
      - {path: [w1, leaf1, spine1, leaf2, client], label: "a: 192.168.1.11", color: "#e03131"}
    ports:
      client:eth1: {text: "1 accepted, 1 dropped", tone: info}
```

**Predict.** Will any packet in the capture carry a pod address?

**Task 5.** Capture again on leaf2 while both pods call the partner, then read the capture, the
partner's log and its firewall counters.

```bash on:leaf2
timeout 25 tcpdump -ni eth3 -w /root/egress-after.pcap 'tcp port 8080'
```

```bash on:cp
for i in 1 2 3; do kubectl -n billing exec pay -- wget -qO- -T 2 http://192.168.20.100:8080/; done
for i in 1 2; do kubectl exec a -- wget -qO- -T 2 http://192.168.20.100:8080/; done
```

```bash on:leaf2
tcpdump -nr /root/egress-after.pcap | head -10
```

```bash on:client
tail -n 6 /var/log/partner.log
nft list table inet partner
```

For example, from one run:

```text
06:00:10.947466 IP 192.168.1.11.47446 > 192.168.20.100.8080: Flags [S], seq 652856835, win 65205, options [mss 9315,sackOK,TS val 2737719774 ecr 0,nop,wscale 7], length 0
06:00:10.989999 IP 192.168.2.50.44522 > 192.168.20.100.8080: Flags [S], seq 2593441268, win 65205, options [mss 9315,sackOK,TS val 4205254164 ecr 0,nop,wscale 7], length 0
06:00:10.990073 IP 192.168.20.100.8080 > 192.168.2.50.44522: Flags [S.], seq 3427041867, ack 2593441269, win 56688, options [mss 9460,sackOK,TS val 1701182097 ecr 4205254164,nop,wscale 7], length 0
06:00:10.991189 IP 192.168.2.50.44522 > 192.168.20.100.8080: Flags [.], ack 1, win 510, options [nop,nop,TS val 4205254166 ecr 1701182097], length 0
06:00:10.991355 IP 192.168.2.50.44522 > 192.168.20.100.8080: Flags [P.], seq 1:83, ack 1, win 510, options [nop,nop,TS val 4205254166 ecr 1701182097], length 82: HTTP: GET / HTTP/1.1
06:00:10.991462 IP 192.168.20.100.8080 > 192.168.2.50.44522: Flags [.], ack 83, win 443, options [nop,nop,TS val 1701182099 ecr 4205254166], length 0
06:00:10.992228 IP 192.168.20.100.8080 > 192.168.2.50.44522: Flags [P.], seq 1:187, ack 83, win 443, options [nop,nop,TS val 1701182099 ecr 4205254166], length 186: HTTP: HTTP/1.0 200 OK
06:00:10.992400 IP 192.168.20.100.8080 > 192.168.2.50.44522: Flags [FP.], seq 187:197, ack 83, win 443, options [nop,nop,TS val 1701182100 ecr 4205254166], length 10: HTTP
06:00:10.992847 IP 192.168.2.50.44522 > 192.168.20.100.8080: Flags [.], ack 187, win 509, options [nop,nop,TS val 4205254168 ecr 1701182099], length 0
06:00:10.993126 IP 192.168.2.50.44522 > 192.168.20.100.8080: Flags [F.], seq 83, ack 198, win 509, options [nop,nop,TS val 4205254168 ecr 1701182100], length 0
```

```text
192.168.2.50 - - [26/Dec/2026 06:00:18] "GET / HTTP/1.1" 200 -
192.168.2.50 - - [26/Dec/2026 06:00:19] "GET / HTTP/1.1" 200 -
192.168.2.50 - - [26/Dec/2026 06:00:20] "GET / HTTP/1.1" 200 -
192.168.2.50 - - [26/Dec/2026 06:00:21] "GET / HTTP/1.1" 200 -
192.168.2.50 - - [26/Dec/2026 06:00:22] "GET / HTTP/1.1" 200 -
192.168.2.50 - - [26/Dec/2026 06:00:37] "GET / HTTP/1.1" 200 -

table inet partner {
	chain input {
		type filter hook input priority filter; policy accept;
		tcp dport 8080 ip saddr 192.168.2.50 counter packets 284 bytes 19802 accept
		tcp dport 8080 counter packets 193 bytes 11580 drop
	}
}
```

### What happened

The capture starts with a SYN from `192.168.1.11`, pod a's attempt, masqueraded as before and
dropped. Then a whole exchange from `192.168.2.50`: the handshake, the `GET`, the partner's
`HTTP/1.0 200 OK` and the close. Its answers go back to `192.168.2.50`, which is on w2, so they
return through w2 and its translation. No line has a pod address. The partner's log lists only
`192.168.2.50`, and its firewall counters moved: the `accept` rule for the egress IP counts the
billing traffic, and the `drop` rule counts the rest, pod a's among it.

```quiz
question: "The billing pods are rescheduled from w1 to cp. What source address does the partner see from them now?"
choices:
  - text: "Still 192.168.2.50: the policy selects pods by namespace, wherever they run, and sends their traffic to w2"
    correct: true
    why: "The gateway and the egress IP are named in the policy, not taken from the pod's node."
  - text: "192.168.1.10, cp's address"
    why: "That is what masquerading alone would give; the policy overrides it for the pods and destinations it selects."
  - text: "The pods' own addresses"
    why: "The partner is outside the native routing range: some translation always happens on the way out."
```

## Summary

- The world outside doesn't know pod addresses, so Cilium gives traffic that leaves the cluster the address of the node it leaves from.
- Every pod on a node then looks the same from outside, and a pod that moves changes its outside address. A firewall can't tell one team from another.
- Turning the egress gateway on changes nothing by itself. Traffic changes only when a policy selects it.
- A policy names the pods, the destinations, a gateway node and the source address to use there.
- Cilium uses the egress IP but doesn't add it: you put the address on the gateway yourself.
- Only the gateway translates. The other nodes just send the selected traffic to it, here inside WireGuard.
- The second capture and the partner's log showed billing arriving from its one reserved address, and pod a still arriving as its node and still dropped.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Masquerading | Rewriting the source of traffic that leaves the cluster to the node's address | Concepts for this lab |
| Native routing range | The destinations whose traffic keeps the pod's own address | Concepts for this lab |
| NAT table | The node's list of translations in use, in both directions | Part 1 — What source address the fabric sees |
| Egress gateway | The feature that sends chosen pods' traffic out through one node | Concepts for this lab |
| Gateway node | The node that translates the selected traffic and sends it out | Concepts for this lab |
| Egress IP | The source address the selected traffic leaves with | Concepts for this lab |
| Egress map | Each agent's list of selected pods, their destinations and the gateway | Part 2 — Switch the egress gateway on |
| Cluster-scoped | Not belonging to any namespace, as the egress policy is | Concepts for this lab |

## Verify

```console
labctl check cilium-fabric-egress
```

## Security lens

- An egress IP is a credential the partner trusts. Notice it: anyone who can create pods in
  `billing`, or write `CiliumEgressGatewayPolicy` resources (they are cluster-wide), can use it.
  Stop it: keep both rights to the billing and platform teams, and keep the policy in version
  control.
- The gateway is one node. Notice it: if w2 goes down, Cilium drops the matching traffic rather
  than sending it out with another address (the policy's page says traffic is dropped when no
  gateway node matches). Plan for it: a second gateway (`egressGateways`, a list) or a fast way to
  move the address.
- The partner's firewall is the real control. Notice it: its counters and log show every refused
  source. Keep it narrow: one address, one port.

## Further consideration

1. The capture and the partner's log agree. Which one would you keep as evidence for an audit, and
   for how long?
2. A pod that has just started may send its first packets before the policy covers it. What would
   the partner see from it, and how would you make billing's pods wait?

## Reference

- [Cilium 1.20: masquerading](https://docs.cilium.io/en/v1.20/network/concepts/masquerading/): the node's address for traffic leaving the cluster, `ipv4-native-routing-cidr`, eBPF against iptables masquerading, the devices it runs on, other nodes not masqueraded in eBPF mode, `cilium-dbg status | grep Masquerading` (Concepts, Part 1)
- [Cilium 1.20: egress gateway](https://docs.cilium.io/en/v1.20/network/egress-gateway/egress-gateway/): `egressGateway.enabled` with eBPF masquerading and kube-proxy replacement, restarting the agents and the operator, `CiliumEgressGatewayPolicy` (`selectors`, `podSelector`, `io.kubernetes.pod.namespace`, `destinationCIDRs`, `egressGateway`, `egressIP`, `interface`), the egress IP that must be on a device of the gateway, the incompatibilities and the delay for new pods, `cilium-dbg bpf egress list` and its columns (Concepts, Parts 2–4, Security lens)
- [Cilium 1.20: cilium-dbg bpf egress list](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_egress_list/) and [cilium-dbg bpf nat list](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_nat_list/) (Parts 1–3)
- [nftables wiki: simple rule management and counters](https://wiki.nftables.org/wiki-nftables/index.php/Counters) (Scenario, Parts 1 and 4)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-n`, `-i`, `-w`, `-r`, filter expressions (Parts 1 and 4)
- [ip-address(8)](https://man7.org/linux/man-pages/man8/ip-address.8.html): `ip addr add` (Part 3)
- [Python: http.server](https://docs.python.org/3/library/http.server.html): the partner's web server and its request log (Scenario)
- [Cilium blog: Cilium 1.8](https://cilium.io/blog/2020/06/22/cilium-18/), June 22, 2020: eBPF-based masquerading, running with iptables disabled (Introduction, Concepts)
- [Cilium blog: Cilium 1.10](https://cilium.io/blog/2021/05/20/cilium-110/), May 20, 2021: the egress gateway, the problem it answers (Introduction, Concepts)
