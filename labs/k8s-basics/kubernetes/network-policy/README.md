# NetworkPolicy: a firewall that follows labels
## Introduction

**The problem.** A cluster network starts wide open: any pod can reach any other, on any port. A network team would put a firewall in front of a database, but rules written with addresses don't work here, because a pod's address changes every time it is replaced. The cluster needs rules that name pods by what they are, not where they happen to be today, and that every node enforces as pods come and go.

**Kubernetes's answer: NetworkPolicy.** A NetworkPolicy is an Application Programming Interface (API) object that selects pods by label and lists what may reach them and what they may reach. Kubernetes only stores it; a policy engine in the network plugin on each node turns it into packet filter rules. The NetworkPolicy API was promoted to stable in Kubernetes 1.7, released on June 30, 2017, as rules "governing which pods can communicate with each other", implemented through a network plugin ([Kubernetes 1.7 release blog](https://kubernetes.io/blog/2017/06/kubernetes-1-7-security-hardening-stateful-application-extensibility-updates/)).

**Where this lab fits.** `platform-reading-kubernetes`, this module's first lesson, names the four jobs a cluster network does, and the series has done three: pod addresses in `platform-kubernetes-pods`, pod to pod in `platform-kubernetes-pod-network`, and Services in `platform-kubernetes-services`. This fourth lab of the `platform-kubernetes` series does the last, policy: who may talk to whom, enforced on every node. The next lab, `platform-kubernetes-bgp-fabric`, takes Service addresses out of the cluster and into the fabric.

## Before you start

- **The Services lab**, the step before this one: how a Service's address becomes a pod's address on the sending node, how a pod looks up a name, and what connection tracking remembers.
- **The pod-to-pod lab:** how a packet crosses from a pod on one node to a pod on another. Deployment web and pod cli are still running from there.
- **Packet filtering on Linux:** iptables tables and chains, and a rule that accepts or rejects a packet.

## Scenario
The shop adds a database. Right now any pod can reach any other: `cli`, a test pod, could talk to
the database as easily as the frontend can. In this lab you lock the database down so only
frontend pods reach it, then limit what the frontend itself may send, and watch the policy engine (the program on each node that enforces the rules)
reject what you didn't allow. Last, a new team's namespace starts closed, with nothing allowed, and
you open exactly what it needs: names, one client namespace, and the servers' local area networks (LANs) but not the users'.

| Node | Role | Address | Pods in this lab (yours may differ) |
|---|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31`, `10.0.2.1/31` | — |
| `leaf1` | rack 1 leaf, AS 65101 | `192.168.1.1/24` br0 | — |
| `leaf2` | rack 2 leaf, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | — |
| `cp` | control plane | `192.168.1.10/24` eth1 | `cli` 10.42.0.3, CoreDNS |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | `fe` (role=frontend) 10.42.1.4, a `web` pod |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | `db` (app=db) 10.42.2.3, a `web` pod |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — (from Task 5: a web server on port 8080) |

From Task 3 on, two more namespaces: `ledger`, with pod `books` (app=books) on w2 behind Service
`books`, and from Task 5 pod `backup`, which shares w1's own network (192.168.1.11, port 8080); and
`guest`, with pod `visitor` on w1.

## Concepts for this lab

**Default: everything open.** The Kubernetes network model from `platform-kubernetes-pod-network`
says every pod can reach every pod. That is convenient and, for a database, dangerous: one
compromised pod anywhere in the cluster can connect to it.

**A NetworkPolicy is a firewall rule written in labels.** Instead of addresses, which change every
time a pod is replaced, a policy names pods by their labels:

- `podSelector`: the pods the policy **protects** (here `app: db`);
- `policyTypes`: `Ingress` (connections these pods receive), `Egress` (connections they open), or both;
- `ingress.from` / `egress.to`: the **peers** allowed, chosen by `podSelector`, `namespaceSelector`
  or `ipBlock` (an address range), plus the allowed ports.

**Why labels.** Labels are Kubernetes' general way of naming a group of objects. Its designers
adopted them after Borg, whose rigid numbered task lists they "came to regret": a label is a
key/value pair that tools and people can add and remove at any time, and a selector is a query, so
the group it names is always current ([Burns et al., 2016](https://research.google/pubs/borg-omega-and-kubernetes/)).

For a firewall that is exactly the property you want. A rule that says "pods labeled frontend" stays
correct as pods are replaced, where a rule written with today's addresses would be wrong by
tomorrow. The cost is that the rule is only as good as the labels: a pod that gains a label gains
the access that goes with it.

**Selected means default deny.** A pod that no policy selects is wide open. The moment one policy
selects a pod for `Ingress`, every inbound connection is denied unless some policy allows it; the
same for `Egress`. Policies only ever **add** allowed traffic, and they combine as a union, so there
is no order and no "deny" rule. Replies to an allowed connection are always allowed: the policy is
stateful, built on the connection tracker (conntrack) from `platform-kubernetes-services`.

**What the union buys, and what it costs.** The NetworkPolicy documentation spells out the effect:
policies don't conflict, the allowed set is the union of every policy that applies, and so "order of
evaluation does not affect the policy result".

A connection between two pods also needs both
sides to agree: the sender's egress policies and the receiver's ingress policies must each allow it
([Kubernetes: Network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/)).
That makes policies safe to write independently, by different teams.

The price is expressiveness:
the same page lists what NetworkPolicy can't do, including explicit deny rules, logging of blocked or
accepted connections, and default policies for every namespace.

A policy also reaches every node
only eventually, so a new pod may reach a pod on one node a few seconds before one on another. The
documentation describes these limits but doesn't say why NetworkPolicy was designed without a deny rule.

**Someone has to enforce it.** The Kubernetes Application Programming Interface (API) server only stores policies. The Container
Network Interface (CNI) plugin, or an agent beside it, turns them into packet filters on each node.
flannel can't; k3s ships the **network policy controller from kube-router** for that, built into the
`k3s` process on every node. Calico and Cilium do the same with their own data paths, the latter
with extended Berkeley Packet Filter (eBPF) programs.

**How kube-router builds it.** On each node, for each local pod:

| Piece | What it is |
|---|---|
| `KUBE-ROUTER-FORWARD` | jumps every forwarded packet with this pod as source or destination into its pod chain |
| `KUBE-POD-FW-<hash>` | the pod's firewall: accept established connections, run the policy chains, then log and reject whatever no policy marked |
| `KUBE-NWPLCY-<hash>` | one chain per policy: matches source and destination **ipsets** and the port, and sets mark `0x10000` ("allowed") |
| `KUBE-SRC-…`, `KUBE-DST-…` | ipsets: hash tables of the pod addresses each selector matches right now |

The ipsets are the clever part: when a new frontend pod starts, kube-router adds one address to an
ipset; the iptables rules don't change at all.

kube-router's authors explained the choice in May 2017: a rule for every pair of source and
destination pod addresses "will blow up the chain" as the cluster grows, while an ipset can stand for a whole set of pod addresses, so the example needs one rule
per ingress rule and port, and gives "a data path that scales well"
([kube-router blog, "Enforcing Kubernetes network policies with iptables and ipset"](https://cloudnativelabs.github.io/post/2017-05-1-kube-network-policies/)).
Their project README says the controller uses ipsets with iptables so firewall rules have "as little
performance impact on your cluster as possible"
([kube-router README](https://github.com/cloudnativelabs/kube-router#network-policy-controller----run-firewall)).

<details class="deeper"><summary>Going deeper: selector rules that trip people up</summary>

Most broken policies are valid YAML (YAML Ain't Markup Language) that means something other than what its author intended. Five rules from the NetworkPolicy specification cover nearly all of them.

**Lists are OR; one entry with two selectors is AND.** This allows frontend pods in the policy's own namespace, **or** any pod in namespace `shop`:

```yaml
from:
- podSelector: {matchLabels: {role: frontend}}
- namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}
```

Remove the second dash and it becomes one peer: frontend pods **in** namespace `shop`. One character changes the meaning.

**Empty means all, except for the rule list.** `podSelector: {}` selects every pod in the namespace. Inside a rule, a missing or empty `from:` (or `to:`) matches every source (or destination), and missing `ports` matches every port. Only an empty `ingress:` (or `egress:`) list allows nothing: the policy then just isolates the pods it selects.

**Policies are namespaced.** A `podSelector` with no `namespaceSelector` matches pods in the policy's own namespace only. To allow a pod in another namespace, name that namespace; every namespace carries the label `kubernetes.io/metadata.name: <name>`.

**`ipBlock` is for addresses outside the cluster.** It matches source or destination addresses, with `except` for holes. Pod addresses change, so use selectors for pods; and traffic that was masqueraded on its way in arrives with a node's address, not the original client's.

**Ports.** `port` can be a number or a named container port; `endPort` (stable since Kubernetes 1.25) turns it into a range. Leaving out `ports` allows every port.

</details>

## Part 1 — Only the frontend may reach the database

**Predict.** After the policy below, `cli` tries `http://db/`. Does its first packet, the Transmission Control Protocol (TCP)
Synchronize (SYN) segment, even reach w2, or is
it stopped on cp, where `cli` runs?

