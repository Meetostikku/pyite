# Write a CNI plugin

## Introduction

**What this lab is about.** A Container Network Interface (CNI) plugin is an ordinary program: the container runtime runs it once per call, with the operation in environment variables and the network configuration on standard input, and reads its answer from standard output (`cni-primer`). In `cni-plugins-by-hand` you stood in for the runtime. Here you stand on the other side and write the plugin: `pyite-cni`, a whole CNI plugin in bash, installed as the only pod network of a k3s node.

**Why a shell script is enough.** Kubernetes chose CNI partly because a plugin can be written as a simple shell script (the story is in `cni-primer`, Introduction). This lab takes that at its word, and then shows what a script has to do by hand that a library would do for it.

**The design you copy.** pyite-cni wires pods the routed way, with no bridge: every pod gets a `/32` and a link-local gateway, and the node is every pod's router. That is how Calico wires its pods ([Calico's frequently asked questions](https://docs.tigera.io/calico/latest/reference/faq)); Concepts below gives Calico's reasons.

**Where this lab fits.** This is the second of four labs in the `cni-plugins` series of the CNI module. It follows `cni-plugins-by-hand`, and `cni-plugins-chaining` then chains reference plugins after the plugin you write here.

## Before you start

- `cni-plugins-by-hand`: you ran the bridge plugin yourself and read its result.
- `cni-primer`: the whole Container Network Interface (CNI) contract. This lab explains again what it uses.
- Reading a bash script: you paste the plugin whole, and a table walks through it part by part.

## Scenario

n1 runs a one-node k3s cluster with no network at all: k3s was started with flannel, its built-in
pod network, turned off, so the node waits, `NotReady`, for someone to install a CNI plugin. That
someone is you. In this lab you first see which pods can run without one, then write the whole
plugin in bash, install it as n1's only network, and watch CoreDNS (the cluster's name server) and
your pods start on it, reach each other and a Service, and lose their interfaces when they are
deleted.

| Node | Role | Address | Where |
|---|---|---|---|
| `n1` | k3s server and only node; your plugin `pyite-cni` | `192.168.10.10/24` eth1 (the cluster local area network (LAN)); eth2 storage LAN | lab eth1, lab eth2 |
| `lab` | "the rest of the network": a web page on port 8000; routes `10.42.0.0/24` via n1 | `192.168.10.20/24` eth1, `192.168.30.20/24` eth2 | n1 eth1, n1 eth2 |

Pods get one `/32` each from `10.42.0.0/24`, from `.10` up; Services (ClusterIPs) are in
`10.43.0.0/16`, with the cluster's Domain Name System (DNS) server at `10.43.0.10`.

## Concepts for this lab

**Who calls your plugin.** In Kubernetes the kubelet asks the container runtime, containerd, for a
pod sandbox, the network namespace the pod's containers share, over the Container Runtime Interface
(CRI). containerd makes a new network namespace and then does exactly what you did by hand in the
last lab: it runs the plugin named in the first configuration file in `/etc/cni/net.d` (here k3s's
containerd also uses that folder and `/opt/cni/bin`), with `CNI_COMMAND=ADD`, the namespace path in
`CNI_NETNS`, `eth0` in `CNI_IFNAME` and the sandbox's ID in `CNI_CONTAINERID`.

It also passes the pod's name and namespace
in `CNI_ARGS` (`K8S_POD_NAMESPACE`, `K8S_POD_NAME`). Until a configuration exists, containerd
reports its network as not ready and the node stays `NotReady`.

**Why a shell script can be a network plugin.** Nothing in the contract needs a particular language
or a running service: a plugin reads its environment and standard input, does its work, and prints
JavaScript Object Notation (JSON). That was one of CNI's attractions for Kubernetes (see the
Introduction). The cost shows up later in this lab: bash gives you no library for the error format,
the version check or idempotent cleanup, so the plugin has to do each of them by hand.

**Versions, errors and STATUS.** Every configuration names the specification version it is written
for, `cniVersion`, and the plugin answers `VERSION` with the versions it speaks. A plugin that
fails prints an error object with a number: 0 to 99 are the specification's (1 incompatible
version, 4 bad environment variables, 7 bad network configuration, 11 try again later), 100 and up
are the plugin's own.

Version 1.1.0 added `STATUS`, "can you take new pods?". containerd sends it
only to networks whose `cniVersion` is 1.1.0 or later, each time the kubelet asks the runtime for
its status, every 5 seconds; a plugin that fails it makes the node `NotReady`.

**What a pod network must give.** Kubernetes asks three things of every network plugin: each pod
gets its own Internet Protocol (IP) address, every pod reaches every other pod at that address
without Network Address Translation (NAT), and the node reaches its own pods. How is up to you.

**Routed, not bridged.** The bridge plugin put every namespace on one Linux bridge, like servers on
one switch. pyite-cni does what Calico does instead: no bridge, a point-to-point veth per pod, and
the node as every pod's router.

| Piece | Where | Why |
|---|---|---|
| a `/32` address, such as `10.42.0.10/32` | pod's `eth0` | the pod has no subnet, so every destination is "elsewhere" and goes to the gateway |
| `169.254.1.1 dev eth0 scope link` | pod's routes | says the gateway is directly on `eth0`, though no subnet contains it |
| `default via 169.254.1.1` | pod's routes | everything leaves through the node |
| `proxy_arp=1` | node's end of the veth | the node answers the Address Resolution Protocol (ARP) request for `169.254.1.1` with its own Media Access Control (MAC) address, without owning the address |
| `10.42.0.10/32 dev cni…` | node's routes | the way back: one host route per pod |

The gateway address `169.254.1.1` is link-local: it is never routed, so it costs no address from
the pod range and is the same in every pod.

