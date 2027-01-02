# CNI troubleshooting

## Introduction

**What this lab is about.** Every pod on a Kubernetes node gets its network from the Container Network Interface (CNI), once, when its sandbox is made (`cni-primer`). The CNI contract splits the work: the runtime makes the namespace, and a plugin, an ordinary program run once per call, connects it to the network. The project keeps that contract narrow on purpose, concerned "only with network connectivity of containers and removing allocated resources when the container is deleted" ([CNI README](https://github.com/containernetworking/cni#what-is-cni)). Since Kubernetes 1.24 the kubelet never runs a plugin itself: the container runtime loads the plugins, and managing CNI is "no longer in scope for kubelet" ([Kubernetes: Network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/#installation)).

When that one call goes wrong, the owner of the pod sees only its symptom, and the cause sits in a few files and kernel objects on one node. This lab is practice in getting from the one to the other: reading what each layer wrote down, and fixing the cause where it lives.

**Where this lab fits.** This is the last lab of the CNI module. It uses the reference plugins and files of the `cni-plugins` series (`cni-plugins-by-hand`, `cni-plugins-chaining`) on a small two-node k3s cluster, with three tickets to solve.

## Before you start

- `cni-primer`: what a Container Network Interface (CNI) plugin is, the operations a runtime calls, configuration lists and IP address management (IPAM).
- The `cni-plugins` series, at least `cni-plugins-by-hand` and `cni-plugins-chaining`. There you run the reference plugins yourself, read their results and files, and build a list of several plugins. This lab uses the same plugins and files, and doesn't teach them again.
- `platform-kubernetes-pods`: pods, sandboxes and `kubectl describe pod`.

## Scenario

You run the pod network of a small two-node k3s cluster. The platform team chose to keep it plain: no network add-on, only the reference CNI plugins, one configuration list per node, and a static route on each node to the other node's pods. Three application teams moved onto it this week, and each has opened a ticket:

1. **Ticket 1, team edge:** "Our edge page is published on n2's port 8080, but `http://192.168.10.11:8080/` doesn't answer from the lab server. n2 shows Ready, and Kubernetes accepted our pod, but it never seems to start."
2. **Ticket 2, team shop:** "The shop Deployment on n1 asks for eight replicas, but shop only ever gets some of them ready. The others sit there and never come up. Our image didn't change."
3. **Ticket 3, team reports:** "Our probe pod on n1 can't fetch the page from the lab server, `http://192.168.10.20:8000/`. It just times out. Other people say lab is up and serving."

The tickets' pods live in three namespaces, `edge`, `shop` and `reports`, which n1 creates once both nodes are Ready (its log is `/var/log/pyite-tickets.log`). Your job: find each fault at its cause, fix it there, and confirm the fix from the side that reported it. Every fault is a real misconfiguration of the node's pod network, of the kind a platform team makes when it builds nodes by hand; no image, pod definition or Kubernetes object is broken.

Every Internet Protocol (IP) address below is fixed by the lab. All three nodes sit on one Local Area Network (LAN), the cluster LAN, whose switch is the Linux bridge `br0` on `lab`.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `n1` | k3s server (control plane and node) | `eth1` `192.168.10.10/24`; bridge `cni0` `10.42.0.1/24` | pods `10.42.0.0/24`; route to `10.42.1.0/24` via `192.168.10.11`; where you run `kubectl` |
| `n2` | k3s agent (node) | `eth1` `192.168.10.11/24`; bridge `cni0` `10.42.1.1/24` | pods `10.42.1.0/24`; route to `10.42.0.0/24` via `192.168.10.10` |
| `lab` | the cluster LAN's switch, and a server outside the cluster | `br0` `192.168.10.20/24` over `eth1` (to n1) and `eth2` (to n2) | web page on Transmission Control Protocol (TCP) port 8000; no route to the pod networks |

Services get ClusterIPs from `10.43.0.0/16`. The CNI network on both nodes is named `podnet`. The bridge `cni0` on each node is made by the bridge plugin the first time a pod needs it, so it doesn't exist until then.

> **What's real here.** k3s, containerd, the kubelet and the containernetworking reference plugins are the real programs, and every command works as on a real cluster. What differs is where they run: every node is a privileged container in PYITE's virtual machine, and the nodes share its Linux kernel.
>
> Each ticket's pods are pinned to the node the ticket names, and CoreDNS is kept on n1, so one open ticket doesn't spill into the others. k3s runs no network add-on of its own here (it was started with `--flannel-backend=none`), so the files below are the whole pod network.

## Concepts for this lab

### Who sets up a pod's network, in order

A pod's network is made once, when its sandbox is made, by four programs that hand the job down a chain. Knowing the chain tells you where each kind of error is written down.

1. The **kubelet** on the node decides the pod should run there. It asks the container runtime, over the Container Runtime Interface (CRI), to make the pod's sandbox: the network namespace (and the small `pause` container that holds it) that all the pod's containers will share.
2. **containerd**, the runtime, creates the namespace and then runs the node's CNI configuration on it. It reads a configuration list from its configuration directory (on these nodes, `/etc/cni/net.d`) and, for each plugin the list names, looks for an executable of that `type` in its plugin path (here `/opt/cni/bin`, the `CNI_PATH`). It runs them one after another with the command `ADD`, passing each the JavaScript Object Notation (JSON) result of the plugin before it (`prevResult`).
3. The **main plugin**, here `bridge`, makes a virtual Ethernet (veth) pair, puts one end in the pod as `eth0` and the other on the node's bridge `cni0`, and asks its IPAM plugin for an address.
4. The **IPAM plugin**, here `host-local`, picks a free address from the range it was given, writes it down on disk so nobody else gets it, and returns it with the routes the pod should have.

The CNI specification is strict about errors: if any plugin in the list returns an error, the runtime stops the chain and returns the error to its caller. containerd then tears the half-made sandbox down and tells the kubelet, which records a `FailedCreatePodSandBox` event on the pod and tries again a little later, over and over. From outside, that looks like a pod that is scheduled to a node and stays `ContainerCreating` for as long as the cause is there.

### Where each layer writes down what went wrong

| Layer | What you see | Where to read it |
|---|---|---|
| Kubernetes | the pod's phase, its node, its IP column | `kubectl get pods -A -o wide` on n1 |
| kubelet | the sandbox error, with the plugin's message in it | `kubectl -n <ns> describe pod <pod>` (the Events at the bottom), `kubectl get events -A --sort-by=.lastTimestamp`, and the node's `/var/log/k3s.log` |
| containerd | the same error, from the runtime's side | the node's `/var/lib/rancher/k3s/agent/containerd/containerd.log` |
| CNI configuration | what the node is told to run, in which order, with which settings | `cat /etc/cni/net.d/*` on the node |
| CNI plugins | what the node can run | `ls -l /opt/cni/bin` on the node |
| IPAM | which addresses are handed out, and to whom | `ls /var/lib/cni/networks/podnet` on the node |
| Data path | what a pod's packets look like on their way out and back | `ip route`, `ip link` (the Maximum Transmission Unit, MTU), `iptables -S` and `iptables -t nat -S` on the node, `tcpdump` on the node and on lab |

A plugin's error message names the plugin that failed and says why, in its own words. Read it whole before you touch anything: most CNI tickets are solved by taking one error message seriously.


### What a node's pod network is made of

Every pod network on a node is a handful of files and kernel objects, and a ticket is solved by checking them one by one against what the pods need. On these nodes they are:

| Piece | What it is | How to read it |
|---|---|---|
| The configuration list | `/etc/cni/net.d/*.conflist`: the network's `name`, then a `plugins` array run in order, each entry with a `type` (the file name of an executable) and its own settings; the main plugin's `ipam` section names the IPAM executable and its settings | `cat /etc/cni/net.d/*` and `jq . <file>` (jq also tells you if the JSON doesn't parse) |
| The plugin folder | the executables containerd runs, one per `type`, in the plugin path `/opt/cni/bin` | `ls -l /opt/cni/bin` |
| IPAM state | host-local's folder `/var/lib/cni/networks/<network name>`: one file per address it handed out (holding the container ID and interface), a `lock` file and `last_reserved_ip.0` | `ls` and `cat` in that folder |
| Cached results | the result of each successful `ADD`, kept by the runtime for the later `CHECK` and `DEL` | `ls /var/lib/cni/results` |
| The pod's side | `eth0` in the pod's namespace, its address, MTU and routes | `kubectl exec <pod> -- ip addr` and `ip route` |
| The node's side | the bridge `cni0` and one veth per pod on it, the node's routes, its forwarding setting, and its `iptables` rules in the `filter` and `nat` tables | `ip -br link`, `bridge link`, `ip route`, `sysctl net.ipv4.ip_forward`, `iptables -S`, `iptables -t nat -S` |

Read the files with the CNI specification and the plugins' pages next to you (see Reference): every setting has a documented meaning and a documented default, and a setting that is left out still has a value.

**The list is read at each `ADD`.** A pod keeps the network it got when its sandbox was made. If you change a node's list, pods that already run keep their old setup; only sandboxes made after the change get the new one.

A pod that is still waiting for its sandbox is retried by the kubelet on its own, so it picks up a fix the next time it tries. A pod that runs must be made again to get it (delete it and let its owner recreate it, or replace it). The specification also asks that the configuration not change between attachments, which is why a careful team changes a node's list on purpose and then restarts the pods that need it.

### Many causes, a few symptoms

A pod network can break in many places, but the ticket you receive shows only one of a few symptoms. Keep the candidates wide until the evidence narrows them.

| What the owner sees | Causes that look like this (not a complete list) | First evidence to read |
|---|---|---|
| A pod scheduled to a node stays `ContainerCreating` | no configuration list, or one that doesn't parse; a `type` the node can't find or run; an IPAM plugin that can't give an address; a bridge or interface name clash; a plugin later in the list failing; a `hostPort` another pod already holds | the pod's sandbox event, then the layer it names |
| Some replicas start and the rest wait | anything that works for some pods and not others: a per-node limit, a node the waiting pods are pinned to, a resource or scheduling limit, a configuration changed between the two groups | which node each pod is on, and the waiting pods' events |
| A pod runs but can't reach something | a missing route on either side; forwarding off on the node; a filter rule that drops; source addresses the far end can't answer; an MTU larger than the path; a Domain Name System (DNS) name that doesn't resolve | the pod's own error, then one packet followed hop by hop |

A healthy node is your reference: n1 and n2 were built from the same plan, so a difference between them is worth a look, though not every difference is a fault.

## How to work a ticket

The **Tests** panel has a scenario for each kind of evidence: the nodes and pods, the latest events, each node's configuration list, plugins and leases, and a capture on lab.

```mermaid
flowchart TD
  A[Reproduce from the side that reported it] --> B{Is the pod Running with an IP?}
  B -- No --> C[kubectl describe pod: read the sandbox event whole]
  C --> D[Go to the layer the message names, on that node]
  B -- Yes --> H[Follow one packet: the pod, the node, the wire, the far end, the way back]
  D --> I[Fix on the node, where the cause is]
  H --> I
  I --> J{Does the fix need a new sandbox?}
  J -- yes --> K[Make the affected pods again]
  J -- no --> L[Test again from the reporting side]
  K --> L
```

1. Reproduce it from the side that reported it, and note the exact symptom: a pod that never starts, a count that stops short, a request that times out.
2. Find out which node the affected pods are on and what phase they are in. A pod that is `Running` already has its network; a pod that is `ContainerCreating` doesn't.
3. For a pod that doesn't start, read its sandbox event whole, and go to the layer the message names, on that node.
4. For a pod that runs but can't reach something, follow one packet: the pod's route, the node's route and rules, a capture on the wire, and whether the far end can send its reply back.
5. Compare with the other node, and with the pods that work.
6. Fix the cause where it lives, on the node, not by working around it in the pod or its Deployment. Then decide whether the fix needs new sandboxes, test again from the reporting side, and check the other tickets still behave as before.

## Part 1 — Ticket 1: team edge

**Why.** Kubernetes can accept a pod, schedule it and report its node Ready while the pod never gets a network. Node readiness only says the runtime found a network configuration it could load; it doesn't run it. The first real test of a node's configuration list is the first pod that lands there.

**How.** Start from the pod and walk down the chain. `kubectl -n edge get pod edge -o wide` tells you its node and phase. `kubectl -n edge describe pod edge` shows the kubelet's events at the bottom. Then go to the node it runs on and read what the message points at, with the table in Concepts as your map.

```show
title: How a pod's sandbox gets its network
text: Step through the calls the kubelet, containerd and the plugins make for one new pod, and where an error goes.
simplifies: One pod's first ADD; the loopback setup, the result containerd stores for later CHECK and DEL calls, and the retry timer are left out.
scene:
  type: ladder
  parties: [{kubelet: kubelet}, {ctrd: containerd}, {main: "main plugin: bridge"}, {ipam: "IPAM: host-local"}, {next: next plugin in list}]
  from: "CNI SPEC.md (network configuration lists, ADD); cni-plugins-chaining (a two-plugin list on n1)"
simulate:
  - caption: The kubelet asks containerd, over the CRI, to make the pod's sandbox. containerd creates the network namespace first; the pod's containers come only after its network is up.
    send:
      - {from: kubelet, to: ctrd, label: "RunPodSandbox (CRI)"}
  - caption: containerd reads the configuration list in /etc/cni/net.d, finds the first entry's type in /opt/cni/bin and runs it with CNI_COMMAND=ADD and the configuration on standard input.
    send:
      - {from: ctrd, to: main, label: "ADD, CNI_PATH=/opt/cni/bin"}
  - caption: The main plugin makes the veth pair and hands the address question to the IPAM type named in its ipam section.
    send:
      - {from: main, to: ipam, label: "ADD (ipam delegate)"}
  - caption: host-local picks a free address in its range, writes a file for it, and returns it with the routes.
    send:
      - {from: ipam, to: main, label: "address + routes"}
  - caption: The main plugin puts the address on eth0 and returns its result. containerd passes that result as prevResult to the next type in the list, looked up in /opt/cni/bin the same way.
    send:
      - {from: main, to: ctrd, label: "result: eth0, address"}
      - {from: ctrd, to: next, label: "ADD + prevResult"}
  - caption: Only when the last plugin returns without an error is the sandbox ready. Had any step returned an error, containerd would have stopped the chain there, removed the sandbox and passed the message up; the kubelet records it as an event and tries again later.
    send:
      - {from: next, to: ctrd, label: result}
      - {from: ctrd, to: kubelet, label: "sandbox ready"}
    mark: {kubelet: "starts containers"}
```

**Predict.** The edge pod is the only pod pinned to n2, and it never starts. n1's pods do. What does that already tell you about where the cause lives, and what does it not tell you?

**Task 1.** Make the edge page answer on n2's port 8080 from lab again. Fix the cause where it was caused, on n2, without changing the edge pod.

**Observe.** `kubectl -n edge get pod edge -o wide` on n1 shows the pod `Running` on n2 with an address in `10.42.1.0/24`, and from lab, `curl -s http://192.168.10.11:8080/` prints `edge`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The kubelet kept retrying the sandbox the whole time, so once the cause was gone, the next retry succeeded without anyone touching the pod: the fix needed no new pod, because there never was a sandbox to replace. Think about why Ready didn't warn you: the runtime only checked that a configuration list existed and loaded, and a list is a promise that nobody tests until a pod needs it. That is also why the ticket came from the pod's owner, not from the node.

</details>

## Part 2 — Ticket 2: team shop

**Why.** When identical pods behave differently, the difference is outside the pods: in where they landed, when they were made, or what was left for them. The pods that started are as much evidence as the ones that didn't.

**How.** List the shop pods with `kubectl -n shop get pods -o wide` and note which are `Running` with an address, which aren't, and which node each is on. Read one waiting pod's events whole, and compare it with a pod that started. Then go to the node and check every piece the message touches, against its documented meaning and defaults, and against the other node.

```show
title: One sandbox error, wrapped layer by layer
text: Step through how a plugin's one-line error travels up to the event you read with kubectl describe pod.
simplifies: The words each layer adds are shortened; the retry back-off and containerd's own log line are left out.
scene:
  type: ladder
  parties: [{plugin: "plugin or IPAM"}, {libcni: libcni}, {ctrd: containerd}, {kubelet: kubelet}, {you: "kubectl describe"}]
  from: "CNI SPEC.md (error results); cni-primer (what goes wrong, and how you'd see it)"
simulate:
  - caption: A plugin in the list can't do its job. It prints an error object on standard output, with a code and a msg in its own words, and exits non-zero.
    send:
      - {from: plugin, to: libcni, label: "{code, msg}"}
  - caption: containerd's CNI library stops the list there and wraps the message with the plugin's type and the network's name, so you can tell which entry of the file failed.
    send:
      - {from: libcni, to: ctrd, label: "plugin type=… failed (add)"}
  - caption: containerd adds which sandbox it was setting up, removes the half-made sandbox, and answers the kubelet's request with the error.
    send:
      - {from: ctrd, to: kubelet, label: "failed to setup network"}
  - caption: The kubelet records an event on the pod with the reason FailedCreatePodSandBox, the whole message inside it, and tries again later. Reading from the end of the message backwards takes you from the symptom to the layer that said it.
    send:
      - {from: kubelet, to: you, label: "FailedCreatePodSandBox"}
```

**Predict.** Before you look at any node, list three different causes that would let some replicas start and leave the rest waiting, and one command that would rule each one out.

**Task 2.** Make all eight shop replicas ready on n1. Keep the Deployment at eight replicas and its pods on n1, and keep n1's pods inside `10.42.0.0/24`.

**Observe.** `kubectl -n shop get deploy shop` shows `8/8` ready, and `kubectl -n shop get pods -o wide` shows every shop pod on n1 with an address in `10.42.0.0/24`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The waiting pods had no sandbox at all, so like Ticket 1 they picked up the fix on the kubelet's next retry; the pods that already ran kept the addresses they had, because an address lasts as long as the sandbox it was given to. Note how the ticket's shape pointed the way: identical pods, some fine and the rest waiting, is the shape of a shared limit, and on a host-local node that limit is visible as the range in the list and the files in its folder.

Think too about why those files and the pods must agree: an address whose file outlives its pod (after a node crash, say) is lost to the range until someone cleans it up, and leaked addresses add up over time.

</details>

## Part 3 — Ticket 3: team reports

**Why.** A pod that runs and has an address can still fail as soon as its traffic leaves it. Every hop on the way out and back has its own rules: the pod's routes, the node's routes and firewall, the wire, and whatever the far end does with the packet it receives.

**How.** Reproduce it from the pod with `kubectl -n reports exec probe -- wget -qO- -T 3 http://192.168.10.20:8000/`. Then follow one request, and at each place ask one question:

- Does it leave the pod (`kubectl exec probe -- ip route`)?
- Which way does n1 send it (`ip route get 192.168.10.20` on n1)?
- Does any rule on n1 drop or change it (`iptables -S` and `iptables -t nat -S` on n1)?
- What really arrives (the **Capture on lab** scenario in **Tests**, or `tcpdump -ni br0 tcp port 8000` on lab, while probe tries again)?
- Can lab send its answer back to what arrived (`ip route` on lab)?

Remember from Concepts which changes reach a pod that already runs.

```show
title: One request from a pod to a server outside the cluster
text: Step through the places a pod's request to lab passes, and the question to ask at each.
simplifies: The TCP handshake is one exchange; the pod's ARP for its gateway is left out.
start:
  ports:
    n1:eth1: {text: "192.168.10.10", tone: info}
    lab:eth1: {text: "br0 192.168.10.20", tone: info}
tables:
  "Where to look":
    columns: [place, question, command]
    rows:
      - [pod, "what does it send?", "kubectl exec … wget"]
simulate:
  - caption: The pod sends to 192.168.10.20 port 8000 through its default route, to cni0's gateway on n1.
    tables: {"Where to look": {set: [[pod route, "does it leave the pod?", "kubectl exec … ip route"], [n1 route, "which way out?", "ip route get 192.168.10.20"]]}}
  - caption: n1 forwards it out of eth1 to the LAN. On the way, n1's filter rules may drop it and its nat rules may change its addresses.
    send:
      - {from: n1, to: lab, label: "TCP → 192.168.10.20:8000"}
    tables: {"Where to look": {set: [[n1 rules, "dropped or changed?", "iptables -S; iptables -t nat -S"]]}}
  - caption: lab receives it on br0. What arrives, and from which addresses, is what lab will answer; a capture on lab shows it.
    ports: {lab:eth1: {text: "what arrives?", tone: warn}}
    tables: {"Where to look": {set: [[lab capture, "what arrives?", "tcpdump -ni br0 tcp port 8000"]]}}
  - caption: lab sends its answer to the source it saw, using its own routes. The request only succeeds if that answer finds its way back to the pod.
    send:
      - {from: lab, to: n1, label: "reply?"}
    tables: {"Where to look": {set: [[lab route, "can lab answer it?", "ip route"]]}}
```

**Task 3.** Make probe on n1 fetch the page from lab. Fix it on n1: lab stands for a server the cluster team doesn't run, so add nothing on lab.

**Observe.** `kubectl -n reports exec probe -- wget -qO- -T 3 http://192.168.10.20:8000/` prints `lab`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

This time the pod was running the whole time, so nothing retried for you: the configuration list is read when a sandbox is made, and probe's sandbox was made before your change. That is the general rule for CNI fixes: a fix reaches pods that are still waiting for a sandbox on its own, and a fix to how pods are attached reaches only pods attached after it.

Compare also how quiet this ticket was: no event, no error in any log, a pod that looks healthy in every view Kubernetes has. Only following the packet to the far end, and asking whether the far end could answer, showed it.

</details>

## Implementation notes

- k3s here is v1.37.4 with `--flannel-backend=none` and `--disable-network-policy`, so it installs no network add-on; containerd on each node reads `/etc/cni/net.d` and runs plugins from `/opt/cni/bin`, which hold the containernetworking reference plugins v1.10.0.
- The configuration list on each node is written by that node's start script, as a platform team's node build would; there is no controller that keeps the two nodes' lists alike.
- The kubelet keeps retrying a sandbox that failed, with a back-off, so a pod that is stuck in `ContainerCreating` comes up a short while after its cause is fixed.
- Events are kept for one hour by default (the application programming interface (API) server's `--event-ttl`), and repeats of the same event are counted on one line, so the count tells you how long a sandbox has been failing.

## Summary

- A pod's network is made once, when its sandbox is made. The kubelet asks containerd, containerd runs the plugins in the node's list, and the main plugin asks its address plugin.
- If any plugin returns an error, the chain stops, the sandbox is removed, and the kubelet records an event and tries again.
- Each layer writes down what it saw in a place of its own, and the plugin's own words are inside the event on the pod.
- Many causes share a few symptoms, so keep the list of candidates wide until the evidence narrows it.
- Fix the cause where it lives, and test again from the side that reported it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pod sandbox | The network namespace that a pod's containers share, and the small container that holds it | Who sets up a pod's network, in order |
| Main plugin | The plugin that makes the pod's interface | Who sets up a pod's network, in order |
| IPAM plugin | The plugin that picks the address and records it on disk | Who sets up a pod's network, in order |
| Sandbox event | The kubelet's record on the pod that its sandbox couldn't be made, with the plugin's message inside | Who sets up a pod's network, in order |
| Data path | What happens to a pod's packets on their way out and back | Where each layer writes down what went wrong |
| Configuration list | The file that names the network and the plugins to run, in order | What a node's pod network is made of |
| Cached result | The result of a successful ADD, kept by the runtime for CHECK and DEL | What a node's pod network is made of |

## Verify

```console
$ labctl check cni-troubleshooting
```

## Security lens

- containerd runs every executable a configuration list names as root, in every new pod's network namespace. Anyone who can write to `/etc/cni/net.d` or `/opt/cni/bin` on a node can run code as root on it: keep both owned by root, not writable by anyone else, and installed from a known source by your node build, not copied by hand.
- A port a pod publishes on its node's address is reachable by anything that can reach the node, with no Service or policy in front of it. Treat every published node port as an opening in the node's firewall, and list them when you review a node.
- The kubelet's events and containerd's log are where a failed or changed network setup first shows up. Keep the nodes' logs somewhere you can search after a node is rebuilt, so a change to a node's pod network leaves a trail.


## Further consideration

1. A smoke test that runs right after a node joins would catch many of these tickets before an application team does. What would it have to do, on each node, to exercise the whole configuration list and the way out of the cluster, not only the first plugin?
2. Which of these three tickets would your monitoring have raised before an application team noticed? For each, name the event, log line or measurement an alert would need, and how often it should be read.
3. A pod's traffic to a server outside the cluster can be made to work in more than one place: on the node, on the network between, or on the server. Who owns each of those places in your organization, and what does the server's log see in each case?
4. Both nodes were built from one plan and still came out different. How would you make a node's CNI configuration and plugins something you can check, compare and roll out, rather than something written by hand on each node?

## Reference

- [CNI specification](https://github.com/containernetworking/cni/blob/main/SPEC.md): plugin lookup in `CNI_PATH`, how `ADD` runs a configuration list in order with `prevResult`, halting on an error, error results, IPAM delegation, and the advice not to change a configuration between attachments (Concepts).
- [CNI plugins: host-local](https://www.cni.dev/plugins/current/ipam/host-local/): the address range and its defaults, the gateway, and the lease files in `/var/lib/cni/networks/<network name>` (Concepts).
- [CNI plugins: bridge](https://www.cni.dev/plugins/current/main/bridge/): the veth pair, the bridge made on first use, and the gateway address on the bridge (Concepts).
- [Kubernetes: Network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/): the container runtime, not the kubelet, loads the CNI plugins; the default configuration and plugin directories (Concepts); CNI management out of the kubelet's scope since 1.24 (Introduction).
- [CNI README, "What is CNI?"](https://github.com/containernetworking/cni#what-is-cni): CNI concerned only with connectivity and cleanup (Introduction).
- [Kubernetes: Debug pods](https://kubernetes.io/docs/tasks/debug/debug-application/debug-pods/): a pod that is scheduled but can't start, and reading its events with `kubectl describe pod` (Concepts).
- [k3s: FAQ, "Where are the K3s logs?"](https://docs.k3s.io/faq): containerd's log at `/var/lib/rancher/k3s/agent/containerd/containerd.log` (Concepts).
- [k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options): running k3s without its own flannel so another CNI configuration provides the pod network (Concepts).
- [kube-apiserver reference](https://kubernetes.io/docs/reference/command-line-tools-reference/kube-apiserver/): `--event-ttl`, how long events are kept (1h by default) (Implementation notes).
- [CNI plugins documentation](https://www.cni.dev/plugins/current/): what every reference plugin's settings mean and their defaults (Concepts).
