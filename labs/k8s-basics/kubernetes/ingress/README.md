# Ingress and the Gateway API
## Introduction

**The problem.** A shop rarely runs one web application. Giving every application its own outside address and its own route works, but it doesn't scale, and the Service machinery so far only looks at addresses and ports: it never reads the web request, so it can't send `shop.example` one way and `api.example` another. What's wanted is one entry point that reads each Hypertext Transfer Protocol (HTTP) request and picks the application by the name and path in it, the job of a reverse proxy.

**Kubernetes's answers: Ingress, then the Gateway.** Kubernetes first standardized that entry point as the Ingress object, a list of host and path rules that a controller turns into proxy configuration. Its successor, the Gateway Application Programming Interface (API), splits the same job into objects owned by the different teams involved.

**Where it came from.** In 2021 its authors, from Google, Kong, Red Hat, VMware and Traefik Labs, described Ingress as a success story that had standardized a diverse ecosystem of controllers, but said that five years on it showed "fragmentation into different but strikingly similar" custom resources and overloaded annotations: the portability that made Ingress universal also limited its future.

The Gateway API began at KubeCon 2019 in San Diego, where a group of contributors met to discuss Ingress's evolution and the discussion overflowed into a hotel lobby ([Kubernetes blog: Evolving Kubernetes networking with the Gateway API](https://kubernetes.io/blog/2021/04/22/evolving-kubernetes-networking-with-the-gateway-api/)).

Kubernetes SIG Network, the project's networking Special Interest Group, released Gateway API v1.0 on October 31, 2023, graduating Gateway, GatewayClass and HTTPRoute to general availability ([Kubernetes blog: Gateway API v1.0](https://kubernetes.io/blog/2023/10/31/gateway-api-ga/)).

**Where this lab fits.** `platform-reading-kubernetes`, this module's first lesson, names the four jobs a cluster network does; the `platform-kubernetes` series took them apart and `platform-kubernetes-bgp-fabric` carried Service addresses into the fabric. This last lab of the series puts one web entry point on one of those addresses, first with Ingress, then with the Gateway API, with Transport Layer Security (TLS) at the entry point too. After the series, `platform-kubernetes-troubleshooting` puts the whole cluster to work on tickets.

## Before you start

- **The previous lab:** MetalLB gives a LoadBalancer Service an address and announces it into the fabric.
- **The Services and pods labs:** a Service finds its pods by label, and its EndpointSlices list their addresses.
- **A web request:** a client opens a connection, then asks a named host for a path, and the answer carries a status code such as 200 or 404.
- **Certificates, in outline:** a certificate ties a public key to a name, and somebody signs it. Part 3 explains the rest.

## Scenario
The fabric now routes `198.51.100.10` to the web pods. But the shop has more than one application,
and handing every one its own public address and Border Gateway Protocol (BGP) route doesn't scale. In this lab you put one
Hypertext Transfer Protocol (HTTP) reverse proxy in front of them all, at one address, and let the host name in each request
choose the application: first with the classic Ingress, then with its successor, the Gateway Application Programming Interface (API).

| Node | Role | Address |
|---|---|---|
| `spine1` | spine router, autonomous system (AS) 65001 | `10.0.1.1/31`, `10.0.2.1/31` |
| `leaf1` | rack 1 leaf, AS 65101, peers cp and w1 | `192.168.1.1/24` br0 |
| `leaf2` | rack 2 leaf, AS 65102, peers w2 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 |
| `cp` | control plane, rack 1 | `192.168.1.10/24` eth1 |
| `w1` | worker, rack 1 (Traefik runs here) | `192.168.1.11/24` eth1 |
| `w2` | worker, rack 2 (the new `api` app runs here) | `192.168.2.12/24` eth1 |
| `client` | users' Local Area Network (LAN) | `192.168.20.100/24` eth1 |

| Name the user types | Should reach | Address |
|---|---|---|
| `shop.example` | Service `web` | `198.51.100.11` (the proxy) |
| `api.example` | Service `api` | `198.51.100.11` |
| `new.example` | half `web`, half `api` (Task 2) | `198.51.100.11` |
| `secure.example` | Service `web`, over HTTP Secure (HTTPS) (Task 3) | `198.51.100.11` port 443 |
| `paths.example` | Service `files`, by path, with an Ingress (Task 4) | `198.51.100.11` |
| `paths-gw.example` | Service `files`, by path, with an HTTPRoute (Task 5) | `198.51.100.11` |

## Concepts for this lab

**Layer 4 versus Layer 7.** Everything so far (ClusterIP, NodePort, LoadBalancer) works at Layer 4:
it looks at addresses and ports and never reads the request. An HTTP
request says more: `Host: shop.example` and a path such as `/cart`. A **reverse proxy** ends the
client's Transmission Control Protocol (TCP) connection, reads the request, picks a backend by host
name and path, and opens a second connection to that backend.

Like a hotel reception: one front
door, and the desk sends each guest to the right room by what they ask for.

**Ingress.** An `Ingress` object is a list of rules, "host `shop.example`, path `/` → Service
`web` port 80". It does nothing by itself: an **ingress controller** (Traefik here; nginx,
HAProxy and Envoy-based ones elsewhere) watches Ingress objects and reconfigures its proxy.

The
controller runs as ordinary pods, behind an ordinary LoadBalancer Service, so MetalLB announces its
address into the fabric exactly as in `platform-kubernetes-bgp-fabric`. `ingressClassName` says
which controller owns an Ingress when a cluster runs several.

**Why the Gateway API.** Ingress only standardized host and path; everything else (weights,
header matching, timeouts) became controller-specific annotations.

Its single object also mixed two
jobs: the platform team owns the proxy and its addresses, and the app team owns the routes.

The **Gateway API**, which grew out of a contributors' meeting in 2019 (Introduction), splits them into roles:

| Object | Owned by | Says |
|---|---|---|
| `GatewayClass` | infrastructure provider | "Traefik implements gateways of class `traefik`" |
| `Gateway` | platform team | "a proxy listening for HTTP on port 80" |
| `HTTPRoute` | app team | "host `new.example` → `web` 50 %, `api` 50 %", attached to a Gateway |

The objects are Custom Resource Definitions (CRDs), installed separately from Kubernetes itself.
This lab installs Gateway API v1.2.1 (`/opt/pyite/gateway-api.yaml`), the release that Traefik v3.3,
the controller here, supports; later releases add more.