**Why Calico wires pods this way.** Calico's own documentation gives the reasons
([Calico's frequently asked questions](https://docs.tigera.io/calico/latest/reference/faq)). Each host acts as a gateway
router for the workloads it hosts, and a link-local gateway "saves precious IP addresses" and spares
the user from configuring one.

A shared bridge, in the FAQ's example Docker's default one, would defeat Calico's security rules: if a host's
containers were connected to the docker0 bridge, Calico "would be unable to enforce security rules between workloads
on the same host". The FAQ admits the cost: the routing table looks odd to someone used to LAN
networking, although explicit routes instead of a gateway on the local subnet are common in
wide-area networking.

## Part 1 — Before there is a network

**Why.** Calico and Cilium install their CNI plugin from a pod, an agent on every node. But pods
need the network that agent hasn't installed yet. How does the first one start?

**How.** A pod with `hostNetwork: true` has no network namespace of its own: it shares the node's
interfaces and addresses, so containerd never runs a CNI plugin for it. The kubelet refuses to start
an ordinary pod while the runtime's network isn't ready, but it starts host-network pods anyway.

The scheduler is the other gate. While n1 is `NotReady`, Kubernetes' node controller puts a
*taint* on it, `node.kubernetes.io/not-ready`, which keeps away every pod that doesn't *tolerate*
it. That is why CoreDNS is `Pending`. An agent pod tolerates it, and every other taint, with one
toleration that has `operator: Exists` and no key.

```show
title: Which pods start on a NotReady node
text: The kubelet and containerd on n1, before any CNI configuration exists, for CoreDNS and for pod agent.
simplifies: The scheduler is folded into the first step; the image pull and the pause container are left out.
scene:
  type: ladder
  parties: [{sched: scheduler}, {kubelet: kubelet (n1)}, {ctrd: containerd (n1)}]
  from: "cni-plugins-write-a-plugin, write-a-plugin/solution/task1/n1.sh and kubelet.go"
simulate:
  - caption: CoreDNS doesn't tolerate the not-ready taint on n1, so the scheduler places it nowhere. It stays Pending.
    mark: {sched: {text: "CoreDNS Pending", tone: warn}}
  - caption: agent tolerates every taint, so the scheduler places it on n1.
    send:
      - {from: sched, to: kubelet, label: "agent → n1 (tolerates all)"}
  - caption: The network isn't ready, but agent uses the host network, so the kubelet starts it anyway.
    send:
      - {from: kubelet, to: ctrd, label: "sandbox, hostNetwork"}
  - caption: containerd makes no network namespace and runs no CNI plugin. agent shares n1's interfaces and its address 192.168.10.10.
    send:
      - {from: ctrd, to: kubelet, label: "ready, IP = n1's 192.168.10.10", at: 0.6}
    mark: {kubelet: {text: "agent Running", tone: ok}}
```

Before you install anything, see the node wait:

```bash on:n1
kubectl get nodes
kubectl get pods -A -o wide
kubectl get node n1 -o jsonpath='{.spec.taints}'; echo
```

`jsonpath='{.spec.taints}'` prints only the node's taints. For example, from one run (the first
two commands):

```text
NAME   STATUS     ROLES           AGE   VERSION
n1     NotReady   control-plane   11s   v1.37.4+k3s1
NAMESPACE     NAME                      READY   STATUS    RESTARTS   AGE   IP       NODE     NOMINATED NODE   READINESS GATES
kube-system   coredns-b665f9f77-n2fkx   0/1     Pending   0          8s    <none>   <none>   <none>           <none>
```

The taints:

```text
[{"effect":"NoSchedule","key":"node.kubernetes.io/not-ready"}]
```

**Predict.** Pod `agent` will run on n1 before any plugin exists. Which IP address will
`kubectl get pod agent -o wide` show for it?

**Task 1.** Before you install any plugin, start pod `agent` with the host's network and a
toleration for every taint.

```bash on:n1
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: agent}
spec:
  hostNetwork: true
  tolerations: [{operator: Exists}]
  containers:
    - {name: agent, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/agent --timeout=90s >/dev/null
kubectl get node n1; kubectl get pods -A -o wide
kubectl exec agent -- ip addr show eth1
```

`kubectl apply -f -` reads the manifest from the here-document; `kubectl wait
--for=condition=Ready` returns once the pod is ready, or fails after `--timeout`. Then the node,
the pods and agent's view of `eth1`:

```text
NAME   STATUS     ROLES           AGE   VERSION
n1     NotReady   control-plane   12m   v1.37.4+k3s1
NAMESPACE     NAME                      READY   STATUS    RESTARTS   AGE     IP              NODE     NOMINATED NODE   READINESS GATES
default       agent                     1/1     Running   0          3m10s   192.168.10.10   n1       <none>           <none>
kube-system   coredns-b665f9f77-jpn96   0/1     Pending   0          12m     <none>          <none>   <none>           <none>
39756: eth1@if39755: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9500 qdisc noqueue 
    link/ether aa:c1:ab:ef:b4:6e brd ff:ff:ff:ff:ff:ff
    inet 192.168.10.10/24 scope global eth1
       valid_lft forever preferred_lft forever
    inet6 fe80::a8c1:abff:feef:b46e/64 scope link 
       valid_lft forever preferred_lft forever
```

### What happened

n1 is still `NotReady` and CoreDNS still `Pending`, but `agent` runs, with n1's own address
`192.168.10.10` as its pod IP. Inside it, `eth1` is n1's `eth1`: the pod is in the node's network
namespace, so nothing had to be wired for it. This is how a CNI agent bootstraps: its pod runs on
the host network, tolerates the not-ready taint, and writes the plugin and configuration that every
other pod is waiting for.

```quiz
question: "Why could agent start while n1 was NotReady, but CoreDNS couldn't?"
choices:
  - text: "agent uses the host network, so it needs no CNI plugin, and it tolerates the not-ready taint"
    correct: true
    why: "The kubelet starts host-network pods without a ready network, and the toleration lets the scheduler place it on n1."
  - text: "agent's image is smaller, so it was pulled first"
    why: "Both images are already on n1; CoreDNS waits for the scheduler, not for an image."
  - text: "CoreDNS runs in kube-system, which waits for the node to be Ready"
    why: "Namespaces don't gate scheduling; the taint does, and CoreDNS doesn't tolerate it."
```

## Part 2 — The plugin, one operation at a time

**Why.** A runtime only ever sees the contract: variables in, JavaScript Object Notation (JSON) on
standard input, a result on standard output, an exit code. Anything that honors it is a plugin,
even a bash script. Writing one is the surest way to know what a production plugin such as Calico
or Cilium does for every pod.

**How.** The script reads its configuration from standard input once (`conf=$(cat)`), then picks
its work by `CNI_COMMAND`. Read it in this order:

| Part of the script | What it does | Why |
|---|---|---|
| `arg()`, `pod=` | picks `K8S_POD_NAMESPACE` and `K8S_POD_NAME` out of `CNI_ARGS` (`KEY=value` pairs split by `;`); `sed` prints the first match and quits (`q`), so a key that comes twice still gives one line | each log line says which pod it is about |
| `log()` | appends one line per call to `/var/log/pyite-cni.log`: time, operation, container ID, pod, message | standard output is reserved for the result; anything else there would break the runtime's JSON parsing |
| `ver=…` | reads `cniVersion` from the configuration | a result, and an error, must carry the version it was asked for |
| `fail()` | prints `{"cniVersion", "code", "msg"}` and exits 1 | the specification's error format |
| the version `case` | error 1 unless `cniVersion` is `1.0.0` or `1.1.0` | `0.4.0` results also need `ips[].version`, which this plugin doesn't print |
| `state=/var/lib/pyite-cni` | one file per container ID, holding its address | the plugin's own lease database, like host-local's folder |
| `VERSION)` | prints `supportedVersions`, with the `cniVersion` it was given | the runtime may ask before anything else |
| `ADD)` subnet, mtu and base | `10.42.0.0/24` becomes `10.42.0`; `mtu` defaults to 1500 | this plugin only knows a `/24`; error 7 if `subnet` is missing |
| `host="cni${CNI_CONTAINERID:0:11}"` | the node's veth name: `cni` and the ID's first 11 characters | Linux interface names have at most 15 characters, and the same name can be computed again on `DEL` |
| `flock 9` … `flock -u 9` | takes a lock while it picks an address | containerd starts several pods at once; two `ADD`s must not pick the same free address |
| the `seq 10 250` loop | the first address from `.10` that no state file holds; error 100 if none | the address is written before anything is built, so it is held from then on |
| `ip link add … peer name tmp-$$`, `mtu` | makes the veth pair with a temporary pod-side name and gives both ends the maximum transmission unit (MTU); error 101 if that fails | n1 has an `eth0` of its own, so the pod's end can't be called `eth0` until it is in the pod's namespace |
| `cmac=$(cat /sys/class/net/tmp-$$/address)` | reads the pod end's MAC address before it moves | `nsenter --net` changes only the network namespace; `/sys` stays mounted from n1, so read inside the pod it would show n1's interfaces, not the pod's |
| `ip link set … netns`, rename | moves the pod's end into `CNI_NETNS` and names it `CNI_IFNAME` | `ip -n` needs a name in `/var/run/netns`; `nsenter --net=` takes any path |
| the `nsenter … sh -c` block | inside the pod: `lo` and `eth0` up, the `/32`, the `169.254.1.1` route, the default route | the pod's half of the routing table above |
| `sysctl … proxy_arp=1 forwarding=1`, `ip route replace` | the node's half: answer ARP for the gateway, forward, and route the `/32` back | `replace` instead of `add`, so a retried `ADD` doesn't fail on an existing route |
| `jq -n …` | prints the result | lists both veth ends (the pod's with `sandbox`), the address on interface index 1, the route; chained plugins read it |
| `DEL)` | deletes the route, the node's veth (the pod's end goes with it) and the state file, and ignores what is already gone | the specification requires `DEL` to succeed when it runs twice or after a failed `ADD` |
| `CHECK)` | fails with code 102 if the node's veth is missing | a minimal check; a full one would compare everything in `prevResult` |
| `STATUS)` | logs how many addresses are in use; fails with code 50 when all 241 are | the specification's "not available" code: the runtime should stop sending `ADD`s |
| `GC)` | removes every state file whose container ID isn't in `cni.dev/valid-attachments` | the runtime's list of attachments that should exist; anything else is a leftover |
| `*)` | error 4 | an operation the plugin doesn't know |

```show
title: containerd runs pyite-cni for pod hello
text: One ADD from the kubelet's request to the pod's status, with the names this lab's plugin uses.
simplifies: The image pull, the pause container's start and the log line are left out; the container ID stands for the sandbox's full ID.
scene:
  type: ladder
  parties: [{kubelet: kubelet (n1)}, {ctrd: containerd (n1)}, {plugin: pyite-cni}, {kernel: "n1's kernel"}]
  from: "cni-plugins-write-a-plugin, write-a-plugin/solution/task2/n1.sh"
simulate:
  - caption: The kubelet asks containerd for hello's sandbox. containerd makes a network namespace and finds 10-pyite.conflist, the only file in /etc/cni/net.d.
    send:
      - {from: kubelet, to: ctrd, label: "make a sandbox (RunPodSandbox)"}
    mark: {ctrd: {text: "new netns", tone: info}}
  - caption: containerd runs /opt/cni/bin/pyite-cni with ADD. The list's name and cniVersion are copied into the plugin's configuration on standard input.
    send:
      - {from: ctrd, to: plugin, label: "ADD, stdin {type: pyite-cni, subnet}", pdu: {proto: CNI ADD, CNI_IFNAME: eth0, CNI_NETNS: "/var/run/netns/cni-…", subnet: 10.42.0.0/24}}
  - caption: Under the lock, the plugin takes the first address from .10 that no file in /var/lib/pyite-cni holds, 10.42.0.11 for hello because CoreDNS already has .10, and writes it there before building anything.
    mark: {plugin: {text: "10.42.0.11 held", tone: info}}
  - caption: It makes the veth pair, moves one end into the pod's namespace as eth0, and sets the /32, the 169.254.1.1 route and the default route inside.
    send:
      - {from: plugin, to: kernel, label: "veth, netns, eth0 10.42.0.11/32, routes"}
  - caption: On the node's end, cni1b19119a0fe (cni and the first 11 characters of hello's sandbox ID), it turns on proxy ARP and forwarding and adds the host route to the pod's /32.
    send:
      - {from: plugin, to: kernel, label: "route 10.42.0.11/32 dev cni1b19119a0fe"}
    mark: {kernel: {text: "pod wired", tone: ok}}
  - caption: The plugin prints the result and exits 0. containerd records the pod's address and answers the kubelet, which reports podIP to the API server.
    send:
      - {from: plugin, to: ctrd, label: "result: 10.42.0.11/32 via 169.254.1.1"}
      - {from: ctrd, to: kubelet, label: "sandbox ready, pod IP", at: 0.6}
```

**Predict.** As soon as the configuration file appears, which pod will be the first to get an
address from your plugin, before you create any? And which operation will the log show most often?

**Task 2.** Install the plugin as `/opt/cni/bin/pyite-cni` and make it n1's only network,
`pyite`, at `cniVersion` 1.1.0; then create pod `hello`. The plugin first: paste it whole, with
`chmod` making it executable.

```bash on:n1
cat >/opt/cni/bin/pyite-cni <<'PLUGIN'
#!/usr/bin/env bash
# pyite-cni: a whole CNI plugin in bash (CNI spec 1.1), routed like Calico: no bridge, one veth per pod,
# a /32 for the pod, a host route to it, and the pod's default route via the link-local 169.254.1.1, which
# the host's end answers with proxy ARP. The network configuration arrives on stdin; the rest in CNI_* variables.
#   {"cniVersion": "1.1.0", "name": "pyite", "type": "pyite-cni", "subnet": "10.42.0.0/24", "mtu": 1500}
set -uo pipefail
conf=$(cat)
arg() { tr ';' '\n' <<<"${CNI_ARGS:-}" | sed -n "/^$1=/{s///p;q;}"; }   # one KEY=value from CNI_ARGS (the first)
pod="$(arg K8S_POD_NAMESPACE)/$(arg K8S_POD_NAME)"; [ "$pod" = / ] && pod=-
log() { echo "$(date +%T) ${CNI_COMMAND:-} ${CNI_CONTAINERID:--} $pod $*" >>/var/log/pyite-cni.log; }
ver=$(jq -r '.cniVersion // "1.1.0"' <<<"$conf" 2>/dev/null); [ -n "$ver" ] || ver=1.1.0
fail() {  # an error result on stdout and exit 1 (spec: codes 0-99 are the spec's, 100 and up the plugin's)
  log "error $1: $2"
  jq -cn --arg v "$ver" --argjson c "$1" --arg m "$2" '{cniVersion: $v, code: $c, msg: $m}'; exit 1
}
state=/var/lib/pyite-cni          # one file per pod: its address, named after the container id
mkdir -p "$state"
# every operation but VERSION needs a version this plugin speaks (1.0.0 dropped ips[].version, which 0.4.0 needs)
[ "${CNI_COMMAND:-}" = VERSION ] || case "$ver" in 1.0.0|1.1.0) ;; *) fail 1 "cniVersion $ver is not 1.0.0 or 1.1.0" ;; esac

case "${CNI_COMMAND:-}" in
VERSION)
  jq -cn --arg v "$ver" '{cniVersion: $v, supportedVersions: ["1.0.0", "1.1.0"]}'; exit 0 ;;
ADD)
  subnet=$(jq -r '.subnet // empty' <<<"$conf"); [ -n "$subnet" ] || fail 7 "no subnet in the network configuration"
  mtu=$(jq -r '.mtu // 1500' <<<"$conf")   # both ends of the veth get it
  base=${subnet%.*/*}               # 10.42.0.0/24 -> 10.42.0 (a /24 is all this plugin knows)
  host="cni${CNI_CONTAINERID:0:11}" # host-side veth name, at most 15 characters
  exec 9>"$state/.lock"; flock 9   # one ADD at a time picks an address
  ip=""
  for n in $(seq 10 250); do
    grep -qx "$base.$n" "$state"/* 2>/dev/null || { ip="$base.$n"; break; }
  done
  [ -n "$ip" ] || fail 100 "no free address in $subnet"
  echo "$ip" >"$state/$CNI_CONTAINERID"
  flock -u 9
  { ip link add "$host" type veth peer name tmp-"$$" && ip link set "$host" mtu "$mtu" &&
    ip link set tmp-"$$" mtu "$mtu"; } || fail 101 "cannot make a veth pair with mtu $mtu"
  cmac=$(cat /sys/class/net/tmp-"$$"/address)   # read it here: inside the pod, /sys would still be n1's
  ip link set tmp-"$$" netns "$CNI_NETNS"
  ip -n "$(basename "$CNI_NETNS")" link set tmp-"$$" name "$CNI_IFNAME" 2>/dev/null ||
    nsenter --net="$CNI_NETNS" ip link set tmp-"$$" name "$CNI_IFNAME"
  nsenter --net="$CNI_NETNS" sh -c "ip link set lo up; ip link set $CNI_IFNAME up;
    ip addr add $ip/32 dev $CNI_IFNAME;
    ip route add 169.254.1.1 dev $CNI_IFNAME scope link; ip route add default via 169.254.1.1 dev $CNI_IFNAME"
  ip link set "$host" up
  sysctl -qw "net.ipv4.conf.$host.proxy_arp=1" "net.ipv4.conf.$host.forwarding=1"
  ip route replace "$ip/32" dev "$host" scope link
  hmac=$(cat "/sys/class/net/$host/address")
  log "$ip on $host"
  # the result: both ends of the veth (the pod's with its sandbox), the address on interface 1, and the route
  jq -n --arg v "$ver" --arg h "$host" --arg hm "$hmac" --arg c "$CNI_IFNAME" --arg cm "$cmac" \
        --arg ns "$CNI_NETNS" --arg ip "$ip" '{cniVersion: $v,
      interfaces: [{name: $h, mac: $hm}, {name: $c, mac: $cm, sandbox: $ns}],
      ips: [{address: ($ip + "/32"), gateway: "169.254.1.1", interface: 1}],
      routes: [{dst: "0.0.0.0/0", gw: "169.254.1.1"}], dns: {}}'
  ;;
DEL)
  # DEL must succeed even if ADD never finished, or ran twice (spec: idempotent)
  host="cni${CNI_CONTAINERID:0:11}"
  ip=$(cat "$state/$CNI_CONTAINERID" 2>/dev/null)
  [ -n "$ip" ] && ip route del "$ip/32" 2>/dev/null
  ip link del "$host" 2>/dev/null
  rm -f "$state/$CNI_CONTAINERID"
  log "released ${ip:-nothing}"
  ;;
CHECK)
  host="cni${CNI_CONTAINERID:0:11}"
  [ -e "/sys/class/net/$host" ] || fail 102 "host veth $host is missing"
  ;;
STATUS)
  # ready while an address is free (spec: STATUS fails with 50 when no ADD can succeed)
  used=$(ls "$state" | wc -l); used=$((used))
  [ "$used" -lt 241 ] || fail 50 "all 241 addresses are in use"
  log "ready, $used of 241 addresses in use"; exit 0 ;;
GC)
  # remove the state of every attachment the runtime no longer lists in cni.dev/valid-attachments
  keep=$(jq -r '."cni.dev/valid-attachments"[]?.containerID' <<<"$conf")
  for f in "$state"/*; do
    [ -e "$f" ] || continue; id=$(basename "$f")
    grep -qx "$id" <<<"$keep" || { CNI_CONTAINERID=$id; ip route del "$(cat "$f")/32" 2>/dev/null
      ip link del "cni${id:0:11}" 2>/dev/null; rm -f "$f"; log "gc"; }
  done ;;
*)
  fail 4 "unknown CNI_COMMAND ${CNI_COMMAND:-}" ;;
esac
PLUGIN
chmod 755 /opt/cni/bin/pyite-cni
```

Now the configuration list that names it. `name` is the network's name, `type` the file name in
`/opt/cni/bin`, and `subnet` a field only your plugin reads: a plugin may define any fields it
likes, and the runtime passes them through untouched. `cniVersion` `1.1.0` is what makes
containerd send `STATUS`.

```bash on:n1
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"}
  ]
}
JSON
```

Wait for the node, then start a pod that serves the word `hello` on port 80 with busybox's
`httpd`:

```bash on:n1
for _ in $(seq 1 60); do kubectl get node n1 >/dev/null 2>&1 && break; sleep 2; done
kubectl wait --for=condition=Ready node/n1 --timeout=120s >/dev/null
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: hello, labels: {app: hello}}
spec:
  containers:
    - name: hello
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo hello > /www/index.html && exec httpd -f -p 80 -h /www"]
YAML
kubectl wait --for=condition=Ready pod/hello --timeout=90s >/dev/null
kubectl get nodes; kubectl get pods -A -o wide
```

The node and the pods:

```text
NAME   STATUS   ROLES           AGE   VERSION
n1     Ready    control-plane   15m   v1.37.4+k3s1
NAMESPACE     NAME                      READY   STATUS    RESTARTS   AGE     IP              NODE   NOMINATED NODE   READINESS GATES
default       agent                     1/1     Running   0          6m34s   192.168.10.10   n1     <none>           <none>
default       hello                     1/1     Running   0          3m8s    10.42.0.11      n1     <none>           <none>
kube-system   coredns-b665f9f77-jpn96   1/1     Running   0          15m     10.42.0.10      n1     <none>           <none>
```

The plugin's log without its `STATUS` lines (`grep -v` keeps the lines that don't match), its
state folder and its host routes (`grep -v ' STATUS ' /var/log/pyite-cni.log; ls /var/lib/pyite-cni;
ip route | grep 10.42`):

