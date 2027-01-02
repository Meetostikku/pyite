# Cilium troubleshooting

## Introduction

**What this lab is about.** `cilium-primer` tells Cilium's story: an open-source network plugin for Kubernetes that writes its rules for a pod's identity and does its work in small extended Berkeley Packet Filter (eBPF) programs in the Linux kernel. The `cilium-fabric` series built a cluster with it one feature at a time, and saw each feature working.

**The problem.** A running cluster doesn't come with a list of what changed. When users report that something stopped working, you have their reports, the cluster as it is now and the tools the module taught: `kubectl`, `cilium-dbg` in the agent, Hubble's flows, the routers' own view and packet captures. The work is to go from a symptom to its cause with evidence, fix it at the cause, and prove the fix from the side that reported it.

**Where this lab fits.** This is the last lesson of the Cilium module, after `cilium-primer` and the seven labs of the `cilium-fabric` series, from `cilium-fabric-install` to `cilium-fabric-datapath-options`. It runs the same three-node cluster in two racks, and it has three tickets to work.

## Before you start

- The `cilium-fabric` series built this exact cluster step by step: Cilium 1.20.6 installed with Helm, native routing with the Border Gateway Protocol (BGP) to the leaves, kube-proxy replacement, Hubble and WireGuard.
- `cilium-primer` explains Cilium's parts, its datapath and its routing modes in plain words.
- You should be able to read a routing table, a BGP summary on an FRR router and a short packet capture.

This lab explains again everything it uses.

## Scenario

You run the pod network of a three-node k3s cluster in two racks of a small FRR leaf-spine fabric.
The platform team built it as in the `cilium-fabric` series: Cilium 1.20.6 installed with Helm from
the chart and values in the node image, plus the site's own settings file, `/root/cluster.yaml` on
cp.

Pods are natively routed: each node's BGP speaker announces its pod range to its rack's leaf,
and each node routes the pod network through its leaf. The design encrypts pod traffic between
nodes with WireGuard, and the release was installed that way. There is no kube-proxy. The shop
runs as two web pods in rack 2 behind a Service with NodePort 30080. This week three tickets came in:

1. **Ticket 1, team operations:** "Since rack 2's node was rebuilt, our test pod `a` in rack 1 can't reach the shop's pods on w2 at all. The shop pods themselves are `Running` and answer on w2."
2. **Ticket 2, team shop:** "Users on the client Local Area Network (LAN) can't open the shop at `http://192.168.1.11:30080/` or on any other node's port 30080. It just times out."
3. **Ticket 3, team security:** "The design says pod traffic between the racks is encrypted, and it was at the acceptance test. Our capture on spine1 this week shows pod `a`'s requests to the shop in clear text."

Cilium and the tickets' workloads are set up in the background a minute or two after the nodes
register (the log is `/var/log/pyite-tickets.log` on cp). Your job: find each fault at its cause,
fix it there, and confirm the fix from the side that reported it. Every fault is a real
misconfiguration of the kind a platform team makes; no image, program or pod definition is broken.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `spine1` | FRR spine, Autonomous System (AS) 65001 | `eth1` `10.0.1.1/31` → leaf1, `eth2` `10.0.2.1/31` → leaf2 | external BGP to both leaves |
| `leaf1` | FRR leaf, rack 1, AS 65101 | `eth1` → spine1; `br0` `192.168.1.1/24` (cp, w1, reg) | peer group `K8S` (remote AS 64512) for cp and w1, inbound route map `K8S-IN` |
| `leaf2` | FRR leaf, rack 2, AS 65102 | `eth1` → spine1; `eth2` `192.168.2.1/24` (w2), `eth3` `192.168.20.1/24` (users) | peer group `K8S` for w2, inbound route map `K8S-IN` |
| `cp` | k3s control plane, rack 1 (`topology.kubernetes.io/zone=rack1`) | `eth1` `192.168.1.10/24` | `kubectl`, `helm`, `cilium`, `hubble` |
| `w1` | worker, rack 1 (`zone=rack1`) | `eth1` `192.168.1.11/24` | pod `a` |
| `w2` | worker, rack 2 (`zone=rack2`) | `eth1` `192.168.2.12/24` | the shop's pods (`app=web`) |
| `reg` | lab registry | `eth1` `192.168.1.5/24` | Cilium's images on port 5000 |
| `client` | a user's machine | `eth1` `192.168.20.100/24` | — |