**Task 1.** Create pod `db` on w2 behind Service `db`, pod `fe` (role=frontend) on w1, and the
policy `db-allow-frontend`. `nodeName` places each pod on the node named, so the traffic crosses the
fabric. `kubectl wait --for=condition=Ready pod/db pod/fe` returns once both pods report Ready (or
after its default timeout of 30 seconds).

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: db
  labels: {app: db}
spec:
  nodeName: w2
  containers:
    - name: db
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo db > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: db
spec:
  selector: {app: db}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata:
  name: fe
  labels: {role: frontend}
spec:
  nodeName: w1
  containers:
    - name: fe
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: db-allow-frontend
spec:
  podSelector:
    matchLabels: {app: db}
  policyTypes: [Ingress]
  ingress:
    - from:
        - podSelector:
            matchLabels: {role: frontend}
      ports:
        - {protocol: TCP, port: 80}
YAML
kubectl wait --for=condition=Ready pod/db pod/fe
kubectl exec fe -- wget -qO- -T2 http://db/
kubectl exec cli -- wget -qO- -T2 http://db/
```

```text
db
wget: can't connect to remote host (10.43.240.114): Connection refused
command terminated with exit code 1
```

Watch the rejected attempts as they happen. kube-router sends every packet it rejects to netfilter
log group 100, which `tcpdump` can read like an interface: `timeout 20` stops it after 20 seconds,
`-nn` prints addresses and port numbers without looking up names, and `-i nflog:100` reads log group
100. Start this on w2, then repeat the `cli` request:

```bash on:w2
timeout 20 tcpdump -nni nflog:100
```

```text
listening on nflog:100, link-type NFLOG (Linux netfilter log messages), snapshot length 262144 bytes
01:58:20.001926 IP 10.42.0.3.55600 > 10.42.2.3.80: Flags [S], seq 3438906783, win 56460, options [mss 9410,…], length 0
01:58:20.002094 IP 10.42.0.3.55600 > 10.42.2.3.80: Flags [S], seq 3438906783, win 56460, options [mss 9410,…], length 0
01:58:21.024246 IP 10.42.0.3.55600 > 10.42.2.3.80: Flags [S], seq 3438906783, win 56460, options [mss 9410,…], length 0
01:58:21.024281 IP 10.42.0.3.55600 > 10.42.2.3.80: Flags [S], seq 3438906783, win 56460, options [mss 9410,…], length 0
```

```show
title: cli knocks, w2 answers "refused"
text: Simulated. The policy is enforced on the node of the protected pod, so cli's SYN crosses the whole fabric before it is rejected.
start:
  ports:
    w2:eth1: {text: "db: ingress policy", tone: warn}
