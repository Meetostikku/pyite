# Zero trust with NetworkPolicy

## Introduction

**What zero trust is, and why start from closed.** The National Institute of Standards and Technology (NIST) describes zero
trust as assuming "no implicit trust granted to assets or user accounts based solely on their
physical or network location" ([NIST Special Publication
800-207](https://csrc.nist.gov/pubs/sp/800/207/final)). An open cluster does the opposite: being a
pod on the pod network is all the permission a pod needs. A default deny removes that permission,
and each policy after it states a reason to connect.

The choice also decides what your mistakes look like. Forget an allow, and somebody's request times
out and they tell you. Forget a deny in an open network, and nothing happens at all, until the wrong
person finds the gap.

Jerome Saltzer and Michael Schroeder made this argument for all protection systems in 1975 and
called it fail-safe defaults ([Saltzer and Schroeder,
1975](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)); `netpol-primer`, "NetworkPolicy:
namespaced, allow-only, additive", gives their argument in full. The cost is the work in
this lab: every flow the shop needs has to be known and written down.

**Zero trust in Kubernetes.** `netpol-primer` tells where network policy came from: Kubernetes' networking group designed NetworkPolicy in 2016 for an open pod network, and the plugins and ClusterNetworkPolicy added to it later. This lab uses only the first layer, Kubernetes NetworkPolicy, with Calico as the engine that enforces it.

NIST has since applied the idea to platforms like this one: it followed 800-207 with Special Publication 800-207A (September 2023), on zero trust for cloud-native applications across several clouds. Its keywords include "network-tier policies" and "identity-tier policies": rules on the network's addresses and ports, as in this lab, and rules on the services' own identities ([NIST SP 800-207A](https://csrc.nist.gov/pubs/sp/800/207/a/final)).

**Where this lab fits.** This is the first hands-on lab of the network policy module, and the first of the `netpol-calico` series. You close two namespaces and open each flow the security team's spec lists, with NetworkPolicy alone. `netpol-calico-tiers` then adds a rule of the security team's own that no namespace can undo, and `netpol-calico-cluster` the platform team's cluster-wide rules.

## Before you start

- `netpol-primer`: the three layers of policy this series uses (NetworkPolicy, Calico's own policy and
  tiers, and ClusterNetworkPolicy), and how a peer with two selectors is read.
- `platform-kubernetes-network-policy`: a first NetworkPolicy on a one-node cluster, for connections in
  and out, and why egress must allow name lookups.
- `calico-primer`: Calico's agent on each node, Felix, which turns policy into the node's packet filter.
- Pods, Services, namespaces and labels, and applying a manifest with kubectl.

This lab explains again everything it uses.

## Scenario

The shop runs on a three-node k3s cluster with Calico v3.33.1 as its network and policy engine.
Every pod can reach every other pod today, so a bug or a break-in in any pod reaches the payment
ledger.

The security team has written a spec: who may talk to whom, and nothing else. You close the
namespaces `shop` and `pay` and open the spec's flows one at a time.

Ports are Transmission Control Protocol (TCP) or User Datagram Protocol (UDP); names come from the
Domain Name System (DNS), served in the cluster by CoreDNS; and the application programming
interface (API) pod `api` serves the shop's data.

| Pod (namespace/name) | Labels | Node | Serves |
|---|---|---|---|
| `shop/web` | `app=web` | w1 | the frontend; a client only here |
| `shop/api` | `app=api` | w2 | `/api/items` on TCP 8080, metrics on TCP 9090 (Service `api.shop`) |
| `shop/monitor` | `app=monitor` | w1 | a client |
| `pay/ledger` | `app=ledger` | w2 | the payment ledger on TCP 8080 (Service `ledger.pay`) |
| `dev/probe` | `app=probe` | w1 | the dev team's test server on TCP 8080 (Service `probe.dev`) |
| `ops/monitor`, `ops/backup` | `app=monitor`, `app=backup` | cp | the operations team's clients |
| `orders-db` (not a pod) | — | `client`, 192.168.20.100 | a database outside the cluster on TCP 5432 |

The spec:

| From | To | Allowed |
|---|---|---|
| `shop/web` | `api` TCP 8080 | yes |
| `shop/api` | `ledger` TCP 8080 | yes |
| `ops/monitor` | `api` TCP 9090 | yes |
| `shop/api` | `orders-db` TCP 5432 | yes |
| every pod in `shop` and `pay` | CoreDNS, UDP and TCP 53 | yes |
| anything else into or out of `shop` and `pay` | | no |

The three nodes sit in two racks of a small leaf-spine fabric; this series doesn't change the fabric.

## Concepts for this lab

**Isolated or not.** A pod that no NetworkPolicy selects for a direction is not isolated in that
direction: everything is allowed. Once any policy selects it for ingress, only what some policy
allows comes in; the same holds for egress. Policies never deny. They are a union of allows, and the
order they were written in doesn't matter. A connection needs both ends to agree: the sender's egress
and the receiver's ingress. Replies to an allowed connection are always allowed.

**The parts of a policy.**

| Field | Means |
|---|---|
| `metadata.namespace` | the policy's namespace; it can select pods there only |
| `podSelector` | which pods in that namespace it selects; `{}` selects every pod |
| `policyTypes` | which directions it isolates: `Ingress`, `Egress` or both |
| `ingress[].from`, `egress[].to` | peers: a `podSelector` (same namespace), a `namespaceSelector`, both in one item, or an `ipBlock` |
| `ports` | protocol and port on the receiving pod; leave it out to allow every port |

**Who enforces it.** Kubernetes stores the policy; the network plugin enforces it. Calico's Felix, on
each node, writes a rule for every pod on that node. Ingress to `api` is enforced on w2, where `api`
runs; egress from `web` on w1.

That split is deliberate. The original design proposal defines the policy object and leaves its
implementation to the chosen networking solution ([NetworkPolicy design
proposal](https://github.com/kubernetes/design-proposals-archive/blob/main/network/network-policy.md)).
It buys you a choice of engines behind one kind of policy. It costs you a safety net: Kubernetes
stores a policy whether or not anything enforces it, so only a test shows that it works.

## Part 1 — Close the namespaces

**Why.** Zero trust starts with nothing allowed. Each flow you open after that is written down, so the
list of policies becomes the list of what the namespace may do.

```show
title: A default deny closes both directions, DNS included
text: Step through web's request to api by name before and after the two default-deny policies.
simplifies: Three pods of the lab; the Service's address translation and the replies are left out. CoreDNS runs on cp.
stage:
  nodes:
    web: {at: [40, 60], kind: host, label: "shop/web (w1)"}
    dns: {at: [420, 0], kind: host, label: "CoreDNS (cp)"}
    api: {at: [420, 180], kind: host, label: "shop/api (w2)"}
  links: [web-dns, web-api]
tables:
  policies in shop:
    columns: [policy, selects, allows]
    rows: [["(none)", "—", "everything"]]
simulate:
  - caption: No policy selects any pod in shop. web asks CoreDNS for api.shop, then connects to api.
    send: [{from: web, to: dns, label: "UDP 53 api.shop?"}, {from: web, to: api, label: "TCP 8080", at: 0.5}]
  - caption: default-deny selects every pod in shop for Ingress and Egress and allows nothing. web's own egress stops its DNS query before it leaves w1.
    tables: {policies in shop: {del: ["(none)"], set: [["default-deny", "every pod, both ways", "nothing"]]}}
    send: [{from: web, to: dns, label: "UDP 53", drop: "web's egress"}]
    ports: {web:dns: {text: denied, tone: bad}, web:api: {text: denied, tone: bad}}
  - caption: allow-dns adds an egress allow to CoreDNS's pods on UDP and TCP 53. The name resolves; TCP 8080 to api is still denied.
    tables: {policies in shop: {set: [["allow-dns", "every pod, egress", "CoreDNS, 53"]]}}
    send: [{from: web, to: dns, label: "UDP 53"}, {from: web, to: api, label: "TCP 8080", drop: "no allow", at: 0.5}]
    ports: {web:dns: {text: allowed, tone: ok}}
```

**Predict.** After a default deny for both directions, what error does `web` get when it opens
`http://api.shop:8080/`: a refused connection, a timeout, or a name it can't resolve?

**Task 1.** Write `default-deny` in both namespaces.

```bash on:cp
for n in shop pay; do
kubectl apply -f - <<Y
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: default-deny, namespace: $n}
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
Y
done
```

| Piece | Does |
|---|---|
| `for n in shop pay; do … done` | runs the same `kubectl apply` once per namespace, with `$n` filled in |
| `<<Y … Y` | a here-document: the lines between are the command's input; `-f -` reads the manifest from it |
| `podSelector: {}` | selects every pod in the namespace |
| `policyTypes: [Ingress, Egress]` with no rules | isolates both directions and allows nothing |

Try the request:

```console on:cp
kubectl exec -n shop web -- wget -qO- -T2 http://api.shop:8080/api/items
```

```
wget: bad address 'api.shop:8080'
command terminated with exit code 1
```

The name doesn't resolve. `default-deny` closed `web`'s egress, and the DNS query to CoreDNS is egress
too, so wget never gets an address to connect to: the third answer to the prediction.

**Task 2.** Open DNS. Without it, no pod in the two namespaces resolves a Service's name.

```bash on:cp
for n in shop pay; do
kubectl apply -f - <<Y
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-dns, namespace: $n}
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}
          podSelector: {matchLabels: {k8s-app: kube-dns}}
      ports: [{protocol: UDP, port: 53}, {protocol: TCP, port: 53}]
Y
done
```

| Piece | Does |
|---|---|
| `kubernetes.io/metadata.name` | a label Kubernetes sets on every namespace to its name, so a selector can name one namespace |
| one item with `namespaceSelector` and `podSelector` | pods labeled `k8s-app=kube-dns` *in* `kube-system`, CoreDNS's pods |
| UDP and TCP 53 | DNS uses UDP, and TCP for answers too large for one datagram |

```console on:cp
kubectl exec -n shop web -- nslookup api.shop.svc.cluster.local
```

```
Server:		10.43.0.10
Address:	10.43.0.10:53


Name:	api.shop.svc.cluster.local
Address: 10.43.152.127
```

`10.43.0.10` is CoreDNS's Service address; `10.43.152.127` is `api`'s Service address in this run.

### What happened

Two policies now select every pod in `shop`: one allows nothing, one allows DNS. Their union allows
DNS. The ingress side of CoreDNS needed nothing: `kube-system` has no policy, so CoreDNS is not
isolated. `pay` got the same two policies.

Losing DNS along with everything else is a well-known trap. When the Network Policy API project
explained why administrators needed a cluster-wide policy, its example of traffic that developers
block by accident was DNS ([Network Policy API blog,
2024](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/)).
It is easy to miss because the error talks about a name, not about a policy.

The allow covers TCP as well as UDP for a reason too: DNS moves to TCP when an answer is too large
for UDP, and the standard warns that blocking TCP will probably end in failed lookups or timeouts
([Request for Comments (RFC) 7766 §1](https://www.rfc-editor.org/rfc/rfc7766.html#section-1)).

```quiz
question: "After Task 1, a colleague runs `kubectl delete networkpolicy default-deny -n shop`. allow-dns still exists. What can web reach?"
choices:
  - text: "Only DNS outbound, and anything may connect in"
    correct: true
    why: "allow-dns still selects every pod for Egress, so egress stays isolated with DNS allowed; nothing selects the pods for Ingress any more."
  - text: "Everything, because the deny is gone"
    why: "There was never a deny rule: isolation comes from being selected. allow-dns keeps selecting the pods for Egress."
  - text: "Nothing at all"
    why: "allow-dns allows DNS out, and with no ingress policy the pods are open inbound."
```

## Part 2 — Open the flows on the spec

**Why.** Each flow needs two allows, one on each end. Across namespaces, the peer has to name both
the namespace and the pods; written wrong, it opens far more than the spec.

Two allows sound like double work. What they buy is that neither team can open the path alone: the
sender's team decides where its pods may go, and the receiver's team decides who may come in. If one
of the two namespaces is careless, the other one's policy still holds.

```show
title: One flow, two allows, two nodes
text: Step through web's connection to api as each end's policy is added.
simplifies: The Service address is translated to api's pod address before the filter on w1; replies are left out.
stage:
  nodes:
    web: {at: [40, 120], kind: host, label: "shop/web on w1"}
    api: {at: [440, 120], kind: host, label: "shop/api on w2"}
  links: [web-api]
tables:
  allows:
    columns: [end, policy]
    rows: [["web egress", "—"], ["api ingress", "—"]]
simulate:
  - caption: Only api-from-web exists. api would accept, but web's own egress isolation stops the packet on w1.
    tables: {allows: {set: [["api ingress", "api-from-web"]]}}
    send: [{from: web, to: api, label: "TCP 8080", drop: "w1: web's egress"}]
  - caption: web-to-api adds web's egress allow. The packet leaves w1, and w2 lets it into api.
    tables: {allows: {set: [["web egress", "web-to-api"]]}}
    send: [{from: web, to: api, label: "TCP 8080"}]
    ports: {api:web: {text: allowed, tone: ok}}
  - caption: api's reply needs no policy. Each node's connection tracking lets replies to an allowed connection through.
    send: [{from: api, to: web, label: "HTTP 200 items"}]
```

**Task 3.** Let `web` call `api` on TCP 8080: an ingress policy on `api`, an egress policy on `web`.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: api-from-web, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from: [{podSelector: {matchLabels: {app: web}}}]
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: web-to-api, namespace: shop}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Egress]
  egress:
    - to: [{podSelector: {matchLabels: {app: api}}}]
      ports: [{protocol: TCP, port: 8080}]
Y
```

A `podSelector` alone in a peer means pods in the policy's own namespace. The quotes in `<<'Y'` stop
the shell from changing anything in the manifest. `---` separates two objects.

**Predict.** Task 4's ledger policy needs `api` pods in `shop`. What does it open if `namespaceSelector`
and `podSelector` sit in two list items instead of one?

**Task 4.** Let `api` reach `ledger` in `pay`, and `ops/monitor` read `api`'s metrics.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: ledger-from-api, namespace: pay}
spec:
  podSelector: {matchLabels: {app: ledger}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}
          podSelector: {matchLabels: {app: api}}
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: api-to-ledger, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: pay}}
          podSelector: {matchLabels: {app: ledger}}
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: metrics-from-ops, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: ops}}
          podSelector: {matchLabels: {app: monitor}}
      ports: [{protocol: TCP, port: 9090}]
Y
```

`ops` has no policy, so `ops/monitor`'s egress is open; only `api`'s ingress needed an allow. Read
how the API stored the peer:

```console on:cp
kubectl describe networkpolicy ledger-from-api -n pay
```

```
Name:         ledger-from-api
Namespace:    pay
Created on:   2026-12-25 03:31:30 +0000 UTC
Labels:       <none>
Annotations:  <none>
Spec:
  PodSelector:     app=ledger
  Allowing ingress traffic:
    To Port: 8080/TCP
    From:
      NamespaceSelector: kubernetes.io/metadata.name=shop
      PodSelector: app=api
  Not affecting egress traffic
  Policy Types: Ingress
```

One `From:` holding both selectors is the AND. The same selectors as two list items print as two
`From:` blocks, each enough on its own: every pod in `shop`, or `app=api` pods in `pay`. See it with
a test policy written with two items, `namespaceSelector` for `ops` and `podSelector` for
`app=monitor`; the block deletes it again right after reading it:

```console on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: two-items-test, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: ops}}
        - podSelector: {matchLabels: {app: monitor}}
      ports: [{protocol: TCP, port: 9090}]
Y
kubectl describe networkpolicy two-items-test -n shop
kubectl delete networkpolicy two-items-test -n shop
```

```
networkpolicy.networking.k8s.io/two-items-test created
…
Spec:
  PodSelector:     app=api
  Allowing ingress traffic:
    To Port: 9090/TCP
    From:
      NamespaceSelector: kubernetes.io/metadata.name=ops
    From:
      PodSelector: app=monitor
  Not affecting egress traffic
  Policy Types: Ingress
networkpolicy.networking.k8s.io "two-items-test" deleted from shop namespace
```

### What happened

`api` is now selected by four policies (`default-deny`, `api-from-web`, `metrics-from-ops`,
`api-to-ledger`), and what it may do is their union. `shop/monitor` is labeled `app=monitor` too, but
it isn't in `ops`, so it doesn't reach the metrics.

Naming the operations namespace by its name label matters here. A team that controls a namespace can
put almost any label on it, so a policy that trusts a label such as "team: ops" trusts everyone who
can write that label. The API server sets the name label itself and overwrites changes to it.
Kubernetes added it, on by default since version 1.21, so that policies could name a namespace
reliably
([KEP-2161](https://github.com/kubernetes/enhancements/tree/master/keps/sig-api-machinery/2161-apiserver-default-labels)).

```quiz
question: "metrics-from-ops is written with two list items, a namespaceSelector for ops and a podSelector for app=monitor. Which pods reach api's TCP 9090?"
choices:
  - text: "Every pod in ops, and pods labeled app=monitor in shop"
    correct: true
    why: "Two items are an OR. A podSelector alone means the policy's own namespace, shop, so shop/monitor matches too."
  - text: "Only ops/monitor"
    why: "That is the one-item form, where both selectors must match."
  - text: "Pods labeled app=monitor in every namespace"
    why: "A podSelector alone selects in the policy's namespace only; every namespace would need namespaceSelector: {} in the same item."
```

## Part 3 — A destination outside the cluster

**Why.** `orders-db` isn't a pod, so no selector names it. `ipBlock` allows an address range, and
Kubernetes says it is meant for addresses outside the cluster.

Labels work inside the cluster because Kubernetes knows every pod and its labels. It knows nothing
about a server on the users' network, so an address is all that's left to write down. The price is
the one that labels were meant to avoid: if the database moves, the rule is wrong until someone
edits it.

<details class="deeper"><summary>Going deeper: when address ranges arrived</summary>

The original version of NetworkPolicy had no way to name a
destination by address; address ranges, like egress rules, arrived with Kubernetes 1.8 ([1.8
changelog](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.8.md)).

</details>

```show
title: api reaches orders-db, which sees w2's address
text: Step through api's connection to the database outside the cluster.
simplifies: Routing through the leaves is drawn as one hop; the reply is left out. Addresses are from one run.
stage:
  nodes:
    api: {at: [40, 120], kind: host, label: "shop/api 10.42.80.194"}
    w2: {at: [260, 120], kind: router, label: "w2 192.168.2.12"}
    db: {at: [480, 120], kind: host, label: "orders-db 192.168.20.100"}
  links: [api-w2, w2-db]
simulate:
  - caption: api-to-orders-db allows api's egress to 192.168.20.100/32 on TCP 5432. Felix on w2 lets the packet out of api.
    send: [{from: api, to: w2, label: "10.42.80.194 → .100:5432"}]
  - caption: The pool has natOutgoing on, so w2 replaces the pod's source with its own address before the packet leaves the cluster.
    send: [{from: w2, to: db, label: "192.168.2.12 → .100:5432"}]
    ports: {db:w2: {text: "sees 192.168.2.12", tone: warn}}
```

**Task 5.** Let `api` reach `orders-db` on TCP 5432.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: api-to-orders-db, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: 192.168.20.100/32}}]
      ports: [{protocol: TCP, port: 5432}]
Y
kubectl exec -n shop api -- sh -c 'nc -w 2 192.168.20.100 5432 </dev/null'
```

`nc -w 2` opens the connection and waits up to 2 seconds; `</dev/null` sends nothing. The database
answers with its name, `orders-db`. In one run, `tcpdump -lni eth1 tcp port 5432` on `client`,
started before the `nc` (`-l` prints each packet at once), showed the whole connection:

```
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
04:06:12.946562 IP 192.168.2.12.24836 > 192.168.20.100.5432: Flags [S], seq 404836476, win 64800, options [mss 1440,sackOK,TS val 171222919 ecr 0,nop,wscale 7], length 0
04:06:12.946977 IP 192.168.20.100.5432 > 192.168.2.12.24836: Flags [S.], seq 3708332014, ack 404836477, win 56688, options [mss 9460,sackOK,TS val 2563639803 ecr 171222919,nop,wscale 7], length 0
04:06:12.947558 IP 192.168.2.12.24836 > 192.168.20.100.5432: Flags [.], ack 1, win 507, options [nop,nop,TS val 171222922 ecr 2563639803], length 0
04:06:12.947657 IP 192.168.2.12.24836 > 192.168.20.100.5432: Flags [F.], seq 1, ack 1, win 507, options [nop,nop,TS val 171222922 ecr 2563639803], length 0
04:06:12.947843 IP 192.168.20.100.5432 > 192.168.2.12.24836: Flags [.], ack 2, win 443, options [nop,nop,TS val 2563639804 ecr 171222922], length 0
04:06:12.955742 IP 192.168.20.100.5432 > 192.168.2.12.24836: Flags [P.], seq 1:11, ack 2, win 443, options [nop,nop,TS val 2563639811 ecr 171222922], length 10
04:06:12.956163 IP 192.168.2.12.24836 > 192.168.20.100.5432: Flags [.], ack 11, win 507, options [nop,nop,TS val 171222931 ecr 2563639811], length 0
04:06:12.958389 IP 192.168.20.100.5432 > 192.168.2.12.24836: Flags [F.], seq 11, ack 2, win 443, options [nop,nop,TS val 2563639814 ecr 171222931], length 0
04:06:12.958569 IP 192.168.2.12.24836 > 192.168.20.100.5432: Flags [.], ack 12, win 507, options [nop,nop,TS val 171222933 ecr 2563639814], length 0
```

The three-way handshake (`[S]`, `[S.]`, `[.]`) comes first. `nc` closes its sending side at once
(`[F.]`), because `</dev/null` has nothing to send. The database's 10 bytes (`length 10`: `orders-db`
and a newline) follow, and its own `[F.]` ends the connection. Every packet from the cluster side
has the source 192.168.2.12.

The source is w2, not the pod. Calico's default pool applies network address translation (NAT) to
pod traffic leaving the pool (`natOutgoing: true` in
`calicoctl get ippool default-ipv4-ippool -o yaml`). A firewall in front of the database sees node
addresses, so it can't tell `api` from any other pod on w2. The policy in the cluster is what tells
them apart.

```quiz
question: "Why does the cluster's policy, and not a firewall in front of orders-db, decide which pod reaches the database here?"
choices:
  - text: "Outgoing NAT gives every pod on w2 the node's address, so outside the cluster the pods look the same"
    correct: true
    why: "tcpdump on client shows 192.168.2.12 as the source. Only Felix, before the translation, still sees the pod."
  - text: "ipBlock rules are copied to the firewall"
    why: "NetworkPolicy is enforced by the cluster's plugin only; nothing is sent to devices outside."
  - text: "The firewall can match the pod's label"
    why: "Labels exist in the Kubernetes API only; a packet carries addresses."
```

## Part 4 — The API server under a default deny

**Why.** Some pods talk to Kubernetes itself: a controller, an operator, a status page that lists
pods. They reach the API server through the Service `kubernetes` in the namespace `default`
(`kubernetes.default.svc`, port 443). Under a default deny for egress that is a flow like any other,
and it is closed. `shop/monitor` is the shop's status page and has to read the API.

**How.** The Service's ClusterIP is not where the packet goes. kube-proxy, which carries out
Services on each node, rewrites the destination, by Destination Network Address Translation (DNAT),
to one of the Service's endpoints, and on k3s the endpoint is the API server on cp's own address,
192.168.1.10, TCP 6443.

The Kubernetes documentation says it "is not defined" whether such a rewrite happens before or after
NetworkPolicy is applied. On Calico with kube-proxy's iptables mode, Felix checks the pod's egress
after the rewrite, so a rule has to name what the packet really carries: the endpoint's address and
port. The API server isn't a pod, so the peer is an `ipBlock`.

```show
title: monitor's request to the API, rewritten before the policy
text: Step through monitor's connection to kubernetes.default.svc and where each part is decided.
simplifies: One request, no reply. Addresses are the lab's; the ClusterIP is k3s's default for the kubernetes Service.
stage:
  nodes:
    mon: {at: [40, 120], kind: host, label: "shop/monitor on w1"}
    w1: {at: [300, 120], kind: router, label: "w1 (kube-proxy, Felix)"}
    cp: {at: [560, 120], kind: server, label: "cp 192.168.1.10:6443"}
  links: [mon-w1, w1-cp]
tables:
  monitor's packet:
    columns: [step, destination]
    rows: [["leaves the pod", "10.43.0.1:443 (ClusterIP)"]]
simulate:
  - caption: monitor resolves kubernetes.default.svc and connects to its ClusterIP, 10.43.0.1, on TCP 443.
    send: [{from: mon, to: w1, label: "to 10.43.0.1:443"}]
  - caption: kube-proxy's rules on w1 rewrite the destination to the Service's endpoint, the API server on cp.
    tables: {"monitor's packet": {set: [["after DNAT", "192.168.1.10:6443"]]}}
  - caption: Felix checks monitor's egress against the rewritten packet. An ipBlock for 192.168.1.10/32 on TCP 6443 matches; one for the ClusterIP never would.
    send: [{from: w1, to: cp, label: "192.168.1.10:6443"}]
    ports: {cp:w1: {text: "API server", tone: ok}}
```

Find the Service's endpoint, and try the API from `monitor` before the change:

```console on:cp
kubectl get endpointslice -n default -l kubernetes.io/service-name=kubernetes
kubectl get service kubernetes -n default
kubectl exec -n shop monitor -- wget -qO- -T2 http://kubernetes.default.svc:443/
```

From one run:

```
NAME         ADDRESSTYPE   PORTS   ENDPOINTS      AGE
kubernetes   IPv4          6443    192.168.1.10   9m28s
NAME         TYPE        CLUSTER-IP   EXTERNAL-IP   PORT(S)   AGE
kubernetes   ClusterIP   10.43.0.1    <none>        443/TCP   10m
wget: download timed out
command terminated with exit code 1
```

The Service listens on 10.43.0.1, TCP 443; its one endpoint is 192.168.1.10, TCP 6443. `monitor`'s
request times out: `shop`'s default deny closes its egress, and no allow names the API server.

| Piece | Does |
|---|---|
| `kubectl get endpointslice -l kubernetes.io/service-name=kubernetes` | the Service's endpoints: the address and port the rewrite sends to |
| `http://kubernetes.default.svc:443/` | plain Hypertext Transfer Protocol (HTTP) to the API server's HTTPS (HTTP over TLS, Transport Layer Security) port: no client certificate or token needed; a server that gets it answers `400 Bad Request` at once, so an answer proves the path is open |

**Predict.** An `ipBlock` for the ClusterIP, 10.43.0.1/32 on TCP 443, looks like the obvious rule.
Will `monitor` get through with it?

**Task 6.** Let `shop/monitor`, and no other pod in `shop`, reach the API server.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: monitor-to-apiserver, namespace: shop}
spec:
  podSelector: {matchLabels: {app: monitor}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: 192.168.1.10/32}}]
      ports: [{protocol: TCP, port: 6443}]
Y
kubectl exec -n shop monitor -- wget -qO- -T2 http://kubernetes.default.svc:443/
kubectl exec -n shop web -- wget -qO- -T2 http://kubernetes.default.svc:443/
```

From one run, `monitor` first, then `web`:

```
wget: server returned error: HTTP/1.0 400 Bad Request
command terminated with exit code 1
wget: download timed out
command terminated with exit code 1
```

### What happened

`monitor` gets an answer from the API server, and `web`, which no egress policy allows there, still
times out. The rule names cp's address and the API server's port, the values after kube-proxy's
rewrite. With the ClusterIP in the `ipBlock` instead, in one run:

```
wget: download timed out
command terminated with exit code 1
```

A cluster with several control-plane nodes needs every API server address in the rule, and a new one
when a control-plane node is replaced. The rule opens cp's TCP 6443 only, not the kubelet or anything
else on cp. Reading the API also needs a token and the right role-based access control (RBAC)
permissions; the policy only decides whether the packets get there.

```quiz
question: "monitor-to-apiserver allows 10.43.0.1/32 on TCP 443, the kubernetes Service's ClusterIP. What happens to monitor's request?"
choices:
  - text: "It times out: Felix checks the packet after kube-proxy rewrote it to 192.168.1.10:6443, which the rule doesn't name"
    correct: true
    why: "On this cluster the Service rewrite comes first, so the egress rule must match the endpoint's address and port."
  - text: "It works, because a ClusterIP is a cluster-external address"
    why: "ClusterIPs are virtual; the packet that Felix checks no longer carries one."
  - text: "It works, because traffic to the API server is always allowed"
    why: "Only traffic between a pod and its own node is always allowed; monitor runs on w1, the API server on cp."
```

## Summary

- You closed two namespaces with one default deny each, then opened every flow on the spec with a small policy of its own.
- A default deny for egress also stops name lookups, so the first allow a closed namespace needs is DNS, over UDP and TCP.
- Each flow needs two allows, one on the sender and one on the receiver, unless one of the two isn't isolated in that direction.
- A peer in another namespace needs both selectors in one list item. As two items, each selector is enough on its own and the policy opens far more.
- A destination outside the cluster is allowed by address. Calico's address translation makes every pod on a node look the same out there, so only the cluster's own policy can tell them apart.
- On this cluster Felix checks egress after a Service's address is rewritten, so the rule for the API server names the server's real address and port.
- Kubernetes stores a policy whether or not anything enforces it, so only a test shows that it works.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Isolated | Selected by at least one policy for a direction, so only what some policy allows passes | Concepts for this lab |
| Default deny | A policy that selects every pod in a namespace and allows nothing | Part 1 — Close the namespaces |
| Zero trust | Granting no trust because of where on the network something is | Concepts for this lab |
| Fail-safe defaults | Deciding access by permission, so that a forgotten rule refuses instead of letting in | Concepts for this lab |
| Peer | One entry in a rule's from or to list | Concepts for this lab |
| Outgoing NAT | Calico replacing a pod's source address with the node's when traffic leaves the pool | Part 3 — A destination outside the cluster |
| DNAT | Rewriting a packet's destination, as kube-proxy does from a Service's address to an endpoint | Part 4 — The API server under a default deny |

## Verify

```console
labctl check netpol-calico-zero-trust
```

## Security lens

- A default deny without an owner gets removed the first time it breaks something. Name its owner,
  and alert when a namespace in scope has no `default-deny`: `kubectl get networkpolicy -A` lists them.
- Notice drift: any team that can write a NetworkPolicy in its namespace can open it. Limit who may
  write policies with RBAC (role-based access control), and review new ones like firewall changes.
- Egress to `0.0.0.0/0` undoes most of zero trust: allow the destinations by address, and by name with
  a plugin that supports names (`netpol-cilium-dns-egress`).
- Egress to the API server is a privilege: a pod that reaches it can try every token it holds. Open
  it only for the pods that need it, as `monitor-to-apiserver` does, and keep their RBAC roles small.
- The `security-segmentation-microsegmentation` lab shows the same idea outside Kubernetes: a host
  firewall that allows each service only from the clients that need it.

## Further consideration

1. The spec allows `api` to reach `ledger`. Which other pods could still reach `ledger` if someone in
   `pay` writes a policy allowing `namespaceSelector: {}` on TCP 8080, and which layer could stop them?
2. `allow-dns` lets every pod ask CoreDNS for any name. What could a compromised pod still learn or
   send over DNS, and where would you watch for it?

## Reference

- [Kubernetes: network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): isolation per direction, policies as a union of allows, order not mattering, both ends needing to allow, replies allowed, peers and the one-item AND, `ipBlock` for cluster-external addresses, the namespace name label (Concepts, Tasks 1–6)
- [Kubernetes: network policies, Service rewrites](https://kubernetes.io/docs/concepts/services-networking/network-policies/#behavior-of-to-and-from-selectors): for `ipBlock`, whether a source or destination rewrite happens before or after policy "is not defined" (Part 4)
- [Kubernetes: accessing the API from a pod](https://kubernetes.io/docs/tasks/run-application/access-api-from-pod/): the `kubernetes.default.svc` name and the service account token (Part 4)
- [Kubernetes: well-known labels](https://kubernetes.io/docs/reference/labels-annotations-taints/#kubernetes-io-metadata-name): `kubernetes.io/metadata.name` set on every namespace (Task 2)
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): Service names `api.shop` and `api.shop.svc.cluster.local` (Tasks 2–4)
- [Calico: Kubernetes policy](https://docs.tigera.io/calico/latest/network-policy/get-started/kubernetes-policy/kubernetes-network-policy): Calico enforcing Kubernetes NetworkPolicy, default deny (Concepts, Task 1)
- [Calico: IP pool resource](https://docs.tigera.io/calico/latest/reference/resources/ippool): `natOutgoing` (Part 3)
- [Calico: Felix](https://docs.tigera.io/calico/latest/reference/architecture/overview#felix): the agent on each node that programs policy (Concepts)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-l` line-buffered output, `-n`, and the TCP flags `S`, `F`, `P` and `.` in its output (Part 3)
- [RFC 7766 §5](https://www.rfc-editor.org/rfc/rfc7766.html#section-5): DNS over TCP, which clients use when an answer doesn't fit in UDP (Task 2)
- [NIST Special Publication 800-207: Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final) (Rose, Borchert, Mitchell and Connelly, August 2020), abstract: no implicit trust from network location (Introduction)
- [NIST Special Publication 800-207A: A Zero Trust Architecture Model for Access Control in Cloud-Native Applications in Multi-Cloud Environments](https://csrc.nist.gov/pubs/sp/800/207/a/final) (Chandramouli and others, September 2023), abstract and keywords: zero trust for cloud-native applications, network-tier and identity-tier policies (Introduction)
- [Saltzer, J. H. and Schroeder, M. D., "The Protection of Information in Computer Systems"](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html), Proceedings of the IEEE 63(9), September 1975, "Design principles": fail-safe defaults (Introduction)
- [Kubernetes design proposal: NetworkPolicy](https://github.com/kubernetes/design-proposals-archive/blob/main/network/network-policy.md), "Abstract": the implementation left to the networking solution (Concepts)
- [Network Policy API blog: Getting started with the AdminNetworkPolicy API](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/) (January 2024), "Problem Statement": DNS blocked by accident (Part 1)
- [RFC 7766 §1](https://www.rfc-editor.org/rfc/rfc7766.html#section-1): failed lookups and timeouts when TCP is blocked (Part 1)
- [KEP-2161: Immutable label selectors for all namespaces](https://github.com/kubernetes/enhancements/tree/master/keps/sig-api-machinery/2161-apiserver-default-labels): why the API server sets the name label (Part 2)
- [Kubernetes 1.8 changelog](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.8.md), "SIG Network": egress rules and address ranges, in beta (Part 3)
