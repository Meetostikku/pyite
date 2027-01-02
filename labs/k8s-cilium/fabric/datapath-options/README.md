# Datapath options compared: netkit, DSR and the bandwidth manager

## Introduction

**What this lab is about.** `cilium-primer` tells Cilium's story: an open-source network plugin for Kubernetes that writes its rules for a pod's identity and does its work in small extended Berkeley Packet Filter (eBPF) programs in the Linux kernel. `cilium-fabric-egress` and the labs before it built this cluster one feature at a time. This lab is about the options that change the path every packet takes inside a node.

**The problem.** Cilium's datapath can be built in more than one way, and its tuning guide recommends a list of options: netkit devices instead of veth, Direct Server Return (DSR) for NodePort traffic, the bandwidth manager, BIG TCP (larger packets inside the stack for the Transmission Control Protocol, TCP), and eXpress Data Path (XDP) acceleration. Each has conditions, and whether one helps depends on the kernel, the network cards and the traffic. So this lab measures each one on this cluster instead of assuming.

**Where they came from.** The options come from different people and years. Four of them have their story in a "Going deeper" fold where they are taught: the departure times behind the bandwidth manager in Concepts, netkit in Part 3, BIG TCP in Part 6 and XDP in Part 7.

**Where this lab fits.** This is the last of the seven labs of the `cilium-fabric` series, in the Cilium module, and it starts from `cilium-fabric-egress` solved. After it, `cilium-troubleshooting` closes the module.

## Before you start

- `cilium-fabric-egress`: this step starts from it solved. Pods are natively routed: their packets cross the fabric without a tunnel, and the leaves learn the pod ranges over the Border Gateway Protocol (BGP). WireGuard encrypts pod traffic between the nodes; web runs on w2 with its NodePort 30080. This step's `helm upgrade` leaves the egress gateway's `egress-values.yaml` out: it compares the datapath's options on their own.
- `cilium-primer`, Part "The datapath", explains veth, netkit and where Cilium's programs run.
- `cilium-fabric-service-lb`, Part 3, followed a NodePort request in the default mode, `snat`.

This lab explains again everything it uses.

## Scenario

The platform team has a list of Cilium options that the documentation's tuning guide recommends
and wants to know what each one changes on this cluster, measured, not assumed. You will:

- measure pod throughput across the racks as it is, and with legacy host routing (pod packets going
  through the node's own network stack, Part 2);
- move the pods to netkit devices and measure again;
- switch NodePort traffic from outside to Direct Server Return (DSR), and prove from a capture that
  the detour through the first node is gone;
- turn on the bandwidth manager to cap one pod's sending rate, then find out from the agent why it
  won't do that on these nodes.

Last, you check BIG TCP's (for the
Transmission Control Protocol, TCP) requirements against this cluster and measure it, and try
eXpress Data Path (XDP) acceleration for NodePort.
Each change is one more Helm values file; each result comes from your own run, saved in a file on
cp.

| Pod | Node | Image | Job |
|---|---|---|---|
| `perf-server` | w2 | `networkstatic/iperf3:3.22.1`, from reg | runs `iperf3 -s`, the server |
| `perf-client` | w1 | the same | runs `iperf3 -c` when you ask it to |

| State file in `/opt/pyite/cilium/` | Sets |
|---|---|
| `dp-netkit.yaml` | `bpf.datapathMode: netkit` |
| `dp-dsr.yaml` | `loadBalancer.mode: dsr`, `loadBalancer.dsrDispatch: opt` |
| `dp-bwm.yaml` | `bandwidthManager.enabled: true` |

| State file in `/root/k8s/` | Sets |
|---|---|
| `dp-legacy.yaml` | `bpf.hostLegacyRouting: true` |
| `dp-bigtcp.yaml` | `enableIPv4BIGTCP: true` |
| `dp-xdp.yaml` | `loadBalancer.acceleration: native` |

## Concepts for this lab

**iperf3.** iperf3 measures how fast data moves between two hosts: the server listens (port 5201
by default), the client connects and sends as fast as it can, either for `-t` seconds or, as
in this lab, until it has sent `-n` bytes, then both print a summary.

A byte count keeps every run
the same size, 200 megabytes (MB) here, so the lab adds the same small load to the machine whatever its speed.

The lines to read are the last two: `sender` and `receiver`, with the amount moved, the
rate in bits per second, and on the sender's line the number of retransmitted segments (`Retr`).
A result holds for this machine, these links and this moment: compare runs made the same way, on
the same lab, one after the other.

**veth and netkit.** A pod's interface has always been one end of a *veth pair*: whatever the pod
sends comes out of the other end, on the node, where Cilium's program at the traffic control (tc)
hook picks it up. netkit, added to Linux in 6.7 and supported by Cilium from 6.8, is a device pair made for eBPF: the
program runs inside the device's own transmit function, before the packet reaches the peer,
instead of on a tc hook that veth's peer passes the packet to.

