# Gateway API troubleshooting

## Introduction

**Where this lab starts.** `gw-primer` told the story of the Gateway API, the Kubernetes application programming interface (API) for incoming traffic: one shared Ingress object became a GatewayClass, Gateways and routes, each with its own owner. The `gw-edge` series then built a shared Gateway with an address, a listener per team, certificates and detailed routes.

**The problem it solves.** On a shared Gateway, the person who sees a failure is rarely the person who can fix it. A user knows only what the browser shows. The proxy's configuration is built from objects that several teams write, and any one of them can stop a request. Troubleshooting here means finding which object stopped it, and whose it is.

**Where it came from.** The Gateway API was designed with that search in mind. Its troubleshooting guide says the project wanted to end the need to read an implementation's logs: as far as possible, the state of an object should be visible on the object itself ([Gateway API: Troubleshooting and status](https://gateway-api.sigs.k8s.io/docs/concepts/troubleshooting/)). So every Gateway, listener and route reports its own conditions, and this lab reads them.

**Where this lab fits.** This is the last lab of the Gateway API module. It runs the edge the `gw-edge` series built and gives you tickets to work from the symptom to the cause, one level at a time. The next module starts with `k8sops-reading-method`, a triage method for the whole cluster network.

## Before you start

- The `gw-edge` series built this cluster's edge step by step: Gateway `infra/shared` at
  `198.51.100.20`, announced over the Border Gateway Protocol (BGP), with listeners per team, a
  ReferenceGrant, HTTP Secure (HTTPS: the Hypertext Transfer Protocol, HTTP, over Transport Layer
  Security, TLS), passthrough and a GRPCRoute. Here it is already running, and three tickets came in after this morning's changes.
- `gw-primer` explains every object of the Gateway API, the Kubernetes application programming
  interface (API) for incoming traffic, that the tickets touch.
- You should be able to read the status of a Gateway and of a route, and to send a test request from the client with curl and openssl, as the series did.

This lab explains again everything it uses.

## Scenario

You are on Chihiro's platform team. The shared Gateway serves four teams through one address, and three
users have opened tickets. None of them can see the cluster; each only knows what their browser or their
team told them. Work each ticket from the symptom to its cause, fix it where it was caused, and confirm it
from `client`, the users' side.

