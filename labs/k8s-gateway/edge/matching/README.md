# Rules, canaries, mirrors, gRPC and timeouts

## Introduction

**Where this lab starts.** `gw-primer` told the story of the Gateway API, the Kubernetes application programming interface (API) for incoming traffic: one shared Ingress object became a GatewayClass, Gateways and routes, each with its own owner. The earlier `gw-edge` labs gave the shared Gateway an address, a listener per team, and Transport Layer Security (TLS). This lab is about the routes themselves: what a rule can match, and what it can do with a request.

**The problem it solves.** Sending each host name and path to one Service is rarely enough. A team ships a new version and wants only testers, then a tenth of its users, to reach it. It wants to try a new service on real traffic without anyone seeing its answers, route a remote procedure call protocol by method, and stop waiting for a backend that hangs. Each of these is a decision about single requests, made at the Gateway.

**Where it came from.** Ingress never had words for most of this. The Gateway API's migration guide says the Ingress API supports only TLS termination and routing of Hypertext Transfer Protocol (HTTP) traffic by host and path, and that controllers offered everything else through annotations of their own, which don't carry over to another controller. The guide says the Gateway API supports many of the features that were available only through annotations, as fields of its own ([Gateway API: Migrating from Ingress](https://gateway-api.sigs.k8s.io/guides/getting-started/migrating-from-ingress/)). This lab uses those fields.

**Where this lab fits.** This is the last of the four `gw-edge` labs, in the Gateway API module. You order rules by precedence, send a canary by weight and by header, mirror requests to a shadow service, route gRPC by method with a GRPCRoute, and set timeouts. `gw-troubleshooting` follows, with Gateways and routes that don't work.

## Before you start

- `gw-edge-tls` ended with route `shop` on listener `shop-https`, which serves HTTP Secure (HTTPS: the
  Hypertext Transfer Protocol, HTTP, over Transport Layer Security, TLS) on port 443 of Gateway
  `infra/shared` at `198.51.100.20`: every path to `web`, `/pay` to `payments/checkout`. Plain HTTP
  redirects to HTTPS, `vault.example` passes through on 8443, and a second route, `orders`, sends `/orders`
  to an HTTPS backend through a BackendTLSPolicy. This lab starts there and leaves route `orders` alone.
- `gw-primer` showed the rule precedence card with these same rules; here they run.
- Kubernetes basics: pods, Deployments, Services and namespaces.

This lab explains again everything else it uses.

## Scenario

The shop team ships a new version of its storefront, `web-canary` (a canary is a new version that only some requests reach at first), and a second version of its
application programming interface (API), `api-v2`. Testers must reach the canary on demand, and a tenth of real users should get it too.

The API team wants to see how a new service, `web-shadow`, copes with real API traffic without users
ever seeing its answers. And a new team, grpc, needs its gRPC service routed by method. All of it is
the application developers' work: routes only, with one listener added by Chihiro for gRPC.

| Service (namespace) | What it is |
|---|---|
| `web` (shop, 2 pods), `web-canary` | the storefront, current and new |
| `api`, `api-v2` | the API, current and second version |
| `web-shadow` | a test service that only ever gets copies |
| `checkout` (payments) | the pay page, through Part 3 of `gw-edge-roles` |
| `grpc-v1`, `grpc-v2` (grpc) | gRPC echo servers, port 50051, plain-text HTTP/2 |

All checks run from `client` (`192.168.20.100`) with
`--cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20`, as in the last lab.

## Concepts for this lab

**One rule per request.** Within the routes attached to a listener, each request meets exactly one rule:
the most specific one that matches. A rule's `matches` is a list; the rule matches if any entry does,
and an entry matches only if all its parts do (path, headers, query parameters, method). The
specification orders matching rules by, in turn:

| | Prefers the rule with |
|---|---|
| 1 | an `Exact` path match over a `PathPrefix` one |
| 2 | the longest path prefix |
| 3 | a `method` match |
| 4 | the most header matches |
| 5 | the most query parameter matches |

If two rules are still tied, the oldest route wins, then routes in alphabetical order by namespace and
name, then the first rule in the route. A request no rule matches gets a 404.

**Why fixed rules, and not the order you wrote them.** The obvious design is a list read from top
to bottom, like a doorman's. That works while one person keeps the list. Here several teams
attach routes to one listener, and nobody owns the order. So the project's design guide prefers the
more specific match, and after that the oldest object, because a new rule should not break what
already works ([API design guide](https://gateway-api.sigs.k8s.io/guides/api-design/)).

What you
gain is that adding a narrow rule can't shadow an unrelated one. What you give up is control: you
can't move a rule up the list, only make it more specific.

**Weights.** A rule's `backendRefs` may carry a `weight`. Each request goes to one backend, chosen in
proportion to the weights: 90 and 10 send about nine requests in ten to the first. "About" matters: the
choice is made per request, so ten requests can easily split 8 and 2, or 10 and 0.

**Why weights and not percentages.** A weight is a share: the sum of a rule's weights is the
denominator, and a backend without one counts as 1. So 9 and 1 mean the same as 90 and 10, and
adding a third backend doesn't force you to make the numbers add up to 100 again.

The Gateway API's
guide names rollouts, canaries and emergencies as uses, and walks through a full rollout: first a
header match for testers, then a small weight, then everything, with the old version at weight 0 but
still there to go back to ([Traffic
splitting](https://gateway-api.sigs.k8s.io/guides/user-guides/traffic-splitting/)). Parts 1 and 2
follow the same path.

**Filters.** A rule may change a request or act on it before it is forwarded:

| Filter | Does |
|---|---|
| `RequestRedirect` | answers with a redirect (last lab) |
| `RequestHeaderModifier` | adds, sets or removes request headers |
| `RequestMirror` | sends a copy of each request to another backend; the specification says that backend's responses must be ignored |

**What a mirror is for.** This is a consequence of how the two work, not a statement from the
project. A canary tests a new version on real users, so its mistakes reach some of
them. A mirror tests it on real *requests*, and nobody sees the answers. That suits a service whose
load you want to measure before anyone depends on it. The cost is that the copies are real work: the
new service, and everything it calls, handles them like any other request.

**Timeouts.** A rule may say how long the Gateway waits. `timeouts.request` limits the whole exchange
with the client, from the request to the last byte of the answer; `timeouts.backendRequest` limits each
single request from the Gateway to a backend. With retries, one client request can cause several backend
requests, so `backendRequest` must be no more than `request`. When the Gateway gives up, it answers the
client itself; the conformance tests expect a 504 Gateway Timeout.

**Why only two.** Every proxy has its own timers. The proposal behind these fields standardized the two it judged most valuable to clients
([GEP-1742](https://gateway-api.sigs.k8s.io/geps/gep-1742/), a Gateway Enhancement Proposal). It put
them on the rule rather than in a separate policy object, because the common case should be one
field and not one more resource. The proposal also considered a setting on the whole route and called it overly restrictive,
because every rule would share it.

<details class="deeper"><summary>Going deeper: how the timeouts were agreed</summary>

For a long time the project called this
subject too hard to find common ground on. The proposal that settled it charted the timeouts of the
proxies behind the implementations, then standardized the two it judged most valuable to clients
([GEP-1742](https://gateway-api.sigs.k8s.io/geps/gep-1742/)).

</details>

**What a 504 says.** The HTTP standard defines it from the proxy's side: acting as a gateway, it did
not get a timely response from a server it needed ([Request for Comments (RFC) 9110 §15.6.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.6.5)). So a 504 tells you the Gateway was
reached and worked, and that you should look behind it.

**gRPC.** gRPC is a remote procedure call framework: a client calls a *method* of a *service*, for
example `EchoTwo` of `gateway_api_conformance.echo_basic.grpcecho.GrpcEcho`, over HTTP/2. A GRPCRoute
matches on service and method instead of on paths. The specification requires implementations to
accept HTTP/2 in clear text (h2c) with prior knowledge, that is, without first upgrading from HTTP/1.1.
The Gateway API's gRPC guide recommends separate host names for gRPC and other HTTP traffic.

**Why a route kind of its own.** An HTTPRoute can carry gRPC if you write each service and method as
a path. The proposal for GRPCRoute argues against making people do that: the path is an
implementation detail of gRPC, and leaving each vendor to invent something better would split the
ecosystem ([GEP-1016](https://gateway-api.sigs.k8s.io/geps/gep-1016/)). The separate host names have
a reason too. The authors looked at letting both kinds share one host name, and judged it
technically infeasible with the implementations they knew, and a niche need among gRPC users.

**Reflection.** A client like `grpcurl` needs the service's message definitions. With *server
reflection* it asks the server for them, through a service of its own,
`grpc.reflection.v1.ServerReflection`. The gRPC guide notes that a GRPCRoute must route that service
too, and to consider security before enabling it in production.

## Part 1 — Matches and precedence

**Why.** Four rules, one route; before applying them, decide where each request goes.

**How.** Route `shop`, on listener `shop-https`, with these rules (the `/pay` rule stays at the end):

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: shop, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop-https}]
  hostnames: [shop.example]
  rules:
    - matches: [{path: {type: PathPrefix, value: /}}]
      backendRefs: [{name: web, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /}, headers: [{name: x-canary, value: "yes"}]}]
      backendRefs: [{name: web-canary, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /api}}]
      backendRefs: [{name: api, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /api}, method: GET, queryParams: [{name: version, value: "2"}]}]
      backendRefs: [{name: api-v2, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /pay}}]
      backendRefs: [{name: checkout, namespace: payments, port: 80}]
Y
```

| Match | Matches when |
|---|---|
| `headers: [{name: x-canary, value: "yes"}]` | the request has header `x-canary` with exactly `yes` (header names ignore case) |
| `method: GET` | the HTTP method is `GET` |
| `queryParams: [{name: version, value: "2"}]` | the query string has `version=2` |

```show
title: Which rule wins
text: Step through four requests for shop.example meeting route shop's rules.
simplifies: One Envoy, on w2, where client's packets land; the backend pods' nodes and the TLS handshake are left out.
tables:
  "Route shop":
    columns: [rule, match, backend]
    rows:
      - ["1", "PathPrefix /", web]
      - ["2", "/ + header x-canary: yes", web-canary]
      - ["3", "PathPrefix /api", api]
      - ["4", "/api + GET + version=2", api-v2]
      - ["5", "PathPrefix /pay", checkout]
simulate:
  - caption: GET /api/items. Rules 1 and 3 match; /api is the longer prefix, so rule 3 sends it to api.
    send: [{path: [client, leaf2, w2], label: "GET /api/items", color: "#1c7ed6"}]
    ports: {w2:eth1: {text: "rule 3 → api", tone: ok}}
  - caption: GET /api/items?version=2. Rules 1, 3 and 4 match. 3 and 4 have the same prefix; rule 4 also matches the method, so it wins.
    send: [{path: [client, leaf2, w2], label: "GET /api/items?version=2", color: "#2b8a3e"}]
    ports: {w2:eth1: {text: "rule 4 → api-v2", tone: ok}}
  - caption: POST /api/items?version=2. Rule 4 wants GET, so it fails; rule 3 takes it.
    send: [{path: [client, leaf2, w2], label: "POST /api/items?version=2", color: "#e8590c"}]
    ports: {w2:eth1: {text: "rule 3 → api", tone: warn}}
  - caption: GET /cart with x-canary yes. Rules 1 and 2 have the same prefix; rule 2 has one header match, so the tester gets web-canary.
    send: [{path: [client, leaf2, w2], label: "GET /cart, x-canary: yes", color: "#ae3ec9"}]
    ports: {w2:eth1: {text: "rule 2 → web-canary", tone: ok}}
```

**Predict.** Where does `GET /api/items?version=2&x=1` go? And `GET /apiary`?

**Task 1.** Apply the route, then send the four requests from `client`.

```bash on:client
C='-s -m3 --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20'
for a in 'https://shop.example/api/items' 'https://shop.example/api/items?version=2' \
         '-X POST https://shop.example/api/items?version=2' '-H x-canary:yes https://shop.example/cart'; do
  printf '%-50s ' "$a"; curl $C $a | grep -o '"pod": "[a-z0-9-]*'
done
```

```text
https://shop.example/api/items                     "pod": "api-6468498dbf-66qgj
https://shop.example/api/items?version=2           "pod": "api-v2-775586f4cf-cn4f8
-X POST https://shop.example/api/items?version=2   "pod": "api-6468498dbf-66qgj
-H x-canary:yes https://shop.example/cart          "pod": "web-canary-66d45df87f-vtd6v
```

`$C` holds the options every request shares; `$a` is left unquoted on purpose, so `-X POST` and
`-H x-canary:yes` reach `curl` as separate options.

### What happened

The pods' names say it: `api-…`, `api-v2-…`, `api-…` and `web-canary-…`, as predicted. A prefix
match works on whole path segments, so `/apiary` is not under `/api` and goes to `web` (rule 1). The
query string `version=2&x=1` still has `version=2`, so it matches rule 4: extra parameters don't stop
a match.

No rule here was chosen by its place in the file. The rule for version 2 is written after the plain
API rule and still wins for a matching GET, because both have the same path and it has more
conditions. Swap the two in the route and the answers stay the same.

```quiz
question: "A request GET /api/items?version=2 also carries x-canary: yes. Which rule wins?"
choices:
  - text: "Rule 2, because it has a header match"
    why: "Precedence looks at the path first: rule 2's prefix / is shorter than /api."
  - text: "Rule 4: /api is the longest prefix, and among the /api rules the method match wins"
    correct: true
    why: "Path length comes before method and headers in the specification's order."
  - text: "Rule 1, because it is first in the list"
    why: "List order only breaks ties that remain after every other criterion."
```

## Part 2 — A canary by weight and by header

**Why.** Testers already reach the canary with a header. Now a tenth of everyone else should get it.

**How.** Give rule 1 two backends with weights. Rule 2 stays, so testers always get the canary.

```bash on:cp
kubectl -n shop patch httproute shop --type=json -p '[{"op":"replace","path":"/spec/rules/0/backendRefs","value":[{"name":"web","port":80,"weight":90},{"name":"web-canary","port":80,"weight":10}]}]'
```

`--type=json` applies a JavaScript Object Notation (JSON) Patch: `replace` the value at `/spec/rules/0/backendRefs`, the first rule's
backends, and nothing else.

```show
title: 50 requests split by weight
text: Step through how 50 requests to / spread over the two backends of rule 1.
simplifies: The numbers are the expected shares (90 and 10 percent of each count), not a run's result; a real run wanders around them. Run the test to see your own.
scene:
  type: lanes
  from: "gw-edge-matching, Task 2; Gateway API HTTPRoute backendRef weights"
  lanes: [{web: "web (90)"}, {canary: "web-canary (10)"}]
  slots: [{r10: "10 requests"}, {r30: "30 requests"}, {r50: "50 requests"}]
simulate:
  - caption: After 10 requests, the expected split is 9 to 1, but a real count can be far from it. Small samples wander.
    pins: {now: r10}
    mark: {web.r10: {text: "expect 9", tone: info}, canary.r10: {text: "expect 1", tone: info}}
  - caption: After 30, the expected split is 27 to 3; the larger the count, the closer a real run tends to come.
    pins: {now: r30}
    mark: {web.r30: {text: "expect 27", tone: info}, canary.r30: {text: "expect 3", tone: info}}
  - caption: After 50, 45 to 5 expected. That is why the check sends 100 requests and accepts a wide band around 10, not exactly 10.
    pins: {now: r50}
    mark: {web.r50: {text: "expect 45", tone: ok}, canary.r50: {text: "expect 5", tone: ok}}
```

**Predict.** Out of 50 requests to `/`, about how many reach `web-canary`? Could it be none?

**Task 2.** Patch the weights, then run **50 requests to shop.example, by pod** from Tests, or:

```bash on:client
for i in $(seq 50); do
  curl -s -m3 --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 https://shop.example/ |
    grep -o '"pod": "[a-z-]*-[a-z0-9]*-'
done | sort | uniq -c
```

```text
     47 "pod": "web-67bfdc8c69-
      3 "pod": "web-canary-66d45df87f-
```

### What happened

Most requests go to `web` (one line: the pattern keeps only the name and the ReplicaSet's hash, which
both `web` pods share) and a few to `web-canary`; your count will differ from run to run. Weights are
proportions per request, not a schedule; none in 50 is unlikely but possible.

This is why a small canary needs patience. At a tenth of the traffic, a fault that hits one request
in a hundred shows up about once in a thousand requests to the site. A weight limits how many users
a bad version can hurt, and by the same measure limits how fast you learn that it is bad.

**How the check measures it.** Task 2's check sends 100 requests to `/` and passes if between 3 and 25
of them reach `web-canary`, and all 100 reach `web` or `web-canary`. That proves Envoy applied a split,
not only that the route says so. The band is wide on purpose: with a true share of 10 percent, 100
requests land outside 3 to 25 far less often than once in a hundred runs, while a route with no split
(0) or an even split (about 50) fails every time.

```quiz
question: "Why does Task 2's check accept anything from 3 to 25 canary answers out of 100, instead of exactly 10?"
choices:
  - text: "Each request is chosen at random in proportion to the weights, so a correct 90/10 route gives a different count every run"
    correct: true
    why: "A check must pass whenever the configuration is right; a band around the expected 10 does, and still fails a route with no split or the wrong one."
  - text: "Envoy hides which backend served a request"
    why: "The echo server names its pod in every answer."
  - text: "Weights only take effect after an hour"
    why: "They apply as soon as Envoy has the new configuration."
```

## Part 3 — Request mirroring

**Why.** `web-shadow` should see real API traffic, while users only ever see `api`'s answers.

**How.** A `RequestMirror` filter on rule 3, the `/api` rule.

```bash on:cp
kubectl -n shop patch httproute shop --type=json -p '[{"op":"add","path":"/spec/rules/2/filters","value":[{"type":"RequestMirror","requestMirror":{"backendRef":{"name":"web-shadow","port":80}}}]}]'
```

```show
title: A mirrored request
text: Step through one request to /api/orders with the mirror on.
simplifies: One Envoy, on w2; the TLS between client and Envoy is left out.
scene:
  type: ladder
  parties: [{client: client}, {envoy: "Envoy (w2)"}, {api: "api pod"}, {shadow: "web-shadow pod"}]
  from: "gw-edge-matching, Task 3; Gateway API HTTP request mirroring"
simulate:
  - caption: client sends GET /api/orders. Rule 3 matches; it has a RequestMirror filter.
    send: [{from: client, to: envoy, label: "GET /api/orders"}]
  - caption: Envoy forwards the request to api, and a copy to web-shadow.
    send: [{from: envoy, to: api, label: "GET /api/orders"}, {from: envoy, to: shadow, label: "copy of GET /api/orders"}]
  - caption: Both answer. Envoy returns api's answer to client and drops web-shadow's.
    send: [{from: api, to: envoy, label: "200 (api)"}, {from: shadow, to: envoy, label: "200 (dropped)"}, {from: envoy, to: client, label: "200 from api"}]
    mark: {shadow: {text: "answer ignored", tone: muted}}
```

**Predict.** Will `GET /api/orders?version=2` be mirrored?

**Task 3.** Add the filter, send a few API requests, then read `web-shadow`'s log on `cp`.

```bash on:client
for p in /api/orders '/api/orders?version=2' /cart; do
  curl -s -m3 --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 "https://shop.example$p" | grep -o '"pod": "[a-z0-9-]*'
done
```

```bash on:cp
kubectl -n shop logs deploy/web-shadow --tail=5
```

```text
"pod": "api-6468498dbf-66qgj
"pod": "api-v2-775586f4cf-cn4f8
"pod": "web-67bfdc8c69-m5k6z
Starting server, listening on port 3001 (h2c)
Starting server, listening on port 3000 (http)
Echoing back request made to /api/items?version=2 to client (10.42.2.96:53584)
Echoing back request made to /api/orders to client (10.42.2.96:36148)
```

**Mirroring a share.** A mirror doesn't have to copy everything. Since Gateway API v1.3 the filter
also takes `percent` (a whole number from 0 to 100) or `fraction` (`numerator` and `denominator`), and
Cilium 1.20 passes the conformance test for it (`HTTPRouteRequestPercentageMirror`). A shadow service
that can't take full load gets a sample:

```yaml
      filters:
        - type: RequestMirror
          requestMirror:
            backendRef: {name: web-shadow, port: 80}
            percent: 20
```

The choice is made per request, like weights, so 20 percent is a share over many requests, not every
fifth one. This lab keeps the mirror at 100 percent, so the check can count the copies.

<details class="deeper"><summary>Going deeper: how mirroring a share was added</summary>

Before v1.3 mirroring was all or nothing. The proposal points out that Envoy already supports
copying a share of requests, so adding it to the Gateway API would enable better integration
between the two ([GEP-3171](https://gateway-api.sigs.k8s.io/geps/gep-3171/)). The v1.3 announcement
names Lior Lieberman and Jake Bennert as the leads ([Gateway API v1.3](https://kubernetes.io/blog/2025/06/02/gateway-api-v1-3/)).

</details>

### What happened

`client` got answers from `api`, `api-v2` and `web`, exactly as before: the mirror changes nothing it
can see. `web-shadow`'s log has a line `Echoing back request made to /api/orders to client (…)` for the
first request only. The second met rule 4, which has no mirror, and `/cart` met rule 1. The address in
the log is the connection Envoy opened for the copy, not `client`'s.

A line for `/api/items?version=2`
comes from **Check**, if you ran it after adding the mirror: Task 1's check sends that request as a
`POST`, which rule 4 (`GET` only) doesn't take, so rule 3 copies it.

```quiz
question: "web-shadow is slow and sometimes fails. What does the client notice?"
choices:
  - text: "Its API calls fail too"
    why: "The specification says the mirror's responses must be ignored."
  - text: "Nothing in the answers: the client gets api's responses, and web-shadow's are dropped"
    correct: true
    why: "Mirroring copies the request; only the main backend's answer goes back."
  - text: "Half its calls go to web-shadow"
    why: "That would be a weight split; a mirror sends a copy, every time, in addition."
```

## Part 4 — gRPC with a GRPCRoute

**Why.** The grpc team's clients call two methods; each should go to its own version of the service.

**How.** Chihiro adds listener `grpc` for `grpc.example` on port 80, allowing only GRPCRoutes from
namespace `grpc` (the full Gateway is in `solution/task4/cp.sh`):

```yaml
    - name: grpc
      protocol: HTTP
      port: 80
      hostname: grpc.example
      allowedRoutes:
        kinds: [{kind: GRPCRoute}]
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: grpc}}
```

Then the grpc team's route:

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: GRPCRoute
metadata: {name: echo, namespace: grpc}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: grpc}]
  hostnames: [grpc.example]
  rules:
    - matches: [{method: {service: gateway_api_conformance.echo_basic.grpcecho.GrpcEcho, method: Echo}}]
      backendRefs: [{name: grpc-v1, port: 50051}]
    - matches: [{method: {service: gateway_api_conformance.echo_basic.grpcecho.GrpcEcho, method: EchoTwo}}]
      backendRefs: [{name: grpc-v2, port: 50051}]
    - matches:
        - method: {service: grpc.reflection.v1.ServerReflection}
        - method: {service: grpc.reflection.v1alpha.ServerReflection}
      backendRefs: [{name: grpc-v1, port: 50051}]
Y
```

| Field | Means |
|---|---|
| `method: {service: …, method: Echo}` | calls to that service's `Echo` method; leave out `method` to match every method of the service |
| the reflection rule | both versions of the reflection service, so `grpcurl` can list and describe services |
| `port: 50051` | the Services' port; it carries `appProtocol: kubernetes.io/h2c`, saying the pods speak plain-text HTTP/2 |

```show
title: Two gRPC calls, two backends
text: Step through grpcurl calling EchoTwo through the Gateway.
simplifies: HTTP/2 frames are one arrow per call; grpcurl's describe step is left out.
scene:
  type: ladder
  parties: [{client: "client, grpcurl"}, {envoy: "Envoy (w2), grpc"}, {v1: "grpc-v1"}, {v2: "grpc-v2"}]
  from: "gw-edge-matching, Task 4; Gateway API gRPC routing guide"
simulate:
  - caption: grpcurl first asks the reflection service which methods exist. The third rule sends that to grpc-v1.
    send: [{from: client, to: envoy, label: "ServerReflectionInfo"}, {from: envoy, to: v1, label: "reflection"}]
  - caption: It then calls EchoTwo, an HTTP/2 request whose path names the service and method. The second rule sends it to grpc-v2.
    send: [{from: client, to: envoy, label: "POST /…GrpcEcho/EchoTwo"}, {from: envoy, to: v2, label: "EchoTwo"}]
  - caption: grpc-v2 answers with its own context, including its pod name.
    send: [{from: v2, to: client, label: "EchoResponse (grpc-v2)"}]
    mark: {v2: {text: "pod grpc-v2-…", tone: ok}}
```

**Predict.** Without the reflection rule, what would `grpcurl … list` say?

**Task 4.** Add the listener and the route, then call both methods from `client`.

```bash on:client
grpcurl -plaintext -authority grpc.example 198.51.100.20:80 list
grpcurl -plaintext -authority grpc.example 198.51.100.20:80 gateway_api_conformance.echo_basic.grpcecho.GrpcEcho/EchoTwo
grpcurl -plaintext -authority grpc.example 198.51.100.20:80 gateway_api_conformance.echo_basic.grpcecho.GrpcEcho/Echo | grep '"pod"'
```

```text
gateway_api_conformance.echo_basic.grpcecho.GrpcEcho
grpc.reflection.v1.ServerReflection
grpc.reflection.v1alpha.ServerReflection
{
  "assertions": {
    "fullyQualifiedMethod": "/gateway_api_conformance.echo_basic.grpcecho.GrpcEcho/EchoTwo",
    "headers": [
      {
        "key": "x-envoy-internal",
        "value": "true"
      },
      {
        "key": "content-type",
        "value": "application/grpc"
      },
      {
        "key": "user-agent",
        "value": "grpcurl/v1.9.4 grpc-go/1.83.2"
      },
      {
        "key": "x-forwarded-for",
        "value": "192.168.20.100"
      },
      {
        "key": "x-forwarded-proto",
        "value": "http"
      },
      {
        "key": "x-request-id",
        "value": "ed49e061-8c11-45c4-af5f-83a8332c85fd"
      },
      {
        "key": ":authority",
        "value": "grpc.example"
      },
      {
        "key": "grpc-accept-encoding",
        "value": "gzip"
      }
    ],
    "authority": "grpc.example",
    "context": {
      "namespace": "grpc",
      "serviceName": "grpc-v2",
      "pod": "grpc-v2-6dfcc5c5-2pjbs"
    }
  }
}
      "pod": "grpc-v1-8b6d5787c-rsrfl"
```

| Option | Does |
|---|---|
| `-plaintext` | HTTP/2 without TLS (h2c), with prior knowledge |
| `-authority grpc.example` | the `:authority` pseudo-header, HTTP/2's host name, which picks listener `grpc` |
| `198.51.100.20:80` | the Gateway's address and the listener's port |
| `list`, `<service>/<method>` | list services by reflection; call one method with an empty request |

### What happened

`list` shows the echo service and the reflection services. `EchoTwo` answers with an `assertions`
object: the full method name, the `:authority` `grpc.example`, the headers, and a `context` with
namespace `grpc` and a `grpc-v2-…` pod. `Echo` answers from `grpc-v1-…`.

Two calls to the same service, on the same connection settings, went to two different versions. The
choice was made by a proxy that reads the gRPC call, using a route that can name the method.

```quiz
question: "Why do gRPC and the shop's HTTP traffic get different host names, grpc.example and shop.example?"
choices:
  - text: "The Gateway API's gRPC guidance recommends it, and an implementation may refuse an HTTPRoute and a GRPCRoute that share a host name on one listener"
    correct: true
    why: "The GRPCRoute reference: separate host names are standard gRPC practice, and implementations may enforce it."
  - text: "gRPC cannot use port 443"
    why: "gRPC runs over TLS on 443 all the time; the choice here is about host names."
  - text: "Envoy cannot proxy HTTP/1.1 and HTTP/2 on one port"
    why: "Listener http already serves both on port 80; the reason is the routes' types."
```

## Part 5 — Timeouts: how long the Gateway waits

**Why.** The shop's new `/reports` page builds a report on demand, and sometimes the backend hangs.
Without a limit, a user's browser waits as long as the Gateway and the backend let it, and every waiting
request holds a connection open in Envoy. The shop team wants the Gateway to give up after a bound time
and say so, so users get a clear error and the backend gets no more work for a request nobody waits for.

**How.** A sixth rule, for `/reports`, with both timeouts. The echo server waits before answering when a
request carries `?delay=<duration>` (the Gateway API's conformance tests use the same option), so it can
play a slow backend.

```bash on:cp
kubectl -n shop patch httproute shop --type=json -p '[{"op":"add","path":"/spec/rules/-","value":{"matches":[{"path":{"type":"PathPrefix","value":"/reports"}}],"backendRefs":[{"name":"web","port":80}],"timeouts":{"request":"4s","backendRequest":"2s"}}}]'
```

`"path":"/spec/rules/-"` with `"op":"add"` appends to the end of the list; the rule is the same as this YAML (YAML Ain't Markup Language):

```yaml
    - matches: [{path: {type: PathPrefix, value: /reports}}]
      backendRefs: [{name: web, port: 80}]
      timeouts: {request: 4s, backendRequest: 2s}
```

| Field | Means |
|---|---|
| `request: 4s` | the whole exchange with the client may take 4 seconds, retries included |
| `backendRequest: 2s` | each request from Envoy to a `web` pod may take 2 seconds, from the first byte sent to the last byte of the answer |
| the values | Gateway API durations (GEP-2257): a number and `h`, `m`, `s` or `ms`; `0s` turns the timeout off |

Without the rule, `/reports` meets rule 1 and gets whatever Envoy's own default is; the specification
leaves an unset timeout to the implementation.

```show
title: A slow report, and the Gateway giving up
text: Step through two requests to /reports, one that the backend answers in 1 second and one that it would answer in 3.
simplifies: One Envoy, on w2, and one web pod; TLS is left out. The times are the rule's (2 s for the backend, 4 s in all) and the delays the requests ask for.
scene:
  type: ladder
  parties: [{client: client}, {envoy: "Envoy (w2)"}, {web: "web pod"}]
  from: "gw-edge-matching, Task 5; Gateway API HTTPRoute timeouts"
simulate:
  - caption: GET /reports?delay=1s. Envoy forwards it to a web pod and starts the 2-second backend timer.
    send: [{from: client, to: envoy, label: "GET /reports?delay=1s"}, {from: envoy, to: web, label: "GET (timer 2 s)"}]
  - caption: The pod answers after 1 second, inside both limits. client gets the answer.
    send: [{from: web, to: envoy, label: "200 after 1 s"}, {from: envoy, to: client, label: "200"}]
    mark: {web: {text: "1 s < 2 s", tone: ok}}
  - caption: GET /reports?delay=3s. The pod would answer after 3 seconds, but the backend timer ends at 2.
    send: [{from: client, to: envoy, label: "GET /reports?delay=3s"}, {from: envoy, to: web, label: "GET (timer 2 s)"}]
    mark: {web: {text: "still working", tone: warn}}
  - caption: Envoy gives up on the pod at 2 seconds and answers client itself with 504 Gateway Timeout.
    send: [{from: envoy, to: client, label: "504 after 2 s"}]
    mark: {envoy: {text: "backendRequest 2 s", tone: bad}}
```

**Predict.** With no retries configured, which of the two timeouts ends the slow request, and after about
how long? Would `request: 4s` alone have made any difference to a 3-second answer?

**Task 5.** Add the rule, then time two requests from `client`: one the backend answers in 1 second,
one it would answer in 3.

```bash on:client
for d in 1s 3s; do
  curl -s -m8 -o /dev/null -w "delay=$d %{http_code} %{time_total}s\n" --cacert /opt/pyite/lab-ca/ca.crt \
    --resolve shop.example:443:198.51.100.20 "https://shop.example/reports?delay=$d"
done
curl -s -m8 --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 "https://shop.example/reports?delay=3s"; echo
```

```text
delay=1s 200 1.079051s
delay=3s 504 2.023376s
upstream request timeout
```

| Option | Does |
|---|---|
| `-m8` | `curl` itself gives up after 8 seconds, so a missing timeout can't hang the shell |
| `-o /dev/null` | throws the body away |
| `-w "… %{http_code} %{time_total}s\n"` | prints the status code and how long the whole request took, in seconds |

### What happened

The 1-second request comes back with 200 after 1.08 seconds: the pod answered inside both limits. The
3-second one comes back with 504 after 2.02 seconds, and its body is Envoy's own short text, `upstream
request timeout`, not the echo server's JSON: the Gateway answered for the backend. `backendRequest` (2 s) ended it,
long before `request` (4 s) would have. With no retries there is only one backend request, so the shorter
of the two limits decides; `request` matters when retries can stretch one client request over several
backend tries.

```quiz
question: "A rule has timeouts request 4s and backendRequest 2s, and no retries. The backend answers after 3 seconds. What does the client get?"
choices:
  - text: "A 504 from the Gateway after about 2 seconds"
    correct: true
    why: "The single backend request hits its 2-second limit first; the Gateway answers in the backend's place."
  - text: "The backend's answer after 3 seconds, because the request limit is 4 seconds"
    why: "Both limits apply; the backend request may take only 2 of those 4 seconds."
  - text: "A 504 after 4 seconds"
    why: "That would be the request timeout alone; the backend limit ends it sooner."
```

**Retries.** The Gateway API also defines a `retry` field on a rule (GEP-1731): `codes` (the backend
status codes worth another try, such as 503), `attempts` and `backoff`, the wait between tries. It is
still in the Experimental channel, the set of definitions still being tried, in v1.6.3 (v1.7.0, of October 2026, moved it to Standard), so the Standard resource definitions this lab installs
don't have it: the API server would drop the field.

Cilium 1.20 passes the retry conformance tests only
against the Experimental definitions. With retries, `request` is the budget for every try together and
`backendRequest` the limit for each.

**What retries buy, and risk.** The proposal gives three reasons for them: networks drop
connections, one overloaded server may have a healthy neighbor, and some 5xx answers are gone a
moment later ([GEP-1731](https://gateway-api.sigs.k8s.io/geps/gep-1731/)). The risk comes from the
same place. If a service fails because it is overloaded, every retry adds load, and a short stumble
can turn into a long one. The backoff between tries exists to leave it some air.

**Which requests are safe to repeat.** The HTTP standard calls a method *idempotent* if sending it
several times is meant to have the same effect as sending it once; GET, PUT and DELETE are, and POST
is not. It says a proxy must not automatically retry a request that isn't ([RFC 9110
§9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2)). When you configure retries yourself,
you take over that judgment, so the person who writes the rule should know what the backend does
with a second copy.

```yaml
      retry:
        codes: [503]
        attempts: 2
        backoff: 100ms
      timeouts: {request: 4s, backendRequest: 1s}
```

```quiz
question: "Why must backendRequest be no more than request?"
choices:
  - text: "request covers the whole client exchange, which contains every backend request, so a single backend try can't be allowed longer than the whole"
    correct: true
    why: "The specification says so: the request timeout encompasses the backend request timeout."
  - text: "Envoy can only count one timer at a time"
    why: "Both timers run together; the rule is about what each one covers."
  - text: "backendRequest is in milliseconds and request in seconds"
    why: "Both are Gateway API durations with their own unit, such as 2s or 500ms."
```

## Summary

- Each request meets one rule: the most specific that matches. Path comes first, then method, then the number of header matches, then the number of query parameter matches; a rule's place in the list only breaks a last tie.
- Weights are shares, and each request is chosen at random in proportion to them. A correct 90 to 10 split gives a different count every run.
- A header match let testers reach the canary on demand, while the weight sent it a small share of everyone else.
- A mirror sends a copy of each matching request to a second backend and drops its answers. The client saw no change, and the log of the shadow service showed the copies.
- A GRPCRoute matches on service and method. You sent two methods of one service to two versions, and routed the reflection service so that the test client could list what is served.
- The request timeout covers the whole exchange with the client, and the backend timeout covers each try. With no retries the shorter one decides, and the Gateway answers 504 itself.
- Retries can hide a short failure and can also add load to an overloaded service. Only repeat requests that are safe to repeat.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Precedence | The fixed order that decides which matching rule takes a request | Concepts for this lab |
| Weight | A backend's share of a rule's requests, relative to the sum of the rule's weights | Concepts for this lab |
| Canary | A new version that only some requests reach at first | Part 2 — A canary by weight and by header |
| Mirror | A copy of a request sent to another backend, whose answer is ignored | Part 3 — Request mirroring |
| GRPCRoute | A route that matches gRPC calls by service and method | Part 4 — gRPC with a GRPCRoute |
| Server reflection | A service through which a client asks a gRPC server for its message definitions | Concepts for this lab |
| Request timeout | The limit on the whole exchange with the client | Part 5 — Timeouts: how long the Gateway waits |
| Backend request timeout | The limit on each single request from the Gateway to a backend | Part 5 — Timeouts: how long the Gateway waits |
| 504 Gateway Timeout | The Gateway's own answer when a server behind it didn't respond in time | Concepts for this lab |
| Idempotent method | A method for which sending a request several times is meant to have the same effect as sending it once | Part 5 — Timeouts: how long the Gateway waits |

## Verify

```console
labctl check gw-edge-matching
```

## Security lens

- A header match is not authentication: anyone can send `x-canary: yes`. Notice it: count canary hits
  by client address in Envoy's access log. Stop it: never hide unfinished features behind a header
  alone; put them behind real authorization too.
- A mirror sends real users' requests, cookies and tokens to another service. Notice it:
  `kubectl get httproute -A -o yaml | grep -A3 RequestMirror`. Stop it: mirror only to services held to
  the same rules as the original, or strip headers with `RequestHeaderModifier` first.
- Reflection tells anyone who can reach the Gateway every method you serve. Stop it: route the
  reflection services only in test environments, as the gRPC guide advises.
- A timeout is also a limit on what a slow or malicious client can tie up. Notice it: count 504s by
  route in Envoy's access log; a jump means a backend is struggling or someone is sending requests
  designed to be slow. Stop it: give every route that reaches a slow backend a `timeouts.request`
  rather than relying on the implementation's default.

## Further consideration

1. The canary misbehaves. Which one change rolls everyone back, and which testers still reach it?
2. A mirror doubles the traffic to its backend's dependencies, such as a database. What could go wrong
   if `web-shadow` writes orders?
3. A payment backend sometimes takes 3 seconds and sometimes fails with 503. With retries available,
   which `request` and `backendRequest` values would you choose, and why can a retry of a payment be
   dangerous?

## Reference

- [Gateway API: Migrating from Ingress](https://gateway-api.sigs.k8s.io/guides/getting-started/migrating-from-ingress/): Ingress limited to TLS termination and host and path routing, features through implementation-specific annotations, many of them fields in the Gateway API (Introduction)
- [Gateway API: HTTPRoute](https://gateway-api.sigs.k8s.io/reference/api-types/httproute/): matches, filters, backend weights (Concepts, Parts 1 and 2)
- [Gateway API v1.6.3: httproute_types.go](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/httproute_types.go): the order of precedence and its tie-breaks, a 404 when no rule matches, mirror responses ignored (Concepts, Parts 1 and 3)
- [Gateway API: Traffic matching](https://gateway-api.sigs.k8s.io/docs/concepts/traffic-matching/): one rule chosen per request, the oldest route on a conflict (Concepts)
- [Gateway API: HTTP request mirroring](https://gateway-api.sigs.k8s.io/guides/user-guides/http-request-mirroring/): `RequestMirror`, responses from the mirror ignored (Part 3)
- [Gateway API: gRPC routing](https://gateway-api.sigs.k8s.io/guides/user-guides/grpc-routing/): GRPCRoute matches, reflection routed in the GRPCRoute, its security note (Concepts, Part 4, Security lens)
- [Gateway API: GRPCRoute](https://gateway-api.sigs.k8s.io/reference/api-types/grpcroute/): separate host names for gRPC, implementations may reject shared ones (Part 4)
- [Gateway API v1.6.3: grpcroute_types.go](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/grpcroute_types.go): HTTP/2 in clear text with prior knowledge (Concepts)
- [Gateway API v1.6.3: echo-basic](https://github.com/kubernetes-sigs/gateway-api/tree/v1.6.3/conformance/echo-basic): its JSON answer, its log line per request, the gRPC service `GrpcEcho` with reflection (Scenario, Parts 3 and 4)
- [Gateway API v1.6.3: HTTPRouteTimeouts and HTTPRouteRetry](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/httproute_types.go): `request` and `backendRequest`, `backendRequest` no more than `request`, `0s` turns a timeout off, unset timeouts implementation-specific; `retry` marked experimental; mirror `percent` and `fraction` (Concepts, Parts 3 and 5)
- [Gateway API v1.6.3 conformance: HTTPRoute request timeout](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/conformance/tests/httproute-timeout-request.go) and [backend request timeout](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/conformance/tests/httproute-timeout-backend-request.go): `?delay=` on the echo server, 504 when a timeout ends a request (Concepts, Part 5)
- [Gateway API v1.3 changelog](https://github.com/kubernetes-sigs/gateway-api/blob/main/CHANGELOG/1.3-CHANGELOG.md): percentage-based request mirroring (GEP-3171) in Standard (Part 3)
- [Gateway API: GEP-2257 durations](https://gateway-api.sigs.k8s.io/geps/gep-2257/): the duration format (Part 5)
- [Gateway API: GEP-1731 HTTPRoute retries](https://gateway-api.sigs.k8s.io/geps/gep-1731/): `retry` with `codes`, `attempts`, `backoff` (Part 5)
- [Gateway API conformance report v1.6, Cilium v1.20.0, Standard channel](https://github.com/kubernetes-sigs/gateway-api/blob/main/conformance/reports/v1.6/cilium/standard-v1.20.0-default-report.yaml) and [Experimental channel](https://github.com/kubernetes-sigs/gateway-api/blob/main/conformance/reports/v1.6/cilium/experimental-v1.20.0-default-report.yaml): request and backend timeouts and percentage mirroring supported; retries only with the Experimental definitions (Parts 3 and 5)
- [Gateway API v1.5.1: echo-basic.go](https://github.com/kubernetes-sigs/gateway-api/blob/v1.5.1/conformance/echo-basic/echo-basic.go): the `delay` query parameter, the version this lab runs (Part 5)
- [grpcurl](https://github.com/fullstorydev/grpcurl): `-plaintext`, `-authority`, `list`, calling a method (Task 4)
- [Gateway API: API design guide](https://gateway-api.sigs.k8s.io/guides/api-design/): more specific matches first, then the oldest object; not breaking what works (Concepts)
- [Gateway API: HTTP traffic splitting](https://gateway-api.sigs.k8s.io/guides/user-guides/traffic-splitting/): weights as proportions, the default of 1, the rollout in stages (Concepts)
- [Gateway API: GEP-1742 HTTPRoute timeouts](https://gateway-api.sigs.k8s.io/geps/gep-1742/): why two timeouts, and why on the rule (Concepts)
- [Gateway API: GEP-1016 GRPCRoute](https://gateway-api.sigs.k8s.io/geps/gep-1016/): why gRPC has its own route kind, and why host names aren't shared (Concepts)
- [Gateway API: GEP-3171 percentage-based mirroring](https://gateway-api.sigs.k8s.io/geps/gep-3171/): all or nothing before, Envoy's existing support (Part 3)
- [Kubernetes blog: Gateway API v1.3.0](https://kubernetes.io/blog/2025/06/02/gateway-api-v1-3/): percentage-based mirroring in Standard, its leads (Part 3)
- [RFC 9110 §15.6.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.6.5) and [§9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2): what 504 means; idempotent methods, and proxies not retrying others (Concepts, Part 5)
- [Gateway API v1.7 changelog](https://github.com/kubernetes-sigs/gateway-api/blob/main/CHANGELOG/1.7-CHANGELOG.md): retries promoted to Standard (Part 5)