simulate:
  - caption: cli sends a SYN for the db Service. cp translates the ClusterIP to db's pod address 10.42.2.3 and sends it through the overlay; nothing on cp checks policies for traffic cli sends, because no policy selects cli.
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "SYN 10.42.0.3 → 10.42.2.3:80", color: "#1c7ed6"}
  - caption: On w2 the SYN is forwarded towards db's veth. KUBE-ROUTER-FORWARD sends it into db's pod chain, which runs the db-allow-frontend chain.
  - caption: The source 10.42.0.3 is not in the policy's source ipset (only fe's 10.42.1.4 is), so no rule marks it. The pod chain logs it to NFLOG group 100 and rejects it.
    ports: {w2:eth1: {text: "db: REJECT", tone: bad}}
  - caption: REJECT answers with an ICMP port unreachable, which travels back through the overlay. cli's SYN is sent once more about a second later and rejected the same way; then wget reports "Connection refused" instead of waiting for its 2-second timeout.
    send:
      - {path: [w2, leaf2, spine1, leaf1, cp], label: "ICMP port unreachable", color: "#c92a2a"}
  - caption: fe's SYN has source 10.42.1.4, which is in the source ipset, and port 80, so the policy chain marks it allowed and it reaches db. The reply is let through as an established connection.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "SYN 10.42.1.4 → 10.42.2.3:80", color: "#2b8a3e"}
```

Now read what kube-router wrote on w2:

| Command, argument | What it does |
|---|---|
| `iptables-save -t filter` | the rules of the `filter` table, where kube-router puts its chains |
| `grep db-allow-frontend` | the policy's own rules: their comments name the policy |
| `grep 'POD name:db '` | db's pod chain (with the space, so `db-…` pods don't match) |
| `ipset list`, `grep -A8 '^Name: KUBE-SRC'` | every ipset with its header and members; keep each source set's name line and the 8 lines after it |

```bash on:w2
iptables-save -t filter | grep db-allow-frontend
iptables-save -t filter | grep 'POD name:db '
ipset list | grep -A8 '^Name: KUBE-SRC'
```

(Trimmed to the policy chain's mark and log rules, and the pod chain's jump to it and its last two rules; your chain names will differ.)

```text
-A KUBE-NWPLCY-CP5UR2ZFIA5ANJD2 -p tcp -m comment --comment "rule to ACCEPT traffic from source pods to dest pods selected by policy name db-allow-frontend namespace default" -m set --match-set KUBE-SRC-DE7UOW7PT6MINVOR src -m set --match-set KUBE-DST-GRCTTCGMERT6AL5D dst -m tcp --dport 80 -j MARK --set-xmark 0x10000/0x10000
-A KUBE-NWPLCY-CP5UR2ZFIA5ANJD2 -m comment --comment "rule to log dropped traffic" -m limit --limit 10/min --limit-burst 10 -m mark ! --mark 0x10000/0x10000 -j NFLOG --nflog-prefix "DROP by policy default/db-allow-frontend" --nflog-group 100
-A KUBE-POD-FW-3EOSUKU2GLFMQBFP -d 10.42.2.3/32 -m comment --comment "run through nw policy db-allow-frontend" -j KUBE-NWPLCY-CP5UR2ZFIA5ANJD2
-A KUBE-POD-FW-3EOSUKU2GLFMQBFP -m comment --comment "rule to log dropped traffic POD name:db namespace: default" -m mark ! --mark 0x10000/0x10000 -m limit --limit 10/min --limit-burst 10 -j NFLOG --nflog-group 100
-A KUBE-POD-FW-3EOSUKU2GLFMQBFP -m comment --comment "rule to REJECT traffic destined for POD name:db namespace: default" -m mark ! --mark 0x10000/0x10000 -j REJECT --reject-with icmp-port-unreachable
Name: KUBE-SRC-DE7UOW7PT6MINVOR
Type: hash:ip
…
Number of entries: 1
Members:
10.42.1.4 timeout 0
```

### What happened

`cli`'s SYN crossed the fabric and was rejected on w2, the node where `db` lives. Ingress
policy is enforced in front of the protected pod, as close to it as possible. The policy chain
matched three things: source in ipset `KUBE-SRC-…` (the frontend pods: `10.42.1.4`), destination
in `KUBE-DST-…` (the db pods: `10.42.2.3`), and TCP port 80. Only then does it set the "allowed"
mark.

Everything unmarked is logged (at most 10 a minute, so logging can't flood the node) and
rejected with an Internet Control Message Protocol (ICMP) port unreachable, which is why `wget`
says "Connection refused" instead of hanging.

Each SYN appears twice in the log because two rules log it, the policy's chain and the pod's
chain. And there are two SYNs, with the same sequence number about one second apart: in every
attempt checked for this lab, cli sent its SYN once more although the first unreachable had
reached it, and `wget` gave up after the second one, about a second after it started.

`fe` passed because its address is in the source ipset. Delete `fe` and start another pod labeled
`role: frontend`, and kube-router adds the new address to the ipset within a second or two: the
rule follows the label, not the address.

```quiz
question: "db is protected by an ingress policy and cli is not allowed. Where is cli's SYN rejected?"
choices:
  - text: "On cp, before it enters the overlay"
    why: "No policy selects cli, so nothing on cp checks the traffic cli sends."
  - text: "On w2, in db's pod chain, after crossing the fabric"
    correct: true
    why: "Ingress rules are enforced on the destination pod's node, so the SYN travels all the way and is rejected there."
  - text: "On leaf2, which receives the policy from the API server"
    why: "Routers know nothing about NetworkPolicy; only the nodes' policy controllers enforce it."
```

## Part 2 — Limit what the frontend may send

Ingress policies protect a pod from others. Egress policies limit what a pod may do if an attacker
takes it over: a hacked frontend shouldn't be able to scan the cluster.

**Predict.** You allow `fe` to send only to `db` on TCP port 80. Then `fe` runs `wget http://db/`.
Does it work?

### What if the egress policy forgets DNS?

Try exactly that first: the policy below without its second rule.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: fe-egress
spec:
  podSelector:
    matchLabels: {role: frontend}
  policyTypes: [Egress]
  egress:
    - to:
        - podSelector:
            matchLabels: {app: db}
      ports:
        - {protocol: TCP, port: 80}
YAML
kubectl exec fe -- wget -qO- -T2 http://db/
kubectl exec fe -- nslookup -timeout=2 db
```

(`-timeout=2` makes BusyBox's `nslookup` wait 2 seconds for each answer.)

```text
wget: bad address 'db'
command terminated with exit code 1
;; connection timed out; no servers could be reached