| Node | Role | Address |
|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31`, `10.0.2.1/31` |
| `leaf1`, `leaf2` | rack leaves, AS 65101 and 65102; peer group `K8S` for the nodes | `192.168.1.1/24`, `192.168.2.1/24` |
| `cp` | control plane, rack 1; `kubectl` runs here | `192.168.1.10` |
| `w1`, `w2` | workers in rack 1 and rack 2 | `192.168.1.11`, `192.168.2.12` |
| `client` | a user's machine on leaf2 | `192.168.20.100` |
| Gateway `infra/shared` | Cilium, Envoy on every node | `198.51.100.20` |

| Host name | Owner (namespace) | Should answer from |
|---|---|---|
| `hello.example` (HTTP) | platform team (`infra`) | `hello` |
| `shop.example` (HTTPS; HTTP redirects) | shop (`shop`) | `web`, `/pay` from `payments/checkout` |
| `blog.example` (HTTP and HTTPS) | blog (`blog`) | `blog` |
| `vault.example:8443` (TLS passthrough) | vault (`vault`) | `vault` |
| `grpc.example` (gRPC) | grpc (`grpc`) | `grpc-v1`, `grpc-v2` |

## Concepts for this lab

### Where a request can stop

A request to the Gateway passes four levels, each owned by someone, and each with its own status:

| Level | Object | Status to read | Stops the request when |
|---|---|---|---|
| 1 | the address | the Gateway's `ADDRESS`, the leaves' routes | the address isn't assigned or announced |
| 2 | the listener | `status.listeners[]`: `attachedRoutes`, `ResolvedRefs`, `Programmed` | no listener matches the port and host name, or its certificate can't be used |
| 3 | the route | `status.parents[]`: `Accepted`, `ResolvedRefs`, per parent | the route isn't attached to that listener, or a backend reference is refused |
| 4 | the backend | the Service's endpoints, the pods | no ready pods |

Envoy, the proxy on every node, carries out what these objects say.

Each request meets exactly one listener, the one whose host name matches it most specifically. If that
listener has no route for the request, the answer is a 404, even if another listener would have had one.

**Why the levels exist.** The levels follow the people. The Gateway API was designed for shared
clusters, where the person who runs the entry point and the person who owns the application are
different, and each has an object of their own ([Roles and
personas](https://gateway-api.sigs.k8s.io/docs/concepts/roles-and-personas/)). That helps you twice.
Each level can be checked without understanding the others, and once you know the level, you know
whom to talk to.

The cost is that an object can be correct on its own and still not fit its
neighbor, so read both sides of every connection.

### Reading a route's status

`status.parents` has one entry per `parentRef`, and each entry is written by the controller,
`io.cilium/gateway-controller`. `kubectl apply` stores any valid route; it doesn't check that a listener
exists or that a reference is allowed. Only the status says so:

| Condition | Reason | Means |
|---|---|---|
| `Accepted=True` | `Accepted` | attached to this parent |
| `Accepted=False` | `NoMatchingParent` | no listener with that `sectionName` or port |
| `Accepted=False` | `NotAllowedByListeners` | the listener's `allowedRoutes` excludes this route |
| `ResolvedRefs=False` | `RefNotPermitted` | a backend in another namespace isn't allowed by a ReferenceGrant |
| `ResolvedRefs=False` | `BackendNotFound` | the backend doesn't exist |

A route with two parents can be attached to one and not the other, so a site can work on one port and
fail on another.

**What the conditions promise.** Accepted means that enough of the object is valid to generate some
configuration, not that all of it is. Programmed means that the configuration has been sent to the
proxy and should work soon. The project chose that word over Ready, which would claim that traffic
flows at the moment you read it, and most implementations can't promise that
([GEP-1364](https://gateway-api.sigs.k8s.io/geps/gep-1364/), a Gateway Enhancement Proposal). So a
healthy status narrows the search, and only a request from the client ends it.

**Why status and not logs.** The project's guide says it wanted to spare users from reading an
implementation's logs, and gives one rule above the rest: check an object's conditions first. Each
condition also records the generation of the object it describes. If that is older than the object,
the controller hasn't dealt with your latest change yet, and the status you are reading is about the
previous one ([Troubleshooting and
status](https://gateway-api.sigs.k8s.io/docs/concepts/troubleshooting/)).

### References and grants

A route can name a backend in another namespace, and a listener can name a certificate Secret in
another namespace. Either reference works only if the owner of the namespace being referred to allows it
with a ReferenceGrant. A ReferenceGrant allows references *into* its own namespace.

Its `from` lists who
may refer (a group, a kind and a namespace, all three required); its `to` lists what (a group and a kind,
optionally one name). A reference that no grant matches gets `ResolvedRefs=False`, reason
`RefNotPermitted`, and the specification says a request sent to a refused backend gets HTTP status 500.

**Why the owner has to agree.** A shared proxy can often reach many pods, so without a check, anyone who
can write a route could borrow its reach. Kubernetes had already met this problem: CVE-2021-25740
(Common Vulnerabilities and Exposures, the public list of security flaws) was published in July 2021
for forwarding traffic to another namespace's backends ([Kubernetes issue
103675](https://github.com/kubernetes/kubernetes/issues/103675)).

The Gateway API's answer is a
handshake that takes both namespaces ([GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/)).
A grant only allows something, and the proposal models further trust with further grants, so the
effect is that two grants have nothing to conflict over.

A reference can fail for many reasons that look alike from outside: no grant at all, a grant whose `from`
names another kind or namespace, a `to` with the wrong group (Services are in the core group, written
`""`) or another name, a backend name or port that doesn't exist (`BackendNotFound`), or a Service with no
ready endpoints. The condition's reason and message tell these apart; read them before changing anything.

### What a browser checks

A browser's "not private" warning means the TLS certificate failed one of its checks: its chain doesn't
lead to a trusted certificate authority, it has expired or isn't valid yet, or none of its names (the
subject alternative name) is the host the browser asked for.

The certificate itself can be wrong, or the
listener can name the wrong Secret, or a request can meet another listener than the one you expect. `openssl s_client -servername <host> -verify_hostname <host> -CAfile <ca>` makes
both checks and prints `Verify return code`, with the reason when it isn't `0 (ok)`. The certificate a
listener presents comes from the Secret in its `certificateRefs`.

**Which certificate you see depends on the name you ask for.** Many sites share one address, so the
client names the site in the first message of the handshake. The
extension that carries the name was defined for servers that host several virtual servers at one
network address ([Request for Comments (RFC) 3546 §3.1](https://www.rfc-editor.org/rfc/rfc3546.html#section-3.1)). A test that connects to
the bare address sends no name, so it may be shown a different certificate than a browser is. Always
test with the name the user typed.

## How to work a ticket

```mermaid
flowchart TD
  S[Symptom from client] --> A{Does the address answer at all?}
  A -- no --> F[Fabric: leaves' routes, BGP, the Gateway's ADDRESS]
  A -- yes --> L{Which listener takes it? Does it count routes?}
  L -- "0 routes" --> R1[Route status: Accepted, per parent]
  L -- routes --> R2{Route ResolvedRefs?}
  R2 -- False --> G[References: grants, backend names]
  R2 -- True --> B[Backend: endpoints and pods]
  L -- TLS warning --> C[Certificate: s_client, then the listener's Secret]
```

1. Reproduce from `client`, with the same host name, port and scheme the user used.
2. Work down the levels; stop at the first one whose status isn't what it should be.
3. Fix it there, in the object its owner writes, and confirm from `client` again.

The commands you need:

```bash on:cp
kubectl -n infra get gateway shared -o yaml | sed -n '/^status:/,$p'
kubectl get httproute -A
kubectl -n <namespace> get httproute <name> -o yaml | sed -n '/^status:/,$p'
kubectl get referencegrant -A
```

- `-o yaml` prints the whole object as stored, `spec` first and `status` last.
- `sed -n '/^status:/,$p'` keeps only the status: `-n` tells sed to print nothing unless asked, and
  `/^status:/,$p` asks it to print (`p`) every line from the one that starts with `status:` to the last
  line of the input (`$`). Change `status` to `spec` to see what the owner wrote instead.
- `-A` (all namespaces) lists the object type across the cluster, with a `NAMESPACE` column.

Some commands below use `-o jsonpath='…'`, which prints chosen fields instead of the whole object.
`{.status.listeners[*].name}` walks the path and prints every listener's name; `{range X}…{end}` repeats
what is between them for each item of list `X`, so `{range .status.listeners[*]}{.name}: {.attachedRoutes}{"\n"}{end}`
prints one line per listener; `[?(@.type=="Accepted")]` keeps only the list items whose field matches.

## Part 1 — Ticket 1: blog.example shows a 404

> *From the blog team:* "Since this morning's change, blog.example shows a 404 instead of our front page.
> The secure site still opens, but it gives a warning (that's ticket 3). We didn't touch our pods."

**Reproduce.**

```bash on:client
curl -s -i -m3 -H 'Host: blog.example' http://198.51.100.20/ | head -3
curl -s -i -m3 -H 'Host: hello.example' http://198.51.100.20/ | head -1
```

```text
HTTP/1.1 404 Not Found
date: Fri, 25 Dec 2026 03:28:53 GMT
server: envoy
HTTP/1.1 200 OK
```

The address answers, and `hello.example` on the same port works, so levels 1 and 2 are not the whole
story. Something answers for `blog.example` with a 404: Envoy, with no route to send it to.

**Investigate.** Start at the listeners: which one takes `blog.example` on port 80, and how many routes
does it have?

```bash on:cp
kubectl -n infra get gateway shared -o jsonpath='{range .status.listeners[*]}{.name}: {.attachedRoutes}{"\n"}{end}'
kubectl -n blog get httproute blog -o yaml | sed -n '/^spec:/,$p'
```

```show
title: "Ticket 1: the evidence, level by level"
text: Step through what each level says about a request for blog.example on port 80.
simplifies: Evidence only, in the order you read it; the conclusion is yours.
scene:
  type: table
  from: "gw-troubleshooting, ticket 1"
tables:
  Evidence:
    columns: [level, what you read, says]
    rows: []
simulate:
  - caption: Level 1. client gets an answer from 198.51.100.20, and hello.example works on the same port.
    tables: {Evidence: {set: [["1 address", "curl hello.example", "200"]]}}
  - caption: Level 2. Listener blog has hostname blog.example, so it takes the request. Read its attachedRoutes.
    tables: {Evidence: {set: [["2 listener blog", "status.listeners", "attachedRoutes: ?"]]}}
  - caption: Level 3. Route blog's status has one entry per parentRef. Read each entry's conditions and reason, then follow the reason to its cause.
    tables: {Evidence: {set: [["3 route blog", "status.parents", "two entries: read both"]]}}
```

The Concepts table says what each reason means. A route's `spec` (what its owner asked for) and the
Gateway's `spec` (what the operator offers) together explain any reason you find.

**Task 1.** Make `http://blog.example/` answer from the blog team's service again. Fix the cause in the
object where it was caused, and change nothing on Gateway `shared` or the blog pods.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Route `blog` asked for a listener named `blogs` in its first `parentRef`, and Gateway `shared` has no
listener by that name, so that entry said `Accepted=False` with reason `NoMatchingParent`. The second
`parentRef`, listener `blog-https`, was fine, which is why the secure site still opened. Listener `blog`
had no route, and Envoy answered requests for `blog.example` on port 80 with a 404, because a request
never falls back to another listener. `kubectl apply` stored the route without complaint: only its status
said it went nowhere.

Renaming the listener would also have made the route attach, but the Gateway is the
platform team's object and every other team's routes name its listeners too; the mistake was in the route.

</details>

## Part 2 — Ticket 2: the new pay page fails

> *From the shop team:* "Our new pay page, shop.example/pay, fails with a server error. The payments team
> says their checkout service is up and they set up access for us last week."

**Reproduce.**

```bash on:client
curl -s -m3 -o /dev/null -w '%{http_code}\n' --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 https://shop.example/pay
curl -s -m3 -o /dev/null -w '%{http_code}\n' --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 https://shop.example/
```

```text
500
200
```

The front page works and `/pay` doesn't, so the listener and the route are attached; the trouble is in
one rule, or below it.

**Investigate.** Read route `shop`'s conditions, then what allows its references.

The first command prints each condition of the route's first parent (`parents[0]`; route `shop` has
one) with its message. The second prints every grant in the cluster on one line each: its namespace and
name, then its `from` and `to` lists as JSON (JavaScript Object Notation). The third lists the endpoint slices of the Services in
`payments`, with the pod addresses behind them.