```text
01:28:17 ADD 7c4a8df0a589eb6163175e8ee78aa9ee2dab5f027663f6770e4b062a99d11244 kube-system/coredns-b665f9f77-jpn96 10.42.0.10 on cni7c4a8df0a58
01:28:17 ADD 1b19119a0fe7f7edc82cd935800d8402f2aff334c6990983177ab17566a93504 default/hello 10.42.0.11 on cni1b19119a0fe
…
1b19119a0fe7f7edc82cd935800d8402f2aff334c6990983177ab17566a93504
7c4a8df0a589eb6163175e8ee78aa9ee2dab5f027663f6770e4b062a99d11244
10.42.0.10 dev cni7c4a8df0a58 scope link 
10.42.0.11 dev cni1b19119a0fe scope link 
```

The last two `STATUS` lines:

```text
01:31:28 STATUS - - ready, 2 of 241 addresses in use
01:31:33 STATUS - - ready, 2 of 241 addresses in use
```

Now speak the contract yourself. Each command pipes a configuration into the plugin's standard
input and sets the variables on the same line; `echo "exit $?"` prints the exit code:

```bash on:n1
echo '{"cniVersion":"1.1.0"}' | CNI_COMMAND=VERSION /opt/cni/bin/pyite-cni
echo '{"cniVersion":"1.1.0","name":"pyite","type":"pyite-cni"}' | CNI_COMMAND=ADD CNI_CONTAINERID=test CNI_NETNS=/var/run/netns/none CNI_IFNAME=eth0 /opt/cni/bin/pyite-cni; echo "exit $?"
echo '{"cniVersion":"0.4.0","name":"pyite","type":"pyite-cni","subnet":"10.42.0.0/24"}' | CNI_COMMAND=ADD CNI_CONTAINERID=test CNI_NETNS=/var/run/netns/none CNI_IFNAME=eth0 /opt/cni/bin/pyite-cni; echo "exit $?"
```