nslookup: write to '10.43.0.10': Connection refused
command terminated with exit code 1
```

The connection to `db` would be allowed, but `fe` never gets that far: it can't resolve the name.
The Domain Name System (DNS) query, destination CoreDNS, is egress traffic too, and nothing allows it.

```mermaid
flowchart LR
    fe["fe (role=frontend)"] -->|"TCP 80 ✔"| db["db (app=db)"]
    fe -->|"UDP/TCP 53 ✔ (Task 2)"| dns["CoreDNS (kube-system, k8s-app=kube-dns)"]
    fe -->|"anything else ✘"| web["web pods, Internet, ..."]
```

**Task 2.** Replace `fe-egress` with the full policy, which also allows DNS on port 53 to the
CoreDNS pods in namespace `kube-system`.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: fe-egress
spec:
  podSelector:
    matchLabels: {role: frontend}
  policyTypes: [Egress]
  egress:
    - to:
        - podSelector:
            matchLabels: {app: db}
      ports:
        - {protocol: TCP, port: 80}
    - to:
        - namespaceSelector:
            matchLabels: {kubernetes.io/metadata.name: kube-system}
          podSelector:
            matchLabels: {k8s-app: kube-dns}
      ports:
        - {protocol: UDP, port: 53}
        - {protocol: TCP, port: 53}
YAML
kubectl exec fe -- wget -qO- -T2 http://db/
kubectl exec fe -- wget -qO- -T2 http://web/
```

```text
db
wget: can't connect to remote host (10.43.198.167): Connection refused
command terminated with exit code 1
```

```show
title: fe's egress policy, checked on w1
text: Simulated. Egress policy is enforced on the node of the sending pod, before the packet enters the overlay.
start:
  ports:
    w1:eth1: {text: "fe: egress policy", tone: warn}
simulate:
  - caption: fe asks CoreDNS for db. The query matches the second rule (UDP 53 to a kube-dns pod) and leaves w1.
    send:
      - {path: [w1, leaf1, cp], label: "DNS query: db", color: "#2b8a3e"}
  - caption: fe connects to db's address on TCP 80. It matches the first rule and crosses the fabric towards w2, where db's ingress policy also allows it.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "SYN → db :80", color: "#2b8a3e"}
  - caption: fe tries the web Service. After kube-proxy translates the ClusterIP, the destination is a web pod, which no egress rule allows, so w1 rejects it before it is sent.
    send:
      - {path: [w1, leaf1], label: "SYN → web :80", color: "#c92a2a", drop: "egress not allowed"}
```

### What happened

`fe` resolves `db` again and reaches it, but its connection to `web` is refused, this time on w1,
the sending pod's node: kube-router runs egress rules in the pod chain of the source pod.

Note what
the rules match: pod addresses, after kube-proxy's Destination NAT (DNAT), the Network Address Translation it does for Services. A policy never sees the Service's
ClusterIP; it sees the pod behind it. That's why the DNS rule names the CoreDNS **pods**
(`k8s-app: kube-dns` in `kube-system`), not the `10.43.0.10` address.

Forgetting DNS is the most
common egress-policy outage in real clusters.

```quiz
question: "fe-egress allows only TCP 80 to db. Why does wget http://db/ fail?"
choices:
  - text: "The DNS query for db is egress traffic too, and no rule allows UDP 53 to CoreDNS"
    correct: true
    why: "fe can't resolve the name, so it never tries the allowed connection: 'bad address db'."
  - text: "Egress rules match the Service ClusterIP, not the db pod"
    why: "Policies see addresses after DNAT, so the db pod's address matches the first rule."
  - text: "db's ingress policy blocks fe once fe has an egress policy"
    why: "Policies only add allowed traffic; fe still matches db-allow-frontend."
```

<details class="deeper"><summary>Going deeper: ipsets, sync loops, and how other engines match</summary>

Every policy engine has to turn "pods with this label" into something every packet can be checked against quickly.

**kube-router.** An ipset of type `hash:ip` is a hash table in the kernel; `-m set --match-set KUBE-SRC-… src` checks one packet against it in roughly constant time, however many pods it holds. kube-router updates the sets when it sees pod, namespace or policy events, and also rebuilds everything on a periodic full sync (the `--iptables-sync-period` option), which repairs rules someone deleted by hand.

**Calico** (iptables or nftables mode) works the same way with its own chains and ipsets; in its eBPF mode it attaches programs to each pod's veth.

**Cilium** doesn't match addresses at all. It gives every distinct label set a numeric **security identity**, and its eBPF programs look up "may identity A reach identity B on this port" in a map. Across nodes in tunnel mode, Cilium carries the source pod's identity in the encapsulation header (Virtual Extensible Local Area Network, VXLAN, or Geneve), so the receiving node knows who sent a packet without looking up its address.

**What the difference means in practice.** Address-based engines briefly lag behind: a new pod's address is in the ipset only once the agent has processed the event, so its first connections can be rejected. Identity-based engines have the same lag for new identities, but changes to existing label sets don't touch the data path.

</details>

## Part 3 — A namespace that starts closed

**Why.** Parts 1 and 2 protected pods one at a time, after the fact: everything stayed open until
someone wrote a policy for it. A new team's namespace is safer the other way round. It starts with
nothing allowed, and every rule that opens it is one someone asked for and can explain. A pod added
later, which nobody wrote a policy for, then gets nothing instead of everything.

**How.** Three kinds of rule build it:

- **Default deny.** A policy with `podSelector: {}` selects every pod in its namespace, and with
  `policyTypes: [Ingress, Egress]` and no rules at all, it isolates all of them in both directions
  and allows nothing. It is the namespace-wide form of "selected means default deny" from the
  Concepts.
- **A namespace-wide DNS allow.** Default deny blocks egress, and egress includes DNS (Part 2), so
  without one more rule no pod in the namespace can resolve a name. A second policy, also with
  `podSelector: {}`, allows egress to the CoreDNS pods on User Datagram Protocol (UDP) and TCP port 53, for every pod at
  once.
  It names them as in Part 2: `namespaceSelector` on the label `kubernetes.io/metadata.name`, which
  the control plane puts on every namespace with the namespace's name as its value, together with
  `podSelector` `k8s-app: kube-dns`, in one peer (AND).
- **Allow one other namespace.** A peer with only a `namespaceSelector` matches every pod in the
  namespaces it selects. kube-router turns it into an ipset of the addresses of all pods in those
  namespaces, and keeps it up to date as pods come and go there.