```bash on:cp
kubectl -n shop get httproute shop -o jsonpath='{range .status.parents[0].conditions[*]}{.type}={.status} {.reason}: {.message}{"\n"}{end}'
kubectl get referencegrant -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}: from {.spec.from} to {.spec.to}{"\n"}{end}'
kubectl -n payments get endpointslices
```

```show
title: "Ticket 2: the evidence, level by level"
text: Step through what each level says about https://shop.example/pay.
simplifies: Evidence only, in the order you read it; the conclusion is yours.
scene:
  type: table
  from: "gw-troubleshooting, ticket 2"
tables:
  Evidence:
    columns: [level, what you read, says]
    rows: []
simulate:
  - caption: Levels 1 and 2. shop.example/ answers 200 on the same listener, so the address, the listener and its certificate work.
    tables: {Evidence: {set: [["1-2 address, listener", "curl shop.example/", "200"]]}}
  - caption: Level 3. Route shop is attached; read its ResolvedRefs condition and its message.
    tables: {Evidence: {set: [["3 route shop", "status.parents[0]", "Accepted=True; ResolvedRefs: ?"]]}}
  - caption: "Level 4. Read every object that could allow or block the reference: the backend's endpoints, and each grant's namespace, from and to."
    tables: {Evidence: {set: [["4 backend checkout", "endpointslices", "ready: ?"], ["grants", "kubectl get referencegrant -A", "namespace, from, to: ?"]]}}
```