The BGP configuration is two `CiliumBGPClusterConfig`s, `rack1` and `rack2`, each selecting its
rack's nodes by the zone label and peering with that rack's leaf, one `CiliumBGPPeerConfig`
(`fabric`) and one `CiliumBGPAdvertisement` (`pod-cidrs`, type `PodCIDR`).

> **What's real here.** k3s, containerd, Cilium 1.20.6, Hubble, WireGuard and FRR 10.4 are the real programs, and every command works as on real machines. What differs is where they run: every node is a privileged container in PYITE's virtual machine, and the nodes share its Linux kernel.

## Concepts for this lab

### Cilium's parts, by symptom

<!-- leak-ok: cilium-dbg -->

| Symptom | Look first at | With |
|---|---|---|
| pods on one node can't be reached from another rack | that node's BGP session and what it announces; the fabric's routes | `cilium bgp peers`, `cilium bgp routes advertised ipv4 unicast`, `show bgp ipv4 unicast summary` on the leaf, `show ip route` on the spine |
| a Service answers from some places and not others | the Service map on the node that receives the request; the agent's kube-proxy replacement state | `cilium-dbg service list`, `cilium-dbg status --verbose` |
| traffic between nodes isn't encrypted | the wire between the racks; the agent's encryption state; the release's values and revisions | `tcpdump` on spine1, `cilium-dbg status`, `helm get values`, `helm history` |
| a pod or node unreachable from some places only | the node's own routes toward the other racks; the leaf's route map; the endpoint's state on its node | `ip route` on the nodes, `show bgp ipv4 unicast neighbors <address> received-routes` on the leaf, `cilium-dbg endpoint list` |
| anything dropped | where and why the datapath dropped it | `hubble observe --verdict DROPPED` through Relay; on one node, `cilium-dbg monitor --type drop` |
| behavior changed after a change of configuration | what the agents run with now, against what they ran with before | `cilium-dbg status --verbose` on each node, `kubectl -n kube-system get configmap cilium-config -o yaml`, `helm history`, `helm get values --revision <n>` |

**What each part takes with it when it fails.** Knowing this saves you from looking in the wrong place:

- **The operator** does the work that is needed once per cluster and is not in the path of any packet, so its absence shows up as new things not happening, such as new addresses being handed out late ([Cilium: component overview](https://docs.cilium.io/en/v1.20/overview/component-overview/)).
- **The agent** can be down while the datapath stays active ([Cilium: BGP operation guide](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/)), so traffic that already flows goes on, but the node can learn nothing new until the agent is back.
- **Hubble Relay** was added to gather what each node's Hubble records; before it, Hubble operated on a per-node basis ([Cilium 1.8 release post](https://cilium.io/blog/2020/06/22/cilium-18/)), so without it each node can still be asked about its own flows.

So first ask whether existing traffic has stopped or only new things fail.

### Who decides what

| Setting | Comes from | Read when |
|---|---|---|
| which nodes run a BGP instance, and their peers | the `CiliumBGPClusterConfig`'s `nodeSelector` against the nodes' labels | at once: the agents watch the resources |
| what the leaf accepts | the leaf's route map `K8S-IN` | at once for new updates |
| Cilium's features (Service handling, encryption) | the Helm release: the chart, the base values, the state files and `/root/cluster.yaml`, rendered into the `cilium-config` ConfigMap | by each agent when it starts; `helm upgrade` changes the ConfigMap and the chart's `rollOutCiliumPods` restarts the agents |

### Reading a Helm release

A Helm *release* is one installed copy of a chart, and every install or upgrade of it makes a new
numbered *revision*. Four commands read it, all with `-n kube-system`, the namespace the release
lives in:

- `helm history cilium` lists the revisions: number, time, status and a description.
- `helm get values cilium` shows the values the current revision was given, every `-f` file and
  `--set` merged into one; `--all` adds the chart's defaults, and `--revision <n>` shows an earlier
  revision's instead.
- `helm get manifest cilium` shows what the revision rendered: the Kubernetes objects, among them
  the `cilium-config` ConfigMap the agents read.
- `helm upgrade cilium <chart> -f <file> …` renders a new revision from the chart and the values on
  its own command line, the later file winning where two set the same key, and a key no file sets
  taking the chart's default. Helm's page lists the flags that carry an earlier revision's values
  forward instead, `--reuse-values` and `--reset-then-reuse-values`.

Comparing two revisions' values (`diff <(helm get values cilium -n kube-system --revision 1) <(helm
get values cilium -n kube-system --revision 2)`, where `<( )` hands each command's output to `diff`
as a file) shows what changed between them; reading the ConfigMap shows what the agents run with
now.

### Watching drops on one node

`cilium-dbg monitor` prints the events the datapath sends to the agent on its own node; `--type
drop` keeps only the drop notifications, each with the packet's addresses, the endpoint and the
reason. It reads the node's own events, needs no Hubble, and runs until you stop it (Ctrl-C), so
start it, reproduce the symptom, then read. Where Hubble shows `DROPPED`, the same notification
is behind it.

**Why a drop here has a reason.** On many systems a dropped packet simply disappears. Cilium's programs know which pods they are dealing with, so when they refuse a packet they can report who, where and why. Hubble, announced in 2019, was built on Cilium and eBPF; among the questions it set out to answer are whether communication is failing, why, and which connections were blocked by policy ([Announcing Hubble, 2019](https://cilium.io/blog/2019/11/19/announcing-hubble/)).

Turn it around as well: if a packet vanishes and no node reports a drop, that is a finding too. The packet may never have reached Cilium, or may have been lost after leaving it.

### Reading the wire

On spine1, `tcpdump -ni eth1 -c 6 'icmp or udp port 51871'` prints six packets on the link to
leaf1 that are either Internet Control Message Protocol (ICMP) or WireGuard (User Datagram
Protocol, UDP, port 51871). Encrypted pod traffic shows only node addresses and UDP 51871; plain
pod traffic shows the pods' own addresses and what they carry.

## How to work a ticket

The **Tests** panel has a scenario for each kind of evidence: **Cilium on w1**, **BGP from Cilium's side**, **BGP on leaf2** and **Dropped flows**.

```mermaid
flowchart TD
  A[Reproduce from the side that reported it] --> B{Do the pods' addresses answer from the same node?}
  B -- No --> C[The pod and its endpoint: kubectl describe, cilium-dbg endpoint list]
  B -- Yes --> D{From another rack?}
  D -- No --> E[BGP: cilium bgp peers, the leaf's summary, the spine's routes]
  D -- Yes --> F{Through the Service or NodePort?}
  F -- No --> G[cilium-dbg service list and status on the receiving node]
  F -- Yes --> H{Encrypted on the wire?}
  H -- No --> I[tcpdump on spine1; Encryption in cilium-dbg status; helm history]
  E --> J[Fix the cause where it lives]
  G --> J
  I --> J
  J --> K{Read at once, or by agents or pods when they start?}
  K -- start --> L[helm upgrade; recreate what keeps the old value]
  K -- at once --> M[Test again from the reporting side]
  L --> M
```

1. Reproduce it from the side that reported it, and note the exact symptom.
2. Narrow it by layer: the pod itself, the routes between racks, the Service, the encryption.
3. Read both ends: Cilium's view and the fabric's.
4. Compare things built from one plan: two racks, two leaves, three nodes with the same start script, the resources and the revisions of one release. A difference is worth a look, though not every difference is a fault.
5. Fix the cause where it lives, change one thing at a time, and test again from the reporting side. Then check that the tickets you already closed stay closed.

## Part 1 — Ticket 1: rack 1 can't reach the shop's pods

**Why.** In native routing, a pod range is reachable from another rack only if every hop on the
way has a route to it: the sending node toward its leaf, the leaves and the spine toward the owning
node, and the owning node back. A broken link anywhere in that chain shows the same symptom from
pod a: no reply.

**How.** Reproduce from cp: `kubectl get pods -l app=web -o wide` for the pods' addresses, then
`kubectl exec a -- ping -c 2 <address>`. Follow the chain hop by hop: `ip route` on w1 and w2; the
sessions from Cilium's side, `cilium bgp peers`, and from each leaf's, `show bgp ipv4 unicast
summary`; what each node announces, `cilium bgp routes advertised ipv4 unicast`; what the leaves
accept, `show bgp ipv4 unicast neighbors <node address> received-routes` against `routes`; and what
the spine carries, `show ip route 10.42.0.0/16 longer-prefixes` on spine1.

The BGP resources
(`kubectl get ciliumbgpclusterconfigs,ciliumbgppeerconfigs,ciliumbgpadvertisements -o yaml`) and
the nodes (`kubectl get nodes --show-labels`) are what Cilium builds its sessions from.

```show
title: A node's pod range, from the node to the far rack
text: Every link in the chain a ping from rack 1 to w2's pods depends on, and where to read each.
simulate:
  - caption: "w2's agent runs a BGP instance from the cluster's BGP resources and opens a session to leaf2 (cilium bgp peers, the leaf's summary)."
    ports:
      w2:eth1: {text: "session?", tone: info}
  - caption: "w2 announces its PodCIDR, and leaf2's route map decides what it accepts (cilium bgp routes, the leaf's received-routes)."
    send:
      - {path: [w2, leaf2], label: "w2's /24", color: "#1c7ed6"}
  - caption: "leaf2 passes it to spine1, spine1 to leaf1. Now a ping from a on w1 can follow w1's route through leaf1 to w2."
    send:
      - {path: [leaf2, spine1, leaf1], label: "w2's /24", color: "#2f9e44"}
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "a → shop pod", color: "#2f9e44", at: 1.2}
```

**Predict.** cp and w1 each have an established session with leaf1. What does that already rule out
about the leaves, the peer config and the advertisement?

**Task 1.** Make both shop pods reachable from pod a. Fix the cause in Cilium's BGP resources;
change nothing on the leaves.

**Observe.** `cilium bgp peers` lists three established sessions; spine1 has three pod ranges; a's
ping to each shop pod gets its replies.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Nothing logged an error: a configuration that selects no node isn't wrong to Cilium, it is simply
empty. The leaf saw no session at all from w2, not a failed one, so neither side had anything to
complain about. Only following the pod range hop by hop showed where the chain stopped.

</details>

> **Think about it:** What check could the platform team run after every node rebuild to catch a node that runs pods but isn't on the fabric?

## Part 2 — Ticket 2: the NodePort doesn't answer

**Why.** This cluster has no kube-proxy. A NodePort request from outside arrives at a node's eth1,
and something on that node has to turn it into a request for a backend: the agent's program, a
policy on the backend, the backend's route back, or the fabric's path from the users' LAN can each
stop it, and each looks the same from client: a timeout.

**How.** Reproduce from client with `curl -s -m 3 http://192.168.1.11:30080/`, then compare from
inside: `kubectl exec a -- wget -qO- -T 3 http://web` on cp. On w1, `cilium-dbg service list`
shows every frontend the agent has: look for port 30080. `cilium-dbg status` and `cilium-dbg status
--verbose` show what the agent replaces of kube-proxy, and on which devices. `iptables-save | grep
-c KUBE-` confirms that nothing else is there to do it. `helm get values cilium -n kube-system` shows
what the release was given.

```show
title: A NodePort request on a cluster without kube-proxy
text: Where client's request must be caught.
simulate:
  - caption: "client sends a SYN to w1's address, port 30080. No process on w1 listens on that port."
    send:
      - {path: [client, leaf2, spine1, leaf1, w1], label: "SYN → w1:30080", color: "#e8590c"}
  - caption: "Only Cilium's program at tc on eth1 can turn it into a packet for a shop pod, and only if w1's Service map has a frontend for port 30080."
    ports:
      w1:eth1: {text: "frontend :30080?", tone: info}
  - caption: "With the frontend there, the request goes on to a shop pod on w2 and the reply comes back through w1."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "→ shop pod :80", color: "#2f9e44"}
```

**Predict.** If the page opens from pod a through the Service name but not from client through the
NodePort, which part of Service handling works and which doesn't?

**Task 2.** Make the shop open from client at port 30080 on every node. Fix the cause in Cilium's
configuration and apply it with Helm.

**Observe.** `cilium-dbg service list` on w1 has frontends for port 30080; client's `curl` gets a
shop pod's name.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The site file turned off the agents' handling of Services, kube-proxy replacement, on a cluster
built without kube-proxy. Traffic from pods inside still found its backends, because socket load
balancing and the pods' own path were enough for that test, but nothing took NodePort requests
arriving from outside. The agents read their configuration when they start, so the fix took effect
when `helm upgrade` changed the ConfigMap and the agents restarted.

</details>

> **Think about it:** Which check, run right after every Cilium upgrade, would have caught this before users did?

## Part 3 — Ticket 3: pod traffic in clear text

**Why.** A report of clear text on the wire can have several causes: the sending node's agent
not encrypting, the receiving node not known as a peer, the traffic taking a path that encryption
doesn't cover, or the capture itself seeing something other than pod traffic. The wire, each
agent's own status and the history of what the agents were given tell them apart.

**How.** Reproduce from the security team's side: on cp start `kubectl exec a -- ping -c 20 <a shop
pod's address>`, and on spine1 run the capture from **Reading the wire**. First make sure what the capture shows
is pod traffic (the pods' own addresses), not the nodes' own. On w1 and w2, `cilium-dbg status |
grep Encryption`, `cilium-dbg encrypt status` and `ip link show cilium_wg0` show whether each agent
encrypts and to which peers. On cp, read the release as in **Reading a Helm release**, and the
`cilium-config` ConfigMap.

```show
title: Pod a's ping to a shop pod, as spine1 sees it
text: The same packet, encrypted or not.
simulate:
  - caption: "With WireGuard on, a's packet goes into cilium_wg0 on w1 and leaves eth1 as UDP 51871 from w1's address to w2's."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "WireGuard UDP 51871", color: "#2f9e44"}
  - caption: "Without it, the same packet leaves with a's and the shop pod's own addresses, readable on every link."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "ICMP a → shop pod, plain", color: "#e03131"}
    ports:
      spine1:eth1: {text: "readable?", tone: warn}
```

**Predict.** Which of the causes in **Why** would show plain pod addresses on spine1 for traffic
from w1 to w2 but not from w2 to w1, and which would show them in both directions?

**Task 3.** Make pod traffic between the racks encrypted again. Fix the cause where it lives, apply
it with Helm, and confirm it from the wire.

**Observe.** `cilium-dbg status` on w1 shows `Encryption: Wireguard` with two peers; spine1's
capture has only UDP 51871 between node addresses; pod a still reaches the shop.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Given files, `helm upgrade` doesn't reuse the earlier revision's values: each upgrade is rendered
from the chart and the files it is given. The command in the site file's header left out
`wireguard.yaml`, and the revision made with it turned encryption back to the chart's default, off.
Nothing broke, so nobody noticed until the security team's capture. A documented command that
leaves a file out does the same the next time anyone runs it, so the fix also corrects the header.

</details>

> **Think about it:** Where should the full upgrade command live, so that the next person to change the site file can't leave a file out?

## Summary

- Start from the side that reported the problem, and test from the same side again when you think it is fixed.
- Narrow it by layer: the pod itself, the routes between the racks, the Service, the encryption. Read both ends of each layer.
- Each of Cilium's parts fails in its own way. First ask whether existing traffic has stopped or only new things fail.
- Some settings take effect at once and others only when an agent starts, so know where a setting is read before you judge a change.
- A Helm release keeps numbered revisions, each with its own values. The configuration in the cluster shows what the agents run with now.
- When Cilium drops a packet, it can say who, where and why. If no node reports a drop, that is a finding too.
- A capture between the racks shows what the traffic really looks like there.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Datapath | The programs and maps on a node that handle its packets, even while the agent is down | Cilium's parts, by symptom |
| Route map | The leaf's rule for which announcements it accepts | Who decides what |
| Release | One installed copy of a chart | Reading a Helm release |
| Revision | One numbered install or upgrade of a release | Reading a Helm release |
| Rendered objects | The Kubernetes objects a revision produced from the chart and its values | Reading a Helm release |
| Drop notification | The datapath's event for a packet it refused, with the reason | Watching drops on one node |
| Reporting side | The place where the ticket's symptom was seen | How to work a ticket |

## Verify

```console
labctl check cilium-troubleshooting
```

## Security lens

- Who can write `CiliumBGPClusterConfig`s can take any node off the fabric, or put one on it with
  other peers. Keep that right to the platform team, and keep the resources in version control.
- The site file on cp changes every agent at the next upgrade. Treat it like code: reviewed, in
  version control, and the same file for every cluster built from the same plan.
- Encryption that turns itself off fails silently: nothing stops working. Notice it with a
  recurring check of `cilium-dbg status` on every node, or a capture on the fabric, not with users'
  reports.

## Further consideration

1. Ticket 1 was found by a user. Which monitoring would have caught a node whose pods the fabric can't reach:
   a per-leaf prefix count, a probe from each rack to one pod per node, or `cilium bgp peers` in a
   health check? What does each miss?
2. Ticket 2 broke only traffic from outside. Which tests after an upgrade would cover each Service
   type, from inside and from outside the cluster?

## Reference

- [Cilium 1.20: BGP control plane](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane/), [configuration](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/) (`CiliumBGPClusterConfig` and its `nodeSelector`, `CiliumBGPPeerConfig`, `CiliumBGPAdvertisement`) and [operation](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/) (`cilium bgp peers`, `cilium bgp routes`) (Scenario, Concepts, Part 1)
- [Cilium 1.20: kube-proxy replacement](https://docs.cilium.io/en/v1.20/network/kubernetes/kubeproxy-free/): `kubeProxyReplacement`, the Service types it covers, `cilium-dbg service list`, `cilium-dbg status --verbose` (Concepts, Part 2)
- [Cilium 1.20: WireGuard transparent encryption](https://docs.cilium.io/en/v1.20/security/network/encryption-wireguard/): `cilium_wg0`, UDP 51871, pod-to-remote-pod encryption (Scenario, Part 3)
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): every value of the chart and its default (Concepts)
- [Cilium 1.20: inspecting flows with the Hubble CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/): `hubble observe --verdict DROPPED` (Concepts)
- [Cilium 1.20: cilium-dbg monitor](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_monitor/) (`--type drop`) and [troubleshooting, monitoring datapath state](https://docs.cilium.io/en/v1.20/operations/troubleshooting/) (Concepts)
- [Cilium 1.20: cilium-dbg encrypt status](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_encrypt_status/) (Part 3)
- [Helm: helm upgrade](https://helm.sh/docs/helm/helm_upgrade/) (`--reuse-values`, `--reset-then-reuse-values`), [helm get values](https://helm.sh/docs/helm/helm_get_values/) (`--all`, `--revision`), [helm get manifest](https://helm.sh/docs/helm/helm_get_manifest/), [helm history](https://helm.sh/docs/helm/helm_history/) (Concepts, Part 3)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-n`, `-i`, `-c`, filter expressions (Concepts, Part 3)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): `show bgp ipv4 unicast summary`, peer groups, route maps (Part 1)
- [Cilium 1.20: component overview](https://docs.cilium.io/en/v1.20/overview/component-overview/): the operator, "not in the critical path", and what waits while it is away (Concepts)
- [Cilium blog: Announcing Hubble](https://cilium.io/blog/2019/11/19/announcing-hubble/), November 19, 2019: the questions Hubble was built to answer (Concepts)
- [Cilium blog: Cilium 1.8](https://cilium.io/blog/2020/06/22/cilium-18/), June 22, 2020: Hubble Relay and the per-node Hubble before it (Concepts)
- [Cilium 1.20: BGP control plane operation guide](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/): "the datapath remains active even when the agent is down" (Concepts)