Policies add up as a union, so the deny and the allows don't fight: `default-deny` contributes
nothing, and each allow adds its own paths.

kube-router REJECTs what no policy allows (Part 1), and from this lab's pods `wget` reports
"Connection refused" at once. (A Service with no endpoints, in `platform-kubernetes-services`, made
the same `wget` wait for its timeout instead.) To be sure a refusal is a policy's, try the same
Service from a pod a policy allows, and read the NFLOG group on the protected pod's node.

```show
title: Namespace ledger, closed and opened
text: "Simulated. books on w2, visitor (namespace guest) on w1, cli (namespace default) on cp; after Task 3, then Task 4."
start:
  ports:
    w2:eth1: {text: "ledger: deny all", tone: warn}
simulate:
  - caption: default-deny selects every pod in ledger, books included, for Ingress and Egress, and allows nothing. allow-dns, which also selects every pod, allows their queries to the CoreDNS pods on port 53, so books can still resolve names.
  - caption: books connects to the web Service. kube-proxy on w2 translates the ClusterIP to a web pod, and no rule allows that egress, so books' own pod chain on w2 rejects it before it leaves the node.
    send:
      - {path: [w2, leaf2], label: "SYN books → web pod :80", color: "#c92a2a", drop: "egress denied"}
  - caption: visitor, in namespace guest, connects to books. Nothing on w1 checks it, since no policy selects visitor; on w2, books' pod chain finds no rule that allows it, and rejects it.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "SYN visitor → books :80", color: "#c92a2a", drop: "ingress denied"}
  - caption: Task 4 adds books-from-default. cli's address is in the ipset of namespace default's pods, so books' pod chain marks its SYN allowed. visitor is still refused.
    ports: {w2:eth1: {text: "books: from default", tone: ok}}
    send:
      - {path: [cp, leaf1, spine1, leaf2, w2], label: "SYN cli → books :80", color: "#2b8a3e"}
```

**Predict.** The namespace `ledger` has only `default-deny` so far, no DNS allow. What does
`nslookup web.default.svc.cluster.local` from `books` print, and why? And once DNS is allowed, can
`cli`, in namespace `default`, which no policy selects, reach `books`?

**Task 3.** Create namespaces `ledger` and `guest`, pod `books` (app=books) on w2 behind Service
`books`, pod `visitor` on w1, and in `ledger` the policies `default-deny` and `allow-dns`.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Namespace
metadata:
  name: ledger
---
apiVersion: v1
kind: Namespace
metadata:
  name: guest
---
apiVersion: v1
kind: Pod
metadata:
  name: books
  namespace: ledger
  labels: {app: books}
spec:
  nodeName: w2
  containers:
    - name: books
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo books > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: books
  namespace: ledger
spec:
  selector: {app: books}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata:
  name: visitor
  namespace: guest
spec:
  nodeName: w1
  containers:
    - name: visitor
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny
  namespace: ledger
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: ledger
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector:
            matchLabels: {kubernetes.io/metadata.name: kube-system}
          podSelector:
            matchLabels: {k8s-app: kube-dns}
      ports:
        - {protocol: UDP, port: 53}
        - {protocol: TCP, port: 53}
YAML
kubectl -n ledger wait --for=condition=Ready pod/books
kubectl -n guest wait --for=condition=Ready pod/visitor
```

Then try every direction. `-n ledger` before `exec` runs the command in a pod of namespace `ledger`.
From another namespace, a Service's short name needs its namespace: `books.ledger`, which the search
list completes to `books.ledger.svc.cluster.local`.

```bash on:cp
kubectl -n ledger get networkpolicy
kubectl -n ledger exec books -- nslookup web.default.svc.cluster.local
kubectl -n ledger exec books -- wget -qO- -T2 http://web.default/
kubectl -n guest exec visitor -- wget -qO- -T2 http://books.ledger/
kubectl exec cli -- wget -qO- -T2 http://books.ledger/
```

```text
NAME           POD-SELECTOR   AGE
allow-dns      <none>         3m17s
default-deny   <none>         3m17s
Server:		10.43.0.10
Address:	10.43.0.10:53

Name:	web.default.svc.cluster.local
Address: 10.43.72.156
wget: can't connect to remote host (10.43.72.156): Connection refused
command terminated with exit code 1
wget: can't connect to remote host (10.43.25.46): Connection refused
command terminated with exit code 1
wget: can't connect to remote host (10.43.25.46): Connection refused
command terminated with exit code 1
```

**Task 4.** Let pods in namespace `default` reach `books` on TCP port 80, and nobody else.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: books-from-default
  namespace: ledger
spec:
  podSelector:
    matchLabels: {app: books}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector:
            matchLabels: {kubernetes.io/metadata.name: default}
      ports:
        - {protocol: TCP, port: 80}
YAML
kubectl exec cli -- wget -qO- -T2 http://books.ledger/
kubectl -n guest exec visitor -- wget -qO- -T2 http://books.ledger/
```

```text
books
wget: can't connect to remote host (10.43.25.46): Connection refused
command terminated with exit code 1
```

On w2, the node of `books`, the new policy's chain and its source set. kube-router names the sets by
a hash, so find the chain's rule first; the `--match-set KUBE-SRC-… src` in it is the set to read
(`ipset list <name>` prints one set).

```bash on:w2
iptables-save -t filter | grep books-from-default
ipset list | grep -A12 '^Name: KUBE-SRC'
```

