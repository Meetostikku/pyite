# Chain plugins after your own

## Introduction

**What chaining is.** A Container Network Interface (CNI) network is a configuration list: its plugins run in order, and each is handed the result of the one before it (`cni-primer`). The first plugin builds the pod's interface; every plugin after it is a *chained* plugin that does one more job on what is already there. In this lab you chain three reference plugins after pyite-cni, the plugin you wrote in `cni-plugins-write-a-plugin`: `tuning`, `portmap` and `bandwidth`.

**Not there from the start.** The first CNI versions ran one plugin per network. Chaining arrived in
specification 0.3.0, in the same release as the "rich result type", the result with its lists of
interfaces, addresses and routes; 0.4.0 then added CHECK and passing the previous result on DEL, and
1.0.0 made the list the only format ([CNI specification 1.1.0, Released
versions](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#released-versions)).

**Where you meet it.** Kubernetes' own documentation points to two of these plugins: `portmap` for a pod's `hostPort`, and `bandwidth` for traffic shaping through the pod's ingress and egress annotations ([Kubernetes: network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/)).

**Where this lab fits.** This is the third of four labs in the `cni-plugins` series of the CNI module. It keeps n1's network from `cni-plugins-write-a-plugin`, and `cni-plugins-multus` then puts Multus in front of the whole chain.

## Before you start

- `cni-plugins-write-a-plugin`: pyite-cni is n1's network, and pods `hello` and `client` run on it. You
  know what the plugin's result holds and how each pod's veth is named.
- `cni-primer`: Container Network Interface (CNI) configuration lists and chaining in general. This lab
  explains again what it uses.
- Network Address Translation (NAT) rules in iptables, at the level of reading one.

## Scenario

Your plugin gives every pod an address and a route, and nothing else. The application teams now
want more: a bigger listen backlog in their pods, a web pod that answers on a port of the node
itself, and a limit on how fast a noisy pod can be sent data. You won't add any of that to
pyite-cni. You chain three reference plugins after it, each doing one job. Last, you let new pods
send bigger packets, which is the main plugin's job after all.

| Node | Role | Address | Where |
|---|---|---|---|
| `n1` | k3s node; network `pyite` in `/etc/cni/net.d/10-pyite.conflist` | `192.168.10.10/24` eth1 (the cluster local area network (LAN)) | lab eth1 |
| `lab` | outside the cluster; reaches pods via n1 | `192.168.10.20/24` eth1 | n1 eth1 |

Pods get `/32`s from `10.42.0.0/24`, from `.10` up.

## Concepts for this lab

**One list, several plugins.** A network configuration list runs its plugins in order on `ADD`.
The first one (the *main* plugin, pyite-cni) builds the interface. Each one after it gets the
result so far, inside its configuration as `prevResult`, does its one job, and prints the result
again (changed or not) for the next. The runtime keeps the last one. On `DEL` it runs them in
reverse order, each given the final result, so the last plugin's changes are undone first.

**What chaining is not for.** The specification sets some jobs apart from chaining: certain
operations "cannot reasonably be implemented as a discrete chained plugin", with address management
as its common example, so a main plugin calls its address-management helper itself ([CNI
specification 1.1.0, Section
4](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#section-4-plugin-delegation)).
A chained plugin is for work that can come after the interface exists.

Think of an assembly line: the first station builds the car and hands it on with its build sheet;
each later station reads the sheet, fits one part, and passes car and sheet along.

**The result is the build sheet.** That is why pyite-cni's result lists both ends of the veth.
Chained plugins find what they need there, not by guessing:

| Plugin | What it reads from `prevResult` | What it does |
|---|---|---|
| `tuning` | the pod's interface | sets sysctls (kernel settings under `/proc/sys/net`) inside the pod's network namespace |
| `portmap` | the pod's address in `ips` | adds destination Network Address Translation (NAT) rules on the node from a node port to the pod's port |
| `bandwidth` | the interface with no `sandbox`, the node's end of the veth | adds a traffic shaper on it |

**Capabilities and `runtimeConfig`.** Some settings belong to one pod, not to the network: which
port to publish, how fast to shape. A plugin that wants them says so in the list with
`"capabilities": {"portMappings": true}` or `{"bandwidth": true}`. For each pod, the runtime then
inserts a `runtimeConfig` object with that pod's values into that plugin's configuration only.
containerd fills `portMappings` from the pod's `hostPort` fields, and `bandwidth` from the pod's
`kubernetes.io/ingress-bandwidth` and `kubernetes.io/egress-bandwidth` annotations.

**Changing the list.** containerd watches `/etc/cni/net.d` and loads the changed file. The new
chain runs for the next pod sandbox it makes. Existing pods keep what their own `ADD` built:
plugins only run when a sandbox is created or deleted. The specification expects exactly this
care: it calls a network configuration "intended to be static" ([Section 1](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#section-1-network-configuration-format)),
and asks that it not change between
a container's ADD and its DEL ([Lifecycle and Ordering](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#lifecycle--ordering)).
Changing a node's list is therefore a deliberate step, made between pods rather than under them.

**STATUS goes to every plugin.** The list stays at `cniVersion` `1.1.0`, so containerd's `STATUS`
every few seconds now runs each plugin in it, in order, and stops at the first that fails. tuning,
portmap and bandwidth have nothing to wait for: they don't handle `STATUS` themselves, and the
Container Network Interface (CNI) library they are built on answers it with success.

## Part 1 — tuning: a sysctl in every new pod

**Why.** Some kernel settings live in each network namespace, so a pod doesn't inherit the node's
value. `net.core.somaxconn`, the longest queue of connections waiting for `accept()`, is one. A pod
can ask for such a namespaced setting itself, in `spec.securityContext.sysctls`, with no privileged
container. But Kubernetes allows only a short *safe* list by default, and `net.core.somaxconn`
isn't on it: every node's kubelet would first need `--allowed-unsafe-sysctls=net.core.somaxconn`,
and every team would have to put it in every pod.

The network plugin already runs as root inside
each new namespace, so one line in the list sets it for every pod.

**How.** `tuning` creates no interface. It reads `prevResult`, writes each `sysctl` key into the
pod's namespace (`net.core.somaxconn` becomes `/proc/sys/net/core/somaxconn`), and prints
`prevResult` unchanged. Its configuration is one object:

| Field | Value | Meaning |
|---|---|---|
| `type` | `tuning` | `/opt/cni/bin/tuning` |
| `sysctl` | `{"net.core.somaxconn": "512"}` | names and values to write, as strings; `IFNAME` in a name stands for the pod's interface |

```show
title: prevResult on its way through pyite-cni and tuning
text: The result pyite-cni prints for pod tuned, and what tuning does with it.
simplifies: The result is cut to its four entries; the MAC addresses, the cniVersion and the empty dns are left out.
scene:
  type: table
  from: "cni-plugins-chaining, pyite-cni's result format and chaining/solution/task1/n1.sh"
tables:
  "prevResult from pyite-cni":
    columns: [entry, value]
    rows:
      - ["interfaces[0]", "cni + 11 chars of ID, no sandbox"]
      - ["interfaces[1]", "eth0, sandbox: the pod's netns"]
      - ["ips[0]", "10.42.0.13/32, interface 1"]
      - ["routes[0]", "0.0.0.0/0 via 169.254.1.1"]
  "pod's namespace":
    columns: [setting, value]
    rows:
      - [net.core.somaxconn, "4096 (new namespace's value)"]
simulate:
  - caption: pyite-cni builds the veth and prints its result. The runtime copies it into tuning's configuration as prevResult.
    mark: {"prevResult from pyite-cni": {"interfaces[1]": info}}
  - caption: tuning enters the namespace of the interface in the sandbox and writes 512 to /proc/sys/net/core/somaxconn.
    tables: {"pod's namespace": {set: [[net.core.somaxconn, "512"]]}}
    mark: {"pod's namespace": {net.core.somaxconn: ok}}
  - caption: tuning prints prevResult unchanged as its own result. It is the last plugin in the list, so that is what containerd keeps.
    mark: {"prevResult from pyite-cni": {"ips[0]": ok}}
```

**Predict.** After the change, what will `hello`, a pod from the last lab, show for
`net.core.somaxconn`?

**Task 1.** Add tuning after pyite-cni in `10-pyite.conflist`, then create pod `tuned`.

```bash on:n1
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"},
    {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}}
  ]
}
JSON
kubectl run tuned --image=busybox:1.36.1 --restart=Never -- sleep infinity >/dev/null
kubectl wait --for=condition=Ready pod/tuned --timeout=90s >/dev/null
```

Compare the new pod with an old one:

```bash on:n1
kubectl exec tuned -- cat /proc/sys/net/core/somaxconn
kubectl exec hello -- cat /proc/sys/net/core/somaxconn
```

```text
512
4096
```

### What happened

`tuned` reads 512; `hello` still has 4096, the value every new network namespace starts with on
this kernel. Both are in the same network, but only `tuned`'s sandbox was made after the list
changed, so only its `ADD` ran tuning. `/proc/sys/net` inside a container shows the container's
own namespace, which is why the node's value doesn't
matter. To give old pods the new setting, you recreate them.

```quiz
question: "You change tuning's value to 1024 in the list. What happens to pod tuned, which got 512?"
choices:
  - text: "containerd reruns the chain for every pod, so tuned gets 1024 at once"
    why: "Plugins only run when a sandbox is created or deleted; a changed file affects new pods."
  - text: "tuned keeps 512 until it is deleted and created again"
    correct: true
    why: "The value was written into tuned's namespace by its own ADD; nothing rewrites it later."
  - text: "tuned loses its network, because its prevResult no longer matches the list"
    why: "A running pod's network isn't checked against the list; it keeps what ADD built."
```

## Part 2 — portmap: a pod's port on the node

**Why.** Pod addresses are reachable from `lab` only because `lab` has a route to
`10.42.0.0/24`. Most clients outside a cluster don't. Kubernetes' `hostPort` publishes a pod's
container port on the node's own address, so a client only needs to reach the node.

**How.** `portmap` reads `runtimeConfig.portMappings`, a list of `{hostPort, containerPort,
protocol}` that containerd builds from the pod's ports, and the pod's address from `prevResult`.
It adds NAT rules on n1: a Transmission Control Protocol (TCP) packet for n1's port `8080` gets its destination rewritten to the pod's
address, port `80`, as it arrives, and connection tracking undoes it on the reply. Nothing on n1
listens on port 8080. With the default iptables backend the rules are in chains of its own:

| Chain | What it holds |
|---|---|
| `CNI-HOSTPORT-DNAT` | the entry chain, called from `PREROUTING` and `OUTPUT`; jumps to one chain per pod |
| `CNI-DN-…` | this pod's rules (the suffix is a hash of the container ID and network name), so `DEL` can remove exactly them |
| `CNI-HOSTPORT-SETMARK`, `CNI-HOSTPORT-MASQ` | marks and masquerades hairpin traffic (a pod reaching its own published port) and localhost traffic, where the source must be rewritten too |

```show
title: lab fetches http://192.168.10.10:8080/
text: Simulated. A request to n1's hostPort reaches pod web through portmap's rule, and the reply returns from n1's address.
simplifies: The TCP handshake is folded into one request and one reply.
simulate:
  - caption: lab sends a request to n1's address, port 8080. No socket on n1 listens there.
    send:
      - {from: lab, to: n1, label: "GET → 192.168.10.10:8080", color: "#e8590c"}
  - caption: As it arrives, PREROUTING jumps to CNI-HOSTPORT-DNAT and web's chain, CNI-DN-be96cf9adc8e06b780967, which rewrite the destination to web's address, 10.42.0.14, port 80. n1 routes it down web's veth by its /32.
    ports: {n1:eth1: {text: "DNAT → 10.42.0.14:80", tone: info}}
  - caption: web answers. Connection tracking on n1 rewrites the reply's source back to 192.168.10.10:8080, so lab sees an answer from the address it asked.
    send:
      - {from: n1, to: lab, label: "200 OK: web, from :8080", color: "#c2255c"}
```

**Predict.** `ss -tln` lists the listening sockets on n1. Will port 8080 be among them?

**Task 2.** Add portmap with the `portMappings` capability to the list, then create pod `web` with
container port 80 published as host port 8080.

```bash on:n1
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"},
    {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}},
    {"type": "portmap", "capabilities": {"portMappings": true}}
  ]
}
JSON
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: web}
spec:
  containers:
    - name: web
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo web > /www/index.html && exec httpd -f -p 80 -h /www"]
      ports: [{containerPort: 80, hostPort: 8080}]
YAML
kubectl wait --for=condition=Ready pod/web --timeout=90s >/dev/null
```

`ports` in the pod says the container listens on 80 (`containerPort`) and asks for it on the node's
port 8080 (`hostPort`). From `lab`:

```bash on:lab
curl -s -m 3 http://192.168.10.10:8080/
```

```text
web
```

And on n1, the rules and the sockets:

```bash on:n1
iptables -t nat -S CNI-HOSTPORT-DNAT
iptables -t nat -S | grep CNI-DN
ss -tln | grep 8080
```

```text
-N CNI-HOSTPORT-DNAT
-A CNI-HOSTPORT-DNAT -p tcp -m comment --comment "dnat name: \"pyite\" id: \"49814c3a95509856feede750ae6d6469c9004adad964a8cc5b51f7ce9e0074f7\"" -m multiport --dports 8080 -j CNI-DN-be96cf9adc8e06b780967
-N CNI-DN-be96cf9adc8e06b780967
-A CNI-DN-be96cf9adc8e06b780967 -s 10.42.0.14/32 -p tcp -m tcp --dport 8080 -j CNI-HOSTPORT-SETMARK
-A CNI-DN-be96cf9adc8e06b780967 -s 127.0.0.1/32 -p tcp -m tcp --dport 8080 -j CNI-HOSTPORT-SETMARK
-A CNI-DN-be96cf9adc8e06b780967 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 10.42.0.14:80
-A CNI-HOSTPORT-DNAT -p tcp -m comment --comment "dnat name: \"pyite\" id: \"49814c3a95509856feede750ae6d6469c9004adad964a8cc5b51f7ce9e0074f7\"" -m multiport --dports 8080 -j CNI-DN-be96cf9adc8e06b780967
```

### What happened

`lab` got `web`. `CNI-HOSTPORT-DNAT` jumps, for TCP port 8080, to one chain,
`CNI-DN-be96cf9adc8e06b780967`; the comment on that rule names the network, `pyite`, and web's
sandbox ID. The chain's last rule rewrites the destination to web's pod address and port,
`10.42.0.14:80`.

The two rules before it send traffic from web itself (`10.42.0.14`) and from n1's
localhost (`127.0.0.1`) to `CNI-HOSTPORT-SETMARK`, so that hairpin and localhost connections get
masqueraded too. The jump rule appears a second time at the end only because `grep CNI-DN` matches
it as well.

`ss` printed nothing: there is no socket on 8080. A hostPort is a NAT rule,
not a listener, which is also why two pods on one node can't have the same hostPort. portmap
found web's address in `prevResult`; without a main plugin before it, it refuses to run ("must be
called as chained plugin").

```quiz
question: "A second pod on n1 asks for hostPort 8080 too. Why can't both have it?"
choices:
  - text: "Because both would bind a socket on 8080 and the second bind fails"
    why: "Neither binds a socket on n1; the port is a NAT rule."
  - text: "Because one NAT rule for n1's port 8080 can only send a new connection to one pod address"
    correct: true
    why: "The destination rewrite needs exactly one target; Kubernetes' scheduler avoids such clashes for that reason."
  - text: "Because portmap allows only one pod per node"
    why: "portmap adds one CNI-DN chain per pod, for as many pods as there are free ports."
```

## Part 3 — bandwidth: a shaper on the node's end of the veth

**Why.** One pod pulling data as fast as it can fills the node's uplink for everyone. A limit set
per pod, by the team that owns it, protects the neighbors.

**How.** containerd reads the pod's annotation `kubernetes.io/ingress-bandwidth: 1M` (one million
bits per second, as the Kubernetes quantity `1M` means) and passes it as
`runtimeConfig.bandwidth.ingressRate`, with the burst set to the largest value it allows. The
bandwidth plugin finds, in `prevResult`, the interface with no `sandbox` whose veth peer is the
pod's `eth0`, and puts a token bucket filter (`tbf`) on it, a queueing discipline: the kernel's rule
for when an interface may send its waiting packets.

Traffic *into* the
pod leaves n1 through that interface, so shaping it there limits the pod's ingress. An egress
limit would also need an intermediate functional block (`ifb`) device, because Linux shapes only
what an interface sends.

| Field in `runtimeConfig.bandwidth` | Meaning |
|---|---|
| `ingressRate`, `ingressBurst` | rate in bits per second and burst in bits for traffic into the pod; both or neither |
| `egressRate`, `egressBurst` | the same for traffic out of the pod |

```show
title: The full chain for pod slow, ADD and DEL
text: The order of the four plugins in 10-pyite.conflist on ADD, the result each one passes on, and the reverse order on DEL.
simplifies: The kubelet and the namespace's creation are left out; the result is named, not shown.
scene:
  type: ladder
  parties: [{ctrd: containerd (n1)}, {pyite: pyite-cni}, {tuning: tuning}, {portmap: portmap}, {bw: bandwidth}]
  from: "cni-plugins-chaining, chaining/solution/task3/n1.sh and the CNI spec's list execution"
simulate:
  - caption: containerd runs pyite-cni with no prevResult. It builds the veth and prints the first result.
    send:
      - {from: ctrd, to: pyite, label: "ADD (no prevResult)"}
      - {from: pyite, to: ctrd, label: "result R", at: 0.6}
  - caption: tuning gets R as prevResult, sets somaxconn, and prints R unchanged.
    send:
      - {from: ctrd, to: tuning, label: "ADD, prevResult R"}
      - {from: tuning, to: ctrd, label: "R", at: 0.6}
  - caption: portmap gets R and runtimeConfig.portMappings. slow publishes no port, so the list is empty and portmap prints R with no rules added.
    send:
      - {from: ctrd, to: portmap, label: "ADD, prevResult R, no ports"}
      - {from: portmap, to: ctrd, label: "R", at: 0.6}
  - caption: bandwidth gets R and runtimeConfig.bandwidth, ingressRate 1000000. It finds the node's end of slow's veth in R and adds a tbf to it.
    send:
      - {from: ctrd, to: bw, label: "ADD, R, ingressRate 1000000", pdu: {proto: CNI ADD (chained), ingressRate: "1000000", ingressBurst: "4294967295"}}
      - {from: bw, to: ctrd, label: "R (final result)", at: 0.6}
    mark: {bw: {text: "tbf on cni…", tone: ok}}
  - caption: When slow is deleted, containerd runs the list backwards, every plugin given the final result R. bandwidth removes its shaper first, pyite-cni removes the veth last.
    send:
      - {from: ctrd, to: bw, label: "DEL, prevResult R", color: "#c92a2a"}
      - {from: ctrd, to: portmap, label: "DEL", color: "#c92a2a", at: 0.4}
      - {from: ctrd, to: tuning, label: "DEL", color: "#c92a2a", at: 0.8}
      - {from: ctrd, to: pyite, label: "DEL (last)", color: "#c92a2a", at: 1.2}
```

**Predict.** If pyite-cni's result left out the node's end of the veth, what would bandwidth do?

**Task 3.** Add bandwidth with the `bandwidth` capability to the list, then create pod `slow` with
the annotation `kubernetes.io/ingress-bandwidth: 1M`.

```bash on:n1
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"},
    {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}},
    {"type": "portmap", "capabilities": {"portMappings": true}},
    {"type": "bandwidth", "capabilities": {"bandwidth": true}}
  ]
}
JSON
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: slow
  annotations: {kubernetes.io/ingress-bandwidth: 1M}
spec:
  containers:
    - {name: slow, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/slow --timeout=90s >/dev/null
```

Find slow's veth on n1 from its sandbox ID and read its queueing disciplines:

```bash on:n1
id=$(crictl pods --name slow -q | head -1)
tc qdisc show dev cni${id:0:11}
tc qdisc show dev cni$(crictl pods --name hello -q | head -1 | cut -c1-11)
```

```text
qdisc tbf 1: root refcnt 13 rate 1Mbit burst 21474835b lat 4.12e+03s
qdisc noqueue 0: root refcnt 2
```

`crictl pods --name slow -q` prints only the sandbox ID, which is the `CNI_CONTAINERID`
pyite-cni named the veth after; `${id:0:11}` cuts its first 11 characters, as the plugin does.

### What happened

slow's veth has a `tbf` as its root queueing discipline with `rate 1Mbit`; hello's has only
`noqueue`, the default on a veth, which sends each packet at once. bandwidth found the right interface because pyite-cni's result names it with no
`sandbox`: had the result left it out, bandwidth would have failed the `ADD` ("no veth peer of
container interface found in host ns"), and with it the pod.

A chained plugin is only as good as
the result it is given. On `DEL` the list runs backwards, so the shaper goes before the veth it sits
on.

```quiz
question: "Why does the ingress limit for pod slow sit on n1's end of the veth, not on slow's eth0?"
choices:
  - text: "Because tbf can only be attached in the host's namespace"
    why: "tbf works in any namespace; the reason is the direction of the traffic."
  - text: "Because traffic into slow is sent out of n1's end of the veth, and Linux shapes what an interface sends"
    correct: true
    why: "Shaping on the sending side of the link limits what reaches slow's eth0."
  - text: "Because bandwidth looks for the interface named eth0 and finds n1's"
    why: "It looks for the interface with no sandbox whose peer is the pod's eth0, in prevResult."
```

## Part 4 — MTU: how big a pod's packets may be

**Why.** Every link has a maximum transmission unit (MTU), the largest Internet Protocol (IP)
packet it carries in one piece. A new veth gets 1500, so every pod so far sends at most 1500-byte
packets. The link from n1 to `lab` carries far more: containerlab gives its links an MTU of 9500 by
default, and this lab's configs don't change it. A backup or storage copy in bigger packets needs
fewer of them, and less work per byte on both ends.

The rule is one sentence: a pod's MTU must not be larger than the smallest MTU on any path its
packets take. A packet that is too big for the next link has to be split into fragments by the
router, or, when the sender set the Don't Fragment (DF) bit, as TCP does to find the path's MTU,
dropped. The router then answers with an Internet Control Message Protocol (ICMP) "fragmentation
needed" message that names the MTU that fits (Request for Comments (RFC) 1191).

If a firewall drops that message, small
packets pass and big ones vanish: the connection opens and then hangs, a "black hole" (RFC 2923).

An overlay such as Virtual Extensible LAN (VXLAN) takes its own header off the path's MTU for the same reason.

**How.** A veth has two ends, and the kernel drops a frame bigger than the receiving end's MTU, so
both ends must agree. tuning has an `mtu` key, but it changes only the pod's `eth0` and would leave
n1's end at 1500. That makes the MTU the main plugin's job: pyite-cni reads an optional `mtu` from
its configuration and sets it on both ends (the `ip link set … mtu` lines in its `ADD`).

| Field in pyite-cni's entry | Value | Meaning |
|---|---|---|
| `mtu` | `9000` | both ends of each new pod's veth; the usual jumbo-frame size, below eth1's 9500 |

```show
title: 9000-byte packets with DF set, to jumbo and to hello
text: Simulated. jumbo's veth has MTU 9000 on both ends; hello's still has 1500; n1's eth1 to lab has 9500.
simplifies: Each ping is one echo and one reply; ARP and n1's other pods are left out.
stage:
  nodes:
    jumbo: {at: [60, 60], kind: host, label: "pod jumbo, MTU 9000"}
    hello: {at: [60, 220], kind: host, label: "pod hello, MTU 1500"}
    n1: {at: [300, 140], kind: router, label: n1}
    lab: {at: [540, 140], kind: server, label: "lab, 192.168.10.20"}
  links:
    - {jumbo-n1: "veth 9000"}
    - {hello-n1: "veth 1500"}
    - {n1-lab: "eth1 9500"}
simulate:
  - caption: jumbo sends a 9000-byte echo with DF set to lab. It fits jumbo's veth, and n1 routes it out of eth1, whose 9500 is bigger still.
    send:
      - {path: [jumbo, n1, lab], label: "ICMP echo, 9000 B, DF", color: "#e8590c"}
    ports: {n1:lab: {text: "9000 ≤ 9500", tone: ok}}
  - caption: lab answers with a 9000-byte reply, which fits every link on the way back.
    send:
      - {path: [lab, n1, jumbo], label: "ICMP reply, 9000 B", color: "#c2255c"}
  - caption: n1 itself tries the same 9000-byte echo with DF towards hello. The route goes down hello's veth, MTU 1500, and DF forbids splitting it, so n1's kernel refuses to send it at all.
    ports: {n1:hello: {text: "message too long, mtu=1500", tone: bad}}
```

**Predict.** n1 sends a 9000-byte ping with DF set to `jumbo` and to `hello`. Which one answers,
and what does the other one say?

**Task 4.** Give pyite-cni `"mtu": 9000` in the list, then create pod `jumbo`.

```bash on:n1
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24", "mtu": 9000},
    {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}},
    {"type": "portmap", "capabilities": {"portMappings": true}},
    {"type": "bandwidth", "capabilities": {"bandwidth": true}}
  ]
}
JSON
kubectl run jumbo --image=busybox:1.36.1 --restart=Never -- sleep infinity >/dev/null
kubectl wait --for=condition=Ready pod/jumbo --timeout=90s >/dev/null
```

Read both ends of jumbo's veth, then ping. `ping -M do` sets DF and never fragments; `-s 8972` is
the payload, which with the 8-byte ICMP header and the 20-byte IP header makes 9000 bytes; `-c 1`
sends one echo and `-W 2` waits 2 seconds for it. busybox's ping inside the pod can't set DF, so
the last line runs n1's own ping inside jumbo's network namespace: `ip netns list` names
containerd's namespaces, the loop keeps the one that holds jumbo's address, and `nsenter --net=`
enters it, as pyite-cni does.

```bash on:n1
kubectl exec jumbo -- ip link show eth0
id=$(crictl pods --name jumbo -q | head -1); ip link show cni${id:0:11}
j=$(kubectl get pod jumbo -o jsonpath='{.status.podIP}'); h=$(kubectl get pod hello -o jsonpath='{.status.podIP}')
ping -c 1 -W 2 -M do -s 8972 $j
ping -c 1 -W 2 -M do -s 8972 $h
ns=$(for n in $(ip netns list | awk '{print $1}'); do ip -n $n -o -4 addr show | grep -q " $j/32 " && echo $n; done)
nsenter --net=/var/run/netns/$ns ping -c 2 -W 2 -M do -s 8972 192.168.10.20
```

Both ends of the veth:

```text
18: eth0@if19: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9000 qdisc noqueue qlen 1000
    link/ether e2:8d:5d:d7:1c:5a brd ff:ff:ff:ff:ff:ff
19: cni05d219112bf@if18: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9000 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether ce:f4:32:d1:80:93 brd ff:ff:ff:ff:ff:ff link-netns cni-bed8a1a9-6af7-b74b-3d10-b3570d8b7340
```

The three pings:

```text
ping: local error: message too long, mtu=1500
PING 10.42.0.16 (10.42.0.16) 8972(9000) bytes of data.
8980 bytes from 10.42.0.16: icmp_seq=1 ttl=64 time=0.103 ms

--- 10.42.0.16 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.103/0.103/0.103/0.000 ms
PING 10.42.0.11 (10.42.0.11) 8972(9000) bytes of data.

--- 10.42.0.11 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

PING 192.168.10.20 (192.168.10.20) 8972(9000) bytes of data.
8980 bytes from 192.168.10.20: icmp_seq=1 ttl=63 time=0.248 ms
8980 bytes from 192.168.10.20: icmp_seq=2 ttl=63 time=0.140 ms

--- 192.168.10.20 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1064ms
rtt min/avg/max/mdev = 0.140/0.194/0.248/0.054 ms
```

### What happened

jumbo's `eth0` and n1's end of its veth both say `mtu 9000`: pyite-cni set them before the pod
started, and tuning, portmap and bandwidth ran after it as before. n1's 9000-byte ping to jumbo got
its answer.

The same ping to `hello` never left n1: hello's veth still has 1500, because its `ADD`
ran before the change, and with DF set n1's kernel refused with "message too long" and the MTU that
fits. (ping writes that error to its error output, which is why it shows above the
rest of the second ping's lines.)

From inside jumbo, 9000-byte packets crossed n1 and eth1 to `lab` and back, because nothing on
that path is smaller than 9000. Had you picked 9600, the veth would have taken it and eth1 would
not: n1 would have dropped each big packet and sent jumbo an ICMP "fragmentation needed" naming
9500.

```quiz
question: "You set mtu 9600 instead. A pod sends a 9600-byte packet with DF set to lab. What happens?"
choices:
  - text: "n1 drops it at eth1 (MTU 9500) and sends the pod an ICMP fragmentation-needed message naming 9500"
    correct: true
    why: "The veth carries 9600, but eth1 can't, and DF forbids splitting; the ICMP tells the sender the size that fits."
  - text: "n1 splits it into two fragments and lab puts them back together"
    why: "A router fragments only packets without DF; TCP and ping -M do set it."
  - text: "The pod's eth0 refuses to send it, because the pod knows eth1's MTU"
    why: "The pod knows only its own eth0, 9600 here; it learns the path's MTU from n1's ICMP message."
```

```quiz
question: "Why does pyite-cni set the MTU on both veth ends instead of chaining tuning with mtu 9000?"
choices:
  - text: "tuning can't change an MTU, only sysctls"
    why: "tuning has an mtu key, but it applies only to the interface inside the pod."
  - text: "tuning would change only the pod's eth0, and the kernel drops frames bigger than n1's end, still 1500"
    correct: true
    why: "A veth delivers a frame only if it fits the receiving end's MTU, so the pod's big packets would never reach n1."
  - text: "Chained plugins run after the pod has started, too late to change its MTU"
    why: "Every plugin in the list runs during the sandbox's ADD, before the pod's containers start."
```

## Summary

- You put tuning, portmap and bandwidth after your own plugin, each doing one job, and found what each one changed on the node.
- On ADD the list runs in order and each plugin gets the result so far. On DEL it runs in reverse, so the last plugin's changes are undone first.
- The result is what holds the chain together. A chained plugin finds the pod's interface, its address and the node's end of the veth there.
- Settings that belong to one pod reach a plugin only if its entry in the list declares the capability.
- A changed list applies to the next sandbox. Pods that already run keep what their own ADD built.
- A host port is an address-rewriting rule on the node, not a listener.
- Linux shapes what an interface sends, so a limit on traffic into a pod sits on the node's end of the veth.
- A pod's MTU must fit the smallest MTU on its path, and both ends of a veth must agree, so setting it is the main plugin's job.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Main plugin | The first plugin in the list, which builds the interface | Concepts for this lab |
| Chained plugin | A plugin that works on the result of the plugins before it | Concepts for this lab |
| Previous result | The result so far, handed to the next plugin inside its configuration | Concepts for this lab |
| Capability | A plugin's declaration that it wants one kind of per-pod data from the runtime | Concepts for this lab |
| Sysctl | A kernel setting; some, such as the listen backlog, are separate in each network namespace | Part 1 — tuning: a sysctl in every new pod |
| Host port | A pod's container port published on the node's own address | Part 2 — portmap: a pod's port on the node |
| Token bucket filter | The queueing discipline that limits how fast an interface sends | Part 3 — bandwidth: a shaper on the node's end of the veth |
| MTU | The largest IP packet a link carries in one piece | Part 4 — MTU: how big a pod's packets may be |
| Don't Fragment bit | A sender's mark that forbids routers to split the packet | Part 4 — MTU: how big a pod's packets may be |
| Black hole | A path where big packets vanish because the message naming the right size is filtered | Part 4 — MTU: how big a pod's packets may be |

## Verify

```console
labctl check cni-plugins-chaining
```

## Security lens

- A hostPort opens a node port to whoever can reach the node, around any Service or Ingress you
  put in front. Notice it: `kubectl get pods -A -o jsonpath='{range .items[*]}{.metadata.name}
  {.spec.containers[*].ports[*].hostPort}{"\n"}{end}'` lists the pods that have one.
- The Kubernetes Pod Security Standards' `baseline` level refuses hostPorts by default; enforce it
  in namespaces whose pods have no reason to publish ports on nodes.
- Whoever can write `/etc/cni/net.d` on a node sets kernel settings in every new pod there, past the
  kubelet's safe-sysctl list: tuning needs no `--allowed-unsafe-sysctls`. Notice a change with
  `ls -l --time-style=full-iso /etc/cni/net.d`; keep the folder writable by root alone, and treat a
  CNI agent's host access as cluster-admin-grade.
- Bandwidth annotations are set by whoever writes the pod. They protect neighbors from accidents,
  not from a hostile pod that simply leaves the annotation out; limits that must hold belong in
  admission policy or in the network.

## Further consideration

1. Each chained plugin trusts the result it is given. What could go wrong if a main plugin
   reported a different address than the one it assigned?
2. portmap and bandwidth both depend on `runtimeConfig` from the runtime. What would you have to do
   to use them with `cnitool`, which has no pods?

## Reference

- [CNI specification 1.1.0](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md): the released-versions table (chaining and the rich result in 0.3.0, CHECK and the previous result on DEL in 0.4.0, lists only from 1.0.0) (Introduction); delegation rather than chaining for address management (Section 4); the configuration "intended to be static" and unchanged between add and delete (Section 1) (Concepts)
- [CNI specification](https://github.com/containernetworking/cni/blob/main/SPEC.md): list execution (`ADD` in order with `prevResult`, `DEL` in reverse with the final result), chained plugins print `prevResult` with their changes, `capabilities` and `runtimeConfig` (Concepts, Part 3)
- [CNI conventions](https://github.com/containernetworking/cni/blob/main/CONVENTIONS.md): the `portMappings` (`hostPort`, `containerPort`, `protocol`) and `bandwidth` capabilities, rates in bits per second and bursts in bits (Part 2, Part 3)
- [CNI tuning plugin](https://www.cni.dev/plugins/current/meta/tuning/): `sysctl` in the network namespace, `IFNAME` substitution, used after other plugins; its `mtu` key for the container's interface (Part 1, Part 4)
- [Kubernetes: using sysctls in a cluster](https://kubernetes.io/docs/tasks/administer-cluster/sysctl-cluster/): namespaced sysctls in a pod's `securityContext`, the safe set, `net.core.somaxconn` as an unsafe sysctl enabled with the kubelet's `--allowed-unsafe-sysctls` (Part 1, Security lens)
- [libcni `api.go` (v1.3.1)](https://github.com/containernetworking/cni/blob/v1.3.1/libcni/api.go) and [tuning `tuning.go` (v1.10.0)](https://github.com/containernetworking/plugins/blob/v1.10.0/plugins/meta/tuning/tuning.go): `STATUS` sent to every plugin of a 1.1.0 list; tuning, portmap and bandwidth accept every version up to 1.1.0 and register no `STATUS` handler, which the CNI library answers with success (Concepts)
- [containerlab: network wiring](https://containerlab.dev/manual/network/): veth links get an MTU of 9500 by default (Part 4)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU Discovery, the DF bit and the "fragmentation needed" message carrying the next hop's MTU (Part 4)
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html): TCP problems with Path MTU Discovery, the black hole when the ICMP message is filtered (Part 4)
- [Linux `drivers/net/veth.c`](https://github.com/torvalds/linux/blob/master/drivers/net/veth.c) and [`net/core/dev.c`](https://github.com/torvalds/linux/blob/master/net/core/dev.c): a veth forwards a frame to its peer only if it fits the peer's MTU (`__dev_forward_skb`, `is_skb_forwardable`) (Part 4)
- [ping(8), iputils](https://man7.org/linux/man-pages/man8/ping.8.html): `-M do`, `-s`, `-c`, `-W` (Part 4)
- [CNI portmap plugin](https://www.cni.dev/plugins/current/meta/portmap/): chained, `portMappings` capability, `CNI-HOSTPORT-DNAT`, `CNI-DN-…`, `CNI-HOSTPORT-SETMARK`, `CNI-HOSTPORT-MASQ`, iptables backend by default (Part 2)
- [portmap source, `main.go`](https://github.com/containernetworking/plugins/blob/main/plugins/meta/portmap/main.go): "must be called as chained plugin", the container address from `prevResult` (Part 2)
- [CNI bandwidth plugin](https://www.cni.dev/plugins/current/meta/bandwidth/): `ingressRate`/`ingressBurst`, `egressRate`/`egressBurst`, tbf, the ifb device for egress (Part 3)
- [bandwidth source, `main.go`](https://github.com/containernetworking/plugins/blob/main/plugins/meta/bandwidth/main.go): the host interface found among `prevResult`'s interfaces with no sandbox, ingress qdisc on it, the "no veth peer" error (Part 3)
- [containerd `sandbox_run.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_run.go): hostPorts to `portMappings`, bandwidth annotations to `runtimeConfig` with the burst at its maximum (Concepts, Part 3)
- [containerd `cni_conf_syncer.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/cni_conf_syncer.go): the configuration folder is watched and reloaded (Concepts)
- [Kubernetes: network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/): hostPort with portmap, traffic shaping with bandwidth and the `kubernetes.io/ingress-bandwidth` annotation (Introduction, Concepts)
- [Kubernetes: Quantity](https://kubernetes.io/docs/reference/kubernetes-api/definitions/quantity-resource/): `M` is a decimal suffix (1000 = 1k), unlike the binary `Mi` (Part 3)
- [Kubernetes: Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/): host ports in the baseline policy (Security lens)