**Its design principles, and their price.** The Kubernetes documentation lists the principles that
shaped it ([Kubernetes: Gateway API, "Design principles"](https://kubernetes.io/docs/concepts/services-networking/gateway/)):

- **Role-oriented**: the kinds follow the people who manage service networking, an infrastructure
  provider, a cluster operator and an application developer, which is the table above.
- **Portable**: the specifications are custom resources that many implementations support.
- **Expressive**: header matching, traffic weighting and other routing that Ingress could only do
  through custom annotations are part of the API.
- **Extensible**: custom resources can be linked in at various layers of the API.

The price of being custom resources is the step this lab does by hand: the API isn't built into
Kubernetes, so someone has to install a release of the definitions, and the release has to be one
your controller works with, which is why this lab pins v1.2.1 for Traefik v3.3.

**Ingress is frozen.** The Kubernetes documentation now recommends the Gateway API over Ingress: the
Ingress API stays generally available and isn't going away, but it gets no further changes
([Kubernetes: Ingress](https://kubernetes.io/docs/concepts/services-networking/ingress/)). Ingress
itself became stable in Kubernetes 1.19, and the same page notes that controllers "frequently use
annotations to configure behavior", which is what the Gateway API set out to fix. You will
still meet Ingress everywhere, which is why this lab does both.

**TLS termination.** HTTPS is HTTP inside a Transport Layer Security (TLS) session.
A proxy that **terminates** TLS holds the certificate and key, decrypts, routes as usual, and talks
plain HTTP to the pods (Part 3).

**Where the client address goes.** The proxy opens new connections, so the backend pod sees the
proxy's pod address as the source, whatever the traffic policy. The client's address travels on in
an `X-Forwarded-For` header instead.

## Part 1 — One address, many applications: Ingress

**Predict.** client sends `curl -H 'Host: nobody.example' http://198.51.100.11/`, a name no rule
mentions. Will the TCP connection be refused, time out, or get an HTTP answer?

**Task 1.** Install the Gateway API definitions and Traefik, start a second app `api` on w2, and
create Ingress `site` for the two host names.

```bash on:cp
kubectl apply -f /opt/pyite/gateway-api.yaml -f /opt/pyite/traefik.yaml
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: api
spec:
  replicas: 1
  selector:
    matchLabels: {app: api}
  template:
    metadata:
      labels: {app: api}
    spec:
      nodeSelector: {kubernetes.io/hostname: w2}
      containers:
        - name: api
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: api
spec:
  selector: {app: api}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: site
spec:
  ingressClassName: traefik
  rules:
    - host: shop.example
      http:
        paths:
          - {path: /, pathType: Prefix, backend: {service: {name: web, port: {number: 80}}}}
    - host: api.example
      http:
        paths:
          - {path: /, pathType: Prefix, backend: {service: {name: api, port: {number: 80}}}}
YAML
kubectl -n traefik rollout status deployment/traefik
kubectl -n traefik get pods,svc -o wide
kubectl get ingress
```

```text
NAME                           READY   STATUS    RESTARTS   AGE   IP          NODE
pod/traefik-74864b98dc-zfppk   1/1     Running   0          66s   10.42.1.5   w1

NAME              TYPE           CLUSTER-IP     EXTERNAL-IP     PORT(S)        AGE   SELECTOR
service/traefik   LoadBalancer   10.43.25.213   198.51.100.11   80:30433/TCP   66s   app=traefik
NAME   CLASS     HOSTS                      ADDRESS         PORTS   AGE
site   traefik   shop.example,api.example   198.51.100.11   80      66s
```

`/opt/pyite/traefik.yaml` holds Traefik's account and permissions, one Deployment pinned to w1,
and a LoadBalancer Service that asks MetalLB for `198.51.100.11`. The fabric learns that address
through BGP as soon as the Service has it.

```bash on:client
curl -s -H 'Host: shop.example' http://198.51.100.11/
curl -s -H 'Host: api.example' http://198.51.100.11/
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: nobody.example' http://198.51.100.11/
```

```text
web-744959bc5c-sccdd
api-6857bf8b8c-x2pvt
404
```

| curl argument | Meaning |
|---|---|
| `-s` | silent: no progress meter |
| `-H 'Host: shop.example'` | send this `Host` header instead of the one made from the address, so a name no Domain Name System (DNS) server knows can be tested |
| `-o /dev/null` | throw the body away |
| `-w '%{http_code}\n'` | print only the HTTP status code |

```show
title: Host names to the proxy
text: Live HTTP on client's link. Run the test client asks for three host names while it records.
live:
  link: client:eth1
  filter: tcp port 80 and host 198.51.100.11
  label: HTTP
  color: "#e8590c"
```

```show
title: Two connections for one request
text: Simulated. A request for api.example; Traefik runs on w1, api's pod on w2.
simulate:
  - caption: client opens TCP to 198.51.100.11 port 80. leaf2 has a BGP route for it (w2 announces it too, the policy is Cluster) and forwards it towards w2.
    send:
      - {path: [client, leaf2, w2], label: "SYN → .100.11:80", color: "#1c7ed6"}
  - caption: kube-proxy on w2 translates 198.51.100.11 to Traefik's pod on w1 and sends it through the overlay, with SNAT so the reply returns through w2.
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "SYN → traefik pod (VXLAN)", color: "#1c7ed6"}
  - caption: "Traefik accepts the connection, reads 'GET / Host: api.example', and finds the rule api.example → Service api."
  - caption: Traefik opens a second connection, its own, straight to the api pod's address on w2 (Traefik uses the Service's endpoints, not its ClusterIP).
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "GET / → api pod (VXLAN)", color: "#2b8a3e"}
  - caption: The answer comes back to Traefik on that second connection, and Traefik relays it on the first, back towards client. A name no rule matches gets Traefik's own 404.
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "200 OK (VXLAN)", color: "#2b8a3e"}
```

### What happened

All three requests went to the same address and port, so they could only differ in the `Host`
header. Traefik answered `shop.example` from a `web` pod and `api.example` from the `api` pod, and
for `nobody.example` it accepted the connection and answered `404` itself: at Layer 7 a missing
rule is an HTTP error, not a refused connection. The Ingress shows `ADDRESS 198.51.100.11` because
Traefik writes it into the Ingress's status (`ingressendpoint.ip` in its arguments).

Each request is two TCP connections: client → Traefik, then Traefik → the pod. Traefik reads the
Service's EndpointSlices and connects to pod addresses directly, so kube-proxy's random choice is
not used for the second leg; the proxy load-balances itself, per request rather than per connection.

```quiz
question: "client asks 198.51.100.11 for Host: nobody.example, which no Ingress rule names. What does it get?"
choices:
  - text: "A TCP reset: the connection is refused"
    why: "Traefik accepts every connection on port 80; host matching happens after it reads the request."
  - text: "An HTTP 404 from Traefik itself"
    correct: true
    why: "At Layer 7 a missing route is an HTTP answer; we saw 404."
  - text: "A timeout, because MetalLB only announces host names that have rules"
    why: "MetalLB announces addresses, never host names; the address is up for every request."
```

<details class="deeper"><summary>Going deeper: how a proxy learns the name, and how the client address survives</summary>

A Layer 7 proxy can only route on what it can read, and where the host name appears depends on the protocol.

**Plain HTTP.** HTTP/1.1 requires a `Host` header in every request (Request for Comments (RFC) 9110 §7.2), so the proxy reads the request line and headers, matches host and path, and only then opens the backend connection. In HTTP/2 the same value travels as the `:authority` pseudo-header.

**HTTP Secure (HTTPS).** The request is encrypted, so the proxy needs the name before it can pick a certificate. The client sends it in clear text in the Transport Layer Security (TLS) ClientHello, in the Server Name Indication (SNI) extension (RFC 6066 §3). The proxy picks the certificate by SNI, completes the handshake, decrypts, and then routes on `Host` as before. A proxy that only passes TLS through (a TLSRoute) can route on SNI alone and never sees the path.

**Carrying the client address.** The backend's TCP peer is the proxy, so proxies add headers: `X-Forwarded-For` (the client address, with each proxy appending one more), `X-Forwarded-Proto` (`http` or `https`) and `X-Forwarded-Host`. RFC 7239 standardized the same ideas as one `Forwarded` header. A backend must trust these only from known proxies, because a client can send its own. Traefik's entry points have a setting for exactly this, `forwardedHeaders.trustedIPs`: the addresses whose forwarded headers Traefik trusts (and `forwardedHeaders.insecure`, which trusts everyone). This lab's Traefik sets neither.

**Below Layer 7.** When the proxy itself sits behind a Layer 4 load balancer that hides the client address, the PROXY protocol (defined by HAProxy) has the load balancer put a short header with the original addresses and ports at the start of the TCP connection, before any HTTP or TLS bytes: one line of text in version 1, a binary block in version 2. Traefik v3.3 accepts both versions on an entry point, from the addresses in that entry point's `proxyProtocol.trustedIPs`.

</details>

## Part 2 — The same, with roles: the Gateway API

**Predict.** An `HTTPRoute` gives `web` and `api` a weight of 50 each. Out of ten requests to
`new.example`, how many will each get?

**Task 2.** Create GatewayClass `traefik`, Gateway `gw` with an HTTP listener on port 80, and
HTTPRoute `canary` that splits `new.example` between `web` and `api`.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: traefik
spec:
  controllerName: traefik.io/gateway-controller
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: gw
spec:
  gatewayClassName: traefik
  listeners:
    - {name: http, protocol: HTTP, port: 80}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: canary
spec:
  parentRefs:
    - {name: gw}
  hostnames: [new.example]
  rules:
    - backendRefs:
        - {name: web, port: 80, weight: 50}
        - {name: api, port: 80, weight: 50}
YAML
kubectl get gatewayclass,gateway,httproute
kubectl get httproute canary -o jsonpath='{range .status.parents[0].conditions[*]}{.type}={.status} {end}'; echo
```

The last command prints just the route's status conditions:

| Part of the template | Meaning |
|---|---|
| `-o jsonpath='…'` | print fields picked by a JSONPath template instead of the table |
| `.status.parents[0]` | the status the first (here the only) parent Gateway wrote for this route |
| `{range …conditions[*]}…{end}` | repeat the part in between for every condition in the list |
| `{.type}={.status} ` | print each one as `type=status` and a space |
| `; echo` | the newline jsonpath leaves out |

```text
NAME                                             CONTROLLER                      ACCEPTED   AGE
gatewayclass.gateway.networking.k8s.io/traefik   traefik.io/gateway-controller   True       2s

NAME                                   CLASS     ADDRESS   PROGRAMMED   AGE
gateway.gateway.networking.k8s.io/gw   traefik             True         2s

NAME                                         HOSTNAMES         AGE
httproute.gateway.networking.k8s.io/canary   ["new.example"]   2s
Accepted=True ResolvedRefs=True
```

```bash on:client
for i in $(seq 1 10); do curl -s -m3 -H 'Host: new.example' http://198.51.100.11/; done | sort | uniq -c
```

```text
      5 api-6857bf8b8c-x2pvt
      3 web-744959bc5c-d2h5x
      2 web-744959bc5c-sccdd
```

```mermaid
flowchart LR
    GC["GatewayClass traefik<br/>(provider)"] --> GW["Gateway gw<br/>HTTP :80 (platform team)"]
    GW --> R1["HTTPRoute canary<br/>new.example (app team)"]
    R1 -->|weight 50| W["Service web"]
    R1 -->|weight 50| A["Service api"]
```

Step through three of those ten requests for `new.example`:

```show
title: One route, two Services, picked per request
text: Simulated. Traefik runs on w1; api's pod and web-…-d2h5x on w2, web-…-sccdd on w1.
tables:
  "status after Task 2":
    columns: [object, condition]
    rows:
      - ["GatewayClass traefik", "Accepted=True"]
      - ["Gateway gw", "Programmed=True"]
      - ["HTTPRoute canary", "Accepted=True ResolvedRefs=True"]
  "client: answers so far":
    columns: [pod, requests]
    rows: []
simulate:
  - caption: "client sends GET / with Host: new.example to 198.51.100.11 port 80. The first leg is the same as in Part 1: leaf2 forwards it to w2, and kube-proxy on w2 passes it through the overlay to Traefik's pod on w1."
    send:
      - {path: [client, leaf2, w2], label: "GET new.example", color: "#e8590c", pdu: {proto: "HTTP request", Dst address: "198.51.100.11", Dst port: "80", Method: "GET", Path: "/", Host: "new.example"}, tag: [Host]}
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "→ traefik pod (VXLAN)", color: "#e8590c", at: 1.6}
  - caption: Gateway gw's listener on port 80 has HTTPRoute canary attached, and its hostname is new.example. Its one rule has two weighted backends, web 50 and api 50. For this request the weights pick api, and Traefik connects to api's pod on w2.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "GET / → api pod", color: "#2b8a3e"}
    ports: {w1:eth1: {text: "→ api (50)", tone: ok}}
    tables: {"client: answers so far": {set: [["api-6857bf8b8c-x2pvt", "1"]]}}
  - caption: The next request arrives the same way. This time the weights pick Service web, and Traefik picks one of its two pods, web-744959bc5c-d2h5x on w2.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "GET / → web pod", color: "#2b8a3e"}
    ports: {w1:eth1: {text: "→ web (50)", tone: ok}}
    tables: {"client: answers so far": {set: [["web-744959bc5c-d2h5x", "1"]]}}
  - caption: Another request picks web again, and this time its other pod, web-744959bc5c-sccdd, which runs on w1 next to Traefik, so the second leg never leaves w1. Over the ten requests the sample got 5 api, 3 and 2 web.
    ports: {w1:eth1: {text: "→ web (50)", tone: ok}}
    tables: {"client: answers so far": {set: [["api-6857bf8b8c-x2pvt", "5"], ["web-744959bc5c-d2h5x", "3"], ["web-744959bc5c-sccdd", "2"]]}}
```

### What happened

Each object reported its own status: the GatewayClass was **accepted** by Traefik's controller, the
Gateway **programmed** (a listener exists on Traefik's port 80), and the route **accepted** by that
Gateway, with its backends **resolved**. That status chain is how the Gateway API tells an app team
why a route doesn't work, something an Ingress can't do.

Ten requests split 5 to `api` and 5 to the
two `web` pods: weights pick a Service per request, then Traefik picks a pod within it. Weighted
routes are how teams run a canary release, a new version on a small share of traffic.

```quiz
question: "Which Gateway API object does an app team create to send new.example to its Services?"
choices:
  - text: "GatewayClass"
    why: "That names the implementation (Traefik) and is owned by the infrastructure provider."
  - text: "Gateway"
    why: "That is the listener (HTTP on port 80), owned by the platform team."
  - text: "HTTPRoute, attached to the Gateway with parentRefs"
    correct: true
    why: "Routes hold host names, rules and weighted backends, so app teams can change them without touching the proxy."
```

<details class="deeper"><summary>Going deeper: Gateway API status conditions and route matching rules</summary>

The Gateway API reports problems as **conditions** on each object, each with a `status` (`True` or `False`), a `reason` and a message. Reading them in order finds most faults.

| Object | Condition | `False` usually means |
|---|---|---|
| GatewayClass | `Accepted` | No controller claims this `controllerName` |
| Gateway | `Accepted`, `Programmed` | The listener config is invalid, or the proxy couldn't open the port or get an address |
| Gateway listener | `ResolvedRefs`, `Conflicted` | A missing TLS Secret, or two listeners with the same port and host name |
| HTTPRoute (per parent Gateway) | `Accepted` | The Gateway's `allowedRoutes` refuses this namespace, or no listener matches the host name |
| HTTPRoute | `ResolvedRefs` | A backend Service doesn't exist, or it is in another namespace without a `ReferenceGrant` allowing it |

**Which rule wins.** When several rules match one request, the specification orders them: an exact path match beats a prefix match; a longer prefix beats a shorter one; then a rule with a method match; then the one with more header matches; then more query-parameter matches. If two routes still tie, the older route (by creation time) wins, then alphabetical order of namespace and name.

**Weights.** `backendRefs` weights are relative, so 50/50 and 1/1 mean the same; a weight of 0 sends nothing to that backend. The split is per request, made by the proxy, so over ten requests 5/5 is expected but not guaranteed by every implementation.

</details>

## Part 3 — HTTPS at the Gateway: TLS termination

**Why.** Everything so far went over plain HTTP, so anyone on the path between client and the proxy
(leaf2, spine1, a tap on a link) could read every request and change the answers. Real sites use
HTTPS. The pods shouldn't each need a certificate and its private key: the platform team wants one
place that holds the keys, renews them, and lets the app teams keep serving plain HTTP inside the
cluster. That place is the proxy.

**How.** TLS ends at the proxy, in this order:

| Step | What happens |
|---|---|
| 1. ClientHello | after TCP to port 443, the client names the server it wants in clear text, in the Server Name Indication (SNI) extension (RFC 6066 §3) |
| 2. ServerHello, certificate | the proxy picks the certificate for that name; in TLS 1.3 it is sent encrypted, after the ServerHello |
| 3. Client checks | signed by a certificate authority (CA) the client trusts, still valid, and issued for the name asked for: the subjectAltName DNS entries (clients ignore the common name, CN, when those exist; RFC 6125 §6.4.4) |
| 4. Request | the HTTP request travels encrypted; the proxy decrypts it and matches host and path as in Part 2 |
| 5. Backend | the proxy opens its own plain HTTP connection to the pod |

The alternative to this **termination**, **passthrough**, forwards the encrypted bytes untouched, so
the proxy can only route on SNI; Gateway API v1.2.1 has it only for TLSRoute, in the experimental
channel, which this lab doesn't install.

In the Gateway API the platform team writes this into the Gateway as a second **listener**:

| Field | Value here | Meaning |
|---|---|---|
| `protocol` | `HTTPS` | TLS, then HTTP inside |
| `port` | `443` | the port the Gateway listens on; Traefik v3.3 matches it to an entry point with the same port |
| `hostname` | `secure.example` | only requests (SNI and `Host`) for this name use this listener |
| `tls.mode` | `Terminate` | the Gateway ends TLS (the default for HTTPS) |
| `tls.certificateRefs` | Secret `secure-example` | where the certificate and its private key are, as a Kubernetes Secret of type `kubernetes.io/tls` with the keys `tls.crt` and `tls.key` |

The app team's HTTPRoute attaches to that listener by name with `parentRefs: sectionName: https`.

Traefik as `/opt/pyite/traefik.yaml` installs it has one entry point, `web` on port 80, and its
Service has only port 80, so the task first adds an entry point `websecure` on `:443` and port 443.

```show
title: One HTTPS request through the Gateway
text: Simulated. The listeners come from the Gateway in Task 3. Traefik runs on w1, as in Part 1; the first leg enters at w2 and crosses the overlay as before.
tables:
  "Gateway gw: listeners":
    columns: [listener, port, protocol, hostname, certificate]
    rows:
      - [http, "80", HTTP, any, —]
      - [https, "443", HTTPS, secure.example, Secret secure-example]
simulate:
  - caption: client opens TCP to 198.51.100.11 port 443. leaf2 sends it to w2, and kube-proxy on w2 passes it through the overlay to Traefik's pod on w1, now on Traefik's new websecure entry point.
    send:
      - {path: [client, leaf2, w2], label: "SYN → .100.11:443", color: "#1c7ed6"}
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "SYN → traefik:443 (VXLAN)", color: "#1c7ed6", at: 1.6}
  - caption: "client starts TLS. Its ClientHello names the server in clear text: SNI secure.example. That picks listener https and its certificate."
    send:
      - {path: [client, leaf2, w2], label: "ClientHello", color: "#1c7ed6", pdu: {proto: "TLS ClientHello", SNI: "secure.example"}, tag: [SNI]}
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "ClientHello (VXLAN)", color: "#1c7ed6", at: 1.6}
  - caption: Traefik answers with its ServerHello and the certificate from Secret secure-example. client checks the name in the certificate against secure.example and whether it trusts the signer.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "ServerHello, certificate (VXLAN)", color: "#c2255c"}
      - {path: [w2, leaf2, client], label: "ServerHello, certificate", color: "#c2255c", at: 1.6, pdu: {proto: "TLS certificate", Subject: "CN=secure.example", subjectAltName: "DNS:secure.example"}}
  - caption: "The request now travels encrypted: nobody on leaf2 or spine1 can read GET / or Host: secure.example. Traefik decrypts it and finds HTTPRoute secure, attached to listener https."
    send:
      - {path: [client, leaf2, w2], label: "encrypted GET /", color: "#e8590c"}
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "encrypted GET / (VXLAN)", color: "#e8590c", at: 1.6}
  - caption: Traefik opens its own plain HTTP connection to a web pod, as in Part 2. TLS ended at Traefik; the answer goes back to client encrypted again.
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "plain GET / → web pod", color: "#2b8a3e"}
```

**Predict.** Once Task 3 is done, client fetches `https://secure.example/` the first time without
telling curl anything about the certificate. Will it get the page, a TLS error, or a 404? And what
does a plain `http://198.51.100.11/` request with `Host: secure.example` get?