```text
-A KUBE-NWPLCY-AVZULWNPO27H2E6N -p tcp -m comment --comment "ledger/books-from-default ingress pods" -m set --match-set KUBE-SRC-7AJ43V2UK5AB5672 src -m set --match-set KUBE-DST-YPYMVNOWQAFY2LCH dst -m tcp --dport 80 -j MARK --set-xmark 0x10000/0x10000
-A KUBE-NWPLCY-AVZULWNPO27H2E6N -p tcp -m comment --comment "ledger/books-from-default ingress pods" -m set --match-set KUBE-SRC-7AJ43V2UK5AB5672 src -m set --match-set KUBE-DST-YPYMVNOWQAFY2LCH dst -m tcp --dport 80 -m mark --mark 0x10000/0x10000 -j RETURN
-A KUBE-NWPLCY-AVZULWNPO27H2E6N -m comment --comment "rule to log dropped traffic" -m limit --limit 10/min --limit-burst 10 -m mark ! --mark 0x10000/0x10000 -j NFLOG --nflog-prefix "DROP by policy ledger/books-from-default" --nflog-group 100
-A KUBE-POD-FW-Z5Q4CK46G6BZ5SF5 -d 10.42.2.6/32 -m comment --comment "ledger/books-from-default policy" -j KUBE-NWPLCY-AVZULWNPO27H2E6N
…
Name: KUBE-SRC-7AJ43V2UK5AB5672
Type: hash:ip
Revision: 6
Header: family inet hashsize 1024 maxelem 65536 timeout 0 bucketsize 12 initval 0xeaf7e4a2
Size in memory: 728
References: 2
Number of entries: 8
Members:
10.42.2.5 timeout 0
10.42.1.3 timeout 0
10.42.2.3 timeout 0
10.42.2.2 timeout 0
10.42.1.4 timeout 0
…
```

### What happened

With only `default-deny`, `books` could not resolve a name either: its query is egress like any
other, as `fe`'s was in Part 2. `allow-dns` gave every pod in `ledger` its names back and nothing
else: `books` resolved `web` (`10.43.72.156`) but was refused when it connected.

Ingress was closed too: `visitor` and, until Task 4, `cli` were
refused by `books`' pod chain on w2, although nothing restricts what they send.

`books-from-default` opened one door. Its `namespaceSelector` matched namespace `default` by its
label, and kube-router filled the rule's source set, `KUBE-SRC-7AJ43V2UK5AB5672`, with the addresses
of the pods in `default`: 8 entries (the `grep` cut the list short), `fe`'s `10.42.1.4` among them.
The pod chain of `books` (`-d 10.42.2.6/32`) runs the policy's chain for every packet to it.
`visitor`, in `guest`, is still refused.

The door is wide: any pod created in `default` gets in. A
`podSelector` in the same peer (one dash, AND) would narrow it.

```quiz
question: "Namespace ledger has default-deny (podSelector {}, Ingress and Egress, no rules) and nothing else. Why does nslookup from books fail?"
choices:
  - text: "The DNS query to CoreDNS is egress from books, and no policy allows it"
    correct: true
    why: "default-deny isolates every pod in ledger for egress too; a separate rule must allow port 53 to the CoreDNS pods."
  - text: "CoreDNS refuses queries from namespaces that have a default deny"
    why: "CoreDNS knows nothing about policies; the query never leaves books' node."
  - text: "Default deny blocks only ingress, so the answer can't come back"
    why: "With policyTypes Egress listed it blocks egress too; and replies to an allowed query are always let through."
```

```quiz
question: "books-from-default allows a namespaceSelector for default. Which pods can now connect to books on TCP 80?"
choices:
  - text: "Only cli, since it is the only pod that tried"
    why: "The rule names a namespace, not a pod: every pod in default matches, now and in the future."
  - text: "Every pod in namespace default, and no pod in guest"
    correct: true
    why: "A peer with only a namespaceSelector matches all pods in the selected namespaces; guest isn't selected."
  - text: "Every pod in the cluster, since the policy has no podSelector in its peer"
    why: "The namespaceSelector limits the peer to namespace default; an empty from list would be needed to match every source."
```

## Part 4 — Address ranges with a hole: ipBlock and except

**Why.** Not everything a pod talks to is a pod. `books` sends its backups to a server on rack 1's
LAN, outside the cluster's pod network, and must never open connections into the users' LAN, where
`client` sits. Pods have no labels to select outside machines by; addresses are all there is.

**How.** An `ipBlock` peer matches a source or destination address range, `cidr`, and `except` cuts
ranges out of it. The Kubernetes documentation says to use it for addresses outside the cluster,
since pod addresses change. kube-router builds an ipset of type `hash:net` (a set of ranges) for the
peer, with the `cidr` as an entry and each `except` range as an entry with the option `nomatch`: a
lookup takes the most specific entry that contains the address, and a `nomatch` entry answers "not in
the set".

In this lab the address plan from the IP Address Management (IPAM) table gives the ranges:

| Range | What is there |
|---|---|
| `192.168.1.0/24` | rack 1's server LAN: cp `192.168.1.10`, w1 `192.168.1.11` |
| `192.168.2.0/24` | rack 2's server LAN: w2 `192.168.2.12` |
| `192.168.20.0/24` | the users' LAN: client `192.168.20.100` |

So the rule is: to `192.168.0.0/16` except `192.168.20.0/24`, on TCP port 8080. kube-router checks
egress in the pod's chain while the destination is still the real address; flannel's source NAT
comes after. The backup server is a pod with `hostNetwork: true` on w1, so it answers on w1's own
address, `192.168.1.11`. Policy for such pods is undefined in the documentation, and kube-router
skips them, so `default-deny` doesn't touch `backup`.

```show
title: books, the server LANs and the users' LAN
text: "Simulated. After Task 5: books on w2, backup on w1's own address 192.168.1.11:8080, and a web server on client 192.168.20.100:8080."
start:
  ports:
    w2:eth1: {text: "books: egress", tone: warn}
simulate:
  - caption: books connects to 192.168.1.11:8080. The destination is in 192.168.0.0/16 and not in 192.168.20.0/24, so books-egress-lan allows it, and it crosses the fabric to backup on w1.
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "SYN → 192.168.1.11:8080", color: "#2b8a3e"}
  - caption: books connects to client, 192.168.20.100:8080. The address is in the cidr, but also in the except range, so the set answers no match; no other rule allows it, and books' pod chain on w2 rejects it.
    send:
      - {path: [w2, leaf2], label: "SYN → 192.168.20.100:8080", color: "#c92a2a", drop: "except 192.168.20.0/24"}
  - caption: cli, in namespace default, has no policy at all, so the same server answers it. The block is books' egress rule, not anything on client's side.
    send:
      - {path: [cp, leaf1, spine1, leaf2, client], label: "SYN → 192.168.20.100:8080", color: "#2b8a3e"}
```