**Task 2.** Make `https://shop.example/pay` answer from `checkout` in `payments`. Fix the cause where it
was caused; route `shop` and Service `checkout` stay as they are, and the access you allow is no wider
than HTTPRoutes in `shop` to Services in `payments`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The payments team had written the ReferenceGrant, but in namespace `shop`, the namespace the reference
comes *from*. A grant allows references into its own namespace only, so a grant in `shop` allows nothing
into `payments`, and route `shop` reported `ResolvedRefs=False` with `RefNotPermitted` for its `/pay` rule;
Envoy answered that rule with a 500, as the specification asks.

The design puts the grant with the owner
of the target on purpose: only the payments team can decide who may send traffic to its Services. The fix
is the same grant in `payments`; the check also makes sure nobody widened it on the way.

</details>

## Part 3 — Ticket 3: browsers warn about blog's secure site

> *From a reader:* "When I open https://blog.example, my browser says the connection isn't private. The
> shop's site is fine."

**Reproduce.** `client` trusts the lab certificate authority the way readers' browsers would trust a
public one.

```bash on:client
openssl s_client -connect 198.51.100.20:443 -servername blog.example -verify_hostname blog.example \
  -CAfile /opt/pyite/lab-ca/ca.crt </dev/null 2>/dev/null | grep -E '^(subject|issuer)=|Verify return'
curl -s -m3 -o /dev/null -w '%{http_code}\n' --cacert /opt/pyite/lab-ca/ca.crt --resolve blog.example:443:198.51.100.20 https://blog.example/ || echo "curl refused the certificate"
```