**Task 3.** Open port 443 on Traefik, make a certificate for `secure.example`, store it as a Secret,
and add an HTTPS listener and a route to Gateway `gw`. First the entry point and the Service port:

```bash on:cp
kubectl -n traefik patch deployment traefik --type json -p '[
  {"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--entrypoints.websecure.address=:443"},
  {"op":"add","path":"/spec/template/spec/containers/0/ports/-","value":{"name":"websecure","containerPort":443}}]'
kubectl -n traefik patch service traefik --type json -p '[
  {"op":"add","path":"/spec/ports/-","value":{"name":"websecure","port":443,"targetPort":443,"protocol":"TCP"}}]'
kubectl -n traefik rollout status deployment/traefik
kubectl -n traefik get svc traefik
```

| Argument | Meaning |
|---|---|
| `--type json` | the patch is a JavaScript Object Notation (JSON) Patch (RFC 6902): a list of operations, each with an `op`, a `path` into the object and a `value` |
| `"op":"add"`, path ending in `/-` | append to the end of that list, so the arguments and ports keep what they had and gain one entry each |
| why not the default patch | a strategic merge patch (as in `platform-kubernetes-bgp-fabric`) replaces a container's whole `args` list, so it would have to repeat every argument |
| `rollout status` | wait for the new Traefik pod the changed Deployment starts |

