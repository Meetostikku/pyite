# NetworkPolicy: a firewall that follows labels

## Scenario

The shop adds a database. Right now any pod can reach any other: `cli`, a test pod, could talk to
the database as easily as the frontend can. In this lab you lock the database down so only
frontend pods reach it, then limit what the frontend itself may send, and watch the policy engine
reject what you didn't allow.

| Node | Role | Address | Pods in this lab (yours may differ) |
|---|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31`, `10.0.2.1/31` | — |
| `leaf1` | rack 1 leaf, AS 65101 | `192.168.1.1/24` br0 | — |
| `leaf2` | rack 2 leaf, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | — |
| `cp` | control plane | `192.168.1.10/24` eth1 | `cli` 10.42.0.3, CoreDNS |
| `w1` | worker, rack 1 | `192.168.1.11/24` eth1 | `fe` (role=frontend) 10.42.1.4, a `web` pod |
| `w2` | worker, rack 2 | `192.168.2.12/24` eth1 | `db` (app=db) 10.42.2.3, a `web` pod |
| `client` | outside the cluster | `192.168.20.100/24` eth1 | — |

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

**Selected means default deny.** A pod that no policy selects is wide open. The moment one policy
selects a pod for `Ingress`, every inbound connection is denied unless some policy allows it; the
same for `Egress`. Policies only ever **add** allowed traffic, and they combine as a union, so there
is no order and no "deny" rule. Replies to an allowed connection are always allowed: the policy is
stateful, built on the connection tracker (conntrack) from `platform-kubernetes-services`.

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

<details class="deeper"><summary>Going deeper: selector rules that trip people up</summary>

Most broken policies are valid YAML Ain't Markup Language (YAML) that means something other than what its author intended. Five rules from the NetworkPolicy specification cover nearly all of them.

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
Synchronise (SYN) segment, even reach w2, or is
it stopped on cp, where `cli` runs?

**Task 1.** Create pod `db` on w2 behind Service `db`, pod `fe` (role=frontend) on w1, and the
policy `db-allow-frontend`.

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
log group 100, which `tcpdump` can read like an interface. Start this on w2, then repeat the `cli`
request:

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
mark. Everything unmarked is logged (at most 10 a minute, so logging can't flood the node) and
rejected with an Internet Control Message Protocol (ICMP) port unreachable, which is why `wget`
says "Connection refused" instead of hanging.

Each SYN appears twice in the log because two rules log it, the policy's chain and the pod's
chain. And there are two SYNs, with the same sequence number about one second apart: in every
attempt checked for this lab, cli sent its SYN once more although the first unreachable had
reached it, and `wget` gave up after the second one, about a second after it started.

`fe` passed because its address is in the source ipset. Delete `fe` and start another pod labelled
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
the sending pod's node: kube-router runs egress rules in the pod chain of the source pod. Note what
the rules match: pod addresses, after kube-proxy's Destination NAT (DNAT), the Network Address Translation it does for Services. A policy never sees the Service's
ClusterIP; it sees the pod behind it. That's why the DNS rule names the CoreDNS **pods**
(`k8s-app: kube-dns` in `kube-system`), not the `10.43.0.10` address. Forgetting DNS is the most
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

## Verify

```console
labctl check platform-kubernetes-network-policy
```

## Security lens

- A policy only protects pods it selects; a new app with a typo in its label is wide open. List
  pods no policy selects with a tool such as `kubectl get networkpolicy -A` plus the pods' labels,
  or start every namespace with a default-deny policy (`podSelector: {}`, both types).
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

## Reference

- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): selectors, default deny, union semantics (Concepts, Parts 1–2)
- [Kubernetes API: NetworkPolicy v1](https://kubernetes.io/docs/reference/kubernetes-api/policy-resources/network-policy-v1/): empty `ingress` allows nothing; missing or empty `from`/`to`/`ports` matches all; `podSelector` with `namespaceSelector` in one peer; `endPort` (Going deeper).
- [kube-router user guide](https://github.com/cloudnativelabs/kube-router/blob/master/docs/user-guide.md): `--iptables-sync-period` (default 5m) (Going deeper).
- [Cilium: Routing, encapsulation](https://docs.cilium.io/en/stable/network/concepts/routing/): the source security identity carried in the encapsulation metadata (Going deeper).
- [k3s: network policy](https://docs.k3s.io/networking/basic-network-options): the embedded kube-router controller (Concepts)
- [kube-router: network policy](https://www.kube-router.io/docs/how-it-works/): chains, ipsets and NFLOG logging (Part 1)
- [ipset(8)](https://ipset.netfilter.org/ipset.man.html): hash:ip sets (Part 1)