```text
{"cniVersion":"1.1.0","supportedVersions":["1.0.0","1.1.0"]}
{"cniVersion":"1.1.0","code":7,"msg":"no subnet in the network configuration"}
exit 1
{"cniVersion":"0.4.0","code":1,"msg":"cniVersion 0.4.0 is not 1.0.0 or 1.1.0"}
exit 1
```

```bash on:n1
kubectl exec hello -- ip addr show eth0
kubectl exec hello -- ip route
```

For example, from one run:

```text
4: eth0@if5: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue qlen 1000
    link/ether f2:1a:ad:f7:ec:c3 brd ff:ff:ff:ff:ff:ff
    inet 10.42.0.11/32 scope global eth0
    inet6 fe80::f01a:adff:fef7:ecc3/64 scope link
default via 169.254.1.1 dev eth0
169.254.1.1 dev eth0 scope link
```

### What happened

The node went `Ready` soon after the file appeared: containerd watches `/etc/cni/net.d`, loaded the
list, sent `STATUS` to pyite-cni and told the kubelet the network was ready. CoreDNS, which had
waited since k3s started, was the first pod to get an address, `10.42.0.10`; `hello` got the next
one, `10.42.0.11`.

`agent` kept n1's address and has no line in the log. Each `ADD` line names
its pod, the full sandbox ID and the veth named after its first 11 characters, and
`/var/lib/pyite-cni` holds one file per pod, named after the same ID. `STATUS` lines keep coming,
one every few seconds, each counting the addresses in use.

