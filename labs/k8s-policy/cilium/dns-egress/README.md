# Egress by DNS name with Cilium

## Introduction

**What a rule by name is.** `netpol-primer` tells how network policy grew three layers, and how the network plugins added what Kubernetes NetworkPolicy can't say. Rules by Domain Name System (DNS) name are one of those additions. NetworkPolicy can name a destination outside the cluster only by its address, and an address that belongs to someone else can change without notice. Cilium lets an egress rule name the destination instead, and learns its addresses from the lookups pods make.

**Where it came from.** Cilium's first rules by name came in version 1.2, in August 2018
([Cilium 1.2 release](https://github.com/cilium/cilium/releases/tag/v1.2.0)). Version 1.4, in
February 2019, changed how they learn: from the questions pods really ask and the answers they get
([Cilium 1.4
announcement](https://github.com/cilium/cilium.io/blob/main/src/posts/2019-02-12-cilium-14/index.md)).

**Where this lab fits.** This is the second lab of the `netpol-cilium` series, and starts where `netpol-cilium-l7` ends. You allow one repository by name, narrow the names a pod may look up, and see what the DNS proxy learns and what it can't. `netpol-troubleshooting` comes next, and ends the module.

## Before you start

- `netpol-cilium-l7`: the shop's policies as CiliumNetworkPolicies, request rules in Envoy, and refusals
  read in Hubble. This lab starts where that one ends.
- `netpol-primer`: Cilium's name-lookup proxy and `toFQDNs`.
- How a name is looked up: a question to a server, an answer with an address, and how long it may be kept.

This lab explains again everything it uses.

## Scenario

The frontend, `web`, has to download from a package repository outside the cluster, `repo.example`.
The repository's address belongs to its operator and may change at any time. A second server,
`mirror.example`, sits in the same subnet and is not approved. An address rule would have to name an
address that may move, and a subnet rule would open the mirror too. Cilium can allow the name.

The names are in the zone `example`, served by the Domain Name System (DNS) server `ns1` on the
services LAN (local area network) behind leaf2. CoreDNS in the cluster forwards the zone to it. Ports
are Transmission Control Protocol (TCP).

| Name or pod | Where | Role here |
|---|---|---|
| `shop/web` (`app=web`) | w1 | the client |
| `repo.example` | 192.168.20.100 on `client`, TCP 80 | the approved repository; answers `repo` |
| `mirror.example` | 192.168.20.101 on `client`, TCP 80 | not approved; answers `mirror` |
| `files.example` | 192.168.20.100, the same server as `repo.example` | another team's name for the shared host; not approved for `web` |
| `ns1` | 192.168.30.53 | BIND, authoritative for `example`, records with a 60-second TTL (time to live) |
| CoreDNS | in `kube-system` | the pods' DNS server; forwards `example` to `ns1` |
| `shop/monitor` (`app=monitor`) | w1 | the shop's status page; reads the Kubernetes application programming interface (API) |

`kubectl` and the checks run on cp.

## Concepts for this lab

**Why a name needs a proxy.** A packet carries an address, not a name. To allow a name, something
must know which addresses the name stands for right now. Cilium's agent on each node runs a DNS proxy:
a pod's DNS traffic that a policy sends to it passes through the agent, which reads each answer and
learns the name's addresses and their TTL. A `toFQDNs` rule then allows those addresses.

**Why Cilium reads the pod's own answers.** Cilium's rules by name learn from the questions pods
really ask and the answers they get. The announcement of that design explains the gain. One name at
a cloud provider can stand for hundreds or thousands of addresses, and Cilium no longer has to know
them all, only the ones handed out. And the traffic after a lookup is limited to the addresses in
the answers the pod received, which cuts what a compromised application can reach ([Cilium 1.4
announcement](https://github.com/cilium/cilium.io/blob/main/src/posts/2019-02-12-cilium-14/index.md)).

Cilium 1.20, which this lab runs, documents a wider set: the answers given to all pods the same
agent manages ([Cilium 1.20: layer 7
policies](https://docs.cilium.io/en/v1.20/security/policy/layer7/#dns-policy-and-ip-discovery)).

**What it costs.** The firewall now depends on the lookup. An address built into a program, or kept
long after its TTL ran out, isn't in an answer the proxy holds, and the connection is dropped even
if the address is right.

The TTL is set by whoever runs the name's zone: it says how long an answer may be cached before it
should be discarded ([Request for Comments (RFC) 1035
§4.1.3](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.3)). A short one keeps the rule
close to the truth, at the price of more lookups.

**Allow, never deny.** Cilium's name rules only allow. The Kubernetes project that is adding a
similar selector for cluster-wide policy explains why its own does the same: nobody can be sure of
knowing every address behind a name. With an allow, an unknown address is dropped, which is a
nuisance. With a deny, it gets through, which is a breach
([NPEP-133](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-133-fqdn-egress-selector.md)).

**Two rules, always.** The documentation says the DNS proxy rule "must be specified separately".
`shop` already has it: `allow-dns`, a CiliumNetworkPolicy with `rules.dns` on port 53, from the
start of the series. Without it, `toFQDNs` never learns an address.

**Patterns.** A DNS rule lists names by `matchName` (exact) or `matchPattern`. In a pattern, `*` stands
for zero or more DNS characters "except for the `.` separator", so it covers one label: `*.cilium.io`
matches `sub.cilium.io` but not `sub.sub.cilium.io`. `*` alone matches every name. Cilium 1.20 also has
the prefix `**.`, which matches any depth of subdomain: `**.cilium.io` matches `app.cilium.io` and
`test.app.cilium.io`, but not `cilium.io` itself. The proxy answers a lookup that matches no rule with
`REFUSED`.

That answer is an honest one. In DNS, refused means that the server won't perform the operation "for
policy reasons" ([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)), so it
says "you may not ask", where a missing name would say "there is no such thing". Some programs don't
see the difference: Cilium's documentation warns that certain container images stop searching at a
refusal instead of trying the next name, and offers an option to answer "no such name" instead
([Cilium: layer 7 policies](https://docs.cilium.io/en/v1.20/security/policy/layer7/)).

**The search list.** A pod's resolver tries short names with the cluster's suffixes first:
`repo.example.shop.svc.cluster.local`, then `repo.example.svc.cluster.local`, and so on, before the
name as given. A DNS rule that narrows names must still allow those tries.

## Part 1 — Allow a name

**Why.** The approved repository is a name. The rule should be too.

```show
title: The proxy learns the address from the answer
text: Step through web's lookup of repo.example and the connection that follows.
simplifies: CoreDNS forwarding to ns1 is drawn as one hop; the search-list tries are left out. Addresses are the lab's; the TTL is ns1's record.
stage:
  nodes:
    web: {at: [40, 120], kind: host, label: "shop/web on w1"}
    proxy: {at: [250, 20], kind: router, label: "DNS proxy (w1 agent)"}
    dns: {at: [480, 20], kind: host, label: "CoreDNS → ns1"}
    repo: {at: [480, 220], kind: host, label: "repo.example .100"}
  links: [web-proxy, proxy-dns, web-repo]
tables:
  w1's FQDN cache:
    columns: [name, address, TTL]
    rows: [["(empty)", "—", "—"]]
simulate:
  - caption: web asks for repo.example. allow-dns sends the query through the agent's DNS proxy, which passes it on.
    send: [{from: web, to: proxy, label: "A repo.example?"}, {from: proxy, to: dns, label: "A repo.example?", at: 0.5}]
  - caption: The answer passes back through the proxy, which reads it and learns the address for web.
    send: [{from: dns, to: proxy, label: "192.168.20.100, TTL 60"}, {from: proxy, to: web, label: "192.168.20.100", at: 0.5}]
    tables: {"w1's FQDN cache": {del: ["(empty)"], set: [["repo.example", "192.168.20.100", "60"]]}}
  - caption: web-to-repo allows repo.example on TCP 80, so the connection to the learned address leaves w1.
    send: [{from: web, to: repo, label: "TCP 80"}]
    ports: {repo:web: {text: allowed, tone: ok}}
  - caption: mirror.example resolves too, but no toFQDNs rule names it, so its address stays closed.
    send: [{from: web, to: repo, label: "TCP 80 to .101", drop: "no allow"}]
```

**Predict.** `web` can already resolve `mirror.example`. Will it reach it after Task 1?

**Task 1.** Allow `web` to open `repo.example` on TCP 80.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: web-to-repo, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: web}}
  egress:
    - toFQDNs: [{matchName: repo.example}]
      toPorts: [{ports: [{port: "80", protocol: TCP}]}]
Y
kubectl exec -n shop web -- wget -qO- -T2 http://repo.example/
kubectl exec -n shop web -- wget -qO- -T2 http://mirror.example/
```

`repo.example` answers `repo`; `mirror.example` times out. Read what the proxy on w1 learned:

```console on:cp
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl -n kube-system exec $a -c cilium-agent -- cilium-dbg fqdn cache list
```

```
Endpoint   Source       FQDN                          TTL   ExpirationTime             IPs              
1651       lookup       api.shop.svc.cluster.local.   5     2026-12-25T06:50:10.286Z   10.43.199.134    
1651       lookup       repo.example.                 60    2026-12-25T06:51:20.715Z   192.168.20.100   
1651       connection   mirror.example.               0     2026-12-25T06:59:38.938Z   192.168.20.101   
```

| Piece | Does |
|---|---|
| `--field-selector spec.nodeName=w1` | the agent on web's node, the one whose proxy saw the answer |
| `cilium-dbg fqdn cache list` | each learned name with the pod it was learned for, its TTL and its addresses |

```quiz
question: "repo.example's operator moves it to 192.168.20.120 and updates ns1. What does web need for its next download?"
choices:
  - text: "Nothing: its next lookup goes through the proxy, which learns the new address for toFQDNs"
    correct: true
    why: "toFQDNs allows the addresses the proxy saw in answers; a new answer brings the new address."
  - text: "A new web-to-repo policy with the new address"
    why: "The policy names the name, not an address."
  - text: "A restart of the Cilium agent on w1"
    why: "The agent learns from each DNS answer as it passes."
```

## Part 2 — Narrow the names

**Why.** `allow-dns` lets `shop`'s pods ask for any name. A pod that can look up anything can also
send data out inside the questions themselves.

```show
title: Patterns and the search list
text: Step through web's lookups after allow-dns allows the zone example and the cluster's names only.
simplifies: One try per name is drawn; the resolver's other search-list tries are left out.
stage:
  nodes:
    web: {at: [40, 120], kind: host, label: "shop/web"}
    proxy: {at: [300, 120], kind: router, label: "DNS proxy"}
    dns: {at: [540, 120], kind: host, label: "CoreDNS"}
  links: [web-proxy, proxy-dns]
tables:
  allow-dns patterns:
    columns: [pattern, matches]
    rows: [["*.example", "repo.example"], ["**.cluster.local", "repo.example.shop.svc.cluster.local"]]
simulate:
  - caption: The resolver first tries the search list. repo.example.shop.svc.cluster.local matches a cluster.local pattern; CoreDNS says it doesn't exist.
    send: [{from: web, to: proxy, label: "repo.example.shop.svc…"}, {from: proxy, to: dns, label: "forwarded", at: 0.5}]
  - caption: Then the name as given. repo.example matches *.example, and the answer comes back through the proxy.
    send: [{from: web, to: proxy, label: "repo.example"}, {from: proxy, to: dns, label: "forwarded", at: 0.5}]
  - caption: other.test matches no pattern. The proxy answers `REFUSED` itself, and CoreDNS never sees the question.
    send: [{from: web, to: proxy, label: "other.test"}, {from: proxy, to: web, label: "REFUSED", at: 0.5}]
    ports: {proxy:web: {text: refused, tone: bad}}
```

**Task 2.** Replace `allow-dns`'s `*` with the zone `example` and the cluster's own names.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: allow-dns, namespace: shop}
spec:
  endpointSelector: {}
  egress:
    - toEndpoints:
        - matchLabels: {k8s:io.kubernetes.pod.namespace: kube-system, k8s-app: kube-dns}
      toPorts:
        - ports: [{port: "53", protocol: ANY}]
          rules:
            dns:
              - matchPattern: "*.example"
              - matchPattern: "**.cluster.local"
Y
kubectl exec -n shop web -- nslookup other.test
```

| Piece | Does |
|---|---|
| `k8s:io.kubernetes.pod.namespace: kube-system` | the label Cilium gives every pod for its namespace; here, CoreDNS's namespace |
| `protocol: ANY` | UDP (User Datagram Protocol) and TCP, as DNS uses both |
| `*.example` | one label in front of `example`: `repo.example`, not `a.repo.example` |
| `**.cluster.local` | any number of labels in front of `cluster.local`, from `api.shop.svc.cluster.local` to the search list's `repo.example.shop.svc.cluster.local` |

```
command terminated with exit code 1
Server:		10.43.0.10
Address:	10.43.0.10:53

** server can't find other.test: REFUSED

** server can't find other.test: REFUSED
```

### What happened

`shop`'s pods now look up only names in `example` and in the cluster. The refusal comes from the agent
on the pod's own node, so the question never leaves it.

```quiz
question: "allow-dns had only matchPattern \"*.example\" and nothing for cluster.local. What would break first?"
choices:
  - text: "Lookups of Service names such as api.shop, whose search-list tries end in cluster.local"
    correct: true
    why: "api.shop is found as api.shop.svc.cluster.local; a refused try there breaks the lookup."
  - text: "Nothing, because CoreDNS answers cluster names itself"
    why: "The proxy checks every question before CoreDNS sees it."
  - text: "Only repo.example"
    why: "repo.example matches *.example; the cluster's names are what the pattern leaves out."
```

## Part 3 — What the proxy sees, and what it can't

**Why.** A name rule is only as good as the two things it rests on: every lookup goes through the
proxy, and a name means one server. Both can fail. A pod can ask another DNS server directly, and two
names can share one address, as `repo.example` and `files.example` do on the shared host.

**How.** Hubble, Cilium's flow observer, records each DNS question and answer the proxy handles as a
layer 7 flow, with the proxy's verdict. A lookup that doesn't go to CoreDNS isn't sent to the proxy
at all: `allow-dns` allows port 53 to CoreDNS's pods only, so a query to `ns1` is an ordinary packet
that no rule allows, and it is dropped.

If it were let through, its answer would bypass the proxy, and `toFQDNs` would never learn the
address from it.

For shared addresses, a `toFQDNs` rule allows the addresses it learned, so every name on the same
address gets through. A Hypertext Transfer Protocol (HTTP) rule with `host` adds a check of the name
the request itself carries, in the `Host` header, in Envoy.

```show
title: Around the proxy, and two names on one address
text: Step through a lookup that skips CoreDNS, then two requests to the same address by different names.
simplifies: The CoreDNS step and the search-list tries are left out. Addresses are the lab's.
stage:
  nodes:
    web: {at: [40, 120], kind: host, label: "shop/web on w1"}
    proxy: {at: [280, 20], kind: router, label: "w1 agent and Envoy"}
    ns1: {at: [540, 20], kind: host, label: "ns1 192.168.30.53"}
    repo: {at: [540, 220], kind: host, label: "shared host .100"}
  links: [web-proxy, web-ns1, web-repo]
tables:
  web's request:
    columns: [name, result]
    rows: [["nslookup repo.example ns1", "dropped: no rule allows ns1"]]
simulate:
  - caption: web asks ns1 directly. Port 53 is allowed to CoreDNS only, so w1 drops the packet, and Hubble shows a policy drop to 192.168.30.53.
    send: [{from: web, to: ns1, label: "UDP 53", drop: "policy"}]
  - caption: files.example resolves to .100, the address web-to-repo already allows for repo.example. At layer 3 the two names are the same packet.
    send: [{from: web, to: repo, label: "Host: files.example"}]
    tables: {"web's request": {set: [["files.example, before Task 3", "allowed: same address"]]}}
  - caption: "With an HTTP rule host: repo.example, Envoy reads each request's Host header: repo.example is forwarded, files.example gets 403."
    send: [{from: web, to: proxy, label: "Host: files.example"}, {from: proxy, to: web, label: "403", at: 0.5}]
    tables: {"web's request": {set: [["files.example, after Task 3", "403 from Envoy"]]}}
```

Read the DNS flows that w1's agent saw for `web`, including Part 2's refused lookup:

```console on:cp
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl exec -n shop web -- nslookup other.test
kubectl -n kube-system exec $a -c cilium-agent -- hubble observe --pod shop/web --protocol dns --last 6
```

From one run (the date and the CoreDNS pod's name differ in yours):

```
…
Dec 25 21:37:16.619: shop/web:55233 (ID:13369) -> kube-system/coredns-5c8887fdb7-s9zpg:53 (ID:11377) dns-request proxy FORWARDED (DNS Query kubernetes.default.svc.cluster.local. A)
Dec 25 21:37:16.623: shop/web:55233 (ID:13369) <- kube-system/coredns-5c8887fdb7-s9zpg:53 (ID:11377) dns-response proxy FORWARDED (DNS Answer "10.43.0.1" TTL: 2 (Proxy kubernetes.default.svc.cluster.local. A))
…
Dec 25 21:37:44.034: shop/web:39546 (ID:13369) -> kube-system/coredns-5c8887fdb7-s9zpg:53 (ID:11377) dns-request proxy DROPPED (DNS Query other.test. A)
Dec 25 21:37:44.035: shop/web:39546 (ID:13369) -> kube-system/coredns-5c8887fdb7-s9zpg:53 (ID:11377) dns-request proxy DROPPED (DNS Query other.test. AAAA)
```

An allowed question is two flows, the `dns-request` and the `dns-response`, both `proxy FORWARDED`,
and the answer line carries the address and its TTL. A question no pattern allows is one flow,
`dns-request proxy DROPPED`: the proxy answered `REFUSED` itself, so nothing came back from CoreDNS.

| Piece | Does |
|---|---|
| `--pod shop/web` | flows from or to `web` |
| `--protocol dns` | only the DNS flows the proxy recorded, with the question, the answer and the verdict |

Now ask `ns1` directly, around CoreDNS, and read the drop:

```console on:cp
kubectl exec -n shop web -- nslookup repo.example 192.168.30.53
kubectl -n kube-system exec $a -c cilium-agent -- hubble observe --from-pod shop/web --to-ip 192.168.30.53 --verdict DROPPED --last 3
```

From one run:

```
command terminated with exit code 1
;; connection timed out; no servers could be reached

Dec 26 01:35:45.482: shop/web:50324 (ID:7768) <> 192.168.30.53:53 (world) Policy denied DROPPED (UDP)
Dec 26 01:35:45.482: shop/web:50324 (ID:7768) <> 192.168.30.53:53 (world) policy-verdict:none EGRESS DENIED (UDP)
Dec 26 01:35:45.482: shop/web:50324 (ID:7768) <> 192.168.30.53:53 (world) Policy denied DROPPED (UDP)
```

This time the drop is not the proxy's: it is a layer 3/4 `Policy denied` on `web`'s egress, to the
identity `world` (an address outside the cluster), with `policy-verdict:none` because no egress rule
matched at all.

`nslookup <name> <server>` asks that server instead of the pod's own; `--from-pod` keeps flows from
`web`, `--to-ip` those to that address (Hubble refuses `--pod` with `--to-ip`), and `--verdict DROPPED`
only the refused ones.

Last, the shared host by its other name:

```console on:cp
kubectl exec -n shop web -- wget -qO- -T2 http://files.example/
```

```
repo
```

**Predict.** `web-to-repo` names only `repo.example`. Why does `files.example` answer?

**Task 3.** Let `web` reach the shared host by the name `repo.example` only.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: web-to-repo, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: web}}
  egress:
    - toFQDNs: [{matchName: repo.example}]
      toPorts:
        - ports: [{port: "80", protocol: TCP}]
          rules:
            http: [{method: GET, host: "repo.example"}]
Y
kubectl exec -n shop web -- wget -qO- -T2 http://repo.example/
kubectl exec -n shop web -- wget -qO- -T2 http://files.example/
```

```
repo
wget: server returned error: HTTP/1.1 403 Forbidden
command terminated with exit code 1
```

Hubble on w1 shows Envoy's verdicts, here from one run:

```console on:cp
kubectl -n kube-system exec $a -c cilium-agent -- hubble observe --pod shop/web --protocol http --last 4
```

```
Dec 25 21:43:52.758: shop/web:49896 (ID:13369) -> 192.168.20.100:80 (ID:16777218) http-request FORWARDED (HTTP/1.1 GET http://repo.example/)
Dec 25 21:43:52.797: shop/web:49896 (ID:13369) <- 192.168.20.100:80 (ID:16777218) http-response FORWARDED (HTTP/1.1 200 32ms (GET http://repo.example/))
Dec 25 21:44:15.261: shop/web:57950 (ID:13369) -> 192.168.20.100:80 (ID:16777218) http-request DROPPED (HTTP/1.1 GET http://files.example/)
Dec 25 21:44:15.261: shop/web:57950 (ID:13369) <- 192.168.20.100:80 (ID:16777218) http-response FORWARDED (HTTP/1.1 403 0ms (GET http://files.example/))
```

Both requests went to the same address, 192.168.20.100, with the same identity (ID:16777218); only
the name in the request differs, and Envoy decided by it.

| Piece | Does |
|---|---|
| `rules.http` | sends port 80 to `web`'s node's Envoy, which checks each request |
| `host: "repo.example"` | the request's `Host` header must match; Cilium reads it as a regular expression |
| `method: GET` | downloads only |

### What happened

`toFQDNs` decides by address, so it can't tell two names on one address apart; Envoy can, because an
HTTP request names its host. The lookup around CoreDNS was dropped by the same default deny that
closes everything else, which is what keeps every lookup going through the proxy: a pod that could
reach any DNS server could also learn addresses the proxy never saw, and send data out in its
questions where no pattern looks.

Sharing an address is normal on the web, and it was made possible on purpose. Early HTTP had no way
to say which site a request was for except the address it was sent to, so every site needed its own.
HTTP/1.1 made the Host header mandatory, so that one address could serve many sites and addresses
could be saved ([RFC 2616 §19.6.1.1](https://www.rfc-editor.org/rfc/rfc2616.html#section-19.6.1.1)).

The side effect is this Part's puzzle: the address says which machine, and only the request says
which site. A rule that stops at addresses can't tell them apart.

```quiz
question: "allow-dns is changed to allow UDP 53 to any address. web looks up a new name at ns1 directly and connects to the address it got. What happens?"
choices:
  - text: "The lookup works, but the connection is dropped unless the proxy saw that address in an answer it relayed"
    correct: true
    why: "toFQDNs allows only addresses learned by the proxy; a direct answer bypasses it. The open port 53 is still a hole: questions to any server can carry data out."
  - text: "The proxy still sees the lookup, because Cilium redirects all port 53 traffic"
    why: "Only traffic that a rule with dns rules covers goes to the proxy; that rule names CoreDNS's pods."
  - text: "Nothing works, because ns1 refuses recursion"
    why: "ns1 is authoritative for example, so it answers its own names; recursion doesn't matter there."
```

```quiz
question: "Before Task 3, why did files.example answer, although web-to-repo names only repo.example?"
choices:
  - text: "toFQDNs turns repo.example into its addresses, and files.example has the same one"
    correct: true
    why: "The eBPF program checks the destination address; the name exists only in the DNS answer and the HTTP request."
  - text: "matchName matches every name in the zone example"
    why: "matchName is exact; a pattern would be needed for more names."
  - text: "The proxy allowed the lookup, and an allowed lookup opens the connection"
    why: "allow-dns governs lookups only; what opened the connection was the address repo.example had taught toFQDNs."
```

## Part 4 — The API server under a default deny

**Why.** `shop/monitor`, the shop's status page, reads pod status from the Kubernetes API. Its
egress is closed by `shop`'s default deny like everything else, and the API server isn't a pod, so
no `toEndpoints` names it.

**How.** Cilium has an entity for it: `kube-apiserver` "represents the kube-apiserver in a
Kubernetes cluster", whether it runs on a node or outside the cluster. Cilium's documentation
advises it over a `toServices` rule for the `kubernetes` Service, and a `toCIDR` rule for cp's
address wouldn't match, because "by default, CIDR-based selectors do not match in-cluster entities
(pods or nodes)".

Cilium's own Service load balancer rewrites `kubernetes.default.svc`'s ClusterIP to the API server's
address and port, 192.168.1.10 and TCP 6443 on k3s, when the pod connects, so the rule's port is
6443.

```show
title: The API server as an entity
text: Step through monitor's request to the API server before and after monitor-to-apiserver.
simplifies: One request, no reply; the DNS lookup is left out. Addresses are the lab's.
stage:
  nodes:
    mon: {at: [40, 120], kind: host, label: "shop/monitor on w1"}
    cp: {at: [500, 120], kind: server, label: "cp: kube-apiserver :6443"}
  links: [mon-cp]
tables:
  monitor's egress:
    columns: [rule, "reaches the API server?"]
    rows: [["default-deny", "nothing allowed"]]
simulate:
  - caption: monitor connects to kubernetes.default.svc. Cilium's load balancer sends it to 192.168.1.10:6443, and the default deny drops it.
    send: [{from: mon, to: cp, label: "TCP 6443", drop: "policy"}]
  - caption: monitor-to-apiserver allows the entity kube-apiserver on TCP 6443. The request reaches the API server.
    send: [{from: mon, to: cp, label: "TCP 6443"}]
    tables: {"monitor's egress": {set: [["toEntities kube-apiserver, 6443", "yes"]]}}
    ports: {cp:mon: {text: "answers", tone: ok}}
```

```console on:cp
kubectl exec -n shop monitor -- wget -qO- -T2 http://kubernetes.default.svc:443/
```

```
wget: download timed out
command terminated with exit code 1
```

The request is plain HTTP to the API server's TLS (Transport Layer Security) port: it needs no
credentials, and a server that gets it answers `400 Bad Request` at once, so an answer proves the path
is open.

**Task 4.** Let `shop/monitor`, and no other pod in `shop`, reach the API server.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: monitor-to-apiserver, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: monitor}}
  egress:
    - toEntities: [kube-apiserver]
      toPorts: [{ports: [{port: "6443", protocol: TCP}]}]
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

| Piece | Does |
|---|---|
| `toEntities: [kube-apiserver]` | the API server, wherever it runs, by Cilium's reserved identity |
| `port: "6443"` | the API server's port after the Service's rewrite; without it, every port on cp would open |

### What happened

`monitor` gets the API server's answer; `web`, which no rule allows there, still times out. The rule
names the API server as Cilium knows it, not an address, so it keeps working if the control plane
moves. In one run, a `toCIDR` rule for 192.168.1.10/32 on TCP 6443 instead, on `web`, left the request
timing out, as the documentation says:

```
wget: download timed out
command terminated with exit code 1
```

Reading the API also needs a token and role-based access control (RBAC) permissions; the policy
decides only whether the packets get there.

```quiz
question: "monitor-to-apiserver used toCIDR 192.168.1.10/32 on TCP 6443 instead of the entity. What happens?"
choices:
  - text: "monitor still times out: CIDR rules don't match in-cluster entities such as nodes by default"
    correct: true
    why: "cp's address belongs to a node, so Cilium identifies it as a node and the kube-apiserver, not as a CIDR."
  - text: "It works the same, because the address is cp's"
    why: "That is how Calico behaves; Cilium matches identities, and a CIDR selector skips nodes by default."
  - text: "It works for every pod in shop"
    why: "The rule's endpointSelector still picks monitor only."
```

## Summary

- A packet carries an address, not a name. Cilium can allow a name because its DNS proxy reads the answers pods get and learns the addresses in them.
- It takes two rules: one that sends the pod's lookups through the proxy, and one that allows the name.
- You allowed one server by name while its neighbor in the same subnet stayed closed.
- Patterns limit what a pod may ask. They must still cover the names the pod's search list tries first, or lookups of Services break.
- A lookup the proxy refuses gets an answer that says so. A lookup sent around the cluster's DNS server is dropped like any other packet no rule allows.
- A name rule works by address, so two names on one address are the same to it. An HTTP rule on the host told them apart.
- The API server is an entity to Cilium. A rule for its address didn't match, because address rules skip pods and nodes by default.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DNS proxy | The part of Cilium's agent that relays pods' lookups, checks them against the rules and reads the answers | Concepts for this lab |
| Time to live (TTL) | How long an answer may be cached, set by whoever runs the name's zone | Concepts for this lab |
| Pattern | A name with wildcards: one star covers one label, and a leading double star any depth | Concepts for this lab |
| Refused | The DNS answer that means the server won't do it for policy reasons | Concepts for this lab |
| Search list | The suffixes a pod's resolver tries on a short name before the name as given | Concepts for this lab |
| Hubble | Cilium's flow observer, which records each DNS question with the proxy's verdict | Part 3 — What the proxy sees, and what it can't |
| Host header | The field of an HTTP request that names the site it is for | Part 3 — What the proxy sees, and what it can't |
| Entity | A peer Cilium knows by what it is, such as the API server, wherever it runs | Part 4 — The API server under a default deny |

## Verify

```console
labctl check netpol-cilium-dns-egress
```

## Security lens

- A DNS allow of `*` is an open channel: data can leave inside the questions. Allow the zones a
  namespace needs, as here.
- The technique has a name, DNS tunneling, and MITRE's catalog of attacker behavior lists it
  because DNS traffic is so ordinary: the hidden data travels in the fields of normal-looking
  queries and answers ([MITRE T1071.004](https://attack.mitre.org/techniques/T1071/004/)).
  Port rules can't see it, since every query goes to the right server on the right port.
- `toFQDNs` trusts the DNS answers. Anyone who can change `ns1`'s records can point `repo.example` at
  another address and open it; protect the DNS server like the firewall it has become.
- Notice it: `hubble observe --protocol dns` on each node shows every question and the proxy's
  verdict, as in Part 3. Watch for `REFUSED` answers to one pod, and for drops to port 53 anywhere
  but CoreDNS: a pod asking other resolvers is trying to get around the proxy.
- Egress to the API server is a privilege: a pod that reaches it can try every token it holds. Open
  it only for the pods that need it, and keep their RBAC roles small.
- The `security-segmentation-microsegmentation` lab shows the same idea outside Kubernetes: a host
  firewall that allows each service only from the clients that need it.

## Further consideration

1. `ns1`'s records have a 60-second TTL. What happens to `web`'s open connection to `repo.example`
   when the record expires and changes, and what does that mean for long downloads?
2. Two names share one address on a shared web host. What does `toFQDNs` for one of them allow, and
   what could limit it further?

## Reference

- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): peers identified only as pods, namespaces and IP blocks, with `ipBlock` for cluster-external addresses (Introduction)
- [Cilium 1.20: layer 7 policies, DNS](https://docs.cilium.io/en/v1.20/security/policy/layer7/#dns-policy-and-ip-discovery): the DNS proxy, `matchName` and `matchPattern`, `*` not crossing dots, the `REFUSED` answer, the DNS rule needed separately (Concepts, Parts 1 and 2)
- [Cilium 1.20: DNS-based layer 3 policy](https://docs.cilium.io/en/v1.20/security/policy/layer3/#dns-based): `toFQDNs` and the addresses learned from answers, `*` within one label and the `**.` prefix for any depth, live connections kept past the TTL (Concepts, Tasks 1–3)
- [Cilium 1.20: entities](https://docs.cilium.io/en/v1.20/security/policy/layer3/#entities-based): `kube-apiserver`, advised over `toServices`; CIDR selectors not matching pods or nodes (Part 4)
- [Cilium 1.20: layer 7 HTTP rules](https://docs.cilium.io/en/v1.20/security/policy/layer7/#http): `method` and `host` (Task 3)
- [Cilium 1.20: Hubble CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/): `hubble observe` and its `--pod`, `--protocol`, `--to-ip` and `--verdict` filters (Part 3)
- [Cilium 1.20: troubleshooting toFQDNs](https://docs.cilium.io/en/v1.20/security/policy/troubleshooting/#troubleshooting-tofqdns-rules): `cilium-dbg fqdn cache list` (Part 1)
- [k3s: CoreDNS customization](https://docs.k3s.io/networking/networking-services#coredns): the `coredns-custom` ConfigMap and its `.server` files (Scenario)
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): the search list and `ndots` (Concepts)
- Cilium [1.2.0 release](https://github.com/cilium/cilium/releases/tag/v1.2.0) (21 August 2018), first DNS-based egress rules, and [1.4 announcement](https://github.com/cilium/cilium.io/blob/main/src/posts/2019-02-12-cilium-14/index.md) (12 February 2019), "DNS Request/Response Aware Security & Visibility": learning from the pods' own lookups, and why (Concepts, Introduction)
- [NPEP-133: FQDN selector for egress traffic](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-133-fqdn-egress-selector.md) (Network Policy API), "Goals": why names are safe to allow and unsafe to deny (Concepts)
- [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html): §4.1.3, the TTL; §4.1.1, the refused response code (Concepts)
- [RFC 2616 §19.6.1.1](https://www.rfc-editor.org/rfc/rfc2616.html#section-19.6.1.1) (HTTP/1.1, June 1999, since replaced): why the Host header became mandatory (Part 3)
- [MITRE T1071.004: Application Layer Protocol: DNS](https://attack.mitre.org/techniques/T1071/004/): DNS tunneling (Security lens)
