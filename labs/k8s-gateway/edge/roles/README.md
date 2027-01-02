# One Gateway, many teams

## Introduction

**Where this lab starts.** `gw-primer` told the story of the Gateway API, the Kubernetes application programming interface (API) for incoming traffic: one shared Ingress object became a GatewayClass, Gateways and routes, each with its own owner. `gw-edge-lb-address` gave the shared Gateway its address. This lab lets the teams in.

**The problem it solves.** One Gateway serving many teams is risky in two ways. A team could attach a route for a host name that belongs to another team, and a route could send traffic to a Service in a namespace whose owner never agreed. The Gateway API answers with two handshakes, one at each end. A listener says which namespaces may attach routes to it, and a ReferenceGrant in the target namespace says who may refer to its Services ([Gateway API: Security](https://gateway-api.sigs.k8s.io/docs/concepts/security/)).

**Where it came from.** In July 2021 the Kubernetes project published CVE-2021-25740 (Common
Vulnerabilities and Exposures, the public list of security flaws), a way to make a shared proxy
reach another namespace's backends, and called it a design flaw ([Kubernetes issue
103675](https://github.com/kubernetes/kubernetes/issues/103675)). The ReferenceGrant proposal cites
that issue as an example of the risks of cross-namespace references.

**Where this lab fits.** This is the second of the four `gw-edge` labs, in the Gateway API module. You give the shop and blog teams a listener each, watch a route that tries to take another team's host name get refused, let shop's `/pay` page reach the payments team's service through a ReferenceGrant, and write the roles down as Kubernetes permissions. Next, `gw-edge-tls` puts certificates on these listeners, and `gw-edge-matching` refines the routes.

## Before you start

- `gw-edge-lb-address` ended with Gateway `shared` in `infra` at `198.51.100.20`, announced over the Border Gateway Protocol (BGP),
  and route `hello` for `hello.example`; this lab starts there.
- `gw-primer` introduced the three roles of the Gateway API, the Kubernetes application programming
  interface (API) for incoming traffic, and the two namespace handshakes this lab builds.
- Kubernetes basics: pods, Services, namespaces and labels.

This lab explains again everything else it uses.

## Scenario

Two application teams want the shared Gateway: shop (`shop.example`) and blog (`blog.example`), each in
its own namespace. Chihiro, the cluster operator, must let each team attach routes for its own host
name and nothing else. Then the shop team wants its `/pay` page served by the payments team's checkout
service, which lives in a third namespace. In this lab you build both handshakes the Gateway API
requires when a reference crosses a namespace, and the access rules behind the roles.

| Node | Role | Address |
|---|---|---|
| `cp` | control plane; `kubectl` runs here | `192.168.1.10` |
| `w1`, `w2` | workers; each runs an Envoy, the proxy that serves the Gateway | `192.168.1.11`, `192.168.2.12` |
| `client` | a user's machine on leaf2 | `192.168.20.100` |
| Gateway `infra/shared` | listener `http` on port 80, route `hello` | `198.51.100.20` |

| Namespace | Owner | Services |
|---|---|---|
| `infra` | Chihiro, cluster operator | `hello`, the Gateway |
| `shop` | Ana's team | `web` (2 pods), `web-canary`, `web-shadow`, `api`, `api-v2` |
| `blog` | the blog team | `blog` |
| `payments` | the payments team | `checkout` |

## Concepts for this lab

**Listeners select requests, routes select backends.** A Gateway's *listener* is one entry point: a
port, a protocol and optionally a host name. Envoy matches each request to exactly one listener; when
several listeners share a port, the one with the most specific matching host name wins, so a listener
for `shop.example` takes that host's requests from a listener with no host name. A route then attaches
to a listener and sends matching requests to backends.

**Why two objects and not one.** The Gateway API's authors started from the observation that Ingress
and Service assumed one developer in charge of everything, while real clusters are shared by people
with different concerns ([Roles and
personas](https://gateway-api.sigs.k8s.io/docs/concepts/roles-and-personas/)).

Splitting the entry
point from the rules lets each side change its own half. Ana can add a path at noon without asking
anyone, and Chihiro can renew a certificate without reading Ana's rules. What it costs is agreement:
nothing works until both halves name each other, which is what the two handshakes below are.

**The first handshake: allowedRoutes.** A listener says which namespaces may attach routes:

| `allowedRoutes.namespaces.from` | Routes from |
|---|---|
| `Same` (the default) | the Gateway's own namespace |
| `All` | every namespace |
| `Selector` | namespaces whose labels match a selector |

The Gateway API's security guide uses `kubernetes.io/metadata.name` in its examples, a label Kubernetes
sets on every namespace to its own name. A custom label is weaker: the guide warns that anyone able to
label namespaces could add theirs to the set.

**What the default protects.** A new listener accepts only its own namespace's routes, so a platform
team that forgets the field has shared nothing by accident. Opening the door is a deliberate act,
and it is recorded in the object that owns the door. The ReferenceGrant page notes that this
binding follows a different pattern from other cross-namespace references: the handshake is built
into the Gateway ([ReferenceGrant, on the exceptions
to it](https://gateway-api.sigs.k8s.io/reference/api-types/referencegrant/)).

**Route attachment.** A route's `parentRefs` names the Gateway, with `namespace` when the Gateway is in
another namespace, and optionally `sectionName`, one listener by name. The controller writes the result
into the route's `status.parents`, one entry per parent:

| Condition | Reason | Means |
|---|---|---|
| `Accepted=True` | `Accepted` | the route is attached |
| `Accepted=False` | `NotAllowedByListeners` | no listener named allows this route's namespace or kind |
| `Accepted=False` | `NoMatchingParent` | no listener of that name (or port) exists |
| `ResolvedRefs=False` | `RefNotPermitted` | a backend in another namespace has no ReferenceGrant |
| `ResolvedRefs=False` | `BackendNotFound` | a backend doesn't exist |

**Host name hijacking.** If routes alone claimed host names, the security guide explains, the oldest
route claiming a name wins it, so one team could take another's name by adding it to an old route. Its
remedy is the one built here: one listener per host name, each delegated to one namespace.

**Why "oldest wins" is still the rule.** The project's design guide puts "prefer not to break things
that are working" first among its rules for conflicts, and falls back to the oldest object when
nothing else separates two ([API design guide](https://gateway-api.sigs.k8s.io/guides/api-design/)).
The guide doesn't say why it picked age. The effect is that a new route can't displace one that
already serves users. Age does nothing about a route that deliberately collides with another, so
which routes may attach at all is left to the listener.

**The second handshake: ReferenceGrant.** A route in `shop` may name a Service in `payments` only if a
*ReferenceGrant* in `payments` allows it. The grant lives in the namespace being referred to, so the
team that owns the target decides. Until then the specification requires the route's status to say
`RefNotPermitted`, and requests for that backend to get the Hypertext Transfer Protocol (HTTP) status 500.

**The attack it answers.** Picture a hotel desk that will fetch anything a guest asks for, from any
room, because the desk has all the keys. Security engineers call this a *confused deputy*: a program
with wide rights, used by somebody with few. A shared proxy can be that, since it can often reach
many pods. A ReferenceGrant has the owner of the target namespace confirm the request. (The
Introduction tells how Kubernetes met this problem.)

**Why its own object.** An annotation on the Service would have been shorter to write. The proposal
rejected it because annotations can't have permissions of their own, and because no such field could
be added to every possible kind of backend
([GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/), a Gateway Enhancement Proposal).

As an
object, a grant can be listed and reviewed, and can have access
rules of its own. The specification also requires
implementations to re-check references when a grant changes or is deleted, so taking the permission
back is as simple as giving it.

<details class="deeper"><summary>Going deeper: why the grant looks the way it does</summary>

- A grant only allows something. The effect is that two grants can't contradict each other, so there
  is no order to work out. The proposal compares the model to NetworkPolicy
  ([GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/)).
- The source side has no names, only a namespace and a kind. Whoever may write routes in a namespace
  could rename one to match, so a name there would look like protection without being any
  ([GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/)).
- Each source entry names one namespace, with no selector. A selector would be more powerful, but
  the authors feared it would encourage insecure settings
  ([GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/)).
- The resource was first called ReferencePolicy. It was renamed so that nobody would confuse it with
  the policy objects that attach settings to other resources
  ([GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/)).

</details>

**RBAC.** Kubernetes Role-Based Access Control (RBAC) is what makes the roles real: a *Role* lists
verbs (get, create, …) on resources in one namespace, and a *RoleBinding* grants it to a user, a group or
a *service account*, an identity for programs.

**Two different questions.** RBAC and the handshakes don't replace each other. RBAC asks who may
write this object; a handshake asks whether this object may use that one. RBAC can't see inside a
route, so it can let Ana write routes in her namespace, but can't stop one of them from naming
another team's Service.

The handshakes can't tell Ana from Chihiro. You need both, and the Gateway
API project treats the right to create a Gateway as privileged, because each new one can cost money
and change infrastructure ([Security
model](https://gateway-api.sigs.k8s.io/docs/concepts/security/)).

## Part 1 — A listener per team

**Why.** Gateway `shared` has one listener that only allows routes from `infra`. Each team needs its
own, for its own host name and its own namespace.

**How.** Chihiro applies the Gateway with three listeners; each team attaches its route to its own.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: {name: shared, namespace: infra}
spec:
  gatewayClassName: cilium
  addresses: [{type: IPAddress, value: 198.51.100.20}]
  infrastructure:
    labels: {pyite.io/edge: gateway}
  listeners:
    - {name: http, protocol: HTTP, port: 80}
    - name: shop
      protocol: HTTP
      port: 80
      hostname: shop.example
      allowedRoutes:
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: shop}}
    - name: blog
      protocol: HTTP
      port: 80
      hostname: blog.example
      allowedRoutes:
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: blog}}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: shop, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop}]
  hostnames: [shop.example]
  rules: [{backendRefs: [{name: web, port: 80}]}]
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: blog, namespace: blog}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: blog}]
  hostnames: [blog.example]
  rules: [{backendRefs: [{name: blog, port: 80}]}]
Y
```

| Field | Means |
|---|---|
| `hostname: shop.example` | this listener takes requests whose host is `shop.example` |
| `from: Selector`, `kubernetes.io/metadata.name: shop` | only routes in namespace `shop` may attach |
| `parentRefs: … namespace: infra, sectionName: shop` | attach to Gateway `infra/shared`, listener `shop` only |
| `addresses`, `infrastructure` | unchanged from the last lab; `kubectl apply` removes fields you applied before and now leave out, so they are written again |

```show
title: Requests meet listeners, then routes
text: Step through two requests arriving at Gateway shared on port 80, and the listener each one meets.
simplifies: One Envoy, on w2, where the client's packets land; the backend pods' nodes are left out.
simulate:
  - caption: A request for shop.example arrives at w2's Envoy. Listener shop has the most specific matching host name, so it takes it, and route shop sends it to Service web.
    send:
      - {path: [client, leaf2, w2], label: "Host: shop.example", color: "#e8590c"}
    ports:
      w2:eth1: {text: "listener shop → web", tone: ok}
  - caption: A request for blog.example meets listener blog, and route blog sends it to Service blog.
    send:
      - {path: [client, leaf2, w2], label: "Host: blog.example", color: "#1c7ed6"}
    ports:
      w2:eth1: {text: "listener blog → blog", tone: ok}
  - caption: hello.example matches neither host name, so it falls to listener http, which has no host name, and route hello answers as before.
    send:
      - {path: [client, leaf2, w2], label: "Host: hello.example", color: "#868e96"}
    ports:
      w2:eth1: {text: "listener http → hello", tone: info}
```

**Predict.** Route `hello` has no `sectionName`. After this change, to how many listeners is it attached?

**Task 1.** Apply the Gateway and the two routes, then check both host names from `client`.

```bash on:client
curl -s -m3 -H 'Host: shop.example' http://198.51.100.20/
curl -s -m3 -H 'Host: blog.example' http://198.51.100.20/ | grep -E '"(namespace|pod)"'
```

`-H 'Host: …'` sets the host name the Gateway matches listeners on, since `client` has no name service
for these names. `grep -E '"(namespace|pod)"'` keeps only the lines that contain `"namespace"` or
`"pod"` (`-E` allows the `(a|b)` alternative), so the second answer shows just who served it.

```text
{
 "path": "/",
 "host": "shop.example",
 "method": "GET",
 "proto": "HTTP/1.1",
 "headers": {
  "Accept": [
   "*/*"
  ],
  "User-Agent": [
   "curl/8.14.1"
  ],
  "X-Envoy-Internal": [
   "true"
  ],
  "X-Forwarded-For": [
   "192.168.20.100"
  ],
  "X-Forwarded-Proto": [
   "http"
  ],
  "X-Request-Id": [
   "fd82fd06-baa8-4d21-aaa0-932015c7ad54"
  ]
 },
 "httpPort": "3000",
 "namespace": "shop",
 "ingress": "",
 "service": "web",
 "pod": "web-67bfdc8c69-m5k6z"
} "namespace": "blog",
 "pod": "blog-5cc94dc75-nlg64"
```

```bash on:cp
kubectl -n infra get gateway shared -o jsonpath='{range .status.listeners[*]}{.name}: {.attachedRoutes}{"\n"}{end}'
```

`-o jsonpath` prints chosen fields instead of the whole object: `{range .status.listeners[*]}…{end}`
repeats what is between them once for each listener in the status, here its `name`, a colon, its
`attachedRoutes` count and a line break (`{"\n"}`).

```text
http: 1
shop: 1
blog: 1
```

### What happened

`shop.example` answers from a `web-…` pod in namespace `shop`, and `blog.example` from `blog-…` in
`blog`. Each listener counts one attached route. Route `hello` names no listener, so it asks for all of
them; only `http` allows routes from `infra`, so it attaches there alone.

That is the split at work. The blog team wrote one short route and got a public site, without needing to know the
Gateway's address, its ports, or the shop team's rules. The attached route count is Chihiro's
view of the same fact: she can see that each door is in use without being able to edit what lies
behind it.

```quiz
question: "Why select namespaces on kubernetes.io/metadata.name rather than a label such as team=shop?"
choices:
  - text: "Kubernetes sets kubernetes.io/metadata.name to each namespace's own name, so nobody can add another namespace to the set by labeling it"
    correct: true
    why: "The Gateway API security guide: any custom label could be added by whoever may label namespaces."
  - text: "Cilium supports no other label"
    why: "Any label selector works; this one is the safe choice."
  - text: "Selectors on other labels are slower"
    why: "The reason is safety, not speed."
```

## Part 2 — A route that tries to take another team's name

**Why.** Prove the delegation holds: the blog team writes a route for `shop.example`.

**How.** Route `promo`, in `blog`, asking for listener `shop`.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: promo, namespace: blog}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop}]
  hostnames: [shop.example]
  rules: [{backendRefs: [{name: blog, port: 80}]}]
Y
```

```show
title: The shop listener refuses route promo
text: Step through the controller checking route promo against the listener it names.
simplifies: The controller's checks are one message each; route shop's own status is left out.
scene:
  type: ladder
  parties: [{blog: "blog team"}, {op: cilium-operator}, {gw: "listener shop"}]
  from: "gw-edge-roles, Task 2; Gateway API spec, route condition reasons"
simulate:
  - caption: The blog team applies route promo in namespace blog, for shop.example, naming listener shop.
    send: [{from: blog, to: op, label: "HTTPRoute promo, sectionName shop"}]
  - caption: The controller reads the listener's allowedRoutes, which selects only namespace shop.
    send: [{from: op, to: gw, label: "allowed: blog?"}, {from: gw, to: op, label: "only shop"}]
    mark: {gw: {text: "selector: shop", tone: info}}
  - caption: The route is not attached, and its status says why. shop.example keeps going to Service web.
    send: [{from: op, to: blog, label: "Accepted=False NotAllowedByListeners"}]
    mark: {blog: {text: not attached, tone: bad}}
```

**Predict.** Will `shop.example` now answer from `web`, from `blog`, or from both in turn?

**Task 2.** Apply route `promo`, read its status, and fetch `shop.example` again.

```bash on:cp
kubectl -n blog get httproute promo -o yaml | sed -n '/^status:/,$p'
```

`sed -n '/^status:/,$p'` keeps only the status: `-n` prints nothing unless asked, and `/^status:/,$p`
prints every line from the one starting with `status:` to the last (`$`).

```text
status:
  parents:
  - conditions:
    - lastTransitionTime: "2026-12-25T03:54:56Z"
      message: HTTPRoute is not allowed to attach to this Gateway due to namespace
        restrictions
      observedGeneration: 1
      reason: NotAllowedByListeners
      status: "False"
      type: Accepted
    - lastTransitionTime: "2026-12-25T03:54:56Z"
      message: Service reference is valid
      observedGeneration: 1
      reason: ResolvedRefs
      status: "True"
      type: ResolvedRefs
    controllerName: io.cilium/gateway-controller
    parentRef:
      group: gateway.networking.k8s.io
      kind: Gateway
      name: shared
      namespace: infra
      sectionName: shop
```

```bash on:client
curl -s -m3 -H 'Host: shop.example' http://198.51.100.20/ | grep '"namespace"'
```

```text
 "namespace": "shop",
```

### What happened

The status names the parent (`infra/shared`, `sectionName: shop`) with `Accepted` `False` and reason
`NotAllowedByListeners`, written by `io.cilium/gateway-controller`. Envoy never received the route, so
`shop.example` still answers from namespace `shop`. Note that `kubectl apply` itself succeeded: the
API stores any valid route, and only its status tells you it does nothing.

Notice who learns of it. The refusal is written on the blog team's own route, where that team can
read it, and nothing changes for the shop. The Gateway API's guide gives this as a design aim: the
state of an object should be visible on the object, so that you don't have to read the controller's
logs ([Troubleshooting and status](https://gateway-api.sigs.k8s.io/docs/concepts/troubleshooting/)).

```quiz
question: "Route promo was created without an error, yet it carries no traffic. Where do you learn that?"
choices:
  - text: "From kubectl apply, which prints a warning"
    why: "apply only stores the object; it doesn't know about listeners."
  - text: "From the route's status.parents: Accepted=False with reason NotAllowedByListeners"
    correct: true
    why: "The controller reports attachment per parent in the route's status."
  - text: "From the blog pod's logs"
    why: "No request reaches the blog pod through promo, so its logs show nothing."
```

## Part 3 — A backend in another namespace

**Why.** The shop team wants `shop.example/pay` served by Service `checkout`, which the payments team
owns in namespace `payments`.

**How.** First the shop team's half: a rule for `/pay` naming the Service with its namespace.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: shop, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop}]
  hostnames: [shop.example]
  rules:
    - backendRefs: [{name: web, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /pay}}]
      backendRefs: [{name: checkout, namespace: payments, port: 80}]
Y
```

A rule with no `matches` matches every path (`PathPrefix /`). `/pay` is a longer prefix, so requests
for `/pay` and below take the second rule.

**Task 3.** Apply the route, read its `ResolvedRefs` condition, and try `/pay` from `client`.

```bash on:cp
kubectl -n shop get httproute shop -o jsonpath='{range .status.parents[0].conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
```

`.status.parents[0]` is the entry for the route's first (here only) parent; the `range` prints one line
per condition: type, status and reason.

```text
Accepted=True Accepted
ResolvedRefs=False RefNotPermitted
```

```bash on:client
curl -s -m3 -o /dev/null -w '%{http_code}\n' -H 'Host: shop.example' http://198.51.100.20/pay
```

```text
500
```

`-o /dev/null` throws the body away and `-w '%{http_code}\n'` prints only the status code.

**How.** Then the payments team's half: a grant in its own namespace.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: ReferenceGrant
metadata: {name: shop-routes, namespace: payments}
spec:
  from: [{group: gateway.networking.k8s.io, kind: HTTPRoute, namespace: shop}]
  to: [{group: "", kind: Service}]
Y
```

| Field | Means |
|---|---|
| `namespace: payments` | the grant lives with the target; only the payments team writes here |
| `from` | who may refer: HTTPRoutes in namespace `shop` |
| `to: [{group: "", kind: Service}]` | to what: Services (the core API group is written `""`) in `payments`; adding `name` would limit it to one |

```show
title: Two halves of one reference
text: Step through route shop's reference to payments/checkout, before and after the grant.
simplifies: Status changes and Envoy's update are one message each.
scene:
  type: ladder
  parties: [{shop: "shop team"}, {op: cilium-operator}, {pay: "payments team"}]
  from: "gw-edge-roles, Tasks 3 and 4; Gateway API spec, ReferenceGrant and HTTPBackendRef"
simulate:
  - caption: Route shop gains a rule for /pay naming Service checkout in namespace payments.
    send: [{from: shop, to: op, label: "rule /pay → payments/checkout"}]
  - caption: No ReferenceGrant in payments allows it. The route stays attached, but this reference is refused, and /pay gets a 500 as the specification requires.
    send: [{from: op, to: shop, label: "ResolvedRefs=False RefNotPermitted"}]
    mark: {shop: {text: "/pay → 500", tone: bad}}
  - caption: The payments team writes ReferenceGrant shop-routes in its own namespace, from HTTPRoutes in shop, to Services.
    send: [{from: pay, to: op, label: "ReferenceGrant shop-routes"}]
    mark: {pay: "grant in payments"}
  - caption: The controller rechecks the route, the reference resolves, and Envoy learns the new backend.
    send: [{from: op, to: shop, label: "ResolvedRefs=True"}]
    mark: {shop: {text: "/pay → checkout", tone: ok}}
```

**Predict.** Which namespace must the grant be in, `shop` or `payments`, and why?

**Task 4.** Apply the grant, then read the condition and `/pay` again.

```bash on:client
curl -s -m3 -H 'Host: shop.example' http://198.51.100.20/pay | grep -E '"(path|namespace|pod)"'
```

```text
 "path": "/pay",
 "namespace": "payments",
 "pod": "checkout-84964c497f-fv7ls"
```

### What happened

Before the grant, `ResolvedRefs` was `False` with reason `RefNotPermitted` while `Accepted` stayed
`True`: the route is attached, only one of its backends is refused. `/pay` answered with the status the
run shows above. After the grant, `/pay` answers from a `checkout-…` pod in namespace `payments`,
and the path arrives unchanged, `/pay`.

Why accept a route with a broken backend at all? The proposal that defined these conditions counts
an object as accepted once enough of it is valid to generate some configuration
([GEP-1364](https://gateway-api.sigs.k8s.io/geps/gep-1364/)). The effect here is that the rest of
the site went on serving the shop while only the refused path failed. Rejecting the whole route
would have turned one missing grant into an outage.

```quiz
question: "Why does the ReferenceGrant live in payments, not in shop?"
choices:
  - text: "The owner of the target must agree; a grant in shop would let any team allow itself access to anyone's Services"
    correct: true
    why: "The Gateway API's handshake: the grant sits in the namespace being referred to."
  - text: "ReferenceGrants are cluster-wide, so the namespace doesn't matter"
    why: "A ReferenceGrant is namespaced and only covers its own namespace's objects."
  - text: "Routes cannot be read in shop"
    why: "The controller reads routes in every namespace; the rule is about consent."
```

## Part 4 — The roles in RBAC

**Why.** The listeners and grants only mean something if Ana can't simply edit the Gateway. RBAC makes
the roles real.

**How.** A service account for Ana's pipeline, a Role allowing routes in `shop`, and a RoleBinding.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: v1
kind: ServiceAccount
metadata: {name: ana, namespace: shop}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata: {name: route-editor, namespace: shop}
rules:
  - apiGroups: [gateway.networking.k8s.io]
    resources: [httproutes, grpcroutes]
    verbs: [get, list, watch, create, update, patch, delete]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata: {name: ana-route-editor, namespace: shop}
subjects: [{kind: ServiceAccount, name: ana, namespace: shop}]
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: Role, name: route-editor}
Y
```

```show
title: What Ana may write
text: Step through the RBAC checks for Ana's service account, one request at a time.
simplifies: Write requests only; reading other objects and the cluster's built-in roles are left out.
scene:
  type: table
  from: "gw-edge-roles, Task 5; Gateway API security guide, three-tier write permissions"
tables:
  "kubectl auth can-i, as shop:ana":
    columns: [request, answer]
    rows: []
simulate:
  - caption: Creating an HTTPRoute in shop is allowed by Role route-editor, bound to ana in shop.
    tables: {"kubectl auth can-i, as shop:ana": {set: [["httproutes in shop", "yes"]]}}
  - caption: Creating a Gateway in infra is not in any role bound to ana, so it is refused. Only Chihiro's team writes Gateways.
    tables: {"kubectl auth can-i, as shop:ana": {set: [["gateways in infra", "no"]]}}
  - caption: Creating a ReferenceGrant in payments is refused too. Ana can ask for access to checkout, but only the payments team can give it.
    tables: {"kubectl auth can-i, as shop:ana": {set: [["referencegrants in payments", "no"]]}}
```

**Task 5.** Apply the three objects, then ask the API server what Ana may do.

```bash on:cp
for r in "create httproutes -n shop" "create gateways -n infra" "create referencegrants -n payments"; do
  printf '%-36s %s\n' "$r" "$(kubectl auth can-i $r --as=system:serviceaccount:shop:ana)"
done
```

`kubectl auth can-i` asks the API server whether a request would be allowed; `--as` makes it ask for
another identity, here the service account `ana` in `shop`. The loop runs it for each of the three
requests in `$r`, left unquoted so verb, resource and `-n` reach `kubectl` as separate words, and
`printf '%-36s %s\n'` prints the request padded to 36 characters, then the answer, so they line up.

```text
create httproutes -n shop            yes
create gateways -n infra             no
create referencegrants -n payments   no
```

### What happened

`yes` for routes in `shop`, `no` for Gateways in `infra` and for grants in `payments`. With RBAC like
this per team, each team writes only its own routes; Chihiro's listeners decide where they attach, and
the payments team's grant decides who may reach its Services.

```quiz
question: "Ana's pipeline needs to read why a route isn't attached. Which rule in route-editor gives it that?"
choices:
  - text: "get on httproutes: reading a route returns its status along with its spec"
    correct: true
    why: "kubectl get httproute -o yaml reads the whole object, status included; the separate httproutes/status subresource only matters to clients that call that endpoint, such as the controller that writes status."
  - text: "create on gateways"
    why: "Ana has no rights on Gateways, and reading a route's status doesn't need any."
  - text: "None; status is visible to everyone"
    why: "RBAC applies to every read: without get on httproutes in shop, Ana couldn't read the route at all."
```

## Summary

- A listener selects requests by port, protocol and host name; a route selects backends. The listener with the most specific matching host name takes the request.
- You gave each team its own listener and allowed only that team's namespace on it. By default a listener accepts only routes from the Gateway's own namespace.
- Select namespaces on the name label that Kubernetes sets itself. Anyone who may label namespaces could add theirs to a set built on a custom label.
- The API stores any valid route, so a successful apply proves little. The refusal of the blog team's route showed only in that route's status, with its reason.
- A backend in another namespace needs a ReferenceGrant in the namespace being referred to. Until you added it, the route stayed attached and only the pay page failed, with a 500.
- RBAC and the handshakes answer different questions: who may write an object, and whether that object may use another. You need both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Listener | One entry point on a Gateway: a port, a protocol and optionally a host name | Concepts for this lab |
| Allowed routes | The listener's own setting for which namespaces may attach routes; the first handshake | Concepts for this lab |
| Parent reference | The part of a route that names its Gateway and, optionally, one listener | Concepts for this lab |
| Host name hijacking | One team takes another's host name by claiming it in an older route | Concepts for this lab |
| ReferenceGrant | An object in the target namespace that allows references into it; the second handshake | Concepts for this lab |
| Confused deputy | A program with wide rights, used by somebody with few | Concepts for this lab |
| Role and RoleBinding | A list of verbs allowed on resources in one namespace, and its grant to a user, a group or a service account | Concepts for this lab |
| Service account | An identity for programs | Concepts for this lab |

## Verify

```console
labctl check gw-edge-roles
```

## Security lens

- `allowedRoutes.namespaces.from: All` on a shared listener lets any team claim its traffic. Notice it:
  `kubectl get gateway -A -o yaml | grep -B2 'from: All'`. Stop it: a listener per host name, selecting
  on `kubernetes.io/metadata.name`.
- A ReferenceGrant without `to.name` opens every Service in its namespace to the `from` namespace.
  Notice it: `kubectl get referencegrant -A -o yaml`. Stop it: name the one Service the route needs.
- Whoever can write Gateways can add a listener for any host name. Notice it:
  `kubectl auth can-i create gateways -n infra --as=…` for each team. Stop it: Gateways in a namespace
  only the platform team can write, as here.

## Further consideration

1. A Gateway may have at most 64 listeners. What would you do with 200 teams, each with its own host name?
   (Gateway API v1.5 made ListenerSet Standard for exactly this: listeners defined in other namespaces
   and merged into one Gateway, past the limit; `gw-primer` covers it.)
2. The payments team later deletes its grant. What happens to `/pay`, and who notices first?

## Reference

- [Gateway API: Security](https://gateway-api.sigs.k8s.io/docs/concepts/security/): the two handshakes, `kubernetes.io/metadata.name` and the risk of other labels, host name hijacking and delegated listeners, the 64-listener limit, the three-tier write permissions (Introduction, Concepts, Parts 1, 2 and 4, Security lens)
- [Gateway API: ReferenceGrant](https://gateway-api.sigs.k8s.io/reference/api-types/referencegrant/): `from`, `to`, the grant in the target namespace (Part 3)
- [Gateway API v1.6.3: httproute_types.go](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/httproute_types.go): invalid backend references get status 500, `RefNotPermitted` (Concepts, Part 3)
- [Gateway API v1.6.3: shared_types.go](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/shared_types.go): `parentRefs`, `sectionName`, route condition reasons `NotAllowedByListeners`, `NoMatchingParent` (Concepts, Part 2)
- [Gateway API: Gateway](https://gateway-api.sigs.k8s.io/reference/api-types/gateway/): listeners, host names, `allowedRoutes` (Concepts, Part 1)
- [Gateway API: Hostnames](https://gateway-api.sigs.k8s.io/docs/concepts/hostnames/): traffic that could match several listeners goes to the most specific one; no host name is the least specific (Concepts, Part 1)
- [Kubernetes: Using RBAC authorization](https://kubernetes.io/docs/reference/access-authn-authz/rbac/): Role, RoleBinding, subresources such as `status`, service accounts (Part 4)
- [Kubernetes: kubectl auth can-i](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_auth/kubectl_auth_can-i/): checking a request as another identity with `--as` (Task 5)
- [Gateway API: Roles and personas](https://gateway-api.sigs.k8s.io/docs/concepts/roles-and-personas/): the shared-cluster problem behind the split (Concepts)
- [Gateway API: API design guide](https://gateway-api.sigs.k8s.io/guides/api-design/): how conflicts between routes are settled, the oldest object as a tie-break (Concepts)
- [Gateway API: GEP-709, cross-namespace references](https://gateway-api.sigs.k8s.io/geps/gep-709/): why a grant is its own object, the rejected annotation, names, selectors, the comparison with NetworkPolicy, the rename (Concepts)
- [Kubernetes issue 103675, CVE-2021-25740](https://github.com/kubernetes/kubernetes/issues/103675): forwarding to another namespace's backends through a shared proxy, a design flaw (Introduction)
- [Gateway API: GEP-1364, status and conditions](https://gateway-api.sigs.k8s.io/geps/gep-1364/): accepted when enough is valid to generate some configuration (Part 3)
- [Gateway API: Troubleshooting and status](https://gateway-api.sigs.k8s.io/docs/concepts/troubleshooting/): state visible on the object (Part 2)
