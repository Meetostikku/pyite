# Layer 7 rules with Cilium

## Introduction

**What a layer 7 rule is.** `netpol-primer` tells how network policy grew three layers, and how the network plugins added what Kubernetes NetworkPolicy can't say. Reading the request itself is one of those additions. A layer 7 rule judges the application's own protocol, here each Hypertext Transfer Protocol (HTTP) request with its method and path, instead of only addresses and ports. Cilium does it by sending the port's traffic through Envoy, a proxy on each node.

**Why a port isn't enough.** A port once said a lot about the traffic on it. Cilium's documentation
argues that this stopped being true when applications were split into many small services that all
speak HTTP: the same port carries "a wide range of messages across services", so it no longer tells
harmless traffic from harmful ([Cilium:
Introduction](https://docs.cilium.io/en/v1.20/overview/intro/)).

For the shop, reading the item list and changing it are the same port, the same pods and the same
direction. Only the request itself differs, so something has to read the request.

**Where it came from.** Envoy began at Lyft; how it got there, and then into Cilium, is in
`netpol-primer`, "Going deeper: where Envoy came from".

**Where this lab fits.** This is the first lab of the `netpol-cilium` series, on the same shop as `netpol-calico-zero-trust` but with Cilium as the engine. You write the shop's allows in Cilium's own resource, narrow one port to the requests the frontend may send, and read both kinds of refusal in Hubble, Cilium's flow observer. `netpol-cilium-dns-egress` comes next, with rules by name.

## Before you start

- `netpol-primer`: Cilium's own policy, with its identities, CiliumNetworkPolicy, and web request rules in Envoy.
- `netpol-calico-zero-trust`: the same shop closed and opened with Kubernetes NetworkPolicy, one allow at
  each end. This lab writes it in Cilium's words.
- `cilium-primer`: Cilium's agent and its eBPF (extended Berkeley Packet Filter) programs on each node.
- What a web request is made of: a method, a path and a status code in the answer.

This lab explains again everything it uses.

## Scenario

The shop's cluster now runs Cilium 1.20.6 as its network plugin, Service load balancer and policy
engine, with its Envoy proxy, which reads requests, and Hubble, its flow observer, on. The
namespaces `shop` and `pay` start closed, as at the end of Part 1 of `netpol-calico-zero-trust`: a
default deny for both directions, and DNS (the Domain Name System) open.

The team that owns `api` has a new rule: the frontend only reads. It may send HTTP (Hypertext Transfer
Protocol) GET requests under `/api/`, and nothing else; writes will come from another service later. A
port rule can't say that, since GET and POST arrive on the same Transmission Control Protocol (TCP)
port. Cilium's HTTP rules can.

| Pod (namespace/name) | Labels | Node | Serves |
|---|---|---|---|
| `shop/web` | `app=web` | w1 | the frontend; a client only here |
| `shop/api` | `app=api` | w2 | `/api/items` and `/healthz` on TCP 8080 (Service `api.shop`), the application programming interface (API) |
| `dev/probe` | `app=probe` | w1 | the dev team's test server; must not reach `api` |

`kubectl` and the checks run on cp. Each node runs a Cilium agent pod (`cilium-agent` container) and an
Envoy pod (`cilium-envoy`).

## Concepts for this lab

**Identities, not addresses.** Cilium gives every set of pod labels a numeric identity, and the
node's eBPF programs check identities, not addresses. A policy that says "from `app=web`" keeps working
when `web` gets a new address.

**CiliumNetworkPolicy.** Cilium's namespaced resource in `cilium.io/v2`:

| Field | Means |
|---|---|
| `endpointSelector` | the pods the policy applies to, in its namespace; `{}` selects all of them |
| `ingress[].fromEndpoints`, `egress[].toEndpoints` | peers by labels; without a namespace label, in the policy's own namespace |
| `toPorts[].ports` | port and protocol (`TCP`, `UDP`, `ANY`) |
| `toPorts[].rules.http` | requests by `method`, `path` (regular expressions), `host` and `headers` |
| `fromEntities` | peers that aren't pods: `host` (the local node), `remote-node` (the other nodes), `world` |

Like NetworkPolicy, a pod that any policy selects for a direction is isolated in it, and the allows add
up. Cilium enforces Kubernetes NetworkPolicies too, so both kinds can select the same pod.

**Where the HTTP rule is enforced.** A port with HTTP rules is redirected on the node to Envoy. Envoy
reads each request, compares it with the rules, and forwards it or answers it itself. Cilium's
documentation says a request that violates the policy gets "HTTP 403 access denied" back. Unlike a
dropped packet, the client gets an answer at once.

**Why Envoy.** When Cilium took Envoy in place of its own HTTP proxy, it added what it needed to
Envoy: reading connection details from Cilium's eBPF maps, and sending each connection on to where it
was going ([Cilium
1.0.0-rc4](https://github.com/cilium/cilium.io/blob/main/src/posts/16-02-2018-cilium-rc4/index.md)).
The result is that neither pod knows about the proxy, and no program in them has to change.

**What it costs.** A packet filter looks at a packet and lets it go. A proxy ends the connection,
reads the request and opens its way onward, for every request on that port. It is also one more
program the traffic depends on.

In this cluster Envoy runs in its own pod on each node, and Cilium's documentation lists what that
separation buys: the agent can restart, for an upgrade, say, without disturbing the traffic in Envoy
([Cilium: Envoy](https://docs.cilium.io/en/v1.20/security/network/proxy/envoy/)). Use layer 7 rules
where the request matters, and port rules elsewhere.

**One port, one layer.** If one rule allows a port at layer 4 and another adds HTTP rules on the same
port and peer, the documentation says the layer 7 part "will have no effect". The port rule wins.

It surprises people who expect the stricter rule to win. Read it as the union from NetworkPolicy
again: allows add up, and a rule for the whole port already allows every request on it, so a second
rule that allows some of them adds nothing. To narrow a port, replace the wide rule; don't add a
narrow one beside it.

## Part 1 — The allow as a CiliumNetworkPolicy

**Why.** Before narrowing the rule to requests, write it the way Cilium reads it.

```show
title: web's identity is checked at both ends
text: Step through web's connection to api with a CiliumNetworkPolicy at each end.
simplifies: The Service address translation and the replies are left out; identities are drawn by their labels.
stage:
  nodes:
    web: {at: [40, 120], kind: host, label: "shop/web on w1"}
    api: {at: [460, 120], kind: host, label: "shop/api on w2"}
    probe: {at: [40, 260], kind: host, label: "dev/probe on w1"}
  links: [web-api, probe-api]
tables:
  policies:
    columns: [policy, on, allows]
    rows: [["default-deny", "every pod in shop", "nothing"]]
simulate:
  - caption: shop starts closed. web's egress and api's ingress both refuse the connection.
    send: [{from: web, to: api, label: "TCP 8080", drop: "web's egress"}]
  - caption: web-to-api allows web's egress to app=api; api-from-web allows api's ingress from app=web. w1's program sees web's identity leave, w2's sees it arrive.
    tables: {policies: {set: [["web-to-api", "app=web", "egress to app=api, 8080"], ["api-from-web", "app=api", "ingress from app=web, 8080"]]}}
    send: [{from: web, to: api, label: "TCP 8080"}]
    ports: {api:web: {text: allowed, tone: ok}}
  - caption: probe has another identity. No allow names it, so w2 drops it.
    send: [{from: probe, to: api, label: "TCP 8080", drop: "no allow"}]
    ports: {api:probe: {text: denied, tone: bad}}
```

**Task 1.** Allow `web` to reach `api` on TCP 8080 at layer 4.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: api-from-web, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: api}}
  ingress:
    - fromEndpoints: [{matchLabels: {app: web}}]
      toPorts: [{ports: [{port: "8080", protocol: TCP}]}]
---
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: web-to-api, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: web}}
  egress:
    - toEndpoints: [{matchLabels: {app: api}}]
      toPorts: [{ports: [{port: "8080", protocol: TCP}]}]
Y
kubectl exec -n shop web -- wget -qO- -T2 http://api.shop:8080/api/items
```

The port is a string (`"8080"`), as Cilium's examples write it. `web` prints `items`. Read the
identities the agent on w2 knows:

```console on:cp
kubectl -n kube-system exec $(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w2 -o name) -c cilium-agent -- cilium-dbg endpoint list
```

```
ENDPOINT   POLICY (ingress)   POLICY (egress)   IDENTITY   LABELS (source:key[=value])                                                  IPv6   IPv4          STATUS   
           ENFORCEMENT        ENFORCEMENT                                                                                                                    
450        Disabled           Disabled          4          reserved:health                                                                     10.42.3.211   ready   
467        Enabled            Enabled           7357       k8s:app=ledger                                                                      10.42.3.93    ready   
                                                           k8s:io.cilium.k8s.namespace.labels.kubernetes.io/metadata.name=pay                                        
…
2045       Enabled            Enabled           37395      k8s:app=api                                                                         10.42.3.208   ready   
                                                           k8s:io.cilium.k8s.namespace.labels.kubernetes.io/metadata.name=shop                                       
                                                           k8s:io.cilium.k8s.namespace.labels.zone=apps                                                              
                                                           k8s:io.cilium.k8s.policy.cluster=default                                                                  
                                                           k8s:io.cilium.k8s.policy.serviceaccount=default                                                           
                                                           k8s:io.kubernetes.pod.namespace=shop                                                                      
…
```

`--field-selector spec.nodeName=w2` picks the agent pod on w2, where `api` runs; each agent lists only
the pods on its own node. The `POLICY (ingress)` and
`(egress)` columns say whether each direction is enforced, and `IDENTITY` is the number the labels got.

```quiz
question: "api-from-web's fromEndpoints names only app=web. Which pods does it allow?"
choices:
  - text: "Pods labeled app=web in shop, the policy's own namespace"
    correct: true
    why: "Without a namespace label, a CiliumNetworkPolicy's peers are in its own namespace, as with a NetworkPolicy's podSelector."
  - text: "Pods labeled app=web in every namespace"
    why: "That would need the namespace label matched with an expression; a namespaced policy defaults to its namespace."
  - text: "Only the pod named web"
    why: "Selectors match labels, never pod names."
```

## Part 2 — HTTP rules in Envoy

**Why.** The read-only rule is about requests, not ports. Envoy sees the requests.

```show
title: A GET and a POST meet the same rule
text: Step through two requests from web to api after api-from-web gets an HTTP rule.
simplifies: Envoy on w2 is drawn as one hop between the pods; the redirect into it and the TCP handshake are left out.
stage:
  nodes:
    web: {at: [40, 120], kind: host, label: "shop/web"}
    envoy: {at: [270, 120], kind: router, label: "Envoy on w2"}
    api: {at: [500, 120], kind: host, label: "shop/api"}
  links: [web-envoy, envoy-api]
tables:
  api-from-web, port 8080:
    columns: [method, path]
    rows: [["GET", "/api/.*"]]
simulate:
  - caption: web sends GET /api/items. The rule matches, so Envoy forwards it and api answers.
    send: [{from: web, to: envoy, label: "GET /api/items"}, {from: envoy, to: api, label: "GET /api/items", at: 0.5}]
    ports: {envoy:web: {text: "200", tone: ok}}
  - caption: web sends POST /api/items. No rule allows POST, so Envoy answers 403 itself; api never sees the request.
    send: [{from: web, to: envoy, label: "POST /api/items"}, {from: envoy, to: web, label: "403 Forbidden", at: 0.5}]
    ports: {envoy:web: {text: "403", tone: bad}}
  - caption: GET /healthz is a GET, but the path doesn't match /api/.*, so it gets 403 too.
    send: [{from: web, to: envoy, label: "GET /healthz"}, {from: envoy, to: web, label: "403 Forbidden", at: 0.5}]
```

**Predict.** After the change, what does `wget --post-data` print: nothing until a timeout, or an
HTTP status at once?

**Task 2.** Replace `api-from-web`'s port rule with an HTTP rule: GET under `/api/` only.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: api-from-web, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: api}}
  ingress:
    - fromEndpoints: [{matchLabels: {app: web}}]
      toPorts:
        - ports: [{port: "8080", protocol: TCP}]
          rules:
            http: [{method: GET, path: "/api/.*"}]
Y
kubectl exec -n shop web -- wget -qO- -T2 --post-data=x http://api.shop:8080/api/items
```

| Piece | Does |
|---|---|
| `rules.http` | sends this port's traffic from these peers through Envoy |
| `method: GET` | a regular expression for the method; `GET` matches GET only |
| `path: "/api/.*"` | a regular expression for the path: `/api/` then anything |
| `--post-data=x` | makes busybox wget send a POST with the body `x` |

```
wget: server returned error: HTTP/1.1 403 Forbidden
command terminated with exit code 1
```

`web-to-api` needed no change: web's egress is still allowed at layer 4.

```quiz
question: "A colleague adds a second policy on api that allows TCP 8080 from app=web with no HTTP rules. What happens to web's POST?"
choices:
  - text: "It reaches api: a layer 4 allow on the same port and peer makes the HTTP rule have no effect"
    correct: true
    why: "Cilium's documentation says the layer 7 part of the other rule has no effect when a layer 4 rule allows the same port."
  - text: "It still gets 403, because HTTP rules are stricter"
    why: "Allows add up; the plain port allow already lets every request through."
  - text: "Both policies are rejected as conflicting"
    why: "Cilium accepts both; policies never conflict, they combine."
```

## Part 3 — Two kinds of refusal in Hubble

**Why.** An HTTP refusal and a dropped packet look different to the client, and different in Hubble.
The node's own health checks are the second kind.

```show
title: Refused by Envoy, or dropped by the node
text: Step through web's POST and cp's health check, and how Hubble reports each.
simplifies: Hubble's lines are shortened to their verdict; the exact lines come from the run below.
stage:
  nodes:
    web: {at: [40, 40], kind: host, label: "shop/web"}
    cp: {at: [40, 220], kind: router, label: "cp (host)"}
    api: {at: [460, 130], kind: host, label: "shop/api on w2"}
  links: [web-api, cp-api]
tables:
  hubble on w2:
    columns: [from, what Hubble shows]
    rows: [["shop/web", "http-request, POST refused at layer 7"]]
simulate:
  - caption: web's POST reaches Envoy, which refuses it. Hubble shows an http-request with a drop verdict and the method and path.
    send: [{from: web, to: api, label: "POST", drop: "403"}]
  - caption: cp's health check connects to api's address on 8080. No policy allows cp, so w2's program drops the SYN. Hubble shows a policy drop at layer 3/4, from the identity remote-node.
    tables: {hubble on w2: {set: [["cp (remote-node)", "TCP SYN, Policy denied"]]}}
    send: [{from: cp, to: api, label: "SYN :8080", drop: "policy"}]
  - caption: api-health allows GET /healthz from the host and the other nodes. cp's check gets ok; web's GET /healthz still gets 403.
    tables: {hubble on w2: {set: [["cp (remote-node)", "http-request, GET /healthz forwarded"]]}}
    send: [{from: cp, to: api, label: "GET /healthz"}]
    ports: {api:cp: {text: "ok", tone: ok}}
```

Find w2's agent, where `api` runs, and read its HTTP flows:

```console on:cp
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w2 -o name)
kubectl -n kube-system exec $a -c cilium-agent -- hubble observe --namespace shop --protocol http --last 10
```

```
…
Dec 25 06:45:01.701: shop/web:40246 (ID:57998) -> shop/api:8080 (ID:37395) http-request DROPPED (HTTP/1.1 POST http://api.shop:8080/api/items)
Dec 25 06:45:01.702: shop/web:40246 (ID:57998) <- shop/api:8080 (ID:37395) http-response FORWARDED (HTTP/1.1 403 0ms (POST http://api.shop:8080/api/items))
```

Each refused request is two flows: the request, `DROPPED` by Envoy, and the 403 it answered with,
`FORWARDED` back to `web`.

| Piece | Does |
|---|---|
| `--field-selector spec.nodeName=w2` | picks the pod on w2 from the agents' DaemonSet |
| `-o name` | prints it as `pod/<name>`, which `kubectl exec` takes |
| `hubble observe --namespace shop --protocol http` | flows to or from `shop`, HTTP ones only, as w2's agent saw them |

Now try cp's health check, from the node itself to `api`'s pod address:

```console on:cp
curl -s -m 3 http://$(kubectl get pod -n shop api -o jsonpath='{.status.podIP}'):8080/healthz; echo rc=$?
kubectl -n kube-system exec $a -c cilium-agent -- hubble observe --to-pod shop/api --verdict DROPPED --last 5
```

```
rc=28
Dec 25 06:45:24.733: 10.42.0.237:39468 (remote-node) <> shop/api:8080 (ID:37395) Policy denied DROPPED (TCP Flags: SYN)
Dec 25 06:45:25.758: 10.42.0.237:39468 (remote-node) <> shop/api:8080 (ID:37395) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 25 06:45:25.758: 10.42.0.237:39468 (remote-node) <> shop/api:8080 (ID:37395) Policy denied DROPPED (TCP Flags: SYN)
…
```

`curl -m 3` gives up after 3 seconds; `rc=28` is curl's exit code for a timeout. The drop is in w2's program, before any proxy, from the identity
`remote-node`: cp is another node, not a pod.

**Task 3.** Let the nodes' health checks read `/healthz`.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: api-health, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: api}}
  ingress:
    - fromEntities: [host, remote-node]
      toPorts:
        - ports: [{port: "8080", protocol: TCP}]
          rules:
            http: [{method: GET, path: "/healthz"}]
Y
```

`host` is the node `api` runs on, w2; `remote-node` is every other node. The two policies' HTTP rules
add up per peer: `web` may GET `/api/…`, the nodes may GET `/healthz`.

### What happened

Port 8080 on `api` now goes through Envoy for both peers. A request that matches no rule gets 403, and
a peer no rule names is dropped before Envoy.

The two refusals tell you where to look. HTTP defines 403 as a server that "understood the request
but refuses to fulfill it" ([Request for Comments (RFC) 9110
§15.5.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.4)): the connection works, and a
rule about requests said no. A dropped packet gets no answer, and Cilium's documentation says denied
applications then see connection timeouts ([Cilium: policy enforcement
modes](https://docs.cilium.io/en/v1.20/security/policy/intro/)).

One caution: an application can send a 403 of its own, so check Hubble before you blame the policy.

```quiz
question: "cp's health check timed out before Task 3, while web's POST got 403 at once. Why the difference?"
choices:
  - text: "No rule named cp's identity, so w2 dropped its SYN; web was allowed to connect, and Envoy refused the request"
    correct: true
    why: "HTTP rules apply only to peers a rule names; other peers are dropped at layer 3/4, with no answer."
  - text: "Envoy answers 403 only for pods"
    why: "Envoy only sees connections the policy sends to it; cp's never got there."
  - text: "The health check used curl, which waits longer"
    why: "The client doesn't matter; the drop happened before any HTTP was exchanged."
```

## Summary

- You wrote the shop's allow as a CiliumNetworkPolicy. It reads like a NetworkPolicy, and it is checked by identity, which comes from a pod's labels and not from its address.
- A port rule can't tell a read from a change. An HTTP rule can, because Envoy on the node reads each request.
- A request that no rule allows gets a 403 at once, from Envoy. A sender that no rule names is dropped and waits for a timeout.
- Hubble shows the difference: a refused request with its method and path, or a policy drop of the first packet.
- The nodes are peers too. Their health checks needed a rule of their own, by entity.
- If another rule allows the whole port to the same peer, the HTTP rule has no effect. Replace the wide rule; don't add a narrow one beside it.
- Every request on the port now passes through a proxy, so use layer 7 rules where the request matters and port rules elsewhere.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Identity | The number Cilium gives a set of pod labels, checked in place of an address | Concepts for this lab |
| CiliumNetworkPolicy | Cilium's own policy resource for one namespace | Concepts for this lab |
| Envoy | The proxy on each node that reads requests, and forwards or answers them | Concepts for this lab |
| HTTP rule | An allow by method, path, host or headers, on a port | Concepts for this lab |
| Entity | A peer that isn't a pod, such as the local node, the other nodes or the world outside | Concepts for this lab |
| Layer 7 refusal | A request Envoy answered with 403 on a working connection | Part 3 — Two kinds of refusal in Hubble |
| Policy drop | A packet dropped by the node's program before any proxy, with no answer | Part 3 — Two kinds of refusal in Hubble |

## Verify

```console
labctl check netpol-cilium-l7
```

## Security lens

- HTTP rules need requests Envoy can read. With TLS (Transport Layer Security) between the pods, the
  requests are encrypted end to end; plan the rule together with the encryption.
- Notice it: Hubble on each node shows every refused request with method and path. A rising count of
  refused POSTs from one pod is worth an alert.
- `fromEntities: [host, remote-node]` trusts every process on every node. Keep such rules to the
  health paths, as here.
- The `security-segmentation-microsegmentation` lab shows the same idea outside Kubernetes: a host
  firewall that allows each service only from the clients that need it.

## Further consideration

1. The api team later lets `pay/ledger` POST to `/api/orders`. Write the rule, and say where it goes:
   a new policy, or a second entry in `api-from-web`?
2. Envoy adds a hop for every request on the port. What would you measure before turning on HTTP
   rules for a busy service?

## Reference

- [Cilium 1.20: layer 7 policies](https://docs.cilium.io/en/v1.20/security/policy/layer7/): HTTP rules by method and path, the 403 answer, a layer 4 rule on the same port overriding layer 7 (Concepts, Part 2)
- [Cilium 1.20: layer 3 policies](https://docs.cilium.io/en/v1.20/security/policy/layer3/): endpoint selectors, entities `host`, `remote-node` and `world` (Concepts, Task 3)
- [Cilium 1.20: Kubernetes constructs in policy](https://docs.cilium.io/en/v1.20/security/policy/kubernetes/): namespaced policies and peers in the policy's namespace, NetworkPolicy and CiliumNetworkPolicy together (Concepts, Part 1)
- [Cilium 1.20: policy overview](https://docs.cilium.io/en/v1.20/security/policy/intro/): identities, isolation by selection, allows adding up (Concepts)
- [Cilium 1.20: Hubble CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/): `hubble observe` and its filters (Part 3)
- [Cilium 1.20: Introduction to Cilium and Hubble](https://docs.cilium.io/en/v1.20/overview/intro/): why ports no longer tell application traffic apart (Concepts)
- [Cilium 1.0.0-rc4 announcement](https://github.com/cilium/cilium.io/blob/main/src/posts/16-02-2018-cilium-rc4/index.md) (16 February 2018): Envoy replacing Cilium's own HTTP proxy (Concepts)
- [Cilium 1.20: Envoy](https://docs.cilium.io/en/v1.20/security/network/proxy/envoy/): Envoy in its own DaemonSet, and the benefits (Concepts)
- [RFC 9110 §15.5.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.4) (HTTP Semantics): the 403 status code (Part 3)
- [Cilium 1.20: policy enforcement modes](https://docs.cilium.io/en/v1.20/security/policy/intro/), "Policy Deny Response Handling": silent drops and timeouts by default (Part 3)