```text
NAME      TYPE           CLUSTER-IP      EXTERNAL-IP     PORT(S)                      AGE
traefik   LoadBalancer   10.43.160.144   198.51.100.11   80:31317/TCP,443:30175/TCP   3m29s
```

Now the certificate. A real site gets one from a public CA; here you make a **self-signed** one, a
certificate that signs itself, so only clients that are told to trust it will:

```bash on:cp
mkdir -p /root/tls
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 \
  -subj /CN=secure.example -addext subjectAltName=DNS:secure.example \
  -keyout /root/tls/secure.example.key -out /root/tls/secure.example.crt
openssl x509 -in /root/tls/secure.example.crt -noout -subject -issuer -ext subjectAltName
kubectl create secret tls secure-example --cert=/root/tls/secure.example.crt --key=/root/tls/secure.example.key
```

| Argument | Meaning |
|---|---|
| `req -x509` | `openssl req` normally writes a certificate request for a CA to sign; `-x509` makes it write a self-signed certificate instead |
| `-newkey ec -pkeyopt ec_paramgen_curve:P-256` | make a new elliptic-curve key pair on the P-256 curve |
| `-nodes` | don't encrypt the private key with a passphrase (OpenSSL 3 also calls it `-noenc`), so Traefik can read it |
| `-days 30` | valid for 30 days from now |
| `-subj /CN=secure.example` | the subject: common name `secure.example` |
| `-addext subjectAltName=DNS:secure.example` | the name clients actually check |
| `-keyout` / `-out` | where the private key and the certificate go |
| `x509 -noout -subject -issuer -ext subjectAltName` | print those fields of the certificate instead of the certificate itself |
| `create secret tls … --cert … --key …` | a Secret of type `kubernetes.io/tls` with the two files as `tls.crt` and `tls.key` |

```text
subject=CN=secure.example
issuer=CN=secure.example
X509v3 Subject Alternative Name: 
    DNS:secure.example
```

For a self-signed certificate the issuer is the subject itself. Now the Gateway, with both listeners
(applying it again replaces the listener list), and the route:

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: gw
spec:
  gatewayClassName: traefik
  listeners:
    - {name: http, protocol: HTTP, port: 80}
    - name: https
      protocol: HTTPS
      port: 443
      hostname: secure.example
      tls:
        mode: Terminate
        certificateRefs:
          - {kind: Secret, name: secure-example}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: secure
spec:
  parentRefs:
    - {name: gw, sectionName: https}
  hostnames: [secure.example]
  rules:
    - backendRefs:
        - {name: web, port: 80}
YAML
kubectl get gateway gw -o jsonpath='{range .status.listeners[*]}{.name}: {range .conditions[*]}{.type}={.status} {end}{"\n"}{end}'
```

The last command prints each listener's conditions, one line per listener (the same `range` template
as in Part 2, one level deeper).

```text
http: Accepted=True ResolvedRefs=True Programmed=True 
https: Accepted=True ResolvedRefs=True Programmed=True 
```

**Observe.** From client, first without telling curl anything about the certificate:

| Argument | Meaning |
|---|---|
| `--resolve secure.example:443:198.51.100.11` | use that address for that name and port, so the Uniform Resource Locator (URL), the SNI and the `Host` header all say `secure.example` |
| `-sS` | no progress meter, but still print an error |
| `openssl s_client -connect 198.51.100.11:443 -servername secure.example` | a TLS client that connects there and sends that SNI |
| `</dev/null` | end the session right after the handshake |
| `\| openssl x509 -noout -subject …` | print the received certificate's fields |
| `--cacert FILE` | trust the certificates in FILE instead of the system's list |

```bash on:client
curl -sS -m3 --resolve secure.example:443:198.51.100.11 https://secure.example/
```

```text
curl: (60) SSL certificate problem: self-signed certificate
More details here: https://curl.se/docs/sslcerts.html
…
```

curl refuses: nothing it trusts signed this certificate. Look at what the server sent:

```bash on:client
openssl s_client -connect 198.51.100.11:443 -servername secure.example </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -ext subjectAltName
```

```text
subject=CN=secure.example
issuer=CN=secure.example
X509v3 Subject Alternative Name: 
    DNS:secure.example