**Predict.** `books-egress-lan` allows `192.168.0.0/16` except `192.168.20.0/24`, on TCP 8080. Can
`books` reach `192.168.1.11:8080`? `192.168.20.100:8080`? And `192.168.2.12` on port 80?

**Task 5.** Start a web server on `client` and pod `backup` on w1, then let `books` send to the
server LANs on TCP 8080, but not to the users' LAN.

On `client`, Python's built-in web server serves the current folder: `http.server 8080` on port 8080,
`--bind 192.168.20.100` on that address only. `setsid nohup … &` starts it in the background, detached
from your shell.

```bash on:client
mkdir -p /srv/client && echo client > /srv/client/index.html
cd /srv/client && setsid nohup python3 -m http.server 8080 --bind 192.168.20.100 >/var/log/client-web.log 2>&1 </dev/null &
```

On cp, pod `backup` with `hostNetwork: true`, so its web server (BusyBox `httpd -p 8080`) listens on
w1's own addresses, and the policy:

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: backup
  namespace: ledger
spec:
  nodeName: w1
  hostNetwork: true
  containers:
    - name: backup
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo backup > /www/index.html && exec httpd -f -p 8080 -h /www"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: books-egress-lan
  namespace: ledger
spec:
  podSelector:
    matchLabels: {app: books}
  policyTypes: [Egress]
  egress:
    - to:
        - ipBlock:
            cidr: 192.168.0.0/16
            except: [192.168.20.0/24]
      ports:
        - {protocol: TCP, port: 8080}
YAML
kubectl -n ledger wait --for=condition=Ready pod/backup
kubectl -n ledger exec books -- wget -qO- -T2 http://192.168.1.11:8080/
kubectl -n ledger exec books -- wget -qO- -T2 http://192.168.20.100:8080/
kubectl exec cli -- wget -qO- -T2 http://192.168.20.100:8080/
```

```text
backup
wget: can't connect to remote host (192.168.20.100): Connection refused
command terminated with exit code 1
client
```

The set behind the rule, on w2. `grep -B7 nomatch` keeps each line with `nomatch` and the 7 lines
before it, which reach back to the set's name:

```bash on:w2
iptables-save -t filter | grep books-egress-lan
ipset list | grep -B7 nomatch
```

```text
-A KUBE-NWPLCY-TV5R2MJIKZAPHVYK -p tcp -m comment --comment "ledger/books-egress-lan egress cidr" -m set --match-set KUBE-SRC-LCS25TCBEFBOC5LS src -m set --match-set KUBE-DST-76ZAJZ5IO46URG6O dst -m tcp --dport 8080 -j MARK --set-xmark 0x10000/0x10000
-A KUBE-NWPLCY-TV5R2MJIKZAPHVYK -p tcp -m comment --comment "ledger/books-egress-lan egress cidr" -m set --match-set KUBE-SRC-LCS25TCBEFBOC5LS src -m set --match-set KUBE-DST-76ZAJZ5IO46URG6O dst -m tcp --dport 8080 -m mark --mark 0x10000/0x10000 -j RETURN
-A KUBE-NWPLCY-TV5R2MJIKZAPHVYK -m comment --comment "rule to log dropped traffic" -m limit --limit 10/min --limit-burst 10 -m mark ! --mark 0x10000/0x10000 -j NFLOG --nflog-prefix "DROP by policy ledger/books-egress-lan" --nflog-group 100
-A KUBE-POD-FW-T3F3JV2I5TR62JC5 -s 10.42.2.6/32 -m comment --comment "ledger/books-egress-lan policy" -j KUBE-NWPLCY-TV5R2MJIKZAPHVYK
Revision: 7
Header: family inet hashsize 1024 maxelem 65536 timeout 0 bucketsize 12 initval 0x6efa87f3
Size in memory: 584
References: 2
Number of entries: 2
Members:
192.168.0.0/16 timeout 0
192.168.20.0/24 timeout 0 nomatch
```

### What happened

`books` reached `backup`: `192.168.1.11` is inside `192.168.0.0/16` and outside the hole.
`client`'s server was refused, while `cli` reached it, so the refusal came from `books`' own egress
rule on w2. The set shows how: `192.168.0.0/16` as an entry, and `192.168.20.0/24` with `nomatch`,
the more specific, so the users' LAN falls out of the set. As for `192.168.2.12` on port 80: the
rule allows only port 8080, so no rule would allow it.

And the rule can't say "the backup server": if it moves, the policy
must change with it.

```quiz
question: "books-egress-lan allows 192.168.0.0/16 except 192.168.20.0/24, TCP 8080. books connects to 192.168.20.100:8080. What happens?"
choices:
  - text: "It is allowed, because 192.168.20.100 is inside 192.168.0.0/16"
    why: "except removes 192.168.20.0/24 from the cidr; kube-router stores it as a nomatch entry, which wins as the more specific range."
  - text: "It is refused on w2 by books' egress rules, before the packet leaves the node"
    correct: true
    why: "No rule allows the address, so books' pod chain on w2, books' node, rejects it; client's server never sees it."
  - text: "It is refused by client, which has no route back to the pod network"
    why: "client answers cli, which comes through the same NAT; the packet from books never got that far."
