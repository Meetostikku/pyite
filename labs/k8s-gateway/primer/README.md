# Gateway API: from Ingress to roles, routes and grants

## Introduction

**What it is.** The Kubernetes **Gateway API** is a set of object types that bring traffic from outside a cluster to the applications inside it: which addresses and ports the entry point has, and which requests go to which Service. It is an official Kubernetes project of the networking Special Interest Group (SIG Network), focused on routing at the transport and application layers ([Gateway API, Introduction](https://gateway-api.sigs.k8s.io/docs/introduction/)). It succeeds the older **Ingress** object, and this whole module is about it.

**The problem it solves.** Picture an office building with one front desk. In the early days a single company rented the whole building, so its own staff wrote the desk's rule book: who goes to which floor, which visitors need a badge. Then the building filled up with tenants. Each tenant wants its own rules, nobody wants a neighbor to rewrite theirs, and the building's owner wants a say in what any tenant may do at the door. One shared rule book that anyone can edit stops working.

Kubernetes had that rule book. The **Ingress** object let whoever deployed an application say which host names and paths reach which Service. Everything beyond that, from redirects to timeouts, was written as free-form annotations that only one controller understood. The **Gateway API** splits the rule book along the lines of who owns what: the building (the proxy implementation), the front door (an address and its ports), and each tenant's rules (routes).

**Where it came from.** Ingress came first, and it was small on purpose. Kubernetes 1.1, in November 2015, introduced Ingress as a beta Hypertext Transfer Protocol (HTTP) load balancer with a modest job: send one path to one Service and another path to a second ([Kubernetes 1.1 announcement](https://kubernetes.io/blog/2015/11/kubernetes-1-1-performance-upgrades-improved-tooling-and-a-growing-community/)). The 2021 post on the Gateway API says the same portability that made Ingress pervasive also limited its future, with signs of fragmentation into similar but separate Custom Resource Definitions (CRDs) and overloaded annotations ([Evolving Kubernetes networking](https://kubernetes.io/blog/2021/04/22/evolving-kubernetes-networking-with-the-gateway-api/)).

**Why Ingress wasn't simply extended.** By Kubernetes 1.19, in August 2020, Ingress had been beta for so long that the announcement called it generally available in practice.

The announcement said that abandoning the API without a full replacement was not viable, so the project declared the current API a V1 and left the new features to a V2 Ingress API or an entirely different API ([Kubernetes 1.19 announcement](https://kubernetes.io/blog/2020/08/26/kubernetes-release-1.19-accentuate-the-paw-sitive/)). The effect is that Ingress stayed steady for the people who depend on it, and the Gateway API, the project that began at KubeCon 2019, was free to take a different shape.

**What the Gateway API's authors assumed.** The group that started the work in 2019 set out its reasoning in a 2021 post. Route matching and traffic management had become commodities, so there was little value in each vendor having its own API for them. Transport and application layer routing could therefore share common core resources. And vendors could still be given room for extensions without spoiling the core for users ([Evolving Kubernetes networking](https://kubernetes.io/blog/2021/04/22/evolving-kubernetes-networking-with-the-gateway-api/)).

You can see all three in this lesson: shared route kinds, for several protocols, with marked places where an implementation may add its own.

**Where it's used today.** The project's implementations page lists more than twenty Gateway controllers, from cloud load balancers (the Amazon Web Services (AWS) Load Balancer Controller, Google Kubernetes Engine) to proxies such as Envoy Gateway, Istio, NGINX Gateway Fabric, Traefik and Cilium. Integrations such as cert-manager and Argo Rollouts work with its resources too ([Gateway API, Implementations](https://gateway-api.sigs.k8s.io/implementations/)). The Kubernetes documentation now recommends the Gateway API instead of Ingress, and Ingress NGINX, one of the most widely used Ingress controllers, was retired in March 2026 (section "Ingress NGINX: why it was retired").

**Where this lesson fits.** This lesson walks through that split, the resources that carry it, how they let teams cross namespace boundaries safely, why one of the most widely used Ingress controllers was retired in March 2026, and what moving off it involves. It is the first lesson of the Gateway API module, after the network policy module. The four `gw-edge` labs then build each part on a running leaf-spine cluster: `gw-edge-lb-address`, `gw-edge-roles`, `gw-edge-tls` and `gw-edge-matching`. `gw-troubleshooting` closes the module.

## Before you start

- `platform-kubernetes-ingress` (required): one Ingress with two host rules, Traefik as the ingress controller, and a first Gateway API HTTPRoute that split one host name between two Services by weight. This lesson starts from that lab's objects.
- `platform-kubernetes-bgp-fabric` (recommended): MetalLB announcing a Service address into the FRRouting (FRR) leaf-spine fabric over the Border Gateway Protocol (BGP). The Gateway's own address reaches the fabric the same way.
- `cilium-primer` (recommended): Cilium's agent, operator and its Envoy proxy. In this module's labs Cilium is the Gateway API implementation.
- Kubernetes basics: pods, Deployments, Services, namespaces, labels, and a Secret as the place a certificate and its key are stored.
- What a Hypertext Transfer Protocol (HTTP) request carries (host name, path, method, headers) and what a Transport Layer Security (TLS) certificate proves.

## The problem: one front door, many tenants

Here is the Introduction's shared rule book as Kubernetes objects: one Ingress that two teams share, then the same entry point split by owner.

```show
title: One shared rule book, then one per owner
text: Step through one Ingress that two teams share, then the same entry point split into Gateway API objects with an owner each.
simplifies: Illustrative. Two teams and four parts of the configuration; the names are this module's lab plan, and the Services, Secrets and RBAC objects are left out.
scene:
  type: table
  from: "Illustrative; names from this module's lab plan, owners from the Gateway API's three-tier model"
tables:
  One Ingress:
    columns: [part, who can edit it]
    rows:
      - [class, both teams]
      - [certificate, both teams]
      - [shop.example rules, both teams]
      - [blog.example rules, both teams]
  Gateway API:
    columns: [object, who can edit it]
    rows: []
simulate:
  - caption: The shop team and the blog team share one Ingress. Whoever may edit it may change every line, the other team's rules and the certificate included.
    mark: {One Ingress: {class: warn, certificate: warn, shop.example rules: warn, blog.example rules: warn}}
  - caption: The class becomes GatewayClass cilium, written by the infrastructure provider who installs the implementation.
    tables: {Gateway API: {set: [["GatewayClass cilium", provider]]}}
    mark: {One Ingress: {class: ok}}
  - caption: The entry point and its certificate become Gateway shared in namespace infra, written by the cluster operator.
    tables: {Gateway API: {set: [["Gateway infra/shared", cluster operator]]}}
    mark: {One Ingress: {certificate: ok}}
  - caption: Each team's rules become its own HTTPRoute, in its own namespace. In the end no team can edit another team's rules, and each object reports its own status.
    tables: {Gateway API: {set: [["HTTPRoute shop/shop", shop team], ["HTTPRoute blog/blog", blog team]]}}
    mark: {One Ingress: {shop.example rules: ok, blog.example rules: ok}}
```

```quiz
question: "The shop team and the blog team share one Ingress. The blog team edits it to add a path and mistypes the shop team's host name. Why can't that happen the same way with the Gateway API?"
choices:
  - text: "Each team's rules live in its own HTTPRoute in its own namespace, so RBAC can let a team write only its own routes"
    correct: true
    why: "The split follows ownership: one object per owner, so a permission on one namespace's routes doesn't reach another team's."
  - text: "The Gateway API checks host names for typing mistakes"
    why: "Nothing checks spelling; what protects the shop team is that the blog team can't edit the shop team's object at all."
  - text: "The Gateway API allows only one team per Gateway"
    why: "The opposite: one Gateway is meant to be shared by many teams, each attaching its own routes."
```

## Concepts for this lesson

- **Ingress controller**: a program, usually a reverse proxy, that reads Ingress objects and forwards HTTP requests to the Services they name. Traefik in `platform-kubernetes-ingress` is one.
- **Reverse proxy**: a server that accepts client connections and opens its own connections to backend servers on their behalf. Envoy, NGINX and Traefik are reverse proxies.
- **Custom Resource Definition (CRD)**: a way to add object types to the Kubernetes API. Every Gateway API resource is a CRD in the API group `gateway.networking.k8s.io`, installed separately from Kubernetes itself.
- **Controller**: a program that watches objects in the API and makes the world match them, then writes what it did back into each object's `status`.
- **Condition**: one line of an object's status, with a `type` (such as `Accepted`), a `status` (`True` or `False`), a `reason` and a message.
- **Listener**: one entry point on a Gateway, a port and a protocol, optionally limited to one host name.
- **Server Name Indication (SNI)**: the host name a client puts in the first, unencrypted message of a Transport Layer Security (TLS) handshake, so a proxy can choose a backend before any decryption.
- **Role-based access control (RBAC)**: Kubernetes' permission system. A `Role` lists the verbs (create, update, delete) a user may use on which resources, in one namespace or the whole cluster.

## From Ingress to the Gateway API

**The plain idea.** The Ingress object is one form that holds everything: which proxy serves it, the certificate, every host and path. Whoever can edit the form controls all of it.

**What an Ingress holds.** An Ingress names a class (`ingressClassName`, which picks the controller), a list of host rules with paths, and a `tls` section that points at a Secret with a certificate. The Gateway API's migration guide lists three limits of that design: it supports only TLS termination and simple host-and-path routing; anything more relies on **annotations**, key-value strings that each controller defines for itself, so they don't carry over to another controller; and its permission model fits badly with many teams sharing one load balancer.

**Why annotations hurt.** An annotation is a string attached to the whole object, not to the rule it is about. The migration guide calls the result awkward, and hard to move: to switch controllers, somebody has to convert one vendor's annotations into another's ([migration guide](https://gateway-api.sigs.k8s.io/guides/getting-started/migrating-from-ingress/)). Think of a paper form where every special request goes in the margin, in each clerk's private shorthand. The migration guide also notes that annotations are key-value strings, not a structured schema like the Ingress spec.

**Where Kubernetes stands now.** The Kubernetes documentation recommends the Gateway API instead of Ingress and says the Ingress API "has been frozen": it stays generally available, with no plans to remove it, but it gets no further changes. The Gateway API is an official Kubernetes project of the networking Special Interest Group (SIG Network), focused on routing at the transport and application layers. Its resources are CRDs, so a cluster gets them by installing a release of the CRDs, separately from Kubernetes' own version.

**What being an add-on buys, and costs.** Because the kinds are CRDs, a cluster can take a new Gateway API release without upgrading Kubernetes; the version 1.0 announcement says that any of the five most recent Kubernetes minor versions can run the latest Gateway API ([Gateway API v1.0](https://kubernetes.io/blog/2023/10/31/gateway-api-ga/)). The cost is one more version to manage. Somebody has to install the definitions, and they must match what the controller expects, which is why the last section of this lesson lists a CRD version for each implementation.

**The split.** The Gateway API replaces the one form with three kinds of object:

| Object | Scope | Says | Ingress counterpart |
|---|---|---|---|
| **GatewayClass** | cluster | which controller implements Gateways of this class | `IngressClass` |
| **Gateway** | namespace | where traffic enters: addresses and listeners (port, protocol, host name, TLS) | the controller's implicit HTTP and HTTPS entry points, and the Ingress's `tls` section |
| **Routes** (HTTPRoute, GRPCRoute, TLSRoute, …) | namespace | how traffic that arrived through a listener maps to Services | the Ingress's host and path rules |

```show
title: One Ingress, split into Gateway API objects
text: Step through the Gateway API migration guide's example Ingress and see where each of its parts goes.
simplifies: The guide's example, trimmed to its fields; the Secret, the Services and the GatewayClass's own content are left out, as in the guide.
scene:
  type: table
  from: "Gateway API v1.6.3 docs, Migrating from Ingress, its example"
tables:
  Ingress example-ingress:
    columns: [field, value]
    rows:
      - [ingressClassName, prod]
      - [annotation, "tls-redirect: True"]
      - [tls, "example-com for foo, bar"]
      - ["foo.example.com /", foo-app]
      - ["foo.example.com /orders", foo-orders-app]
      - ["bar.example.com /", bar-app]
  Gateway API objects:
    columns: [object, holds]
    rows: []
simulate:
  - caption: The Ingress holds everything in one object. The class picks the controller, an annotation asks that controller for an HTTP to HTTPS redirect, and the tls section and three host rules complete it.
    mark: {Ingress example-ingress: {ingressClassName: info, annotation: warn}}
  - caption: "The class becomes a GatewayClass named prod, which the controller's provider installs. The Gateway names it in gatewayClassName."
    tables: {Gateway API objects: {set: [["GatewayClass prod", "controller of the class"]]}}
    mark: {Ingress example-ingress: {ingressClassName: ok}}
  - caption: The entry points the controller used to provide implicitly become listeners on a Gateway, http on port 80 and https on port 443, and the certificate moves onto the https listener.
    tables: {Gateway API objects: {set: [["Gateway", "listeners http :80, https :443"]]}}
    mark: {Ingress example-ingress: {tls: ok}}
  - caption: The host rules become one HTTPRoute per host name, foo-route and bar-route, each attached to the https listener.
    tables: {Gateway API objects: {set: [["HTTPRoute foo-route", "/orders, / for foo"], ["HTTPRoute bar-route", "/ for bar"]]}}
    mark: {Ingress example-ingress: {"foo.example.com /": ok, "foo.example.com /orders": ok, "bar.example.com /": ok}}
  - caption: The annotation becomes a third HTTPRoute on the http listener with a RequestRedirect filter to https. No annotation is left; every part now sits in an object with its own owner and its own status.
    tables: {Gateway API objects: {set: [["HTTPRoute tls-redirect", "RequestRedirect to https"]]}}
    mark: {Ingress example-ingress: {annotation: ok}}
```

**Status per object.** Each Gateway API object reports its own conditions. You saw the chain in `platform-kubernetes-ingress`: the GatewayClass `Accepted`, the Gateway `Programmed`, the HTTPRoute `Accepted` and `ResolvedRefs`. An Ingress has nothing comparable for its rules, so an application team whose rule doesn't work has to read the controller's logs.

**Why status got so much attention.** The project's troubleshooting guide says it wanted to end the need to read an implementation's logs: as far as possible, the state of your object should be visible on the object itself ([Troubleshooting and status](https://gateway-api.sigs.k8s.io/docs/concepts/troubleshooting/)). With the form split into three, the effect is that Ana may have no right to read the controller's logs, or even to know which program it is, but she can always read her own route.

```quiz
question: "A team needs a request timeout and a header-based canary. On Ingress they used two annotations of their controller. Why does that make a later move to another controller hard?"
choices:
  - text: "Annotations are defined by each controller, so the next controller may name them differently or not support them at all"
    correct: true
    why: "An annotation is a free-form string only its own controller reads; the Gateway API puts timeouts and header matches in the HTTPRoute's own fields instead."
  - text: "Annotations are deleted when the Ingress class changes"
    why: "Kubernetes keeps annotations whatever the class; the new controller just doesn't understand them."
  - text: "The Ingress API was removed from Kubernetes"
    why: "Ingress is frozen, not removed: Kubernetes says it has no plans to remove it."
```

## Three roles, and who writes what

**The plain idea.** In the building, the owner chooses the security company, the building manager decides which doors open and which tenants may use them, and each tenant decides where its own visitors go. Three jobs, three sets of keys.

**Why roles at all.** The project's own account starts with a mismatch. Ingress and Service were designed on the assumption that the developers who create them control everything about exposing their application. In practice clusters are shared, and the people sharing one don't have the same concerns.

The question the Gateway API set itself is how to give users of shared infrastructure flexibility while its owners keep control ([Roles and personas](https://gateway-api.sigs.k8s.io/docs/concepts/roles-and-personas/)). With one object there is no good answer: give a developer the right to edit an Ingress, and she can change its certificate along with her paths.

**The personas.** The Gateway API's design is written around three roles, each with a named persona:

| Role | Persona | Cares about |
|---|---|---|
| infrastructure provider | Ian | the infrastructure under many clusters and tenants, often at a cloud or platform provider |
| cluster operator | Chihiro | one or more clusters serving several users: policies, network access, permissions |
| application developer | Ana | her application's business needs; timeouts, request matching, which Service gets which path |

One person may hold several roles. The project's own examples: a small startup on bare metal may give one person all three; a startup on a cloud provider may have Ana and Chihiro be the same person, with Ian at the provider; a large organization has a different person, often in a different group, for each.

**Why the roles have names.** Ian, Chihiro and Ana are a design tool, not decoration. The project says it uses them to bring out the differing needs of different users, and that it deliberately frames design work in terms of them ([Roles and personas](https://gateway-api.sigs.k8s.io/docs/concepts/roles-and-personas/)). You can watch the tool at work in its Gateway Enhancement Proposals, the documents where each feature is argued out. The proposal for TLS to backends, for example, gives control of those settings to the application developer only ([GEP-1897](https://gateway-api.sigs.k8s.io/geps/gep-1897/)).

**What the split costs.** These are consequences of the design, not the project's own account. Three objects take more writing than one, and a small team that owns everything gets little back for it. A mistake can also sit in the gap between two objects, each valid alone: a route that names a listener, and a listener that doesn't accept it. That is why the next sections spend so much time on handshakes and status.

**Who may write what.** The project expects each persona to map to an RBAC `Role`. Its security model gives write permissions for a simple three-tier model; everyone can usually read everything.

| Writes | GatewayClass | Gateway | Route |
|---|---|---|---|
| infrastructure provider | yes | yes | yes |
| cluster operator | no | yes | yes |
| application developer | no | no | yes |

**Control stays where it belongs.** A route attaches to a Gateway only when two sides agree: the route names the Gateway in its `parentRefs`, and the Gateway's listener accepts it. The API overview puts the reason plainly: Chihiro can limit what shape of route may attach, but can't force Ana to expose her application; the final decision, and control of the route, is Ana's.

<details class="deeper"><summary>Going deeper: four tiers, and how Ingress's personas map</summary>

- The security model also gives an advanced four-tier model. It adds an **application admin**, who may write Gateways and routes only in specified namespaces, while cluster operators "sometimes" write GatewayClasses.
- The migration guide maps Ingress's personas. Ingress had one explicit persona, the user who owned the Ingress, which the Gateway API splits into application developer, application admin and cluster operator. Ingress's implicit cluster operator and infrastructure provider keep their roles.
- It is still possible to give one RBAC role all of an application developer's, application admin's and cluster operator's rights: the self-service model is still there when a team wants it.

</details>

```show
title: Three roles, four objects
text: Step through who writes each object for one shared Gateway, in the Gateway API's three-tier model.
simplifies: Write permissions only; reading, the Services' own Deployments and the RBAC objects themselves are left out.
scene:
  type: lanes
  from: "Gateway API v1.6.3 docs, Security: write permissions for the three-tier model"
  lanes: [{ian: "Ian, provider"}, {chihiro: "Chihiro (ops)"}, {ana: "Ana, app dev"}]
  slots: [{class: GatewayClass}, {gw: Gateway}, {route: HTTPRoute}, {svc: Service}]
simulate:
  - caption: Ian installs the implementation and writes its GatewayClass. Nobody else in this model may create or change one.
    pins: {now: class}
    mark: {ian.class: {text: writes, tone: ok}, chihiro.class: {text: no write, tone: muted}, ana.class: {text: no write, tone: muted}}
  - caption: Chihiro writes the shared Gateway, its listeners and which namespaces may attach routes to it. Ana can read the Gateway but not change it.
    pins: {now: gw}
    mark: {chihiro.gw: {text: writes, tone: ok}, ana.gw: {text: no write, tone: bad}}
  - caption: Ana writes the HTTPRoute for her application, with its host name, its rules and a parentRef naming Chihiro's Gateway.
    pins: {now: route}
    mark: {ana.route: {text: writes, tone: ok}}
  - caption: Ana's route sends traffic to her own Service. The two objects she owns decide where her traffic goes; Chihiro's Gateway only decides whether her route may attach.
    pins: {now: svc}
    mark: {ana.svc: {text: writes, tone: ok}}
```

```quiz
question: "Ana, an application developer, wants her app on the shared Gateway under a new host name. Which object does she change?"
choices:
  - text: "Her own HTTPRoute: its hostnames and a parentRef to the shared Gateway"
    correct: true
    why: "Routes are the application developer's objects; the Gateway accepts the route if its listener allows Ana's namespace and the host name overlaps."
  - text: "The shared Gateway's listeners"
    why: "In the three-tier model only the cluster operator and the provider may write Gateways; that is the point of the split."
  - text: "The GatewayClass"
    why: "The GatewayClass only names the controller; nobody's host names live there."
```

## GatewayClass and Gateway: who runs the proxy, and where it listens

**The plain idea.** The GatewayClass names the security company. A Gateway is one door the company staffs: its address, and which ports open for what.

**GatewayClass.** A cluster-scoped object that names a controller in `spec.controllerName`. Each class is handled by one controller; a controller may handle several classes. There must be at least one class for any Gateway to work.

**Why a class.** The authors compare a GatewayClass to a StorageClass, but for networking: a cluster-wide template that says what kind of thing you get, so whoever asks for one doesn't have to know how it is built ([Evolving Kubernetes networking](https://kubernetes.io/blog/2021/04/22/evolving-kubernetes-networking-with-the-gateway-api/)). A Gateway that says only "class cilium" is like a volume claim that says only "fast": the request stays portable, and the provider's details stay with the provider. It also lets two implementations live in one cluster, each looking after the Gateways of its own class.

| Implementation | Class in these labs | `controllerName` |
|---|---|---|
| Cilium 1.20 (this module) | `cilium` | `io.cilium/gateway-controller` |
| Traefik 3.3 (`platform-kubernetes-ingress`) | `traefik` | `traefik.io/gateway-controller` |

**Gateway.** A Gateway binds **addresses** to **listeners**. An address is how clients reach it, usually an IP address. A listener has a `name`, a `port`, a `protocol` (`HTTP`, `HTTPS`, `TLS`, `TCP`, `UDP`), an optional `hostname`, a `tls` section for `HTTPS` and `TLS`, and `allowedRoutes`, which says which routes may attach. Listeners on one Gateway must be **distinct**: two `HTTP` listeners on port 80 are distinct only if their host names differ. A Gateway with conflicting listeners is not accepted at all.

**One listener per request, no fallback.** Traffic arrives at an address and a port, and the host name picks among listeners on that port. The specification requires that each request match exactly one listener, and if no route on that listener matches, the Gateway answers 404; it never tries another listener. A Gateway with listeners for `specific.example.com` and `*.example.com` sends every request for `specific.example.com` to the first, even when only the wildcard's routes would match the path.

**What that buys.** The effect of no fallback is that you can work out where a request goes from the listeners alone, without reading every route in the cluster. It also makes delegation safe. If Chihiro gives one listener for a host name to the shop team, no other listener's routes can pick up what the shop team's routes miss. The price is the surprise in the example above: the wildcard's routes look as if they should help, and they never will.

**Status.** The controller writes conditions back onto the Gateway and onto each listener, and counts the routes attached to each listener in `attachedRoutes`:

| Condition | `True` means |
|---|---|
| `Accepted` | the controller took the Gateway: its class is its own and the listeners are valid |
| `Programmed` | the configuration reached the data plane (Cilium's documentation: "programmed into Envoy") |
| `ResolvedRefs` (listener) | the certificate Secrets the listener names exist and may be used |

The data plane is the part that carries the traffic, here Envoy.

**Why "Programmed" and not "Ready".** Earlier releases had a Ready condition. The proposal that reworked status points out that Ready promises the data path works at the moment you read it, while most implementations can only say that it will soon. So the project introduced Programmed: the controller has everything it needs and has sent the configuration to the data plane ([GEP-1364](https://gateway-api.sigs.k8s.io/geps/gep-1364/)).

Read it like a posted letter. It is on its way and addressed correctly, but the condition is not a receipt from the other end, so test with a real request as well. Ready was not removed: the proposal made it an optional condition that means traffic can flow immediately.

<details class="deeper"><summary>Going deeper: how the conditions were cleaned up, and settings for one Gateway</summary>

- GEP-1364 says conditions had "grown organically". A GatewayClass was Accepted, a Gateway was Scheduled, and a listener was Detached, which you wanted to be false. The review settled on Accepted for all of them, so that true is the good answer throughout ([GEP-1364](https://gateway-api.sigs.k8s.io/geps/gep-1364/)).
- Accepted doesn't mean perfect. An object is accepted when enough of it is valid to generate some configuration, which is how a route can be accepted while one of its backends is refused ([GEP-1364](https://gateway-api.sigs.k8s.io/geps/gep-1364/)).
- A class can carry parameters for its Gateways, but a class covers the whole cluster. A person who manages one Gateway should be able to change it without cluster-wide rights and without affecting others of the same class, so the project added an infrastructure section to the Gateway itself ([GEP-1867](https://gateway-api.sigs.k8s.io/geps/gep-1867/)).

</details>

**In Cilium.** Cilium's operator watches the Gateway API objects, marks valid ones accepted and translates them into `CiliumEnvoyConfig` resources. The Cilium agent on each node feeds those to Envoy, built into the agent or run as a separate DaemonSet (one pod on every node), and Envoy carries the traffic.

For each Gateway, the operator creates a Service of type `LoadBalancer` named `cilium-gateway-<gateway name>`; the Gateway's address is that Service's address. Cilium's own load balancer IP address management (LB IPAM) can hand it out from a `CiliumLoadBalancerIPPool`, and a Gateway can ask for a fixed one in `spec.addresses`.

kube-proxy is the Kubernetes component that normally forwards traffic for a Service's address to its pods. Cilium requires its own replacement for it (`kubeProxyReplacement=true`) for its Gateway API support, and steers traffic for the Gateway's Service into Envoy with the kernel's transparent proxy facility.

**What that design buys.** Cilium's documentation names this as one of the biggest differences from other controllers: its Gateway support is part of the networking stack, where others usually run as a Deployment or DaemonSet behind a Service. Its eBPF (extended Berkeley Packet Filter) programs, small programs loaded into the kernel, catch traffic at the Service's port and pass it to Envoy on the same node, and Cilium's network policy can then apply to traffic entering and leaving that proxy ([Cilium: Gateway API support](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/)).

The consequence is a tight coupling: you can't have this Gateway without this network plugin.

```mermaid
flowchart LR
  GC["GatewayClass cilium<br/>(provider)"] --> GW["Gateway shared in infra<br/>listeners :80, :443 (operator)"]
  GW --> SVC["Service cilium-gateway-shared<br/>type LoadBalancer"]
  R1["HTTPRoute shop<br/>(app team, ns shop)"] -->|parentRefs| GW
  R2["HTTPRoute blog<br/>(app team, ns blog)"] -->|parentRefs| GW
  R1 -->|backendRefs| S1["Service web"]
  R2 -->|backendRefs| S2["Service blog"]
```

```show
title: Chihiro applies a Gateway, and Cilium answers
text: Step through what Cilium's operator and agent do with a new Gateway, and the status they write back.
simplifies: The operator's work is shown as one party, and the agent and its Envoy as another; the CiliumEnvoyConfig's content and the endpoint updates are left out. Names and the address are the gw-edge labs' plan; the conditions are those Cilium's troubleshooting page shows.
scene:
  type: ladder
  from: "Cilium 1.20 docs, Gateway API troubleshooting; names from this module's lab plan"
  parties: [{chihiro: "Chihiro, kubectl"}, {api: Kubernetes API}, {op: cilium-operator}, {agent: "agent + Envoy"}]
simulate:
  - caption: Chihiro applies Gateway shared in namespace infra, class cilium, with an HTTP listener on port 80 and the address 198.51.100.20 in spec.addresses.
    send: [{from: chihiro, to: api, label: "apply Gateway infra/shared"}]
  - caption: The operator handles class cilium, so it takes the Gateway, checks the listeners and writes Accepted=True.
    send: [{from: api, to: op, label: "watch: new Gateway"}, {from: op, to: api, label: "status Accepted=True"}]
  - caption: It creates Service cilium-gateway-shared, type LoadBalancer, and a CiliumEnvoyConfig translated from the Gateway and its routes. LB IPAM gives the Service the address the Gateway asked for.
    send: [{from: op, to: api, label: "Service cilium-gateway-shared"}]
    mark: {op: "LB IPAM: 198.51.100.20"}
  - caption: Each node's agent reads the CiliumEnvoyConfig and hands it to Envoy, which now serves port 80 for the Gateway's address.
    send: [{from: api, to: agent, label: "watch: CiliumEnvoyConfig"}]
    mark: {agent: "Envoy listens :80"}
  - caption: The operator writes Programmed=True and the address into the Gateway's status. kubectl get gateway now shows ADDRESS 198.51.100.20 and PROGRAMMED True.
    send: [{from: op, to: api, label: "status Programmed=True, address"}, {from: api, to: chihiro, label: "ADDRESS 198.51.100.20"}]
```

```quiz
question: "A Gateway has two HTTP listeners on port 80, one for shop.example and one for *.example. A request for shop.example/blog matches no route on the shop.example listener, but a route on the wildcard listener has a rule for /blog. What does the client get?"
choices:
  - text: "A 404 from the Gateway"
    correct: true
    why: "Each request matches exactly one listener, the most specific host name, and the Gateway never falls back to another listener when no route there matches."
  - text: "The blog page, through the wildcard listener"
    why: "That fallback is exactly what the specification forbids: traffic routed by one listener can't be handed to another."
  - text: "The Gateway is not accepted, because the two listeners overlap"
    why: "Two HTTP listeners on one port are distinct when their host names differ, and shop.example differs from *.example."
```

## Routes: HTTP, gRPC and TLS

**The plain idea.** A route is a tenant's own page in the rule book: which visitors it expects, and which office each goes to.

**Why several kinds of route.** An Ingress has one kind of rule, for HTTP. The Gateway API gives each protocol its own kind, so that each can match on what that protocol can show, and so that new protocols can be added over time without changing the ones in use ([Evolving Kubernetes networking](https://kubernetes.io/blog/2021/04/22/evolving-kubernetes-networking-with-the-gateway-api/)). A path means nothing to an encrypted stream, and a route kind for encrypted streams simply has no place to write one.

**Attaching.** Every route has `parentRefs`. Each entry names a Gateway (with `namespace` if the Gateway is in another one), and may narrow it to one listener with `sectionName`, the listener's name. A route attaches only to listeners that accept it.

**HTTPRoute.** For plain HTTP and for HTTPS that the Gateway decrypts. It holds `hostnames`, which must overlap the listener's host name, and a list of `rules`. Each rule has:

| Field | What it does |
|---|---|
| `matches` | conditions on the request: `path` (`Exact`, `PathPrefix`, or `RegularExpression`, whose behavior is implementation-specific), `headers`, `queryParams`, `method`. The fields inside one match must all hold; the rule matches if any one of its matches does. No matches means a prefix match on `/`, every request |
| `filters` | steps on the way: `RequestHeaderModifier`, `ResponseHeaderModifier`, `RequestRedirect` (scheme, host, port, path, status code), `URLRewrite`, `RequestMirror` (a copy to another backend, whose answers are ignored) |
| `backendRefs` | Services, each with a `port` and an optional `weight`; weights are relative and pick a backend per request |
| `timeouts` | a whole-request timeout and a backend-request timeout |

**Which rule wins.** Across every rule of every route on a listener, the specification orders the matches: an `Exact` path first, then the `PathPrefix` with the most characters, then a method match, then the most header matches, then the most query parameter matches. A remaining tie goes to the oldest route, then the route first in alphabetical order of namespace and name, then the first rule in the route. A request that no rule matches gets a 404.

**Why an order is needed.** Several teams can attach routes to one listener without talking to each other, so two rules will sometimes match the same request. The project's design guide asks for a few things when that happens: don't break what already works, drop as little traffic as possible, prefer the more specific match, and then prefer the oldest object ([API design guide](https://gateway-api.sigs.k8s.io/guides/api-design/)).

The order above is those principles applied to HTTP. The effect of "oldest wins" is that a newcomer can't take over a path that already serves users; the guide itself doesn't say which principle motivates it.

**GRPCRoute.** For gRPC Remote Procedure Calls (gRPC) over HTTP/2. It matches on gRPC's own terms, a `service` and a `method` (such as `com.example.User` and `Login`), plus headers. A Gateway that supports it must speak HTTP/2 without first upgrading from HTTP/1.

**Why gRPC has its own kind.** An HTTPRoute can carry gRPC, since gRPC runs over HTTP/2. But you would have to write each service and method as a path, which the proposal calls an implementation detail of gRPC. It also worried that leaving gRPC to each vendor's custom resources would fragment the ecosystem ([GEP-1016](https://gateway-api.sigs.k8s.io/geps/gep-1016/)).

It set a test for any later kind of the same sort: users lose important features without it, their experience is worse without it, and the protocol has many users in the Kubernetes community.

**TLSRoute.** For TLS connections, chosen by SNI, without reading what is inside. On a `TLS` listener in `Passthrough` mode, the Gateway forwards the still-encrypted stream to the backend, which presents its own certificate; in `Terminate` mode the Gateway decrypts it first. TLSRoute moved to the Standard channel, the stable set of definitions (the fold below explains the channels), in Gateway API v1.5 (February 2026). Cilium 1.20 supports Passthrough; its v1.20 conformance report lists Terminate mode for TLSRoute as unsupported.

**Why TLSRoute exists.** Not everything encrypted is a website. The proposal's examples are Kafka and Postgres servers that speak TLS but not HTTP, and backends that must check the client's certificate themselves. Without SNI routing, each would need its own port or its own LoadBalancer Service; with it, one address and one port can serve many of them ([GEP-2643](https://gateway-api.sigs.k8s.io/geps/gep-2643/)). The effect is that the Gateway holds no key for this traffic, so it can neither read nor change it.

| Route | What it can tell apart on one listener | TLS at the listener |
|---|---|---|
| HTTPRoute | anything in the HTTP request: host, path, headers, query, method | terminated only |
| GRPCRoute | host, gRPC service and method, headers | terminated only |
| TLSRoute | SNI | passthrough or terminated |
| TCPRoute, UDPRoute | nothing: one route per listener | TCP: passthrough or terminated; UDP: none |

TCPRoute and UDPRoute reached the Standard channel in v1.6 (June 2026). Cilium treats them as optional: it turns them off if their CRDs aren't installed.

<details class="deeper"><summary>Going deeper: release channels and versions</summary>

- The Gateway API ships two **channels**. Standard holds the stable resources and fields, with no breaking changes; Experimental adds resources and fields still being tried.
- New experimental kinds have had an API group of their own since v1.3, `gateway.networking.x-k8s.io`, with an `X` in front of their names; TCPRoute and UDPRoute, promoted in v1.6, were the last to graduate under the older scheme ([Gateway API v1.6](https://kubernetes.io/blog/2026/08/03/gateway-api-v1-6-release/)). An experimental kind and its later standard form can therefore never be mistaken for each other, but moving to the standard one means creating the object again.
- The project is phasing out beta versions. In practice, it says, an API has two levels of stability, and a level in between only delays feedback ([Versioning](https://gateway-api.sigs.k8s.io/docs/concepts/versioning/)). A feature has to earn the Standard channel: among other things it needs several conformant implementations and at least six months as an experiment.
- GatewayClass, Gateway and HTTPRoute have been in Standard since v0.5.0, GRPCRoute since v1.1.0; it became generally available in v1.1, announced in May 2024 ([Gateway API v1.1](https://kubernetes.io/blog/2024/05/09/gateway-api-v1-1/)). ReferenceGrant shipped as `v1beta1` from v0.6.0; v1.5 bumped it to `v1`, and the v1.5 release post says it is now officially in the Standard channel under the GA API contract (no breaking changes). TLSRoute is `v1` in the Standard channel since v1.5.0.
- Cilium 1.20's upgrade notes make Gateway API v1.6.1 Cilium's own minimum. The reason they give is Cilium's TLSRoute support, which they describe as upgraded from `v1alpha2` to `v1` support in Gateway API v1.6.1; TLSRoute itself had reached `v1` in v1.5. Cilium's documentation installs the CRDs of v1.6.3.
- The warning that goes with it: the v1.6 Standard TLSRoute CRD has no `v1alpha2` version, so a cluster that already stored `v1alpha2` TLSRoutes must install the Experimental TLSRoute CRD (and back the routes up first), or the API server can no longer read them from etcd, the cluster's database.

</details>

```show
title: Three requests, one listener, the most specific rule wins
text: Step through three requests for shop.example meeting the rules of HTTPRoute shop on the shared Gateway.
simplifies: One listener and one route; Envoy's own connection handling and the pods behind each Service are left out. The rules are this module's lab plan, and the order of preference is the specification's.
stage:
  nodes:
    client: {at: [40, 140], kind: host, label: client}
    gw: {at: [300, 140], kind: gateway, label: "Gateway shared :80"}
    web: {at: [620, 30], kind: server, label: "Service web"}
    canary: {at: [620, 140], kind: server, label: "Service web-canary"}
    api: {at: [620, 250], kind: server, label: "Service api"}
  links: [client-gw, gw-web, gw-canary, gw-api]
tables:
  HTTPRoute shop rules:
    columns: [rule, match, backend]
    rows:
      - ["1", "PathPrefix /", web]
      - ["2", "PathPrefix /, header x-canary: yes", web-canary]
      - ["3", "PathPrefix /api", api]
simulate:
  - caption: GET /api/items. Rules 1, 2 and 3 all have prefixes, but the request has no x-canary header, so rule 2 fails. Of rules 1 and 3, /api is the longer prefix, so rule 3 wins.
    send: [{from: client, to: gw, label: "GET /api/items"}, {from: gw, to: api, label: "rule 3"}]
    ports: {gw:api: {text: "longest prefix", tone: ok}}
  - caption: GET /cart with x-canary set to yes. Rules 1 and 2 both match, with the same prefix of one character. Rule 2 has one header match and rule 1 none, so rule 2 wins.
    send: [{from: client, to: gw, label: "GET /cart, x-canary: yes"}, {from: gw, to: canary, label: "rule 2"}]
    ports: {gw:api: null, gw:canary: {text: "+1 header", tone: ok}}
  - caption: GET /cart without the header. Only rule 1 matches, so the request goes to Service web.
    send: [{from: client, to: gw, label: "GET /cart"}, {from: gw, to: web, label: "rule 1"}]
    ports: {gw:canary: null, gw:web: {text: "only match", tone: ok}}
```

```quiz
question: "An HTTPRoute has rule A, PathPrefix /shop, and rule B, Exact /shop/cart with method POST. Which rule takes a POST to /shop/cart, and which takes a GET to /shop/cart?"
choices:
  - text: "B takes the POST; A takes the GET"
    correct: true
    why: "An Exact path beats any prefix, but B also requires POST, so a GET fails B's match and falls to A's prefix."
  - text: "A takes both, because it was written first"
    why: "List order only breaks ties; an Exact path match outranks a prefix match before order is considered."
  - text: "B takes both, because Exact always wins"
    why: "A rule wins only if all of its match conditions hold, and the GET fails B's method condition."
```

## Crossing namespaces: allowedRoutes and ReferenceGrant

**The plain idea.** Crossing a namespace boundary needs a handshake: the side being reached has to agree. The Gateway API has two of them, one for routes attaching to a Gateway and one for everything else.

**Where the need came from.** In July 2021 the Kubernetes project published CVE-2021-25740 (Common Vulnerabilities and Exposures, the public list of security flaws). Somebody with rights in only one namespace could make a shared load balancer or Ingress controller send traffic to backends in another.

Network policy didn't help if it already trusted the proxy, and the advisory calls the problem a design flaw that can't be fully mitigated without changes users would notice ([Kubernetes issue 103675](https://github.com/kubernetes/kubernetes/issues/103675)). The ReferenceGrant proposal cites this CVE as an example of the risks in cross-namespace references.

**Handshake 1: a listener's `allowedRoutes`.** A route in namespace `shop` can name a Gateway in `infra`, but it attaches only if the listener allows it. `allowedRoutes.namespaces.from` takes `Same` (the default: only the Gateway's own namespace), `All`, or `Selector`, with a label selector on namespaces. `allowedRoutes.kinds` can limit which kinds of route may attach.

The security model advises selecting on the label `kubernetes.io/metadata.name`, which Kubernetes sets to each namespace's name: with any other label, whoever may label namespaces decides which namespaces the Gateway serves. A route the listener refuses gets `Accepted=False` with the reason `NotAllowedByListeners`.

**Handshake 2: a ReferenceGrant.** A route in `shop` whose `backendRefs` names a Service in `payments`, or a Gateway in `infra` whose listener names a certificate Secret in `certs`, needs the owner of the target namespace to allow it. The owner creates a **ReferenceGrant** in the target namespace with two lists: `from` (the group, kind and namespace the reference may come from) and `to` (the group and kind that may be referenced there). Without a grant the reference is invalid, and the route reports `ResolvedRefs=False` with the reason `RefNotPermitted`.

**Why a separate object.** The simpler idea was an annotation on the target Service saying "accept traffic from this namespace". The proposal turned it down: annotations leave no room for separate permissions, and there was no way to add such a field to every kind of backend. A resource of its own can have its own RBAC rules, so an administrator can decide who may open a namespace, and one grant can cover many Services ([GEP-709](https://gateway-api.sigs.k8s.io/geps/gep-709/)).

The consequence is an extra object to keep track of, and to remove when the need ends.

**What happens when a grant goes away.** The specification requires an implementation to work out again which references are valid whenever a grant changes or is deleted ([ReferenceGrant](https://gateway-api.sigs.k8s.io/reference/api-types/referencegrant/)). So a grant is a standing permission, not a one-time approval: the team that gave it can take it back without touching the other team's route.

| ReferenceGrant design choice | Why, as the project gives it |
|---|---|
| no resource names in `from` | whoever can write that kind in that namespace can rename objects to match anyway |
| one namespace per `from` entry, no selector | a selector would encourage too-broad grants |
| grants only add | they can never conflict |
| status never reveals the target | without a grant, status must not hint whether the referenced object exists |

The project explains the need for the grant with the same CVE-2021-25740, Kubernetes issue 103675: without a check like this, a user can make a shared proxy reach into a namespace the user has no rights in (a "confused deputy").

**Host names are first come, first served.** Two routes from different namespaces may claim the same host name; controllers usually let the older one win. So if any namespace may attach, a team that adds another team's host name to its older route takes that traffic. The security model's advice: give each host name its own listener, and allow only the owning namespace on it.

```show
title: Two handshakes for the shop team's route
text: Step through route shop attaching to the shared Gateway in infra, then reaching a Service in the payments namespace.
simplifies: The Cilium operator stands for the controller, and the route's conditions are shown in short; the blog team's route and every Service's pods are left out. Namespaces and names are this module's lab plan; reasons are the specification's.
scene:
  type: ladder
  from: "Gateway API v1.6.3 spec (route condition reasons); names from this module's lab plan"
  parties: [{shop: "shop team"}, {blog: "blog team"}, {ctrl: cilium-operator}, {pay: "payments team"}]
simulate:
  - caption: Gateway shared's listener allows routes from namespaces whose kubernetes.io/metadata.name is shop. The shop team's route names infra/shared in its parentRefs.
    send: [{from: shop, to: ctrl, label: "HTTPRoute shop, parent infra/shared"}]
  - caption: The listener allows namespace shop, so the controller attaches the route.
    send: [{from: ctrl, to: shop, label: "Accepted=True"}]
    mark: {shop: attached}
  - caption: The blog team tries the same Gateway. Its namespace is not in the listener's selector, so the route is refused.
    send: [{from: blog, to: ctrl, label: "HTTPRoute blog, parent infra/shared"}, {from: ctrl, to: blog, label: "Accepted=False NotAllowedByListeners"}]
    mark: {blog: {text: not attached, tone: bad}}
  - caption: The shop route sends /pay to Service checkout in namespace payments. No ReferenceGrant there allows it, so the reference is invalid.
    send: [{from: ctrl, to: shop, label: "ResolvedRefs=False RefNotPermitted"}]
    mark: {shop: {text: "/pay unresolved", tone: warn}}
  - caption: The payments team creates a ReferenceGrant in payments, from HTTPRoutes in namespace shop to Services. The controller rechecks and the reference resolves; /pay now reaches checkout.
    send: [{from: pay, to: ctrl, label: "ReferenceGrant from shop"}, {from: ctrl, to: shop, label: "ResolvedRefs=True"}]
    mark: {shop: {text: "/pay resolved", tone: ok}, pay: "grant in payments"}
```

```quiz
question: "The shop team's HTTPRoute sends /pay to Service checkout in namespace payments, and shows ResolvedRefs=False with RefNotPermitted. Where must the fix go?"
choices:
  - text: "A ReferenceGrant in payments, from HTTPRoutes in shop to Services"
    correct: true
    why: "The owner of the namespace being reached grants the reference, in that namespace; the route itself can't grant its own access."
  - text: "A ReferenceGrant in shop, naming payments"
    why: "A grant only allows references to objects in its own namespace, so one in shop can't open payments."
  - text: "The Gateway's allowedRoutes, adding payments"
    why: "allowedRoutes controls which routes may attach to the listener; the route is already attached, and backend references are a separate handshake."
```

## What v1.4 and v1.5 added, and what Cilium 1.20 does with it

**The plain idea.** A rule book that many buildings share grows slowly: a new rule is tried out first, and joins the standard edition once enough security companies can follow it. Each company then says, in writing, which of the new rules it follows.

**What is new.** Gateway API v1.4 (October 2025) moved **BackendTLSPolicy** to the Standard channel, and v1.5 (February 2026) moved six more features there. HTTPRoute retries were still Experimental in v1.6.3, the release this module installs; v1.7.0 (October 2026) moved them to Standard ([v1.7 changelog](https://github.com/kubernetes-sigs/gateway-api/blob/main/CHANGELOG/1.7-CHANGELOG.md)):

| Feature | Channel | What it does | Where you write it |
|---|---|---|---|
| BackendTLSPolicy | Standard since v1.4 | the Gateway opens TLS to the backend, checks the backend's certificate against a CA (certificate authority) and a host name, and sends that host name as SNI | a `BackendTLSPolicy` whose `targetRefs` names the Service |
| client certificate validation | Standard since v1.5 | frontend mutual TLS (mTLS): the Gateway accepts a client only if its certificate checks out against a trusted CA bundle | `spec.tls.frontend` on the Gateway |
| HTTPRoute `CORS` filter | Standard since v1.5 | answers a browser's Cross-Origin Resource Sharing checks: which other origins may call this site | a `CORS` filter in an HTTPRoute rule |
| ListenerSet | Standard since v1.5 | listeners defined in other namespaces and merged into one Gateway, which can then have more than 64 | a `ListenerSet` whose `parentRef` names the Gateway |
| certificate selection for TLS origination | Standard since v1.5 | the certificate the Gateway itself shows when a backend asks for one (mTLS towards the backend) | `spec.tls.backend.clientCertificateRef` on the Gateway |
| HTTPRoute retries | Experimental in v1.6, Standard since v1.7 | retry a backend request on given status codes, a number of times, with a backoff | the `retry` field of an HTTPRoute rule |

The other two v1.5 promotions, TLSRoute and ReferenceGrant at `v1`, are earlier in this lesson, as are HTTPRoute timeouts, which have been in Standard since v1.2.0.

**Re-encrypting to a backend.** A Gateway that terminates HTTPS normally opens plain HTTP to the pod. BackendTLSPolicy makes that second connection TLS too. The release post's example, with the CA bundle in a ConfigMap (a Kubernetes object that holds plain configuration data):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: BackendTLSPolicy
metadata:
  name: tls-upstream-auth
spec:
  targetRefs:
  - {group: "", kind: Service, name: auth, sectionName: https}
  validation:
    caCertificateRefs:
    - {group: "", kind: ConfigMap, name: auth-cert}
    subjectAltNames:
    - {type: Hostname, hostname: auth.example.com}
```

| Field | Meaning |
|---|---|
| `targetRefs` | the Service, and with `sectionName` the named port, the policy applies to |
| `caCertificateRefs` | up to 8 PEM bundles to trust; or `wellKnownCACertificates: System` for the implementation's own set |
| `hostname` | sent as SNI, and checked against the backend's certificate unless `subjectAltNames` is given |
| `subjectAltNames` | names to check instead of `hostname`; Cilium 1.20 doesn't support this check (below) |

**Why it is so narrow.** BackendTLSPolicy answers a single question: how does the Gateway connect to a pod that has its own certificate? It targets the Service, not the route, so every route to that Service shares one policy, and it must be in the Service's namespace so that trust isn't shared across namespaces ([GEP-1897](https://gateway-api.sigs.k8s.io/geps/gep-1897/)).

<details class="deeper"><summary>Going deeper: why BackendTLSPolicy took so long</summary>

The proposal that succeeded traces the topic back to an issue from January 2020, and counts more than three years of attempts. Its authors say plainly that earlier tries failed, partly because they aimed at a general description of everything TLS can do ([GEP-1897](https://gateway-api.sigs.k8s.io/geps/gep-1897/)).

</details>

**Why ListenerSet was added.** The Gateway was the only place to attach a listener with a certificate, so on a busy cluster everyone queued to edit one object. The proposal's example is Knative, a serverless platform that can create on the order of a thousand Services, each with its own certificate, against a limit of 64 listeners.

It also reports a common complaint from people arriving from Ingress: application teams could no longer manage their own certificates ([GEP-1713](https://gateway-api.sigs.k8s.io/geps/gep-1713/)). A ListenerSet gives them that back, and the Gateway's owner still has to allow it.

**Why client certificates belong to the Gateway.** You might expect that setting on a listener. It is on the Gateway, by port, because a browser may reuse one open connection for several host names. A client could then connect through a listener that asks for no certificate, and send its next request to a host whose listener does ([GEP-91](https://gateway-api.sigs.k8s.io/geps/gep-91/)). A check made once per connection has to be configured where the connection is, and that is the port.

<details class="deeper"><summary>Going deeper: the other new fields, in YAML</summary>

All from the v1.5 release post, trimmed. A `CORS` filter that lets pages from `https://app.example` call the route (other options: `allowCredentials`, `allowMethods`, `allowHeaders`, `exposeHeaders`, `maxAge`):

```yaml
filters:
- type: CORS
  cors:
    allowOrigins: [https://app.example]
```

Client certificate validation for every HTTPS listener of a Gateway. `mode` is `AllowValidOnly` by default; `AllowInsecureFallback` lets clients in without a valid certificate and leaves the decision to the backend:

```yaml
spec:
  tls:
    frontend:
      default:
        validation:
          caCertificateRefs: [{group: "", kind: ConfigMap, name: foo-example-com-ca-cert}]
```

A ListenerSet from team-a, adding an HTTPS listener to Gateway `infra/example-gateway`; in the post's example the Gateway allows it with `spec.allowedListeners.namespaces.from: All`:

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: ListenerSet
metadata: {name: team-a-listeners, namespace: team-a}
spec:
  parentRef: {name: example-gateway, namespace: infra}
  listeners:
  - name: https-a
    protocol: HTTPS
    port: 443
    hostname: a.example.com
    tls: {certificateRefs: [{name: a-cert}]}
```

The certificate a Gateway presents to every backend that asks for one:

```yaml
spec:
  tls:
    backend:
      clientCertificateRef: {group: "", kind: Secret, name: foo-example-cert}
```

A retry from GEP-1731 (Gateway Enhancement Proposal), valid in v1.6 only with the Experimental CRDs: up to two more attempts on a 5xx answer, 100 ms apart at first:

```yaml
rules:
- backendRefs: [{name: some-service, port: 8080}]
  retry:
    codes: [500, 502, 503, 504]
    attempts: 2
    backoff: 100ms
```

</details>

**What Cilium 1.20 does.** Implementations submit **conformance reports** to the Gateway API repository: the project's test suite, run against the implementation, with the **Extended** features it claims, those that are portable but not supported everywhere. Cilium v1.20.0's reports against Gateway API v1.6.1 are the source for this table:

| Feature | Standard CRDs | Experimental CRDs |
|---|---|---|
| BackendTLSPolicy | supported | supported |
| BackendTLSPolicy `subjectAltNames` check | not supported | not supported |
| request and backend timeouts | supported | supported |
| `CORS` filter | supported | supported |
| request mirroring, to several backends or a percentage of requests | supported | supported |
| ListenerSet | supported | supported |
| 303, 307 and 308 redirects | supported | supported |
| client certificate validation (frontend mTLS) | not supported | not supported |
| Gateway client certificate to backends | not supported | not supported |
| retries | not in these CRDs | supported |

Cilium's own Gateway API page lists BackendTLSPolicy and ListenerSet among its resources; ListenerSet's CRD is optional, and Cilium turns the feature off without it. This module installs the Standard CRDs, so no lab uses retries. `gw-edge-matching` sets request and backend timeouts, and `gw-edge-tls` rotates a certificate and re-encrypts to a backend with a BackendTLSPolicy.

```show
title: Reading Cilium's conformance report
text: Step through the Extended HTTP features of Cilium v1.20.0's reports, and what each answer means for a design.
simplifies: Seven of the report's features, grouped; the Core tests, which Cilium passes, and the GRPCRoute, TLSRoute and mesh profiles are left out.
scene:
  type: table
  from: "Gateway API conformance reports v1.6, Cilium v1.20.0, standard and experimental"
tables:
  Cilium 1.20:
    columns: [feature, Standard CRDs, Experimental CRDs]
    rows:
      - [timeouts, "?", "?"]
      - [BackendTLSPolicy, "?", "?"]
      - [CORS filter, "?", "?"]
      - [ListenerSet, "?", "?"]
      - [frontend mTLS, "?", "?"]
      - [backend client cert, "?", "?"]
      - [retries, "?", "?"]
simulate:
  - caption: Request and backend timeouts pass in both reports. gw-edge-matching uses them.
    tables: {Cilium 1.20: {set: [[timeouts, supported, supported]]}}
    mark: {Cilium 1.20: {timeouts: ok}}
  - caption: BackendTLSPolicy passes, so Envoy can re-encrypt to a pod and check its certificate against a CA and a host name. The separate subjectAltNames check is listed as unsupported.
    tables: {Cilium 1.20: {set: [[BackendTLSPolicy, supported, supported]]}}
    mark: {Cilium 1.20: {BackendTLSPolicy: ok}}
  - caption: Two of the v1.5 promotions, the CORS filter and ListenerSet, pass in both reports.
    tables: {Cilium 1.20: {set: [[CORS filter, supported, supported], [ListenerSet, supported, supported]]}}
    mark: {Cilium 1.20: {CORS filter: ok, ListenerSet: ok}}
  - caption: Client certificate validation and the Gateway's own client certificate to backends are unsupported in both. A design that needs mutual TLS at the Gateway needs another implementation, or another place for it.
    tables: {Cilium 1.20: {set: [[frontend mTLS, not supported, not supported], [backend client cert, not supported, not supported]]}}
    mark: {Cilium 1.20: {frontend mTLS: bad, backend client cert: bad}}
  - caption: Retries are unsupported with the Standard CRDs of v1.6.3, where the field doesn't exist, and supported with the Experimental ones. In the end, the report tells you what works before you build, not after.
    tables: {Cilium 1.20: {set: [[retries, no field in v1.6.3, supported]]}}
    mark: {Cilium 1.20: {retries: warn}}
```

```quiz
question: "A security team wants every client of the shared Gateway to present a certificate from the company's CA. The cluster runs Cilium 1.20. What does its conformance report tell you?"
choices:
  - text: "Client certificate validation is listed as unsupported, so Cilium's Gateway can't enforce it; plan another implementation or another place for it"
    correct: true
    why: "The feature reached Standard in v1.5, but each implementation chooses which Extended features it supports, and Cilium v1.20.0's reports list it as unsupported."
  - text: "It works, because every Standard feature is supported by every implementation"
    why: "Standard means stable, not universal: client certificate validation is an Extended feature, portable but not supported everywhere, and the report says which side Cilium is on."
  - text: "It works once the Experimental CRDs are installed"
    why: "The Experimental report lists it as unsupported too; the channel changes which fields exist, not what Cilium implements."
```

```quiz
question: "A team wants failed requests to its backend retried by the Gateway. This module's cluster runs Cilium 1.20 with the Standard CRDs. What do the conformance reports tell you?"
choices:
  - text: "Retries pass only in the Experimental report: in v1.6.3, the release installed here, the retry field is Experimental, so it needs the Experimental CRDs"
    correct: true
    why: "The Standard report lists retries as unsupported and the Experimental one as supported, because in v1.6.3 the field exists only in the Experimental CRDs; v1.7.0 moved it to Standard."
  - text: "Retries work with any CRDs, since Cilium's Experimental report lists them as supported"
    why: "That report was run with the Experimental CRDs installed; in v1.6.3 the Standard HTTPRoute has no retry field for Cilium to read."
  - text: "Cilium can't retry at all"
    why: "Its Experimental report lists retries on status codes, connection errors and backend timeouts as supported."
```

### Certificates and their lifetime

**The plain idea.** A door badge has an expiry date printed on it. The guard doesn't need a new rule book when a badge is renewed; he just looks at the new badge.

**The certificate lives in a Secret.** A listener's `tls.certificateRefs` names a Kubernetes Secret of type `kubernetes.io/tls` (the specification's Core support), not the certificate itself. So rotating a certificate means replacing the Secret's data, its `tls.crt` and `tls.key`, under the same name: the Gateway doesn't change at all. Cilium's operator copies every Secret a Gateway references into a namespace of its own, and keeps that copy in step with the original. The `gw-edge-tls` lab shows Envoy serving the new certificate without a restart.

**Why a reference and not a copy.** The security model says that in most cases all resources should be readable by most roles, so a Gateway that only names a Secret keeps the key out of what everyone reads ([Security model](https://gateway-api.sigs.k8s.io/docs/concepts/security/)). A side effect is that the Secret can be replaced without editing the Gateway.

**cert-manager does it for you.** cert-manager, a certificate controller for Kubernetes, reads Gateways too, once its Gateway API support is enabled.

Annotate a Gateway with `cert-manager.io/issuer` (an Issuer in the Gateway's namespace) or `cert-manager.io/cluster-issuer` (a ClusterIssuer), and cert-manager creates one Certificate per Secret name in the listeners' `certificateRefs`, with the listener's `hostname` as its name. It skips a listener without a host name, in `Passthrough` mode, or naming a Secret in another namespace.

By default it renews two-thirds of the way through the certificate's lifetime, and a Certificate lasts 90 days unless it says otherwise.

```show
title: A listener's certificate renews itself
text: Step through cert-manager issuing the certificate for listener shop-https, then renewing it, while the Gateway stays the same.
simplifies: Illustrative. The gw-edge labs use the lab's own certificate authority and no cert-manager; the issuer is shown as part of cert-manager, and the 90 days are cert-manager's default duration. Listener, Secret and Gateway names are this module's lab plan.
scene:
  type: ladder
  from: "cert-manager docs, Gateway and Certificate; Cilium v1.20.6 secretsync; this module's lab plan"
  parties: [{cm: cert-manager}, {api: Kubernetes API}, {op: cilium-operator}, {envoy: "agent + Envoy"}]
simulate:
  - caption: "Gateway infra/shared carries the annotation cert-manager.io/cluster-issuer. Its listener shop-https has hostname shop.example and certificateRefs shop-cert."
    send: [{from: api, to: cm, label: "watch: Gateway infra/shared"}]
  - caption: cert-manager creates Certificate shop-cert for shop.example, gets it signed, and writes the result into Secret infra/shop-cert.
    send: [{from: cm, to: api, label: "Secret infra/shop-cert, 90 days"}]
    mark: {cm: "issued, day 0"}
  - caption: Cilium's operator copies the Secret into its own namespace, and Envoy serves shop.example with it.
    send: [{from: api, to: op, label: "watch: Secret shop-cert"}, {from: op, to: envoy, label: "synced copy"}]
    mark: {envoy: "serves cert 1"}
  - caption: Two-thirds through the 90 days, at day 60, cert-manager renews. It writes the new certificate and key into the same Secret, shop-cert.
    send: [{from: cm, to: api, label: "Secret shop-cert, new data"}]
    mark: {cm: {text: "renewed, day 60", tone: ok}}
  - caption: The operator syncs the changed Secret, and Envoy serves the new certificate. In the end nobody edited the Gateway, and the old certificate had a month left when it was replaced.
    send: [{from: api, to: op, label: "watch: Secret changed"}, {from: op, to: envoy, label: "synced copy"}]
    mark: {envoy: {text: "serves cert 2", tone: ok}}
```

```quiz
question: "The certificate on listener shop-https expires next week. The team replaces the data of Secret infra/shop-cert with a new certificate and key. What else must change?"
choices:
  - text: "Nothing: the listener names the Secret, so the implementation picks up the new data"
    correct: true
    why: "certificateRefs points at the Secret by name; new data under the same name is a rotation, and the Gateway object stays as it was."
  - text: "The Gateway's listener must name a new Secret"
    why: "Only if you choose a new name; replacing the data under the same name is enough."
  - text: "Every HTTPRoute on that listener must be re-applied"
    why: "Routes don't hold certificates; the certificate belongs to the listener, through its Secret."
```

### Rate limiting: not in the Gateway API

**The plain idea.** A door guard who lets in only so many visitors a minute follows a house rule of that building, not a rule in the shared book.

**Where it lives instead.** The Gateway API defines no rate limit field, so each implementation offers its own. Three examples, each from the implementation's own documentation:

| Implementation | Where you write it | How it counts |
|---|---|---|
| Envoy, the proxy | the local rate limit filter, `envoy.filters.http.local_ratelimit` | a token bucket per Envoy process; when it is empty, a 429 answer |
| Envoy Gateway | a `BackendTrafficPolicy` attached to a Gateway, HTTPRoute or GRPCRoute, with `rateLimit.local` rules of `requests` per `unit` | local limits per Envoy instance, or global limits across all of them; 429 Too Many Requests |
| Traefik | a `RateLimit` middleware, with `average`, `period` and `burst` | a token bucket refilled at `average` per `period`, holding `burst` |

A token bucket holds a set number of tokens and refills at a set rate. Each request takes one token, and a request that finds the bucket empty is refused.

Cilium's Gateway API page lists no rate limit feature. Cilium does let a cluster administrator add Envoy configuration with `CiliumEnvoyConfig` resources, which its documentation warns get only minimal validation and can conflict with the configuration Cilium generates for Gateways.

```show
title: A token bucket at the Gateway
text: Step through four requests meeting a local rate limit at the Gateway's Envoy, a bucket of two tokens.
simplifies: Illustrative. Two tokens and one refill stand for whatever limit an implementation is given; the gw-edge labs set no rate limit, since the Gateway API has none and Cilium's Gateway page lists none.
stage:
  nodes:
    client: {at: [40, 120], kind: host, label: client}
    gw: {at: [320, 120], kind: gateway, label: "Envoy, rate limited"}
    web: {at: [620, 120], kind: server, label: "Service web"}
  links: [client-gw, gw-web]
start:
  ports: {gw:client: {text: "2 tokens", tone: ok}}
simulate:
  - caption: Request 1 takes a token and goes on to web.
    send: [{path: [client, gw, web], label: "GET / (1)"}]
    ports: {gw:client: {text: "1 token", tone: ok}}
  - caption: Request 2 takes the last token and goes on too.
    send: [{path: [client, gw, web], label: "GET / (2)"}]
    ports: {gw:client: {text: "0 tokens", tone: warn}}
  - caption: Request 3 finds the bucket empty. Envoy answers 429 itself, and web never sees it.
    send: [{from: client, to: gw, label: "GET / (3)", color: "#c92a2a", drop: "429, no token"}]
    ports: {gw:client: {text: "0 tokens", tone: bad}}
  - caption: The bucket refills one token. Request 4 takes it and reaches web; in the end request 3 was refused, not queued, and web got no more than the limit allows.
    send: [{path: [client, gw, web], label: "GET / (4)"}]
    ports: {gw:client: {text: "refilled, used", tone: ok}}
```

```quiz
question: "A team wants its route limited to a set number of requests per second. What do they write on a Gateway API cluster?"
choices:
  - text: "The implementation's own extension, such as Envoy Gateway's BackendTrafficPolicy or Traefik's RateLimit middleware, since the Gateway API has no rate limit field"
    correct: true
    why: "Rate limiting isn't part of the Gateway API, so every implementation offers its own resource for it, and it doesn't carry over between implementations."
  - text: "A rateLimit field in the HTTPRoute rule"
    why: "Neither the Standard nor the Experimental CRDs of v1.6.3 define a rate limit field."
  - text: "An annotation on the HTTPRoute, as on the Ingress"
    why: "The Gateway API puts features in fields, and an implementation adds its own through resources such as policies or filters, not annotations on routes."
```

## Ingress NGINX: why it was retired

**What it was.** Ingress NGINX, the controller in the GitHub repository `kubernetes/ingress-nginx`, was built early in Kubernetes' history as an example implementation of the Ingress API, and became one of the most popular, flexible and independent of any cloud. It is not NGINX Ingress, a separate controller by F5; both use NGINX, but they are otherwise unrelated.

**Why.** The announcement gives two reasons. Its flexibility had turned into risk: options once seen as helpful, such as the "snippets" annotations that let an Ingress add any NGINX configuration directive, came to be seen as serious security flaws. And for years only one or two people developed it, in their own time. In 2024 the maintainers announced a plan to wind it down and build a replacement, InGate, with the Gateway API community; InGate never matured and is being retired too.

**The lesson in it.** The announcement puts it in one sentence: "Yesterday's flexibility has become today's insurmountable technical debt" ([Ingress NGINX retirement](https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/)).

The later joint statement goes further. Even with more people, the two committees no longer thought it reasonable to maintain, because some of the fundamental design decisions made security flaws worse ([joint statement](https://kubernetes.io/blog/2026/01/29/ingress-nginx-statement/)).

This is the annotation problem from the start of this lesson, seen from the other end. A field that accepts any proxy configuration has no limits to check, so the controller must defend against everything the proxy can do.

<details class="deeper"><summary>Going deeper: the vulnerabilities of March 2025</summary>

- On March 24, 2025 the maintainers released fixes for five vulnerabilities, in versions 1.12.1 and 1.11.5. The most serious, CVE-2025-1974, was rated 9.8 of 10. Together with the others it gave anything on the pod network a good chance of taking over the cluster, without credentials ([Kubernetes blog, March 2025](https://kubernetes.io/blog/2025/03/24/ingress-nginx-cve-2025-1974/)).
- The design matters here. By default the controller could read every Secret in the cluster, so a flaw in the controller exposed far more than one team's site.
- Nir Ohfeld, Sagi Tzadik, Ronen Shustin and Hillai Ben-Sasson of Wiz reported the flaws; Marco Ebert and James Strong, the maintainers, worked on the fixes with the Security Response Committee. The post put the controller in more than 40 percent of clusters.
- The retirement announcement doesn't name this incident as a reason. For anyone still running the controller, the point is practical: after March 2026, the next flaw of this kind gets no fix.

</details>

**The dates.** Verified in the Kubernetes blog posts and the repository:

| Date | What happened |
|---|---|
| 11 Nov 2025 | SIG Network and the Security Response Committee (SRC) announce the retirement: best-effort maintenance until March 2026, then no releases, no bug fixes and no fixes for security vulnerabilities; the repositories become read-only |
| 29 Jan 2026 | the Kubernetes Steering Committee and the SRC issue a joint statement: about half of cloud native environments rely on it (internal Datadog research), none of the alternatives is a drop-in replacement, and staying on it after retirement leaves users "vulnerable to attack" |
| 27 Feb 2026 | Gateway API v1.5 released, moving six features to Standard: ListenerSet, TLSRoute, the HTTPRoute `CORS` filter, client certificate validation, certificate selection for TLS origination, and ReferenceGrant, now at `v1` |
| 20 Mar 2026 | ingress2gateway 1.0 released, with support for more than 30 Ingress NGINX annotations |
| March 2026 | maintenance stops, as announced; the GitHub repository has since been archived, read-only |

**What it means for a running cluster.** Existing deployments keep working, and the Helm charts and container images stay available. That is the trap the joint statement warns of: nothing breaks, so a team that doesn't check may not know it is affected until it is attacked. Both posts give the same check, run with cluster administrator rights:

```bash
kubectl get pods --all-namespaces --selector app.kubernetes.io/name=ingress-nginx
```

| Part | Meaning |
|---|---|
| `get pods` | list pods |
| `--all-namespaces` | in every namespace, wherever the controller was installed |
| `--selector app.kubernetes.io/name=ingress-nginx` | only pods with this label, the one both posts give for Ingress NGINX's pods |

Any pod listed means the cluster runs it. "In most cases", the posts say: an install that changed the labels won't show.

```show
title: From announcement to archive
text: Step through the retirement of Ingress NGINX, from the first announcement to the read-only repository.
simplifies: Only the dated public events; the earlier calls for maintainers and the InGate plan are left out.
scene:
  type: table
  from: "Kubernetes blog, 2025-11-11, 2026-01-29, 2026-03-20; Gateway API v1.5 notes; GitHub"
tables:
  Ingress NGINX:
    columns: [date, event, status]
    rows: []
simulate:
  - caption: November 2025. SIG Network and the Security Response Committee announce the retirement, with best-effort maintenance until March 2026.
    tables: {Ingress NGINX: {set: [["11 Nov 2025", "retirement announced", "best-effort fixes"]]}}
  - caption: January 2026. The Steering Committee and the SRC warn that about half of cloud native environments rely on it, and that none of the alternatives is a drop-in replacement.
    tables: {Ingress NGINX: {set: [["29 Jan 2026", "joint statement", "best-effort fixes"]]}}
  - caption: "February and March 2026: the way out matures. Gateway API v1.5 moves TLSRoute and ReferenceGrant to Standard, and ingress2gateway 1.0 translates more than 30 of Ingress NGINX's annotations."
    tables: {Ingress NGINX: {set: [["27 Feb 2026", "Gateway API v1.5", "best-effort fixes"], ["20 Mar 2026", "ingress2gateway 1.0", "best-effort fixes"]]}}
  - caption: March 2026. Maintenance stops, and the repository has since been archived. Running controllers keep serving traffic, but no fix will come for any vulnerability found from now on.
    tables: {Ingress NGINX: {set: [["Mar 2026", "repository archived", "no fixes at all"]]}}
    mark: {Ingress NGINX: {"Mar 2026": bad}}
```

```quiz
question: "A cluster still runs Ingress NGINX in December 2026, and every site works. What has changed for it since March 2026?"
choices:
  - text: "Nothing visible, but no fix will come for any vulnerability found in it"
    correct: true
    why: "The retirement stopped all releases and security fixes; existing deployments keep running, which is why the statement told users to check rather than wait for something to break."
  - text: "Its pods were stopped when the project was retired"
    why: "The announcement says existing deployments will not be broken; images and charts stay available."
  - text: "Its Ingress objects were converted to Gateway API objects automatically"
    why: "Nothing converts them; ingress2gateway is a tool you run and whose output you review."
```

## Migrating: from Ingress objects to Gateway API

**The plain idea.** Moving house works best when the new house is ready before you leave the old one: you set it up next door, move one room at a time, and check each room before you hand back the keys.

**How the pieces map.** The migration guide's mapping, which the first card stepped through:

| Ingress | Gateway API |
|---|---|
| `ingressClassName` | the Gateway's `gatewayClassName`; a route picks its Gateway with `parentRefs` |
| the controller's implicit HTTP and HTTPS entry points | listeners, written out on a Gateway |
| `tls` with a Secret | a listener's `tls.certificateRefs` |
| host rules | `hostnames` of an HTTPRoute, which must match the listener's host name |
| path rules | HTTPRoute `rules` with `matches` |
| a default backend | no direct equivalent: a rule with `PathPrefix /` |
| annotations | fields where the API has them (redirects, header changes, traffic splitting, header, query and method matching); otherwise the implementation's own extensions, never annotations |

**What a tool can and can't do.** SIG Network's **ingress2gateway** translates Ingress objects into Gateway API objects. A tool can translate fields. It can't know which of a controller's side effects your users have come to rely on, and that is what the table further down is about.

<details class="deeper"><summary>Going deeper: the first ingress2gateway</summary>

SIG Network released the first ingress2gateway in October 2023, days before Gateway API v1.0. Its authors, Lior Lieberman and Kobi Levi, listed what Ingress lacked: it was an "insufficient common denominator", its permission model didn't suit operators and developers editing one object, and it covered few protocols ([Introducing ingress2gateway](https://kubernetes.io/blog/2023/10/25/introducing-ingress2gateway/)).

</details>

**A migration in steps.** The project's guide for Ingress NGINX users and the two blog posts give the first four steps; the fifth is the usual way to finish any move of an entry point:

1. Pick an implementation from the project's conformance reports, for the features you use.
2. Run its Gateway next to Ingress NGINX. The two controllers get different addresses, so you can test the new one without touching live traffic.
3. Translate with ingress2gateway, a migration assistant from SIG Network. `ingress2gateway print --providers=ingress-nginx` reads Ingress objects from files (`--input-file`), one namespace (`--namespace`) or the whole cluster (`--all-namespaces`) and prints Gateway API objects, plus a warning for everything it could not translate exactly.
4. Review every warning, and test the behaviors that differ (below), before you move traffic.
5. Move clients to the Gateway's address, for example in the Domain Name System (DNS), and keep the old controller until nothing reaches it.

**Behaviors to keep or drop on purpose.** A Kubernetes blog post of February 2026 lists five Ingress NGINX behaviors that a correct-looking translation can lose:

| Ingress NGINX behavior | What a migration must decide |
|---|---|
| regular expression paths match as case-insensitive prefixes | keep it, `(?i)/path.*`, or make the match exact |
| `use-regex` on one Ingress applies to every path of that host, across all Ingresses | find the paths that became regular expressions without anyone writing one |
| `rewrite-target` implies regular expressions | as above |
| a request without a trailing slash is redirected to the path with one | whether clients depend on the redirect |
| URLs are normalized | the Gateway API has no setting for it; check the implementation's behavior |

```show
title: ingress2gateway reads one Ingress NGINX object
text: Step through the release post's example, an Ingress with six annotations, and what ingress2gateway made of each.
simplifies: The post's example, trimmed to one line per annotation; the generated objects' other fields and the exact warning texts are left out.
scene:
  type: table
  from: "Kubernetes blog, Announcing Ingress2Gateway 1.0 (2026-03-20), its example"
tables:
  my-ingress annotations:
    columns: [annotation, translated to]
    rows:
      - [enable-cors, "?"]
      - [use-regex, "?"]
      - ["proxy-read/send-timeout", "?"]
      - [proxy-body-size, "?"]
      - [configuration-snippet, "?"]
simulate:
  - caption: The Ingress for my-host.example.com uses five kinds of Ingress NGINX annotation, a TLS Secret and one regular expression path, /users/(\d+).
    mark: {my-ingress annotations: {configuration-snippet: warn}}
  - caption: enable-cors becomes a CORS filter in the HTTPRoute, a field of the API itself (CORS is Cross-Origin Resource Sharing).
    tables: {my-ingress annotations: {set: [[enable-cors, "CORS filter"]]}}
    mark: {my-ingress annotations: {enable-cors: ok}}
  - caption: use-regex becomes a RegularExpression path match, (?i)/users/(\d+).*, to keep Ingress NGINX's case-insensitive prefix behavior. The tool notes that you may want to change it.
    tables: {my-ingress annotations: {set: [[use-regex, "RegularExpression (?i)…"]]}}
    mark: {my-ingress annotations: {use-regex: info}}
  - caption: The two timeouts become a 10-second request timeout, a best-effort match, since Ingress NGINX's were TCP-level timeouts. A warning asks you to check it.
    tables: {my-ingress annotations: {set: [["proxy-read/send-timeout", "timeouts.request 10s"]]}}
    mark: {my-ingress annotations: {"proxy-read/send-timeout": warn}}
  - caption: proxy-body-size has no Gateway API equivalent and is left out. configuration-snippet, raw NGINX configuration, can't be translated at all, and gets a warning.
    tables: {my-ingress annotations: {set: [[proxy-body-size, "not translated"], [configuration-snippet, "unsupported: WARN"]]}}
    mark: {my-ingress annotations: {proxy-body-size: warn, configuration-snippet: bad}}
  - caption: To match Ingress NGINX's default, the tool also adds a port 80 listener and an HTTPRoute that redirects to https with status 308. Every line above still needs a person to review it.
    mark: {my-ingress annotations: {enable-cors: ok, use-regex: ok}}
```

```quiz
question: "ingress2gateway prints the Gateway API objects for your cluster with no errors, but warns about a configuration-snippet. What is the safe next step?"
choices:
  - text: "Find out what the snippet did, and rebuild it with an API field or the implementation's own extension before moving traffic"
    correct: true
    why: "A snippet is raw NGINX configuration the tool can't translate; whatever it did is missing from the output until someone puts it back."
  - text: "Apply the output and move DNS; the warning is informational"
    why: "The warning means part of the behavior is missing from the new configuration, so traffic would silently lose it."
  - text: "Copy the snippet into an annotation on the HTTPRoute"
    why: "The Gateway API's extension points don't include annotations, and Envoy-based Gateways don't read NGINX directives."
```

## Cilium's Gateway and Traefik's, side by side

**The plain idea.** Same rule book, different staffing. Traefik puts one doorman at one desk, and every visitor walks to that desk. Cilium puts a doorman in every building on the street, and the visitor talks to the nearest one.

**Traefik in `platform-kubernetes-ingress`.** One Traefik Deployment, pinned to `w1`, serves both Ingress and the Gateway API from one process and one entry point. Its own Service `traefik`, type `LoadBalancer`, gets `198.51.100.11` from MetalLB, which announces it to the leaves over BGP. A Gateway there is configuration for Traefik's existing entry point: its listener's port must equal an entry point's port, and the Gateway's `ADDRESS` column stays empty.

**Cilium in this module.** Envoy runs on every node, inside the Cilium agent or as its own DaemonSet. Each Gateway gets its own `LoadBalancer` Service, `cilium-gateway-<name>`, whose address comes from Cilium's LB IPAM and shows in the Gateway's status. Cilium's BGP control plane announces Service addresses as /32 routes, and when several nodes announce one address, a router that supports Equal-Cost Multi-Path (ECMP) can spread clients across them.

**How to choose between them.** These are consequences of where each proxy runs, not claims from either project. A proxy in a Deployment is an ordinary application behind a Service, and the Gateway works with whatever network plugin is installed. Cilium's proxy comes with the network plugin and runs on every node.

Because both speak the same API, the routes your application teams write stay almost the same if you change your mind, and portability is one of the Gateway API's stated design goals.

| | Traefik 3.3 (`platform-kubernetes-ingress`) | Cilium 1.20 (this module) |
|---|---|---|
| where the proxy runs | one Deployment, on `w1` | Envoy on every node |
| the address | Traefik's own Service, from MetalLB | one Service per Gateway, from Cilium LB IPAM |
| how the fabric learns it | MetalLB's BGP sessions | Cilium's BGP control plane |
| how a packet reaches the proxy | kube-proxy forwards it to Traefik's pod | the node's eBPF programs hand it to the local Envoy, through the kernel's transparent proxy |
| a Gateway's `ADDRESS` | empty | the Service's address |
| Gateway API CRDs | v1.2.1 Standard | v1.6.3 (Cilium 1.20 needs at least v1.6.1) |

```show
title: Two ways to the same pod
text: Step through one request from client to a web pod on w2, first through Traefik as in platform-kubernetes-ingress, then through Cilium's Gateway.
simplifies: The spine between the leaves is drawn once, replies are left out, and web has one pod, on w2. The Traefik path is the platform lab's; the Cilium path assumes the leaf picked w2 among the nodes announcing the Gateway's /32, and the Gateway address is this module's lab plan.
stage:
  nodes:
    client: {at: [40, 140], kind: host, label: client}
    leaf2: {at: [260, 140], kind: router, label: leaf2}
    w2: {at: [500, 240], kind: server, label: "w2 (web pod)"}
    w1: {at: [500, 40], kind: server, label: "w1 (Traefik)"}
  links: [client-leaf2, leaf2-w2, {leaf2-w1: via spine}]
simulate:
  - caption: Traefik. The client sends to 198.51.100.11. MetalLB's route on leaf2 points at w2, so the packet arrives at w2.
    send: [{path: [client, leaf2, w2], label: "→ 198.51.100.11"}]
    ports: {leaf2:w2: {text: MetalLB route, tone: info}}
  - caption: Traefik's only pod is on w1, so kube-proxy on w2 forwards the packet across the fabric to it.
    send: [{path: [w2, leaf2, w1], label: "→ traefik pod"}]
    ports: {leaf2:w1: {text: "to the proxy", tone: warn}}
  - caption: Traefik picks the web pod on w2 and opens its own connection back across the fabric. The request crossed the fabric three times.
    send: [{path: [w1, leaf2, w2], label: "→ web pod"}]
  - caption: Cilium. The client sends to the Gateway's 198.51.100.20. The leaf has the /32 from several nodes and picks w2.
    send: [{path: [client, leaf2, w2], label: "→ 198.51.100.20"}]
    ports: {leaf2:w1: null, leaf2:w2: {text: "Cilium BGP /32", tone: info}}
  - caption: On w2, Cilium's eBPF programs hand the connection to w2's own Envoy, which picks the web pod on the same node. Nothing crossed the fabric twice.
    ports: {leaf2:w2: {text: "local Envoy", tone: ok}}
```

```quiz
question: "In this module's labs, kubectl get gateway shows an ADDRESS for Cilium's Gateway, but in platform-kubernetes-ingress Traefik's Gateway showed none. Why?"
choices:
  - text: "Cilium makes a LoadBalancer Service for each Gateway and reports its address; Traefik's Gateway is configuration for Traefik's own entry point and Service"
    correct: true
    why: "Cilium's operator creates cilium-gateway-<name> and copies its address into the Gateway's status; Traefik serves the Gateway on the entry point and Service it already had."
  - text: "Traefik's Gateway was not Programmed"
    why: "It was: the platform lab's status showed PROGRAMMED True and the route worked, with no address."
  - text: "MetalLB can't give Gateways an address"
    why: "MetalLB gave Traefik's Service its address; what differs is whether the implementation makes a Service per Gateway."
```

## Summary

- An Ingress is one object for everything, so whoever can edit it controls the class, the certificate and every team's rules. Features beyond host and path live in annotations that only one controller understands.
- The Gateway API splits that object by owner. The infrastructure provider writes the GatewayClass, the cluster operator writes the Gateway and its listeners, and application developers write routes.
- Each request meets exactly one listener, the most specific host name on its port. If no route there matches, the answer is a 404; the Gateway never tries another listener.
- Among the rules on a listener, the most specific match wins: exact path, longest prefix, method, headers, then query parameters. Remaining ties go to the oldest route.
- Crossing a namespace takes two sides. A listener's allowed routes admit a route, and a ReferenceGrant in the target namespace admits a reference to a Service or a Secret.
- Standard means stable, not supported everywhere. An implementation's conformance report says which features work; with Cilium 1.20, BackendTLSPolicy does and client certificate validation doesn't.
- A listener names a Secret, so a certificate is rotated by replacing the Secret's data. Rate limiting isn't in the API at all; each implementation has its own extension.
- Maintenance of Ingress NGINX stopped in March 2026, security fixes included. Running copies still work, so check for it, run a Gateway next to it, translate, test the behaviors that differ, and then move clients.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| GatewayClass | A cluster-wide object that names the controller for its Gateways | GatewayClass and Gateway: who runs the proxy, and where it listens |
| Gateway | The object that binds addresses to listeners | GatewayClass and Gateway: who runs the proxy, and where it listens |
| Listener | One entry point on a Gateway: a port, a protocol and optionally a host name | Concepts for this lesson |
| Route | A team's rules for sending traffic from a listener to Services, one kind per protocol | Routes: HTTP, gRPC and TLS |
| Condition | One line of an object's status: a type, true or false, a reason and a message | Concepts for this lesson |
| Programmed | The controller has sent the Gateway's configuration to the data plane | GatewayClass and Gateway: who runs the proxy, and where it listens |
| Allowed routes | A listener's setting for which namespaces and kinds of route may attach | Crossing namespaces: allowedRoutes and ReferenceGrant |
| ReferenceGrant | An object in the target namespace that lets another namespace refer to its Services or Secrets | Crossing namespaces: allowedRoutes and ReferenceGrant |
| Passthrough | The Gateway forwards a TLS stream by its server name without decrypting it | Routes: HTTP, gRPC and TLS |
| BackendTLSPolicy | A policy on a Service that makes the Gateway open TLS to its pods and check their certificate | What v1.4 and v1.5 added, and what Cilium 1.20 does with it |
| Conformance report | The project's test suite, run against one implementation, with the features it claims | What v1.4 and v1.5 added, and what Cilium 1.20 does with it |
| ingress2gateway | A tool that prints Gateway API objects from Ingress objects, with a warning for what it can't translate exactly | Migrating: from Ingress objects to Gateway API |

## Check your understanding

1. A cluster operator wants application teams to attach routes to a shared Gateway, but only from namespaces `shop` and `blog`. Which field do they set, and which label should the selector use?

   <details class="deeper"><summary>Answer</summary>

   `allowedRoutes.namespaces` on the listener, with `from: Selector` and a selector on `kubernetes.io/metadata.name` with the values `shop` and `blog`. Kubernetes sets that label to each namespace's own name, so nobody can add a namespace to the list by labeling it.

   </details>

2. A Gateway in `infra` has an HTTPS listener whose certificate Secret is in namespace `certs`. The listener shows `ResolvedRefs=False`. What is missing, and in which namespace?

   <details class="deeper"><summary>Answer</summary>

   A ReferenceGrant in `certs`, from Gateways in `infra` to Secrets. A listener's certificate in another namespace is a cross-namespace reference like a backend in another namespace, and the target namespace's owner grants it.

   </details>

3. A team wants the Gateway to forward HTTPS to its pods without decrypting it, because the pods must present their own certificates. Which listener and route do they need, and what can the Gateway no longer do for that traffic?

   <details class="deeper"><summary>Answer</summary>

   A `TLS` listener in `Passthrough` mode and a TLSRoute matching the host name by SNI. The Gateway never sees the HTTP request inside, so it can't match on paths or headers, redirect or rewrite; it can only choose a backend by SNI.

   </details>

4. Your company found Ingress NGINX in three clusters in December 2026. Its sites work. Put the migration steps in order, and say which step catches a case-insensitive path that the new Gateway matches only exactly.

   <details class="deeper"><summary>Answer</summary>

   Pick an implementation, run its Gateway next to Ingress NGINX, translate with ingress2gateway, review its warnings and test the differing behaviors, then move clients. The review and test step catches it: ingress2gateway keeps the behavior as `(?i)` and tells you, and a test with a mixed-case path shows what the new Gateway does.

   </details>

5. A team's pods serve only HTTPS with a certificate from the company's CA, and they want the Gateway to decrypt client requests so it can route by path. What do they add, and what does the Gateway check on the second connection?

   <details class="deeper"><summary>Answer</summary>

   An HTTPS listener and an HTTPRoute for the client side, and a BackendTLSPolicy targeting their Service, with the CA bundle in `caCertificateRefs` and the name the pods' certificate carries in `hostname`. The Gateway sends that name as SNI and checks the pod's certificate against the CA and that name. Cilium 1.20 supports BackendTLSPolicy, but not the separate `subjectAltNames` check.

   </details>

## Where you'll see this

- The `gw-edge` series, four labs on the leaf-spine cluster with Cilium as the Gateway API implementation (spine1 AS 65001; leaf1 AS 65101 with cp and w1; leaf2 AS 65102 with w2 and client; Gateway addresses from `198.51.100.0/24`):
  - `gw-edge-lb-address`: the Gateway's address from Cilium LB IPAM, announced into the fabric by Cilium's BGP control plane, compared with Traefik and MetalLB from `platform-kubernetes-ingress`; then the same kind of address answered by Cilium's L2 announcements, through ARP from one node, compared with BGP's ECMP across several.
  - `gw-edge-roles`: one shared Gateway in `infra`, routes from two app namespaces, `allowedRoutes`, and a ReferenceGrant for a Service in a third namespace.
  - `gw-edge-tls`: terminate HTTPS with a certificate from the lab's certificate authority, redirect HTTP to HTTPS, pass TLS through to a pod with a TLSRoute, rotate the listener's certificate, and re-encrypt to a backend with a BackendTLSPolicy.
  - `gw-edge-matching`: header, method and query matching, a header canary, request mirroring and percentage mirroring, request and backend timeouts, and a GRPCRoute.
- `gw-troubleshooting`: Gateways and routes that don't work, to diagnose from their status.
- Earlier labs: `platform-kubernetes-ingress` (Ingress, Traefik and a first HTTPRoute) and `platform-kubernetes-bgp-fabric` (MetalLB over BGP).

## Reference

- [Kubernetes blog, Ingress NGINX Retirement: What You Need to Know (2025-11-11)](https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/): SIG Network and the SRC; best-effort maintenance until March 2026, then no releases, bug fixes or security fixes; repositories read-only; deployments and artifacts kept; snippets annotations, one or two maintainers, InGate; the `kubectl get pods` check.
- [Kubernetes blog, Ingress NGINX: Statement from the Kubernetes Steering and Security Response Committees (2026-01-29)](https://kubernetes.io/blog/2026/01/29/ingress-nginx-statement/): about half of cloud native environments (internal Datadog research), no drop-in replacement, "vulnerable to attack".
- [Kubernetes blog, Before You Migrate: Five Surprising Ingress-NGINX Behaviors (2026-02-27)](https://kubernetes.io/blog/2026/02/27/ingress-nginx-before-you-migrate/): the five behaviors; Ingress NGINX and F5's NGINX Ingress are different controllers.
- [Kubernetes blog, Announcing Ingress2Gateway 1.0 (2026-03-20)](https://kubernetes.io/blog/2026/03/20/ingress2gateway-1-0-release/): over 30 annotations, `print` and its flags, the example and its warnings, the added redirect.
- [GitHub, kubernetes/ingress-nginx](https://github.com/kubernetes/ingress-nginx): the repository, archived.
- [Kubernetes documentation, Ingress](https://kubernetes.io/docs/concepts/services-networking/ingress/): Gateway recommended instead of Ingress; the Ingress API frozen, with no plans to remove it.
- [Kubernetes blog, Gateway API v1.5 (2026-04-21)](https://kubernetes.io/blog/2026/04/21/gateway-api-v1-5/): released February 27, 2026; the six promotions to Standard (ListenerSet, TLSRoute, HTTPRoute CORS filter, client certificate validation, certificate selection for TLS origination, ReferenceGrant); ReferenceGrant bumped to `v1` and "now officially in the Standard channel"; TLSRoute `v1`, Passthrough and Terminate, stored `v1alpha2` TLSRoutes unusable under Standard; ListenerSet merging listeners from other namespaces and more than 64 listeners; the CORS options; `tls.frontend` validation with `AllowValidOnly` and `AllowInsecureFallback`; `tls.backend.clientCertificateRef`.
- [Kubernetes blog, Gateway API v1.6 (2026-08-03)](https://kubernetes.io/blog/2026/08/03/gateway-api-v1-6-release/): TCPRoute and UDPRoute to Standard; the `gateway.networking.x-k8s.io` group for experimental resources.
- [Gateway API, Introduction](https://gateway-api.sigs.k8s.io/docs/introduction/): an official Kubernetes project of SIG Network; the personas; design goals.
- [Gateway API, Implementations](https://gateway-api.sigs.k8s.io/implementations/): the Gateway controllers and integrations listed (Introduction).
- [Gateway API, Roles and Personas](https://gateway-api.sigs.k8s.io/docs/concepts/roles-and-personas/): Ian, Chihiro and Ana; one person in several roles; RBAC roles.
- [Gateway API, API overview](https://gateway-api.sigs.k8s.io/docs/concepts/api-overview/): GatewayClass, Gateway, addresses and listeners, distinct listeners, route types and their routing discriminators, attaching routes, `parentRefs` with `sectionName`, `allowedRoutes`, the route owner's control.
- [Gateway API, Security](https://gateway-api.sigs.k8s.io/docs/concepts/security/): write permissions in the three- and four-tier models, the two namespace handshakes, the `kubernetes.io/metadata.name` label, host name hijacking.
- [Gateway API, Traffic matching](https://gateway-api.sigs.k8s.io/docs/concepts/traffic-matching/): one listener per request, no fallback, the 404.
- [Gateway API, ReferenceGrant](https://gateway-api.sigs.k8s.io/reference/api-types/referencegrant/): `from` and `to`, the design decisions, status that reveals nothing, CVE-2021-25740, core conformance.
- [Gateway API, HTTPRoute](https://gateway-api.sigs.k8s.io/reference/api-types/httproute/) and [the v1.6.3 HTTPRoute types](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/httproute_types.go): hostnames, rules, matches, filters, backendRefs and weights; the order of match precedence; 404 when nothing matches.
- [Gateway API v1.6.3, route condition reasons](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/shared_types.go): `NotAllowedByListeners`, `RefNotPermitted`, `BackendNotFound`.
- [Gateway API, GRPCRoute](https://gateway-api.sigs.k8s.io/reference/api-types/grpcroute/), [TLS configuration](https://gateway-api.sigs.k8s.io/guides/user-guides/tls/) and [request mirroring](https://gateway-api.sigs.k8s.io/guides/user-guides/http-request-mirroring/): service and method matching; listener protocols, TLS modes and route types; mirrored responses ignored.
- [Gateway API, Migrating from Ingress](https://gateway-api.sigs.k8s.io/guides/getting-started/migrating-from-ingress/) and [A Welcome Guide for Ingress-NGINX Users](https://gateway-api.sigs.k8s.io/guides/getting-started/migrating-from-ingress-nginx/): Ingress's limits, personas mapped, the feature mapping, the example, running side by side, choosing an implementation.
- [Cilium 1.20, Gateway API support](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/gateway-api/): supported resources, the v1.6.3 CRDs (required and optional), `kubeProxyReplacement=true`, `l7Proxy`, the LoadBalancer Service, host network mode, `spec.addresses` with LB IPAM, class `cilium`.
- [Cilium 1.20, Gateway API troubleshooting](https://docs.cilium.io/en/v1.20/network/servicemesh/gateway-api/troubleshooting/): conditions on Gateways, listeners and routes, controller `io.cilium/gateway-controller`, the operator and agent mechanics.
- [Cilium 1.20, upgrade notes](https://docs.cilium.io/en/v1.20/operations/upgrade/): Cilium needs Gateway API v1.6.1 at least, giving as the reason that TLSRoute "has been upgraded from v1alpha2 to v1 support in Gateway API v1.6.1"; install the Experimental TLSRoute CRD, or existing TLSRoutes can't be read from etcd.
- [Gateway API v0.6.0, ReferenceGrant types](https://github.com/kubernetes-sigs/gateway-api/blob/v0.6.0/apis/v1beta1/referencegrant_types.go): ReferenceGrant at `v1beta1` in v0.6.0.
- [Cilium v1.20.6 source, Gateway API translator](https://github.com/cilium/cilium/blob/v1.20.6/operator/pkg/model/translation/gateway-api/translator.go): the `cilium-gateway-` Service prefix.
- [Gateway API conformance report, Cilium v1.20.0-pre.2](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/conformance/reports/v1.5/cilium/experimental-v1.20.0-pre.2-default-report.yaml): supported features (method and query matching, request mirroring, scheme redirect) and `TLSRouteModeTerminate` unsupported.
- [Kubernetes blog, Gateway API 1.4: New Features (2025-11-06)](https://kubernetes.io/blog/2025/11/06/gateway-api-v1-4/): released October 6, 2025; BackendTLSPolicy in the Standard channel; `targetRefs`, `caCertificateRefs` (up to 8), `wellKnownCACertificates: System`, `hostname` as SNI and for checking, `subjectAltNames`; the example policy.
- [Gateway API, Conformance](https://gateway-api.sigs.k8s.io/docs/concepts/conformance/): Core, Extended (portable, not universally supported) and implementation-specific features; reports submitted to the repository.
- [Gateway API conformance report v1.6, Cilium v1.20.0, Standard channel](https://github.com/kubernetes-sigs/gateway-api/blob/main/conformance/reports/v1.6/cilium/standard-v1.20.0-default-report.yaml): Gateway API v1.6.1; BackendTLSPolicy, request and backend timeouts, `CORS`, request mirroring (multiple, percentage), ListenerSet, 303/307/308 redirects supported; `subjectAltNames` validation, frontend client certificate validation, backend client certificate, retries unsupported.
- [Gateway API conformance report v1.6, Cilium v1.20.0, Experimental channel](https://github.com/kubernetes-sigs/gateway-api/blob/main/conformance/reports/v1.6/cilium/experimental-v1.20.0-default-report.yaml): retries (status codes, backend timeout, connection error) supported; frontend client certificate validation and backend client certificate still unsupported.
- [GEP-1731, HTTPRoute retries](https://gateway-api.sigs.k8s.io/geps/gep-1731/): the `retry` field with `codes`, `attempts` and `backoff`, and the example; the [v1.6.3 HTTPRoute types](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/httproute_types.go) mark `retry` `<gateway:experimental>`, and `percent` and `fraction` on the mirror filter.
- [Gateway API v1.6.3 Standard](https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml) and [Experimental CRDs](https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/experimental-install.yaml): neither defines a rate limit field. [Gateway types v1.6.3](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/gateway_types.go): `certificateRefs` to Secrets of type `kubernetes.io/tls` (Core).
- [cert-manager, Securing gateway resources](https://cert-manager.io/docs/usage/gateway/): the `cert-manager.io/issuer` and `cert-manager.io/cluster-issuer` annotations, one Certificate per Secret name in `certificateRefs`, `hostname` as the DNS name, listeners skipped (no host name, Passthrough, another namespace), Gateway API support to be enabled.
- [cert-manager, Certificate resource](https://cert-manager.io/docs/usage/certificate/): renewal by default two-thirds through the certificate's duration, before it expires; default duration 90 days.
- [Cilium v1.20.6 source, secretsync](https://github.com/cilium/cilium/blob/v1.20.6/operator/pkg/secretsync/secretsync.go): the operator syncs referenced Secrets to a dedicated namespace and resyncs them.
- [Cilium 1.20, L7 traffic management](https://docs.cilium.io/en/v1.20/network/servicemesh/l7-traffic-management/): `CiliumEnvoyConfig` and `CiliumClusterwideEnvoyConfig`; minimal validation, unpredictable results when changing the configuration Cilium generates for Gateways, cluster administrators only; no rate limit feature named.
- [Envoy, local rate limit filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/local_rate_limit_filter): `envoy.filters.http.local_ratelimit`, a token bucket per Envoy process, a 429 answer when empty.
- [Envoy Gateway, local rate limit task](https://gateway.envoyproxy.io/docs/tasks/traffic/local-rate-limit/): `BackendTrafficPolicy` attached to a Gateway, HTTPRoute or GRPCRoute, `rateLimit.local` rules of `requests` per `unit`, 429 Too Many Requests, local and global limits.
- [Traefik, RateLimit middleware](https://doc.traefik.io/traefik/middlewares/http/ratelimit/): a token bucket, `average` per `period` as the refill rate, `burst` as its size.
- [Cilium 1.20, BGP control plane configuration](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-configuration/): Service virtual IPs advertised as /32, ECMP across nodes.
- [Kubernetes blog, Kubernetes 1.1 (November 2015)](https://kubernetes.io/blog/2015/11/kubernetes-1-1-performance-upgrades-improved-tooling-and-a-growing-community/): Ingress introduced as a beta HTTP load balancer, one path to one Service and another to a second.
- [Kubernetes blog, Kubernetes 1.19 (2020-08-26)](https://kubernetes.io/blog/2020/08/26/kubernetes-release-1.19-accentuate-the-paw-sitive/): why Ingress was declared stable as it was.
- [Kubernetes blog, Evolving Kubernetes networking with the Gateway API (2021-04-22)](https://kubernetes.io/blog/2021/04/22/evolving-kubernetes-networking-with-the-gateway-api/): the authors' three assumptions, GatewayClass compared to StorageClass, protocol-specific routes.
- [Kubernetes blog, Gateway API v1.0 (2023-10-31)](https://kubernetes.io/blog/2023/10/31/gateway-api-ga/): CRDs updated separately from Kubernetes, the five most recent minor versions.
- [Kubernetes blog, Gateway API v1.1 (2024-05-09)](https://kubernetes.io/blog/2024/05/09/gateway-api-v1-1/): GRPCRoute to Standard.
- [Kubernetes blog, Gateway API v1.3 (2025-06-02)](https://kubernetes.io/blog/2025/06/02/gateway-api-v1-3/): new experimental kinds in their own API group since v1.3.0, and recreated when they graduate.
- [Gateway API v1.7 changelog](https://github.com/kubernetes-sigs/gateway-api/blob/main/CHANGELOG/1.7-CHANGELOG.md) and the [v1.7.0 release](https://github.com/kubernetes-sigs/gateway-api/releases/tag/v1.7.0): HTTPRoute retries promoted to Standard; released October 29, 2026.
- [Gateway API, Troubleshooting and status](https://gateway-api.sigs.k8s.io/docs/concepts/troubleshooting/): why the state of an object should be visible on the object.
- [Gateway API, Versioning](https://gateway-api.sigs.k8s.io/docs/concepts/versioning/): why beta is being phased out, and what a feature needs to graduate.
- [Gateway API, API design guide](https://gateway-api.sigs.k8s.io/guides/api-design/): the principles for resolving conflicts between routes.
- [GEP-1364, Status and conditions update](https://gateway-api.sigs.k8s.io/geps/gep-1364/): Accepted, and Programmed in place of Ready.
- [GEP-1867, Per-Gateway infrastructure](https://gateway-api.sigs.k8s.io/geps/gep-1867/): why parameters on the class weren't enough.
- [GEP-1016, GRPCRoute](https://gateway-api.sigs.k8s.io/geps/gep-1016/): why gRPC has its own route kind, and the test for adding one.
- [GEP-2643, TLSRoute](https://gateway-api.sigs.k8s.io/geps/gep-2643/): backends that speak TLS but not HTTP, and one address for many.
- [GEP-709, Cross-namespace references](https://gateway-api.sigs.k8s.io/geps/gep-709/): why ReferenceGrant is an object of its own.
- [Kubernetes issue 103675, CVE-2021-25740](https://github.com/kubernetes/kubernetes/issues/103675): the flaw behind the handshake, July 2021.
- [GEP-1897, BackendTLSPolicy](https://gateway-api.sigs.k8s.io/geps/gep-1897/): the history since January 2020, the narrow scope, targeting the Service, the application developer's control.
- [GEP-1713, ListenerSet](https://gateway-api.sigs.k8s.io/geps/gep-1713/): the Gateway as a point of contention, Knative, certificates managed by application teams.
- [GEP-91, Client certificate validation](https://gateway-api.sigs.k8s.io/geps/gep-91/): why it is set by port on the Gateway.
- [Kubernetes blog, Ingress-nginx CVE-2025-1974 (2025-03-24)](https://kubernetes.io/blog/2025/03/24/ingress-nginx-cve-2025-1974/): the five vulnerabilities, the fixed versions, default access to all Secrets, who reported and fixed them.
- [Kubernetes blog, Introducing ingress2gateway (2023-10-25)](https://kubernetes.io/blog/2023/10/25/introducing-ingress2gateway/): the first release, and its authors' list of Ingress's limits.