```

It is the certificate you made on cp. You made it a minute ago, so you may save it and trust it:

```bash on:client
openssl s_client -connect 198.51.100.11:443 -servername secure.example </dev/null 2>/dev/null | openssl x509 >/tmp/secure.example.pem
curl -s -m3 --cacert /tmp/secure.example.pem --resolve secure.example:443:198.51.100.11 https://secure.example/
curl -s -m3 -o /dev/null -w '%{http_code}\n' -H 'Host: secure.example' http://198.51.100.11/
```

```text
web-7d464b4884-rfjm8
404
```

### What happened

The Gateway's `https` listener uses Traefik's new entry point because the ports match. For SNI
`secure.example` Traefik served the certificate from Secret `secure-example`, decrypted the request
and sent it to a `web` pod over plain HTTP.

The first curl failed on purpose: TLS protects you only if
the client checks the certificate, and a self-signed one passes only where someone chose to trust it.
The plain HTTP request for `secure.example` got a 404: route `secure` is attached only to the `https`
listener, so the name exists only over HTTPS.

<details class="deeper"><summary>Going deeper: why trusting the certificate you were handed was fine here, and an HTTP redirect</summary>

Saving the certificate a server hands you and then trusting it is safe only because you created it a
minute ago and know it is the right one. Anyone in the path could have handed you theirs. Real clients
get the CA's certificate through a channel an attacker doesn't control (the operating system's trust
store, or your configuration management), and production certificates come from a CA.

To send plain-HTTP visitors to HTTPS instead of a 404, add one more HTTPRoute on the `http` listener
with a `RequestRedirect` filter (scheme `https`), as the Gateway API's redirect guide shows.

</details>

```quiz
question: "client's first curl to https://secure.example/ fails although Traefik served the right certificate. Why?"
choices:
  - text: "The certificate is self-signed, so no CA client trusts has signed it"
    correct: true
    why: "curl checks the signer against its trust store; with --cacert pointing at this certificate the same request succeeds."
  - text: "The SNI didn't match the listener's hostname"
    why: "--resolve keeps the URL's name, so the SNI was secure.example; openssl s_client got the secure.example certificate."
  - text: "Traefik can't talk plain HTTP to the web pods"
    why: "It does exactly that after terminating TLS; the failure happened in the handshake, before any request."
```

```quiz
question: "Where does the HTTP request travel in clear text in this lab after Task 3?"
choices:
  - text: "Nowhere: it is encrypted all the way to the web pod"
    why: "TLS ends at the Gateway (mode Terminate); Traefik's second connection to the pod is plain HTTP."
  - text: "Only between Traefik on w1 and the web pod"
    correct: true
    why: "From client to Traefik it is inside TLS; Traefik decrypts it and opens a plain HTTP connection to the pod."
  - text: "Between client and leaf2, before the TLS session starts"
    why: "The TLS handshake happens before the request is sent; only the SNI name in the ClientHello is in clear."
```

<details class="deeper"><summary>Going deeper: the same TLS with an Ingress, and certificates that renew themselves</summary>

**TLS on an Ingress.** An Ingress has a `spec.tls` list: host names plus the `secretName` of a
`kubernetes.io/tls` Secret with `tls.crt` and `tls.key`. The Kubernetes documentation says the Ingress
resource supports a single TLS port, 443, and assumes termination at the ingress point, with plain
traffic to the Service and its pods; several hosts share that port, told apart by SNI.

Which port and
entry point serve it is up to the controller (Traefik attaches an Ingress to its default entry points
unless an annotation names others). The
Gateway API instead puts port, protocol and certificate on the listener, written by the platform team.

**Who holds the key.** The Secret is readable by everyone who may read Secrets in its namespace, and
by the controller (Traefik's ClusterRole in `/opt/pyite/traefik.yaml` lets it read Secrets in every
namespace). Keep TLS Secrets in a namespace few people can read; the Gateway API lets a Gateway use a
Secret from another namespace only when that namespace allows it with a `ReferenceGrant`.

**Renewal.** Certificates expire (this one after 30 days). In clusters the usual answer is a
controller such as cert-manager, which requests certificates from a CA, writes them into the Secret
and renews them before they expire; the proxy picks up the new Secret by itself.

</details>

## Part 4 — Which controller, which path: IngressClass and pathType

**Why.** A cluster can run several ingress controllers (an internal one and an internet-facing one),
so each Ingress must say whose it is. And when one host name serves several applications, the path
decides: `/api` for one team, `/shop/...` for another.

**How.** An **IngressClass** is a cluster-wide object naming a controller (`spec.controller`). This
lab's `/opt/pyite/traefik.yaml` creates IngressClass `traefik` with controller
`traefik.io/ingress-controller`. An Ingress picks its class with `spec.ingressClassName`.

If you set
the annotation `ingressclass.kubernetes.io/is-default-class: "true"` on one IngressClass, new
Ingresses created without `ingressClassName` get that class written into them by the API server's
admission control; with more than one default class, such Ingresses are refused until only one is left.

Each path has a **pathType**:

| pathType | Rule in the Kubernetes specification | `/shop` matches |
|---|---|---|
| `Exact` | the whole path, exactly, case-sensitive | `/shop` only, not `/shop/` |
| `Prefix` | element by element, split at `/`: every element of the rule's path must equal the request's element in that place | `/shop`, `/shop/`, `/shop/cart`, but not `/shopping` |
| `ImplementationSpecific` | whatever the IngressClass's controller decides | depends on the controller |

When several paths match, the longest wins, and on a tie `Exact` beats `Prefix`. In this Part a new
app `files` answers on a few paths, and Ingress `paths` sends `paths.example` to it with one rule of
each type:

```show
title: Two path rules against five requests, by the specification
text: Simulated, following the Kubernetes Ingress specification's matching rules for Ingress paths (Task 4). The lab's own answers come in the Observe step.
tables:
  "Ingress paths (host paths.example)":
    columns: [path, pathType, backend]
    rows:
      - [/api, Exact, files]
      - [/shop, Prefix, files]
  "spec: does a rule match?":
    columns: [request, rule, matches]
    rows: []
simulate:
  - caption: "GET /api: equal to the Exact rule's path, so it matches."
    send:
      - {path: [client, leaf2, w2], label: "GET /api", color: "#e8590c"}
    tables: {"spec: does a rule match?": {set: [[/api, "/api Exact", "yes"]]}}
  - caption: "GET /api/v1: not equal to /api, and the Exact rule matches nothing else. No rule, so the controller's 404."
    send:
      - {path: [client, leaf2, w2], label: "GET /api/v1", color: "#e8590c"}
    tables: {"spec: does a rule match?": {set: [[/api/v1, "—", "no"]]}}
  - caption: "GET /shop/cart: split into elements shop, cart. The Prefix rule's only element, shop, equals the first one, so it matches."
    send:
      - {path: [client, leaf2, w2], label: "GET /shop/cart", color: "#e8590c"}
    tables: {"spec: does a rule match?": {set: [[/shop/cart, "/shop Prefix", "yes"]]}}
  - caption: "GET /shopping: one element, shopping, which isn't shop. By the specification no rule matches, although the text begins with /shop."
    send:
      - {path: [client, leaf2, w2], label: "GET /shopping", color: "#e8590c"}
    tables: {"spec: does a rule match?": {set: [[/shopping, "—", "no (element shopping ≠ shop)"]]}}
```

**Predict.** Traefik v3.3.4 turns an `Exact` path into its `Path` matcher and a `Prefix` path into its
`PathPrefix` matcher. Will `/shopping` on `paths.example` reach `files`, as a plain text prefix would,
or get a 404, as the specification says?

**Task 4.** Make IngressClass `traefik` the default, start app `files` with its Service, and create
Ingress `paths` for `paths.example` **without** `ingressClassName`:

```bash on:cp
kubectl annotate ingressclass traefik ingressclass.kubernetes.io/is-default-class=true
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: files
spec:
  replicas: 1
  selector:
    matchLabels: {app: files}
  template:
    metadata:
      labels: {app: files}
    spec:
      containers:
        - name: files
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www/shop && echo 'files /api' >/www/api && echo 'files /shop/cart' >/www/shop/cart && echo 'files /shopping' >/www/shopping && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: files
spec:
  selector: {app: files}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: paths