By hand, `VERSION` listed `1.0.0` and `1.1.0`. The `ADD` without `subnet` got error 7, and the
`0.4.0` configuration error 1, both with exit 1 and before the plugin built anything. Inside
`hello`, `eth0` has `10.42.0.11/32` and the routing table has only the two routes your script
added. On n1 each pod has a host route; there is no bridge and no `10.42.0.0/24` route on n1 at
all: every pod is reached by its own `/32`.

```quiz
question: "Why does pyite-cni create the veth pair with the temporary name tmp-$$ and rename it to eth0 only inside the pod's namespace?"
choices:
  - text: "Because interface names in the host namespace must start with tmp"
    why: "Any name of up to 15 characters works; the problem is a clash."
  - text: "Because n1 already has an interface named eth0, so the pod's end can't be called that until it has left n1's namespace"
    correct: true
    why: "Names are unique per namespace: eth0 is taken on n1, but free inside the new pod's namespace."
  - text: "Because the CNI specification forbids using CNI_IFNAME in the host namespace"
    why: "The specification only says the interface inside the container must get that name."
```

```quiz
question: "You change cniVersion in 10-pyite.conflist from 1.1.0 back to 1.0.0. What changes?"
choices:
  - text: "The node goes NotReady, because pyite-cni no longer answers STATUS"
    why: "containerd doesn't send STATUS to a 1.0.0 network at all, so there is nothing to fail."
  - text: "The STATUS lines stop; pods still start, because 1.0.0 is in supportedVersions"
    correct: true
    why: "STATUS exists only from 1.1.0; ADD and DEL work the same for 1.0.0."
  - text: "Every ADD fails with error 1"
    why: "Error 1 is only for versions the plugin doesn't list, and it lists 1.0.0."
```

## Part 3 — Pod to pod and to a Service, through n1

**Why.** A pod with an address isn't on a network yet. The node has to carry its packets: to other
pods, to Services, and to the rest of the network, with nothing in the path except routing.

**How.** When `client` sends to `hello`, it first needs its gateway's MAC address. It broadcasts
an ARP request for `169.254.1.1`. No interface anywhere owns that address, but n1's end of the veth
has proxy ARP on, so it answers with its own MAC address, meaning "send it to me". Every packet
then reaches n1, which routes it by the destination's `/32` down the right veth.

A Service is a stable virtual address in front of pods. kube-proxy on n1 writes NAT rules that
rewrite a packet for the Service's ClusterIP to one of its pods' addresses (destination NAT) as it
enters n1, before routing. The cluster's DNS server, CoreDNS, is itself a Service at
`10.43.0.10`, which is how the name `hello` turns into the ClusterIP.

