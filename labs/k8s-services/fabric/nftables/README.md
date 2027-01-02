# kube-proxy in nftables mode

## Introduction

**Where this topic starts.** `svc-primer` tells the story of kube-proxy, the program on every node that turns Services into kernel rules, and of its three modes: iptables, still the default, nftables, and the IP Virtual Server (IPVS), which is going. It also tells how netfilter, iptables and nftables came to be. This lab is about moving a cluster from the first mode to the second.

**Where nftables comes from.** nftables entered the kernel with Linux 3.13, released on 19 January 2014, as "the
successor of iptables".

The release notes give the reasons: iptables had limits in function and in code design,
problems updating rules, and duplicated code. nftables replaces them with a small virtual machine in the kernel,
inspired by the Berkeley Packet Filter (BPF): the nft command compiles a ruleset to bytecode and loads it, and the
new design brought better incremental rule updates ([KernelNewbies: Linux 3.13, "nftables, the successor of iptables"](https://kernelnewbies.org/Linux_3.13)).

kube-proxy's nftables mode came much later: KEP-3866, the Kubernetes Enhancement Proposal for it, was
first proposed on February 1, 2023 ([KEP-3866, "Implementation History"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#implementation-history)).

**Where this lab fits.** This is the second lab of the `svc-fabric` series in the Service data planes module. It starts from `svc-fabric-endpointslices` solved and switches the cluster to nftables one node at a time. `svc-fabric-traffic-policy` and `svc-fabric-affinity-conntrack` then read their rules in nftables mode, and `svc-reading-ipvs` covers the mode that is going away.

## Before you start

- `svc-fabric-endpointslices` (required, this series): the cluster, Deployment `web` behind Service `web`, and its EndpointSlice. This lab starts from it solved.
- `svc-primer` (required): the three modes of kube-proxy and why the iptables mode slows down with many Services.
- `hostnet-firewall-nftables` (recommended): tables, chains, hooks, sets and maps in nftables.

## Scenario

The web shop's cluster keeps growing, and so does the number of Services on it. kube-proxy on every node still runs
in its default mode, iptables. The Kubernetes documentation says nftables mode is where kube-proxy is going, and
the team wants to move. In this lab you switch one node first, read what kube-proxy writes there, compare it with
a node still in the old mode, and then switch the rest.

The cluster is the one from the step before: three k3s nodes (cp `192.168.1.10` and w1 `192.168.1.11` in rack 1,
w2 `192.168.2.12` in rack 2), Deployment `web` with its pods, Service `web` at ClusterIP `10.43.145.142` in the run
shown here (yours differs), and the client pods `cli-w1` and `cli-w2`. One web pod on w2 is out of rotation and one
on w1 may still be draining, as you left them.

## Concepts for this lab

**What a mode is.** kube-proxy reads Services and EndpointSlices and writes the node's packet rules. Its **mode**
(`--proxy-mode`) picks which kernel interface it writes them to. In `iptables` mode it writes iptables chains; in
`nftables` mode it writes one nftables table of its own. The Services, the slices and every pod stay exactly as
they are; only each node's rules change. That is why you can switch one node at a time.

**Where it stands.** The nftables mode reached general availability in Kubernetes 1.33. It is not the default yet:
the documentation for 1.38 still names iptables as the default and says a future release will change it to
nftables. It needs Linux 5.13 or later. This lab's nodes share PYITE's virtual machine kernel,
which is newer.

**iptables mode, as a list.** In iptables mode kube-proxy writes, in the `nat` table:

- `KUBE-SERVICES`: one rule per Service port, matching its ClusterIP and port, that jumps to the Service's chain.
- `KUBE-SVC-…`: one chain per Service port. It picks an endpoint with one rule per endpoint, each with a probability.
- `KUBE-SEP-…`: one chain per endpoint, which rewrites the destination to the pod: destination NAT (DNAT), from network address translation (NAT).

A new connection's first packet walks `KUBE-SERVICES` rule by rule until one matches. With more Services there are
more rules to walk. The Kubernetes blog post on the nftables mode calls the iptables lookup O(n) in the number of
Services: its cost grows in step with them.

**nftables mode, as a lookup.** nftables is the kernel's successor to iptables ([KernelNewbies: Linux 3.13](https://kernelnewbies.org/Linux_3.13)); the
Introduction tells where it comes from. It has **sets** (a collection of values, matched with `@name`) and **verdict
maps** (a table from a key to a verdict such as `goto <chain>`, used with `vmap`). kube-proxy keeps every
ClusterIP, protocol and port in one verdict map, `service-ips`, so the first packet of a connection finds its
Service's chain in one lookup however many Services there are; the same blog post calls it roughly O(1), a cost that
stays about the same.

Inside a
Service's chain, one rule picks the endpoint: `numgen random mod N` draws a number from 0 to N-1, and a map turns it
into a pod's address and port.

**A table of its own.** iptables has fixed tables and chains, such as nat and PREROUTING, shared by every program on
the node. nftables has none; each program is expected to make its own tables and ignore the others', so restarting
one firewall no longer flushes everyone's rules ([KEP-3866, "Tables"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#tables)).
That is why kube-proxy's rules sit in ip kube-proxy and ip6 kube-proxy, one per address family, and why, the
nftables blog post adds, there is no global lock for kube-proxy to contend with other programs for.

**k3s configuration drop-ins.** k3s reads `/etc/rancher/k3s/config.yaml` when it starts, one key per command-line
flag, and then every `*.yaml` file in `/etc/rancher/k3s/config.yaml.d/` in alphabetical order. A key with a `+` at
the end, such as `kube-proxy-arg+`, appends to the list instead of replacing it. So a one-line drop-in adds
`proxy-mode=nftables` to kube-proxy's flags and keeps the others. k3s runs kube-proxy inside its own process, so a
new flag takes effect only when k3s restarts on that node. Pods keep running across the restart: they belong to
containerd, the container runtime, which k3s starts again and finds them.

## Part 1 — A node in iptables mode

**Why.** Before you change anything, see what you are replacing. w2 is in iptables mode; read its rules for
Service `web`.

```show
title: A new connection to web through w2's iptables chains
text: Step through the chains a pod's first packet to web's ClusterIP passes on w2, in iptables mode.
simplifies: Only the NAT chains are drawn; the chain names are shortened. The addresses and probabilities are from one run.
tables:
  "w2's chains for web":
    columns: [chain, does]
    rows: [["KUBE-SERVICES", "match 10.43.145.142:80"], ["KUBE-SVC-CDGG…", "pick 1 of 5"], ["KUBE-SEP-…", "DNAT to the pod"]]
simulate:
  - caption: cli-w2 connects to 10.43.145.142:80. At prerouting the packet enters KUBE-SERVICES and is compared with one rule per Service port until web's matches.
    ports: {w2:eth1: {text: "KUBE-SERVICES", tone: info}}
  - caption: web's KUBE-SVC chain tries its five endpoints in turn, with probabilities 1/5, 1/4, 1/3, 1/2 and the rest, so each pod gets one fifth.
    ports: {w2:eth1: {text: "KUBE-SVC: 1 of 5", tone: info}}
  - caption: The chosen KUBE-SEP chain rewrites the destination to its pod, say 10.42.0.3 on cp, and conntrack remembers it for the rest of the connection.
    send: [{path: [w2, leaf2, spine1, leaf1, cp], label: "to 10.42.0.3:80", color: "#e8590c"}]
    ports: {w2:eth1: {text: "DNAT done", tone: ok}}
```

```bash on:w2
iptables-save -t nat | grep -E '^-A KUBE-(SERVICES|SVC|SEP)' | grep -E 'default/web|KUBE-SERVICES'
iptables-save | grep -c '^-A KUBE-'
iptables-save -t nat | grep -c '^:KUBE-SEP'
```

`iptables-save -t nat` prints the `nat` table as rules; `-A <chain>` starts each rule. The `grep -c` lines count
every kube-proxy rule (`-A KUBE-…`) in all tables, and the endpoint chains (lines starting `:KUBE-SEP`). From one
run:

```text
-A KUBE-SEP-4RBIER3DGTW7ICXD -s 10.42.2.4/32 -m comment --comment "default/web:http" -j KUBE-MARK-MASQ
-A KUBE-SEP-4RBIER3DGTW7ICXD -p tcp -m comment --comment "default/web:http" -m tcp -j DNAT --to-destination 10.42.2.4:80
...
-A KUBE-SERVICES -d 10.43.0.1/32 -p tcp -m comment --comment "default/kubernetes:https cluster IP" -m tcp --dport 443 -j KUBE-SVC-NPX46M4PTMTKRN6Y
-A KUBE-SERVICES -d 10.43.0.10/32 -p udp -m comment --comment "kube-system/kube-dns:dns cluster IP" -m udp --dport 53 -j KUBE-SVC-TCOU7JCQXEZGVUNU
-A KUBE-SERVICES -d 10.43.0.10/32 -p tcp -m comment --comment "kube-system/kube-dns:dns-tcp cluster IP" -m tcp --dport 53 -j KUBE-SVC-ERIFXISQEP7F7OF4
-A KUBE-SERVICES -d 10.43.0.10/32 -p tcp -m comment --comment "kube-system/kube-dns:metrics cluster IP" -m tcp --dport 9153 -j KUBE-SVC-JD5MR3NA4I4DYORP
-A KUBE-SERVICES -d 10.43.145.142/32 -p tcp -m comment --comment "default/web:http cluster IP" -m tcp --dport 80 -j KUBE-SVC-CDGGSHYLG3RE2FKL
-A KUBE-SERVICES -m comment --comment "kubernetes service nodeports; NOTE: this must be the last rule in this chain" -m addrtype --dst-type LOCAL -j KUBE-NODEPORTS
-A KUBE-SVC-CDGGSHYLG3RE2FKL ! -s 10.42.0.0/16 -d 10.43.145.142/32 -p tcp -m comment --comment "default/web:http cluster IP" -m tcp --dport 80 -j KUBE-MARK-MASQ
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.0.3:80" -m statistic --mode random --probability 0.20000000019 -j KUBE-SEP-KHNSQKPVDQB2LPD3
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.0.4:80" -m statistic --mode random --probability 0.25000000000 -j KUBE-SEP-5TE5A2WL6IRJGX2H
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.1.4:80" -m statistic --mode random --probability 0.33333333349 -j KUBE-SEP-LIBJP35GQCB3JG5U
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.1.5:80" -m statistic --mode random --probability 0.50000000000 -j KUBE-SEP-ZUYO7INZSZANAXIL
-A KUBE-SVC-CDGGSHYLG3RE2FKL -m comment --comment "default/web:http -> 10.42.2.4:80" -j KUBE-SEP-4RBIER3DGTW7ICXD
```

```text
108
9
```

### What happened

`KUBE-SERVICES` has one rule per Service port, five here, and a last rule for NodePorts. Web's rule matches
`10.43.145.142` port 80 and jumps to `KUBE-SVC-CDGGSHYLG3RE2FKL`.

That chain first marks traffic from outside the
pod range for masquerading (source NAT to the node's own address, so that replies come back through it), then tries its five ready endpoints in turn: the first with probability 1/5, the next
1/4 of what is left, then 1/3, 1/2, and the last takes the rest, so each pod gets one fifth. Each `KUBE-SEP` chain
does the DNAT to its pod.

The draining and the not-ready web pods have no rules at all. kube-proxy wrote 108 rules
and 9 endpoint chains on this node for a cluster with five Service ports.

## Part 2 — Switch w1 to nftables

**Why.** One node first: if anything goes wrong, two nodes still work as before.

**How.** On w1 you write the drop-in, restart k3s, and read what kube-proxy writes now.

```show
title: w1 restarts k3s with proxy-mode=nftables
text: Step through the switch on w1, while cp and w2 stay in iptables mode.
simplifies: The restart takes several seconds in the lab; here it is one step. The cluster's two other nodes don't change in this Part.
start:
  ports:
    cp:eth1: {text: "iptables", tone: info}
    w1:eth1: {text: "iptables", tone: info}
    w2:eth1: {text: "iptables", tone: info}
simulate:
  - caption: You write /etc/rancher/k3s/config.yaml.d/50-proxy-mode.yaml on w1. Nothing changes yet; k3s reads it only when it starts.
    ports: {w1:eth1: {text: "drop-in written", tone: warn}}
  - caption: You stop k3s on w1 and start it again. Its pods keep running in containerd. kube-proxy starts with --proxy-mode=nftables, removes its old iptables chains and writes the table ip kube-proxy.
    ports: {w1:eth1: {text: "nftables", tone: ok}}
  - caption: cli-w1 on w1 still reaches web, now through w1's nftables rules. cli-w2 on w2 goes through w2's iptables rules as before; the pods can't tell.
    send: [{path: [w1, leaf1, cp], label: "via nftables", color: "#e8590c"}, {path: [w2, leaf2, spine1, leaf1, w1], label: "via iptables", color: "#1971c2"}]
```

**Task 1.** Switch w1's kube-proxy to nftables mode.

```bash on:w1
cat >/etc/rancher/k3s/config.yaml.d/50-proxy-mode.yaml <<'Y'
kube-proxy-arg+: [proxy-mode=nftables]
Y
pkill -f '^k3s (server|agent)'
while pgrep -f '^k3s (server|agent)' >/dev/null; do sleep 1; done
bash /pyite-init.sh
```

| Piece | Does |
|---|---|
| `kube-proxy-arg+: [proxy-mode=nftables]` | appends `--proxy-mode=nftables` to the kube-proxy flags from `config.yaml` (`conntrack-max-per-core=0`) |
| `pkill -f '^k3s (server|agent)'` | stops the k3s process; `-f` matches its whole command line, `^` anchors it so nothing else matches |
| the `while pgrep` loop | waits until it has exited |
| `bash /pyite-init.sh` | the node's start script: it starts k3s again and returns once the node has registered |

Then read what k3s started kube-proxy with, and what it wrote:

```bash on:w1
grep -E 'Using (iptables|nftables) Proxier|Running kube-proxy' /var/log/k3s.log | tail -2
nft list tables
nft list table ip kube-proxy
iptables-save -t nat | grep -c '^-A KUBE-SVC'
```

From one run:

```text
time="2026-12-24T07:27:49Z" level=info msg="Running kube-proxy --cluster-cidr=10.42.0.0/16 --conntrack-max-per-core=0 --conntrack-tcp-timeout-close-wait=0s --conntrack-tcp-timeout-established=0s --healthz-bind-address=127.0.0.1 --hostname-override=w1 --kubeconfig=/var/lib/rancher/k3s/agent/kubeproxy.kubeconfig --proxy-mode=nftables"
I1224 07:27:49.605963    1877 server_linux.go:231] "Using nftables Proxier"
```

```text
table ip nat
table ip mangle
table ip filter
table ip6 mangle
table ip6 nat
table ip6 filter
table ip kube-proxy
table ip6 kube-proxy
```

The table, shortened to the parts this lab reads:

```text
table ip kube-proxy {
	comment "rules for kube-proxy"
	set cluster-ips {
		type ipv4_addr
		comment "Active ClusterIPs"
		elements = { 10.43.0.1, 10.43.0.10,
			     10.43.145.142 }
	}

	set nodeport-ips {
		type ipv4_addr
		comment "IPs that accept NodePort traffic"
		elements = { 192.168.1.11 }
	}

	map no-endpoint-services {
		type ipv4_addr . inet_proto . inet_service : verdict
		comment "vmap to drop or reject packets to services with no endpoints"
	}
	...
	map service-ips {
		type ipv4_addr . inet_proto . inet_service : verdict
		comment "ClusterIP, ExternalIP and LoadBalancer IP traffic"
		elements = { 10.43.0.10 . tcp . 53 : goto service-NWBZK7IH-kube-system/kube-dns/tcp/dns-tcp,
			     10.43.0.10 . udp . 53 : goto service-FY5PMXPG-kube-system/kube-dns/udp/dns,
			     10.43.145.142 . tcp . 80 : goto service-SUSTUHLJ-default/web/tcp/http,
			     10.43.0.1 . tcp . 443 : goto service-2QRHZV4L-default/kubernetes/tcp/https,
			     10.43.0.10 . tcp . 9153 : goto service-AS2KJYAD-kube-system/kube-dns/tcp/metrics }
	}
	...
	chain nat-prerouting {
		type nat hook prerouting priority dstnat; policy accept;
		jump services
	}

	chain nat-output {
		type nat hook output priority dstnat; policy accept;
		jump services
	}
	...
	chain services {
		ip daddr @cluster-ips ip saddr != 10.42.0.0/16 meta mark set meta mark | 0x00004000 comment "masquerade clusterIP traffic from outside cluster"
		ip daddr . meta l4proto . th dport vmap @service-ips
		ip daddr @nodeport-ips meta l4proto . th dport vmap @service-nodeports
	}
	...
	chain cluster-ips-check {
		ip daddr @cluster-ips reject comment "Reject traffic to invalid ports of ClusterIPs"
		ip daddr 10.43.0.0/16 drop comment "Drop traffic to unallocated ClusterIPs"
	}
	...
	chain service-SUSTUHLJ-default/web/tcp/http {
		meta l4proto tcp dnat ip to numgen random mod 5 map { 0 : 10.42.0.3 . 80, 1 : 10.42.0.4 . 80, 2 : 10.42.1.4 . 80, 3 : 10.42.1.5 . 80, 4 : 10.42.2.4 . 80 }
	}
	...
}
```

```text
0
```

### What happened

The log shows k3s running kube-proxy with `--proxy-mode=nftables` at the end of its flags, and kube-proxy saying
"Using nftables Proxier" (before, it said "Using iptables Proxier"). Two new tables appeared, `ip kube-proxy` and
`ip6 kube-proxy`, and the `nat` table has no `KUBE-SVC` rules left: on start in one mode, kube-proxy cleans up
what the other mode left behind.

Read the table from the hooks in. `nat-prerouting` (for packets from pods and from outside) and `nat-output` (for
the node's own) both jump to `services`. Its second rule is the whole Service lookup: the packet's destination
address, protocol and port, joined with `.` into one key, looked up in `service-ips`. `10.43.145.142 . tcp . 80`
finds `goto service-SUSTUHLJ-default/web/tcp/http`, and that chain's one rule picks one of five pods with `numgen
random mod 5`. There are no per-endpoint chains: the map holds the addresses. The first rule of `services` marks
traffic from outside the pod range for masquerading, as `KUBE-MARK-MASQ` did.

`cluster-ips-check` rejects a
ClusterIP on a port it doesn't serve, and drops traffic to any address in `10.43.0.0/16` that isn't a Service.

```quiz
question: "A pod on w1 connects to 10.43.145.142 port 80. What does nftables do to find web's rule?"
choices:
  - text: "One lookup of 10.43.145.142 . tcp . 80 in the verdict map service-ips, then goto web's chain"
    correct: true
    why: "The services chain matches the destination, protocol and port as one key in @service-ips."
  - text: "It walks one rule per Service until one matches, as KUBE-SERVICES does"
    why: "That is iptables mode; nftables mode keeps all Service ports in one map."
  - text: "It asks kube-proxy for the backend"
    why: "kube-proxy only writes rules; the kernel applies them to every packet without asking it."
```

## Part 3 — What grows with the Services

**Why.** The reason to switch is how each mode copes with many Services. You can see the difference without
measuring anything: count what each mode writes.

**How.** Add 30 Services that select web's pods, count on w1 (nftables) and on w2 (iptables), then remove them.
`kubectl expose deployment web --name=extra-$i --port=80` creates a Service named `extra-$i` with the Deployment's
selector.

```show
title: The first packet of a connection, in each mode
text: Step through how a node finds the rule for one Service among many, in iptables mode and in nftables mode.
simplifies: Only the lookup is drawn, not the DNAT that follows. The rule counts are from one run of this Part, with 35 Service ports.
scene:
  type: lanes
  from: "svc-fabric-nftables Part 3, k3s v1.37.4"
  lanes: [{ipt: "w2 iptables"}, {nft: "w1 nftables"}]
  slots: [{first: "first rule"}, {middle: "…"}, {match: "match"}]
simulate:
  - caption: In iptables mode the packet meets KUBE-SERVICES, 36 rules here, and compares itself with them in order.
    pins: {now: first}
    mark: {ipt.first: {text: "rule 1: no", tone: warn}, nft.first: {text: "one key", tone: info}}
  - caption: It keeps going until the rule for its ClusterIP and port, which may be near the end. In nftables mode there is nothing to walk; the key is looked up in service-ips.
    pins: {now: middle}
    mark: {ipt.middle: {text: "rules 2…n: no", tone: warn}, nft.middle: {text: "map lookup", tone: ok}}
  - caption: Both reach the Service's chain. Add 30 more Services and the iptables walk gets 30 rules longer; the nftables lookup stays one lookup.
    pins: {now: match}
    mark: {ipt.match: {text: "jump KUBE-SVC-…", tone: ok}, nft.match: {text: "goto service-…", tone: ok}}
```

Try it (this isn't checked):

```bash on:cp
for i in $(seq 1 30); do kubectl expose deployment web --name=extra-$i --port=80 >/dev/null; done; sleep 8
```

```bash on:w1
nft list map ip kube-proxy service-ips | grep -c 'goto service-'
```

```bash on:w2
iptables-save -t nat | grep -c '^-A KUBE-SERVICES'
iptables-save -t nat | grep -c '^-A KUBE-SVC'
iptables-save -t nat | grep -c '^-A KUBE-SEP'
```

From one run, w1 then w2:

```text
35
```

```text
36
194
318
```

Then remove them:

```bash on:cp
for i in $(seq 1 30); do kubectl delete service extra-$i >/dev/null; done
```

### What happened

35 Service ports became 35 elements of one map on w1. On w2 they became 36 `KUBE-SERVICES` rules that a new
connection walks in order, 194 rules in the Service chains and 318 in the endpoint chains: every Service has five
endpoints here, and each endpoint has its own chain of two rules.

The numbers say nothing about speed by
themselves, but they show why the iptables lookup grows with the cluster and the nftables one doesn't.

Updating the rules is the other half of the problem in large clusters, says the blog post on nftables mode. In
iptables mode kube-proxy originally rewrote every rule on every change. Since Kubernetes 1.26 it can skip most of the
unchanged ones, but each update it sends still grows with the number of Services. In nftables mode an update grows
only with what changed ([Winship, "NFTables mode for kube-proxy", 2025](https://kubernetes.io/blog/2025/02/28/nftables-kube-proxy/)).

## Part 4 — Switch cp and w2

**Why.** One mode across the cluster keeps it simple to read and to debug. And one thing changes on the way that is
worth knowing before users notice: which addresses accept NodePorts.

```show
title: cp and w2 follow w1
text: Step through switching the last two nodes, and the one thing that changes for NodePorts.
simplifies: The restarts are one step each. Addresses are the lab's.
start:
  ports:
    cp:eth1: {text: "iptables", tone: info}
    w1:eth1: {text: "nftables", tone: ok}
    w2:eth1: {text: "iptables", tone: info}
simulate:
  - caption: You add the drop-in on w2 and restart its k3s. kube-proxy there writes ip kube-proxy and removes its iptables Service chains.
    ports: {w2:eth1: {text: "nftables", tone: ok}}
  - caption: You do the same on cp. Its API server is away for a few seconds; the pods and the other nodes' rules carry on.
    ports: {cp:eth1: {text: "nftables", tone: ok}}
  - caption: NodePorts on w2 now answer only on 192.168.2.12, w2's primary address, not on its other addresses such as the management one.
    ports: {w2:eth1: {text: "NodePort: .2.12 only", tone: warn}}
```

**How.** Do on cp and w2 what you did on w1. When you restart cp, its application programming interface (API) server is gone for a few seconds;
`kubectl` commands fail until it's back.

**Task 2.** Switch cp and w2 to nftables mode, then confirm all three nodes from the cluster's own records.

```bash on:cp
for n in cp w1 w2; do printf '%s ' $n; kubectl get node $n -o jsonpath='{.metadata.annotations.k3s\.io/node-args}' | grep -o 'proxy-mode=[a-z]*'; done
```

k3s records the flags each node started with in the node's annotation `k3s.io/node-args`; `grep -o` prints only
the part that names the mode. From one run, after all three restarts:

```text
cp proxy-mode=nftables
w1 proxy-mode=nftables
w2 proxy-mode=nftables
```

On w2, read the sets that decide which destinations kube-proxy treats as Services, and what's left in iptables:

```bash on:w2
nft list set ip kube-proxy nodeport-ips
nft list set ip kube-proxy cluster-ips
iptables-save | grep -c '^-A KUBE-SVC'
iptables-save | grep -o '^:KUBE-[A-Z-]*' | sort -u
```

```text
table ip kube-proxy {
	set nodeport-ips {
		type ipv4_addr
		comment "IPs that accept NodePort traffic"
		elements = { 192.168.2.12 }
	}
}
table ip kube-proxy {
	set cluster-ips {
		type ipv4_addr
		comment "Active ClusterIPs"
		elements = { 10.43.0.1, 10.43.0.10,
			     10.43.145.142 }
	}
}
```

```text
0
:KUBE-FIREWALL
:KUBE-IPTABLES-HINT
:KUBE-KUBELET-CANARY
:KUBE-NWPLCY-COMMON
:KUBE-NWPLCY-DEFAULT
:KUBE-NWPLCY-TAIL
:KUBE-POD-FW-TUXZBSVT
:KUBE-POD-FW-XQVOFCYJNDOY
:KUBE-POD-FW-YNHJZNZRAWPOSFYF
:KUBE-ROUTER-FORWARD
:KUBE-ROUTER-INPUT
:KUBE-ROUTER-OUTPUT
```

### What happened

All three nodes run kube-proxy in nftables mode. On w2 there are no Service chains left in iptables. The `KUBE-`
chains that remain aren't kube-proxy's Services: the `KUBE-ROUTER`, `KUBE-NWPLCY` and `KUBE-POD-FW` chains belong
to k3s's embedded network policy controller, and the others to the kubelet.

`nodeport-ips` holds one address, `192.168.2.12`, w2's address on the cluster network. In nftables mode kube-proxy's
default for `--nodeport-addresses` is `primary`: NodePorts answer only on the node's primary address (k3s's
`node-ip`), not on every address the node has, such as its management address on eth0 or, by default, `127.0.0.1`. In iptables
mode they answer on all of them. A user or a monitoring check that reached a NodePort by another address of the node
stops working after the switch; the fix is to use the primary address, or to list the addresses in
`--nodeport-addresses`.

**Why the modes differ here.** The difference is deliberate. The nftables proposal describes iptables mode's
NodePorts on every local address as ranging from "intended-but-unexpected" (reachable from the management network)
to "clearly-just-wrong" (reachable on load-balancer addresses), and localhost NodePorts as needing a kernel setting
that opened a security hole, CVE-2020-8558 ([KEP-3866, "NodePort Addresses" and "Localhost NodePorts"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy#nodeport-addresses)).
iptables mode can't drop these defaults without breaking clusters that rely on them. A new mode that clusters
choose to switch to could, which is the chance the blog post says the project took.

```quiz
question: "After the switch, a health check on w2 that called http://127.0.0.1:30080/ fails. Why?"
choices:
  - text: "nftables mode accepts NodePorts only on the addresses in nodeport-ips, by default the node's primary address, and not on localhost"
    correct: true
    why: "The Kubernetes documentation lists this as a difference from iptables mode; use 192.168.2.12 or set --nodeport-addresses."
  - text: "The NodePort Service was deleted by the restart"
    why: "Services live in the API; a node restart changes only that node's rules."
  - text: "nftables mode doesn't support NodePorts"
    why: "It does, through the service-nodeports map, on the nodeport-ips addresses."
```

## Summary

- kube-proxy's mode decides only which kernel interface it writes to. Services, slices and pods stay as they are, so you can switch one node at a time.
- You switched each node with a one-line k3s configuration drop-in and a restart, and proved it from the log, the new table and the node's recorded flags.
- In iptables mode a new connection walks one rule per Service port, then a chain that picks an endpoint by probability, then that endpoint's own chain, which does the DNAT.
- In nftables mode one lookup in a verdict map finds the Service's chain, and one rule there picks a pod with a random number.
- With 30 more Services, the iptables list grew by 30 rules plus chains for every endpoint. The nftables map grew by 30 elements, and the lookup stayed one lookup.
- In nftables mode NodePorts answer by default only on the node's primary address, not on its other addresses or on localhost. Check who relies on those before you switch.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Proxy mode | The setting that picks which kernel interface kube-proxy writes its rules to | Concepts for this lab |
| Service chain | The chain that picks one of a Service's endpoints, in either mode | Part 1 — A node in iptables mode |
| Endpoint chain | In iptables mode, the chain that rewrites the destination to one pod | Part 1 — A node in iptables mode |
| Set | A collection of values that an nftables rule can match against | Concepts for this lab |
| Verdict map | An nftables table from a key to a verdict, such as going to a chain | Concepts for this lab |
| Masquerading | Source NAT to the node's own address, so that replies come back through it | Part 1 — A node in iptables mode |
| Drop-in | An extra configuration file that k3s reads after its main one at start | Concepts for this lab |
| Primary address | The one node address on which nftables mode answers NodePorts by default | Part 4 — Switch cp and w2 |

## Verify

```console
labctl check svc-fabric-nftables
```

## Security lens

- kube-proxy's table is plain nftables: anyone root on the node can change it, and so can other software there. Watch
  for it: `nft list ruleset` shows every table, and a table you didn't expect (or a rule in `ip kube-proxy` that
  kube-proxy didn't write, which it overwrites on its next sync) means something else is at work.
- `cluster-ips-check` drops traffic to unallocated addresses in the Service range and rejects unused ports of a
  ClusterIP. Scanning the Service range from a pod gets nothing back from addresses that aren't Services.
- The NodePort change is a security change too: fewer addresses listen. Check, before the switch, that nothing
  relied on reaching NodePorts by localhost or by a management address; after it, that monitoring uses the primary
  address.

## Further consideration

1. You switched one node at a time. What would you check on each node before moving to the next, and what tells
   you a node is safe to roll back?
2. kube-proxy writes `ip kube-proxy` and `ip6 kube-proxy`, while a host firewall might use `inet` tables. When a
   packet meets both, which decides, and how would you find out on a real node?

## Reference

- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): the proxy modes, nftables mode and its kernel requirement (5.13), the default mode still iptables in 1.38, the default `--nodeport-addresses primary` and no NodePorts on localhost in nftables mode by default (Concepts, Part 4)
- Dan Winship (Red Hat), [NFTables mode for kube-proxy](https://kubernetes.io/blog/2025/02/28/nftables-kube-proxy/), Kubernetes blog, February 28, 2025: why iptables mode slows down with many Services, O(n) against roughly O(1) with a verdict map, every rule rewritten on every update at first, most unchanged ones skipped since 1.26, updates in nftables mode sized by what changed (Concepts, Part 3); no global lock contention with private tables (Concepts); nftables mode opt-in as the chance to fix old defaults, NodePorts only on the default IPs (Part 4)
- [KernelNewbies: Linux 3.13](https://kernelnewbies.org/Linux_3.13), "nftables, the successor of iptables": released 19 January 2014; iptables' limits, the BPF-inspired virtual machine, better incremental rule updates (Concepts, Introduction)
- [KEP-3866: Add an nftables-based kube-proxy backend](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3866-nftables-proxy): "Implementation History" (initial proposal 2023-02-01, Introduction), "Tables" (each user its own tables, one ip and one ip6 table), "NodePort Addresses" and "Localhost NodePorts" (the iptables defaults, CVE-2020-8558), "The iptables mode of kube-proxy has grown crufty" (bad defaults kept for backward compatibility) (Concepts, Part 4)
- [Kubernetes v1.33 release blog](https://kubernetes.io/blog/2025/04/23/kubernetes-v1-33-release/): nftables mode for kube-proxy graduates to stable (Concepts)
- [K3s: Configuration options](https://docs.k3s.io/installation/configuration): `config.yaml`, drop-ins in `config.yaml.d` in alphabetical order, the `+` suffix that appends (Concepts, Task 1)
- [K3s: server and agent flags](https://docs.k3s.io/cli/server): `--kube-proxy-arg` (Task 1)
- [K3s: Networking services](https://docs.k3s.io/networking/networking-services): the embedded network policy controller, built on kube-router (Part 4)
- [nftables wiki: Sets](https://wiki.nftables.org/wiki-nftables/index.php/Sets) and [Verdict maps](https://wiki.nftables.org/wiki-nftables/index.php/Verdict_Maps_(vmaps)): `@set`, `vmap` (Concepts, Part 2)
- [nft(8) manual page](https://www.netfilter.org/projects/nftables/manpage.html): sets and maps, concatenations joined with `.`, the `numgen` expression, `dnat ... map` (Concepts, Part 2)