spec:
  rules:
    - host: paths.example
      http:
        paths:
          - {path: /api, pathType: Exact, backend: {service: {name: files, port: {number: 80}}}}
          - {path: /shop, pathType: Prefix, backend: {service: {name: files, port: {number: 80}}}}
YAML
kubectl rollout status deployment/files
kubectl get ingressclass
kubectl get ingress paths -o jsonpath='{.spec.ingressClassName}'; echo
```

| Command or argument | Meaning |
|---|---|
| `kubectl annotate ingressclass traefik key=value` | add an annotation to that object |
| `httpd -f -p 80 -h /www` | BusyBox's web server: stay in the foreground (`-f`, the container's main process), port 80, serve `/www` |
| the files | each holds its own path, so an answer names the file; `/shopping` exists on purpose, so only the proxy can answer 404 for it |

```text
NAME                CONTROLLER                      PARAMETERS   AGE
traefik (default)   traefik.io/ingress-controller   <none>       7m21s
traefik
```

**Observe.** Ask for five paths on `paths.example`. `printf '%s ' $p` prints the path before each
answer:

```bash on:client
for p in /api /api/ /api/v1 /shop/cart /shopping; do printf '%s ' $p; curl -s -m3 -H 'Host: paths.example' http://198.51.100.11$p; done
```

```text
/api files /api
/api/ 404 page not found
/api/v1 404 page not found
/shop/cart files /shop/cart
/shopping files /shopping
```

### What happened

The Ingress has `ingressClassName: traefik` although you never wrote it: the API server filled it in
at creation, from the default class (existing Ingresses are not changed). `Exact` behaved as the
specification says: `/api` reached `files`, `/api/` and `/api/v1` got Traefik's own `404 page not
found`. `Prefix` matched `/shop/cart`, and also `/shopping`, which the specification forbids (its own
example: `/aaa/bbb` does not match `/aaa/bbbxyz`).

That is Traefik v3.3.4, not Kubernetes: it builds a `Prefix` path into `PathPrefix(`/shop`)`, a plain
string-prefix test. Read what your controller does with a path before you rely on it, and test the
edges, as you just did. Part 5 shows the Gateway API route doing it by the book.

```quiz
question: "Ingress paths has a single rule /api with pathType Exact. What does a request for /api/v1 on paths.example get?"
choices:
  - text: "The files app, because /api/v1 starts with /api"
    why: "That would be a prefix rule; Exact matches only the path /api itself."
  - text: "Traefik's own 404, because no rule matches"
    correct: true
    why: "Exact compares the whole path, so /api/v1 matches no rule of paths.example and the proxy answers 404 itself."
  - text: "A redirect to /api"
    why: "The Ingress API has no redirects (only controller-specific annotations add them); the request matches a rule or it doesn't."
```

```quiz
question: "Two IngressClasses in a cluster both carry is-default-class true. What happens to a new Ingress with no ingressClassName?"
choices:
  - text: "The API server refuses to create it until only one class is the default"
    correct: true
    why: "The admission controller can't pick one default, so it rejects such Ingresses."
  - text: "Both controllers serve it"
    why: "The class is written into the Ingress at creation, and it can name only one class."
  - text: "It is created with no class, and no controller serves it"
    why: "That is what happens with no default class at all (unless a controller serves class-less Ingresses)."
```

## Part 5 — Ingress or Gateway API?

**Why.** For a new cluster you have to pick one API, and in an old one you have to read both. The
differences decide who may change what, which features are portable between controllers, and how you
find out why a route doesn't work.

**How.** Side by side, for the versions in this lab (Kubernetes 1.37's `networking.k8s.io/v1`
Ingress, Gateway API v1.2.1 standard channel, Traefik v3.3.4):

| | Ingress | Gateway API |
|---|---|---|
| Objects | one `Ingress` (plus a cluster-wide `IngressClass`) | `GatewayClass`, `Gateway`, `HTTPRoute` (and `GRPCRoute`), `ReferenceGrant` |
| Who writes what | one object holds addresses, TLS and routes | provider: GatewayClass; platform team: Gateway (listeners, ports, certificates); app team: routes |
| Ports and protocols | HTTP and HTTPS; TLS on port 443 only; the controller decides its ports | each listener names its port and protocol (HTTP, HTTPS; in v1.2.1 TLS, TCP and User Datagram Protocol (UDP) routes only in the experimental channel) |
| Matching | host, path (`Exact`, `Prefix`, `ImplementationSpecific`) | host, path (`Exact`, `PathPrefix`, `RegularExpression`), headers, query parameters, method |
| Weights, header changes, redirects | not in the API: controller-specific annotations | in the API: `backendRefs` weights, filters |
| Status | the load balancer address only | conditions on every object (`Accepted`, `Programmed`, `ResolvedRefs`) |
| Other namespaces | backends in the Ingress's own namespace | a listener's `allowedRoutes` says which namespaces' routes may attach; backends and Secrets in another namespace need a `ReferenceGrant` there |
| Future | frozen: generally available, no new features | still developed; releases add features and channels |

The Gateway API's `PathPrefix` is defined as "semantically equivalent" to Ingress's `Prefix`. Traefik
v3.3.4's Gateway provider builds it as `Path(`/shop`) || PathPrefix(`/shop/`)`: the path itself, or
anything below it with a `/`, which is the element rule.

```show
title: The same prefix rule, two translations in Traefik v3.3.4
text: Simulated. How Traefik v3.3.4 turns each object's /shop prefix rule into its own matcher (from its source), and what each matcher does with /shopping.
tables:
  "Traefik's matcher for the /shop prefix rule":
    columns: [object, host, Traefik rule]
    rows:
      - ["Ingress paths (Prefix)", paths.example, "PathPrefix(`/shop`)"]
      - ["HTTPRoute paths-gw (PathPrefix)", paths-gw.example, "Path(`/shop`) || PathPrefix(`/shop/`)"]
simulate:
  - caption: "GET /shopping for paths.example. PathPrefix(`/shop`) is a string test: /shopping begins with /shop, so it matches, and files answers."
    send:
      - {path: [client, leaf2, w2], label: "GET /shopping (paths.example)", color: "#e8590c"}
  - caption: "GET /shopping for paths-gw.example. /shopping isn't /shop and doesn't begin with /shop/, so neither half matches: Traefik's 404."
    send:
      - {path: [client, leaf2, w2], label: "GET /shopping (paths-gw.example)", color: "#c92a2a"}
  - caption: "GET /shop/cart for paths-gw.example begins with /shop/, so the second half matches, and files answers, as it did for the Ingress."
    send:
      - {path: [client, leaf2, w2], label: "GET /shop/cart (paths-gw.example)", color: "#2b8a3e"}
```

**Predict.** With the same two rules as an HTTPRoute, which of `/api`, `/shop/cart` and `/shopping`
will reach `files` on `paths-gw.example`?

**Task 5.** Write the rules of Ingress `paths` as HTTPRoute `paths-gw`, for host `paths-gw.example`
on the Gateway's `http` listener:

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: paths-gw
spec:
  parentRefs:
    - {name: gw, sectionName: http}
  hostnames: [paths-gw.example]
  rules:
    - matches:
        - path: {type: Exact, value: /api}
      backendRefs:
        - {name: files, port: 80}
    - matches:
        - path: {type: PathPrefix, value: /shop}
      backendRefs:
        - {name: files, port: 80}
YAML
kubectl get httproute paths-gw -o jsonpath='{range .status.parents[0].conditions[*]}{.type}={.status} {end}'; echo
```

Each rule has a list of `matches` (a request matching any of them uses the rule) and its
`backendRefs`. A path match has a `type` and a `value`; a match can also list headers, query
parameters and a method, all of which must hold.

```text
Accepted=True ResolvedRefs=True 
```

**Observe.** The same five paths, now for `paths-gw.example`:

```bash on:client
for p in /api /api/ /api/v1 /shop/cart /shopping; do printf '%s ' $p; curl -s -m3 -H 'Host: paths-gw.example' http://198.51.100.11$p; done
```