```show
title: client fetches http://hello/
text: The packets between client, n1 and two pods on pyite-cni, in order.
simplifies: Only the first query and request; the DNS search domains, the TCP handshake and the replies' reverse NAT are shortened into one step each.
stage:
  nodes:
    client: {at: [60, 130], kind: host, label: "pod client, 10.42.0.12"}
    n1: {at: [300, 130], kind: router, label: "n1, proxy ARP"}
    dns: {at: [540, 40], kind: host, label: "pod CoreDNS, 10.42.0.10"}
    hello: {at: [540, 220], kind: host, label: "pod hello, 10.42.0.11"}
  links:
    - {client-n1: veth}
    - {dns-n1: veth}
    - {hello-n1: veth}
simulate:
  - caption: client has a packet for the DNS server 10.43.0.10, which isn't on any link, so it goes to the default gateway 169.254.1.1. client asks for that address's MAC with ARP.
    send:
      - {from: client, to: n1, label: "ARP who-has 169.254.1.1"}
  - caption: Nobody owns 169.254.1.1, but n1's end of client's veth (cni1ffe1d23ca5 in one run) has proxy ARP on, so n1 answers with that veth's own MAC, b6:54:a6:d7:60:a3. From now on every packet client sends lands on n1.
    send:
      - {from: n1, to: client, label: "ARP reply: b6:54:a6:d7:60:a3", color: "#2b8a3e"}
    ports: {n1:client: {text: proxy ARP, tone: ok}}
  - caption: The DNS query for hello reaches n1. kube-proxy's rules rewrite the destination 10.43.0.10 to CoreDNS's pod address, 10.42.0.10, and n1 routes it by that /32 down CoreDNS's veth.
    send:
      - {path: [client, n1, dns], label: "DNS: hello?", color: "#e8590c"}
    ports: {n1:dns: {text: "DNAT → 10.42.0.10", tone: info}}
  - caption: CoreDNS answers with Service hello's ClusterIP, 10.43.9.74. n1 undoes the NAT on the way back, so client sees the answer from 10.43.0.10.
    send:
      - {path: [dns, n1, client], label: "DNS: hello is 10.43.9.74", color: "#c2255c"}
  - caption: client sends its HTTP request to the ClusterIP. n1 rewrites it to hello's pod address, 10.42.0.11, port 80, and routes it by the /32 down hello's veth.
    send:
      - {path: [client, n1, hello], label: "GET / → 10.43.9.74:80", color: "#e8590c"}
    ports: {n1:hello: {text: "DNAT → 10.42.0.11:80", tone: info}}
  - caption: hello answers. n1 routes the reply to client's /32 and restores the ClusterIP as its source, and client prints hello.
    send:
      - {path: [hello, n1, client], label: "200 OK: hello", color: "#c2255c"}
```

**Predict.** After `client` has talked to `hello`, which MAC address will `client`'s ARP table
show for `169.254.1.1`?

**Task 3.** Start pod `client` and Service `hello`, then fetch `hello`'s page from `client`, by
pod address and by the Service's name.

```bash on:n1
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: client}
spec:
  containers:
    - {name: client, image: busybox:1.36.1, command: ["sleep", "infinity"]}
---
apiVersion: v1
kind: Service
metadata: {name: hello}
spec:
  selector: {app: hello}
  ports: [{port: 80, targetPort: 80}]
YAML
kubectl wait --for=condition=Ready pod/client --timeout=90s >/dev/null
ip=$(kubectl get pod hello -o jsonpath='{.status.podIP}')
kubectl exec client -- wget -qO- -T 3 http://$ip/
kubectl exec client -- wget -qO- -T 3 http://hello/
```

The Service selects pods labeled `app: hello` and forwards its port 80 to their port 80
(`targetPort`). `jsonpath='{.status.podIP}'` prints only hello's address; `wget -qO- -T 3` prints
the page quietly and gives up after 3 seconds. Now look at the evidence:

```bash on:n1
kubectl get svc hello
```

```text
NAME    TYPE        CLUSTER-IP   EXTERNAL-IP   PORT(S)   AGE
hello   ClusterIP   10.43.9.74   <none>        80/TCP    1s
```

```bash on:n1
kubectl exec client -- ip neigh
ip -br link show type veth
```

These two came from another start of the lab, so the veth names and MAC addresses differ from the
other outputs in this workbook (every sandbox gets a new ID, and every veth a new MAC):

```text
169.254.1.1 dev eth0 lladdr b6:54:a6:d7:60:a3 ref 1 used 0/0/0 probes 4 REACHABLE
cni2401b3ee348@if2 UP             2e:7d:59:9e:68:da <BROADCAST,MULTICAST,UP,LOWER_UP>
cni9986b0f209f@if4 UP             22:62:80:68:47:ff <BROADCAST,MULTICAST,UP,LOWER_UP>
cni1ffe1d23ca5@if6 UP             b6:54:a6:d7:60:a3 <BROADCAST,MULTICAST,UP,LOWER_UP>
eth0@if18622     UP             02:42:ac:14:14:24 <BROADCAST,MULTICAST,UP,LOWER_UP>
eth1@if18625     UP             aa:c1:ab:f7:2c:17 <BROADCAST,MULTICAST,UP,LOWER_UP>
eth2@if18627     UP             aa:c1:ab:aa:d9:e0 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

### What happened

Service `hello` got the ClusterIP `10.43.9.74`. n1 has one `cni…` veth per pod, in the order the
pods started: CoreDNS, hello, then client (`cni1ffe1d23ca5` in the second run). The other three,
`eth0`, `eth1` and `eth2`, are n1's own links from containerlab, which are veths too.

Both fetches print `hello`. In `client`'s ARP table, `169.254.1.1` has the MAC address
`b6:54:a6:d7:60:a3`, which is the MAC of client's veth end on n1, `cni1ffe1d23ca5`: proxy ARP at
work, the node answering for an address it doesn't hold.

The name `hello` became the Service's ClusterIP through CoreDNS, which itself is only reachable
because your plugin wired it up. kube-proxy's NAT turned the ClusterIP into hello's address, and
your `/32` routes did the rest. `lab` has a route to `10.42.0.0/24` via n1, so it reaches pods the
same way, with their real addresses and no NAT, as the Kubernetes network model asks.

```quiz
question: "You remove the host route to hello's /32 on n1. What still works?"
choices:
  - text: "Nothing changes, because the ARP entry for 169.254.1.1 is enough"
    why: "ARP gets client's packets onto n1; n1 then needs a route to send them on to hello."
  - text: "client's packets still reach n1, but n1 can't send them on to hello, so the fetch times out"
    correct: true
    why: "The /32 route is the only way n1 knows which veth leads to hello; proxy ARP only covers the first hop."
  - text: "kube-proxy finds hello through the Service and sends the packets anyway"
    why: "kube-proxy only rewrites the destination address; the kernel still needs a route to it."
```

## Part 4 — DEL cleans up

**Why.** Pods come and go all day. A plugin that leaves a veth, a route or a state file behind for
each deleted pod leaks addresses until the node can't start new pods, the classic "no IP addresses
available" failure.

**How.** When a pod is deleted, the kubelet stops its sandbox, and containerd runs the plugin with
`CNI_COMMAND=DEL`, the same container ID and the same pod name in `CNI_ARGS`, before removing the
namespace. pyite-cni computes the same veth name from the ID, reads the address from its state
file, and removes all three things `ADD` made. A runtime may run `DEL` more than once, so each
removal ignores "already gone".

```show
title: Deleting pod scratch, and deleting it again
text: The calls on n1 when scratch is deleted, and what pyite-cni does with a repeated DEL.
simplifies: The kubelet's stop of the containers and the namespace's removal by containerd are left out.
scene:
  type: ladder
  parties: [{kubelet: kubelet (n1)}, {ctrd: containerd (n1)}, {plugin: pyite-cni}, {kernel: "n1's kernel"}]
  from: "cni-plugins-write-a-plugin, write-a-plugin/solution/task4/n1.sh and pyite-cni's DEL"
