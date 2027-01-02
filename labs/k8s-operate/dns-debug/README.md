# Cluster DNS and pod debugging

## Introduction

**Where this lab starts.** `k8sops-reading-method`, the first lesson of this module, puts one question before all others: does the name resolve? Nothing else can happen until a name is an address. This lab is that question in depth, on a cluster you run.

**The problem it solves.** Inside a cluster, names change all the time. Pods come and go, and Services get their addresses from the cluster itself. So every pod needs a Domain Name System (DNS) server that knows the cluster's own names and still resolves every other name, quickly and without flooding the servers behind it. When something goes wrong, the pod you need to look inside often has no shell and no tools at all.

**Where it came from.** The cluster's DNS server today is CoreDNS. Miek Gieben started the project in March 2016, while he was a site reliability engineer at Google, and the community aimed for a general DNS server that could answer from many back ends, etcd, Consul and Kubernetes among them ([Cloud Native Computing Foundation (CNCF), 2019](https://www.cncf.io/announcements/2019/01/24/coredns-graduation/)).

**What it replaced.** CoreDNS replaced a pod of three containers, called kube-dns: one watched the Kubernetes application programming interface (API), one (dnsmasq) cached answers and served stub domains, and one reported health and metrics. The seams showed. Security holes in dnsmasq forced a security release of Kubernetes itself, and because stub domains lived in one container and Services that point at external names in another, the two features couldn't be used together ([Kubernetes blog, 2018](https://kubernetes.io/blog/2018/07/10/coredns-ga-for-kubernetes-cluster-dns/)). In CoreDNS both are plugins in one process.

**Where it's used today.** The Kubernetes documentation shows the Corefile that Kubernetes installs with CoreDNS by default ([Kubernetes: Customizing DNS Service](https://kubernetes.io/docs/tasks/administer-cluster/dns-custom-nameservers/)), and k3s, the distribution in this lab, ships CoreDNS too ([k3s: manifests/coredns.yaml](https://github.com/k3s-io/k3s/blob/master/manifests/coredns.yaml)).

**Where this lab fits.** This is the fourth lesson of the packet walk and troubleshooting module. You read the cluster's DNS configuration, add a company zone, count what the search list costs a name outside the cluster, put a DNS cache on every node, and look inside a pod and a node that have no tools. `k8sops-reading-beyond` comes next, beyond one cluster.

## Before you start

- `k8sops-reading-method`: question 1 of the triage method, "does the name resolve?", and why it comes first. This lab is that question in depth, on a cluster you operate.
- `platform-kubernetes-services`: a pod's search list, `ndots:5` and the `kube-dns` Service. This lab starts from there.
- `k8sops-incident` (optional): one ticket worked across every layer of two clusters. Here you go deep on one layer, name resolution.

## Scenario

You run the platform for a small k3s cluster: a server `cp` and an agent `w1`, k3s's defaults (flannel's Virtual Extensible LAN (VXLAN) overlay, kube-proxy, CoreDNS). Every node resolves names outside the cluster through the resolver `dns` at `192.168.1.53`, which stands in for the internet's Domain Name System (DNS) here. The company's own zone, `corp.example`, is known only to its own DNS server, `corp`, at `192.168.1.54`.

Three requests from the application teams are waiting:

> **From the platform team's backlog:** "Last week we added corp.example to the cluster's DNS, but pods still can't resolve `intranet.corp.example`."
>
> **From the shop team:** "Our report job looks up `api.example.net` every ten seconds. The DNS team says our pods send them more queries than any other team. Why, and can we stop it?"
>
> **From the network team:** "Put a DNS cache on every node, as the Kubernetes documentation recommends for busy clusters, without breaking corp.example."

And one note from the shop team about their web pod: "It has no shell. How do we look inside it when something is wrong?" You'll answer that too, with the tools Kubernetes gives you for pods and nodes you can't log into.

Every Internet Protocol (IP) address below is fixed by the lab; pod addresses come from each node's range.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `leaf1` | FRR router, the server Local Area Network (LAN) | `br0` `192.168.1.1/24` over `eth1` cp, `eth2` w1, `eth3` reg, `eth4` dns, `eth5` corp | a switch with an address; no routing protocol |
| `cp` | k3s server | `eth1` `192.168.1.10/24` | pods `10.42.0.0/24`; `kubectl`; the report job runs here |
| `w1` | k3s agent | `eth1` `192.168.1.11/24` | pods `10.42.1.0/24`; the web pod runs here |
| `reg` | lab registry | `eth1` `192.168.1.5/24` | NodeLocal DNSCache's image, the echo server, PYITE's toolbox image |
| `dns` | the nodes' resolver (Unbound) | `eth1` `192.168.1.53/24` | answers `www.example.net` and `api.example.net`; logs every query to `/var/log/unbound.log` |
| `corp` | DNS server for `corp.example` (Unbound) | `eth1` `192.168.1.54/24` | answers `intranet.corp.example` and `wiki.corp.example`; logs every query |

Services use k3s's default range `10.43.0.0/16`; the cluster's DNS Service, `kube-dns`, is `10.43.0.10`. Your answers for Parts 5 and 6 go to `/root/answers/debug` on cp and on w1, one `key=value` line each.

## Concepts for this lab

### How a pod's lookup reaches an answer

A pod's `/etc/resolv.conf` is written by the kubelet. With the default `dnsPolicy: ClusterFirst` it names the `kube-dns` Service as the only name server, a search list of three domains (`<namespace>.svc.cluster.local`, `svc.cluster.local`, `cluster.local`) and `options ndots:5`. The application's resolver library reads that file and decides which names to ask for, in which order. CoreDNS, behind the Service, answers names in `cluster.local` from the Kubernetes application programming interface (API) and hands every other name to whatever its configuration says, here the node's resolver.

This split of the work has a consequence that explains most of this lab. The pod knows only a server and a list of endings; it doesn't know which names belong to the cluster. CoreDNS knows that, but it sees one question at a time and not the name the application first asked for.

So the guessing is done by the side that knows least, one query per guess, and every place you can improve it (the application's name, the pod's options, a cache nearby, a smarter server) moves either the knowledge or the queries closer to the other.

```mermaid
flowchart LR
  A["application<br/>getaddrinfo()"] --> B["resolver library<br/>reads /etc/resolv.conf"]
  B -->|"UDP 53 to 10.43.0.10"| C["kube-dns Service<br/>(kube-proxy DNAT)"]
  C --> D["CoreDNS pod<br/>reads its Corefile"]
  D -->|"cluster.local"| E["Kubernetes API<br/>Services, pods"]
  D -->|"anything else"| F["the node's resolver<br/>dns 192.168.1.53"]
```

### The Corefile: a chain of plugins per zone

CoreDNS's configuration, the **Corefile**, is a list of **server blocks**. Each starts with the zones it serves and a port (`.:53` is every name on port 53) and lists **plugins**; a query goes to the block with the longest matching zone and then through its plugins in CoreDNS's fixed order, until one answers.

The ones you meet here: `kubernetes` (answers from the API), `hosts` (answers from a file), `forward` (sends the query on to other servers), `cache` (keeps answers for a time), `log` (writes one line per query), `reload` (reads the Corefile again when it changes) and `import` (pulls in more configuration from files).

The chain of plugins is what CoreDNS is, not only how you configure it. Its manual says that almost all functionality is outsourced to plugins: some answer, and some, such as the cache and the log, only add something on the way past. That is why one line can switch on a query log, and also why a missing line is silent.