```text
/api files /api
/api/ 404 page not found
/api/v1 404 page not found
/shop/cart files /shop/cart
/shopping 404 page not found
```

### What happened

`Exact` gave the same answers as the Ingress. The prefix rule differed: the HTTPRoute matched
`/shop/cart` but not `/shopping`, as both specifications say. Same proxy, same backend, two answers,
because each Traefik provider translates its API in its own code.

The route also reported its own
status, which an Ingress can't. For new work the Kubernetes project recommends the Gateway API;
Ingress remains everywhere. When you move an Ingress to a route, test the edges of every path.

```quiz
question: "On paths-gw.example, why does /shopping get a 404 while /shop/cart reaches files?"
choices:
  - text: "PathPrefix /shop matches whole path elements: /shop/cart begins with the element shop, /shopping is a different element"
    correct: true
    why: "Traefik builds it as Path(/shop) or PathPrefix(/shop/), so only /shop itself and paths below /shop/ match."
  - text: "The HTTPRoute isn't attached to the http listener"
    why: "Then /shop/cart and /api would get a 404 too; the route is Accepted and they reach files."
  - text: "files has no /shopping file"
    why: "It does: the Deployment writes /www/shopping, and the Ingress in Part 4 reached it."
```

```quiz
question: "An app team needs to send 10 % of new.example to a new version. Where does that live in each API?"
choices:
  - text: "In both, in the core fields of the object"
    why: "Ingress has no weights in its API."
  - text: "Ingress: a controller-specific annotation; Gateway API: backendRefs weights in the HTTPRoute"
    correct: true
    why: "Ingress standardized only host and path; weights are part of HTTPRoute (Part 2)."
  - text: "Only in the Gateway, owned by the platform team"
    why: "Weights are in the route, so the app team can change them without touching the Gateway."
```

<details class="deeper"><summary>Going deeper: when the backend is a virtual machine (KubeVirt)</summary>

Some applications don't fit in a container: an old appliance, a Windows server, something needing its
own kernel. **KubeVirt** runs them as virtual machines (VMs) that Kubernetes schedules like pods, so
they can sit behind the same Services, Ingresses and routes as everything in this lab. It isn't
hands-on here.

Each VM runs inside an ordinary pod of its own, a `virt-launcher` pod. The
Container Network Interface (CNI) plugin gives that pod its `eth0` and address exactly as in
`platform-kubernetes-pods`, and a **binding** connects the VM's virtual network card to the pod's
network:

| Binding | How the VM is connected | The VM's own address |
|---|---|---|
| bridge | the pod's IPv4 address is handed to the VM over the Dynamic Host Configuration Protocol (DHCPv4), so the guest must use DHCP | the pod address itself |
| masquerade | the VM sits on a private network inside the pod (its range set by `vmNetworkCIDR`), and Network Address Translation (NAT) translates between it and the pod's address | private; the cluster sees the pod address |

When a VM's specification names no interface, KubeVirt connects it to the pod network with a
**bridge** binding. The KubeVirt user guide notes that live migration is not allowed with a bridge
binding on the pod network (the address belongs to one pod on one node), and suggests changing the
interface to masquerade if bridge's limits affect you. Either way, to the cluster the VM is one more
pod with one address, and a Service selects it like any other.

</details>

## Implementation notes

- k3s normally installs Traefik itself through a Helm chart; this lab starts k3s with
  `--disable traefik` and installs a plain manifest instead, so you can see every object.
- Traefik v3.3.4, the version in this lab's image, serves Ingress and Gateway API from the same
  process. Its Gateway listeners match its entry points by port: the Gateway's `port: 80` is the `web`
  entry point on `:80`, and `port: 443` the `websecure` entry point Task 3 adds on `:443`.
- Gateway API v1.2.1's standard channel (installed here) holds GatewayClass, Gateway, HTTPRoute,
  GRPCRoute and ReferenceGrant; TCPRoute, TLSRoute and UDPRoute are
  experimental, and Traefik v3.3 serves TCPRoute and TLSRoute only with `experimentalChannel`. v1.5.0
  moved TLSRoute to the standard channel; the image's v1.6.3 copy in `/opt/pyite/gateway-api/` is for
  other labs.
- Traefik v3.3.4's Ingress provider matches `pathType: Prefix` as a string prefix (Part 4), unlike the
  Kubernetes specification; its Gateway provider matches `PathPrefix` by path element (Part 5).
## Summary

- A Layer 7 proxy reads each request, so one address can serve many applications. Every request here went to the same address, and the host name chose the backend.
- Each request is two connections: client to Traefik, then Traefik to a pod. A name that no rule matches gets a 404 from Traefik, not a refused connection.
- An Ingress is only a list of rules. A controller has to watch it, and its class says which controller that is.
- The Gateway API splits the work into a GatewayClass, a Gateway and an HTTPRoute, each with a different owner, and each object reports its own status.
- Weights in an HTTPRoute split requests between Services. Ingress has no field for that.
- With termination, the proxy holds the certificate and key, decrypts, and sends plain HTTP to the pod. A client accepts the certificate only if it trusts the signer.
- An exact path matches only itself. Traefik v3.3.4 matched an Ingress prefix as plain text and an HTTPRoute prefix by whole path elements, so the same rule gave two answers.
- The Ingress API is frozen and the Kubernetes project recommends the Gateway API, but you will still meet both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Reverse proxy | A server that ends the client's connection, reads the request and opens a second connection to a backend | Concepts for this lab |
| Ingress | An object that maps host names and paths to Services | Concepts for this lab |
| Ingress controller | The program that watches Ingress objects and configures a proxy from them | Concepts for this lab |
| IngressClass | A cluster-wide object that names a controller, so an Ingress can say whose it is | Part 4 — Which controller, which path: IngressClass and pathType |
| Path type | The rule for comparing a request's path with the path in an Ingress | Part 4 — Which controller, which path: IngressClass and pathType |
| GatewayClass | The object that names an implementation of the Gateway API | Concepts for this lab |
| Gateway | The object that describes a proxy's listeners | Concepts for this lab |
| HTTPRoute | The object that sends host names and paths to weighted backends, attached to a Gateway | Concepts for this lab |
| Listener | One port and protocol on a Gateway, with an optional host name and certificate | Part 3 — HTTPS at the Gateway: TLS termination |
| TLS termination | Ending the encrypted session at the proxy, which then talks plain HTTP to the pod | Concepts for this lab |
| SNI | The server name a client sends in clear text when it starts TLS | Part 3 — HTTPS at the Gateway: TLS termination |
| Self-signed certificate | A certificate signed with its own key, trusted only where someone chose to trust it | Part 3 — HTTPS at the Gateway: TLS termination |

## Verify
```console
labctl check platform-kubernetes-ingress
```

## Security lens

- The ingress controller reads Secrets and routes for the whole cluster; a compromised Traefik pod
  can read every certificate key it serves. Its permissions are in `/opt/pyite/traefik.yaml`.
- Anyone who can create an Ingress or HTTPRoute can claim a host name another team uses. Notice it:
  `kubectl get ingress,httproute -A` and look for the same host in two namespaces.
- Stop it: the Gateway API's `allowedRoutes` on a listener limits which namespaces may attach
  routes, and HTTPS listeners with certificates keep the `Host` header (and everything else) from
  being read or changed on the way.
- A path rule that matches more than you meant (Part 4) can expose an internal path under a public
  prefix. Test the edges of every path rule, and prefer the most specific rule.

## Further consideration

1. Ingress traffic here can cross the fabric three times (leaf2 → w2, w2 → Traefik on w1, w1 →
   the pod on w2). How would `externalTrafficPolicy: Local` on Traefik's Service, or a Traefik pod
   on every node, change that?
2. Layer 7 routing lets you split by weight, header or path. What does the proxy then need to know
   that a Layer 4 load balancer never did, and what new single point of failure have you added?
3. TLS ends at Traefik, and the second leg to the pod is plain HTTP across the fabric. When would you
   want that leg encrypted too, and what would the proxy and the pods then need?
4. You inherit a cluster with fifty Ingresses that use controller-specific annotations. What would
   you check, per Ingress, before moving them to HTTPRoutes?