simulate:
  - caption: You delete pod scratch. The kubelet stops its sandbox, and containerd runs pyite-cni with DEL and scratch's container ID.
    send:
      - {from: kubelet, to: ctrd, label: "stop sandbox (StopPodSandbox)"}
      - {from: ctrd, to: plugin, label: "DEL, same CNI_CONTAINERID", at: 0.6}
  - caption: pyite-cni reads scratch's address, 10.42.0.13, from its state file and deletes the host route to that /32.
    send:
      - {from: plugin, to: kernel, label: "ip route del 10.42.0.13/32"}
  - caption: It deletes the node's end of the veth, cni3de98e832e7, cni plus the first 11 characters of the ID. The pod's end goes with it.
    send:
      - {from: plugin, to: kernel, label: "ip link del cni3de98e832e7"}
    mark: {kernel: {text: "veth gone", tone: ok}}
  - caption: It removes the state file, so 10.42.0.13 is free for the next pod, logs released 10.42.0.13, prints nothing and exits 0.
    send:
      - {from: plugin, to: ctrd, label: "exit 0"}
    mark: {plugin: {text: "address released", tone: ok}}
  - caption: A second DEL with the same ID finds no state file, no route and no veth. Each step fails quietly, and the plugin still exits 0, as the specification requires.
    send:
      - {from: ctrd, to: plugin, label: "DEL again (retry)"}
      - {from: plugin, to: ctrd, label: "exit 0, released nothing", at: 0.6}
```

**Predict.** Deleting `scratch` removes its veth. Which other pod's network could a buggy `DEL`
damage, and how does the veth name protect it?

**Task 4.** Start a throwaway pod `scratch`, then delete it, and check that no veth is left behind.

```bash on:n1
kubectl run scratch --image=busybox:1.36.1 --restart=Never -- sleep 3600 >/dev/null
kubectl wait --for=condition=Ready pod/scratch --timeout=90s >/dev/null
kubectl delete pod scratch --wait=true --timeout=60s >/dev/null
```

`kubectl run` creates a single pod; `--restart=Never` makes it a bare pod rather than something
that restarts, and everything after `--` is its command. `--wait=true` returns only when the pod
is fully gone.

Then count the pod veths and the pods that have an address from your plugin, read
scratch's two log lines, and run `DEL` yourself twice, for an ID that has nothing, and an unknown
operation. n1's own `eth0`, `eth1` and `eth2` (containerlab's links) are veths as well, so the
first command counts only the names that start with `cni`. `-o custom-columns=IP:.status.podIP`
prints one column, each pod's IP, and `grep -c` counts those in the pod range, which leaves `agent`
out:

```bash on:n1
ip -o link show type veth | grep -c ": cni"
kubectl get pods -A -o custom-columns=IP:.status.podIP --no-headers | grep -c '^10[.]42[.]'
grep default/scratch /var/log/pyite-cni.log
echo '{"cniVersion":"1.1.0","name":"pyite","type":"pyite-cni","subnet":"10.42.0.0/24"}' >/root/pyite.json
for i in 1 2; do CNI_COMMAND=DEL CNI_CONTAINERID=nothing CNI_IFNAME=eth0 /opt/cni/bin/pyite-cni </root/pyite.json; echo "exit $?"; done
CNI_COMMAND=BOGUS /opt/cni/bin/pyite-cni </root/pyite.json; echo "exit $?"
```

The counts and scratch's log lines:

```text
3
3
01:31:47 ADD 3de98e832e7058f2d1ba1796de64867d166b68f00c43671f7b446ba93650e4e8 default/scratch 10.42.0.13 on cni3de98e832e7
01:32:19 DEL 3de98e832e7058f2d1ba1796de64867d166b68f00c43671f7b446ba93650e4e8 default/scratch released 10.42.0.13
```

The two hand-made `DEL`s and the unknown operation:

```text
exit 0
exit 0
{"cniVersion":"1.1.0","code":4,"msg":"unknown CNI_COMMAND BOGUS"}
exit 1
```

### What happened

The number of pod veths on n1 matches the number of pods with an address from your plugin again:
CoreDNS, hello and client. The log has scratch's `ADD`, with its address and veth, and a `DEL` with
the same container ID that released the address; the pod name in both lines is what ties them to
`scratch`. The two hand-made `DEL`s both exited 0 with nothing to release. `BOGUS` got the
specification's error object, code 4, and exit 1: that is what containerd would show in
`kubectl describe pod` as the reason a sandbox failed.

The veth name protects the neighbors: it is derived from the container ID, so a `DEL` for one pod
can only ever compute that pod's name. A plugin that, say, deleted "the newest veth" would one day
cut off the wrong pod.

```quiz
question: "pyite-cni's ADD crashes after writing the state file but before making the veth. What does the following DEL do?"
choices:
  - text: "It fails, because the veth it wants to delete doesn't exist"
    why: "Each removal ignores what is already gone, so a missing veth doesn't stop DEL."
  - text: "It deletes the route if present, ignores the missing veth, removes the state file and exits 0, freeing the address"
    correct: true
    why: "DEL must succeed after a failed ADD; removing the state file is what gives the address back."
  - text: "It leaves the state file, because only GC may remove state"
    why: "GC is a safety net for leftovers; DEL is the normal cleanup and must not depend on it."