```text
…
Verify return code: 62 (hostname mismatch)
000
curl refused the certificate
```

`subject=` and `issuer=` are the names the certificate gives for itself and for who signed it; read
yours. **Investigate.** Which listener served that certificate, and where does it get it from?

```bash on:cp
kubectl -n infra get gateway shared -o yaml | grep -B3 -A6 'hostname: blog.example'
kubectl -n infra get gateway shared -o jsonpath='{range .status.listeners[*]}{.name}: {range .conditions[*]}{.type}={.status}({.reason}) {end}{"\n"}{end}'
kubectl -n infra get secret blog-cert -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -subject -ext subjectAltName -dates
```

`grep -B3 -A6 'hostname: blog.example'` shows each listener for that host name with 3 lines before and
6 after the match, enough for its name, port, mode and `certificateRefs`. The jsonpath line prints every
listener's conditions. In the last command, `-o jsonpath='{.data.tls\.crt}'` prints the certificate stored in the Secret, base64-encoded as all Secret
data is; `base64 -d` decodes it, and `openssl x509` shows its names and dates.

```show
title: "Ticket 3: the evidence, level by level"
text: Step through what each level says about https://blog.example.
simplifies: Evidence only, in the order you read it; the conclusion is yours.
scene:
  type: table
  from: "gw-troubleshooting, ticket 3"
tables:
  Evidence:
    columns: [level, what you read, says]
    rows: []
simulate:
  - caption: The handshake happens, and a page could be served, so the address, the listener and the route work. The browser objects to the certificate.
    tables: {Evidence: {set: [["client", "openssl s_client", "Verify return code: ?"]]}}
  - caption: The listener for blog.example on 443 names a Secret in certificateRefs.
    tables: {Evidence: {set: [["2 listener", "certificateRefs", "Secret name: ?"]]}}
  - caption: Read the certificate inside that Secret, its subject alternative name and dates, and compare them with the host the reader asked for.
    tables: {Evidence: {set: [["Secret", "openssl x509 -ext subjectAltName", "names: ?"]]}}
```

`pyite-cert <name>` issues a certificate from the lab CA, as in `gw-edge-tls`.

**Task 3.** Make `https://blog.example/` present a certificate that a client trusting the lab CA accepts
for `blog.example`. Fix it where the listener gets its certificate, keep listener names and ports as they
are, and confirm from `client` with `-verify_hostname`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Listener `blog-https` named Secret `blog-cert`, and that Secret held the certificate and key issued for
`shop.example`. Its chain and dates were fine, so only the name check failed: `Verify return code: 62
(hostname mismatch)`, which a browser shows as "not private". Nothing in the Gateway's status warns about
this, because the Secret is a valid TLS Secret; only a client that checks names notices. Issuing a
certificate for `blog.example` and putting it in the Secret fixes it without touching the Gateway, and
Envoy picks up the new certificate from the Secret.

</details>

## Summary