## Reference
- [Kubernetes: Ingress](https://kubernetes.io/docs/concepts/services-networking/ingress/): rules, ingressClassName, controllers (Part 1); the Ingress API is frozen and Gateway is recommended (Concepts, Part 5); path types, the matching examples and "longest path, then Exact" (Part 4); default IngressClass and the two-default rule (Part 4); TLS on port 443 only, terminated at the ingress point, hosts told apart by SNI (Part 3)
- [Kubernetes: admission controllers, DefaultIngressClass](https://kubernetes.io/docs/reference/access-authn-authz/admission-controllers/#defaultingressclass): the API server writes the default class into new Ingresses (Part 4)
- [Gateway API `apis/v1/httproute_types.go`](https://github.com/kubernetes-sigs/gateway-api/blob/main/apis/v1/httproute_types.go) and [`shared_types.go`](https://github.com/kubernetes-sigs/gateway-api/blob/main/apis/v1/shared_types.go): match precedence and tie-breaks, `backendRefs` weights (relative, 0 sends nothing) (Going deeper).
- [Gateway API v1.2.1 `httproute_types.go`](https://github.com/kubernetes-sigs/gateway-api/blob/v1.2.1/apis/v1/httproute_types.go): path match types Exact, PathPrefix (element by element, "semantically equivalent" to Ingress Prefix), RegularExpression; header, query parameter and method matches (Parts 4–5)
- [Gateway API v1.2.1 `gateway_types.go`](https://github.com/kubernetes-sigs/gateway-api/blob/v1.2.1/apis/v1/gateway_types.go): listener hostname, TLS modes Terminate and Passthrough, certificateRefs (Part 3)
- [Gateway API v1.2.1 standard-install.yaml](https://github.com/kubernetes-sigs/gateway-api/releases/tag/v1.2.1): the standard channel's CRDs in that release (Implementation notes)
- [Gateway API v1.5.0 release notes](https://github.com/kubernetes-sigs/gateway-api/releases/tag/v1.5.0): TLSRoute graduated to the standard channel as `v1` (Implementation notes)
- [Gateway API](https://gateway-api.sigs.k8s.io/): roles, GatewayClass, Gateway, HTTPRoute, status conditions (Part 2)
- [Gateway API: HTTPS listeners and TLS](https://gateway-api.sigs.k8s.io/guides/user-guides/tls/): listeners with certificateRefs, Terminate and Passthrough, ReferenceGrant for Secrets in other namespaces (Part 3)
- [Traefik v3.3: Kubernetes Gateway provider](https://doc.traefik.io/traefik/v3.3/providers/kubernetes-gateway/): supports Gateway API v1.2.1 standard; `experimentalChannel` for TCPRoute and TLSRoute (Concepts, Implementation notes)
- [Traefik v3.3: Gateway API routing](https://doc.traefik.io/traefik/v3.3/routing/providers/kubernetes-gateway/): listener ports must match entry point ports; an HTTPS listener with certificateRefs (Part 3)
- [Traefik v3.3: entry points](https://doc.traefik.io/traefik/v3.3/routing/entrypoints/): `forwardedHeaders.trustedIPs` and `insecure`, `proxyProtocol` versions 1 and 2 and its `trustedIPs` (Going deeper, Part 1)
- [Traefik v3.3.4 `pkg/provider/kubernetes/ingress/kubernetes.go`](https://github.com/traefik/traefik/blob/v3.3.4/pkg/provider/kubernetes/ingress/kubernetes.go): Exact becomes `Path`, Prefix falls to `PathPrefix` (Part 4)
- [Traefik v3.3.4 `pkg/muxer/http/matcher.go`](https://github.com/traefik/traefik/blob/v3.3.4/pkg/muxer/http/matcher.go): `PathPrefix` is a string-prefix test, `Path` an equality test (Parts 4–5)
- [Traefik v3.3.4 `pkg/provider/kubernetes/gateway/httproute.go`](https://github.com/traefik/traefik/blob/v3.3.4/pkg/provider/kubernetes/gateway/httproute.go): HTTPRoute PathPrefix becomes `Path(p) || PathPrefix(p/)` (Part 5)
- [Traefik: Kubernetes Ingress provider](https://doc.traefik.io/traefik/v3.3/providers/kubernetes-ingress/): the controller used (Part 1)
- [Gateway API: HTTP redirects and rewrites](https://gateway-api.sigs.k8s.io/guides/user-guides/http-redirect-rewrite/): the `RequestRedirect` filter, HTTP to HTTPS (Part 3)
- [cert-manager](https://cert-manager.io/docs/): creates TLS certificates for workloads, keeps them in Secrets and renews them before they expire (Going deeper, Part 3)
- [Kubernetes API: IngressServiceBackend](https://kubernetes.io/docs/reference/kubernetes-api/service-resources/ingress-v1/): the backend Service must be in the Ingress's namespace (Part 5)
- [HAProxy: the PROXY protocol](https://www.haproxy.org/download/3.1/doc/proxy-protocol.txt): a text line (v1) or binary block (v2) at the start of the connection (Going deeper, Part 1)
- [RFC 9110 §7.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.2): the HTTP Host header (Part 1)
- [RFC 7239](https://www.rfc-editor.org/rfc/rfc7239.html): the `Forwarded` header (Going deeper, Part 1)
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): Server Name Indication (Part 3)
- [RFC 8446 §2](https://www.rfc-editor.org/rfc/rfc8446.html#section-2): the TLS 1.3 handshake, the certificate sent encrypted after ServerHello (Part 3)
- [RFC 6125 §6.4.4](https://www.rfc-editor.org/rfc/rfc6125.html#section-6.4.4): clients check DNS subjectAltNames, not the CN, when present (Part 3)
- [RFC 6902](https://www.rfc-editor.org/rfc/rfc6902.html): JSON Patch operations, `-` to append to an array (Part 3)
- [kubectl patch](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_patch/): `--type json` (Part 3)
- [openssl-req(1)](https://docs.openssl.org/3.0/man1/openssl-req/), [openssl-x509(1)](https://docs.openssl.org/3.0/man1/openssl-x509/), [openssl-s_client(1)](https://docs.openssl.org/3.0/man1/openssl-s_client/): the arguments used in Part 3
- [curl(1)](https://curl.se/docs/manpage.html): `--resolve`, `--cacert`, `-H`, `-w`, `-sS` (Parts 1, 3, 4)
- [kubectl get: JSONPath](https://kubernetes.io/docs/reference/kubectl/jsonpath/): `range … end` templates (Parts 2, 3, 5)
- [BusyBox httpd](https://busybox.net/downloads/BusyBox.html#httpd): `-f`, `-p`, `-h` (Part 4)
- [KubeVirt user guide: interfaces and networks](https://kubevirt.io/user-guide/network/interfaces_and_networks/): bridge is the default pod-network binding, DHCPv4 to the guest, no live migration with bridge on the pod network, masquerade and `vmNetworkCIDR` (Going deeper, Part 5)
- [KubeVirt user guide: architecture](https://kubevirt.io/user-guide/architecture/architecture/): a VM instance runs in its virt-launcher pod (Going deeper, Part 5)
- Mark Church, Harry Bagdi, Daneyon Hanson, Nick Young and Manuel Zapf, [Evolving Kubernetes networking with the Gateway API](https://kubernetes.io/blog/2021/04/22/evolving-kubernetes-networking-with-the-gateway-api/), Kubernetes blog, April 22, 2021: Ingress's success and its fragmentation into similar CRDs and annotations; the KubeCon 2019 San Diego origin (Introduction); the design principles (Concepts).
- Shane Utt, Nick Young and Rob Scott, [Gateway API v1.0: GA Release](https://kubernetes.io/blog/2023/10/31/gateway-api-ga/), Kubernetes blog, October 31, 2023: Gateway, GatewayClass and HTTPRoute to v1, released by SIG Network (Introduction).
- [Kubernetes: Gateway API, "Design principles"](https://kubernetes.io/docs/concepts/services-networking/gateway/): role-oriented, portable, expressive, extensible; defined as custom resources; the successor to Ingress (Concepts).
- [Kubernetes: Ingress](https://kubernetes.io/docs/concepts/services-networking/ingress/): stable since 1.19; the Ingress API is frozen; controllers frequently use annotations (Concepts).