```

<details class="deeper"><summary>Going deeper: what this plugin leaves out</summary>

**More than one node.** pyite-cni hands out addresses from one `/24` on one node and routes only to local pods. A real plugin gives each node its own range (from the node's `spec.podCIDR`) and makes the other nodes, or the fabric, route each range to its node: flannel with a Virtual Extensible LAN (VXLAN) overlay, Calico with the Border Gateway Protocol (BGP). `platform-kubernetes-pod-network` shows the overlay way.

**IP Address Management (IPAM) as a separate plugin.** pyite-cni chooses addresses itself. The bridge plugin in `cni-plugins-by-hand` delegated that to host-local instead; a plugin could do the same by running `$CNI_PATH/host-local` with its own environment and an `ipam` section. It would then also have to pass `STATUS` on to host-local and fail if host-local fails, as the specification asks of a plugin that delegates.

**A real CHECK.** The specification expects `CHECK` to compare every interface, address and route in `prevResult` with what exists and fail on any difference. pyite-cni only checks the node's veth.

**GC.** containerd (through its go-cni library) never sends `GC`, so pyite-cni's `GC` branch only runs when you run it yourself, for example with `cnitool gc`.

**Loopback.** Kubernetes requires every sandbox to have a working `lo`. containerd normally handles it; pyite-cni also brings `lo` up, which does no harm.

</details>

## Summary

- You wrote a whole CNI plugin in bash, installed it as n1's only network, and saw the node go Ready and its waiting pods start.
- A pod on the host's network needs no plugin. With a toleration for the not-ready taint it runs before any network exists, which is how a real add-on's agent installs itself.
- Your plugin is routed, not bridged. Each pod gets an address of its own with no subnet, and n1 has one route per pod.
- The pods' gateway is a link-local address that no interface owns. Proxy ARP on n1's end of each veth answers for it, so every packet a pod sends lands on n1.
- The plugin holds a lock while it picks an address, because containerd starts several pods at once.
- DEL works out the veth's name from the container ID, removes the route, the veth and the state file, and succeeds even when there is nothing to remove.
- Errors have a fixed form with a number. Low numbers are the specification's, and the numbers from 100 up are the plugin's own.
- containerd asks for STATUS only on a network at version 1.1.0 or later, and a plugin that fails it makes the node NotReady.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pod sandbox | The network namespace that a pod's containers share, made before they start | Concepts for this lab |
| Host route | A route to one single address; n1 has one for each pod | Concepts for this lab |
| Link-local gateway | A gateway address that is never routed, so every pod can use the same one | Concepts for this lab |
| Proxy ARP | n1 answering an ARP request for an address it doesn't own, with its own MAC address | Concepts for this lab |
| STATUS | The operation that asks a plugin whether it can take new pods | Concepts for this lab |
| Taint and toleration | A mark on a node that keeps pods away, and a pod's permission to ignore it | Part 1 — Before there is a network |
| Host-network pod | A pod that shares the node's interfaces and addresses, so no plugin runs for it | Part 1 — Before there is a network |
| State file | The plugin's own lease record: one file per container ID, holding its address | Part 2 — The plugin, one operation at a time |
| ClusterIP | A Service's stable virtual address, rewritten to a pod's address on the node | Part 3 — Pod to pod and to a Service, through n1 |

## Verify

```console
labctl check cni-plugins-write-a-plugin
```

## Security lens

- A network plugin runs as root on every pod start, so a bug in it is a node-wide bug. Notice it:
  `/var/log/pyite-cni.log` and `kubectl get events -A --field-selector reason=FailedCreatePodSandBox`.
- A host-network pod sees and can use every interface of its node, and a toleration for every taint
  puts it on every node. List them with `kubectl get pods -A -o jsonpath='{range .items[?(@.spec.hostNetwork)]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}'`;
  the Pod Security Standards' `baseline` level refuses `hostNetwork`, so enforce it in namespaces
  that aren't for node agents.
- With proxy ARP and plain `/32` routes, nothing stops a pod from sending with another pod's source
  address: n1 routes whatever arrives. Stop it with reverse-path filtering on the pod veths
  (`net.ipv4.conf.<veth>.rp_filter=1`), which drops packets whose source isn't routed back out of
  the interface they came in on.
- Every pod reaches every other pod and `lab`; there is no policy here (k3s's network policy
  controller is off). A production plugin adds network policy; without it, one compromised pod
  can scan the whole cluster.

## Further consideration

1. pyite-cni keeps its state in files on n1. What would you do differently if two containerd
   processes, or two nodes, could run it at the same time?
2. A routed pod network needs no bridge and no overlay, but every other node must know where each
   pod lives. What are the options for telling them, and what does each cost?

## Reference

- [CNI specification](https://github.com/containernetworking/cni/blob/main/SPEC.md): the operations and their variables, the error format and codes (1, 4, 7, 11, 50, and 100+ for plugins), `VERSION` echoing the input `cniVersion`, idempotent `DEL`, `CHECK` against `prevResult`, `STATUS` (new in 1.1.0, error 50 when no `ADD` can succeed, delegated plugins), `GC` with `cni.dev/valid-attachments`, 1.0.0 dropping `ips[].version`, the result fields (`interfaces` with `sandbox`, `ips` with `interface`, `routes`, `dns`), `name` and `cniVersion` inserted by the runtime (Concepts, Part 2, Part 4)
- [CNI specification 0.4.0](https://github.com/containernetworking/cni/blob/spec-v0.4.0/SPEC.md): the `version` field in each `ips` entry of a 0.4.0 result (Part 2)
- [libcni `api.go` (v1.3.1)](https://github.com/containernetworking/cni/blob/v1.3.1/libcni/api.go): `GetStatusNetworkList` runs `STATUS` only for lists at `cniVersion` 1.1.0 or later (Concepts)
- [containerd go-cni `cni.go` (v1.1.13)](https://github.com/containerd/go-cni/blob/v1.1.13/cni.go): `Status()` sends `STATUS` to every loaded network ("only called for CNI Version 1.1.0 or greater"); no `GC` call (Concepts, Going deeper)
- [containerd CRI `status.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/status.go): the runtime's `NetworkReady` condition is false when the network plugin's status fails (Concepts)
- [k3s v1.37.4 `go.mod`](https://github.com/k3s-io/k3s/blob/v1.37.4%2Bk3s1/go.mod): the containerd 2.x fork and go-cni v1.1.13 that n1 runs (Concepts)
- [kubelet `kubelet.go`](https://github.com/kubernetes/kubernetes/blob/master/pkg/kubelet/kubelet.go): `updateRuntimeUp` every 5 seconds; a pod starts while the network isn't ready only if it uses the host network (Concepts, Part 1)
- [Kubernetes: taints and tolerations](https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/): `node.kubernetes.io/not-ready`, taints added by the node controller, an empty key with `operator: Exists` tolerating everything (Part 1)
- [Kubernetes: Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/): host namespaces, `hostNetwork`, refused at `baseline` (Security lens)
- [Kubernetes: network plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/): the container runtime loads the CNI plugins; the loopback requirement (Concepts, Going deeper)
- [Kubernetes: cluster networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/): the pod network model (Concepts)
- [containerd go-cni `opts.go`](https://github.com/containerd/go-cni/blob/main/opts.go): configuration files read from the folder in lexical order, "no network config found" until one exists (Concepts)
- [containerd `cni_conf_syncer.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/cni_conf_syncer.go): containerd watches the configuration folder and reloads it (Part 2)
- [containerd `sandbox_run.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_run.go) and [`sandbox_stop.go`](https://github.com/containerd/containerd/blob/main/internal/cri/server/sandbox_stop.go): `K8S_POD_NAMESPACE` and `K8S_POD_NAME` in the CNI arguments, on setup and on teardown (Concepts, Part 4)
- [Calico FAQ](https://docs.tigera.io/calico/latest/reference/faq): the `169.254.1.1` gateway and proxy ARP on the host side of each workload interface (Concepts, Part 3); each host a gateway router, the link-local address saving addresses and configuration, a shared bridge defeating policy between workloads on one host, routes that look odd on a LAN but are common in WAN networking (Introduction, Concepts)
- [k3s server options](https://docs.k3s.io/cli/server): `--flannel-backend=none`, `--disable-network-policy`, cluster and Service ranges, `--cluster-dns` default `10.43.0.10` (Scenario)
- [Kubernetes: Services](https://kubernetes.io/docs/concepts/services-networking/service/): selectors, `port` and `targetPort`, ClusterIP (Part 3)