- A request to a Gateway passes four levels: the address, the listener, the route and the backend. Each has an owner and a status of its own, so work down and stop at the first level that isn't as it should be.
- Applying an object only stores it. Read the conditions and their reasons to learn what the controller did with it.
- Each condition records which generation of the object it describes. If that is older than the object, the status is about the previous version, not your latest change.
- Accepted means that enough of an object is valid to use, and Programmed means that the configuration was sent to the proxy. A healthy status narrows the search; only a request from the client ends it.
- Reproduce a problem with the same host name, port and scheme the user had, fix it in the object where it was caused, and confirm from the client.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Level | One of the four stages a request passes, each with its own owner and status | Where a request can stop |
| Listener | The entry point that takes a request; exactly one per request, the most specific host name | Where a request can stop |
| Condition | A type, true or false, a reason and a message in an object's status | Reading a route's status |
| Parent status | What the controller says about a route for one parent it names | Reading a route's status |
| Accepted | Enough of the object is valid to generate some configuration | Reading a route's status |
| Programmed | The configuration has been sent to the proxy and should work soon | Reading a route's status |
| Generation | The version of an object that a condition describes | Reading a route's status |

## Verify

```console
labctl check gw-troubleshooting
```

## Implementation notes

- The lab sets up Cilium, the applications and the Gateway in the background after the nodes register;
  its log is `/var/log/pyite-setup.log` on `cp`. Wait for the baseline check before starting.
- Envoy picks up Gateway API changes a few seconds after the status changes; the checks retry for up to
  30 seconds.

## Security lens

- A route can be stored without error and do nothing. Notice it: alert on routes whose
  `status.parents` has `Accepted=False` or `ResolvedRefs=False`. Stop it: check status in the pipeline
  that applies routes, not only the result of `kubectl apply`.
- A grant wider than its purpose (all Services, or `from` several namespaces) lets in more than its owner
  meant to. Stop it: name the one Service in `to`.
- A listener's Secret holds a private key. Whoever can read the Gateway's Secrets can impersonate every
  name they cover. Stop it: one certificate and Secret per name, kept in the Gateway's namespace and
  readable only by the platform team.

## Further consideration

1. What kinds of problem would an alert on status conditions catch before any user does, and what kinds
   need a check from outside the cluster?
2. Each team owns the objects in its own namespace, and the platform team owns the Gateway. For each
   ticket, whose object did you change, and who would have had to approve that change in a real company?

## Reference

- [Gateway API: Troubleshooting](https://gateway-api.sigs.k8s.io/docs/concepts/troubleshooting/): status conditions on Gateways, listeners and routes as the first place to look, the state of an object visible on the object (Introduction, Concepts, How to work a ticket)
- [Cilium 1.20: Gateway API troubleshooting](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/troubleshooting/): Programmed and the address, listener conditions and attached routes, route status (Concepts)
- [Gateway API v1.6.3: shared_types.go](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/shared_types.go): route condition reasons `NoMatchingParent`, `NotAllowedByListeners`, `RefNotPermitted`, `BackendNotFound` (Concepts)
- [Gateway API v1.6.3: httproute_types.go](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/httproute_types.go): status 500 for a refused backend (Concepts)
- [Gateway API: Hostnames](https://gateway-api.sigs.k8s.io/docs/concepts/hostnames/): a request goes to the most specific matching listener (Concepts)
- [Gateway API: ReferenceGrant](https://gateway-api.sigs.k8s.io/reference/api-types/referencegrant/): `from`, `to`, what a grant covers (Concepts)
- [Gateway API: TLS configuration](https://gateway-api.sigs.k8s.io/guides/user-guides/tls/): `certificateRefs` on a listener (Concepts, Part 3)
- [OpenSSL: s_client](https://docs.openssl.org/3.0/man1/openssl-s_client/): `-servername`, `-verify_hostname`, `-CAfile`, `Verify return code` (Concepts, Part 3)
- [Kubernetes: Secrets](https://kubernetes.io/docs/concepts/configuration/secret/): TLS Secrets, base64-encoded data (Part 3)
- [Gateway API: Roles and personas](https://gateway-api.sigs.k8s.io/docs/concepts/roles-and-personas/): shared clusters, and an object for each role (Concepts)
- [Gateway API: GEP-1364, status and conditions](https://gateway-api.sigs.k8s.io/geps/gep-1364/): what Accepted and Programmed promise (Concepts)
- [Kubernetes issue 103675, CVE-2021-25740](https://github.com/kubernetes/kubernetes/issues/103675) and [GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/): why a reference across namespaces needs both sides (Concepts)
- [RFC 3546 §3.1](https://www.rfc-editor.org/rfc/rfc3546.html#section-3.1): the server name in the TLS handshake, and why it was added (Concepts)