Cilium's tuning guide lists what netkit needs: eBPF host
routing, kube-proxy replacement and eBPF masquerading (all three on in this cluster's values), and
it can't switch a running pod: pods keep the device they were created with.

More than that, an agent in netkit mode refuses to start while its node still has pods with veth devices, and names
them in its log. So the pods on the pod network go first, and come back after the upgrade.

**The cost netkit goes after.** In the usual design a packet from a pod is handled by a network stack twice, in the pod's namespace and again on the host, before it reaches the wire. netkit runs the program at the moment the pod transmits, so a packet meant for elsewhere can be redirected at once ([Corbet, 2023](https://lwn.net/Articles/949960/)).

It adds a safety choice as well: if a netkit device ever has no program attached, Cilium has set it to discard traffic, so a pod can't slip past its policy ([Cilium: tuning guide](https://docs.cilium.io/en/v1.20/operations/performance/tuning/)).

**Host routing, the step before it.** Part 2 compares two ways through the host. In the older one, packets climb the host's stack because iptables needed to see them in both directions to translate addresses. Once Cilium could masquerade in eBPF, that climb was no longer needed, and version 1.9 (November 2020) added a direct path, along with two new kernel helpers written for it ([Cilium 1.9 release post](https://cilium.io/blog/2020/11/10/cilium-19/)). The documentation keeps the other side in view: rules you put in the host's iptables yourself no longer see this traffic.

**DSR.** In the default `snat` mode, a node that takes a NodePort request for a backend on another
node replaces the source with its own address, so the reply has to come back through it. With
`loadBalancer.mode: dsr`, the node keeps the client's address as source and tells the backend's node
the Service address and port the client used, in a Cilium-specific IPv4 option on the forwarded
packet (dispatch `opt`).

The backend's node answers the client directly, with that address as
source. This dispatch needs native routing. With WireGuard on, the forwarded request isn't
encrypted between the nodes in this dispatch mode, a limitation the WireGuard page lists.

**Why the packet has to carry extra information.** The client will accept a reply only from the address it contacted. In snat mode one node knows both sides and can put things right. In DSR the backend's node must answer in the Service's name, and one backend can serve several Services, so it has to be told which.

Cilium writes that into the packet, for TCP only into the first one of a connection. Two benefits follow: replies skip a hop, and the backend sees the client's real address, so policy can match on it ([Cilium: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/)).

**What can go wrong with it.** The same page lists the traps:

- Some cloud networks drop packets that carry an Internet Protocol (IP) option they don't know.
- Some data center routers pass such packets to slow software processing and drop them above a threshold.
- Some clouds check that a machine only sends from its own address, which a DSR reply doesn't do.

The page's sign of trouble is that the NodePort works when the backend happens to be on the node you contacted, and fails when it is elsewhere. Geneve dispatch avoids the first two by not using an option at all.

**The bandwidth manager.** Kubernetes' annotation `kubernetes.io/egress-bandwidth` asks for a limit
on a pod's sending rate. With `bandwidthManager.enabled: true`, Cilium enforces it with eBPF and
Earliest Departure Time (EDT): each packet gets a departure time stamp, and the fair queue (fq)
discipline on the node's device sends it no earlier than that. `cilium-dbg bpf bandwidth list`
shows the limits per endpoint.

**Why time stamps instead of a queue.** The older way to limit a pod is a token bucket: packets queue until tokens are available for them ([tc-tbf(8)](https://man7.org/linux/man-pages/man8/tc-tbf.8.html)). Cilium's 1.9 release post says that way had scalability limits, because the processors sending through a network card with several queues have to share one lock. With time stamps nobody waits for anybody: the program notes when each packet may leave, and the fair queue holds it until then ([Cilium 1.9 release post](https://cilium.io/blog/2020/11/10/cilium-19/)).

<details class="deeper"><summary>Going deeper: where departure times came from</summary>

The idea behind Earliest Departure Time is Van Jacobson's, who proposed at the Netdev 0x12 conference that the sender should decide the departure time. Eric Dumazet of Google posted the patches that convert Linux's TCP and its fair queue to it in September 2018 ([Dumazet, 2018](https://lwn.net/Articles/766564/)).

</details>

<details class="deeper"><summary>Going deeper: why the bandwidth manager needs the host's own kernel settings</summary>

To set this up, the agent reads and writes kernel settings under
`/proc/sys/net/core`, among them `net.core.default_qdisc`, the queueing discipline new devices
get. Some of those settings exist only in the host's initial network namespace, the one the
machine starts with.

The nodes in this lab are containers, each with a network namespace of its
own, so the agent can't find them: it logs a warning and turns the feature off. Cilium's page on
the bandwidth manager lists the same limit for Kind, which also runs nodes as containers. On a
real node, the agent would set the fq discipline on the node's devices and enforce each pod's
limit with EDT.

</details>

**Stacking states.** Every `helm upgrade` in this lab lists every earlier state file, in order, so
netkit stays on when you add DSR, and both when you add the bandwidth manager.

Three files are left
out on purpose: Part 2's `dp-legacy.yaml` from Part 3 on (netkit needs eBPF host routing),
`wireguard.yaml` from Part 6 on (BIG TCP needs encryption off), and the egress step's
`egress-values.yaml`. The first upgrade here turns the egress gateway
off again, so each option is measured on its own; the egress step's policy stays in the cluster,
with no agent acting on it.

## Part 1 — A baseline run on veth

**Why.** Every comparison needs a baseline, made the same way.

```show
title: iperf3 across the racks
text: perf-client on w1 sends 200 MB to perf-server on w2.
simulate:
  - caption: "perf-client opens a TCP connection to perf-server's pod address, port 5201: natively routed, WireGuard between w1 and w2."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "iperf3 data", color: "#1c7ed6"}
    ports:
      w1:eth1: {text: "veth", tone: info}
  - caption: "After 200 MB both ends print a summary: bytes moved, bits per second, and retransmissions on the sender."
    ports:
      w2:eth1: {text: "receiver", tone: ok}
```

**Predict.** Will the sender and receiver lines show the same rate?

**Task 1.** Create the perf pods and save a run of 200 MB.

```bash on:cp
cat /root/k8s/perf.yaml
kubectl apply -f /root/k8s/perf.yaml
kubectl wait --for=condition=Ready pod/perf-server pod/perf-client --timeout=300s
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c $s -n 200M; done | tee /root/run-veth.txt
grep receiver /root/run-veth.txt
kubectl get pods -o wide -l 'app in (perf-client, perf-server)'
```

`-c $s` is the server's address; `-n 200M` sends 200 megabytes, then stops. The `for` loop makes
three runs, one after the other; `tee` prints the output and saves it. Below are the first run in
full, then the three `receiver` lines.

```text
Connecting to host 10.42.4.14, port 5201
[  4] local 10.42.2.79 port 53992 connected to 10.42.4.14 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  4]   0.00-1.00   sec   200 MBytes  1.68 Gbits/sec    9   1.34 MBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  4]   0.00-1.00   sec   200 MBytes  1.68 Gbits/sec    9            sender
[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver

iperf Done.
```

```text
[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver
[  4]   0.00-1.00   sec   199 MBytes  1.66 Gbits/sec                  receiver
[  4]   0.00-1.00   sec   200 MBytes  1.68 Gbits/sec                  receiver
```

```text
NAME          READY   STATUS    RESTARTS   AGE     IP           NODE   NOMINATED NODE   READINESS GATES
perf-client   1/1     Running   0          3m22s   10.42.2.79   w1     <none>           <none>
perf-server   1/1     Running   0          3m22s   10.42.4.14   w2     <none>           <none>
```

### What happened

Each run moved 200 megabytes in one second: one interval line, then the summary, with the sender's
and the receiver's view of the same transfer. The three runs agree, 1.66 to 1.68 Gbits/sec.
perf-client is `10.42.2.79` on w1 and perf-server `10.42.4.14` on w2. This is your baseline for
the later Parts; your numbers depend on this machine and the load on it, and won't match anyone
else's.

<details class="deeper"><summary>Going deeper: why 200 MB, and what it can't show</summary>

When a run takes about one second, 200 MB is a short sample: two options that both finish within
that second look the same. On an idle machine a larger `-n` (`-n 1G`) gives longer runs;
this lab keeps 200 MB so that each run adds little load to a shared machine.

</details>

```quiz
question: "Why compare runs made on the same lab, one after the other, rather than with a number from the documentation?"
choices:
  - text: "Throughput depends on the machine, the links and the load at the moment; only runs made the same way are comparable"
    correct: true
    why: "A result says what happened here, not what Cilium can do anywhere."
  - text: "The documentation has no numbers"
    why: "Whatever it has, it measured on other machines."
  - text: "iperf3 results are random"
    why: "They vary, which is why you compare like with like."
```

## Part 2 — eBPF host routing against legacy

**Why.** Cilium's tuning guide calls eBPF host routing a way "to fully bypass iptables and the upper
host stack". This cluster has it on already; turning it off on the same pods shows what that path
costs here.

```show
title: Through the node's stack, or past it
text: The same veth pods, the same 200 MB, with legacy host routing.
simulate:
  - caption: "eBPF host routing (Part 1): the program on the pod's device hands the packet straight to eth1."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "BPF", color: "#1c7ed6"}
  - caption: "Legacy: the packet goes up into w1's own IP stack, through routing and netfilter, before it leaves on eth1; on w2 the same in reverse."
    ports:
      w1:eth1: {text: "Host: Legacy", tone: warn}
      w2:eth1: {text: "Host: Legacy", tone: warn}
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "legacy", color: "#e8590c"}
```

**Predict.** Will the pods keep their addresses through this upgrade, and what will w1's
`Routing:` line say?

**Task 2.** Upgrade with legacy host routing, read w1's routing line, and save a run in the same
file.

```bash on:cp
cat /root/k8s/dp-legacy.yaml
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml \
  -f /root/k8s/dp-legacy.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=450s
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl -n kube-system exec $a -c cilium-agent -- cilium-dbg status | grep '^Routing' | tee /root/run-legacy.txt
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c $s -n 200M; done | tee -a /root/run-legacy.txt
grep receiver /root/run-legacy.txt
```

`a=` holds the name of w1's agent pod (`--field-selector spec.nodeName=w1`), so cp can ask it with
`kubectl exec`; `tee -a` adds to the file instead of replacing it.

```text
Routing:                 Network: Native   Host: Legacy
Connecting to host 10.42.4.14, port 5201
[  4] local 10.42.2.79 port 48850 connected to 10.42.4.14 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  4]   0.00-1.04   sec  60.6 MBytes   490 Mbits/sec   18    658 KBytes
[  4]   1.04-2.00   sec  55.9 MBytes   486 Mbits/sec    0    804 KBytes
[  4]   2.00-3.00   sec  58.8 MBytes   493 Mbits/sec    1    959 KBytes
[  4]   3.00-4.02   sec  24.6 MBytes   202 Mbits/sec    0    986 KBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  4]   0.00-4.03   sec   200 MBytes   416 Mbits/sec   19            sender
[  4]   0.00-4.03   sec   200 MBytes   416 Mbits/sec                  receiver

iperf Done.
```

```text
[  4]   0.00-4.03   sec   200 MBytes   416 Mbits/sec                  receiver
[  4]   0.00-5.01   sec   200 MBytes   335 Mbits/sec                  receiver
[  4]   0.00-3.02   sec   200 MBytes   556 Mbits/sec                  receiver
```

### What happened

w1's agent reports `Host: Legacy`, and the pods kept their addresses: only the agents restarted.
The three runs with legacy host routing gave 416, 335 and 556 Mbits/sec, each taking three to five
seconds, against 1.66 to 1.68 Gbits/sec in Part 1. In this lab's run, legacy host routing was the
slower path in all three runs, as the tuning guide's description of eBPF host routing would lead you
to expect.

<details class="deeper"><summary>Going deeper: an earlier run that disagreed</summary>

One earlier capture of this lab gave a single legacy run of 1.66 Gbits/sec, as fast as
veth; that's why the lab now makes three runs of each case, and why you should read your own
three before you conclude.

</details>

```quiz
question: "Why does the netkit upgrade in Part 3 leave dp-legacy.yaml out again?"
choices:
  - text: "The agent refuses netkit devices with legacy host routing; netkit needs eBPF host routing"
    correct: true
    why: "Cilium 1.20's agent fails with \"netkit devices cannot be used with --enable-host-legacy-routing=true\"."
  - text: "Legacy routing was slower, so the lab drops it"
    why: "Speed isn't the reason: netkit can't start with legacy host routing at all."
  - text: "Helm can't take more than six values files"
    why: "It takes any number; later upgrades list more."
```

## Part 3 — netkit

**Why.** netkit runs Cilium's program inside the pod's device itself. Measure whether that changes
anything here.

<details class="deeper"><summary>Going deeper: where netkit came from</summary>

The driver was merged for Linux 6.7 in 2023 ([Corbet, 2023](https://lwn.net/Articles/949960/)). Who wrote it, and for whom, is in `cilium-primer`, "Going deeper: who wrote netkit".

</details>

```show
title: veth or netkit at the pod
text: The same pod, the same program, at a different place.
simulate:
  - caption: "On veth, the pod's packet comes out of the host end of the pair, and Cilium's program runs at tc there."
    ports:
      w1:eth1: {text: "veth + tc", tone: info}
  - caption: "On netkit, the program runs in the device's transmit function, before the packet reaches the host side."
    ports:
      w1:eth1: {text: "netkit", tone: ok}
  - caption: "Pods keep their device, and the agent won't start in netkit mode beside a veth pod: every pod goes, then comes back on netkit."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "iperf3 on netkit", color: "#2f9e44"}
```

**Predict.** What would the agent on w1 do if pod a, created in the install step with a veth device, were still there?

**Task 3.** Take every pod off the pod network, upgrade, bring the pods back, check their device,
and save a run.

```bash on:cp
kubectl get deploy -A -o json | jq -r '.items[] | select(.spec.template.spec.hostNetwork != true)
  | "\(.metadata.namespace) \(.metadata.name) \(.spec.replicas)"' | tee /root/deploys.txt
while read -r ns n r; do kubectl -n "$ns" scale deploy "$n" --replicas=0; done </root/deploys.txt
kubectl delete -f /root/k8s/pods.yaml -f /root/k8s/perf.yaml
kubectl -n lab delete pod scanner
kubectl get pods -A -o wide
```

| Piece | Does |
|---|---|
| `select(.spec.template.spec.hostNetwork != true)` | Deployments whose pods are on the pod network; Cilium's own operator uses the node's network and stays |
| `/root/deploys.txt` | each one's namespace, name and replica count, to bring it back |
| `--replicas=0` | stops the Deployment's pods without deleting the Deployment |

Repeat `kubectl get pods -A -o wide` until only pods with a node address (192.168.x.x) are left:
Cilium's agents, its operator and Envoy. Then upgrade and bring the pods back:

```bash on:cp
cat /opt/pyite/cilium/dp-netkit.yaml
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml -f $O/dp-netkit.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=900s
while read -r ns n r; do kubectl -n "$ns" scale deploy "$n" --replicas="$r"; done </root/deploys.txt
kubectl apply -f /root/k8s/pods.yaml -f /root/k8s/scanner.yaml -f /root/k8s/perf.yaml
kubectl wait --for=condition=Ready pod/perf-server pod/perf-client pod/a pod/b --timeout=300s
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c $s -n 200M; done | tee /root/run-netkit.txt
grep receiver /root/run-netkit.txt
```

`dp-legacy.yaml` from Part 2 is left out: netkit needs eBPF host routing, and the agent refuses to
start in netkit mode with legacy host routing.
`O=/opt/pyite/cilium` is a shell variable, so the line stays readable. If an agent doesn't come back after the upgrade,
`kubectl -n kube-system logs <its pod> -c cilium-agent --previous` names the pods it still found on its
node; delete them, and it starts again.

```bash on:w1
cilium-dbg status --verbose | grep -i 'device mode'
cilium-dbg endpoint list -o json | jq -r '.[] | [.id, (.status.networking["interface-name"] // "-"), ((.status.identity.labels // []) | map(select(startswith("k8s:app=") or startswith("k8s:role="))) | join(","))] | @tsv'
ip -d link show dev <perf-client's device>
```

The `jq` line prints each endpoint on w1 with its ID, the name of its device on the node's side,
and its `app` or `role` label. `ip -d link show dev` prints that one device with its details,
its type among them.

```text
Device Mode:            netkit
```

```text
197	lxc06518018d6fc	k8s:app=perf-client
535	lxc0b57aea69644	k8s:app=scanner
638	cilium_host
1091	lxcd210f5d84670
1621	lxcee234780cd03	k8s:role=client
1623	lxc_health
```

```text
49: lxc06518018d6fc@if48: <BROADCAST,MULTICAST,NOARP,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff link-netns cni-99975fda-6f6d-ba81-35b4-87cada647563 promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535
    netkit mode l3 type primary policy forward addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

```text
Connecting to host 10.42.4.98, port 5201
[  4] local 10.42.2.48 port 52296 connected to 10.42.4.98 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  4]   0.00-1.00   sec   200 MBytes  1.68 Gbits/sec    0   1.69 MBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  4]   0.00-1.00   sec   200 MBytes  1.68 Gbits/sec    0            sender
[  4]   0.00-1.00   sec   198 MBytes  1.65 Gbits/sec                  receiver

iperf Done.
```

```text
111	lxcf200b87061a6	k8s:app=perf-client
713	lxcf2636d9477b5
737	lxc_health
1465	lxc813e34353c63	k8s:app=scanner
2092	lxc060a22411ca8	k8s:role=client
2785	cilium_host
```

```text
40: lxcf200b87061a6@if39: <BROADCAST,MULTICAST,NOARP,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff link-netns cni-d37869e5-b15d-7ada-38c3-5bf447d28c33 promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535
    netkit mode l3 type primary policy forward addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

```text
Connecting to host 10.42.1.111, port 5201
[  4] local 10.42.2.94 port 38210 connected to 10.42.1.111 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  4]   0.00-1.00   sec  83.1 MBytes   697 Mbits/sec    0   1.47 MBytes
[  4]   1.00-2.00   sec  86.4 MBytes   725 Mbits/sec    1   2.30 MBytes
[  4]   2.00-3.00   sec  30.5 MBytes   255 Mbits/sec    0   2.55 MBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  4]   0.00-3.02   sec   200 MBytes   556 Mbits/sec    1            sender
[  4]   0.00-3.02   sec   200 MBytes   556 Mbits/sec                  receiver

iperf Done.
```

Compare the summaries of all three cases so far:

```bash on:cp
grep receiver /root/run-veth.txt /root/run-legacy.txt /root/run-netkit.txt
```

```text
/root/run-veth.txt:[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver
/root/run-veth.txt:[  4]   0.00-1.00   sec   199 MBytes  1.66 Gbits/sec                  receiver
/root/run-veth.txt:[  4]   0.00-1.00   sec   200 MBytes  1.68 Gbits/sec                  receiver
/root/run-legacy.txt:[  4]   0.00-4.03   sec   200 MBytes   416 Mbits/sec                  receiver
/root/run-legacy.txt:[  4]   0.00-5.01   sec   200 MBytes   335 Mbits/sec                  receiver
/root/run-legacy.txt:[  4]   0.00-3.02   sec   200 MBytes   556 Mbits/sec                  receiver
/root/run-netkit.txt:[  4]   0.00-1.00   sec   198 MBytes  1.65 Gbits/sec                  receiver
/root/run-netkit.txt:[  4]   0.00-2.00   sec   200 MBytes   838 Mbits/sec                  receiver
/root/run-netkit.txt:[  4]   0.00-2.01   sec   200 MBytes   833 Mbits/sec                  receiver
```

### What happened

The agent reports `Device Mode: netkit`, and perf-client's device on the node, `lxc06518018d6fc`
here, is now of type `netkit`, with `mode l3` and `policy forward`; the other pods' devices are too.
The pods came back with new addresses (perf-client `10.42.2.48`, perf-server `10.42.4.98`): they
were created again.

<details class="deeper"><summary>Going deeper: reading the netkit runs</summary>

The three netkit runs gave 1.65 Gbits/sec, then 838 and 833. The interval lines of the second run
show why: 197 MB went in the first second, and the last 2.75 MB took the whole next second
(`23.1 Mbits/sec`), so the run took two seconds.

Read that way, netkit's fastest run matches veth's
runs, and the two slower ones each had such a pause. One second of 200 MB can't show a difference
smaller than that between these two device types on this machine. The tuning guide describes what
netkit saves per packet; this lab's runs don't show it, and that is the measured result here.

</details>

```quiz
question: "Why did every pod on the pod network have to go before the upgrade?"
choices:
  - text: "A pod keeps the device it was created with, and the agent won't start in netkit mode beside a veth pod"
    correct: true
    why: "The tuning guide says there is no in-place switch, and the agent checks its endpoints when it starts."
  - text: "Helm deletes all pods on upgrade"
    why: "It restarts the agents, not your pods."
  - text: "netkit needs a new image"
    why: "The device is on the node's side; the image is the same."
```

## Part 4 — Direct Server Return for NodePort

**Why.** In the service-lb step, client's request went to w1 and its reply came back through w1.
With DSR, w2 answers client directly.

```show
title: snat against DSR
text: client asks w1:30080; the web pods are on w2.
simulate:
  - caption: "snat: w1 forwards to w2 with its own address as source, so the reply goes back through w1 and the spine."
    send:
      - {path: [client, leaf2, spine1, leaf1, w1], label: "SYN → w1:30080", color: "#e8590c"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "w1 → pod", color: "#1c7ed6", at: 0.8}
      - {path: [w2, leaf2, spine1, leaf1, w1, leaf1, spine1, leaf2, client], label: "reply via w1", color: "#e03131", at: 1.6}
  - caption: "DSR: w1 forwards with client's address kept and the Service address in an IP option. w2 answers client straight through leaf2, from 192.168.1.11:30080."
    send:
      - {path: [client, leaf2, spine1, leaf1, w1], label: "SYN → w1:30080", color: "#e8590c"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "option: w1:30080", color: "#1c7ed6", at: 0.8}
      - {path: [w2, leaf2, client], label: "reply, direct", color: "#2f9e44", at: 1.6}
    ports:
      spine1:eth2: {text: "no reply here", tone: ok}
```

**Predict.** On spine1's link to leaf2, which direction of client's connection will you still see?
And web's policy `web-80-only`, from the hubble step, allows port 80 from the cluster only: from
which address will web's pods now see client's requests come?

**Task 4.** Let client's own address reach web, upgrade to DSR, then capture client's NodePort
traffic on spine1's eth2 while client asks for the page.

In snat mode a request through w1 reaches web from w1's node address, which is part of the
cluster, so `web-80-only` lets it in. In DSR mode it keeps client's address, 192.168.20.100,
which Cilium counts as `world`: the policy would drop it on w2, and client would get no answer.
A second policy lets client's subnet in; Cilium allows what any policy for the pod allows.

```bash on:cp
kubectl apply -f - <<'EOF'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: web-from-client
  namespace: default
spec:
  endpointSelector:
    matchLabels: {app: web}
  ingress:
  - fromCIDR: [192.168.20.0/24]
    toPorts:
    - ports: [{port: "80", protocol: TCP}]
EOF
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
```

```bash on:spine1
timeout 25 tcpdump -ni eth2 -w /root/dsr.pcap 'tcp and host 192.168.20.100'
```

While it runs:

```bash on:client
for i in 1 2 3 4 5; do curl -s -m 2 http://192.168.1.11:30080/; done
```

Each answer is the name of the web pod that served it. Then, to match the capture's addresses to
the pods:

```bash on:cp
kubectl get pods -o wide -l app=web
```

```bash on:spine1
tcpdump -nr /root/dsr.pcap | head -16
```

```bash on:w1
cilium-dbg status --verbose | grep -A3 'KubeProxyReplacement Details' ; cilium-dbg status --verbose | grep -E '^\s+Mode:'
```

```text
NAME                   READY   STATUS    RESTARTS   AGE   IP           NODE   NOMINATED NODE   READINESS GATES
web-7749448cdd-2wc6z   1/1     Running   0          15m   10.42.4.86   w2     <none>           <none>
web-7749448cdd-tlm9x   1/1     Running   0          15m   10.42.4.48   w2     <none>           <none>
```

```text
12:24:27.045794 IP 192.168.20.100.55564 > 192.168.1.11.30080: Flags [S], seq 319813552, win 56760, options [mss 9460,sackOK,TS val 2743976456 ecr 0,nop,wscale 7], length 0
12:24:27.046089 IP 192.168.20.100.55564 > 10.42.4.48.80: Flags [S], seq 319813552, win 56760, options [mss 9460,sackOK,TS val 2743976456 ecr 0,nop,wscale 7], length 0
12:24:27.046807 IP 192.168.20.100.55564 > 192.168.1.11.30080: Flags [.], ack 3538243126, win 444, options [nop,nop,TS val 2743976456 ecr 3723289081], length 0
12:24:27.046922 IP 192.168.20.100.55564 > 10.42.4.48.80: Flags [.], ack 3538243126, win 444, options [nop,nop,TS val 2743976456 ecr 3723289081], length 0
12:24:27.047470 IP 192.168.20.100.55564 > 192.168.1.11.30080: Flags [P.], seq 0:82, ack 1, win 444, options [nop,nop,TS val 2743976457 ecr 3723289081], length 82
12:24:27.047574 IP 192.168.20.100.55564 > 10.42.4.48.80: Flags [P.], seq 0:82, ack 1, win 444, options [nop,nop,TS val 2743976457 ecr 3723289081], length 82: HTTP: GET / HTTP/1.1
12:24:27.050218 IP 192.168.20.100.55564 > 192.168.1.11.30080: Flags [.], ack 210, win 443, options [nop,nop,TS val 2743976460 ecr 3723289085], length 0
12:24:27.050346 IP 192.168.20.100.55564 > 10.42.4.48.80: Flags [.], ack 210, win 443, options [nop,nop,TS val 2743976460 ecr 3723289085], length 0
12:24:27.050726 IP 192.168.20.100.55564 > 192.168.1.11.30080: Flags [.], ack 231, win 443, options [nop,nop,TS val 2743976461 ecr 3723289085], length 0
12:24:27.050853 IP 192.168.20.100.55564 > 10.42.4.48.80: Flags [.], ack 231, win 443, options [nop,nop,TS val 2743976461 ecr 3723289085], length 0
12:24:27.054236 IP 192.168.20.100.55564 > 192.168.1.11.30080: Flags [F.], seq 82, ack 232, win 443, options [nop,nop,TS val 2743976464 ecr 3723289086], length 0
12:24:27.054413 IP 192.168.20.100.55564 > 10.42.4.48.80: Flags [F.], seq 82, ack 232, win 443, options [nop,nop,TS val 2743976464 ecr 3723289086], length 0
12:24:28.070507 IP 192.168.20.100.55572 > 192.168.1.11.30080: Flags [S], seq 2941376241, win 56760, options [mss 9460,sackOK,TS val 1114193040 ecr 0,nop,wscale 7], length 0
12:24:28.070658 IP 192.168.20.100.55572 > 10.42.4.48.80: Flags [S], seq 2941376241, win 56760, options [mss 9460,sackOK,TS val 1114193040 ecr 0,nop,wscale 7], length 0
12:24:28.070886 IP 192.168.20.100.55572 > 192.168.1.11.30080: Flags [.], ack 3759223232, win 444, options [nop,nop,TS val 1114193041 ecr 704406388], length 0
12:24:28.070936 IP 192.168.20.100.55572 > 10.42.4.48.80: Flags [.], ack 3759223232, win 444, options [nop,nop,TS val 1114193041 ecr 704406388], length 0
…
```

```text
KubeProxyReplacement Details:
  Status:                True
  Socket LB:             Enabled
  Socket LB Tracing:     Enabled
  Mode:                  DSR
```

### What happened

client gets the page five times; in the lines shown, both requests went to `10.42.4.48`, one of
the two web pods on w2 (`10.42.4.48` and `10.42.4.86`). Every packet in the capture comes from client.

Each shows twice on
spine1's link to leaf2: once on its way in, to `192.168.1.11.30080` (w1's NodePort), and once on
its way back out, to the pod's address, as w1 forwards it to w2 with client's address kept. After the `[S]` come the handshake's `[.]`, the request (`[P.]`, 82 bytes)
and the close (`[F.]`), so client got w2's answers, yet none of them crossed spine1: they went
from w2 through leaf2 straight to client. The agent's mode is `DSR`.

```quiz
question: "Why does DSR with the IP option need native routing?"
choices:
  - text: "The option travels on the forwarded packet itself; in a tunnel the packet would be inside another header, and Cilium's opt dispatch doesn't work in encapsulation mode"
    correct: true
    why: "The documentation says this dispatch will not work in encapsulation mode; Geneve dispatch is the tunnel alternative."
  - text: "BGP announces the option"
    why: "BGP carries routes, not per-packet options."
  - text: "DSR doesn't use the fabric"
    why: "The request still crosses it from w1 to w2."
```

## Part 5 — The bandwidth manager

**Why.** A noisy pod can fill a link. The bandwidth manager enforces a pod's own declared limit,
when the node gives it what it needs. Here you'll see what happens when it doesn't.

```show
title: A pod asks for 50 Mbit/s
text: The egress annotation, and an agent that can't enforce it here.
simulate:
  - caption: "perf-client is created again with kubernetes.io/egress-bandwidth: 50M. On a real node, w1's agent would write the limit into an eBPF map."
    ports:
      w1:eth1: {text: "egress 50M?", tone: info}
  - caption: "Here w1 is a container: the agent can't find net.core.default_qdisc, logs a warning and disables the feature."
    ports:
      w1:eth1: {text: "Disabled", tone: warn}
  - caption: "So nothing paces the pod: its packets leave as fast as before."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "not paced", color: "#e8590c"}
```

**Predict.** What will `cilium-dbg status` say about the bandwidth manager on w1 after the upgrade?

**Task 5.** Upgrade with the bandwidth manager, replace perf-client with the limited one, then read
what the agent did.

```bash on:cp
cat /root/k8s/perf-limited.yaml
cat /opt/pyite/cilium/dp-bwm.yaml
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
kubectl delete pod perf-client --wait=true
kubectl apply -f /root/k8s/perf-limited.yaml
kubectl wait --for=condition=Ready pod/perf-client --timeout=300s
```

```bash on:w1
cilium-dbg status | grep BandwidthManager
cilium-dbg bpf bandwidth list
```

```text
BandwidthManager:        Disabled
```

```text
No entries found.
```

```text
No entries found.
```

The agent says why in its log. On cp:

```bash on:cp
p=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl -n kube-system logs $p -c cilium-agent | grep 'bandwidth manager'
```

```text
time=2026-12-26T12:28:59.394769469Z level=warn msg="BPF bandwidth manager could not read procfs. Disabling the feature." module=agent.datapath.bandwidth-manager error="could not open the sysctl file /host/proc/sys/net/core/default_qdisc: open /host/proc/sys/net/core/default_qdisc: no such file or directory"
time=2026-12-26T12:29:54.435949307Z level=warn msg="Endpoint has %s annotation, but BPF bandwidth manager is disabled. This annotation is ignored." module=agent.controlplane.endpoint-api k8sPodName=default/perf-client annotation=kubernetes.io/egress-bandwidth annotations="map[kubectl.kubernetes.io/last-applied-configuration:{\"apiVersion\":\"v1\",\"kind\":\"Pod\",\"metadata\":{\"annotations\":{\"kubernetes.io/egress-bandwidth\":\"50M\"},\"labels\":{\"app\":\"perf-client\"},\"name\":\"perf-client\",\"namespace\":\"default\"},\"spec\":{\"containers\":[{\"command\":[\"sleep\",\"1d\"],\"image\":\"networkstatic/iperf3:3.22.1\",\"name\":\"iperf3\"}],\"nodeName\":\"w1\"}}\n kubernetes.io/egress-bandwidth:50M]"
```

And on w1, the directory it looked in:

```bash on:w1
ls /proc/sys/net/core/
cat /proc/sys/net/core/default_qdisc
```

```text
optmem_max
rps_default_mask
somaxconn
txrehash
xfrm_acq_expires
xfrm_aevent_etime
xfrm_aevent_rseqth
xfrm_larval_drop
```

```text
cat: can't open '/proc/sys/net/core/default_qdisc': No such file or directory
```

```text
cat: can't open '/proc/sys/net/core/default_qdisc': No such file or directory
```

### What happened

The values turned the feature on, and the agent turned it off again: `BandwidthManager: Disabled`,
and the map of limits is empty, so perf-client's 50M annotation isn't enforced. The warning names
the file the agent couldn't open, `/host/proc/sys/net/core/default_qdisc` (`/host/proc` is the
node's `/proc`, mounted into the agent's container).

On w1 the directory has only the settings
each network namespace has its own copy of; `default_qdisc` isn't among them, because it belongs
to the host's initial namespace. That is the limit Cilium's page lists for Kind. On a node with its
own kernel, the same values would set fq on the node's devices and enforce the limit with EDT.

<details class="deeper"><summary>Going deeper: this Part's check and PYITE issue #1805</summary>

This Part's check reads exactly that: the feature asked for in the ConfigMap and reported disabled
with its warning. It is tied to PYITE's open issue #1805, the bandwidth manager on container
nodes. If a later PYITE version gives the nodes those settings, the agent will enable the feature,
and this Part becomes a measurement: `cilium-dbg bpf bandwidth list` showing perf-client's 50M,
and a run that stays under it.

</details>

```quiz
question: "The Helm values turn the bandwidth manager on. Why is perf-client still not limited?"
choices:
  - text: "The agent needs host-wide kernel settings that this container node doesn't have, so it turned the feature off"
    correct: true
    why: "The warning names the missing file, /proc/sys/net/core/default_qdisc."
  - text: "Kubernetes enforces the annotation, so Cilium leaves it alone"
    why: "Kubernetes itself doesn't enforce it; a network plugin has to."
  - text: "The limit applies only to new connections"
    why: "Nothing was written to the map at all: `cilium-dbg bpf bandwidth list` is empty."
```

## Part 6 — BIG TCP

**Why.** Every packet costs the stack the same work, whatever its size. BIG TCP lets the stack "prepare larger GSO (transmit) and GRO
(receive) packets", generic segmentation offload and generic receive offload: for IPv4 up to 192
kilobytes (KB) instead of 64 KB,
so fewer, bigger packets pass through it.

Its requirements in Cilium's tuning guide are Linux 6.3
or later (these nodes run 6.8), eBPF host routing, kube-proxy replacement, eBPF masquerading,
"tunneling and encryption disabled", and among real network cards mlx4, mlx5 or ice. This cluster
runs WireGuard, so it goes first, with its own run, so that BIG TCP is compared with a run that
differs from it only in BIG TCP.

**Where the 64 KB limit comes from.** The length of an IP packet is held in a 16-bit field, which can't express more. Jonathan Corbet notes that this must have looked enormous when the protocols were designed. On a 100 Gbit/s card with ordinary frames, though, a processor has about 120 nanoseconds for each packet. BIG TCP gets past the field inside the machine ([Corbet, "Going big with TCP packets", 2022](https://lwn.net/Articles/884104/)).

For IPv4, Cilium's guide says the length is set to zero while the packet is in the stack, and the proper length is set again before the packet goes on the wire. The guide adds that no change to the interface's maximum packet size is needed, so no switch or router has to agree to it ([Cilium: tuning guide](https://docs.cilium.io/en/v1.20/operations/performance/tuning/)).

<details class="deeper"><summary>Going deeper: who wrote BIG TCP</summary>

BIG TCP is the work of Eric Dumazet and Coco Li ([Corbet, "Going big with TCP packets", 2022](https://lwn.net/Articles/884104/)).

</details>

```show
title: Fewer, bigger packets
text: WireGuard off, then BIG TCP on, with a run after each.
simulate:
  - caption: "Task 6: WireGuard off. Pod traffic crosses the fabric in plain text; the run shows the cost of WireGuard on this machine."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "plain", color: "#e8590c"}
  - caption: "Task 7: BIG TCP on. The agent raises eth1's IPv4 GSO and GRO limits; the perf pods, created again, get them on their own devices."
    ports:
      w1:eth1: {text: "gso_ipv4_max_size", tone: info}
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "bigger segments", color: "#2f9e44"}
```

**Predict.** Which device limit in `ip -d link show` will change, and on which devices?

**Task 6.** Upgrade without `wireguard.yaml`, read w1's encryption line, and save a run.

```bash on:cp
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=450s
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl -n kube-system exec $a -c cilium-agent -- cilium-dbg status | grep '^Encryption' | tee /root/run-plain.txt
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c $s -n 200M; done | tee -a /root/run-plain.txt
grep receiver /root/run-plain.txt
```

```text
Encryption:              Disabled
Connecting to host 10.42.4.98, port 5201
[  4] local 10.42.2.54 port 42432 connected to 10.42.4.98 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  4]   0.00-1.00   sec   153 MBytes  1.28 Gbits/sec   33    932 KBytes
[  4]   1.00-2.00   sec  46.9 MBytes   393 Mbits/sec    1    932 KBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  4]   0.00-2.00   sec   200 MBytes   839 Mbits/sec   34            sender
[  4]   0.00-2.00   sec   200 MBytes   838 Mbits/sec                  receiver

iperf Done.
```

```text
[  4]   0.00-2.00   sec   200 MBytes   838 Mbits/sec                  receiver
[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver
[  4]   0.00-2.00   sec   200 MBytes   838 Mbits/sec                  receiver
```

**Task 7.** Upgrade with BIG TCP, create the perf pods again, read the agent's line and the
devices' limits, and save a run.

```bash on:cp
cat /root/k8s/dp-bigtcp.yaml
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml -f /root/k8s/dp-bigtcp.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=450s
kubectl delete pod perf-client perf-server --wait=true
kubectl apply -f /root/k8s/perf.yaml
kubectl wait --for=condition=Ready pod/perf-server pod/perf-client --timeout=300s
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl -n kube-system exec $a -c cilium-agent -- cilium-dbg status | grep 'BIG TCP' | tee /root/run-bigtcp.txt
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c $s -n 200M; done | tee -a /root/run-bigtcp.txt
grep receiver /root/run-bigtcp.txt
```

```bash on:w1
ip -d link show dev eth1 | grep -oE '(gso|gro)_ipv4_max_size [0-9]+'
```

```text
IPv4 BIG TCP:            Enabled   [196608]
IPv6 BIG TCP:            Disabled
Connecting to host 10.42.4.90, port 5201
[  4] local 10.42.2.245 port 34936 connected to 10.42.4.90 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  4]   0.00-1.00   sec   200 MBytes  1.68 Gbits/sec  217    434 KBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec  217            sender
[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver

iperf Done.
```

```text
/root/run-plain.txt:[  4]   0.00-2.00   sec   200 MBytes   838 Mbits/sec                  receiver
/root/run-plain.txt:[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver
/root/run-plain.txt:[  4]   0.00-2.00   sec   200 MBytes   838 Mbits/sec                  receiver
/root/run-bigtcp.txt:[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver
/root/run-bigtcp.txt:[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver
/root/run-bigtcp.txt:[  4]   0.00-1.00   sec   200 MBytes  1.67 Gbits/sec                  receiver
```

```text
gso_ipv4_max_size 196608
gro_ipv4_max_size 196608
```

### What happened

With BIG TCP on, the agent reports `IPv4 BIG TCP: Enabled [196608]`, and eth1 and perf-client's new
device have `gso_ipv4_max_size 196608` (65536 before). Its three runs gave 1.67 Gbits/sec each:
the same as the fastest runs of every other case here, so this lab measured no gain from it.

<details class="deeper"><summary>Going deeper: the runs without WireGuard, and what 200 MB can't show</summary>

With `wireguard.yaml` left out, w1's agent reports `Encryption: Disabled`. The three runs without
WireGuard gave 838 Mbits/sec, 1.67 Gbits/sec and 838 Mbits/sec: the same pattern as netkit's, a
one-second run, or a run with a pause before its last megabytes. They show more retransmitted
segments (0 to 172 per run) than the veth and netkit runs with WireGuard (0 to 11), and the BIG TCP
runs 37 to 274.

The tuning guide's case for BIG TCP is fewer passes through the stack for the same
data. The fastest run of each case moved 200 MB in one second, so this sample can't separate
them; what the Part does show is the requirement list at work (WireGuard had to go) and the
limits the agent sets.

</details>

```quiz
question: "BIG TCP is on. Which pods get the larger limits on their devices?"
choices:
  - text: "Pods created after the upgrade; the tuning guide says pods must be restarted"
    correct: true
    why: "That's why Task 7 creates the perf pods again; eth1, the node's own device, changes at once."
  - text: "Every running pod at once"
    why: "A running pod's device keeps the limits it was created with."
  - text: "None: BIG TCP only changes the node's eth1"
    why: "perf-client's device shows gso_ipv4_max_size 196608 after it was created again."
```

## Part 7 — XDP acceleration for NodePort

**Why.** With `loadBalancer.acceleration: native`, Cilium handles NodePort and LoadBalancer
traffic in an XDP program in the driver of the node's direct routing device, before the kernel's
own receive path. The `ebpf-observe-xdp` lab attaches an XDP program to a veth by hand; here the
device is w1's eth1, a veth too, at containerlab's 9500-byte maximum transmission unit (MTU).

**What the earlier hook buys.** A request for a backend on another node only passes through this one. Cilium can handle such a packet at the earliest point in software, in the network driver, and reflect it back out before any expensive operation higher up the stack ([Cilium 1.8 release post](https://cilium.io/blog/2020/06/22/cilium-18/)).

The condition is in the word driver: this only works if the driver supports it, for the way the device is configured. The effect is that it is worth testing on each type of hardware you own before turning it on everywhere.

<details class="deeper"><summary>Going deeper: since when Cilium works at XDP</summary>

Cilium has handled Services at the XDP layer since version 1.8 (June 2020), a contribution of Daniel Borkmann's, who also co-wrote netkit ([Cilium 1.8 release post](https://cilium.io/blog/2020/06/22/cilium-18/)).

</details>

```show
title: NodePort in the driver
text: XDP acceleration on w1's eth1, a veth.
simulate:
  - caption: "Until now, client's NodePort request reached w1's eth1 and Cilium's tc program, after the kernel built its packet buffer."
    send:
      - {path: [client, leaf2, spine1, leaf1, w1], label: "NodePort", color: "#1c7ed6"}
  - caption: "With acceleration, the agent attaches its XDP program to eth1, so the veth driver runs it on arrival. Whether the driver accepts it is what this Part finds out."
    ports:
      w1:eth1: {text: "XDP?", tone: warn}
```

**Predict.** Will w1's agent come up with XDP acceleration on eth1?

**Task 8.** Upgrade with `dp-xdp.yaml` on top of Task 7's state, save what w1's agent logs about
XDP, then upgrade back without it and wait until every agent is Ready.

```bash on:cp
cat /root/k8s/dp-xdp.yaml
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml -f /root/k8s/dp-bigtcp.yaml -f /root/k8s/dp-xdp.yaml
kubectl -n kube-system get pods -l k8s-app=cilium -o wide
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl -n kube-system logs $a -c cilium-agent --previous | grep -i xdp | tee /root/run-xdp.txt
```

Repeat `get pods` for a minute or two, until w1's agent has restarted at least once; `--previous`
reads the log of the container that stopped. Then the same upgrade without `dp-xdp.yaml`, which
puts `loadBalancer.acceleration` back to its default, `disabled`:

```bash on:cp
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml -f /root/k8s/dp-bigtcp.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=330s
kubectl -n kube-system get pods -l k8s-app=cilium -o wide
```

```bash on:w1
cilium-dbg status --verbose | grep -i xdp
ip -d link show dev eth1 | head -n 3
```

```bash on:leaf1
ip link show dev eth2 | head -n 1
```

```text
time=2026-12-26T12:47:33.681544164Z level=info msg="Determined final XDP mode" module=agent.datapath.datapath-xdp-config accelarationMode=native mode=xdpdrv
time=2026-12-26T12:47:46.842804902Z level=info msg="No existing link found for program" module=agent.datapath.loader link=/sys/fs/bpf/cilium/devices/eth1/links/cil_xdp_entry progName=cil_xdp_entry
time=2026-12-26T12:47:48.843816271Z level=fatal msg="Failed to compile XDP program" module=agent.datapath.loader error="attaching XDP program to interface eth1: attaching XDP program: attaching program cil_xdp_entry using bpf_link: failed to attach link: create link: numerical result out of range"
time=2026-12-26T12:47:51.623237966Z level=info msg="Determined final XDP mode" module=agent.datapath.datapath-xdp-config accelarationMode=native mode=xdpdrv
  XDP Acceleration:      Native
```

```text
NAME           READY   STATUS    RESTARTS   AGE     IP             NODE   NOMINATED NODE   READINESS GATES
cilium-cr22t   1/1     Running   0          2m15s   192.168.1.11   w1     <none>           <none>
cilium-m4hjd   1/1     Running   0          2m10s   192.168.2.12   w2     <none>           <none>
cilium-mwshp   1/1     Running   0          2m14s   192.168.1.10   cp     <none>           <none>
```

```text
  XDP Acceleration:      Disabled
```

```text
24579: eth1@if24580: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default
    link/ether aa:c1:ab:8a:33:fa brd ff:ff:ff:ff:ff:ff link-netnsid 1 promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535
    veth addrgenmode eui64 numtxqueues 4 numrxqueues 4 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 196608 gro_ipv4_max_size 196608
```

```text
24576: eth2@if24575: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue master br0 state UP mode DEFAULT group default
```

### What happened

The agent on w1 chose native mode (`mode=xdpdrv` in the log) and failed to attach its program to
eth1: `create link: numerical result out of range`, then `level=fatal`, so the agent stopped and
was restarted. "Numerical result out of range" is the text for the error number `ERANGE`. In Linux
6.8's veth driver, attaching XDP returns `ERANGE` with the message "Peer MTU is too large to set
XDP" when the peer's MTU doesn't fit one memory page with XDP's headroom; eth1's peer, leaf1's
eth2, runs at 9500 bytes.

<details class="deeper"><summary>Going deeper: back to a healthy cluster, and why the MTU stays</summary>

The status line from the restarted agent still named the configured mode, `Native`, before the
second upgrade removed it.

After the upgrade without `dp-xdp.yaml`, all three agents are `Running` and `1/1` again, and w1's
status says `XDP Acceleration: Disabled`. The `ebpf-observe-xdp` lab met the same limit attaching
its own program, and runs its local area network (LAN) at 1500 bytes for that reason. This lab keeps 9500: lowering the
MTU of the fabric's links would change every earlier measurement in this series.

</details>

```quiz
question: "Why did w1's agent stop with XDP acceleration on?"
choices:
  - text: "The veth driver refuses native XDP when the peer's MTU is larger than fits one page, and the agent treats a failed attach as fatal"
    correct: true
    why: "The log shows numerical result out of range (ERANGE), the veth driver's error for a peer MTU that is too large."
  - text: "XDP acceleration needs WireGuard"
    why: "WireGuard was already off; the error is about attaching to eth1."
  - text: "Cilium 1.20 has no XDP acceleration"
    why: "It has: the agent determined native mode and tried to attach."
```

Bottleneck Bandwidth and Round-trip propagation time (BBR), the congestion control the tuning guide pairs with the bandwidth manager for pods, can't be
tried here: it needs the bandwidth manager, which Part 5 showed disabled on these container nodes
(PYITE issue #1805).

## Summary

- Compare only runs made the same way, on the same lab, one after the other. Three short runs of each case were enough to show how much they vary.
- eBPF host routing passes pod packets past iptables and the upper part of the node's network stack. In this lab's run, all three legacy runs were slower.
- netkit runs Cilium's program inside the pod's device. A pod keeps the device it was created with, so every pod on the pod network had to go and come back.
- With Direct Server Return, the backend's node answers the client itself. Your capture showed the requests on the spine, and none of the replies.
- The backend must be told which Service address to answer from. Here that travels in an IP option, which needs native routing.
- The bandwidth manager needs kernel settings that container nodes don't have, so the agent turned it off and said why in its log.
- BIG TCP lets the stack handle larger packets inside the machine. It needs encryption off, and this lab measured no gain from it.
- Native XDP depends on the driver. Here the peer link's maximum packet size (MTU) was too large for it, and the agent stopped.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Baseline | The run that every later run is compared with | Part 1 — A baseline run on veth |
| eBPF host routing | Pod packets handed on in eBPF, past iptables and the upper host stack | Part 2 — eBPF host routing against legacy |
| netkit | A device pair whose eBPF program runs in its own transmit function | Concepts for this lab |
| Direct Server Return (DSR) | The backend's node answers the client directly, from the Service address | Concepts for this lab |
| Dispatch | How the first node tells the backend's node which address the client used | Concepts for this lab |
| Bandwidth manager | Cilium's enforcement of a pod's declared sending rate | Concepts for this lab |
| Earliest Departure Time (EDT) | A time stamp on each packet that says when it may leave | Concepts for this lab |
| BIG TCP | Larger packets inside the machine, with the proper length set before the wire | Part 6 — BIG TCP |
| XDP acceleration | Handling NodePort traffic in the network driver, before the kernel's own receive path | Part 7 — XDP acceleration for NodePort |

## Verify

```console
labctl check cilium-fabric-datapath-options
```

## Security lens

- In DSR mode the forwarded request between nodes isn't encrypted by WireGuard in this dispatch
  mode. Notice it: capture on spine1's eth1 during Part 4's requests. Stop it: Geneve dispatch, or
  `snat` for traffic that must stay encrypted.
- A pod with no egress annotation has no limit, and here no pod has one, because the agent turned
  the feature off. Notice it: `cilium-dbg status` says `BandwidthManager: Disabled`, and
  `cilium-dbg bpf bandwidth list` shows only the pods whose limit is enforced. Stop it: run the
  feature on nodes that have their own kernel, and require the annotation with an admission policy.

## Further consideration

1. netkit and DSR change where work happens. Which of your runs would you repeat to be sure a
   difference isn't noise, and how many times?
2. With DSR, the node that took the request doesn't see the reply. What does that mean for its
   connection tracking, and for troubleshooting from that node?

## Reference

- [Cilium 1.20: tuning guide](https://docs.cilium.io/en/v1.20/operations/performance/tuning/): netkit (`bpf.datapathMode`, Linux 6.8, eBPF host routing, kube-proxy replacement and eBPF masquerading needed, no in-place switch), the bandwidth manager (Concepts, Part 3); eBPF host routing "to fully bypass iptables and the upper host stack", `bpf.hostLegacyRouting` (Part 2); IPv4 BIG TCP (`enableIPv4BIGTCP`, Linux 6.3, "tunneling and encryption disabled", mlx4, mlx5 and ice, 192 KB, pods restarted) (Part 6); XDP acceleration (`XDP Acceleration` in `cilium-dbg status --verbose`) (Part 7); BBR needs the bandwidth manager (Part 7)
- [Cilium v1.20.6, `pkg/datapath/connector/config.go`](https://github.com/cilium/cilium/blob/v1.20.6/pkg/datapath/connector/config.go): "netkit devices cannot be used with --enable-host-legacy-routing=true" (Parts 2, 3)
- [errno(3)](https://man7.org/linux/man-pages/man3/errno.3.html): `ERANGE` (Part 7); [glibc `sysdeps/gnu/errlist.h`](https://github.com/bminor/glibc/blob/master/sysdeps/gnu/errlist.h): its message, "Numerical result out of range" (Part 7)
- [Linux v6.8, `drivers/net/veth.c`](https://github.com/torvalds/linux/blob/v6.8/drivers/net/veth.c): `veth_xdp_set`, "Peer MTU is too large to set XDP" when the peer's MTU doesn't fit one page (Part 7)
- [Kernel Newbies: Linux 6.7](https://kernelnewbies.org/Linux_6.7): netkit, the "bpf programmable net device", added in 6.7 (Concepts)
- [Linux v6.8, `drivers/net/netkit.c`](https://github.com/torvalds/linux/blob/v6.8/drivers/net/netkit.c): programs in the device's transmit function (Concepts)
- [Cilium 1.20: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/): `loadBalancer.mode` `snat` and `dsr`, the Cilium-specific IPv4 option, "will not work in Encapsulation mode", `Mode:` in `cilium-dbg status --verbose` (Concepts, Part 4); `loadBalancer.acceleration` `native`, `best-effort` and `disabled`, on the direct routing device (Part 7)
- [Cilium 1.20: bandwidth manager](https://docs.cilium.io/en/v1.20/network/kubernetes/bandwidth-manager/): `kubernetes.io/egress-bandwidth`, EDT and eBPF, `bandwidthManager.enabled`, `cilium-dbg status | grep BandwidthManager`, `cilium-dbg bpf bandwidth list`, the limitation for nested network namespace environments like Kind (Concepts, Part 5)
- [Cilium 1.20: Layer 3 policy](https://docs.cilium.io/en/v1.20/security/policy/layer3/): the `cluster` and `world` entities, `fromCIDR` (Part 4)
- [Cilium 1.20: policy intro](https://docs.cilium.io/en/v1.20/security/policy/intro/): every rule allows what it matches, so two policies add up (Part 4)
- [Cilium 1.20: WireGuard transparent encryption](https://docs.cilium.io/en/v1.20/security/network/encryption-wireguard/): DSR traffic not encrypted outside Geneve dispatch (Concepts, Security lens)
- [iperf3 manual](https://software.es.net/iperf/invoking.html): `-s`, `-c`, `-n`, `-t`, port 5201, the sender and receiver summary (Concepts, Part 1)
- [tc-fq(8)](https://man7.org/linux/man-pages/man8/tc-fq.8.html): the fair queue discipline and packet departure times (Concepts)
- Jonathan Corbet, [The BPF-programmable network device](https://lwn.net/Articles/949960/), LWN.net, November 6, 2023: two passes through a stack, redirecting at transmit time, merged for 6.7 (Concepts, Part 3 fold)
- [Cilium blog: Cilium 1.9](https://cilium.io/blog/2020/11/10/cilium-19/), November 10, 2020: eBPF host routing and why packets used to climb the host's stack; the bandwidth manager, token buckets and the shared lock (Concepts)
- [tc-tbf(8)](https://man7.org/linux/man-pages/man8/tc-tbf.8.html), Linux manual page: the Token Bucket Filter queues packets waiting for tokens (Concepts)
- Eric Dumazet, [tcp: switch to Early Departure Time model](https://lwn.net/Articles/766564/), patch posting of September 21, 2018, LWN.net: Van Jacobson's talk at Netdev 0x12 and the change to TCP and the fair queue (Concepts, "Going deeper: where departure times came from")
- Jonathan Corbet, [Going big with TCP packets](https://lwn.net/Articles/884104/), LWN.net, February 14, 2022: the 16-bit length field, 120 nanoseconds per packet, Eric Dumazet and Coco Li's patches (Part 6 and its fold)
- [Cilium blog: Cilium 1.8](https://cilium.io/blog/2020/06/22/cilium-18/), June 22, 2020: Service handling at the XDP layer (Part 7 and its fold)
