# Run a CNI plugin by hand

## Introduction

**What this lab is about.** In `cni-primer` you read the Container Network Interface (CNI) contract: a container runtime makes a pod's network namespace, and a network plugin, an ordinary program run once per call, connects it to a network. This lab takes the runtime away and puts you in its place. You run the reference `bridge` plugin and its address helper, `host-local`, yourself: first with `cnitool`, then with nothing but environment variables and a configuration on standard input.

**Why you can do that by hand.** A CNI plugin needs no daemon, and a plugin that needs no daemon is one a shell can run; why Kubernetes chose CNI for that simplicity is in `cni-primer`, Introduction.

**Where it's used today.** The plugins you run here are not only teaching tools. flannel, the pod network built into k3s, ships a CNI plugin that reads flanneld's subnet file and, by default, hands the real work to this same `bridge` plugin ([flannel CNI plugin](https://github.com/flannel-io/cni-plugin)), and k3s's documentation describes flannel as the provider that implements CNI in k3s ([k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options)).

**Where this lab fits.** This is the first hands-on lab of the CNI module and the first of four in the `cni-plugins` series. Next, `cni-plugins-write-a-plugin` has you write a plugin of your own for n1; `cni-plugins-chaining` and `cni-plugins-multus` then build on it.

## Before you start

- `cni-primer`: the whole Container Network Interface (CNI) contract, that is how a runtime runs a plugin, the
  six operations, configuration lists and address helpers.
- `platform-kubernetes-pods`: a pod's veth and lease file, seen on a real node. Finish it if you haven't
  seen them yet.
- Linux network namespaces, bridges and routes: enough to read the output of the ip command.

This lab explains again everything it uses from the first two.

## Scenario

Every pod your cluster starts gets its network from a CNI plugin, and when a pod hangs at
`ContainerCreating` the plugin is where you look. Before you write your own plugin for n1 in the
next lab, you want to see one work with nothing around it: no Kubernetes, no containerd, only you, a
network namespace and the reference `bridge` plugin. This lab runs entirely on `lab`.

| Node | Role | Address | Where |
|---|---|---|---|
| `n1` | one-node k3s cluster with no network plugin yet (the next lab) | `192.168.10.10/24` eth1; eth2 on the storage local area network (LAN) | lab eth1, lab eth2 |
| `lab` | a bare node with `cnitool` and the reference plugins in `/opt/cni/bin`; web page on port 8000 | `192.168.10.20/24` eth1, `192.168.30.20/24` eth2 | n1 eth1, n1 eth2 |

You build four small networks on `lab`, each on a Linux bridge of its own. Nothing on n1 uses
them; n1 only fetches one web page in Part 5.

| Network | Bridge | Addresses | Part |
|---|---|---|---|
| `labnet` | `cni-lab0` | `10.88.0.0/24` | 1–3 |
| `dualnet` | `cni-lab1` | `10.89.0.0/24` and `fd00:88::/64` | 4 |
| `portnet` | `cni-lab2` | `10.90.0.0/24` | 5 |
| `gcnet` | `cni-lab3` | `10.91.0.0/24` | 6 |

## Concepts for this lab

**A plugin is a program you run, not a service.** A CNI plugin is an ordinary executable file. A
runtime (containerd in Kubernetes, `cnitool` or your own shell here) runs it once for each
operation and waits for it to exit. Think of a contractor you phone for one job: you say what to
do and where, hand over the drawing, and get a written report back. The plugin keeps nothing
running afterward.

**Why a program and not a service.** That choice is part of why Kubernetes adopted CNI (see the
Introduction). What it buys you here is that a shell is a complete runtime: everything containerd
would do, you can do by hand. What it costs is that a plugin remembers nothing between calls, so
whatever must last, such as which addresses are taken, has to be written down on disk or kept
somewhere else.

**Three channels in, one out.** The CNI specification fixes how the two sides talk:

| Channel | What travels on it |
|---|---|
| environment variables | the operation and where to do it: `CNI_COMMAND`, `CNI_CONTAINERID`, `CNI_NETNS`, `CNI_IFNAME`, `CNI_ARGS`, `CNI_PATH` |
| standard input | the network configuration, one JavaScript Object Notation (JSON) object |
| standard output | the result as JSON (or an error object), read by the runtime |
| exit code | 0 for success; anything else is a failure |

| Variable | Meaning | Needed for |
|---|---|---|
| `CNI_COMMAND` | the operation: `ADD`, `DEL`, `CHECK`, `STATUS`, `GC` or `VERSION` | every call |
| `CNI_CONTAINERID` | a name for this attachment, chosen by the runtime; must not be empty, starts with a letter or digit | `ADD`, `DEL`, `CHECK` |
| `CNI_NETNS` | the path of the network namespace to wire up, such as `/var/run/netns/blue` | `ADD`, `CHECK` (optional on `DEL`) |
| `CNI_IFNAME` | the interface name to create inside it, normally `eth0`; a plugin that can't use it must fail | `ADD`, `DEL`, `CHECK` |
| `CNI_ARGS` | extra `KEY=value;KEY=value` pairs | optional |
| `CNI_PATH` | the folders to search for plugins, separated by `:` on Linux | optional; a plugin that calls another needs it |

**The operations.** This lab runs all six:

- `ADD` creates the interface and prints a result.
- `DEL` undoes `ADD`, and must
succeed when there is nothing left to undo. The specification's own example of why: an address
helper should generally release its address and report success even when the namespace is already gone
([CNI specification 1.1.0, DEL](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#del-remove-container-from-network-or-un-apply-modifications)),
so a retried or late deletion never leaves an address held.
- `CHECK` reports whether what `ADD` made is still there.
- `VERSION` prints the specification versions the plugin speaks.
- `STATUS` ("can you do an `ADD` right now?") and `GC` (garbage collection: "clean up every
  attachment except these") were added in version 1.1 of the specification.

**Main plugins and IP Address Management (IPAM) plugins.** A main plugin builds interfaces: here
`bridge` makes a veth pair (two virtual interfaces joined like a cable), puts one end in the
namespace and plugs the other into a Linux bridge. It doesn't pick addresses. It runs an IPAM
plugin for that, `host-local`, with the same environment variables and the same configuration on
standard input. host-local keeps one file per handed-out Internet Protocol (IP) address under
`/var/lib/cni/networks/<network name>/`.

**cnitool.** `cnitool` is the test runtime that ships with the CNI library; the project calls it
an "example command-line tool for executing CNI plugins" ([CNI README](https://github.com/containernetworking/cni#what-is-cni)). It finds a
configuration by network name in `/etc/cni/net.d` (or `NETCONFPATH`), makes up a container ID from
a hash of the namespace path, uses `eth0` unless `CNI_IFNAME` says otherwise, runs the plugins and
prints the result. Per-attachment settings, such as a published port, come from `CAP_ARGS` (Part 5).

## Part 1 — A network configuration and one ADD

**Why.** A runtime knows nothing about bridges or subnets. Everything a plugin needs about the
network comes from one file, written once by whoever installs the network. Read it field by field
before you run anything.

**How.** A configuration *list* (`.conflist`) names a network and the plugins that build it, in
order. A list with one plugin is the simplest case:

| Field | Value here | Meaning |
|---|---|---|
| `cniVersion` | `1.0.0` | the specification version this file is written for |
| `name` | `labnet` | the network's name: `cnitool` finds the file by it, and host-local names its lease folder after it |
| `plugins` | one object | the plugins to run, in order, on `ADD` |
| `type` | `bridge` | the plugin's file name, looked up in `CNI_PATH` |
| `bridge` | `cni-lab0` | the Linux bridge to use, created if missing (the default is `cni0`) |
| `isGateway` | `true` | give the bridge the gateway address, so the namespace can route through `lab` |
| `ipMasq` | `true` | masquerade (source Network Address Translation, NAT) traffic from `labnet` that leaves `lab` |
| `ipam.type` | `host-local` | the IPAM plugin that bridge runs to get an address |
| `ipam.ranges` | `[[{"subnet": "10.88.0.0/24"}]]` | one range set holding one range; with no `rangeStart`, host-local starts at `.2` and keeps `.1` as the gateway |
| `ipam.routes` | `[{"dst": "0.0.0.0/0"}]` | a default route for the namespace; with no `gw`, the range's gateway (`.1`) is used |

**Predict.** After `cnitool add`, which address will `eth0` in `blue` have, and which will
`cni-lab0` have?

**Task 1.** Write the `labnet` configuration list, make a network namespace `blue`, and attach it to
`labnet` with `cnitool`.

```bash on:lab
cat >/etc/cni/net.d/10-labnet.conflist <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "labnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab0",
      "isGateway": true,
      "ipMasq": true,
      "ipam": {
        "type": "host-local",
        "ranges": [[{"subnet": "10.88.0.0/24"}]],
        "routes": [{"dst": "0.0.0.0/0"}]
      }
    }
  ]
}
JSON
ip netns list | grep -qw blue || ip netns add blue
CNI_PATH=/opt/cni/bin cnitool add labnet /var/run/netns/blue >/root/blue-add.json
```

`ip netns add blue` makes an empty network namespace and mounts it at `/var/run/netns/blue`, so it
lives on with no process in it. In the last line, `CNI_PATH=/opt/cni/bin` tells `cnitool` (and
the plugins it runs) where the plugin files are; `add` is the operation; `labnet` is the network
name, not a file name; `/var/run/netns/blue` becomes `CNI_NETNS`. The result goes to a file so
you can read it:

```bash on:lab
jq . /root/blue-add.json
```

```text
{
  "cniVersion": "1.0.0",
  "interfaces": [
    {
      "mac": "62:7b:40:56:7e:19",
      "name": "cni-lab0"
    },
    {
      "mac": "ce:aa:5a:02:b3:3e",
      "name": "vetha7abb790"
    },
    {
      "mac": "de:03:69:e9:4c:9d",
      "name": "eth0",
      "sandbox": "/var/run/netns/blue"
    }
  ],
  "ips": [
    {
      "address": "10.88.0.2/24",
      "gateway": "10.88.0.1",
      "interface": 2
    }
  ],
  "routes": [
    {
      "dst": "0.0.0.0/0"
    }
  ]
}
```

```show
title: cnitool add labnet, call by call
text: Who runs whom when you attach namespace blue to labnet, with the values from this lab's configuration.
simplifies: The masquerade rule bridge adds for ipMasq is left out.
scene:
  type: ladder
  parties: [{you: "you (shell on lab)"}, {cnitool: cnitool}, {bridge: bridge plugin}, {ipam: host-local IPAM}]
  from: "cni-plugins-by-hand, by-hand/solution/task1/lab.sh and the CNI 1.0 spec"
simulate:
  - caption: You run cnitool add labnet with the path of namespace blue. cnitool reads /etc/cni/net.d, finds the list named labnet, and makes up a container ID from a hash of the namespace path.
    send:
      - {from: you, to: cnitool, label: "add labnet /var/run/netns/blue"}
    mark: {cnitool: {text: "found 10-labnet.conflist", tone: info}}
  - caption: cnitool runs the list's one plugin, bridge, with CNI_COMMAND=ADD and the plugin's configuration on standard input, name and cniVersion copied in from the list.
    send:
      - {from: cnitool, to: bridge, label: "ADD (env + JSON on stdin)", pdu: {proto: CNI ADD, CNI_NETNS: /var/run/netns/blue, CNI_IFNAME: eth0, CNI_CONTAINERID: cnitool-296747069b8a02dc4e2a, type: bridge}}
  - caption: bridge doesn't choose addresses. It finds host-local in CNI_PATH and runs it with the same environment and the same configuration.
    send:
      - {from: bridge, to: ipam, label: "ADD (same env, same JSON)"}
  - caption: host-local takes the first free address from .2 up and writes a lease file named after it in /var/lib/cni/networks/labnet. Its short result has the address, the gateway .1 and the route.
    send:
      - {from: ipam, to: bridge, label: "ips 10.88.0.2/24, gateway .1, routes"}
    mark: {ipam: {text: "lease file 10.88.0.2", tone: ok}}
  - caption: bridge creates cni-lab0 if it is missing and gives it 10.88.0.1 (isGateway), makes the veth pair, moves one end into blue as eth0 and gives it 10.88.0.2/24 and the default route. The other end, vetha7abb790, stays on lab as a port of cni-lab0.
    mark: {bridge: {text: "vetha7abb790, eth0", tone: ok}}
  - caption: bridge prints the full result, its interfaces and addresses, and exits 0. cnitool prints it on standard output, which you saved in /root/blue-add.json.
    send:
      - {from: bridge, to: cnitool, label: "result JSON, exit 0"}
      - {from: cnitool, to: you, label: "result JSON (stdout)", at: 0.6}
```

Now look at what the plugin built, inside the namespace and on `lab`:

```bash on:lab
ip netns exec blue ip addr show eth0
ip netns exec blue ip route
ip -br link show master cni-lab0
ip addr show cni-lab0
ls /var/lib/cni/networks/labnet
```

Inside `blue`, `ip addr show eth0` and `ip route`:

```text
2: eth0@if3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    link/ether de:03:69:e9:4c:9d brd ff:ff:ff:ff:ff:ff link-netnsid 0
    inet 10.88.0.2/24 brd 10.88.0.255 scope global eth0
    inet6 fe80::dc03:69ff:fee9:4c9d/64 scope link proto kernel_ll
default via 10.88.0.1 dev eth0
10.88.0.0/24 dev eth0 proto kernel scope link src 10.88.0.2
```

On `lab`, the bridge's ports, the bridge itself and the lease folder:

```text
vetha7abb790@if2 UP             ce:aa:5a:02:b3:3e <BROADCAST,MULTICAST,UP,LOWER_UP>
2: cni-lab0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    link/ether 62:7b:40:56:7e:19 brd ff:ff:ff:ff:ff:ff
    inet 10.88.0.1/24 brd 10.88.0.255 scope global cni-lab0
    inet6 fe80::607b:40ff:fe56:7e19/64 scope link tentative proto kernel_ll
10.88.0.2
last_reserved_ip.0
lock
```

`ip netns exec blue <command>` runs one command inside the namespace. `ip -br link show master
cni-lab0` lists, one line each (`-br`, brief), the interfaces plugged into the bridge.

### What happened

The result has three parts. `interfaces` lists every interface the plugin made: `cni-lab0`, the
host end of the veth, `vetha7abb790` (both with no `sandbox`, so they are on `lab` itself), and
`eth0` with `sandbox` set to blue's path. `ips` gives `eth0`'s address, `10.88.0.2/24`, and the
gateway `10.88.0.1`. Its `interface` field, `2`, is an index into `interfaces` (counting from 0),
so it points at the third entry, `eth0`, as the one that holds the address. `routes` repeats the
default route from the configuration. The `cniVersion` is `1.0.0`, the version the configuration
asked for.

`eth0` in blue has `10.88.0.2/24`, the first address of the range, and a default route via
`10.88.0.1`, which is now on `cni-lab0`, exactly as `isGateway` asked. Its Media Access Control (MAC)
address (`de:03:69:e9:4c:9d`) is the one the result listed. The host end of the veth, `vetha7abb790`, is
a port of `cni-lab0`, like a server cable in a switch. The lease folder holds one file per
address handed out, `10.88.0.2`, plus host-local's bookkeeping files, `last_reserved_ip.0` and
`lock`. Nothing ran before you and nothing is running now: the
plugin did its job and exited.

```quiz
question: "You run cnitool add labnet a second time on a new namespace. How does host-local know which address to give it?"
choices:
  - text: "It asks the bridge which addresses are in use on cni-lab0"
    why: "host-local never looks at the bridge; bridge is the one that calls host-local."
  - text: "It reads its own lease files in /var/lib/cni/networks/labnet and takes a free address"
    correct: true
    why: "Each address handed out is a file named after it; host-local skips those and the gateway."
  - text: "cnitool remembers the last address and passes the next one in CNI_ARGS"
    why: "cnitool passes no addresses; choosing one is the IPAM plugin's whole job."
```

## Part 2 — The life of an attachment: ADD, CHECK, DEL

**Why.** A pod's network must be removed as cleanly as it was made. If deleting it left the lease
file behind, the address would never be handed out again, and a busy node would run out of
addresses with no pod using them.

**How.** The runtime remembers the result of every `ADD` and hands it back on the later calls as
`prevResult`, inside the configuration. `cnitool` keeps it in `/var/lib/cni/results/`.

| Operation | What the runtime sends | What bridge and host-local do |
|---|---|---|
| `ADD` | the configuration | build everything, print the result |
| `CHECK` | the configuration and `prevResult` | compare what is there with the result; exit 0, or exit with an error if something is missing |
| `DEL` | the configuration and `prevResult` | remove the veth (its pair goes with it) and the lease file; succeed even if they are already gone |

```show
title: green's lease, from ADD to DEL
text: The labnet lease folder on lab and namespace green's eth0 through the three operations of Task 2.
simplifies: host-local's own bookkeeping files (the lock file and the last handed-out address) are left out, and the addresses assume Task 1 ran once before.
scene:
  type: table
  from: "cni-plugins-by-hand, by-hand/solution/task2/lab.sh, host-local defaults (rangeStart .2)"
tables:
  "lab: /var/lib/cni/networks/labnet":
    columns: [lease file, held by]
    rows:
      - [10.88.0.2, blue (Task 1)]
  "namespace green":
    columns: [interface, address]
    rows:
      - [lo, none]
simulate:
  - caption: cnitool add gives green the next free address. host-local writes a second lease file, and green gets eth0.
    tables:
      "lab: /var/lib/cni/networks/labnet": {set: [[10.88.0.3, green]]}
      "namespace green": {set: [[eth0, 10.88.0.3/24]]}
    mark: {"lab: /var/lib/cni/networks/labnet": {10.88.0.3: ok}, "namespace green": {eth0: ok}}
  - caption: cnitool check hands bridge the saved result. bridge finds eth0 with its address and route, so it exits 0 and prints nothing.
    mark: {"namespace green": {eth0: info}}
  - caption: cnitool del removes eth0 and its veth peer on cni-lab0, and host-local deletes the lease file. The address is free again; blue's lease is untouched.
    tables:
      "lab: /var/lib/cni/networks/labnet": {del: [10.88.0.3]}
      "namespace green": {del: [eth0]}
    mark: {"lab: /var/lib/cni/networks/labnet": {10.88.0.2: ok}}
```

**Predict.** After `cnitool del`, will namespace `green` still exist?

**Task 2.** Make namespace `green` and take it through `ADD`, `CHECK` and `DEL`, in that order.

```bash on:lab
ip netns list | grep -qw green || ip netns add green
export CNI_PATH=/opt/cni/bin
cnitool add labnet /var/run/netns/green >/root/green-add.json
cnitool check labnet /var/run/netns/green; echo "CHECK exit $?" >/root/green-check.txt
cnitool del labnet /var/run/netns/green
```

`export` keeps `CNI_PATH` set for the rest of your shell. The `add` result goes to
`/root/green-add.json`, and `$?`, the exit code of the command just before it, records how `check`
ended. The Checks panel reads both files. `check` and `del` take the same network name and
namespace, so `cnitool` computes the same container ID and finds the saved result. Now compare:

```bash on:lab
ip netns list
ip netns exec green ip link
ls /var/lib/cni/networks/labnet
ls /var/lib/cni/results
```

`ip netns exec green ip link`, the lease folder and the cached results:

```text
1: lo: <LOOPBACK> mtu 65536 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
10.88.0.2
last_reserved_ip.0
lock
labnet-cnitool-296747069b8a02dc4e2a-eth0
```

### What happened

`check` printed nothing and exited 0: everything in the saved result was still in place. `del`
took the veth away (deleting one end of a veth pair deletes both) and host-local removed green's
lease file, so only blue's lease, `10.88.0.2`, is left. `green` itself still exists, with only
`lo`: the namespace belongs to whoever made it. In Kubernetes that is containerd, which removes it
after the `DEL`. The saved result for green is gone too. The one file left in
`/var/lib/cni/results`, `labnet-cnitool-296747069b8a02dc4e2a-eth0`, is blue's: network name,
container ID and interface name.

Run `cnitool del labnet /var/run/netns/green` again: it still succeeds. The specification asks
for that, because a runtime retries `DEL` after crashes and timeouts, and a `DEL` that failed on
"already gone" would leave a pod stuck deleting forever.

```quiz
question: "A node crashes while deleting a pod, after the veth is gone but before host-local removed the lease file. What happens when the runtime runs DEL again?"
choices:
  - text: "DEL fails because the veth is missing, and the lease stays forever"
    why: "DEL must succeed when parts are already gone, so a retry can finish the job."
  - text: "DEL skips the missing veth, removes the lease file and exits 0"
    correct: true
    why: "DEL is idempotent: it removes whatever is left and succeeds, so retries always converge."
  - text: "The runtime calls ADD first to rebuild the veth, then DEL"
    why: "Runtimes never re-add to delete; they just run DEL again."
```

## Part 3 — No cnitool: a plugin and its environment

**Why.** `cnitool` hides the contract. When you write a plugin (the next lab) or debug one that
containerd runs, you need to drive it yourself, with nothing in between.

**How.** Without a runtime you do its job. You set every `CNI_*` variable yourself, you choose
the container ID, and you pass one *plugin* configuration, not a list. You also add the two fields
a runtime copies in from a list into each plugin's configuration: `name` and `cniVersion`. The
plugin can't tell the difference.

| You set | Value | Why |
|---|---|---|
| `CNI_COMMAND` | `ADD` | the operation |
| `CNI_CONTAINERID` | `red` | any name that is unique on `lab`; host-local records it with the lease |
| `CNI_NETNS` | `/var/run/netns/red` | the namespace to wire up |
| `CNI_IFNAME` | `eth0` | the interface name inside it |
| `CNI_PATH` | `/opt/cni/bin` | bridge needs it to find host-local |

Before you add red, ask the plugin which versions it speaks. `VERSION` needs only `CNI_COMMAND`
and a configuration with a `cniVersion`:

```bash on:lab
echo '{"cniVersion": "1.0.0"}' | CNI_COMMAND=VERSION /opt/cni/bin/bridge; echo
```

```text
{"cniVersion":"1.1.0","supportedVersions":["0.1.0","0.2.0","0.3.0","0.3.1","0.4.0","1.0.0","1.1.0"]}
```

The plugin answers with its own newest version, `1.1.0`, not the `1.0.0` you sent, and lists
every version it can speak, from `0.1.0` to `1.1.0`. A runtime picks one from that list that it
speaks too.

**Predict.** If you leave `CNI_PATH` out of the command below, which program fails, and why?

**Task 3.** Make namespace `red` and run the bridge plugin yourself, with the `CNI_*` variables from
the table (container ID `red`) and one network configuration on its standard input. Save its output
in `/root/red-add.json`.

```bash on:lab
ip netns list | grep -qw red || ip netns add red
CNI_COMMAND=ADD CNI_CONTAINERID=red CNI_NETNS=/var/run/netns/red CNI_IFNAME=eth0 CNI_PATH=/opt/cni/bin \
  /opt/cni/bin/bridge >/root/red-add.json <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "labnet",
  "type": "bridge",
  "bridge": "cni-lab0",
  "isGateway": true,
  "ipMasq": true,
  "ipam": {"type": "host-local", "ranges": [[{"subnet": "10.88.0.0/24"}]], "routes": [{"dst": "0.0.0.0/0"}]}
}
JSON
```

The variables before `/opt/cni/bin/bridge` are set for that one program only. `<<'JSON'` feeds
the lines up to `JSON` to its standard input, and `>/root/red-add.json` catches its standard
output. Now read the result and the lease:

```bash on:lab
jq '.ips' /root/red-add.json
ip netns exec red ip -4 addr show eth0
grep -r . /var/lib/cni/networks/labnet/
ip netns exec red ping -c 1 -W 1 192.168.10.20
```

`jq '.ips'` and red's `eth0`:

```text
[
  {
    "address": "10.88.0.4/24",
    "gateway": "10.88.0.1",
    "interface": 2
  }
]
2: eth0@if5: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet 10.88.0.4/24 brd 10.88.0.255 scope global eth0
```

The lease folder, every file with its contents (`grep -r .` prints `file:line`):

```text
/var/lib/cni/networks/labnet/10.88.0.4:red
/var/lib/cni/networks/labnet/10.88.0.4:eth0
/var/lib/cni/networks/labnet/10.88.0.2:cnitool-296747069b8a02dc4e2a
/var/lib/cni/networks/labnet/10.88.0.2:eth0
/var/lib/cni/networks/labnet/last_reserved_ip.0:10.88.0.4
```

```show
title: red, wired by hand
text: The same plugin as in Part 1, with you in the runtime's place, on lab.
simplifies: Only the parts the plugin builds; the masquerade rule and the bookkeeping files are left out.
stage:
  nodes:
    you: {at: [40, 60], kind: operator, label: your shell}
    lab: {at: [260, 60], kind: server, label: "lab, 192.168.10.20"}
    cnilab0: {at: [260, 220], kind: switch, label: "cni-lab0, 10.88.0.1/24"}
    blue: {at: [100, 220], kind: host, label: namespace blue}
    red: {at: [420, 220], kind: host, label: namespace red}
  links:
    - you-lab
    - {lab-cnilab0: gateway}
    - {blue-cnilab0: veth}
    - {red-cnilab0: veth}
start:
  ports:
    blue:cnilab0: {text: "eth0 · 10.88.0.2", tone: muted}
simulate:
  - caption: You set the CNI variables yourself and pipe one plugin configuration into /opt/cni/bin/bridge. No list and no cnitool; name and cniVersion are in the JSON because no runtime adds them.
    send:
      - {from: you, to: lab, label: "ADD, ifname eth0"}
  - caption: bridge finds cni-lab0 already there with 10.88.0.1, runs host-local from CNI_PATH for an address, and makes a new veth pair, one end in red as eth0, the other on cni-lab0.
    ports:
      red:cnilab0: {text: "eth0 · 10.88.0.4", tone: ok}
  - caption: red's eth0 has 10.88.0.4/24 and a default route via 10.88.0.1. A ping from red to lab's 192.168.10.20 goes up the veth, through cni-lab0 and into lab's own routing.
    send:
      - {path: [red, cnilab0, lab], label: "ICMP echo", color: "#e8590c"}
  - caption: lab's address is local, so lab answers back down the same path. The result JSON you saved names the address and the interface that holds it, eth0.
    send:
      - {path: [lab, cnilab0, red], label: "ICMP reply", color: "#c2255c"}
```

### What happened

The plugin behaved exactly as it did under `cnitool`, because the contract is the whole interface:
same variables, same JSON, same result. red got `10.88.0.4`, not green's freed `10.88.0.3`:
host-local starts its search after the last address it handed out, which it keeps in
`last_reserved_ip.0` (now `10.88.0.4`), so a freed address isn't handed out again at once.

The
lease file for red's address holds two lines, `red`, the container ID you chose, and `eth0`; blue's
holds `cnitool-296747069b8a02dc4e2a`, the ID cnitool made up, and `eth0`. That is how host-local's
`DEL` later finds the lease to free.

Without
`CNI_PATH`, `bridge` itself would fail when it looks for `host-local`: a plugin that calls another
plugin finds it only through `CNI_PATH`.

The ping reached `lab` because `isGateway` put `10.88.0.1` on `cni-lab0` and host-local's route
sent everything there. Packets to the outside world would leave `lab` with `lab`'s address
(`ipMasq`), so no other node needs a route to `10.88.0.0/24`.

```quiz
question: "You run the bridge plugin by hand with CNI_COMMAND=ADD but forget CNI_NETNS. What does the specification expect?"
choices:
  - text: "The plugin uses the host's own network namespace"
    why: "CNI_NETNS is required for ADD; a plugin doesn't guess where to put the interface."
  - text: "The plugin exits non-zero and prints an error object with a code and a message"
    correct: true
    why: "A missing required variable is an error; the spec defines code 4 for invalid environment variables."
  - text: "host-local creates a namespace named after CNI_CONTAINERID"
    why: "IPAM plugins only hand out addresses; they never create namespaces."
```

<details class="deeper"><summary>Going deeper: errors, versions and what a list adds</summary>

**Errors.** A failing plugin exits non-zero and prints a JSON object with `cniVersion`, `code`, `msg` and optionally `details`. Codes 0 to 99 are the specification's: 1 incompatible version, 2 unsupported field, 3 unknown container, 4 invalid environment variables, 5 input/output failure, 6 failed to decode content, 7 invalid network configuration, 11 try again later, 50 and 51 for `STATUS` (plugin not available). Codes from 100 up are the plugin's own. Anything on standard error is free-form logging.

**Versions.** `VERSION` prints `cniVersion` and `supportedVersions`; the bridge plugin here put its own newest version, `1.1.0`, in `cniVersion`, whatever you sent. A list may also carry `cniVersions` (all the versions it is written for); the runtime picks the highest one both sides support.

**What a list adds.** A list can hold several plugins, run in order on `ADD` and in reverse order on `DEL`; each one after the first gets the result so far as `prevResult`. It can also say `disableCheck` or `disableGC`. You build such a chain in `cni-plugins-chaining`.

**Where cnitool keeps state.** The CNI library caches each `ADD` result in `/var/lib/cni/results/<network>-<container ID>-<interface>`, which is what `check` and `del` read back. cnitool's container ID is `cnitool-` followed by the first 10 bytes of a SHA-512 hash of the namespace path, in hexadecimal.

</details>

## Part 4 — Dual-stack: two addresses from one IPAM call

**Why.** Many clusters give every pod both an IPv4 and an IPv6 address (dual-stack), so that it
can talk to either kind of client. The runtime still makes one `ADD` per interface. One IPAM call
must therefore hand back both addresses.

**How.** host-local's `ranges` is a list of *range sets*. host-local takes one address from each
set, so the number of sets is the number of addresses in the result. A set may hold several
subnets, but they are a pool to pick one address from, not extra addresses.

| `ranges` entry | Range set | yellow gets | Gateway | Remembered in |
|---|---|---|---|---|
| `[{"subnet": "10.89.0.0/24"}]` | 0 | `10.89.0.2/24` | `10.89.0.1` | `last_reserved_ip.0` |
| `[{"subnet": "fd00:88::/64"}]` | 1 | `fd00:88::2/64` | `fd00:88::1` | `last_reserved_ip.1` |

`fd00:88::/64` is a Unique Local Address (ULA) prefix: private, like `10.0.0.0/8`. Each of the two
routes, with no `gw`, uses the gateway of its own family.

```show
title: yellow's dualnet lease folder
text: What host-local writes in /var/lib/cni/networks/dualnet on lab for one ADD with two range sets.
simplifies: The lock file is left out. The addresses follow host-local's defaults (gateway .1 or ::1, first address .2 or ::2) on an empty network.
scene:
  type: table
  from: "cni-plugins-by-hand, by-hand/solution/task4/lab.sh, host-local defaults and disk backend"
tables:
  "lab: /var/lib/cni/networks/dualnet":
    columns: [file, holds, interface]
    rows: []
simulate:
  - caption: bridge runs host-local once. For range set 0 it reserves the first free IPv4 address and writes a lease file named after it.
    tables:
      "lab: /var/lib/cni/networks/dualnet": {set: [[10.89.0.2, cnitool-85cdb260dc1416ec7615, eth0], [last_reserved_ip.0, 10.89.0.2, ""]]}
    mark: {"lab: /var/lib/cni/networks/dualnet": {10.89.0.2: ok}}
  - caption: For range set 1 it does the same with the IPv6 subnet. Each set keeps its own last_reserved_ip file, numbered by its place in ranges.
    tables:
      "lab: /var/lib/cni/networks/dualnet": {set: [["fd00:88::2", cnitool-85cdb260dc1416ec7615, eth0], [last_reserved_ip.1, "fd00:88::2", ""]]}
    mark: {"lab: /var/lib/cni/networks/dualnet": {"fd00:88::2": ok}}
  - caption: host-local returns both addresses in one result. bridge puts both gateways on cni-lab1 and both addresses on yellow's eth0.
```

**Predict.** How many entries will `ips` have in the result, and how many lease files will the
`dualnet` folder hold?

**Task 4.** Write the `dualnet` list with one IPv4 and one IPv6 range set, make namespace `yellow`,
and attach it with `cnitool`. Save the result in `/root/yellow-add.json`.

```bash on:lab
cat >/etc/cni/net.d/20-dualnet.conflist <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "dualnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab1",
      "isGateway": true,
      "ipam": {
        "type": "host-local",
        "ranges": [[{"subnet": "10.89.0.0/24"}], [{"subnet": "fd00:88::/64"}]],
        "routes": [{"dst": "0.0.0.0/0"}, {"dst": "::/0"}]
      }
    }
  ]
}
JSON
ip netns list | grep -qw yellow || ip netns add yellow
CNI_PATH=/opt/cni/bin cnitool add dualnet /var/run/netns/yellow >/root/yellow-add.json
```

Read the result's addresses, yellow's interface and IPv6 routes, and the lease folder:

```bash on:lab
jq '.ips' /root/yellow-add.json
ip netns exec yellow ip -o addr show eth0 scope global
ip netns exec yellow ip -6 route
ls /var/lib/cni/networks/dualnet
ip netns exec yellow ping -c 1 -W 2 fd00:88::1
```

| Argument | Meaning |
|---|---|
| `ip -o` | one line per address |
| `scope global` | leave out the link-local `fe80::` address every IPv6 interface gives itself |
| `ip -6 route` | the IPv6 routing table only |
| `ping -c 1 -W 2` | one echo request, waiting at most 2 seconds for the reply |

```text
$ jq '.ips' /root/yellow-add.json
[
  {
    "address": "10.89.0.2/24",
    "gateway": "10.89.0.1",
    "interface": 2
  },
  {
    "address": "fd00:88::2/64",
    "gateway": "fd00:88::1",
    "interface": 2
  }
]
$ ip netns exec yellow ip -o addr show eth0 scope global
2: eth0    inet 10.89.0.2/24 brd 10.89.0.255 scope global eth0\       valid_lft forever preferred_lft forever
2: eth0    inet6 fd00:88::2/64 scope global \       valid_lft forever preferred_lft forever
$ ip netns exec yellow ip -6 route
fd00:88::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
default via fd00:88::1 dev eth0 metric 1024 pref medium
$ ls /var/lib/cni/networks/dualnet
10.89.0.2
fd00:88::2
last_reserved_ip.0
last_reserved_ip.1
lock
$ ip netns exec yellow ping -c 1 -W 2 fd00:88::1
PING fd00:88::1 (fd00:88::1) 56 data bytes
64 bytes from fd00:88::1: icmp_seq=1 ttl=64 time=2.01 ms

--- fd00:88::1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 2.006/2.006/2.006/0.000 ms
```

### What happened

One `ADD` gave `yellow` two addresses: `ips` has two entries, each with its own gateway, and both
point at the same interface, `eth0`. bridge put both gateways on `cni-lab1`, so the ping to
`fd00:88::1` stays on `lab`. The folder holds a lease file for each address and one
`last_reserved_ip` file per range set: the IPv4 and IPv6 searches move on independently.

```quiz
question: "You change dualnet's IPv4 entry to [{\"subnet\": \"10.89.0.0/24\"}, {\"subnet\": \"10.89.1.0/24\"}] and keep the IPv6 set. How many addresses does a new namespace get?"
choices:
  - text: "Three: one from each subnet"
    why: "The subnets inside one range set are a pool; host-local takes one address from the whole set."
  - text: "Two: one IPv4 address from either subnet, and one IPv6 address"
    correct: true
    why: "The number of range sets (two) is the number of addresses in the result."
  - text: "One, because a set with two subnets disables the IPv6 set"
    why: "Range sets are independent; each still gives one address."
```

## Part 5 — Runtime arguments: a published port through `CAP_ARGS`

**Why.** Some settings belong to one pod, not to the network. Which port a pod publishes on the
node is in the pod's own spec, but the configuration list is written once for every pod. The
runtime has to pass such values on each call.

**How.** Each plugin declares the runtime arguments it understands, its *capabilities*. The runtime
gives each plugin a `runtimeConfig` object with only the arguments it declared. containerd builds
`portMappings` from a pod's `hostPort`; `cnitool` reads them as JSON from `CAP_ARGS`. `portmap`
(more in `cni-plugins-chaining`) takes the address from `prevResult` and adds Network Address
Translation (NAT) rules: a Transmission Control Protocol (TCP) packet for `lab`'s port `8081` is
sent on to `pink`, port `80`.

| Piece | Value here | Meaning |
|---|---|---|
| `"capabilities": {"portMappings": true}` | on portmap only | portmap wants the `portMappings` argument |
| `CAP_ARGS` | `{"portMappings": [{"hostPort": 8081, "containerPort": 80, "protocol": "tcp"}]}` | cnitool's runtime arguments, one key per capability |
| `hostPort` | `8081` | the port on every address of `lab` |
| `containerPort` | `80` | the port inside `pink` that the packet is sent to |
| `protocol` | `tcp` | which protocol the rule matches |

```show
title: cnitool add portnet with CAP_ARGS, call by call
text: How the published port travels from your shell to portmap, with the values from this lab.
simplifies: host-local, which bridge runs as in Part 1, is left out.
scene:
  type: ladder
  parties: [{you: "you (shell on lab)"}, {cnitool: cnitool}, {bridge: bridge plugin}, {portmap: portmap plugin}]
  from: "cni-plugins-by-hand, by-hand/solution/task5/lab.sh, cnitool and libcni v1.3.1 source"
simulate:
  - caption: You set CAP_ARGS to a JSON object and run cnitool add portnet. cnitool parses it into its runtime arguments.
    send:
      - {from: you, to: cnitool, label: "CAP_ARGS={portMappings: [8081→80/tcp]}"}
  - caption: bridge declares no capabilities, so its configuration gets no runtimeConfig. It builds pink's eth0 with 10.90.0.2 and prints the result.
    send:
      - {from: cnitool, to: bridge, label: "ADD, no runtimeConfig"}
      - {from: bridge, to: cnitool, label: "result: 10.90.0.2/24", at: 0.6}
  - caption: portmap declared portMappings, so its configuration gets runtimeConfig.portMappings, plus bridge's result as prevResult.
    send:
      - {from: cnitool, to: portmap, label: "ADD, runtimeConfig + prevResult"}
    mark: {portmap: {text: "DNAT 8081 → 10.90.0.2", tone: ok}}
  - caption: portmap adds the NAT rules and passes the result on unchanged. cnitool prints it.
    send:
      - {from: portmap, to: cnitool, label: "result (unchanged)"}
      - {from: cnitool, to: you, label: "result JSON", at: 0.6}
```

**Predict.** After the task, will any program on `lab` listen on port 8081?

**Task 5.** Write the `portnet` list with bridge and portmap, make namespace `pink`, attach it with
port 8081 published through `CAP_ARGS`, and serve a page on port 80 inside `pink`.

```bash on:lab
cat >/etc/cni/net.d/30-portnet.conflist <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "portnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab2",
      "isGateway": true,
      "ipam": {"type": "host-local", "ranges": [[{"subnet": "10.90.0.0/24"}]], "routes": [{"dst": "0.0.0.0/0"}]}
    },
    {"type": "portmap", "capabilities": {"portMappings": true}}
  ]
}
JSON
ip netns list | grep -qw pink || ip netns add pink
CAP_ARGS='{"portMappings": [{"hostPort": 8081, "containerPort": 80, "protocol": "tcp"}]}' \
  CNI_PATH=/opt/cni/bin cnitool add portnet /var/run/netns/pink >/root/pink-add.json
mkdir -p /srv/pink && echo pink >/srv/pink/index.html
ip netns exec pink setsid nohup python3 -m http.server 80 --bind 0.0.0.0 --directory /srv/pink \
  >/var/log/pink-www.log 2>&1 </dev/null &
```

| Argument | Meaning |
|---|---|
| `CAP_ARGS='…'` | single quotes keep the JSON as it is |
| `python3 -m http.server 80` | Python's small web server on port 80, inside `pink` |
| `--bind 0.0.0.0` | on every IPv4 address |
| `--directory /srv/pink` | serving the files in that folder |
| `setsid nohup … &` | detached from your shell, so it keeps running; its output goes to the log file |

Fetch the page from n1, then read the rules and the listening sockets on `lab`:

```bash on:n1
curl -s -m 3 http://192.168.10.20:8081/
```

```bash on:lab
iptables -t nat -S | grep 8081
ss -tln | grep -c :8081
ip netns exec pink ss -tln
```

| Argument | Meaning |
|---|---|
| `curl -s -m 3` | no progress output (`-s`), give up after 3 seconds (`-m 3`) |
| `iptables -t nat -S` | the NAT table's rules, printed as the commands that make them |
| `ss -tln` | listening (`-l`) TCP (`-t`) sockets, with numbers, not names (`-n`) |
| `grep -c` | count the matching lines |

```text
n1$ curl -s -m 3 http://192.168.10.20:8081/
pink
$ iptables -t nat -S | grep 8081
-A CNI-DN-b1cc45db5d19389148a1e -s 10.90.0.0/24 -p tcp -m tcp --dport 8081 -j CNI-HOSTPORT-SETMARK
-A CNI-DN-b1cc45db5d19389148a1e -s 127.0.0.1/32 -p tcp -m tcp --dport 8081 -j CNI-HOSTPORT-SETMARK
-A CNI-DN-b1cc45db5d19389148a1e -p tcp -m tcp --dport 8081 -j DNAT --to-destination 10.90.0.2:80
-A CNI-HOSTPORT-DNAT -p tcp -m comment --comment "dnat name: \"portnet\" id: \"cnitool-e9c439f1558315315c44\"" -m multiport --dports 8081 -j CNI-DN-b1cc45db5d19389148a1e
$ ss -tln | grep -c :8081
0
[exit 1]
$ ip netns exec pink ss -tln
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      5            0.0.0.0:80        0.0.0.0:*   
```

### What happened

n1 got `pink` from `lab`'s address, yet nothing on `lab` listens on 8081 (the count is `0`); the
only listener is inside `pink`, on port 80. cnitool gave `portMappings` to portmap alone, and
portmap wrote a destination NAT (DNAT) rule for port 8081: n1's packet was rewritten on arrival, and
connection tracking (the kernel's record of each connection) rewrote the reply back.

```quiz
question: "You run the same cnitool add on a new namespace but forget CAP_ARGS. What does portmap do?"
choices:
  - text: "It fails, because portMappings is a declared capability"
    why: "A capability says what portmap can use, not what it needs; the runtime may send none."
  - text: "It passes bridge's result on and adds no rules"
    correct: true
    why: "With no portMappings in runtimeConfig, portmap prints prevResult unchanged and exits 0."
  - text: "It publishes port 80 on lab, the containerPort default"
    why: "portmap only publishes the mappings it is given; there is no default port."
```

```quiz
question: "Why does bridge's configuration get no runtimeConfig in this list?"
choices:
  - text: "bridge declares no capabilities, and the runtime inserts only declared ones"
    correct: true
    why: "runtimeConfig holds the union of what the plugin declared and what the runtime provides."
  - text: "Only the last plugin in a list can receive runtime arguments"
    why: "Any plugin can declare capabilities, wherever it is in the list."
  - text: "CAP_ARGS is read by portmap itself from the environment"
    why: "CAP_ARGS is cnitool's variable; plugins only see runtimeConfig on standard input."
```

## Part 6 — STATUS and GC: ready, and what is stale

**Why.** A node can crash after a container is gone but before its `DEL` ran. Its lease file then
stays, and over months the range runs out. In version 1.1, `GC` names every attachment the runtime
still has, and plugins free the rest. `STATUS` asks a plugin whether it can serve an `ADD` now, for
example whether it has addresses left.

**How.** Plugins see `STATUS` and `GC` only from a list with `cniVersion` `1.1.0`. `cnitool`
(v1.3.1) takes a namespace argument for both, but doesn't use it.

| You run | What happens |
|---|---|
| `cnitool status gcnet <netns>` | each plugin in the list runs with `CNI_COMMAND=STATUS`; exit 0 means ready, error 50 or 51 means not available |
| `cnitool gc gcnet <netns>` | 1. every result cached in `/var/lib/cni/results` for `gcnet` whose attachment is not in the valid list gets a `DEL`; 2. for a 1.1.0 list only, each plugin runs with `CNI_COMMAND=GC` and the valid list, if there is one, in `cni.dev/valid-attachments` |

`cnitool` passes no valid list, so every attachment it cached for `gcnet` counts as stale.

```show
title: gcnet through STATUS, ADD and GC
text: The gcnet lease folder and cnitool's result cache on lab through Task 6.
simplifies: The lock file and the last_reserved_ip.0 file are left out; the address follows host-local's defaults on an empty network. A cached result's file name joins network, container ID and interface with dashes.
scene:
  type: table
  from: "cni-plugins-by-hand, by-hand/solution/task6/lab.sh, libcni v1.3.1 GCNetworkList"
tables:
  "lab: /var/lib/cni/networks/gcnet":
    columns: [lease file, held by]
    rows: []
  "lab: /var/lib/cni/results":
    columns: [network, container ID, interface]
    rows: []
simulate:
  - caption: cnitool status runs bridge with STATUS; bridge asks host-local in turn. Nothing is written, and the exit code is 0.
  - caption: cnitool add gives grey the first address and caches the result, as in Part 2.
    tables:
      "lab: /var/lib/cni/networks/gcnet": {set: [[10.91.0.2, cnitool-5ef43bf58be0db34d1f3]]}
      "lab: /var/lib/cni/results": {set: [[gcnet, cnitool-5ef43bf58be0db34d1f3, eth0]]}
    mark: {"lab: /var/lib/cni/networks/gcnet": {10.91.0.2: ok}}
  - caption: cnitool gc passes no valid attachments, so grey's cached attachment is stale. libcni runs DEL for it, which removes grey's eth0, the lease and the cache entry, then sends GC to bridge.
    tables:
      "lab: /var/lib/cni/networks/gcnet": {del: [10.91.0.2]}
      "lab: /var/lib/cni/results": {del: [gcnet]}
```

**Predict.** `grey` is attached and nothing about it is broken. Will it still have `eth0` after
`cnitool gc`?

**Task 6.** Write the `gcnet` list with `cniVersion` `1.1.0`, make namespace `grey`, run `STATUS`,
attach `grey`, then run `GC`. Save both exit codes and the `add` result.

```bash on:lab
cat >/etc/cni/net.d/40-gcnet.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "gcnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab3",
      "isGateway": true,
      "ipam": {"type": "host-local", "ranges": [[{"subnet": "10.91.0.0/24"}]], "routes": [{"dst": "0.0.0.0/0"}]}
    }
  ]
}
JSON
ip netns list | grep -qw grey || ip netns add grey
export CNI_PATH=/opt/cni/bin
cnitool status gcnet /var/run/netns/grey; echo "STATUS exit $?" >/root/gcnet-status.txt
cnitool add gcnet /var/run/netns/grey >/root/grey-add.json
ls /var/lib/cni/networks/gcnet /var/lib/cni/results
```

```text
$ cat /root/gcnet-status.txt
STATUS exit 0
$ ls /var/lib/cni/networks/gcnet /var/lib/cni/results
/var/lib/cni/networks/gcnet:
10.91.0.2
last_reserved_ip.0
lock

/var/lib/cni/results:
dualnet-cnitool-85cdb260dc1416ec7615-eth0
gcnet-cnitool-5ef43bf58be0db34d1f3-eth0
labnet-cnitool-296747069b8a02dc4e2a-eth0
portnet-cnitool-e9c439f1558315315c44-eth0
```

Now collect garbage, and look again:

```bash on:lab
cnitool gc gcnet /var/run/netns/grey; echo "GC exit $?" >/root/gcnet-gc.txt
cat /root/gcnet-gc.txt
ip netns exec grey ip link
ls /var/lib/cni/networks/gcnet /var/lib/cni/results
```

```text
$ cat /root/gcnet-gc.txt
GC exit 0
$ ip netns exec grey ip link
1: lo: <LOOPBACK> mtu 65536 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
$ ls /var/lib/cni/networks/gcnet /var/lib/cni/results
/var/lib/cni/networks/gcnet:
last_reserved_ip.0
lock

/var/lib/cni/results:
dualnet-cnitool-85cdb260dc1416ec7615-eth0
labnet-cnitool-296747069b8a02dc4e2a-eth0
portnet-cnitool-e9c439f1558315315c44-eth0
```

### What happened

`STATUS` exited 0: bridge passed it on to host-local, as the specification asks of a plugin that
delegates, and both were ready. `GC` took healthy `grey`'s network away: with no valid list, its
cached attachment was stale, so libcni ran a `DEL` for it. Only `gcnet` was touched; `blue` kept its
cached result. A runtime must therefore always pass the attachments it still has.

```quiz
question: "A runtime runs GC on a network and passes every pod it still runs as cni.dev/valid-attachments. Which leases can it free?"
choices:
  - text: "Every lease on the network, which the pods then get back on their next CHECK"
    why: "Valid attachments are kept; GC frees only what isn't on the list."
  - text: "Only the leases of attachments missing from the list, such as one whose DEL never ran"
    correct: true
    why: "The valid list is how the plugin tells live attachments from leaked ones."
  - text: "None, because only DEL may free a lease"
    why: "Freeing reservations of stale attachments is exactly what GC is for."
```

```quiz
question: "You run cnitool status labnet /var/run/netns/blue on the 1.0.0 labnet list. What happens?"
choices:
  - text: "bridge answers STATUS with error 50"
    why: "No plugin runs: cnitool sends STATUS only for lists with cniVersion 1.1.0 or later."
  - text: "cnitool exits 0 without running any plugin"
    correct: true
    why: "libcni skips STATUS for an older list and returns success."
  - text: "blue loses its network"
    why: "STATUS never changes anything; only GC and DEL remove attachments."
```

<details class="deeper"><summary>Going deeper: what a runtime sends, and what bridge v1.10.0 leaves out</summary>

**The valid list.** A runtime's `GC` call gives each plugin its configuration with one more key, for example `"cni.dev/valid-attachments": [{"containerID": "cnitool-296747069b8a02dc4e2a", "ifname": "eth0"}]`: the `CNI_CONTAINERID` and `CNI_IFNAME` of each attachment to keep. A `GC` or `STATUS` call is about the whole network, so it carries no attachment: `CNI_CONTAINERID`, `CNI_NETNS` and `CNI_IFNAME` are not needed. host-local's own `GC` frees every reservation not on the list, and its source notes that an empty list means every reservation is stale.

**What bridge v1.10.0 leaves out.** The specification says a plugin must forward `GC` to the plugins it delegates to. bridge v1.10.0 has no `GC` handler yet (`/* FIXME GC */` in its source), so it answers `GC` with success and never forwards it to host-local; host-local v1.10.0 likewise has no `STATUS` check of its own. A lease leaked with no cached result, such as one made by hand like red's, survives `cnitool gc` on this list. The `DEL` in step 1 comes from libcni itself, from its cache.

**Turning GC off.** A list with `"disableGC": true` tells the runtime never to run `GC` for it, for a network that more than one runtime shares, an example the specification itself gives ([CNI specification v1.3.1, Section 1](https://github.com/containernetworking/cni/blob/v1.3.1/SPEC.md#configuration-format)).

</details>

## Summary

- You ran the reference bridge plugin with nothing around it: first through cnitool, then with only environment variables and a configuration on standard input. Both gave the same kind of result.
- The bridge plugin builds the interfaces and calls host-local for the address. host-local keeps one file per address it hands out.
- DEL removes the interface and the lease file, and it still succeeds when you run it again. The namespace itself belongs to whoever made it, so it stays.
- host-local starts its search after the last address it handed out, so an address you have just freed isn't given out again at once.
- The number of range sets decides how many addresses one ADD returns. Several subnets inside one set are only a pool to pick one address from.
- Settings that belong to one pod, such as a published port, travel as runtime arguments, and only a plugin that declared the capability gets them.
- A published port is an address-rewriting rule in the kernel. No program on the node listens on it.
- GC removes every attachment that isn't on the valid list. With no list, it took away the network of a healthy namespace.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| cnitool | The test runtime that ships with the CNI library; it finds a network by name and runs its plugins | Concepts for this lab |
| Main plugin | The plugin that builds the interfaces; here, bridge | Concepts for this lab |
| IPAM plugin | The helper that picks the address; here, host-local | Concepts for this lab |
| Configuration list | A file that names a network and the plugins that build it, in order | Part 1 — A network configuration and one ADD |
| Lease file | host-local's record of one address: the container ID and the interface that hold it | Part 1 — A network configuration and one ADD |
| Previous result | The stored result of the ADD, handed back to the plugins on CHECK and DEL | Part 2 — The life of an attachment: ADD, CHECK, DEL |
| Range set | A pool of subnets from which host-local takes exactly one address | Part 4 — Dual-stack: two addresses from one IPAM call |
| Dual-stack | Giving a pod both an IPv4 and an IPv6 address | Part 4 — Dual-stack: two addresses from one IPAM call |
| Capability | A runtime argument that a plugin declares it understands | Part 5 — Runtime arguments |
| Valid attachments | The list of attachments the runtime still has; GC removes everything else | Part 6 — STATUS and GC: ready, and what is stale |

## Verify

```console
labctl check cni-plugins-by-hand
```

## Security lens

- Whoever can write a file in `/opt/cni/bin` or `/etc/cni/net.d` runs code as root in every new
  pod's network setup: the runtime executes whatever `type` names. Notice it: `ls -l /opt/cni/bin
  /etc/cni/net.d` should show only root-owned files you expect.
- A plugin runs with the runtime's privileges and reads its configuration from standard input, so
  a configuration from an untrusted source is code execution in disguise. Stop it: keep both
  folders writable by root only, and install plugins from signed releases.
- host-local's lease files are the only record of who holds which address. Deleting them by hand
  hands the same address to two namespaces. Notice it: compare `ls /var/lib/cni/networks/labnet`
  with the addresses in use, as this lab's checks do.
- A `hostPort` opens a port on every address of the node, past whatever the pod's own network
  allows. Notice it: `iptables -t nat -S CNI-HOSTPORT-DNAT` lists every published port. Stop it:
  Kubernetes' Pod Security Standards (Baseline) disallow host ports or limit them to a known list.
- `GC` with a missing or wrong valid list tears down healthy attachments, as Task 6 did to `grey`.
  Stop it: keep `cnitool` off production nodes, let only the runtime call `GC`, and set
  `"disableGC": true` on a list another runtime also uses.

## Further consideration

1. host-local keeps leases in files on one node. What breaks if two nodes share one range, and how
   would a cluster-wide IPAM plugin have to work instead?
2. `DEL` must succeed when everything is already gone. What would a plugin have to keep, and
   where, to undo an `ADD` correctly after the node reboots?
3. A dual-stack cluster also needs two pod ranges (`--cluster-cidr` with an IPv4 and an IPv6
   range) and Services of both families. What would n1's plugin in the next lab have to change?

## Reference

- [CNI specification](https://github.com/containernetworking/cni/blob/main/SPEC.md): the `CNI_*` variables and which operation needs which, the six operations, idempotent `DEL`, `CHECK` with `prevResult`, the fields a runtime inserts (`name`, `cniVersion`), IPAM plugins called by the main plugin with the same environment, the result and error formats and codes, `VERSION` output (Concepts, all Parts, Going deeper)
- [CNI bridge plugin](https://www.cni.dev/plugins/current/main/bridge/): `bridge` (default `cni0`), `isGateway`, `ipMasq`, the veth pair and the gateway address on the bridge (Part 1)
- [CNI host-local IPAM](https://www.cni.dev/plugins/current/ipam/host-local/): `ranges`, `subnet`, default `rangeStart` `.2` and `gateway` `.1`, `routes` with no `gw`, leases in `/var/lib/cni/networks/$NETWORK_NAME` (Part 1, Part 2)
- [host-local source, `allocator.go`](https://github.com/containernetworking/plugins/blob/main/plugins/ipam/host-local/backend/allocator/allocator.go): the search for a free address starts after the last reserved one (Part 3)
- [cnitool](https://www.cni.dev/docs/cnitool/): `cnitool add <network> <netns>`, `NETCONFPATH` default `/etc/cni/net.d`, `CNI_PATH` (Concepts, Part 1)
- [cnitool source, `cmd/root.go`](https://github.com/containernetworking/cni/blob/main/cnitool/cmd/root.go): the container ID from a SHA-512 hash of the namespace path, `CNI_IFNAME` default `eth0`, `CAP_ARGS` and `CNI_ARGS` (Concepts, Going deeper)
- [libcni `api.go`](https://github.com/containernetworking/cni/blob/main/libcni/api.go): cached results in `/var/lib/cni/results` (Part 2, Going deeper)
- [CNI specification v1.1: `STATUS`](https://github.com/containernetworking/cni/blob/v1.3.1/SPEC.md#status-check-plugin-status) and [`GC`](https://github.com/containernetworking/cni/blob/v1.3.1/SPEC.md#gc-clean-up-any-stale-resources): readiness, error codes 50 and 51, forwarding to delegated plugins, `cni.dev/valid-attachments` with `containerID` and `ifname`, `disableGC` (set in Section 1, "Configuration format", not in these two), `runtimeConfig` from capabilities (Parts 5 and 6)
- [cnitool v1.3.1 source, `cmd/`](https://github.com/containernetworking/cni/tree/v1.3.1/cnitool/cmd): `status <network-name> <netns>` and `gc <network-name> <netns>`, `gc` passing no valid attachments (`gc.go`), `CAP_ARGS` parsed as JSON into the runtime arguments (`root.go`) (Parts 5 and 6)
- [libcni v1.3.1 `api.go`](https://github.com/containernetworking/cni/blob/v1.3.1/libcni/api.go): `GCNetworkList` (a `DEL` for each cached attachment not in the valid list, then `GC` to each plugin for 1.1.0 lists), `GetStatusNetworkList` (nothing for lists older than 1.1.0), `injectRuntimeConfig` (only declared capabilities) (Parts 5 and 6)
- [bridge v1.10.0 source](https://github.com/containernetworking/plugins/blob/v1.10.0/plugins/main/bridge/bridge.go) and [host-local v1.10.0 `main.go`](https://github.com/containernetworking/plugins/blob/v1.10.0/plugins/ipam/host-local/main.go): bridge's `STATUS` passed to its IPAM plugin, no `GC` handler in bridge, host-local's `GC` and no `STATUS` handler (Part 6)
- [host-local v1.10.0 disk backend](https://github.com/containernetworking/plugins/blob/v1.10.0/plugins/ipam/host-local/backend/disk/backend.go): one `last_reserved_ip.<range set>` file per range set, lease files holding container ID and interface, `GC` keeping only valid attachments (Parts 4 and 6)
- [CNI host-local IPAM](https://www.cni.dev/plugins/current/ipam/host-local/): `ranges` as a list of range sets, one address per set, IPv4 and IPv6 sets in one result, `gw` defaulting to the range's gateway (Part 4)
- [CNI portmap plugin](https://www.cni.dev/plugins/current/meta/portmap/): the `portMappings` capability, `CNI-HOSTPORT-DNAT` from `PREROUTING` and `OUTPUT` for local destinations, the iptables backend by default (Part 5)
- [portmap v1.10.0 `main.go`](https://github.com/containernetworking/plugins/blob/v1.10.0/plugins/meta/portmap/main.go): no mappings means `prevResult` passed on with no rules (Part 5)
- [flannel CNI plugin](https://github.com/flannel-io/cni-plugin): reads `/run/flannel/subnet.env` and delegates to the `bridge` plugin by default (Introduction)
- [k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options): flannel as the provider that implements CNI in k3s (Introduction)
- [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193.html): Unique Local IPv6 Unicast Addresses, `fd00::/8` (Part 4)
- [CNI specification 1.1.0, DEL](https://github.com/containernetworking/cni/blob/spec-v1.1.0/SPEC.md#del-remove-container-from-network-or-un-apply-modifications): an IPAM plugin releasing its address and succeeding without the namespace (Concepts)
- [CNI README, "What is CNI?"](https://github.com/containernetworking/cni#what-is-cni): cnitool as the "example command-line tool for executing CNI plugins" (Concepts)
- [Kubernetes Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/): Baseline's host ports control (Security lens)
