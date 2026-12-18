# Ingress and the Gateway API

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

## Concepts for this lab

**Layer 4 versus Layer 7.** Everything so far (ClusterIP, NodePort, LoadBalancer) works at Layer 4:
it looks at addresses and ports and never reads the request. An HTTP
request says more: `Host: shop.example` and a path such as `/cart`. A **reverse proxy** ends the
client's Transmission Control Protocol (TCP) connection, reads the request, picks a backend by host
name and path, and opens a second connection to that backend. Like a hotel reception: one front
door, and the desk sends each guest to the right room by what they ask for.

**Ingress.** An `Ingress` object is a list of rules, "host `shop.example`, path `/` → Service
`web` port 80". It does nothing by itself: an **ingress controller** (Traefik here; nginx,
HAProxy and Envoy-based ones elsewhere) watches Ingress objects and reconfigures its proxy. The
controller runs as ordinary pods, behind an ordinary LoadBalancer Service, so MetalLB announces its
address into the fabric exactly as in `platform-kubernetes-bgp-fabric`. `ingressClassName` says
which controller owns an Ingress when a cluster runs several.

**Why the Gateway API.** Ingress only standardised host and path; everything else (weights,
header matching, timeouts) became controller-specific annotations. Its single object also mixed two
jobs: the platform team owns the proxy and its addresses, and the app team owns the routes. The
**Gateway API** splits them into roles:

| Object | Owned by | Says |
|---|---|---|
| `GatewayClass` | infrastructure provider | "Traefik implements gateways of class `traefik`" |
| `Gateway` | platform team | "a proxy listening for HTTP on port 80" |
| `HTTPRoute` | app team | "host `new.example` → `web` 50 %, `api` 50 %", attached to a Gateway |

The objects are Custom Resource Definitions (CRDs), installed separately from Kubernetes itself;
version 1.2.1 of the standard set is in `/opt/pyite/gateway-api.yaml`.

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

**Carrying the client address.** The backend's TCP peer is the proxy, so proxies add headers: `X-Forwarded-For` (the client address, with each proxy appending one more), `X-Forwarded-Proto` (`http` or `https`) and `X-Forwarded-Host`. RFC 7239 standardised the same ideas as one `Forwarded` header. A backend must trust these only from known proxies, because a client can send its own; Traefik ignores incoming forwarded headers unless the sender is in its `trustedIPs`.

**Below Layer 7.** When the proxy itself sits behind a Layer 4 load balancer that hides the client address, HAProxy's proxy protocol prepends a short header with the original addresses and ports to the TCP stream (one text line in version 1, a binary block in version 2), before any HTTP or TLS bytes.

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
why a route doesn't work, something an Ingress can't do. Ten requests split 5 to `api` and 5 to the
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

## KubeVirt: a virtual machine inside a pod

Some applications don't fit in a container: an old appliance, a Windows server, something needing
its own kernel. **KubeVirt** runs them as virtual machines (VMs) that Kubernetes schedules like
pods, so they share the same Services, NetworkPolicy and BGP announcements. It isn't hands-on here:
it needs hardware virtualization (`/dev/kvm`, the Linux Kernel-based Virtual Machine), which PYITE's
lab VM doesn't offer to its containers.

How the network works: each VM runs inside an ordinary pod called `virt-launcher`. The Container Network Interface (CNI) plugin
gives that pod its `eth0` and address exactly as in `platform-kubernetes-pods`. Inside the pod's
network namespace, Quick Emulator (QEMU), the machine emulator, runs the VM, and the VM's virtual network card is
connected to the pod's `eth0` by one of two **bindings**:

```mermaid
flowchart LR
    subgraph pod ["virt-launcher pod (its own network namespace)"]
        e0["eth0 10.42.x.y<br/>(from the CNI plugin)"]
        br["k6t-eth0 bridge<br/>or NAT rules"]
        tap["tap0"]
        vm["QEMU: the VM<br/>virtio NIC"]
        e0 --- br --- tap --- vm
    end
    veth["veth on cni0 (node)"] --- e0
```

| Binding | How the VM is connected | The VM's own address |
|---|---|---|
| bridge | the pod's `eth0` is put in a bridge with the VM's tap; the pod's address moves to the VM, handed out by a small Dynamic Host Configuration Protocol (DHCP) server KubeVirt runs in the pod | the pod address itself |
| masquerade | the VM sits on a private subnet (`10.0.2.0/24`) inside the pod, and Network Address Translation (NAT) rules in the pod's namespace translate between it and `eth0` | private; the world sees the pod address |

Masquerade is the default for the pod network because it keeps working with every CNI plugin and
supports live migration; bridge gives the VM the pod address directly but breaks migration, since
the address belongs to one pod on one node. Either way, to the cluster the VM is one more pod with
one address.

## Implementation notes

- k3s normally installs Traefik itself through a Helm chart; this lab starts k3s with
  `--disable traefik` and installs a plain manifest instead, so you can see every object.
- Traefik 3.3 serves Ingress and Gateway API from the same process and entry point. Its Gateway
  listeners match its entry points by port, so the Gateway's `port: 80` is Traefik's `web` entry
  point on port 80.
- The Gateway API's standard channel (installed here) includes HTTPRoute and GRPCRoute; TCPRoute and
  TLSRoute are in the experimental channel.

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
  routes, and HTTP Secure (HTTPS) listeners with certificates keep the `Host` header (and everything else) from
  being read or changed on the way.

## Further consideration

1. Ingress traffic here can cross the fabric three times (leaf2 → w2, w2 → Traefik on w1, w1 →
   the pod on w2). How would `externalTrafficPolicy: Local` on Traefik's Service, or a Traefik pod
   on every node, change that?
2. Layer 7 routing lets you split by weight, header or path. What does the proxy then need to know
   that a Layer 4 load balancer never did, and what new single point of failure have you added?

## Reference

- [Kubernetes: Ingress](https://kubernetes.io/docs/concepts/services-networking/ingress/): rules, ingressClassName, controllers (Part 1)
- [Gateway API `apis/v1/httproute_types.go`](https://github.com/kubernetes-sigs/gateway-api/blob/main/apis/v1/httproute_types.go) and [`shared_types.go`](https://github.com/kubernetes-sigs/gateway-api/blob/main/apis/v1/shared_types.go): match precedence and tie-breaks, `backendRefs` weights (relative, 0 sends nothing) (Going deeper).
- [Gateway API](https://gateway-api.sigs.k8s.io/): roles, GatewayClass, Gateway, HTTPRoute, status conditions (Part 2)
- [Traefik: Kubernetes Ingress provider](https://doc.traefik.io/traefik/providers/kubernetes-ingress/) and [Gateway API provider](https://doc.traefik.io/traefik/providers/kubernetes-gateway/): the controller used (Parts 1–2)
- [KubeVirt user guide: interfaces and networks](https://kubevirt.io/user-guide/network/interfaces_and_networks/): bridge and masquerade bindings (KubeVirt)
- [RFC 9110 §7.2](https://www.rfc-editor.org/rfc/rfc9110#section-7.2): the HTTP Host header (Part 1)