The Service in front of CoreDNS is still named kube-dns, after the DNS server that CoreDNS replaced, which is why you still type that name here ([Kubernetes: Customizing DNS Service](https://kubernetes.io/docs/tasks/administer-cluster/dns-custom-nameservers/)).

### Who can answer a name

A name can be answered from several places, and a wrong or missing answer can come from any of them: the pod's own `/etc/hosts`, the resolver library's choices (search list and `ndots`), a cache on the node, CoreDNS's server blocks, and the servers CoreDNS forwards to. A query log or a capture at each place tells you which one answered.

### Pods with nothing inside

Many production images hold only the application: no shell, no `nslookup`, no `tcpdump` (often called **distroless**). An **ephemeral container** is a container you add to a running pod for debugging. It shares the pod's network namespace, so its tools see the pod's interfaces, sockets and traffic, and with `--target` it also joins one container's process namespace. For a node you can't log into, `kubectl debug node/<name>` starts a pod on that node in the host's namespaces, with the node's root file system at `/host`.

Images are built this way for reasons that have nothing to do with debugging: a smaller image is quicker to ship, a vulnerability scanner has less to report, and there is less in it whose origin you must account for ([distroless project](https://github.com/GoogleContainerTools/distroless)). The loss is felt by whoever is called at night, who often didn't build the image.

The Kubernetes Enhancement Proposal (KEP), the project's design document, for ephemeral containers, begun in 2019 and stable in version 1.25, starts from that situation: an image with no system tools makes a running container hard to troubleshoot, so let the operator run another container in the pod instead ([KEP-277](https://github.com/kubernetes/enhancements/tree/master/keps/sig-node/277-ephemeral-containers)).

## Part 1 — Read the Corefile, and turn on a query log

**Why.** Every answer the cluster gives comes from CoreDNS's configuration. Before you change anything, read what it does with a name, and make it tell you which names it is asked: a log of queries turns guessing into counting.

**How.** On cp, `kubectl -n kube-system get configmap coredns -o jsonpath='{.data.Corefile}'` prints k3s's Corefile (`-o jsonpath=…` prints one field of the object). Read it block by block: `kubernetes cluster.local …` answers cluster names, `hosts /etc/coredns/NodeHosts` answers the nodes' own names, `forward . /etc/resolv.conf` sends everything else to the name servers in the CoreDNS pod's `/etc/resolv.conf` (the node's, given by k3s's `--resolv-conf`), and `cache 30` keeps answers for up to 30 seconds.

The two `import` lines are k3s's hook for your own configuration: keys of the ConfigMap `coredns-custom` whose names end in `.override` are pulled into the main block, and keys ending in `.server` become server blocks of their own (k3s's documentation). `kubectl -n kube-system get configmap coredns-custom -o yaml` shows what is there today.

```text
# File managed by k3s. DO NOT EDIT.
# See: https://docs.k3s.io/advanced#coredns-custom-configuration-imports
.:53 {
    errors
    health
    ready
    kubernetes cluster.local in-addr.arpa ip6.arpa {
      pods insecure
      fallthrough in-addr.arpa ip6.arpa
    }
    hosts /etc/coredns/NodeHosts {
      ttl 60
      reload 15s
      fallthrough
    }
    prometheus :9153
    cache 30
    loop
    reload
    loadbalance
    import /etc/coredns/custom/*.override
    forward . /etc/resolv.conf
}
import /etc/coredns/custom/*.server
```

```show
title: One query through k3s's Corefile
text: Step through how CoreDNS's main server block handles a query for a name outside the cluster.
simplifies: One A query; the health, ready, prometheus, loop and loadbalance plugins are left out.
stage:
  nodes:
    pod: {at: [40, 140], kind: host, label: "report pod"}
    core: {at: [320, 140], kind: server, label: "CoreDNS .:53"}
    up: {at: [600, 140], kind: server, label: "dns 192.168.1.53"}
  links: [pod-core, core-up]
simulate:
  - caption: "The query for api.example.net arrives at the .:53 block, the only block whose zone matches. The kubernetes plugin owns only cluster.local and the reverse zones, so it passes."
    send: [{from: pod, to: core, label: "A? api.example.net."}]
    ports: {pod:core: {text: "kubernetes: not mine", tone: muted}}
  - caption: "hosts has no line for the name and falls through; cache has no answer yet, so the query goes on to forward."
    ports: {pod:core: {text: "cache miss", tone: info}}
  - caption: "forward sends it to the name server in the CoreDNS pod's /etc/resolv.conf, which k3s took from the node."
    send: [{from: core, to: up, label: "A? api.example.net."}, {from: up, to: core, label: "203.0.113.81"}]
  - caption: "On the way back, cache keeps the answer for up to 30 seconds, and the pod gets it. The next query for the same name within that time never leaves CoreDNS."
    send: [{from: core, to: pod, label: "203.0.113.81"}]
    ports: {core:up: {text: "cached", tone: ok}}
```

**Predict.** If you put the word `log` in a key `log.override` of `coredns-custom`, which block does it end up in, and which queries will it log?

**Task 1.** Make CoreDNS log every query it answers: add a key `log.override` with the single line `log` to the ConfigMap `coredns-custom` in `kube-system`, keeping the key that is already there, then restart CoreDNS so it reads it now: `kubectl -n kube-system rollout restart deploy/coredns`. For example, `kubectl -n kube-system edit configmap coredns-custom` opens the ConfigMap in an editor; add under `data:` the line `log.override: log`.

```quiz
question: "A key named corp.conf in coredns-custom holds a complete server block. What does k3s's CoreDNS do with it?"
choices:
  - text: "Nothing: only keys ending in .override or .server are imported; the file is mounted but never read"
    correct: true
    why: "The Corefile imports /etc/coredns/custom/*.override and *.server; any other name is just a file in that folder."
  - text: "Adds it as a server block, since it looks like one"
    why: "CoreDNS reads only what the import globs match; it never looks inside other files."
  - text: "Refuses to start until the key is renamed"
    why: "An unmatched file is never parsed, so it can't make CoreDNS fail."
```

**Observe.** `kubectl -n kube-system logs deploy/coredns --since=1m` now shows one line per query, each with the client's address and port, the query type and name, the protocol, the response code and the time it took, for example from one run:

```text
[INFO] 10.42.0.2:58016 - 39698 "AAAA IN api.example.net.shop.svc.cluster.local. udp 56 false 512" NXDOMAIN qr,aa,rd 149 0.000257399s
[INFO] 10.42.0.2:56321 - 28978 "AAAA IN api.example.net.svc.cluster.local. udp 51 false 512" NXDOMAIN qr,aa,rd 144 0.000289798s
[INFO] 10.42.0.2:46702 - 48930 "AAAA IN api.example.net.cluster.local. udp 47 false 512" NXDOMAIN qr,aa,rd 140 0.000193099s
[INFO] 10.42.0.2:33753 - 61782 "AAAA IN api.example.net. udp 33 false 512" NOERROR qr,aa,rd,ra 33 0.000626896s
[INFO] 10.42.0.2:60431 - 21514 "A IN api.example.net.shop.svc.cluster.local. udp 56 false 512" NXDOMAIN qr,aa,rd 149 0.000236798s
[INFO] 10.42.0.2:58242 - 63366 "A IN api.example.net.svc.cluster.local. udp 51 false 512" NXDOMAIN qr,aa,rd 144 0.000193498s
[INFO] 10.42.0.2:51193 - 8482 "A IN api.example.net.cluster.local. udp 47 false 512" NXDOMAIN qr,aa,rd 140 0.000186498s
[INFO] 10.42.0.2:39304 - 64904 "A IN api.example.net. udp 33 false 512" NOERROR qr,aa,rd,ra 64 0.000130399s
```

**Explain what happened.** The `log.override` key landed inside the main `.:53` block through its `import` line, so every query that block handles is now written out. The restart made CoreDNS read the ConfigMap at once; the `reload` plugin would also have noticed the change, but only after the kubelet had updated the mounted files and the next 30-second check.

What the log costs is worth a thought before you leave it on. Every query becomes a line written by the same process that answers it, and Part 3 shows how many queries one lookup can be. On a busy cluster, that is a lot of writing for a server every application waits on, and a lot of text to store.

Treat it as an instrument you switch on for a question and off again after it. For the everyday view, the metrics that the prometheus plugin already exports count queries and responses by zone, type and response code without keeping the names ([CoreDNS: prometheus plugin](https://github.com/coredns/coredns/blob/master/plugin/metrics/README.md)).

<details class="deeper"><summary>Going deeper: autopath, and why k3s leaves it out</summary>

The `autopath @kubernetes` plugin moves the search list from the pod to the server: when CoreDNS gets the first search-list name (`api.example.net.shop.svc.cluster.local`), it tries the rest of the pod's search list itself and returns the first answer that isn't NXDOMAIN, with a canonical name (CNAME) record from the name asked to the name answered. One round trip instead of several.

The price: CoreDNS must know each client's namespace, so the `kubernetes` plugin must run with `pods verified` and watch every pod, and an address reused by a pod in another namespace before CoreDNS hears of it can get a wrong answer (CoreDNS's autopath documentation). k3s's Corefile uses `pods insecure` and no autopath, and you can't change the `kubernetes` block from `coredns-custom`, so in this lab the cost stays on the client side, where Part 3 measures it.

</details>

## Part 2 — A stub domain for the company's zone

**Why.** Some names are known only to one server: a company's internal zone, a partner's private zone. A **stub domain** tells CoreDNS to send the queries for one zone to that server, and everything else as before. Done wrong, it fails quietly: the zone's names go to the default resolver, which has never heard of them.

**How.** On cp, ask the way a pod asks: `kubectl -n shop exec deploy/report -- getent hosts intranet.corp.example` (`getent hosts` resolves a name with the system resolver, as an application does). Then ask each server directly, from cp: `dig @192.168.1.54 intranet.corp.example +short` asks corp, and `dig @192.168.1.53 intranet.corp.example` asks the default resolver (`@` names the server, `+short` prints only the answer). Read `coredns-custom` again: which key holds the `corp.example:53` block, and does the Corefile import a key of that name? On corp, `tail /var/log/unbound.log` shows whether any query has reached it.

```text
apiVersion: v1
data:
  corp.conf: |
    corp.example:53 {
        errors
        cache 30
        forward . 192.168.1.54
    }
…
  name: coredns-custom
  namespace: kube-system
```

```show
title: Where a query for corp.example goes
text: Step through a lookup of intranet.corp.example, first with no server block for the zone, then with one.
simplifies: The search-list names before the absolute one, AAAA queries and caching are left out.
stage:
  nodes:
    pod: {at: [40, 140], kind: host, label: "report pod"}
    core: {at: [320, 140], kind: server, label: "CoreDNS"}
    dns: {at: [600, 40], kind: server, label: "dns .53"}
    corp: {at: [600, 240], kind: server, label: "corp .54"}
  links: [pod-core, core-dns, core-corp]
simulate:
  - caption: "With no server block for corp.example, the query matches only .:53, and forward sends it to the node's resolver."
    send: [{from: pod, to: core, label: "A? intranet.corp.example."}, {from: core, to: dns, label: "A? intranet.corp.example."}]
  - caption: "That resolver has never heard of the zone and says the name doesn't exist. CoreDNS passes the NXDOMAIN on, and it looks like a typo in the name."
    send: [{from: dns, to: core, label: NXDOMAIN}, {from: core, to: pod, label: NXDOMAIN}]
    ports: {core:dns: {text: "wrong server", tone: bad}}
  - caption: "With a server block corp.example:53 whose forward names corp, the query matches that block, the longer zone, and goes to corp only."
    send: [{from: pod, to: core, label: "A? intranet.corp.example."}, {from: core, to: corp, label: "A? intranet.corp.example."}]
  - caption: "corp answers from its zone. Every other name still goes through .:53 to the default resolver."
    send: [{from: corp, to: core, label: "10.20.0.80"}, {from: core, to: pod, label: "10.20.0.80"}]
    ports: {core:corp: {text: "stub domain", tone: ok}}
```

**Predict.** After your fix, which of the two Unbound logs will show the query for `intranet.corp.example`, and which will show `api.example.net`?

**Task 2.** Make pods resolve `intranet.corp.example` to `10.20.0.80` through the platform team's server block: put the `corp.example:53` block under a key name that k3s imports as a server block (for example `corp.server`), remove the key that is never read, keep your `log.override`, and restart CoreDNS.

```quiz
question: "Why does CoreDNS pick the corp.example:53 block for intranet.corp.example, even though .:53 matches every name?"
choices:
  - text: "A query goes to the server block with the longest zone that matches its name"
    correct: true
    why: "corp.example is a longer, more specific match than the root zone, so its block wins."
  - text: "Blocks are tried in the order they appear in the Corefile"
    why: "The order in the file doesn't decide; the zone match does."
  - text: "Both blocks answer and the client takes the first reply"
    why: "Each query is handled by exactly one server block."
```

**Observe.** `getent hosts intranet.corp.example` in the report pod prints `10.20.0.80`, corp's `/var/log/unbound.log` shows the query arriving from cp's or w1's address (the CoreDNS pod's traffic leaves its node masqueraded, with the node's address as its source), and dns's log no longer sees the name.

```text
[1798246135] unbound[57:0] info: 192.168.1.11 intranet.corp.example. AAAA IN
[1798246219] unbound[57:0] info: 192.168.1.11 intranet.corp.example. AAAA IN
[1798246219] unbound[57:0] info: 192.168.1.11 intranet.corp.example. A IN
```

**Explain what happened.** The platform team's block was correct; only its key name was wrong, so k3s mounted it as a file that no `import` line matched, and CoreDNS never read it. Renamed to `.server`, it became a server block of its own, and the longest-zone rule sent the zone's queries to corp.

The lesson goes beyond k3s. CoreDNS never opens a file that no import line names, so nothing reports the mistake: the ConfigMap is valid, the mount works, CoreDNS is healthy, and the only sign is an answer from the wrong place. When a change to a configuration seems to have no effect, first prove that the program read it, and only then look for what is wrong in it. Here the cheapest proof is the second server's log. If the query never arrives there, the block isn't in use, however right it looks.

## Part 3 — What ndots:5 costs a name outside the cluster

**Why.** The search list is a convenience for Service names: `pricing` or `pricing.other` resolve without typing `.svc.cluster.local`. But the resolver can't tell a short Service name from an external one, and with `ndots:5` almost every external name is tried with each search domain first. Each try is a query that CoreDNS answers with NXDOMAIN, and an application that wants both address families pays twice: once for the IPv6 address (AAAA) and once for the IPv4 address (A).

Search lists are older than Kubernetes. The advice from 1993, in a Request for Comments (RFC), was to keep them to names you administer yourself, and to try a name that already contains a dot as written first ([RFC 1535](https://www.rfc-editor.org/rfc/rfc1535.html)). That is still the common default: one dot is enough. Kubernetes keeps the first half of the advice, since every domain it adds is the cluster's own, and gives up the second half on purpose, because its Service names contain dots too.

<details class="deeper"><summary>Going deeper: the trouble with search lists, in 1993</summary>

In October 1993 Ehud Gavron described how the resolvers of the day appended ever shorter parts of a host's own domain to a name. Somebody had registered a domain under .com whose name was edu, and every .com host that looked up a university could find itself asking that domain first ([RFC 1535](https://www.rfc-editor.org/rfc/rfc1535.html)).

</details>

**How.** In the report pod, `kubectl -n shop exec deploy/report -- cat /etc/resolv.conf` shows its search list and options. The pod runs Alpine Linux, whose musl C library tries a name with fewer dots than `ndots` with each search domain first and then as written, and a name with `ndots` or more dots only as written (musl's documentation).

Count what one lookup costs: on cp, `kubectl -n kube-system logs deploy/coredns --since=15s | grep api.example.net` lists the queries of the report job's last lookup (it runs every 10 seconds). A capture shows the same on the wire: `tcpdump -nni any -c 16 udp port 53 and host <report pod address>` on cp (`-i any` captures on every interface of the node; `-c 16` stops after 16 packets).

```text
search shop.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.43.0.10
options ndots:5
```

```text
00:37:35.203669 veth16332b75 P   IP 10.42.0.2.58332 > 10.43.0.10.53: 204+ AAAA? api.example.net.shop.svc.cluster.local. (56)
00:37:35.203669 cni0  In  IP 10.42.0.2.58332 > 10.42.1.2.53: 204+ AAAA? api.example.net.shop.svc.cluster.local. (56)
00:37:35.203718 flannel.1 Out IP 10.42.0.2.58332 > 10.42.1.2.53: 204+ AAAA? api.example.net.shop.svc.cluster.local. (56)
00:37:35.204308 flannel.1 In  IP 10.42.1.2.53 > 10.42.0.2.58332: 204 NXDomain*- 0/1/0 (149)
00:37:35.204340 cni0  Out IP 10.43.0.10.53 > 10.42.0.2.58332: 204 NXDomain*- 0/1/0 (149)
00:37:35.204343 veth16332b75 Out IP 10.43.0.10.53 > 10.42.0.2.58332: 204 NXDomain*- 0/1/0 (149)
00:37:35.204517 veth16332b75 P   IP 10.42.0.2.45567 > 10.43.0.10.53: 23944+ AAAA? api.example.net.svc.cluster.local. (51)
00:37:35.204517 cni0  In  IP 10.42.0.2.45567 > 10.42.1.2.53: 23944+ AAAA? api.example.net.svc.cluster.local. (51)
00:37:35.204540 flannel.1 Out IP 10.42.0.2.45567 > 10.42.1.2.53: 23944+ AAAA? api.example.net.svc.cluster.local. (51)
00:37:35.205079 flannel.1 In  IP 10.42.1.2.53 > 10.42.0.2.45567: 23944 NXDomain*- 0/1/0 (144)
00:37:35.205104 cni0  Out IP 10.43.0.10.53 > 10.42.0.2.45567: 23944 NXDomain*- 0/1/0 (144)
00:37:35.205107 veth16332b75 Out IP 10.43.0.10.53 > 10.42.0.2.45567: 23944 NXDomain*- 0/1/0 (144)
00:37:35.205201 veth16332b75 P   IP 10.42.0.2.41689 > 10.43.0.10.53: 55389+ AAAA? api.example.net.cluster.local. (47)
00:37:35.205201 cni0  In  IP 10.42.0.2.41689 > 10.42.1.2.53: 55389+ AAAA? api.example.net.cluster.local. (47)
00:37:35.205223 flannel.1 Out IP 10.42.0.2.41689 > 10.42.1.2.53: 55389+ AAAA? api.example.net.cluster.local. (47)
00:37:35.205628 flannel.1 In  IP 10.42.1.2.53 > 10.42.0.2.41689: 55389 NXDomain*- 0/1/0 (140)
```

Each query shows up three times, once per interface it crosses on cp: the pod's veth, the bridge `cni0` (already translated from `10.43.0.10` to the CoreDNS pod's address) and `flannel.1`, because in this run CoreDNS ran on w1. Sixteen packets cover only the first three AAAA tries; the CoreDNS log in Part 1 shows all eight queries of one lookup.

```show
title: One lookup of api.example.net with ndots:5
text: Step through the queries the report pod's resolver sends for one name with two dots.
simplifies: The A and AAAA queries of each name are drawn as one exchange; the report job's getent asks the whole list for AAAA first, then again for A.
stage:
  nodes:
    pod: {at: [40, 140], kind: host, label: "report pod"}
    core: {at: [600, 140], kind: server, label: "CoreDNS"}
  links: [pod-core]
tables:
  "queries for one lookup":
    columns: [name tried, answer]
    rows: []
simulate:
  - caption: "api.example.net has 2 dots, fewer than 5, so musl tries the first search domain: the pod's own namespace."
    send: [{from: pod, to: core, label: "api.example.net.shop.svc…"}, {from: core, to: pod, label: NXDOMAIN}]
    tables: {"queries for one lookup": {set: [["api.example.net.shop.svc.cluster.local", "NXDOMAIN (A and AAAA)"]]}}
  - caption: "Then the second and third search domains, each answered NXDOMAIN by the kubernetes plugin."
    send: [{from: pod, to: core, label: "….svc.cluster.local"}, {from: pod, to: core, label: "….cluster.local"}]
    tables: {"queries for one lookup": {set: [["api.example.net.svc.cluster.local", "NXDOMAIN (A and AAAA)"], ["api.example.net.cluster.local", "NXDOMAIN (A and AAAA)"]]}}
  - caption: "Only then the name as written, which CoreDNS forwards to dns. Four names, two queries each: eight queries for one answer, every 10 seconds."
    send: [{from: pod, to: core, label: "api.example.net."}, {from: core, to: pod, label: "203.0.113.81"}]
    tables: {"queries for one lookup": {set: [["api.example.net.", "the address (A), no AAAA"]]}}
    ports: {pod:core: {text: "8 queries", tone: bad}}
```

**Predict.** Which two changes would make the job send only the two queries for the name as written: one in the application's configuration, one in the pod's? What would each break, if anything?

**Task 3.** Make the report job's lookups of `api.example.net` go out as written, with no search-list tries, by changing only the report Deployment: either give the name as a fully qualified domain name (FQDN) with a trailing dot (`API_HOST=api.example.net.`, for example `kubectl -n shop set env deploy/report API_HOST=api.example.net.`), or lower `ndots` for its pods with `spec.template.spec.dnsConfig.options` (`[{name: ndots, value: "2"}]`, for example with `kubectl -n shop edit deploy/report`).

```quiz
question: "With ndots:2 in a pod's dnsConfig, how is the Service name pricing.other looked up?"
choices:
  - text: "With the search list first, because it has 1 dot, fewer than 2: pricing.other.shop.svc.cluster.local, then pricing.other.svc.cluster.local, which exists"
    correct: true
    why: "Names with fewer dots than ndots still get the search list, so short Service names keep working."
  - text: "Only as written, so it fails"
    why: "That happens only to names with at least ndots dots."
  - text: "CoreDNS expands it itself"
    why: "Without autopath, the expansion is the client resolver's job."
```

```quiz
question: "Why does a trailing dot, api.example.net., stop the search-list tries?"
choices:
  - text: "A name ending in a dot is absolute: the resolver never appends a search domain to it"
    correct: true
    why: "The trailing dot is the root of the DNS tree; nothing can follow it."
  - text: "CoreDNS caches names with a dot longer"
    why: "The dot changes what the client asks, not how long answers are cached."
  - text: "It makes the query use the Transmission Control Protocol (TCP)"
    why: "The transport doesn't depend on the name's form."
```

**Observe.** Count again: the CoreDNS log for one lookup now shows only `api.example.net.`, one A and one AAAA query.

```text
[INFO] 10.42.0.4:45074 - 61183 "AAAA IN api.example.net. udp 33 false 512" NOERROR qr,aa,rd,ra 33 0.000823294s
[INFO] 10.42.0.4:54733 - 55444 "A IN api.example.net. udp 33 false 512" NOERROR qr,aa,rd,ra 64 0.000222298s
[INFO] 10.42.0.4:41880 - 3269 "AAAA IN api.example.net. udp 33 false 512" NOERROR qr,aa,rd,ra 33 0.000872093s
[INFO] 10.42.0.4:34580 - 58559 "A IN api.example.net. udp 33 false 512" NOERROR qr,aa,rd,ra 64 0.000387397s
```

**Explain what happened.** The resolver decides how many queries a name costs before the first packet leaves the pod. With `ndots:5`, a two-dot name pays for three search domains it never needed, and CoreDNS answers each of them, which is load on CoreDNS and entries in each node's connection tracking table, for nothing. Either fix changes only the pod that needs it: short Service names in other pods keep their search list.

The two fixes differ in who has to know about them. The trailing dot is the more exact one: it says this name is complete, and it changes one name. But it lives in the application's configuration, and some programs also use the name for something else, such as the host name in a request or the check of a certificate, where the extra dot may not be welcome.

Lowering the threshold is done in the pod's specification and covers every name the pod asks for. Its price is that names with as many dots as the new limit no longer start with the search list, so check whether the application uses the longer forms of Service names before you lower it.

<details class="deeper"><summary>Going deeper: glibc, and why Kubernetes chose 5</summary>

glibc's resolver behaves differently from musl's for names with enough dots: it tries them as written first and then falls back to the search list on NXDOMAIN, while musl never does (musl's documentation). So the same pod spec can cost a different number of queries in a Debian-based image than in an Alpine one, which is one more reason to count with a log or a capture rather than guess.

Kubernetes uses `ndots:5` so that names such as `<service>.<namespace>.svc` still get the cluster domain appended; the Kubernetes DNS documentation describes the default resolv.conf and the `dnsConfig` options that override it.

The number itself is the sum of the names Kubernetes wanted to work without the cluster's domain. Tim Hockin listed them in December 2016 ([kubernetes issue 33554](https://github.com/kubernetes/kubernetes/issues/33554#issuecomment-266251056)). A plain Service name needs a limit of at least one. Adding the namespace needs two. Adding the class of the object, svc, needs three. One pod of a stateful set, by its own name, needs four. A Service Record (SRV) name, with its port and protocol in front, needs five.

A longer form would have needed six, and there he stopped: "This is getting out of hand." Trying external names first would have slowed the lookups inside the cluster, which are most of them. The default serves the common case, and the pod's options are there for the pods that aren't it.

</details>

## Part 4 — A DNS cache on every node

**Why.** Every pod's query goes to the `kube-dns` Service, so kube-proxy rewrites it to one of the CoreDNS pods, possibly on another node, and the kernel keeps a connection tracking (conntrack) entry for each User Datagram Protocol (UDP) query until it times out. The Kubernetes documentation names the costs: queries that must cross to another node, conntrack races, and UDP DNS entries filling the conntrack table. **NodeLocal DNSCache** runs a small caching DNS server (CoreDNS built as `node-cache`) on every node, in the node's own network namespace, and answers pods there.

The design document gives the reason behind each of these choices ([KEP-1024](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/1024-nodelocal-cache-dns)). The cache speaks the Transmission Control Protocol (TCP) to CoreDNS because a TCP connection's conntrack entry goes when the connection closes, while a UDP entry has to wait for its timer, 30 seconds by default. The document also says TCP would cut the tail latency of dropped UDP packets, when an application waits out its resolver's timeouts, up to 30 seconds.

Pods still use UDP for the short hop inside the node, so no application changes. And names outside the cluster go straight from each node to its own resolver, so that the few nodes that run CoreDNS don't use up a cloud provider's per-node allowance of DNS queries for everybody. That last choice is why a stub domain has to be given to the cache as well.

**How.** The manifest from the Kubernetes repository is at `/opt/pyite/nodelocaldns.yaml` on cp. It has placeholders that you fill in with `sed` before you apply it (the documentation's iptables-mode recipe): `__PILLAR__LOCAL__DNS__` is the node-local address the cache listens on, a link-local one such as `169.254.20.10`; `__PILLAR__DNS__DOMAIN__` is the cluster domain, `cluster.local`; `__PILLAR__DNS__SERVER__` is the `kube-dns` ClusterIP, read with `kubectl -n kube-system get svc kube-dns -o jsonpath='{.spec.clusterIP}'`. The other two placeholders stay; the pods fill them in.

With kube-proxy in iptables mode, as here, the cache listens on both the local address and the `kube-dns` address on every node, so pods need no change at all. Each node gets a dummy interface `nodelocaldns` carrying both addresses (`ip addr show nodelocaldns`), and the pods' DNS no longer goes through kube-proxy.

Read the cache's own configuration before you trust it: `kubectl -n kube-system get configmap node-local-dns -o jsonpath='{.data.Corefile}'` after you apply it. Its `cluster.local:53` block forwards to `__PILLAR__CLUSTER__DNS__` with `force_tcp`: the cache fills that in with the address of a Service of its own, `kube-dns-upstream`, which selects the CoreDNS pods.

But its `.:53` block forwards to `__PILLAR__UPSTREAM__SERVERS__`, which the cache fills in from the node's resolv.conf: names outside the cluster go from the cache to `dns` directly, and CoreDNS's stub domain is no longer on the path for `corp.example`. The documentation's way to give the cache stub domains is a ConfigMap named `kube-dns` in `kube-system`, in the format of the older kube-dns server, which the cache reads: `data: {stubDomains: '{"corp.example": ["192.168.1.54"]}'}`.

```show
title: A pod's query with NodeLocal DNSCache
text: Step through a lookup from the report pod once the cache runs on its node.
simplifies: iptables mode; the cache's NOTRACK rules and the Transmission Control Protocol (TCP) connection to CoreDNS are drawn as single steps.
stage:
  nodes:
    pod: {at: [40, 140], kind: host, label: "report pod on cp"}
    nld: {at: [320, 140], kind: server, label: "node-local-dns on cp"}
    core: {at: [600, 40], kind: server, label: "CoreDNS"}
    up: {at: [600, 240], kind: server, label: "dns / corp"}
  links: [pod-nld, nld-core, nld-up]
simulate:
  - caption: "The pod still sends to 10.43.0.10, as its resolv.conf says. The cache's rules make the node deliver it to the cache's own socket on cp's nodelocaldns interface: no DNAT, no conntrack entry."
    send: [{from: pod, to: nld, label: "A? api.example.net."}]
    ports: {pod:nld: {text: "stays on cp", tone: ok}}
  - caption: "A cluster.local name the cache doesn't hold goes to CoreDNS over TCP, through the kube-dns-upstream Service."
    send: [{from: nld, to: core, label: "TCP: A? web.shop.svc…"}]
  - caption: "Any other name goes from the cache straight to the node's resolver, or to a stub domain's server if the kube-dns ConfigMap names one."
    send: [{from: nld, to: up, label: "A? api.example.net."}, {from: up, to: nld, label: "203.0.113.81"}]
    ports: {nld:up: {text: "skips CoreDNS", tone: info}}
  - caption: "The cache keeps each answer, so the next pod on cp that asks gets it without a packet leaving the node."
    send: [{from: nld, to: pod, label: "203.0.113.81"}]
```

**Predict.** After you apply the stock manifest, before anything else, does `intranet.corp.example` still resolve from the report pod? Which log would show you where its query went?

**Task 4.** Run NodeLocal DNSCache on both nodes, listening on `169.254.20.10`: fill in the three placeholders of `/opt/pyite/nodelocaldns.yaml` (for example into a copy, `sed -e "s/__PILLAR__LOCAL__DNS__/169.254.20.10/g; …" /opt/pyite/nodelocaldns.yaml >/root/nodelocaldns.yaml`) and apply it. Keep `intranet.corp.example` resolving from pods, through corp.

```quiz
question: "In iptables mode, why don't pods need a new name server address when NodeLocal DNSCache starts?"
choices:
  - text: "The cache also listens on the kube-dns Service's address on every node, so queries to 10.43.0.10 reach it"
    correct: true
    why: "Both addresses sit on the node's nodelocaldns interface; the pod's resolv.conf can stay as it is."
  - text: "kube-proxy rewrites 10.43.0.10 to 169.254.20.10"
    why: "The cache's rules skip kube-proxy's translation for DNS altogether."
  - text: "The kubelet rewrites every pod's resolv.conf"
    why: "That's needed only in IPVS mode, where the cache can't bind the Service address."
```

```quiz
question: "After the cache is on, which component sends queries for corp.example to corp?"
choices:
  - text: "node-local-dns, from the stub domain in the kube-dns ConfigMap"
    correct: true
    why: "Names outside cluster.local go from the cache to its upstream servers; CoreDNS's corp.server block isn't on that path."
  - text: "CoreDNS, from its corp.server block, as before"
    why: "The cache sends only cluster.local to CoreDNS."
  - text: "The pod's resolver, which reads the stub domain itself"
    why: "Pods know only the name server in their resolv.conf."
```

**Observe.** On cp, `ip addr show nodelocaldns` lists `169.254.20.10` and `10.43.0.10`. A query to the local address from the report pod gets an answer, and a capture on cp shows the query reaching the cache through cp's own interfaces only:

```text
8: nodelocaldns: <BROADCAST,NOARP> mtu 1500 qdisc noop state DOWN group default 
    link/ether a6:ec:dc:6c:2e:79 brd ff:ff:ff:ff:ff:ff
    inet 169.254.20.10/32 scope global nodelocaldns
       valid_lft forever preferred_lft forever
    inet 10.43.0.10/32 scope global nodelocaldns
       valid_lft forever preferred_lft forever
```

```text
203.0.113.80
02:52:54.928462 vethf215b110 P   IP 10.42.0.4.48789 > 169.254.20.10.53: 36077+ [1au] A? www.example.net. (56)
02:52:54.928462 cni0  In  IP 10.42.0.4.48789 > 169.254.20.10.53: 36077+ [1au] A? www.example.net. (56)
```

The pods' usual server, `10.43.0.10`, is now answered on cp too. In this capture the report job's own lookup happened to come first, and the reply comes back without crossing `flannel.1`, unlike in Part 3:

```text
203.0.113.80
02:53:38.023806 vethf215b110 P   IP 10.42.0.4.39209 > 10.43.0.10.53: 31184+ AAAA? api.example.net. (33)
02:53:38.023806 cni0  In  IP 10.42.0.4.39209 > 10.43.0.10.53: 31184+ AAAA? api.example.net. (33)
02:53:38.024796 cni0  Out IP 10.43.0.10.53 > 10.42.0.4.39209: 31184* 0/0/0 (33)
02:53:38.024803 vethf215b110 Out IP 10.43.0.10.53 > 10.42.0.4.39209: 31184* 0/0/0 (33)
```

**Explain what happened.** The cache moved the first hop of every lookup onto the pod's own node and out of kube-proxy's translation and conntrack. It also moved part of the configuration: names outside `cluster.local` now take the cache's path, so the stub domain had to be given to the cache as well, from the `kube-dns` ConfigMap. Two components answering names means two places to configure and two logs to read.

<details class="deeper"><summary>Going deeper: one rule that switches the cache on and off</summary>

Two things reach for the same address here: kube-proxy's rules, which translate the DNS Service's address to a CoreDNS pod, and the cache, which wants those packets for itself. The cache wins with a rule that acts earlier. It marks DNS packets to that address as not to be tracked, and a packet that isn't tracked skips address translation altogether, so it is delivered to the node's own dummy interface, where the cache listens.

The design document points out what follows from this: the rule is a switch. Take it away, and the same packets fall through to kube-proxy's rules and reach CoreDNS as before, with no change to any pod or to the kubelet.

It also explains the limits. The trick depends on kube-proxy using iptables; in other modes the cache can hold only its own link-local address, and pods must be told to use it. The dummy interface exists so that the cache takes only the traffic meant for it and leaves any other DNS server on the node alone. And it needs a second Service in front of the same CoreDNS pods, because the original address now leads to the cache itself, which needs another one to reach CoreDNS ([KEP-1024](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/1024-nodelocal-cache-dns)).

</details>

## Part 5 — Debug a pod that has no tools

**Why.** The web pod runs the Gateway API project's echo server, one Go program in an image with nothing else. `kubectl exec` into it fails because there is no shell to run. To see its sockets or capture its traffic, you bring the tools to the pod instead.

**How.** On cp, `kubectl -n shop exec deploy/web -- sh` shows the failure. `kubectl debug` adds an ephemeral container to a running pod: `kubectl -n shop debug -it <web pod> --image=pyite.test/toolbox:1 --target=web --profile=netadmin`. `-it` attaches your terminal to it; `--image` is PYITE's toolbox image from the lab registry (Alpine with `dig`, `curl`, `tcpdump`, `ip`, `ss`); `--target=web` joins the web container's process namespace, so `ps` shows the echo server; `--profile=netadmin` adds the `NET_ADMIN` and `NET_RAW` capabilities that `tcpdump` needs.

Inside, `ss -tlnp` lists the listening sockets (`-t` Transmission Control Protocol (TCP), `-l` listening, `-n` numeric, `-p` the process), and `tcpdump -nni eth0` shows the pod's traffic.

```text
error: Internal error occurred: Internal error occurred: error executing command in container: failed to exec in container: failed to start exec "0083f8e04467708adf92d02e56a51f3ac79e8cea1ca605bc50a8ba675f10c013": OCI runtime exec failed: exec failed: unable to start container process: exec: "sh": executable file not found in $PATH
```

```show
title: An ephemeral container joins a running pod
text: Step through what kubectl debug changes in the web pod, and what the new container can see.
simplifies: One pod with one application container; the API server's checks and the image pull are left out.
stage:
  nodes:
    you: {at: [40, 140], kind: host, label: "kubectl on cp"}
    api: {at: [320, 40], kind: server, label: "API server"}
    pod: {at: [600, 140], kind: host, label: "web pod on w1"}
  links: [you-api, api-pod]
simulate:
  - caption: "kubectl debug adds an entry to the pod's ephemeralContainers list through its own subresource. The pod isn't restarted; its other containers keep running."
    send: [{from: you, to: api, label: "ephemeralcontainers: toolbox"}]
  - caption: "w1's kubelet starts the toolbox container inside the pod: in the pod's network namespace, so it shares eth0, the sockets and the pod's IP address."
    send: [{from: api, to: pod, label: "start dbg in the pod"}]
    ports: {api:pod: {text: "same netns", tone: ok}}
  - caption: "With --target=web it also joins the web container's process namespace: ps shows the echo server, and /proc/<pid>/root reaches its files."
    ports: {api:pod: {text: "same process ns", tone: info}}
  - caption: "When you leave, the ephemeral container stops but stays in the pod's spec; it can't be removed or restarted. Only a new pod is clean again."
    ports: {api:pod: {text: "stays listed", tone: muted}}
```

**Predict.** The ephemeral container and the echo server share one network namespace. If you run `ss -tlnp` in the ephemeral container, whose sockets do you expect to see?

**Task 5.** Add an ephemeral container with the toolbox image to the web pod, and list the TCP ports the echo server listens on. Write the one the `web` Service sends to (its `targetPort`) on cp: `web_port=<port>` in `/root/answers/debug`.

```quiz
question: "Why does an ephemeral container's tcpdump see the web pod's traffic?"
choices:
  - text: "It runs in the pod's network namespace, so the pod's eth0 is its eth0"
    correct: true
    why: "All containers of a pod share one network namespace; an ephemeral one joins it too."
  - text: "--target copies the web container's packets to it"
    why: "--target joins the process namespace; the network namespace is shared anyway."
  - text: "The netadmin profile mirrors the node's traffic into it"
    why: "netadmin only adds capabilities; it changes no namespace."
```

**Observe.** `kubectl -n shop get pod <web pod> -o jsonpath='{.spec.ephemeralContainers[*].name}'` lists the container you added, and `kubectl -n shop describe pod <web pod>` shows it under **Ephemeral Containers**.

```text
State  Recv-Q Send-Q Local Address:Port Peer Address:PortProcess
LISTEN 0      4096               *:3001            *:*          
LISTEN 0      4096               *:3000            *:*          
PID   USER     TIME  COMMAND
    1 65532     0:00 /echo-basic
   17 root      0:00 sleep 3600
   35 root      0:00 ps
```

The echo server listens on two ports: 3000 for the Hypertext Transfer Protocol (HTTP) and 3001 for HTTP/2 without Transport Layer Security (TLS), the defaults in its source. The Process column stays empty: the echo server runs as user 65532, and the debugging container sees its process in `ps` but may not open its file descriptors.

**Explain what happened.** The echo server's image stayed as it was; you brought the tools in a second container that shares the pod's network, and, with `--target`, its processes. That is why distroless images and debugging don't conflict: the application ships nothing it doesn't need, and the operator adds the tools only when they are needed, with only the privileges the profile names.

The limits of an ephemeral container follow from what it is for. It can be added only to a pod that already exists, it is never restarted, it reserves no processor time or memory, and it can't offer ports, because it is not meant to become part of how a service is built ([KEP-277](https://github.com/kubernetes/enhancements/tree/master/keps/sig-node/277-ephemeral-containers)).

No reservation has a consequence for you: the tools share what the pod already has, and the design warns that going over the pod's allowance may get the pod evicted, so a long capture on a struggling pod can finish it off. Going through the API was a goal as well. Admission control can refuse the container, the audit log records it, and anyone who looks at the pod later can see that it was opened up.

## Part 6 — Debug from the node: kubectl debug node and nsenter

**Why.** Some questions are about the node, not a pod: its routes, its iptables rules, which network namespace a pod's container lives in. In a managed cluster you often can't log into a node at all. `kubectl debug node/<name>` gives you a shell on it through the Kubernetes API.

**How.** On cp, `kubectl debug node/w1 -it --image=pyite.test/toolbox:1 --profile=sysadmin` starts a pod named `node-debugger-w1-…` on w1 in the host's network, process and inter-process communication namespaces, with w1's root file system at `/host` (`--profile=sysadmin` makes it privileged).

Inside it, `chroot /host` makes w1's file system your root, so its own tools run, though with the toolbox's environment, not the node's: k3s keeps its `crictl` in `/opt/k3s/bin`, and it must be told where k3s's containerd listens. `/opt/k3s/bin/crictl -r unix:///run/k3s/containerd/containerd.sock ps --name web` lists the web container (`-r` names the runtime's socket), and `… inspect -o go-template --template '{{.info.pid}}' <container id>` prints its process identifier (PID) on the node.

With that PID, `nsenter -t <pid> -n` runs a command in the container's network namespace (`-t` the target process, `-n` its network namespace only), with the node's tools: `nsenter -t <pid> -n ss -tlnp`. `readlink /proc/<pid>/ns/net` prints the namespace's identity, `net:[<inode number>]`, which is the same for every process in that pod's network namespace. Delete the debugging pod when you're done; it isn't removed by itself.

```show
title: From kubectl to a pod's network namespace on a node
text: Step through the hops from your kubectl on cp to the web pod's sockets on w1, without a node login.
simplifies: The API server and the kubelet's start of the debugging pod are one step; the toolbox image pull is left out.
stage:
  nodes:
    you: {at: [40, 140], kind: host, label: "kubectl on cp"}
    dbg: {at: [320, 140], kind: server, label: "node-debugger pod on w1"}
    web: {at: [600, 140], kind: host, label: "web pod's netns"}
  links: [you-dbg, dbg-web]
simulate:
  - caption: "kubectl debug node/w1 creates a pod pinned to w1 in the host's namespaces, with w1's root file system mounted at /host."
    send: [{from: you, to: dbg, label: "debug node/w1"}]
    ports: {you:dbg: {text: "host namespaces", tone: info}}
  - caption: "chroot /host runs w1's own tools. Its crictl, pointed at k3s's containerd socket, finds the web container and its PID in the node's process namespace, which the pod shares."
    ports: {you:dbg: {text: "crictl inspect", tone: info}}
  - caption: "nsenter -t <pid> -n enters that process's network namespace and runs a node tool there: ss sees the echo server's socket."
    send: [{from: dbg, to: web, label: "nsenter -n ss -tlnp"}]
    ports: {dbg:web: {text: "pod's sockets", tone: ok}}
  - caption: "readlink /proc/<pid>/ns/net names the namespace. An ephemeral container in the same pod reports the same identity, because it is the same namespace."
    ports: {dbg:web: {text: "net:[inode]", tone: muted}}
```

**Predict.** The ephemeral container from Part 5 and the `nsenter` command here both reach the web pod's network namespace. What can each one do that the other can't?

**Task 6.** From a `kubectl debug node/w1` pod, find the web container's PID and the identity of its network namespace, and write that identity on w1: `web_netns=<net:[inode]>` in `/root/answers/debug` on w1, which is `/host/root/answers/debug` inside the debugging pod (`mkdir -p` the folder first).

```quiz
question: "Inside a kubectl debug node pod, why does chroot /host let you run the node's crictl?"
choices:
  - text: "/host is the node's own root file system, so after chroot the node's binaries and paths, its containerd socket among them, are yours"
    correct: true
    why: "The debugging pod mounts the node's / at /host; chroot makes it the root of your shell."
  - text: "The toolbox image ships crictl"
    why: "It doesn't; the node's k3s binary is what runs."
  - text: "kubectl copies the tools onto the node"
    why: "Nothing is copied; the pod sees the node's file system through a mount."
```

**Observe.** `kubectl get pods -o wide` on cp lists the `node-debugger-w1-…` pod on w1, and `cat /root/answers/debug` on w1 holds your line. Here are the same steps run in the debugging pod from cp with `kubectl exec <pod> -- chroot /host sh -c '…'`, for example from one run (crictl warns that it has no configuration file, then uses the socket that `-r` names):

```text
time="2026-12-26T02:59:25Z" level=warning msg="Config \"/etc/crictl.yaml\" does not exist, trying next: \"/opt/k3s/bin/crictl.yaml\""
time="2026-12-26T02:59:26Z" level=warning msg="Config \"/etc/crictl.yaml\" does not exist, trying next: \"/opt/k3s/bin/crictl.yaml\""
pid 933
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      4096               *:3000            *:*   
LISTEN 0      4096               *:3001            *:*   
net:[4026539118]
```

**Explain what happened.** The debugging pod is an ordinary pod with the node's namespaces and file system, so with `chroot` and `nsenter` you work as if logged into w1, through nothing but the Kubernetes API and the rights it checked. That is also why it needs care: whoever can create such a pod can do anything on the node.

Earlier tools did this from outside Kubernetes. The design for the debug command describes a script that reached the pod by running the container runtime on the node, which meant that everyone who used it needed broad administrative rights there ([KEP-1441](https://github.com/kubernetes/enhancements/tree/master/keps/sig-cli/1441-kubectl-debug)). Through the API the power is the same, but it now passes one gate that can say no and that keeps a record.

The two ways in also suit different questions. The ephemeral container brings its own tools and needs rights on one pod; the node's debugging pod uses the node's tools and sees every pod on it. Use the narrower one whenever it can answer.

> **Think about it:** Which of today's debugging steps would you allow your application teams to run themselves, and which only the platform team?

## Implementation notes

- k3s v1.37.4 runs in the node containers cp and w1 with its defaults, plus `--resolv-conf /etc/pyite-resolv.conf` (one line, `nameserver 192.168.1.53`), so the kubelet gives that file to every pod with `dnsPolicy: Default`, CoreDNS and NodeLocal DNSCache among them. cp's start script is `/pyite-init.sh`; the shop's objects come up in the background (`/var/log/pyite-setup.log`), and k3s logs to `/var/log/k3s.log`.
- Images k3s doesn't carry come from reg: each node's `/etc/rancher/k3s/registries.yaml` mirrors `registry.k8s.io` and `pyite.test` to it, and `--disable-default-registry-endpoint` keeps everything else local. `pyite.test/toolbox:1` is PYITE's own image: Alpine 3.20 with bind-tools, curl, tcpdump and iproute2.
- dns and corp run Unbound with `local-zone: "." static`: each answers its own names and NXDOMAIN for every other, so no query leaves the lab. Their configuration is `/etc/pyite-unbound.conf`.
- Ephemeral containers stay in a pod's spec until the pod is deleted; `kubectl -n shop rollout restart deploy/web` gives you a clean pod.

## Summary

- You read k3s's Corefile, turned on a query log, gave the cluster a stub domain, removed the extra queries of an external name, put a DNS cache on both nodes, and debugged a pod and a node you can't log into.
- A pod knows only a server and a search list. CoreDNS answers cluster names from the Kubernetes API and forwards the rest.
- A query goes to the server block with the longest matching zone, and then through that block's plugins until one answers.
- k3s reads your additions only from keys with the right ending. A key that no import line matches fails without a word, so prove that a program read a change before you doubt its content.
- With a threshold of five dots, the report job's external name was first tried with three search domains, for both address families: eight queries for one answer. A trailing dot or a lower threshold for that pod removes the extra ones.
- The node cache answers pods on their own node, outside kube-proxy's translation and connection tracking. Names outside the cluster skip CoreDNS, so the cache needs the stub domain too.
- An ephemeral container brings tools into a running pod's network namespace; a node's debugging pod gives you the node's own tools and file system. Both go through the Kubernetes API, which can refuse them and record them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Corefile | CoreDNS's configuration, a list of server blocks | The Corefile: a chain of plugins per zone |
| Server block | The zones a block serves, their port and the plugins that handle their queries | The Corefile: a chain of plugins per zone |
| Plugin | One link in the chain a query passes: it answers, or adds something on the way past | The Corefile: a chain of plugins per zone |
| Stub domain | A zone whose queries go to a server of its own | Part 2 — A stub domain for the company's zone |
| Search list | The domains the pod's resolver tries after a short name | How a pod's lookup reaches an answer |
| Fully qualified name | A name with a trailing dot, which the resolver never extends | Part 3 — What ndots:5 costs a name outside the cluster |
| NodeLocal DNSCache | A small caching DNS server on every node, in the node's own network namespace | Part 4 — A DNS cache on every node |
| Distroless image | An image with only the application, and no shell or tools | Pods with nothing inside |
| Ephemeral container | A container added to a running pod for debugging | Part 5 — Debug a pod that has no tools |
| Node debugging pod | A pod in a node's own namespaces, with the node's file system mounted | Part 6 — Debug from the node: kubectl debug node and nsenter |

## Verify

```console
$ labctl check k8sops-dns-debug
```

## Security lens

- Whoever can edit `coredns-custom` (or any CoreDNS configuration) decides what every pod's names mean. Keep write access to `kube-system` ConfigMaps narrow, and watch for changes: `kubectl -n kube-system get configmap coredns-custom -o yaml` belongs in your configuration review.
- The query log you turned on records every name every pod asks for: useful evidence, and sensitive data. Turn it on when you need it, and treat the logs like any other record of user activity.
- `kubectl debug` needs the right to update `pods/ephemeralcontainers`, and `debug node` the right to create privileged pods; both are as good as a shell on the node. Grant them to as few people as you can, and look for `node-debugger-` pods left running.

## Further consideration

1. The report job's fix was in its own Deployment. When would you rather change `ndots` for every pod in a namespace, and how would you find which applications look up external names at all?
2. After Part 4, corp.example is configured in two places, CoreDNS's `corp.server` and the cache's `kube-dns` ConfigMap. How would you keep them from drifting apart?
3. NodeLocal DNSCache is a DaemonSet on the node's network. What happens to the pods' DNS on a node while its cache pod restarts, and how does the manifest's design limit that?

## Reference

- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): a pod's resolv.conf, the search list, `ndots:5`, `dnsPolicy` and `dnsConfig` (Concepts, Part 3).
- [Kubernetes: Customizing DNS Service](https://kubernetes.io/docs/tasks/administer-cluster/dns-custom-nameservers/): the Corefile, its plugins, and stub domains with `forward`; CoreDNS installed with a default Corefile (Introduction, Concepts, Parts 1 and 2).
- [Kubernetes: Debugging DNS Resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/): checking a lookup from a pod, CoreDNS's logs and the `log` plugin (Parts 1 and 2).
- [Kubernetes: Using NodeLocal DNSCache in Kubernetes Clusters](https://kubernetes.io/docs/tasks/administer-cluster/nodelocaldns/): the motivation (conntrack races, UDP entries, TCP to CoreDNS), the placeholders for iptables mode, the link-local address, stub domains through the `kube-dns` ConfigMap (Part 4).
- [Kubernetes: Debug Running Pods](https://kubernetes.io/docs/tasks/debug/debug-application/debug-running-pod/): ephemeral containers, `--target`, debugging profiles, `kubectl debug node/…`, the node's file system at `/host` and cleaning up (Parts 5 and 6).
- [Kubernetes: Ephemeral Containers](https://kubernetes.io/docs/concepts/workloads/pods/ephemeral-containers/): what an ephemeral container may and may not do, and that it can't be removed or restarted (Part 5).
- [kubectl: debug profiles source](https://github.com/kubernetes/kubectl/blob/master/pkg/cmd/debug/profiles.go): `netadmin` adds `NET_ADMIN` and `NET_RAW`; `sysadmin` makes the container privileged (Parts 5 and 6).
- [k3s: CoreDNS custom configuration imports](https://docs.k3s.io/advanced#coredns-custom-configuration-imports): the `coredns-custom` ConfigMap, `*.override` into the main block and `*.server` as server blocks (Parts 1 and 2).
- [k3s: manifests/coredns.yaml](https://github.com/k3s-io/k3s/blob/master/manifests/coredns.yaml): k3s's Corefile, its `import` lines and the optional `coredns-custom` volume (Introduction, Part 1).
- [CoreDNS: log](https://coredns.io/plugins/log/): the query log format (Part 1).
- [CoreDNS: reload](https://coredns.io/plugins/reload/): the 30-second check and imported files (Part 1).
- [CoreDNS: autopath](https://coredns.io/plugins/autopath/) and [CoreDNS: kubernetes](https://coredns.io/plugins/kubernetes/): server-side search, `pods verified`, its caveats (Part 1).
- [CoreDNS: forward](https://coredns.io/plugins/forward/) and [CoreDNS: cache](https://coredns.io/plugins/cache/): forwarding to upstream servers and caching answers (Parts 1 and 2).
- [musl: functional differences from glibc](https://wiki.musl-libc.org/functional-differences-from-glibc.html): how musl applies the search list and `ndots`, and A and AAAA on one socket (Part 3).
- [Gateway API: echo-basic source (v1.5.1)](https://github.com/kubernetes-sigs/gateway-api/blob/v1.5.1/conformance/echo-basic/echo-basic.go): the echo server's default ports, 3000 for HTTP and 3001 for HTTP/2 cleartext (Part 5).
- [nsenter(1)](https://man7.org/linux/man-pages/man1/nsenter.1.html): `-t` and `-n` (Part 6).
- [crictl](https://github.com/kubernetes-sigs/cri-tools/blob/master/docs/crictl.md): `ps` and `inspect` with a template (Part 6).
- [Unbound: unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `local-zone`, `local-data`, `log-queries` (Scenario, Implementation notes).
- [CNCF: CoreDNS graduation](https://www.cncf.io/announcements/2019/01/24/coredns-graduation/) (24 January 2019): Miek Gieben, March 2016, a server for several back ends (Introduction).
- [CoreDNS manual](https://coredns.io/manual/toc/): plugins that answer and plugins that only add something (Concepts).
- [CoreDNS: prometheus plugin](https://github.com/coredns/coredns/blob/master/plugin/metrics/README.md) and [log plugin](https://coredns.io/plugins/log/): the metrics exported by default, and one log entry per request (Part 1).
- [Kubernetes blog: CoreDNS GA for Kubernetes Cluster DNS](https://kubernetes.io/blog/2018/07/10/coredns-ga-for-kubernetes-cluster-dns/) (10 July 2018): the three containers of kube-dns and their limits (Introduction).
- [Distroless container images](https://github.com/GoogleContainerTools/distroless): why an image holds only the application (Concepts).
- [RFC 1535, A Security Problem and Proposed Correction With Widely Deployed DNS Software](https://www.rfc-editor.org/rfc/rfc1535.html), E. Gavron, October 1993: the search-list flaw and its advice (Part 3).
- [resolv.conf(5)](https://man7.org/linux/man-pages/man5/resolv.conf.5.html): one dot as the resolver's default threshold (Part 3).
- [kubernetes issue 33554, comment by Tim Hockin](https://github.com/kubernetes/kubernetes/issues/33554#issuecomment-266251056) (10 December 2016): how the threshold came to be five (Part 3).
- [KEP-1024, NodeLocal DNSCache](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/1024-nodelocal-cache-dns): TCP to CoreDNS, the resolver timeouts, external names per node, the untracked-packet rule and the dummy interface (Part 4).
- [KEP-277, Ephemeral Containers](https://github.com/kubernetes/enhancements/tree/master/keps/sig-node/277-ephemeral-containers): the motivation, the goals and the restrictions (Concepts, Part 5).
- [KEP-1441, kubectl debug](https://github.com/kubernetes/enhancements/tree/master/keps/sig-cli/1441-kubectl-debug): the script it replaced and the node debugging pod (Part 6).
