# CNI: the contract between a runtime and a network plugin

## Introduction

**What CNI is.** The **Container Network Interface (CNI)** is a short specification, maintained by the CNI project of the Cloud Native Computing Foundation (CNCF), that says exactly how a container runtime asks a network plugin to connect a container's network namespace to a network, what the plugin gets told, and what it must answer. Because the contract is so small, one runtime works with dozens of plugins, and one plugin works with every runtime: containerd, CRI-O, Podman and others.

**Why a shared contract at all.** The project's own answer is that container networking "is highly environment-specific", and that many runtimes and orchestrators would each have to solve the same problem of making the network layer pluggable. A common interface between network plugins and container execution avoids that duplication ([CNI README, "Why develop CNI?"](https://github.com/containernetworking/cni#why-develop-cni)).

The price is a deliberately narrow scope: CNI "concerns itself only with network connectivity of containers and removing allocated resources when the container is deleted", which the project credits for its wide support and for a specification that is simple to implement. Everything else a cluster's network does, such as Services or network policy, sits outside the contract.

**Where it came from.** CNI started at CoreOS, alongside its container runtime rkt. The first version of the specification, 0.1.0, describes itself as a proposal "derived from the rkt Networking Proposal" ([CNI specification v0.1.0, Overview](https://github.com/containernetworking/cni/blob/spec-v0.1.0/SPEC.md#overview)). The CNCF accepted CNI as a project on May 23, 2017, at its Incubating maturity level ([CNCF: Container Network Interface](https://www.cncf.io/projects/container-network-interface-cni/)).

**Why Kubernetes chose it.** Docker had a plugin model of its own, libnetwork; in January 2016 Tim Hockin of Google explained on the Kubernetes blog why Kubernetes was investing in CNI instead ([Hockin, "Why Kubernetes doesn't use libnetwork", 2016](https://kubernetes.io/blog/2016/01/why-kubernetes-doesnt-use-libnetwork/)). His reasons are told in full in `platform-reading-kubernetes`, in the fold "Going deeper: why Kubernetes didn't use Docker's plugin model".

**Where it's used today.** Kubernetes' documentation is plain about it: "A CNI plugin is required to implement the Kubernetes network model" ([Kubernetes: Network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/)). The CNI project's README lists, among the platforms that use it, Kubernetes, OpenShift, Cloud Foundry, Apache Mesos and Amazon Elastic Container Service, and among third-party plugins Calico, Cilium, Multus, ovn-kubernetes, Azure CNI and the Amazon Web Services (AWS) Virtual Private Cloud (VPC) CNI ([CNI README, "Who is using CNI?"](https://github.com/containernetworking/cni#who-is-using-cni)).

**Where this lesson fits.** This is the first lesson of the CNI module, which follows the Kubernetes basics module. This lesson reads the contract, version 1.1.0 of the specification, from end to end: how a plugin is run, the six operations, the configuration files, how plugins are chained, the address management helpers, where containerd looks for all of it, how a network add-on installs itself on a node that has no network yet, two common ways to wire a pod, plugins that call other plugins, and what you see when a call fails.

The `cni-plugins` series right after it, starting with `cni-plugins-by-hand`, has you do each of these by hand, and then write a plugin of your own. After that series, `cni-flannel-backends-vxlan` and the rest of the `cni-flannel-backends` series compare flannel's backends on one cluster, and `cni-troubleshooting` ends the module with tickets to solve.

## Before you start

- `platform-reading-kubernetes` (required): the four jobs of a cluster's network. This lesson takes job 1, an address for every pod, apart.
- `platform-kubernetes-pods` (recommended): you watched the pause container and a plugin's `ADD` in containerd's log there. Here you learn what that `ADD` really was.
- `hostnet-linux-namespaces` (required): network namespaces, `veth` pairs and bridges, built by hand. A network plugin does exactly those steps, only from a program.

## The problem: one side has the namespace, the other side knows the network

Picture a new office building. The facilities team builds the rooms: walls, a door, a number on the door. They don't know anything about the company's phone system. The phone company knows the phone system inside out, but it doesn't build rooms. So the two sign a short contract: "when a room is ready, we call you with the room number; you put in a phone line and tell us the extension."

A Kubernetes node has the same split. The **container runtime** (containerd, driven by the kubelet, the agent Kubernetes runs on every node, through the **Container Runtime Interface (CRI)**) builds a pod's sandbox: a fresh, empty **network namespace** with nothing in it but a loopback interface. The runtime has no idea whether this cluster uses a bridge, a routed design, an overlay (pod packets wrapped inside node-to-node packets) or a cloud provider's network. The **network plugin** knows the network, but it doesn't make pods.

The Container Network Interface, from the Introduction, is that contract: the runtime makes the namespace, and the plugin connects it to the network.

```show
title: Who builds what when a pod starts
text: Step through one pod's sandbox on a node, and watch which side does each job, the runtime or the network plugin.
simplifies: The kubelet's request and containerd's sandbox work are one step each, and the plugin's address helper is folded into it. The network dbnet, the bridge cni0, the namespace blue and the address 10.1.0.5/16 are the CNI 1.1.0 specification's appendix example.
stage:
  nodes:
    kubelet: {at: [40, 40], kind: server, label: kubelet}
    ctrd: {at: [40, 240], icon: "⚙", label: "containerd (runtime)"}
    ns: {at: [340, 240], kind: host, label: "netns blue"}
    plugin: {at: [620, 240], icon: "⚙", label: "bridge plugin"}
  links: [kubelet-ctrd, ctrd-ns, ctrd-plugin, plugin-ns]
tables:
  netns blue:
    columns: [interface, state]
    rows: [[lo, none], [eth0, none]]
simulate:
  - caption: The kubelet asks containerd, over the CRI, for a new pod sandbox. The kubelet knows the pod; it knows nothing about the network.
    send: [{from: kubelet, to: ctrd, label: RunPodSandbox}]
  - caption: containerd creates a fresh network namespace, blue. Inside there is only a loopback interface. containerd doesn't know whether this cluster uses a bridge, routes or an overlay.
    send: [{from: ctrd, to: ns, label: "new netns"}]
    tables: {netns blue: {set: [[lo, present]]}}
  - caption: So containerd hands the job over. It reads the network configuration, sees the plugin type bridge, and runs that program with the namespace's path. This call is the CNI contract.
    send: [{from: ctrd, to: plugin, label: "ADD netns blue, eth0"}]
    ports: {ctrd:plugin: {text: CNI call, tone: info}}
  - caption: The plugin knows the network. It builds eth0 inside blue with the address 10.1.0.5/16 and a default route, and answers containerd with what it made.
    send: [{from: plugin, to: ns, label: "eth0 10.1.0.5/16"}, {from: plugin, to: ctrd, label: result}]
    tables: {netns blue: {set: [[eth0, "10.1.0.5/16, up"]]}}
  - caption: containerd has the pod's address from the result. Only now does it start the sandbox and, after it, the pod's containers, all inside blue. Each side did only the part it knows.
    send: [{from: ctrd, to: kubelet, label: "sandbox ready, 10.1.0.5"}]
    ports: {kubelet:ctrd: {text: pod has a network, tone: ok}}
```

```quiz
question: "A cluster swaps its network add-on from a bridge design to a routed one. Which program on each node has to change?"
choices:
  - text: "containerd, because it creates the pod's interfaces"
    why: "containerd only creates the empty namespace and calls a plugin; it never builds interfaces itself, so it needs no change."
  - text: "The kubelet, because it assigns pod addresses"
    why: "The kubelet asks for a sandbox and reads the address back; it never picks one."
  - text: "Only the network plugin and its configuration"
    correct: true
    why: "The contract splits the work: the runtime makes the namespace, the plugin knows the network. Swap the plugin and its configuration, and the runtime calls the new one the same way."
```

## Concepts for this lesson

- **Runtime** (in CNI's words): the program that runs CNI plugins. On a Kubernetes node that is the container runtime, here **containerd**.
- **Plugin**: an ordinary executable file that applies a network configuration to one container. It runs, does its work and exits; nothing stays running.
- **Network configuration**: a JavaScript Object Notation (JSON) file that names a network and lists the plugins that build it, written by an administrator or installed by a network add-on.
- **Attachment**: one container joined to one network through one interface. The specification identifies it by the pair (container ID, interface name).
- **Result**: the JSON a plugin prints when it succeeds: the interfaces it made, the Internet Protocol (IP) addresses it assigned, routes and Domain Name System (DNS) settings.
- **IP address management (IPAM) plugin**: a helper plugin that only picks addresses. The main plugin calls it; the runtime never does.
- **Chained plugin**: a plugin that changes an interface another plugin already made, such as setting a kernel option or publishing a port. The CNI project's documentation files these under "meta" plugins.
- **Meta plugin**, in this lesson: a plugin that calls other plugins, such as Multus.
- **Capability**: a named piece of per-pod data the runtime can hand to the plugins that ask for it, such as the pod's port mappings or bandwidth limits.

## A plugin is a program: configuration in, result out

**The plain idea.** Think of a contractor you call by phone. You read out the job sheet (the configuration), you say which room and which socket (the parameters), and when they are done they read back what they installed (the result). If something goes wrong they tell you an error code and a reason. Nobody signs a long-term contract; every job is one call.

**How a call works.** The specification calls this the **execution protocol**. The runtime finds the plugin's executable by name in a list of directories, starts it, and talks to it in exactly three ways:

1. **Environment variables** carry the parameters for this one call: which operation, which container, which namespace, which interface name.
2. **Standard input** carries the network configuration, as one JSON object.
3. **Standard output** carries the answer: a result in JSON if the exit code is 0, or an error object if it is not.

The plugin must run in the runtime's own network namespace (on a node, the host's), and reach into the container's namespace itself through the path it is given. Anything a plugin wants to log goes to standard error; the specification keeps that channel for unstructured output.

| Variable | What it carries | Example on a Kubernetes node |
|---|---|---|
| `CNI_COMMAND` | the operation: `ADD`, `DEL`, `CHECK`, `STATUS`, `GC` or `VERSION` | `ADD` |
| `CNI_CONTAINERID` | the ID the runtime gave the container; for a pod, its sandbox | a 64-character hexadecimal ID |
| `CNI_NETNS` | the path to the container's network namespace | `/var/run/netns/cni-…` |
| `CNI_IFNAME` | the interface name to create inside the namespace | `eth0` |
| `CNI_ARGS` | extra key-value pairs, separated by semicolons | `K8S_POD_NAMESPACE=default;K8S_POD_NAME=web;…` |
| `CNI_PATH` | the directories to search for plugins, separated by `:` on Linux | `/opt/cni/bin` |

containerd fills `CNI_ARGS` with the pod's namespace, name, sandbox ID and unique ID (UID), plus `IgnoreUnknown=1`, which tells a plugin not to fail on keys it doesn't know. A plugin that only builds interfaces can ignore all of them; Multus, below, uses the pod's name to look up which extra networks the pod asked for.

<details class="deeper"><summary>Going deeper: the result, field by field</summary>

The specification's own example is a network called `dbnet` built by the reference `bridge` plugin. After `ADD` it returns this result (the specification's appendix, trimmed):

```json
{
  "cniVersion": "1.1.0",
  "interfaces": [
    {"name": "cni0", "mac": "00:11:22:33:44:55"},
    {"name": "veth3243", "mac": "55:44:33:22:11:11"},
    {"name": "eth0", "mac": "99:88:77:66:55:44", "sandbox": "/var/run/netns/blue"}
  ],
  "ips": [{"address": "10.1.0.5/16", "gateway": "10.1.0.1", "interface": 2}],
  "routes": [{"dst": "0.0.0.0/0"}],
  "dns": {"nameservers": ["10.1.0.1"]}
}
```

| Field | What it means |
|---|---|
| `interfaces` | every interface this attachment made, on the host too: the bridge `cni0`, the host end of the veth pair, and `eth0` inside the container |
| `mac` | each interface's Media Access Control (MAC) address; a field `mtu` may give its maximum transmission unit (MTU) |
| `sandbox` | set only for an interface inside the container: the same path the runtime passed in `CNI_NETNS`. Empty means "on the host" |
| `ips[].address` | the address in Classless Inter-Domain Routing (CIDR) notation: address and prefix length |
| `ips[].interface` | an **index** into the `interfaces` list, counted from 0. Here `2` is `eth0`, the third entry: the address is on the pod's side, not on the bridge |
| `routes` | the routes the attachment made; `gw` is the next hop, and when it is missing the `gateway` in `ips` may be used |
| `dns` | name servers, a domain and search domains the network knows; the runtime decides what to do with them |

An error has the same shape every time: `cniVersion`, a numeric `code`, a short `msg` and optional `details`, printed on standard output with a non-zero exit code. Codes 0 to 99 belong to the specification; codes from 100 up are free for the plugin's own errors.

| Code | Meaning in the specification | When you'd use it |
|---|---|---|
| `1` | incompatible CNI version | the configuration's `cniVersion` is one the plugin doesn't support |
| `2` | unsupported field in the network configuration; the message must name the key and value | a key the plugin can't honor |
| `3` | container unknown or does not exist; the runtime then needs no network cleanup, no `DEL` | the container is already gone |
| `4` | invalid necessary environment variables; the message must name them | `CNI_NETNS` missing on an `ADD` |
| `5` | input/output (I/O) failure | the configuration couldn't be read from standard input |
| `6` | failed to decode content | the configuration isn't valid JSON |
| `7` | invalid network configuration | a required setting, such as a subnet, is missing or wrong |
| `11` | try again later: a transient condition the runtime should retry | something that will clear by itself |
| `50` | the plugin is not available, it can't serve `ADD` (`STATUS` only) | a daemon the plugin depends on isn't ready |
| `51` | not available, and existing containers may have limited connectivity (`STATUS` only) | the same, and pods already attached are affected too |

The runtime reads the code; a person mostly reads `msg`. That `msg` is the text you'll later find, wrapped in other layers' words, in a pod's events. The plugin you write in `cni-plugins-write-a-plugin` answers a missing subnet with code 7.

</details>

```mermaid
flowchart LR
  K["kubelet"] -->|"CRI: RunPodSandbox"| C["containerd"]
  C -->|"1. new netns"| N["pod's network namespace"]
  C -->|"2. env: CNI_COMMAND=ADD, CNI_NETNS, CNI_IFNAME<br/>stdin: network configuration"| P["plugin executable<br/>/opt/cni/bin/bridge"]
  P -->|"veth, address, routes"| N
  P -->|"stdout: result JSON<br/>exit 0"| C
  C -->|"3. then start pause"| N
```

```show
title: One plugin call, in three channels
text: Step through containerd asking the reference bridge plugin to connect a new pod's namespace, using the specification's example network dbnet.
simplifies: The address-picking helper the bridge plugin calls is folded into the plugin here (it gets its own card below). The values are the CNI 1.1.0 specification's appendix example; a real container ID is 64 hexadecimal characters.
stage:
  nodes:
    ctrd: {at: [40, 140], icon: "⚙", label: containerd}
    plugin: {at: [320, 140], icon: "⚙", label: "/opt/cni/bin/bridge"}
    pod: {at: [600, 40], kind: host, label: "netns blue"}
    host: {at: [600, 240], kind: server, label: "host: bridge cni0"}
  links: [ctrd-plugin, plugin-pod, plugin-host]
tables:
  the call:
    columns: [channel, contents]
    rows: [[environment, "nothing yet"], [standard input, "nothing yet"], [standard output, "nothing yet"], [exit code, "nothing yet"]]
simulate:
  - caption: containerd looks for an executable named after the configuration's type, bridge, in the directories of CNI_PATH, and finds /opt/cni/bin/bridge.
    ports: {ctrd:plugin: {text: "type: bridge", tone: info}}
  - caption: It starts the program with the call's parameters in environment variables. They say what to do (ADD), to which namespace, and what to name the new interface.
    send: [{from: ctrd, to: plugin, label: "CNI_COMMAND=ADD CNI_IFNAME=eth0"}]
    tables: {the call: {set: [[environment, "ADD, netns blue, eth0"]]}}
  - caption: On the program's standard input it writes the network configuration, one JSON object, with the network's name and version filled in by containerd.
    send: [{from: ctrd, to: plugin, label: "stdin: {name: dbnet, type: bridge}"}]
    tables: {the call: {set: [[standard input, "dbnet: bridge cni0, subnet 10.1.0.0/16"]]}}
  - caption: The plugin does the real work. It makes the bridge cni0 if it is missing and a veth pair, plugs one end into cni0 and moves the other into the namespace as eth0.
    send: [{from: plugin, to: host, label: "cni0 + veth3243"}, {from: plugin, to: pod, label: "eth0"}]
  - caption: It puts the address 10.1.0.5/16 and a default route on eth0 inside the namespace.
    send: [{from: plugin, to: pod, label: "10.1.0.5/16, default route"}]
    ports: {plugin:pod: {text: "10.1.0.5/16", tone: ok}}
  - caption: It prints the result on standard output and exits 0. containerd stores the result, because it must hand it back on every later CHECK and DEL for this pod, and reads the pod's address out of it.
    send: [{from: plugin, to: ctrd, label: "stdout: result, exit 0"}]
    tables: {the call: {set: [[standard output, "3 interfaces, 10.1.0.5/16 on index 2"], [exit code, "0"]]}}
```

You do exactly this in `cni-plugins-by-hand`: you set the variables yourself, pipe a configuration into `/opt/cni/bin/bridge`, and read the result it prints.

```quiz
question: "A plugin finishes `ADD`, prints its result, and also writes a line of debug text. Where must that debug text go?"
choices:
  - text: "Standard output, after the result"
    why: "Standard output carries exactly one JSON object, the result or the error. Extra text there breaks the runtime's parsing of the result."
  - text: "Standard error"
    correct: true
    why: "The specification keeps standard error for unstructured output such as logs, so the runtime can read standard output as clean JSON."
  - text: "An environment variable the runtime reads afterwards"
    why: "Environment variables only go one way, from the runtime into the plugin; a child process can't change its parent's environment."
```

```quiz
question: "In a result, `ips[0].interface` is `2`. What does that tell you?"
choices:
  - text: "The address is on the third entry of the `interfaces` list"
    correct: true
    why: "It is an index into `interfaces`, counted from 0. In the specification's example, index 2 is `eth0` inside the container."
  - text: "The address is on the interface whose kernel index is 2"
    why: "Kernel interface indexes differ in every namespace; the result uses positions in its own `interfaces` list instead."
  - text: "The address was the second one host-local handed out"
    why: "The field says where the address sits, not in which order it was picked."
```

## Six operations, and why DEL must never fail

**The plain idea.** A hotel front desk has a handful of things it does for a room: check a guest in, check them out, make sure the room is still as promised, say whether the desk is open at all, and clear out rooms nobody has checked out of. A CNI plugin has the same short menu, and the runtime picks one with `CNI_COMMAND`.

| Operation | What the plugin does | When the runtime calls it |
|---|---|---|
| `ADD` | creates the interface `CNI_IFNAME` in the namespace (or adjusts one a plugin before it made) and prints a result | when a new sandbox needs its network; containerd does it while it runs the pod sandbox |
| `DEL` | removes the interface, or undoes what its `ADD` changed, and releases the address | when the sandbox stops; containerd tears down the pod's network as it stops the sandbox |
| `CHECK` | confirms the attachment is still as its `ADD` left it, and fails if not | any time between a successful `ADD` and the `DEL`; `cnitool check` does it by hand (cnitool is the CNI project's command-line test runtime) |
| `STATUS` | exits 0 if it is ready to serve `ADD`, or an error (code 50 or 51) if not | new in 1.1; containerd asks when it reports the node's network status, but only for a network whose `cniVersion` is 1.1.0 or later |
| `GC` | garbage collection: cleans up leftovers of attachments the runtime no longer has: address reservations, firewall rules | new in 1.1; the runtime passes the list of still-valid attachments in `cni.dev/valid-attachments`. containerd never sends it (below) |
| `VERSION` | prints which specification versions it supports | whenever the runtime wants to know before it calls anything else |

**DEL is the important one.** The specification calls `DEL` "best-effort": a plugin must finish it without an error as far as it possibly can, even if the namespace is already gone or `ADD` never got halfway. It must also accept a second and third `DEL` for the same container and interface and still answer success. The runtime, for its part, must call `DEL` after every `ADD`, even an `ADD` that failed.

Put together, these rules mean nothing leaks: a crashed pod, a node restart in the middle of an `ADD` or a retried deletion all end with the address released and the veth gone.

**What "best-effort" means in practice.** The specification's own examples draw the line ([CNI specification 1.1.0, DEL](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#del-remove-container-from-network-or-un-apply-modifications)).

- An IPAM plugin, described below, should generally release its address and succeed even when the container's namespace no longer exists, unless that namespace is critical to its work.
- A Dynamic Host Configuration Protocol (DHCP) client would normally send a release message, but because DHCP leases expire on their own, a failed release is not critical and no error should be returned for it.
- The bridge plugin should still hand DEL to its address helper and remove its own pieces when the namespace or the pod's interface is already gone.

The cost falls on the plugin author: every step of a DEL has to check whether its piece still exists, rather than assume the ADD finished.

**The one gap, and what GC does about it.** The runtime must follow every ADD with a DEL, with one stated exception: "catastrophic failure, such as node loss" ([CNI specification 1.1.0, Lifecycle and Ordering](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#lifecycle--ordering)). In that case the DEL may never come. GC covers what is left: the runtime names the attachments it still has, and each plugin removes resources, such as address reservations and firewall rules, that belong to none of them, carrying on past errors to remove as much as it can ([GC](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#gc-clean-up-any-stale-resources)).

STATUS, the other addition in specification 1.1 ([CNI v1.2.0 release notes](https://github.com/containernetworking/cni/releases/tag/v1.2.0)), is "purely informational": a plugin must not rely on it being called, and must still expect ADD and DEL after it answers "not ready".

**STATUS and GC on a real node.** Both arrive with version 1.1.0, and both depend on the version a network's file declares. The CNI library, libcni, simply skips `STATUS` for a network whose `cniVersion` is below 1.1.0 and treats it as ready; every configuration in the `cni-plugins` series says 1.0.0, so there containerd never runs `STATUS` at all. `GC` is the runtime's job too, but containerd's CNI library, go-cni, has no garbage-collection call, so containerd never sends `GC`. You can still run both by hand with `cnitool status` and `cnitool gc`.

**One at a time per container.** A runtime must never run two operations for the same container at once, but it may run them for different containers in parallel. So a plugin that keeps shared state, such as a list of used addresses, has to lock it. `GC` is the exception: no `ADD` or `DEL` may run while it does.

<details class="deeper"><summary>Going deeper: what each operation must be given</summary>

- `ADD` and `CHECK` need `CNI_COMMAND`, `CNI_CONTAINERID`, `CNI_NETNS` and `CNI_IFNAME`. `CHECK` must use the same values as the `ADD` it checks, except `CNI_PATH`.
- `DEL` needs `CNI_COMMAND`, `CNI_CONTAINERID` and `CNI_IFNAME`; `CNI_NETNS` is optional, because the namespace may already be gone.
- `STATUS` and `GC` concern the whole network, not one attachment, so they get no container ID, namespace or interface. `GC` needs `CNI_PATH`, to forward the call to the helpers it uses.
- `VERSION` needs only `CNI_COMMAND`. On standard input it gets an object with just `cniVersion`, and it answers with `supportedVersions`, a list like `["0.4.0", "1.0.0", "1.1.0"]`.
- An `ADD` must fail if an interface with the requested name already exists in the container. That is why containerd, which gives the first network `eth0`, names any further network's interface differently.
- A network configuration may set `disableCheck` or `disableGC` to `true`; the runtime must then never call `CHECK` or `GC` for it. The specification gives the reason for the first: it lets an administrator stop checks where a combination of plugins is known to return spurious errors.
- **How libcni carries out `GC`.** Its `GCNetworkList` first reads its cache of stored results (below), and runs a full `DEL` for every cached attachment of that network that is not in the valid list. Only then, and only if the network's `cniVersion` is 1.1.0 or later, does it send the `GC` operation itself to each plugin. `cnitool gc` passes no valid list at all, so every attachment of that network it finds cached is deleted: run it on a lab namespace, never on a live node.

</details>

```show
title: The life of one attachment
text: Step through namespace green joining the network labnet and leaving it again, the way you drive it with cnitool in cni-plugins-by-hand.
simplifies: cnitool stands in for containerd, and the bridge plugin's address helper is drawn as the lease store it writes. The address is labnet's first, from 10.88.0.0/24.
stage:
  nodes:
    rt: {at: [40, 140], icon: "⚙", label: "runtime (cnitool)"}
    plugin: {at: [320, 140], icon: "⚙", label: bridge plugin}
    ns: {at: [600, 40], kind: host, label: "netns green"}
    lease: {at: [600, 240], kind: server, label: lease store}
  links: [rt-plugin, plugin-ns, plugin-lease]
tables:
  green:
    columns: [what, state]
    rows: [[eth0, none], [lease, none], [stored result, none]]
simulate:
  - caption: ADD. The plugin makes the veth, takes the next free address and puts it on eth0. The runtime keeps the result it printed.
    send: [{from: rt, to: plugin, label: ADD}, {from: plugin, to: lease, label: "reserve 10.88.0.2"}, {from: plugin, to: ns, label: "eth0 10.88.0.2/24"}]
    tables: {green: {set: [[eth0, "10.88.0.2/24"], [lease, "10.88.0.2"], [stored result, kept]]}}
  - caption: CHECK. The runtime passes the stored result back as prevResult; the plugin confirms that every interface and address in it still exists. Exit 0, no output.
    send: [{from: rt, to: plugin, label: "CHECK + prevResult"}]
    ports: {rt:plugin: {text: "exit 0", tone: ok}}
  - caption: DEL. The plugin deletes the veth (which takes eth0 with it) and releases the lease. The runtime throws its stored result away.
    send: [{from: rt, to: plugin, label: "DEL + prevResult"}, {from: plugin, to: lease, label: "release 10.88.0.2"}]
    ports: {rt:plugin: null}
    tables: {green: {set: [[eth0, none], [lease, none], [stored result, none]]}}
  - caption: DEL again, say after a retry. There is nothing left to remove, and the plugin must still answer success. That rule is what lets a runtime retry a deletion without fear.
    send: [{from: rt, to: plugin, label: "DEL (again)"}]
    ports: {rt:plugin: {text: "still exit 0", tone: ok}}
```

```quiz
question: "A plugin crashes halfway through `ADD`, after its helper reserved an address but before the veth exists. What happens next?"
choices:
  - text: "Nothing: the `ADD` failed, so there is nothing to delete"
    why: "The address is already reserved. Without a `DEL` it would leak, which is why the specification makes the runtime call `DEL` after every `ADD`, failed or not."
  - text: "The runtime calls `DEL`, and the plugin must release the address and succeed although the veth never existed"
    correct: true
    why: "`DEL` is best-effort: it removes whatever is there and must not fail on missing pieces, so a half-done `ADD` is cleaned up."
  - text: "The runtime calls `GC` at once to free the address"
    why: "`GC` is a periodic sweep over a whole network, not the answer to one failed call; and containerd never sends it."
```

```quiz
question: "A plugin implements `STATUS`, but its network file says `\"cniVersion\": \"1.0.0\"`. Its agent is down. What does containerd report for the node's network?"
choices:
  - text: "Not ready, with the plugin's code 50"
    why: "That needs a `STATUS` call, and libcni only sends `STATUS` for networks at 1.1.0 or later."
  - text: "Ready: `STATUS` is skipped for a 1.0.0 network, so the plugin is never asked"
    correct: true
    why: "For older versions libcni returns success without running the plugin. Raise the file's `cniVersion` to 1.1.0 and the plugin's answer counts."
  - text: "The node goes NotReady because the version is too old"
    why: "1.0.0 is a valid version; the only effect is that the 1.1 operations aren't used."
```

## Configuration lists and chaining

**The plain idea.** A car on an assembly line passes station after station: one fits the doors, the next the seats, the next the paint. Each station receives the car as the previous one left it and adds its part. A **configuration list** is that line for one network: a list of plugins, run in order, each one handed what the last one built.

**The file.** A network configuration is one JSON object. Specification 1.0.0 removed the older single-plugin format, so a configuration is now always a list, by convention saved in a file ending in `.conflist`. Runtimes still meet the old format in the wild, though: libcni, the CNI project's Go library that containerd uses, still reads a single-plugin `.conf` file and quietly turns it into a list with that one plugin in it. That conversion is why a file like Multus's `00-multus.conf`, below, still works. A list looks like this:

```json
{
  "cniVersion": "1.0.0",
  "name": "labnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab0",
      "isGateway": true,
      "ipMasq": true,
      "ipam": {"type": "host-local", "ranges": [[{"subnet": "10.88.0.0/24"}]], "routes": [{"dst": "0.0.0.0/0"}]}
    }
  ]
}
```

| Key | What it means |
|---|---|
| `cniVersion` | the specification version this file follows; the runtime picks the highest version both sides support |
| `name` | the network's name, unique on the host. Plugins use it too: host-local keeps its leases in a folder named after it |
| `plugins` | the list, in order. Each entry is one **plugin configuration object** |
| `type` | the only required key in an entry: the name of the executable to run, looked up in `CNI_PATH` |
| `bridge`, `isGateway`, `ipMasq` | keys only the bridge plugin reads: the bridge's name, give the bridge an address so it is the pods' gateway, and masquerade (source NAT) traffic leaving the network |
| `ipam` | the address helper to call (its `type`) and its own settings |

Network Address Translation (NAT) is the rewrite `ipMasq` asks for; you met it in `hostnet-linux-namespaces`. The runtime passes every key it doesn't understand to the plugin untouched, so each plugin can define its own.

**Which version Kubernetes wants.** Kubernetes today asks for plugins that speak 0.4.0 or later and recommends 1.0.0 ([Kubernetes: Network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/)).

**A file meant to stay put.** The specification calls the network configuration "intended to be static" ([CNI specification 1.1.0, Section 1](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#section-1-network-configuration-format)), and says it should not change between a container's ADD and its DEL ([Lifecycle and Ordering](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#lifecycle--ordering)). In effect, the DEL that undoes an attachment is expected to run the same plugins, with the same settings, as the ADD that built it. Editing a list while pods run breaks that expectation for every pod whose ADD used the old version.

<details class="deeper"><summary>Going deeper: how the list came to be</summary>

Lists were not in the first versions. The specification's table of released versions shows the steps ([CNI specification 1.1.0, Released versions](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#released-versions)): 0.2.0 added VERSION; 0.3.0 brought plugin chaining together with the rich result type; 0.4.0 introduced CHECK and passing prevResult on DEL; and 1.0.0 removed the non-list configurations.

</details>

<details class="deeper"><summary>Going deeper: plugin entries from a folder, and loadOnlyInlinedPlugins</summary>

The specification's current text, after the 1.1.0 release, lets a runtime collect plugin entries from more than one place. libcni does this from its release 1.3.0: next to `labnet.conflist` it also reads every `.conf` file in a folder named after the network, `/etc/cni/net.d/labnet/`, and appends each one as one more plugin entry at the end of the list. A network add-on can then add a chained plugin to a list it doesn't own without rewriting the file.

A new top-level key, `loadOnlyInlinedPlugins`, turns that off. With `true`, only the entries written in the file's own `plugins` list count, and anything in the folder is ignored; the file must then have a `plugins` key. The default is `false`. The series' files don't use it.

</details>

**What the runtime adds.** A plugin never sees the list. For each entry the runtime builds one **request configuration**: the entry itself, plus the list's `cniVersion` and `name`, plus two fields of its own. `runtimeConfig` holds capability data (below). `prevResult` holds the result of the plugin before it in the list; the first plugin on `ADD` gets none.

**The order.** On `ADD` the runtime runs the list top to bottom, and stops at the first error. Every plugin that gets a `prevResult` must print it again as its own result, with its own changes added, so the last plugin's result describes the whole attachment.

On `DEL` the runtime runs the list **bottom to top**, and gives every plugin the final result of the `ADD`. The last station on the line is the first one to undo its work, just as you would take a car apart. `CHECK` runs top to bottom with that same final result.

```show
title: Three plugins, one result passed along the line
text: Step through the specification's example network dbnet, where bridge, tuning and portmap build one pod's attachment in turn, and then take it apart.
simplifies: The bridge plugin's address helper is folded into it. Addresses, the changed MAC and the port mapping are the CNI 1.1.0 specification's appendix example.
stage:
  nodes:
    rt: {at: [40, 140], icon: "⚙", label: runtime}
    br: {at: [300, 40], icon: "⚙", label: bridge}
    tu: {at: [560, 40], icon: "⚙", label: tuning}
    pm: {at: [560, 240], icon: "⚙", label: portmap}
  links: [rt-br, rt-tu, rt-pm]
tables:
  result so far:
    columns: [field, value]
    rows: [[eth0 address, none], [eth0 MAC, none], [host port 8080, none]]
simulate:
  - caption: ADD, first plugin. bridge gets no prevResult. It builds the veth and eth0, gets 10.1.0.5/16 and prints the first result.
    send: [{from: rt, to: br, label: "ADD (no prevResult)"}, {from: br, to: rt, label: result}]
    tables: {result so far: {set: [[eth0 address, "10.1.0.5/16"], [eth0 MAC, "99:88:77:66:55:44"]]}}
  - caption: ADD, second plugin. tuning gets bridge's result as prevResult, and a MAC address in runtimeConfig because its entry declared the mac capability. It sets that MAC on eth0 and a kernel setting (net.core.somaxconn 500) inside the namespace, and prints the result with the new MAC.
    send: [{from: rt, to: tu, label: "ADD + prevResult + mac"}, {from: tu, to: rt, label: "result, MAC changed"}]
    tables: {result so far: {set: [[eth0 MAC, "00:11:22:33:44:66"]]}}
  - caption: ADD, third plugin. portmap gets tuning's result, and the pod's port mapping in runtimeConfig. It writes host rules that send host port 8080 to 10.1.0.5 port 80, and passes the result on unchanged. The runtime keeps this final result.
    send: [{from: rt, to: pm, label: "ADD + prevResult + portMappings"}, {from: pm, to: rt, label: "final result"}]
    tables: {result so far: {set: [[host port 8080, "→ 10.1.0.5:80"]]}}
  - caption: DEL runs the list backwards, each plugin given the final result. portmap goes first and removes its port rules before the address they point at disappears.
    send: [{from: rt, to: pm, label: "DEL 1st + final result"}]
    tables: {result so far: {set: [[host port 8080, none]]}}
  - caption: Then tuning, which has little to undo because its changes live inside the namespace, and last bridge, which deletes the veth and has its helper release 10.1.0.5. The line is empty again.
    send: [{from: rt, to: tu, label: "DEL 2nd"}, {from: rt, to: br, label: "DEL 3rd"}]
    tables: {result so far: {set: [[eth0 address, none], [eth0 MAC, none]]}}
```

You chain `tuning`, `portmap` and `bandwidth` after your own plugin in `cni-plugins-chaining`, and find each one's changes on the node.

```quiz
question: "In a list of `bridge`, `tuning` and `portmap`, in which order do the plugins run on `DEL`?"
choices:
  - text: "`bridge`, `tuning`, `portmap`: the same order as `ADD`"
    why: "Then `bridge` and its helper would release the address while `portmap`'s rules still point at it."
  - text: "`portmap`, `tuning`, `bridge`: the reverse of `ADD`"
    correct: true
    why: "Each later plugin built on what an earlier one made, so it is undone first, and every one of them is given the final result of the `ADD`."
  - text: "Only `bridge`, since deleting the veth removes everything"
    why: "`portmap`'s rules live in the host's tables, outside the namespace, so they would stay behind; the runtime runs every plugin in the list."
```

```quiz
question: "The third plugin in a list fails during `ADD`. What does the runtime do?"
choices:
  - text: "Skips it and runs the rest, then reports success"
    why: "The runtime stops at the first error; a half-built attachment is not reported as a success."
  - text: "Stops at that plugin and reports the error; the attachment is then cleaned up with `DEL`"
    correct: true
    why: "`ADD` runs top to bottom and stops at the first error, and a `DEL` must follow every `ADD`, failed or not."
  - text: "Runs the first two plugins again"
    why: "Nothing in the specification retries the earlier plugins. The runtime reports the failure, and whoever asked for the sandbox, for a pod the kubelet, decides whether to try again."
```

## IP address management: a helper the plugin calls

**The plain idea.** The electrician who wires a new office doesn't decide its phone extension. They ring the switchboard, ask for the next free number, and write it on the socket. An IPAM plugin is the switchboard: it only hands out addresses, and only the plugin doing the wiring ever calls it.

**Why a separate plugin.** Every plugin that makes an interface needs an address for it, and an administrator may want those addresses from a local pool, a fixed list or a Dynamic Host Configuration Protocol (DHCP) server. The specification states the problem itself: many plugins "would need to have the same code" for each address scheme, so it makes address management "orthogonal to the type of CNI plugin" ([CNI specification 1.1.0, Section 4](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#section-4-plugin-delegation)).

It also sets this apart from chaining: some operations "cannot reasonably be implemented as a discrete chained plugin", and address management is its common example; the main plugin calls its helper at the moment its own work needs the answer.

**Delegation, step by step.** Instead of every plugin carrying code for all three, the specification defines **delegation**: the main plugin finds the helper named in its `ipam.type` in `CNI_PATH`, runs it with the same environment and the same complete configuration it received, and applies the addresses and routes the helper prints. That helper's result is shorter: it has no `interfaces` list and no `interface` index, because the helper made no interfaces.

**The rules of delegation.** The runtime never calls an IPAM plugin; the main plugin does, at the moment it chooses. On `DEL`, `CHECK` and `GC` the main plugin must call its helper too, so the lease is freed. If the helper fails during `ADD`, the main plugin should call it again with `DEL` to undo any half-done work before it reports the failure.

| IPAM plugin | Where addresses come from |
|---|---|
| `host-local` | a pool of subnets in the configuration, with the leases kept in files on this host |
| `static` | the addresses written in the configuration, or passed per call |
| `dhcp` | a DHCP server on the network; a `dhcp` daemon on the host makes the requests on the container's behalf |

**host-local, close up.** host-local hands out addresses "loosely round-robin" from its `ranges`, by default starting at `.2` of each subnet and skipping the gateway (by default `.1`). It keeps its state under `/var/lib/cni/networks/` in a folder named after the network:

- one file per reserved address (a **lease file**), named after the address and holding the container ID and interface name that own it;
- a file `last_reserved_ip.0` with the address it handed out last;
- a `lock` file, so that two `ADD` calls running at once can't take the same address.

Because that state is on one host's disk, host-local only keeps addresses unique on one host. A cluster gives each node its own range (flannel, for instance, gives each node a /24) so that the ranges never overlap.

```show
title: The bridge plugin delegates the address to host-local
text: Step through one ADD on labnet, where the runtime calls bridge, and bridge calls host-local for the address.
simplifies: The bridge's own work (the veth, eth0) is one step. The lease file layout is host-local's; the address is labnet's first from 10.88.0.0/24, as in cni-plugins-by-hand.
scene:
  type: ladder
  from: "CNI 1.1.0 specification, sections 4 and 5; host-local's disk store in containernetworking/plugins"
  parties: [{rt: runtime}, {br: bridge}, {hl: host-local}, {disk: "lease files on disk"}]
simulate:
  - caption: The runtime runs bridge with ADD and labnet's configuration on standard input. The runtime doesn't know or care that an IPAM plugin exists.
    send:
      - from: rt
        to: br
        label: "ADD, labnet configuration"
        pdu: {proto: CNI call, CNI_COMMAND: ADD, CNI_IFNAME: eth0, stdin: "labnet: bridge, ipam host-local"}
  - caption: bridge reads ipam.type, finds /opt/cni/bin/host-local through CNI_PATH, and runs it with the same environment and the whole configuration, not just the ipam section.
    send:
      - from: br
        to: hl
        label: "ADD, same env, same stdin"
        pdu: {proto: delegated CNI call, CNI_COMMAND: ADD, ipam: "host-local, 10.88.0.0/24"}
  - caption: host-local takes its lock, finds 10.88.0.2 free, and creates a file named 10.88.0.2 holding the container ID and eth0. It records 10.88.0.2 in last_reserved_ip.0 too.
    send: [{from: hl, to: disk, label: "labnet/10.88.0.2 ← ID, eth0"}]
  - caption: host-local prints a short result, with an address, a gateway and a route but no interfaces, because it made none.
    send:
      - from: hl
        to: br
        label: "ips: 10.88.0.2/24, gw 10.88.0.1"
        pdu: {proto: IPAM result, address: 10.88.0.2/24, gateway: 10.88.0.1, routes: "0.0.0.0/0"}
  - caption: bridge puts the address and the default route on eth0, gives the bridge the gateway address because isGateway is true, and prints the full result with the interfaces and the index of eth0.
    send: [{from: br, to: rt, label: "result: interfaces, ips, routes"}]
    mark: {br: "eth0 10.88.0.2/24"}
  - caption: On DEL later, bridge again calls host-local, which deletes the file 10.88.0.2. The address is free for the next pod.
    send: [{from: rt, to: br, label: DEL}, {from: br, to: hl, label: DEL}, {from: hl, to: disk, label: "remove labnet/10.88.0.2"}]
```

<details class="deeper"><summary>Going deeper: host-local's files on disk, and what "full" looks like</summary>

For the network labnet with one range, 10.88.0.0/24, and one attachment, host-local's folder holds three kinds of file:

| File in `/var/lib/cni/networks/labnet/` | What is in it |
|---|---|
| `10.88.0.2` | two lines: the container ID that owns the address, then the interface name, `eth0`. The line break is a carriage return and a newline |
| `last_reserved_ip.0` | the last address handed out from range set 0, here `10.88.0.2`. The `.0` is the range set's position in `ranges`, so a configuration with an IPv4 and an IPv6 range set keeps `last_reserved_ip.0` and `last_reserved_ip.1` |
| `lock` | an empty file host-local locks while it works, so two calls at once don't pick the same address |

**Picking the next address.** host-local starts after the address in `last_reserved_ip.<n>` and walks forward through the range, wrapping at the end, until it finds an address with no file. That is the "loosely round-robin" of the documentation: an address released a moment ago is not the next one handed out; the walk only reaches it again once it has wrapped round the end of the range.

**When nothing is free.** If it comes back round without finding a free address, host-local fails with the message "no IP addresses available in range set:" followed by the range it searched. `rangeStart` and `rangeEnd` in a range narrow it below the whole subnet, so a range can run out long before its subnet does. Each file is an address held by some container ID; a file whose container no longer exists is a leaked lease, the leftover that `DEL`, and `GC`, are there to prevent.

</details>

```quiz
question: "Two nodes both run host-local with the same range, 10.42.0.0/24. What goes wrong?"
choices:
  - text: "Nothing: host-local's lock file keeps the addresses unique"
    why: "The lock and the lease files are on one node's disk. The other node has its own folder and never sees them."
  - text: "Both nodes can hand out the same address, because each keeps its leases only on its own disk"
    correct: true
    why: "host-local only keeps addresses unique on one host. That is why a cluster gives each node its own range, such as a /24 per node."
  - text: "The second node's `ADD` fails with code 11"
    why: "Neither node knows about the other's leases, so neither has any reason to fail."
```

## Three families of plugins, and capabilities

The CNI project ships a set of **reference plugins** (in the `containernetworking/plugins` repository) that most clusters use somewhere, even when a larger network add-on sits on top. They come in three families.

**Main plugins** make the interface in the container:

| Plugin | What it builds |
|---|---|
| `bridge` | a Linux bridge on the host (named `cni0` unless you say otherwise) and a veth pair per container, one end on the bridge |
| `ptp` | a veth pair per container with no bridge; the container's traffic is routed through the host end |
| `macvlan` | a new interface on top of a host interface, with its own MAC address, so the container appears directly on that host interface's network |
| `ipvlan` | an interface on top of a host interface that shares that interface's MAC address |
| `vlan` | a Virtual LAN (VLAN) interface on a host interface, moved into the container |
| `host-device` | moves an interface that already exists on the host into the container |

**IPAM plugins** pick addresses for a main plugin: `host-local`, `static` and `dhcp`, as above.

**Chained (meta) plugins** come after a main plugin in a list and change what it built:

| Plugin | What it adds |
|---|---|
| `tuning` | kernel settings (sysctls) inside the namespace, and interface settings such as the MAC address or MTU |
| `portmap` | host rules that send a host port to the pod's port, the way Kubernetes `hostPort` works |
| `bandwidth` | a token bucket filter (TBF), a traffic shaper, that limits the pod's traffic in and out |
| `firewall` | rules that allow traffic to and from the container through iptables or firewalld |
| `sbr` | source-based routing: replies leave through the interface their traffic came in on |

**Capabilities: data only the runtime has.** Some settings differ for every pod, so they can't be written in a file in advance: which host ports this pod publishes, or how much bandwidth it may use. The specification solves this with **capabilities**. A plugin entry declares the ones it understands, for example `"capabilities": {"portMappings": true}`. When the runtime builds that plugin's request configuration, it puts the pod's data for every declared capability into `runtimeConfig`, and leaves out everything else.

containerd provides `portMappings` from the pod's `hostPort` fields, and `bandwidth` from the pod's `kubernetes.io/ingress-bandwidth` and `kubernetes.io/egress-bandwidth` annotations (free-form notes stored with a Kubernetes object). A plugin entry without the declaration never sees them, which is the most common reason a `hostPort` "does nothing".

**Why declare, rather than send everything.** The specification sets capabilities against the older generic arguments: those go to every plugin "with no indication if they are going to be consumed", while a capability must be declared, so the runtime can tell whether a given network configuration supports it at all ([CNI specification 1.1.0, Deriving runtimeConfig](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#deriving-runtimeconfig)).

The names themselves are not in the specification. They live in a separate conventions document, which describes ways of passing information that need no update to the specification, and agrees common names so that plugins work across runtimes ([CNI conventions](https://github.com/containernetworking/cni/blob/main/CONVENTIONS.md)). Kubernetes leans on this directly: to support a pod's host port, its documentation says the configuration must declare the port-mappings capability ([Kubernetes: Network plugins, Support hostPort](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/#support-hostport)).

```show
title: Capabilities reach only the plugins that ask
text: Step through a pod with hostPort 8080 being added to a list where portmap declares portMappings and tuning declares nothing.
simplifies: Two of the list's plugins are shown; the main plugin before them and its result are left out. The port mapping is the specification's example, host port 8080 to container port 80.
stage:
  nodes:
    rt: {at: [40, 140], icon: "⚙", label: containerd}
    tu: {at: [340, 40], icon: "⚙", label: "tuning (no capabilities)"}
    pm: {at: [340, 240], icon: "⚙", label: "portmap (portMappings)"}
    node: {at: [620, 240], kind: server, label: "node's NAT rules"}
  links: [rt-tu, rt-pm, pm-node]
simulate:
  - caption: The pod's spec asks for hostPort 8080 to containerPort 80. containerd turns that into a capability argument named portMappings.
    ports: {rt:pm: {text: "portMappings ready", tone: info}}
  - caption: tuning's entry declares no capabilities, so its runtimeConfig is empty. It never learns about the port.
    send: [{from: rt, to: tu, label: "runtimeConfig: {}"}]
    ports: {rt:tu: {text: "no port data", tone: muted}}
  - caption: portmap's entry declares portMappings, so its runtimeConfig carries the mapping.
    send: [{from: rt, to: pm, label: "portMappings: 8080 → 80/tcp"}]
  - caption: portmap writes NAT rules on the node, so traffic to the node's port 8080 reaches the pod's port 80. Take the capabilities line out of its entry and the pod still starts, but nothing listens on 8080.
    send: [{from: pm, to: node, label: "8080 → pod:80"}]
    ports: {pm:node: {text: "hostPort works", tone: ok}}
```

<details class="deeper"><summary>Going deeper: CNI_ARGS against capabilities and runtimeConfig</summary>

The specification gives a runtime two ways to pass per-call data, and they behave differently:

| | `CNI_ARGS` (generic arguments) | capability arguments |
|---|---|---|
| How they travel | one environment variable, `KEY=value` pairs separated by `;` | inside the request configuration on standard input, under `runtimeConfig` |
| Values | short strings | any JSON value: lists, objects, numbers |
| Who gets them | every plugin in the list, with no sign of whether anyone uses them | only a plugin whose entry declares that capability under `capabilities` |
| Who names them | the runtime (containerd sets `K8S_POD_NAME` and the others) | the CNI project's conventions document: `portMappings`, `bandwidth`, `mac`, `ips` and more |

So `CNI_ARGS` suits small labels that any plugin may read, such as the pod's name for Multus. Capabilities suit structured data that should reach only the plugin that understands it, such as a port mapping list. When you drive a list by hand, `cnitool` takes both from its own environment: `CNI_ARGS` as it is, and `CAP_ARGS` as a JSON object of capability arguments, for example `CAP_ARGS='{"portMappings":[{"hostPort":8080,"containerPort":80,"protocol":"tcp"}]}'`.

</details>

```quiz
question: "You put the `bandwidth` plugin in the list without a `capabilities` line, and give a pod the annotation `kubernetes.io/ingress-bandwidth: 1M`. The pod starts, but no shaper appears. Why?"
choices:
  - text: "The annotation needs a restart of containerd to take effect"
    why: "containerd reads the annotation for every new sandbox; nothing needs restarting."
  - text: "Without the declaration, the runtime never puts the limit into `bandwidth`'s `runtimeConfig`"
    correct: true
    why: "Capability data reaches only the plugins whose entry declares that capability. `bandwidth` ran, but it was never told the limit, so it had nothing to apply."
  - text: "`bandwidth` reads the limit from `CNI_ARGS`, and containerd doesn't put it there"
    why: "The limit travels as a capability argument, not in `CNI_ARGS`; the declaration is what lets it through."
```

## Where containerd finds the plugins, and why a node waits

**The plain idea.** A new office has a reception desk but nobody has told it which phone company to call. Until a contract arrives in its in-tray, it can't promise any visitor a phone. A node without a CNI configuration is that desk: the kubelet reports the node as not ready, and ordinary pods wait. (Pods that use the host's own network are the exception, and the next section shows why that matters.)

**Why containerd, and not the kubelet.** Since Kubernetes 1.24 the container runtime loads the CNI plugins, and the kubelet no longer manages them ([Kubernetes: Network plugins, Installation](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/#installation)). That is why every path and setting below belongs to containerd.

**Two directories.** containerd's CRI plugin reads two settings, with these defaults:

| Setting | Default | What is there |
|---|---|---|
| `conf_dir` | `/etc/cni/net.d` | network configurations: files ending in `.conflist`, or the older single-plugin `.conf` and `.json`, which the library converts into a one-plugin list |
| `bin_dirs` | `/opt/cni/bin` | the plugin executables, passed to every plugin as `CNI_PATH` |
| `max_conf_num` | `1` | how many configuration files to load from `conf_dir` |

**The first file wins.** containerd's CNI library sorts the files in `conf_dir` by name and treats the first one as the pod's default network, which gets the interface `eth0`. With `max_conf_num` at its default of 1, it loads only that one file; every other file is ignored. That is why network add-ons name their files with a number in front, like `10-flannel.conflist`, and why Multus installs itself as `00-multus.conf`: it has to sort first to be the one containerd calls.

Separately, containerd always runs the reference `loopback` plugin, so every pod's `lo` is up; Kubernetes requires that loopback interface in every sandbox.

**Why the node is NotReady.** When `conf_dir` has no configuration, containerd's CNI library reports "cni plugin not initialized". containerd's CRI status then marks its `NetworkReady` condition false, with the reason `NetworkPluginNotReady`. The kubelet reads that status, records "container runtime network not ready", and sets the node's `Ready` condition to false. The moment a valid file appears, containerd loads it, the condition turns true, and the node goes `Ready`, without a restart.

For a configuration at version 1.1.0, containerd also runs the plugins' `STATUS` when it reports that condition, so a plugin can say "not ready" itself.

<details class="deeper"><summary>Going deeper: what containerd keeps on disk</summary>

- **The stored result.** The specification says the runtime must keep the final `ADD` result, because `CHECK` and `DEL` need it. libcni, which containerd's CNI library calls, writes it under `/var/lib/cni/results/`, in one file per attachment named `<network>-<container ID>-<interface>`, for example `labnet-` followed by the 64-character ID and `-eth0`. Next to the result the file keeps the call's `CNI_ARGS`, capability arguments and namespace path, so a later `DEL` or `GC` can repeat the call exactly. When the file is gone, `DEL` still runs, only without a `prevResult`.
- **The pod's address.** containerd takes the pod IP from the result of the default network, the one from the first file, even when other networks are attached too.
- **k3s.** k3s runs containerd inside its own binary and writes containerd's settings from its own template, which leaves the CNI directories at containerd's defaults unless k3s fills them in. The k3s documentation's way to use another network add-on is to start k3s with `--flannel-backend=none` and install the add-on, whose files you then read in `/etc/cni/net.d`. The `cni-plugins` nodes start k3s that way, and the labs read and write the default paths above. k3s's containerd logs to `/var/lib/rancher/k3s/agent/containerd/containerd.log`.

</details>

<details class="deeper"><summary>Going deeper: when the kubelet still ran the plugins</summary>

Before Kubernetes 1.24 the kubelet could manage the CNI plugins itself, through its own command-line settings for the plugin folder and the network plugin. Kubernetes 1.24 removed those settings, and managing CNI is "no longer in scope for kubelet": the container runtime is configured to load the plugins instead ([Kubernetes: Network plugins, Installation](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/#installation)).

</details>

```show
title: A node goes Ready when the first configuration lands
text: Step through node n1 in cni-plugins-write-a-plugin, which starts with no network plugin at all, as you install yours.
simplifies: The kubelet's status loop and the scheduler are folded into one step each. The file names are the lab's.
stage:
  nodes:
    kubelet: {at: [40, 40], kind: server, label: "kubelet · n1"}
    ctrd: {at: [300, 40], icon: "⚙", label: containerd}
    netd: {at: [300, 240], kind: host, label: "/etc/cni/net.d"}
    bin: {at: [560, 240], kind: host, label: "/opt/cni/bin"}
  links: [kubelet-ctrd, ctrd-netd, ctrd-bin]
tables:
  node n1:
    columns: [condition, value]
    rows: [[NetworkReady (containerd), "false: cni plugin not initialized"], [Ready (kubelet), "False"], [pod hello, Pending]]
simulate:
  - caption: k3s is up, but /etc/cni/net.d is empty. containerd's network condition is false, so the kubelet keeps n1 NotReady and pod hello waits.
    ports: {ctrd:netd: {text: empty, tone: bad}}
  - caption: You copy your plugin into /opt/cni/bin as pyite-cni. Nothing changes yet. containerd only looks at programs when a configuration names them.
    ports: {ctrd:bin: {text: pyite-cni, tone: info}}
  - caption: You write /etc/cni/net.d/10-pyite.conflist, a list whose one plugin has type pyite-cni. containerd sees the file, loads it as the default network, and its network condition turns true.
    ports: {ctrd:netd: {text: 10-pyite.conflist, tone: ok}}
    tables: {node n1: {set: [[NetworkReady (containerd), "true"]]}}
  - caption: The kubelet reads the runtime's status and sets n1 Ready. Pod hello is scheduled, and containerd runs pyite-cni with ADD for its sandbox.
    send: [{from: ctrd, to: kubelet, label: "NetworkReady=true"}]
    tables: {node n1: {set: [[Ready (kubelet), "True"], [pod hello, Running]]}}
```

```quiz
question: "`/etc/cni/net.d` holds `10-flannel.conflist` and `20-mynet.conflist`. Which network does a new pod get, and how would a meta plugin get in front of flannel?"
choices:
  - text: "Both: containerd attaches the pod to every file in the folder"
    why: "With `max_conf_num` at its default of 1, containerd loads only the first file by name and ignores the rest."
  - text: "flannel's; a meta plugin must sort first, as `00-multus.conf` does, and list flannel's network as its delegate"
    correct: true
    why: "containerd sorts the file names and uses the first as the default network. Multus takes that place and then calls flannel itself."
  - text: "mynet's, because the higher number wins"
    why: "The files are sorted by name in ascending order, so `10-` comes before `20-`, and the first one wins."
```

```quiz
question: "A node is NotReady with \"cni plugin not initialized\". You copy a valid `.conflist` into `/etc/cni/net.d`. What else must you do?"
choices:
  - text: "Restart containerd, so it reads the folder again"
    why: "containerd watches the folder and loads a new valid file by itself."
  - text: "Nothing: containerd loads the file, its network condition turns true and the kubelet sets the node Ready"
    correct: true
    why: "containerd watches the folder, so the node recovers without a restart. The condition only says a configuration loaded: a plugin the file names but `/opt/cni/bin` lacks shows up later, when a pod's `ADD` fails."
  - text: "Delete and re-create the node object"
    why: "The node object is fine; only the runtime's network condition was false, and the kubelet updates the node's status on its own."
```

## Before the network exists: pods on the host's network

**The plain idea.** Back at the new office building: the phone company's own installers don't need a phone line to get in and work. They bring their own tools and use the building's power. A network add-on is in the same position on a fresh node. Its job is to install the network, so it can't wait for one.

**A pod that skips CNI.** A pod with `hostNetwork: true` in its spec shares the node's own network namespace: it sees the node's interfaces and addresses, and gets no `eth0` of its own. For such a pod, containerd creates no new namespace and runs no CNI plugin at all. And the kubelet, which refuses to start ordinary pods while the runtime's network isn't ready (with a `NetworkNotReady` event, "network is not ready"), makes an exception for host-network pods. So a host-network pod can run on a node that is NotReady for want of a network.

**The second gate: scheduling.** The node controller taints a node that is not ready with `node.kubernetes.io/not-ready`, and a pod without a matching toleration is not placed there. A network add-on's agent therefore runs as a DaemonSet, one pod per node, on the host network, and with tolerations for those taints. Calico's manifest, for example, gives `calico-node` `hostNetwork: true` and tolerations for every `NoSchedule` and `NoExecute` taint; Cilium's agent DaemonSet also runs with `hostNetwork: true`.

**How the add-on installs itself.** The agent's pod mounts the node's `/opt/cni/bin` and `/etc/cni/net.d` from the host. In Calico's manifest an init container, `install-cni`, copies Calico's plugin binaries into the first and writes `10-calico.conflist` into the second; Cilium's has an init container named `install-cni-binaries`. From there it is the story of the previous section: containerd finds the file, its network condition turns true, the node goes Ready, and the ordinary pods that were waiting get their sandboxes.

```show
title: A network add-on bootstraps a NotReady node
text: Step through a fresh node with no CNI configuration, as a host-network agent pod installs the network that the node's ordinary pods are waiting for.
simplifies: The DaemonSet controller, the scheduler and the kubelet's status loop are folded into the steps. The pod and file names are those in Calico's manifest (calico-node, install-cni, 10-calico.conflist); web stands for any ordinary pod.
stage:
  nodes:
    agent: {at: [40, 40], kind: host, label: "calico-node (host net)"}
    ctrd: {at: [320, 140], icon: "⚙", label: containerd}
    netd: {at: [40, 240], kind: server, label: "host: /etc/cni/net.d"}
    web: {at: [600, 140], kind: host, label: "pod web"}
  links: [agent-ctrd, agent-netd, ctrd-netd, ctrd-web]
tables:
  the node:
    columns: [what, state]
    rows: [[Ready, "False: cni plugin not initialized"], [calico-node, Pending], [web, Pending]]
simulate:
  - caption: The node has joined the cluster, but /etc/cni/net.d is empty. The node is NotReady and tainted not-ready. web has no toleration and waits.
    ports: {ctrd:netd: {text: empty, tone: bad}}
  - caption: calico-node tolerates the taint, so it is placed on the node. It asks for hostNetwork, so containerd makes no namespace for it and calls no plugin, and the kubelet starts it although the network isn't ready.
    send: [{from: ctrd, to: agent, label: "sandbox in the host's netns"}]
    tables: {the node: {set: [[calico-node, "Running (host network)"]]}}
  - caption: Its install-cni init container, with the host's folders mounted, copies Calico's plugins into /opt/cni/bin and writes 10-calico.conflist into /etc/cni/net.d.
    send: [{from: agent, to: netd, label: "write 10-calico.conflist"}]
    ports: {agent:netd: {text: installed, tone: ok}}
  - caption: containerd loads the new file as its default network. Its network condition turns true, the kubelet sets the node Ready, and the taint is removed.
    ports: {ctrd:netd: {text: 10-calico.conflist, tone: ok}}
    tables: {the node: {set: [[Ready, "True"]]}}
  - caption: web is placed now, and gets an ordinary sandbox, created with a CNI ADD to Calico's plugin. The agent that installed the network never needed one.
    send: [{from: ctrd, to: web, label: "CNI ADD → eth0"}]
    tables: {the node: {set: [[web, Running]]}}
```

You see the first half of this story in `cni-plugins-write-a-plugin`, where n1 starts with no configuration at all and you are the one who installs the network.

```quiz
question: "A fresh node is NotReady because `/etc/cni/net.d` is empty. Which pod can still start on it?"
choices:
  - text: "Any pod with a `nodeName` set, because it bypasses the scheduler"
    why: "Skipping the scheduler doesn't help: the kubelet itself refuses to start a pod that needs a network while the runtime's network isn't ready."
  - text: "None: nothing runs on a NotReady node"
    why: "Then no network add-on could ever install itself, because its own agent is a pod on that node."
  - text: "A pod with `hostNetwork: true` that tolerates the not-ready taint"
    correct: true
    why: "It needs no CNI call, so the kubelet makes an exception for it, and the toleration lets it be placed. That is how a network add-on's agent bootstraps the node."
```

## Two ways to wire a pod: a bridge, or a route per pod

**The plain idea.** You can connect the offices on one floor in two ways. Either you run every office's cable to one shared switch in the corridor, so the offices are on one network and talk directly. Or you run every cable straight to the floor's router, so each office is its own tiny network and every call goes through the router. Both work; they differ in what the host can see and control.

**A bridge.** The `bridge` plugin, and flannel's plugin, which hands each pod to `bridge` with the node's /24, plug every pod's veth into one Linux bridge, `cni0`. Every pod gets an address in the node's subnet, say `10.42.1.5/24`, and the bridge holds the gateway `10.42.1.1`. Two pods on the same node reach each other directly, at layer 2, through the bridge, after asking for each other's MAC address with the Address Resolution Protocol (ARP). Traffic to anywhere else goes to the bridge's address and is routed by the host.

**A route per pod.** Calico's style, which the plugin you write in `cni-plugins-write-a-plugin` copies, has no bridge at all. Each pod gets a veth to the host and a **/32**, an address with no neighbors: `10.42.0.10/32`. Its only routes are a route to the link-local address `169.254.1.1` "on this link" and a default route through it. No interface anywhere owns `169.254.1.1`. Instead, **proxy ARP** is switched on for the host's end of the veth, so the host's kernel answers the pod's ARP question with its own MAC address.

The host has one route per pod, `10.42.0.10/32 dev cni…`, and routes everything, even between two pods on the same node.

<details class="deeper"><summary>Going deeper: why Calico routes every pod</summary>

Calico's documentation gives the reasons. Each host acts as a router for the pods it hosts. A link-local gateway costs no address from the pod range and needs no configuration. And because pods on a shared bridge can reach each other without passing through the host's routing, Calico couldn't enforce its security rules between them; with a route per pod, every packet crosses the host, where the policy is. The cost is a routing table that looks odd to a LAN engineer, though routes with explicit next hops are common in wide-area networks.

</details>

```mermaid
flowchart TB
  subgraph B["Bridge (bridge plugin, flannel's cni0)"]
    P1["pod 10.42.1.5/24"] --- BR["cni0 10.42.1.1"]
    P2["pod 10.42.1.6/24"] --- BR
  end
  subgraph R["Route per pod (Calico style, pyite-cni)"]
    Q1["pod 10.42.0.10/32<br/>default via 169.254.1.1"] --- H["host: proxy ARP on each veth<br/>10.42.0.10/32 dev cni…<br/>10.42.0.11/32 dev cni…"]
    Q2["pod 10.42.0.11/32<br/>default via 169.254.1.1"] --- H
  end
```

```show
title: A pod with a /32 sends its first packet
text: Step through pod hello (10.42.0.10/32) on n1 reaching pod client (10.42.0.11/32) on the same node, in the routed style of cni-plugins-write-a-plugin.
simplifies: The host's two veth ends are drawn as one host. The reply and the host's own ARP toward client are left out. The addresses are the lab's plan, pods from 10.42.0.10 up.
stage:
  nodes:
    hello: {at: [40, 140], kind: host, label: "hello 10.42.0.10/32"}
    host: {at: [320, 140], kind: router, label: "n1 (host)"}
    client: {at: [600, 140], kind: host, label: "client 10.42.0.11/32"}
  links: [hello-host, host-client]
tables:
  hello's routing table:
    columns: [destination, via]
    rows: [["169.254.1.1", "dev eth0 (on link)"], [default, "169.254.1.1"]]
  n1's routes to pods:
    columns: [destination, via]
    rows: [["10.42.0.10/32", "dev cni… (hello)"], ["10.42.0.11/32", "dev cni… (client)"]]
simulate:
  - caption: hello sends to 10.42.0.11. With a /32 nothing is on its own subnet, so it uses the default route, via 169.254.1.1.
    ports: {hello:host: {text: "next hop 169.254.1.1", tone: info}}
  - caption: hello needs 169.254.1.1's MAC address and asks with ARP. No interface owns that address.
    send: [{from: hello, to: host, label: "ARP: who has 169.254.1.1?"}]
  - caption: The host's end of hello's veth has proxy ARP on, so the host's kernel answers with that veth's own MAC address.
    send: [{from: host, to: hello, label: "ARP: at the host veth's MAC"}]
    ports: {hello:host: {text: proxy ARP answered, tone: ok}}
  - caption: hello sends the packet to that MAC. The host receives it, looks up 10.42.0.11, finds the /32 route to client's veth, and routes it there. Pod-to-pod traffic on one node went through the host's routing table, where a policy engine can see it.
    send: [{from: hello, to: host, label: "10.42.0.10 → 10.42.0.11"}, {from: host, to: client, label: "routed, /32 route"}]
    ports: {host:client: {text: "routed by n1", tone: ok}}
```

```quiz
question: "A pod has `10.42.0.10/32` and a default route via `169.254.1.1`, but no interface anywhere owns `169.254.1.1`. Its pings to another pod fail. What do you check on the host first?"
choices:
  - text: "That some host interface has `169.254.1.1` configured"
    why: "The design never puts that address on an interface; adding it would hide the real problem."
  - text: "Proxy ARP on the host's end of the pod's veth, and the host's `/32` route back to the pod"
    correct: true
    why: "The pod's ARP question for `169.254.1.1` is answered only by proxy ARP, and the reply comes back only if the host has the `/32` route to the pod's veth."
  - text: "That the pod and its peer are on the same bridge"
    why: "In the routed style there is no bridge: every packet, even between two pods on one node, is routed by the host."
```

## Plugins that call other plugins: Multus

**The plain idea.** Some offices need two phone lines: the normal company line and a direct line to a supplier. The phone company can't install both with one call, so the building hires a coordinator. Reception only ever calls the coordinator; the coordinator calls each phone company in turn and reports back.

**Why it is needed.** containerd calls one network for a pod, the one in the first file. That gives every pod one interface, `eth0`, on the cluster network. Some workloads, such as storage traffic or network functions, need a second interface on a different network.

**How Multus does it.** **Multus** is a meta plugin of the second kind, one that runs whole other networks instead of changing an interface: "a CNI plugin that can call multiple other CNI plugins". It installs its configuration as `/etc/cni/net.d/00-multus.conf`, so it sorts first and containerd calls it for every pod. In its configuration it lists the cluster network as a **delegate**; Multus runs that delegate for `eth0`, and the first delegate's address becomes the pod's IP.

Then Multus reads the pod's annotation `k8s.v1.cni.cncf.io/networks`, a comma-separated list of extra network names. Each name refers to a **NetworkAttachmentDefinition**, a Kubernetes custom resource (an object type an add-on defines) whose body is an ordinary CNI configuration, such as `macvlan` on a storage interface. Multus calls those plugins too, naming the new interfaces `net1`, `net2` and so on, and writes what each got into the pod's `k8s.v1.cni.cncf.io/network-status` annotation.

**Why an annotation and a custom resource.** A pod's spec has no field for a second network, and Multus didn't invent its own format for one. It follows the "Kubernetes Network Custom Resource Definition De-facto Standard", put forward by the Kubernetes Network Plumbing Working Group as a common way to describe extra network attachments ([Multus CNI README](https://github.com/k8snetworkplumbingwg/multus-cni#how-it-works)). The extra networks stay Multus's business: the pod's IP that Kubernetes reports is still the eth0 address, as the question below shows.

**Its file, and what it needs.** `00-multus.conf` is in the old single-plugin format: one object with `"type": "multus"` and no `plugins` list, the format specification 1.0.0 removed. It works because libcni converts it into a one-plugin list as it loads it. To read the definitions and annotations, Multus needs a kubeconfig file that lets it talk to the Kubernetes application programming interface (API).

<details class="deeper"><summary>Going deeper: thin and thick Multus</summary>

The classic Multus is a "thin plugin": one executable that does all of this itself each time it is called. Since version 4.0 there is also a "thick plugin": a small shim executable speaks CNI to the runtime and passes each request over a local socket to a `multus-daemon`, which fetches the definitions and calls the delegates. The contract between the runtime and the shim is still the same CNI call.

</details>

```show
title: Multus gives pod db a second interface
text: Step through containerd adding pod db, which asks for the storage network, on n1 of cni-plugins-multus.
simplifies: The API lookups are one step; the chained plugins after pyite-cni are left out. Names and ranges are the lab's (pyite-cni for eth0, macvlan on n1's eth2 for the storage LAN 192.168.30.0/24).
stage:
  nodes:
    ctrd: {at: [40, 140], icon: "⚙", label: containerd}
    multus: {at: [300, 140], icon: "⚙", label: "multus (00-multus.conf)"}
    api: {at: [300, 20], kind: server, label: Kubernetes API}
    pyite: {at: [560, 40], icon: "⚙", label: "pyite-cni → eth0"}
    mv: {at: [560, 240], icon: "⚙", label: "macvlan → net1"}
  links: [ctrd-multus, multus-api, multus-pyite, multus-mv]
tables:
  pod db:
    columns: [interface, network]
    rows: [[eth0, none], [net1, none]]
simulate:
  - caption: 00-multus.conf sorts first in /etc/cni/net.d, so containerd's one network for every pod is Multus. It calls Multus with ADD and eth0.
    send: [{from: ctrd, to: multus, label: "ADD eth0"}]
  - caption: Multus calls its delegate, the pyite list, exactly as containerd would have. The pod gets eth0 on the cluster network, and that address becomes the pod's IP.
    send: [{from: multus, to: pyite, label: "ADD eth0"}]
    tables: {pod db: {set: [[eth0, "pyite (cluster)"]]}}
  - caption: Multus reads pod db's annotation k8s.v1.cni.cncf.io/networks, which says storage, and fetches the NetworkAttachmentDefinition named storage from the API.
    send: [{from: multus, to: api, label: "get storage"}]
  - caption: Its body is a CNI configuration, macvlan on eth2 with host-local addresses. Multus calls macvlan with the interface name net1.
    send: [{from: multus, to: mv, label: "ADD net1"}]
    tables: {pod db: {set: [[net1, "storage (192.168.30.0/24)"]]}}
  - caption: Multus writes both attachments into the pod's network-status annotation and returns the eth0 result to containerd. To containerd it was one ordinary CNI call.
    send: [{from: multus, to: api, label: "network-status"}, {from: multus, to: ctrd, label: "result (eth0)"}]
    ports: {ctrd:multus: {text: "one call, two networks", tone: ok}}
```

```quiz
question: "Multus is in front, and pod db asks for the extra network storage. Which address does `kubectl get pod db -o wide` show?"
choices:
  - text: "The storage address on `net1`, because it was added last"
    why: "Extra networks are reported in the `network-status` annotation; they never become the pod's IP."
  - text: "The `eth0` address from Multus's first delegate, the cluster network"
    correct: true
    why: "Multus returns only the first delegate's result to containerd, and containerd takes the pod IP from the default network's result."
  - text: "Both addresses, one per line"
    why: "containerd sees one CNI call and one result, for `eth0`; the second interface is Multus's own business."
```

## What goes wrong, and how you'd see it

**The plain idea.** A plugin has no screen of its own. When a call fails, its one-line message travels up through three programs, and each wraps it in its own words, like a complaint relayed from the workshop to the front desk. Reading a failure means knowing which layer said which part.

**The layers in one message.** A failed `ADD` for a pod ends up as a Kubernetes event on that pod, and each layer adds a piece:

| Layer | What it adds | Where it comes from |
|---|---|---|
| the kubelet | the event, reason `FailedCreatePodSandBox`, starting "Failed to create pod sandbox:" | its call to the runtime, `RunPodSandbox`, failed |
| containerd | "failed to setup network for sandbox" and the sandbox's ID | its network setup for the new namespace failed |
| libcni | `plugin type="…" name="…" failed (add):`, naming the plugin entry and the network | a plugin in the list exited with an error, or couldn't be run at all |
| the plugin, or its IPAM helper | the error object's `msg`, the actual reason | the plugin's own check failed |

The last part says what broke; the `type=` part says which plugin of the list said it. The same text is in containerd's log, on a k3s node `/var/lib/rancher/k3s/agent/containerd/containerd.log`.

**Where to read it.** `kubectl describe pod <name>` ends with the pod's events, newest last; `kubectl describe node <name>` shows the node's conditions, where a missing network shows in `Ready`. To pick out one kind of event or field:

| Command and argument | What it does |
|---|---|
| `kubectl get events` | lists recorded events |
| `-A` | in every namespace, not only `default` |
| `--field-selector reason=FailedCreatePodSandBox` | only events with that reason; the field selector filters on the server |
| `-o custom-columns=MSG:.message` | print one column, headed `MSG`, holding each event's `message` field |
| `--no-headers` | leave out that heading line |
| `\| grep '<text>' \| head -1` | keep the first line that contains the text |
| `kubectl get node <name> -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}'` | print only the message of the node's `Ready` condition; the `[?(…)]` part picks the condition whose `type` is `Ready` |
| `grep -m1 '<text>' <file>` | print the first line of the file that contains the text (`-m1`: stop after one match) |

Events are kept only for a while (the API server's `--event-ttl`, one hour by default), so an old failure may have left nothing but a pod stuck in `ContainerCreating`. The four failures below are the ones you'll meet most often.

### 1. The address pool is empty

**What it means.** host-local walked its whole range and found every address taken by a lease file. The plugin that called it, say `bridge`, fails the `ADD` with host-local's message, and the pod's sandbox is never made. The pod shows `ContainerCreating`, and every new pod on that node that needs this network waits the same way. Pods on other nodes, with their own ranges, are fine.

**How you'd see it.** The event's last part is host-local's message, "no IP addresses available in range set:", followed by the range it searched. From a run on a node whose range ran out (range left out, as `…`):

```text
Failed to create pod sandbox: rpc error: code = Unknown desc = failed to setup network for sandbox "7461f977…": plugin type="bridge" failed (add): failed to allocate for range 0: no IP addresses available in range set: …
```

### 2. A plugin named in the list isn't there

**What it means.** Every `type` in the list, and every `ipam.type`, is the name of a program that must be in a directory of `CNI_PATH`, on this node. When libcni can't find one, it can't even start the call, and the `ADD` fails at that plugin. Because a list runs in order, the plugins before it already did their work, and the runtime's `DEL` has to clean that up. The node itself stays `Ready`, because the configuration file loaded fine: nothing checks the programs until a pod needs them.

**How you'd see it.** libcni's message is "failed to find plugin", the type in quotes, and the directories it searched. From a run on a node missing a plugin (its name left out, as `…`): the pod's event, then containerd's log, where the clean-up `DEL` fails the same way:

```text
Failed to create pod sandbox: rpc error: code = Unknown desc = failed to setup network for sandbox "70292235…": plugin type="…" failed (add): failed to find plugin "…" in path [/opt/cni/bin]
```

```text
time="2026-12-26T01:32:33.087263551Z" level=error msg="Failed to destroy network for sandbox \"70292235…\"" error="plugin type=\"…\" failed (delete): failed to find plugin \"…\" in path [/opt/cni/bin]"
```

### 3. The node has no network configuration

**What it means.** containerd found no file in `conf_dir`. Its CNI library reports "cni plugin not initialized", containerd sets `NetworkReady` false with the reason `NetworkPluginNotReady`, and the kubelet turns that into the node's `Ready` condition, false. No `ADD` was even tried, so there is no sandbox event; ordinary pods are simply not placed on the node, while host-network pods still run.

**How you'd see it.** First the node's status, then its `Ready` condition's message, then containerd's own log line, from a run on a node that has no configuration yet:

```text
NAME   STATUS     ROLES           AGE     VERSION
n1     NotReady   control-plane   8m47s   v1.37.4+k3s1
```

```text
container runtime network not ready: NetworkReady=false reason:NetworkPluginNotReady message:Network plugin returns error: cni plugin not initialized
```

```text
time="2026-12-26T01:15:35.649355672Z" level=warning msg="failed to load cni during init, please check CRI plugin status before setting up network for pods" error="cni config load failed: no network config found in /etc/cni/net.d: cni plugin not initialized: failed to load cni config"
```

### 4. The plugin ran and returned its own error

**What it means.** Everything was found and run, and a plugin decided the request can't be done: an invalid configuration (code 7), an interface name that already exists in the namespace, a missing setting. The message is the plugin's own `msg`, after the `type=` of the plugin that sent it.

**How you'd see it.** In the same event, with the plugin's own words at the end. Read the `type=` part first: in a list of several plugins, it tells you which entry of the file to look at.

<details class="deeper"><summary>Going deeper: what to check next, failure by failure</summary>

- **The address pool is empty.** Compare the range in the message with the number of pods the node should carry, and count the lease files in `/var/lib/cni/networks/<network>/`. A lease whose container ID no running pod has is a leak, which a `DEL` that never ran leaves behind.
- **A plugin named in the list isn't there.** List the directory the message names on the node where the pod is, and compare it with every `type` in that node's configuration, including chained plugins and the IPAM helper. Two nodes with the same file can still differ in their programs.
- **The node has no network configuration.** Look in `/etc/cni/net.d` on that node. Empty means the network add-on hasn't installed itself yet: look at its agent pod. A file that is there but still not loaded failed to parse, for example invalid JSON or no `name`; containerd's log records the load error.
- **The plugin returned its own error.** Read the configuration entry of the plugin the `type=` part names, and the plugin's documentation for that setting; run the same list by hand with `cnitool` on a test namespace to see the error without a pod in the way.

</details>

```show
title: One failed ADD, wrapped layer by layer
text: Step through an ADD on network labnet whose range has no free address, and watch each program wrap the message before it reaches the pod's events.
simplifies: The runtime's DEL after the failure is left out. The network and range are labnet from cni-plugins-by-hand; each wrapping text is the source code's (host-local, libcni, containerd, the kubelet), shortened.
scene:
  type: ladder
  from: "source: host-local, libcni api.go, containerd sandbox_run.go, kubelet"
  parties: [{kubelet: kubelet}, {ctrd: "containerd + libcni"}, {br: bridge}, {hl: host-local}]
simulate:
  - caption: The kubelet asks containerd for a sandbox. containerd makes the namespace and runs labnet's list, starting with bridge.
    send:
      - {from: kubelet, to: ctrd, label: RunPodSandbox}
      - {from: ctrd, to: br, label: "ADD, labnet"}
  - caption: bridge needs an address and runs its helper, host-local, with the same environment and configuration.
    send: [{from: br, to: hl, label: "ADD (IPAM)"}]
  - caption: host-local walks 10.88.0.0/24 and finds a lease file for every address. It exits with an error object whose msg starts with its own words.
    send:
      - from: hl
        to: br
        label: "error: no IP addresses available"
        pdu: {proto: CNI error, msg: "failed to allocate for range 0: …", then: "no IP addresses available in range set"}
  - caption: bridge can't build an interface without an address, so it fails with its helper's error. libcni, inside containerd, adds which plugin entry and which network failed.
    send:
      - from: br
        to: ctrd
        label: "error, exit non-zero"
        pdu: {proto: libcni error, adds: "plugin type=\"bridge\" name=\"labnet\"", then: "failed (add): …"}
  - caption: containerd adds that setting up the sandbox's network failed, and answers the kubelet's call with the whole chain.
    send:
      - from: ctrd
        to: kubelet
        label: "RunPodSandbox failed"
        pdu: {proto: CRI error, adds: "failed to setup network for sandbox", then: "the sandbox ID, then libcni's text"}
  - caption: The kubelet records the event FailedCreatePodSandBox on the pod and will try the sandbox again later. The first words are the kubelet's; the reason is at the end, in host-local's.
    mark: {kubelet: {text: FailedCreatePodSandBox, tone: bad}}
```

```quiz
question: "A pod's event ends with `failed to find plugin \"tuning\" in path [/opt/cni/bin]`. The node is `Ready` and other pods on it run. What do you conclude?"
choices:
  - text: "The node's CNI configuration file is missing"
    why: "Then the node would be NotReady with \"cni plugin not initialized\", and no `ADD` would be tried at all."
  - text: "The node's configuration lists a `tuning` entry, and that program isn't in `/opt/cni/bin` on this node"
    correct: true
    why: "libcni looks up each `type` in `CNI_PATH` when the plugin's turn comes. The file loaded fine, so the node is Ready; the gap shows only when a pod's list reaches that entry."
  - text: "The `tuning` plugin ran and rejected its configuration"
    why: "A plugin that ran answers with its own `msg`. \"failed to find plugin\" is libcni saying it couldn't start the program at all."
```

```quiz
question: "Pods on node A are stuck in `ContainerCreating` with \"no IP addresses available in range set\", while new pods on node B start fine. Both nodes use host-local. Why can B still give out addresses?"
choices:
  - text: "B's host-local borrows addresses from A's range"
    why: "host-local never talks to other nodes; each keeps its leases in files on its own disk."
  - text: "Each node has its own range and its own lease files, so A's range can be full while B's isn't"
    correct: true
    why: "host-local only keeps addresses unique on one host, which is why a cluster gives each node its own range. Running out is a per-node problem."
  - text: "B runs a newer version of the CNI specification"
    why: "The version decides which operations exist, not how many addresses a range holds."
```

## Summary

- A CNI plugin is an ordinary program. The runtime runs it once per operation, passes the parameters in environment variables and the network configuration on standard input, and reads the result from standard output.
- The contract splits the work: the runtime makes the pod's network namespace, and the plugin connects it to the network. Neither needs to know how the other does its part.
- The runtime calls ADD when a pod's sandbox is made and DEL when it stops. DEL must succeed even when parts are already gone, so a failed or repeated deletion doesn't leak an address.
- A configuration list runs its plugins in order on ADD, each given the result so far, and in reverse order on DEL.
- Address management is delegated: the main plugin calls an IPAM plugin itself. host-local keeps its leases in files on one node, so each node needs a range of its own.
- containerd uses only the first configuration file by name. With no file there the node is NotReady, and only pods on the host's network can start, which is how a network add-on installs itself.
- Pods can share a bridge, or each can have a route of its own through the host. In the second design every packet between pods crosses the host's routing, where a policy can be enforced.
- A failed ADD reaches you as a pod event in which each layer wrapped the message. The part that names the plugin says who failed, and the end says why.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Runtime | The program that runs CNI plugins; on a Kubernetes node, the container runtime | Concepts for this lesson |
| Attachment | One container joined to one network through one interface | Concepts for this lesson |
| Result | The JSON a plugin prints when it succeeds: interfaces, addresses, routes and DNS settings | A plugin is a program: configuration in, result out |
| ADD and DEL | The operations that connect a container to a network and undo it again | Six operations, and why DEL must never fail |
| GC | The operation that removes leftovers of attachments the runtime no longer has | Six operations, and why DEL must never fail |
| Configuration list | One network's plugins, run in order, each handed what the last one built | Configuration lists and chaining |
| Chained plugin | A plugin that changes an interface another plugin already made | Configuration lists and chaining |
| IPAM plugin | A helper that only picks addresses; the main plugin calls it, never the runtime | IP address management: a helper the plugin calls |
| Lease file | host-local's record of one reserved address, on the node's own disk | IP address management: a helper the plugin calls |
| Capability | Per-pod data, such as port mappings, that reaches only the plugins that declare it | Three families of plugins, and capabilities |
| Proxy ARP | The host answering an ARP question for an address it doesn't own, with its own MAC address | Two ways to wire a pod: a bridge, or a route per pod |
| Meta plugin | A plugin that calls other plugins; Multus runs the cluster network and then a pod's extra networks | Plugins that call other plugins: Multus |

## Check your understanding

Each section above ends with its own questions; these two tie the lesson together.

```quiz
question: "A plugin's `ADD` works when you run it by hand with `cnitool`, but in the cluster every pod on the node fails with `FailedCreatePodSandBox`. Which difference between the two runs is the first to check?"
choices:
  - text: "cnitool and containerd use different specifications, so plugins behave differently"
    why: "Both call the plugin through the same CNI contract, usually through the same library, libcni."
  - text: "Which file each one reads: containerd uses only the first file in `/etc/cni/net.d` by name, while cnitool picks the network you name"
    correct: true
    why: "If another file sorts first, containerd runs a different network than the one you tested. Compare the first file by name with the one you ran."
  - text: "cnitool runs the plugin as root and containerd doesn't"
    why: "Both run plugins with the privileges needed to change network namespaces; that isn't where they differ."
```

```quiz
question: "A cluster's network add-on is being installed on a fresh node, and its agent pod is stuck in `Pending`. The node is NotReady with \"cni plugin not initialized\". What is the most likely cause?"
choices:
  - text: "The agent pod can't get an IP address because the network isn't there yet"
    why: "The agent uses the host's network, so it needs no CNI call and no address of its own."
  - text: "The agent's DaemonSet lacks a toleration for the node's not-ready taint, so it is never placed there"
    correct: true
    why: "`Pending` means not scheduled. A NotReady node is tainted, and only pods that tolerate the taint are placed on it; add-ons ship with those tolerations for this reason."
  - text: "containerd must be restarted before any pod can start"
    why: "containerd picks up a new file in its configuration folder by itself; the agent can't write that file until it runs."
```


## Where you'll see this

- The `cni-plugins` series, four labs on two nodes:
  - `cni-plugins-by-hand`: the reference `bridge` and `host-local` plugins with `cnitool`, then with the environment variables and the configuration on standard input yourself; `ADD`, `CHECK` and `DEL`, and the lease files.
  - `cni-plugins-write-a-plugin`: a whole plugin in bash in the routed style, with a /32, a link-local gateway and proxy ARP, made a k3s node's only network.
  - `cni-plugins-chaining`: `tuning`, `portmap` and `bandwidth` after your plugin, each reading the result before it.
  - `cni-plugins-multus`: Multus in front, and a second interface from a NetworkAttachmentDefinition with `macvlan`.
- `cni-troubleshooting`: tickets on a two-node cluster, solved by reading pod events, node conditions, the node's files and containerd's log, as in "What goes wrong" above.
- Later modules in this area build on the contract: native routing with Calico and BGP (k8s-routing), kube-proxy's modes (k8s-services), extended Berkeley Packet Filter (eBPF) data paths (k8s-ebpf), and Cilium, which is itself a CNI plugin.

## Reference

- [CNI specification 1.1.0](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md), and the [current text](https://github.com/containernetworking/cni/blob/main/SPEC.md) (also at [cni.dev](https://www.cni.dev/docs/spec/)): the released-versions table (1.0.0 "removed non-list configurations"); `loadOnlyInlinedPlugins` and plugin entries aggregated from other sources (current text only, not in the 1.1.0 tag); the error codes 1–7, 11, 50 and 51; generic arguments (`CNI_ARGS`) against capability arguments; the terms runtime, plugin and network; the configuration format and `plugins` list; the parameters `CNI_COMMAND`, `CNI_CONTAINERID`, `CNI_NETNS`, `CNI_IFNAME`, `CNI_ARGS`, `CNI_PATH`; the operations `ADD`, `DEL` (best-effort, repeatable), `CHECK`, `STATUS` (codes 50 and 51), `GC` and `VERSION`; lifecycle and ordering rules; deriving `runtimeConfig` and `prevResult`; running a list in order and `DEL` in reverse; delegation to IPAM plugins; the result and error types and error codes; the `dbnet` appendix example used in the cards.
- [CNI specification 1.1.0](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md), for the reasons behind the design: the released-versions table (0.2.0 VERSION, 0.3.0 chaining and the rich result, 0.4.0 CHECK and prevResult on DEL, 1.0.0 lists only); the configuration "intended to be static" and unchanged between add and delete; the DEL examples (IPAM release without a namespace, DHCP release not critical, bridge cleanup); the node-loss exception to "every ADD gets a DEL"; GC removing stale reservations and continuing past errors; STATUS "purely informational"; the reason for disableCheck; delegation's rationale ("the same code", "orthogonal", not "a discrete chained plugin"); capabilities declared, unlike generic arguments.
- [CNI README](https://github.com/containernetworking/cni#why-develop-cni), "What is CNI?" and "Why develop CNI?": networking "highly environment-specific", a common interface to avoid duplication, the narrow scope (connectivity and cleanup) and why it makes the specification simple to implement (Introduction). "Who is using CNI?": the container runtimes and platforms (Kubernetes, OpenShift, Cloud Foundry, Apache Mesos, Amazon Elastic Container Service and others) and the third-party plugins (Calico, Cilium, Multus, ovn-kubernetes, Azure CNI, AWS VPC CNI and others) (Introduction).
- [CNI specification v0.1.0](https://github.com/containernetworking/cni/blob/spec-v0.1.0/SPEC.md#overview), Overview: the proposal "derived from the rkt Networking Proposal" at CoreOS.
- [CNI v1.2.0 release notes](https://github.com/containernetworking/cni/releases/tag/v1.2.0): the GC and STATUS verbs introduced with specification 1.1.0.
- [CNCF: Container Network Interface (CNI)](https://www.cncf.io/projects/container-network-interface-cni/): accepted to CNCF on May 23, 2017, at the Incubating maturity level.
- Tim Hockin (Google), ["Why Kubernetes doesn't use libnetwork"](https://kubernetes.io/blog/2016/01/why-kubernetes-doesnt-use-libnetwork/), Kubernetes blog, January 14, 2016: libnetwork and CNM arriving around Kubernetes 1.0; global drivers needing a key-value store; drivers given only an internal network ID; CNI simpler, no daemons, a plugin wrapped "with a simple shell script", rapid development and iteration.
- [CNI documentation](https://www.cni.dev/docs/): the project, the reference plugins and `cnitool`.
- [CNI plugins, current](https://www.cni.dev/plugins/current/): the reference plugins by family (main, IPAM, meta) and one line on what each does; the [bridge](https://www.cni.dev/plugins/current/main/bridge/) (default name `cni0`, `isGateway`, `ipMasq`), [ptp](https://www.cni.dev/plugins/current/main/ptp/), [macvlan](https://www.cni.dev/plugins/current/main/macvlan/) and [host-local](https://www.cni.dev/plugins/current/ipam/host-local/) (ranges, round-robin, `.2` and `.1` defaults, leases in `/var/lib/cni/networks/<network>`, unique on one host) pages.
- [containernetworking/plugins: host-local disk store](https://github.com/containernetworking/plugins/blob/main/plugins/ipam/host-local/backend/disk/backend.go): one file per address holding the container ID and interface name, `last_reserved_ip.<range>`, the `lock` file.
- [containernetworking/cni: libcni api.go](https://github.com/containernetworking/cni/blob/main/libcni/api.go): the result cache under `/var/lib/cni/results`, one file `<network>-<container ID>-<interface>` holding the result, arguments and namespace path; `DEL` without a cached result; `STATUS` and `GC` only for `cniVersion` 1.1.0 or later; `GCNetworkList` deleting cached attachments not in the valid list; the `plugin type="…" name="…" failed (add)` wrapping. [libcni conf.go](https://github.com/containernetworking/cni/blob/main/libcni/conf.go): a single-plugin `.conf` "upconverted" into a list (`ConfListFromConf`); plugin entries from a folder named after the network and `loadOnlyInlinedPlugins` (from [libcni v1.3.0](https://github.com/containernetworking/cni/blob/v1.3.0/libcni/conf.go)). [pkg/invoke/find.go](https://github.com/containernetworking/cni/blob/main/pkg/invoke/find.go): "failed to find plugin … in path …".
- [cnitool v1.3.0](https://github.com/containernetworking/cni/blob/v1.3.0/cnitool/cnitool.go): the `gc` and `status` commands, `gc` passing no valid attachments; the `CNI_ARGS` and `CAP_ARGS` variables.
- [CNI conventions](https://github.com/containernetworking/cni/blob/main/CONVENTIONS.md): the well-known capability arguments `portMappings`, `bandwidth`, `mac`, `ips` and others; ways of passing information that need no update to the specification, and common names so plugins work across runtimes.
- [host-local main.go](https://github.com/containernetworking/plugins/blob/main/plugins/ipam/host-local/main.go) and [allocator.go](https://github.com/containernetworking/plugins/blob/main/plugins/ipam/host-local/backend/allocator/allocator.go): "failed to allocate for range N", "no IP addresses available in range set", the walk from the last reserved address with wrap-around and the gateway skipped.
- [containerd: CRI plugin configuration](https://github.com/containerd/containerd/blob/main/docs/cri/config.md): `bin_dirs` (`/opt/cni/bin`), `conf_dir` (`/etc/cni/net.d`), `max_conf_num` (1), `conf_template`.
- [containerd/go-cni](https://github.com/containerd/go-cni/blob/main/opts.go): configuration files (`.conf`, `.conflist`, `.json`) sorted by name, the first one the default network, `.conf` files converted with `ConfListFromConf`; the `loopback` network; the `eth` interface prefix; "cni plugin not initialized" ([errors.go](https://github.com/containerd/go-cni/blob/main/errors.go)); `STATUS` only for 1.1.0 configurations, and an interface with no garbage-collection call ([cni.go](https://github.com/containerd/go-cni/blob/main/cni.go)).
- [containerd: CNI configuration syncer](https://github.com/containerd/containerd/blob/main/internal/cri/server/cni_conf_syncer.go): containerd watches the configuration folder and reloads it.
- [containerd: CRI status](https://github.com/containerd/containerd/blob/main/internal/cri/server/status.go) and [sandbox run](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_run.go): the `NetworkReady` condition, reason `NetworkPluginNotReady` and "Network plugin returns error:"; no network namespace and no CNI call for a host-network pod; the namespace and the CNI `ADD` before the sandbox starts; "failed to setup network for sandbox"; the `K8S_POD_*` and `IgnoreUnknown` CNI arguments; port mapping and bandwidth capabilities from the pod; [sandbox stop](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_stop.go): the pod network torn down when the sandbox stops.
- [Kubernetes: kubelet node status](https://github.com/kubernetes/kubernetes/blob/master/pkg/kubelet/nodestatus/setters.go): the node's `Ready` condition takes the runtime's network errors into account. [kubelet.go](https://github.com/kubernetes/kubernetes/blob/master/pkg/kubelet/kubelet.go): "container runtime network not ready", and ordinary pods refused with `NetworkNotReady` ("network is not ready", [errors.go](https://github.com/kubernetes/kubernetes/blob/master/pkg/kubelet/errors.go)) while host-network pods are let through. [kuberuntime_manager.go](https://github.com/kubernetes/kubernetes/blob/master/pkg/kubelet/kuberuntime/kuberuntime_manager.go) and [events](https://github.com/kubernetes/kubernetes/blob/master/pkg/kubelet/events/event.go): the `FailedCreatePodSandBox` event, "Failed to create pod sandbox:".
- [Kubernetes: Taints and tolerations](https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/), [well-known taints](https://kubernetes.io/docs/reference/labels-annotations-taints/#node-kubernetes-io-not-ready) and [DaemonSet](https://kubernetes.io/docs/concepts/workloads/controllers/daemonset/): the node controller's `node.kubernetes.io/not-ready` taint; the tolerations DaemonSet pods get, `network-unavailable` for host-network pods only.
- [kube-apiserver reference](https://kubernetes.io/docs/reference/command-line-tools-reference/kube-apiserver/): `--event-ttl`, default 1h0m0s.
- [Calico manifest](https://github.com/projectcalico/calico/blob/master/manifests/calico.yaml): `calico-node` with `hostNetwork: true`, tolerations for every `NoSchedule` and `NoExecute` taint, and the `install-cni` init container writing `10-calico.conflist` through the host's `/etc/cni/net.d` and `/opt/cni/bin`. [Cilium agent DaemonSet](https://github.com/cilium/cilium/blob/main/install/kubernetes/cilium/templates/cilium-agent/daemonset.yaml): `hostNetwork: true` and the `install-cni-binaries` init container.
- [k3s: basic network options](https://docs.k3s.io/networking/basic-network-options) (custom CNI with `--flannel-backend=none`, configurations read in `/etc/cni/net.d`), [k3s FAQ](https://docs.k3s.io/faq) (containerd's log at `/var/lib/rancher/k3s/agent/containerd/containerd.log`) and [k3s containerd template](https://github.com/k3s-io/k3s/blob/main/pkg/agent/templates/templates.go) (CNI directories written only when k3s sets them).
- [Kubernetes: Network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/): the runtime loads the CNI plugins; the loopback interface in every sandbox; `hostPort` through `portmap` and `portMappings`; traffic shaping through `bandwidth` and the ingress and egress annotations; CNI 0.4.0 or later required, 1.0.0 recommended; "A CNI plugin is required to implement the Kubernetes network model" (Introduction); before 1.24 the kubelet could manage CNI plugins, and since 1.24 that is "no longer in scope for kubelet" (Installation); declaring the port-mappings capability for host ports (Support hostPort).
- [flannel CNI plugin](https://github.com/flannel-io/cni-plugin): reads flanneld's subnet file and delegates to the `bridge` plugin by default, with `host-local` addresses and `isGateway` set.
- [Calico FAQ: why does my container have a route to 169.254.1.1?](https://docs.tigera.io/calico/latest/reference/faq): each host a router for its workloads, a /32 per pod, the link-local gateway, proxy ARP on the host's interface, and why a shared bridge would defeat policy.
- [Multus CNI](https://github.com/k8snetworkplumbingwg/multus-cni), its [quick start](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/quickstart.md), [usage guide](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/how-to-use.md) and [thick plugin](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/thick-plugin.md): a plugin that calls other plugins; `00-multus.conf` from the alphabetically first configuration; delegates, the first one giving the pod IP; NetworkAttachmentDefinition, the `k8s.v1.cni.cncf.io/networks` annotation, `net1`, the `network-status` annotation; the kubeconfig; thin and thick plugins; the "Kubernetes Network Custom Resource Definition De-facto Standard" of the Network Plumbing Working Group (README, How it works).