```

## Implementation notes

- kube-router's `KUBE-NWPLCY-DEFAULT` chain accepts three ICMP types (echo request, destination
  unreachable, time exceeded) and marks everything else allowed, but a pod chain runs it only for a
  direction no policy covers. `db` is selected for ingress, so `ping 10.42.2.3` gets no answer, even
  from `fe`; `ping` to a `web` pod, which no policy selects, still works.
- The nodes use the nf_tables back end of iptables. `iptables -L` on a chain kube-router wrote with
  newer match types can answer "incompatible, use 'nft' tool"; `iptables-save` and
  `nft list ruleset` both work.
- Traffic sent by the node itself to its own pods is always allowed (`--src-type LOCAL`), so the
  kubelet's health checks keep working under any policy.
## Summary

- With no policy, every pod can reach every pod. Once a policy selects a pod for a direction, only what some policy allows in that direction gets through.
- Policies only add allowed traffic and combine as a union, so their order doesn't matter and there is no deny rule. Replies to an allowed connection always pass.
- A policy names pods by label. You saw kube-router keep the matching pod addresses in ipsets, so a new frontend pod changes a set, not a rule.
- Ingress is enforced on the receiving pod's node and egress on the sending pod's node. A rejected packet is logged, and in this lab the client was refused instead of left waiting.
- Policies see the pod's address, not the Service's, because they run after kube-proxy has rewritten the destination.
- An egress policy must allow DNS to the CoreDNS pods, or a pod can't look up the name of a server it is allowed to reach.
- A default deny closes a whole namespace, for pods added later too. You then opened it rule by rule: DNS for every pod, and one other namespace.
- An address block is for machines outside the cluster, which have no labels. Its exceptions cut ranges out of it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| NetworkPolicy | An object that says which traffic the pods it selects may receive or send | Concepts for this lab |
| Ingress, egress | Connections a pod receives, and connections it opens | Concepts for this lab |
| Isolated pod | A pod some policy selects, so that everything not allowed is denied | Concepts for this lab |
| Peer | Who a rule allows, chosen by pod labels, namespace labels or an address block | Concepts for this lab |
| kube-router | The policy controller k3s ships, which turns policies into rules and ipsets on each node | Concepts for this lab |
| ipset | A kernel hash table of addresses or ranges that one rule can check | Concepts for this lab |
| Pod chain | The chain that is one pod's firewall: established connections, its policies, then log and reject | Concepts for this lab |
| Default deny | A policy that selects every pod in a namespace and allows nothing | Part 3 — A namespace that starts closed |
| Address block | An allowed address range, with exceptions cut out of it | Part 4 — Address ranges with a hole: ipBlock and except |

## Verify
```console
labctl check platform-kubernetes-network-policy
```

## Security lens

- A policy only protects pods it selects; a new app with a typo in its label is wide open. Start
  every namespace from a default deny (Part 3), so a pod nobody thought about gets nothing.
- The log group is your intrusion alarm: `tcpdump -nni nflog:100` on a node shows every rejected
  connection attempt, with its source pod address.
- An attacker on a node itself bypasses all of this (node-originated traffic is allowed); policy
  is a pod-to-pod control, not a node hardening tool.

## Further consideration

1. Policies are enforced at both ends: egress on the sender's node, ingress on the receiver's.
   What happens to a connection that one side's policy allows and the other's doesn't, and where
   would you look first?
2. NetworkPolicy matches pod labels and ports (Layer 4), not Hypertext Transfer Protocol (HTTP) paths or host names. Which
   threats does that leave open, and what would a service mesh or a Layer 7 policy (Cilium) add?
3. `books-from-default` trusts every pod in namespace `default`. Who can create pods there, and how
   would you narrow the rule to the pods that really need `books`?
4. An `ipBlock` for an outside range works only while the outside addresses stay where they are.
   What changes for egress rules when a partner moves to a cloud service whose addresses change
   every week, and what can a policy written in addresses not express?
## Reference
- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): selectors, default deny, union semantics (Concepts, Parts 1–2)
- [Kubernetes API: NetworkPolicy v1](https://kubernetes.io/docs/reference/kubernetes-api/policy-resources/network-policy-v1/): empty `ingress` allows nothing; missing or empty `from`/`to`/`ports` matches all; `podSelector` with `namespaceSelector` in one peer; `endPort` (Going deeper).
- [kube-router user guide](https://github.com/cloudnativelabs/kube-router/blob/master/docs/user-guide.md): `--iptables-sync-period` (default 5m) (Going deeper).
- [Cilium: Routing, encapsulation](https://docs.cilium.io/en/stable/network/concepts/routing/): the source security identity carried in the encapsulation metadata (Going deeper).
- [k3s: network policy](https://docs.k3s.io/networking/basic-network-options): the embedded kube-router controller (Concepts)
- [kube-router: network policy](https://www.kube-router.io/docs/how-it-works/): chains, ipsets and NFLOG logging (Part 1)
- [ipset(8)](https://ipset.netfilter.org/ipset.man.html): hash:ip and hash:net sets, the `nomatch` option for entries that exclude a range (Parts 1, 4)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-n`, `-i`; [pcap-linux: nflog](https://www.tcpdump.org/manpages/pcap-linux.7.html): reading a netfilter log group as an interface (Part 1)
- [Kubernetes: Network Policies, default policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/#default-policies): default deny all ingress and egress with `podSelector: {}`; `namespaceSelector` and the `kubernetes.io/metadata.name` label; `ipBlock` with `except`; behavior for hostNetwork pods undefined (Parts 3, 4)
- [kube-router `pkg/controllers/netpol/policy.go`](https://github.com/cloudnativelabs/kube-router/blob/master/pkg/controllers/netpol/policy.go): namespaceSelector peers (`evalPodPeer`) and `ipBlock.except`, added to the peer's set with `nomatch` (`evalIPBlockPeer`) (Parts 3, 4)
- [kube-router `pkg/controllers/netpol/utils.go`](https://github.com/cloudnativelabs/kube-router/blob/master/pkg/controllers/netpol/utils.go): `isNetPolActionable` skips hostNetwork pods (Part 4)
- Brendan Burns, Brian Grant, David Oppenheimer, Eric Brewer and John Wilkes, [Borg, Omega, and Kubernetes](https://research.google/pubs/borg-omega-and-kubernetes/), ACM Queue, January–February 2016: labels and label selectors instead of Borg's numbered task vectors (Concepts).
- [Kubernetes: Network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): policies are additive and order doesn't matter; both egress and ingress must allow a connection; "What you can't do with network policies" (no explicit deny, no logging, no default policies); policies applied eventually (Concepts).
- [Kubernetes 1.7 release blog](https://kubernetes.io/blog/2017/06/kubernetes-1-7-security-hardening-stateful-application-extensibility-updates/) (June 30, 2017): the NetworkPolicy API promoted to stable (Introduction).
- [kube-router blog: Enforcing Kubernetes network policies with iptables and ipset](https://cloudnativelabs.github.io/post/2017-05-1-kube-network-policies/) (May 3, 2017): per-pair rules blow up the chain; ipsets for a data path that scales (Concepts).
- [kube-router README, "Network Policy Controller"](https://github.com/cloudnativelabs/kube-router#network-policy-controller----run-firewall): ipsets with iptables for as little performance impact as possible (Concepts).
