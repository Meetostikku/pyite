# Certificates, redirects, passthrough and re-encryption

## Introduction

**Where this lab starts.** `gw-primer` told the story of the Gateway API, the Kubernetes application programming interface (API) for incoming traffic: one shared Ingress object became a GatewayClass, Gateways and routes, each with its own owner. `gw-edge-lb-address` gave the shared Gateway its address and `gw-edge-roles` gave each team its listener, all over plain Hypertext Transfer Protocol (HTTP). This lab adds encryption.

**The problem it solves.** Plain HTTP crosses the network readable by anyone on the path. Transport Layer Security (TLS) encrypts the connection and proves the server's identity with a certificate. A shared Gateway raises questions that one server with one site never had. Many host names share one address, so which certificate should the Gateway present? Who holds each team's private key? And does the traffic stay encrypted past the Gateway, all the way to the pod?

**Where it came from.** The first of those questions is older than Kubernetes, and its answer is Server Name Indication (SNI). Request for Comments (RFC) 3546, in June 2003, observed that TLS had no mechanism for a client
to tell a server the name of the server it is contacting, and added an extension to help with
servers that host several virtual servers at one network address ([RFC 3546
§3.1](https://www.rfc-editor.org/rfc/rfc3546.html#section-3.1)); RFC 6066 is its current form. The
effect is that a server with ten sites on one address has a name to go by when it picks a
certificate.

**Where this lab fits.** This is the third of the four `gw-edge` labs, in the Gateway API module. You end HTTP Secure (HTTPS) at the Gateway for `shop.example`, redirect plain HTTP there, pass `vault.example` through to its own pod untouched, rotate a certificate in place, and encrypt again from the Gateway to a backend. `gw-edge-matching` comes next, with finer rules on the same routes.

## Before you start

- `gw-edge-roles` ended with listeners `http`, `shop` and `blog` on port 80 of Gateway `infra/shared`
  (`198.51.100.20`), route `shop` with `/pay` to `payments/checkout` through a ReferenceGrant, and route
  `blog`; this lab starts there.
- The lab's nodes and `client` share a lab certificate authority in `/opt/pyite/lab-ca/`, made when the
  lab image was built. It is for this lab only and protects nothing real.
- Kubernetes basics: pods, Services, namespaces, and Secrets and ConfigMaps as objects that hold data.

This lab explains again everything else it uses.

## Scenario

The shop must move to HTTP Secure (HTTPS), the Hypertext Transfer Protocol (HTTP) over Transport
Layer Security (TLS), before it takes real orders. Chihiro owns the Gateway, so the certificate
and the HTTPS entry point are the platform team's; the shop team keeps its routes. A second team, vault,
refuses to let anyone else hold its private key: its pod must end its own TLS. In this lab you end HTTPS
at the Gateway for `shop.example`, redirect plain HTTP there, and pass `vault.example` through untouched.

| Name | Listener | Ends TLS | Backend |
|---|---|---|---|
| `shop.example` | `shop-https`, HTTPS 443 (new) | the Gateway's Envoy, with Secret `infra/shop-cert` | route `shop` → `web`, `/pay` → `checkout` |
| `shop.example` | `shop`, HTTP 80 | — | route `shop-redirect` (new): 301 to HTTPS |
| `vault.example` | `vault-tls`, TLS 8443 (new) | the `vault` pod itself, with Secret `vault/vault-cert` | TLSRoute `vault` → `vault` port 8443 |

`client` (`192.168.20.100`) runs the same image as the nodes, so it has `curl`, `openssl` and the lab
authority's certificate, `/opt/pyite/lab-ca/ca.crt`.

## Concepts for this lab

**What TLS gives a user.** Transport Layer Security (TLS) encrypts a connection and proves the server's
identity. The proof is a *certificate*: a public key, the names it is for (in the *subject alternative
name*, SAN), and the signature of a *certificate authority* (CA). The client accepts it only if the
signature chains to a CA it already trusts and one of the names is the host it asked for.

Browsers
trust a list of public CAs. The lab image adds the lab CA to the system's own list as well, so `curl`
and `openssl` on the nodes and on `client` would trust it even without being told; this lab's commands
still name it with `--cacert` and `-CAfile`, so you can see which authority each check relies on.

**SNI.** Many names share one address, so the client says which name it wants in its first message,
the ClientHello, in the *Server Name Indication* (SNI) extension (Request for Comments (RFC) 6066 §3), before any encryption.
That is how a Gateway can pick a listener, and a certificate, for a TLS connection.

**Who can read the name.** The name is sent in the opening hello, and TLS 1.3 encrypts
only the handshake messages after the ServerHello ([RFC 8446
§1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2)). So anyone on the path, the Gateway
included, can read which site you asked for.

**Two places to end TLS.** The TLS guide of the Gateway API, the Kubernetes application programming interface
(API) for incoming traffic, lists the combinations:

| Listener protocol | TLS mode | Route | The Gateway sees |
|---|---|---|---|
| `HTTPS` | `Terminate` | HTTPRoute | everything: it decrypts, then routes on path and headers |
| `TLS` | `Passthrough` | TLSRoute | the SNI name only; the bytes go to the backend still encrypted |
| `TLS` | `Terminate` | TLSRoute | Extended support; Cilium's conformance report lists it as unsupported |
| `HTTPS` + BackendTLSPolicy | `Terminate`, then TLS again | HTTPRoute | everything, and the pod gets TLS too |

With `Terminate`, the certificate is the listener's, in a Secret of type `kubernetes.io/tls` named in
`certificateRefs`. A Secret in another namespace than the Gateway needs a ReferenceGrant, like a
backend. With `Passthrough`, TLS settings on the listener don't apply, and nothing in the HTTP stream
(paths, headers, redirects) is visible to the Gateway.

**How to choose.** Ask who should hold the private key, and whether anyone needs to read the request
on the way. Ending TLS at the Gateway puts all the certificates in one place, and lets routes use
paths and headers; the Gateway can then also read everything. Passing it through keeps the key with
the application and the Gateway blind.

The proposal for TLSRoute has the second case in mind:
backends that speak TLS but not HTTP, such as Kafka or Postgres, and backends that must check the
client's certificate themselves ([GEP-2643](https://gateway-api.sigs.k8s.io/geps/gep-2643/), a
Gateway Enhancement Proposal).

<details class="deeper"><summary>Going deeper: one connection, two host names</summary>

- SNI is sent once, when the connection opens, but a browser may use that connection for another
  host. HTTP/2 allows it when the server's certificate is valid for the second name too ([RFC 9113
  §9.1.1](https://www.rfc-editor.org/rfc/rfc9113.html#section-9.1.1)).
- That can defeat a Gateway's listeners. Suppose one listener has a certificate for every name under
  a domain, and a second listener serves one of those names. A client connected to the first may
  send it requests meant for the second
  ([GEP-3567](https://gateway-api.sigs.k8s.io/geps/gep-3567/)).
- HTTP has an answer for it, status 421 (Misdirected Request), which lets the client try again on
  a different connection. The specification says a Gateway should send it when another listener is the better
  match for the host ([Gateway types,
  v1.6.3](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/gateway_types.go)).
- A certificate for one name per listener, as in this lab, avoids the question: the client has no
  other name it could reuse the connection for.

</details>

**Certificates expire.** Every certificate has a `notAfter` date, and the lab's are valid 90 days, the
same as the default of cert-manager, the common Kubernetes certificate manager. *Rotation* means putting
a new certificate and key in the listener's Secret before the old one expires. The Gateway names the
Secret, not the certificate, so the Gateway object doesn't change; the implementation must notice the
new data and serve it.

**Why rotation is built around a name.** The Gateway points at the Secret the way a door sign points
at an office: the person inside can change without a new sign. A consequence is that the platform
team can automate renewal, or hand it to a separate tool, without giving that tool any right to edit
the Gateway. Another is that a wrong certificate gets in just as smoothly as a right one, so check what is being
served, as Part 4 does, and not only what is stored.

**TLS to the backend.** With `Terminate`, Envoy speaks plain HTTP to the pod. A **BackendTLSPolicy**
(in the API's Standard, or stable, channel since Gateway API v1.4) tells the Gateway to open TLS to a Service instead, and how to check
the backend's certificate: `caCertificateRefs` (a ConfigMap with the CA in key `ca.crt`) and `hostname`,
which the Gateway sends as SNI and expects in the backend certificate. That is *re-encryption*: the
Gateway still decrypts, so routes can match paths and headers, and the pod still gets TLS.

**Why it is a policy on the Service.** The policy covers a single
question: how to connect to a pod that has its own certificate. Its authors attached the answer to the
Service so that every route to it shares one policy, and gave it to the application developer, who
knows what the pod serves ([GEP-1897](https://gateway-api.sigs.k8s.io/geps/gep-1897/)). It must be
in the Service's own namespace, which avoids having to share trust between namespaces. Why the
policy took more than three years to arrive is in `gw-primer`, "Going deeper: why BackendTLSPolicy
took so long".

**Redirects are a route filter.** A `RequestRedirect` filter answers a request itself, with a 3xx
status and a `Location` header, instead of sending it to a backend. With `scheme: https` it sends the
browser to the same host and path over HTTPS. The specification says the port SHOULD be left out of
`Location` when it is the scheme's default (443 for `https`); Cilium writes it anyway, as Part 2 shows,
which browsers treat the same. Status 301 means *moved permanently*: browsers may
remember it.

**What a 301 changes besides the address.** For historical reasons, the standard says, a client may
turn a POST into a GET when it follows a 301. Status 308 also means a permanent move, and avoids
that ([RFC 9110 §15.4.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4.2)). For somebody
typing a site's name it makes no difference; for a program that posts data to the plain HTTP
address, it can. Note also what a redirect can't do: the first request has already crossed the
network unencrypted by the time the answer sends the client away.

## Part 1 — HTTPS at the Gateway

**Why.** The shop's traffic must be encrypted from the user's machine to the cluster, with a
certificate users can check.

**How.** First the certificate. `pyite-cert` is a small lab tool: it makes a key and a certificate for
one name, signed by the lab CA, in `/root/certs/`.

```bash on:cp
pyite-cert shop.example
openssl x509 -in /root/certs/shop.example.crt -noout -subject -issuer -ext subjectAltName
kubectl -n infra create secret tls shop-cert --cert=/root/certs/shop.example.crt --key=/root/certs/shop.example.key
```

```text
/root/certs/shop.example.crt /root/certs/shop.example.key
subject=CN=shop.example
issuer=CN=PYITE Lab CA
X509v3 Subject Alternative Name:
    DNS:shop.example
```

| Command | Does |
|---|---|
| `openssl x509 -in … -noout -subject -issuer -ext subjectAltName` | prints the certificate's subject, its issuer (the lab CA) and its names, without the encoded certificate |
| `kubectl -n infra create secret tls shop-cert --cert … --key …` | stores the pair as a Secret of type `kubernetes.io/tls`, keys `tls.crt` and `tls.key`, in the Gateway's namespace |

Then the listener, and route `shop` moved onto it. Apply Gateway `shared` with this listener added
after `blog` (the full Gateway is in `solution/task1/cp.sh`):

```yaml
    - name: shop-https
      protocol: HTTPS
      port: 443
      hostname: shop.example
      tls:
        mode: Terminate
        certificateRefs: [{kind: Secret, name: shop-cert}]
      allowedRoutes:
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: shop}}
```

and in route `shop`, change the parent to `sectionName: shop-https`, keeping both rules:

```bash on:cp
kubectl -n shop patch httproute shop --type=merge -p '{"spec":{"parentRefs":[{"name":"shared","namespace":"infra","sectionName":"shop-https"}]}}'
```

`--type=merge` replaces the `parentRefs` list as a whole and leaves the rules alone.

```show
title: A TLS handshake that ends at the Gateway
text: Step through client connecting to https://shop.example and the certificate it checks.
simplifies: TLS 1.3 in four messages; key exchange details and the encrypted extensions are left out. Envoy on w2 stands for the Gateway.
scene:
  type: ladder
  parties: [{client: client}, {envoy: "Envoy, shop-https"}, {web: "web pod"}]
  from: "gw-edge-tls, Task 1; RFC 8446, RFC 6066 §3"
simulate:
  - caption: client opens a Transmission Control Protocol (TCP) connection to 198.51.100.20 port 443 and sends a ClientHello with SNI shop.example, in the clear.
    send: [{from: client, to: envoy, label: "ClientHello, SNI shop.example", pdu: {proto: TLS ClientHello, SNI: shop.example}}]
  - caption: Envoy picks listener shop-https by port and name, and answers with the certificate from Secret shop-cert.
    send: [{from: envoy, to: client, label: "ServerHello, certificate shop.example"}]
    mark: {envoy: {text: "cert from shop-cert", tone: info}}
  - caption: client checks the certificate. Its signature chains to the lab CA it was given, and its SAN holds shop.example, so it trusts it.
    mark: {client: {text: "chain ok, name ok", tone: ok}}
  - caption: The request travels encrypted. Envoy decrypts it, matches route shop's rules, and sends plain HTTP to a web pod.
    send: [{from: client, to: envoy, label: "GET / (encrypted)"}, {from: envoy, to: web, label: "GET / (plain HTTP)"}]
```

**Predict.** If `client` connects to the address without `-servername shop.example`, which listener on
port 443 can take the connection?

**Task 1.** Create the certificate and Secret, add listener `shop-https`, move route `shop`, then check
from `client`.

```bash on:client
openssl s_client -connect 198.51.100.20:443 -servername shop.example -verify_hostname shop.example \
  -CAfile /opt/pyite/lab-ca/ca.crt </dev/null 2>/dev/null | grep -E '^(subject|issuer)=|Verify return code'
curl -s -m3 --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 https://shop.example/ | grep -E '"(proto|pod)"'
```

```text
subject=CN=shop.example
issuer=CN=PYITE Lab CA
Verify return code: 0 (ok)
 "proto": "HTTP/1.1",
 "pod": "web-67bfdc8c69-m5k6z"
```

| Option | Does |
|---|---|
| `s_client -connect … -servername shop.example` | opens a TLS connection and sends SNI `shop.example` |
| `-verify_hostname shop.example`, `-CAfile …` | checks the name in the certificate, and the chain against the lab CA |
| `</dev/null` | sends nothing and closes, so `s_client` exits after the handshake |
| `curl --resolve shop.example:443:198.51.100.20` | uses that address for `shop.example` without a Domain Name System (DNS) lookup, so the Uniform Resource Locator (URL), the SNI and the name check all say `shop.example` |
| `--cacert …` | trusts the lab CA for this request |

### What happened

The certificate's subject is `shop.example` and its issuer the lab CA, and `Verify return code: 0 (ok)`
says both checks passed. `curl` gets `web`'s JavaScript Object Notation (JSON) answer. Its `"proto"` is the HTTP version Envoy used toward
the pod; the pod never saw TLS. Plain `http://shop.example/` now gets a 404 from Envoy: listener `shop`
on port 80 has no route left.

Two separate choices happened there, in order. During the handshake the SNI name picked the
listener, and so the certificate. After decryption, the route picked the backend from the path. With HTTPS
ended at the Gateway, that order is why a wrong certificate shows up as a TLS error, and a missing
route as an HTTP status.

```quiz
question: "Why does the openssl check need -servername shop.example?"
choices:
  - text: "Without SNI, Envoy cannot tell which listener and certificate the connection is for, since many names share one address"
    correct: true
    why: "The listener is chosen by port and SNI name; shop-https only matches shop.example."
  - text: "openssl refuses to connect to an Internet Protocol (IP) address"
    why: "It connects fine; it just sends no name to choose a certificate by."
  - text: "-servername sets the HTTP Host header"
    why: "s_client sends no HTTP at all; SNI is part of the TLS ClientHello."
```

## Part 2 — HTTP to HTTPS

**Why.** Users still type `shop.example` and get plain HTTP. Send them to HTTPS instead of a 404.

**How.** A second route of the shop team, on the plain listener, that only redirects.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: shop-redirect, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop}]
  hostnames: [shop.example]
  rules:
    - filters:
        - type: RequestRedirect
          requestRedirect: {scheme: https, statusCode: 301}
Y
```

The rule has no `backendRefs`: the filter answers every request itself.

```show
title: A redirect answered by the Gateway
text: Step through a plain HTTP request for shop.example/cart and the browser's second try.
simplifies: The second request's TLS handshake is one arrow.
scene:
  type: ladder
  parties: [{client: client}, {envoy: "Envoy (w2)"}, {web: "web pod"}]
  from: "gw-edge-tls, Task 2; Gateway API HTTP redirect guide"
simulate:
  - caption: client asks for http://shop.example/cart. Listener shop takes it, and route shop-redirect matches.
    send: [{from: client, to: envoy, label: "GET /cart :80"}]
  - caption: The RequestRedirect filter answers at once, with no backend.
    send: [{from: envoy, to: client, label: "301 to https://shop.example:443/cart"}]
    mark: {envoy: {text: "filter, no backend", tone: info}}
  - caption: A browser follows the Location over HTTPS, and listener shop-https sends it to web.
    send: [{from: client, to: envoy, label: "GET /cart :443 (TLS)"}, {from: envoy, to: web, label: "GET /cart"}]
```

**Predict.** What `Location` will the redirect for `http://shop.example/cart?x=1` carry?

**Task 2.** Apply route `shop-redirect`, then look at the answer.

```bash on:client
curl -s -i -m3 -H 'Host: shop.example' 'http://198.51.100.20/cart?x=1' | head -5
```

```text
HTTP/1.1 301 Moved Permanently
location: https://shop.example:443/cart?x=1
date: Fri, 25 Dec 2026 04:16:00 GMT
server: envoy
content-length: 0
```

`-i` prints the response's status line and headers before the body.

### What happened

Envoy answers `301 Moved Permanently` with `location: https://shop.example:443/cart?x=1`: same host,
same path and query, new scheme, and the port written out. Port 443 is the default port for `https`, so a
browser treats this as `https://shop.example/cart?x=1`. No pod saw the request. Had route `shop` stayed
on listener `shop`, both routes would have matched `/cart`, and the content would still be served over
plain HTTP; the redirect works because the content moved to `shop-https` first.

The redirect needed no pod and no application change, which is the appeal of doing it at the
Gateway: the shop team's code never has to know that plain HTTP exists.

```quiz
question: "Why does the redirect live in its own route instead of a rule in route shop?"
choices:
  - text: "A route's rules apply to every listener it attaches to; route shop is on shop-https, the redirect must be on the plain listener only"
    correct: true
    why: "One route per listener keeps HTTPS content off port 80 and the redirect off port 443."
  - text: "Filters are only allowed in routes without backends"
    why: "Filters such as RequestHeaderModifier sit next to backendRefs all the time."
  - text: "Cilium supports one rule per route"
    why: "Route shop already has two rules."
```

## Part 3 — Passthrough with a TLSRoute

**Why.** The vault team wants its private key in its own pod and nowhere else. The Gateway must route
its connections by name without decrypting them.

The `vault` pod already serves HTTPS on port 8443 with its own certificate for `vault.example`, from
Secret `vault/vault-cert` (the lab made it with `pyite-cert` too).

**How.** A TLS listener in `Passthrough` mode, and the vault team's TLSRoute.

```yaml
    - name: vault-tls
      protocol: TLS
      port: 8443
      hostname: vault.example
      tls: {mode: Passthrough}
      allowedRoutes:
        kinds: [{kind: TLSRoute}]
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: vault}}
```

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: TLSRoute
metadata: {name: vault, namespace: vault}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: vault-tls}]
  hostnames: [vault.example]
  rules: [{backendRefs: [{name: vault, port: 8443}]}]
Y
```

| Field | Means |
|---|---|
| `protocol: TLS`, `mode: Passthrough` | read the SNI name, then copy bytes both ways; no certificate on the listener |
| `kinds: [{kind: TLSRoute}]` | only TLSRoutes may attach; an HTTPRoute could not use what it cannot read |
| TLSRoute `hostnames` | matched against the SNI name |

```show
title: Passthrough reads the name, not the request
text: Step through the same kind of connection as Part 1, for vault.example on port 8443.
simplifies: TLS 1.3 in four messages; Envoy's TCP proxying is one arrow each way.
scene:
  type: ladder
  parties: [{client: client}, {envoy: "Envoy, vault-tls"}, {vault: "vault pod"}]
  from: "gw-edge-tls, Task 3; Gateway API TLS guide and TLSRoute"
simulate:
  - caption: client sends a ClientHello with SNI vault.example to port 8443.
    send: [{from: client, to: envoy, label: "ClientHello, SNI vault.example"}]
  - caption: Envoy reads only the SNI name. Route vault matches it, so Envoy opens TCP to the vault Service and forwards the ClientHello unchanged.
    send: [{from: envoy, to: vault, label: "ClientHello (forwarded)"}]
    mark: {envoy: {text: "SNI only", tone: info}}
  - caption: The vault pod answers with its own certificate. The handshake is between client and the pod; Envoy copies bytes it cannot read.
    send: [{from: vault, to: client, label: "certificate vault.example (from the pod)"}]
    mark: {vault: {text: "ends TLS", tone: ok}}
```

**Predict.** The echo server reports the TLS details only when it ended the TLS connection itself.
Will `vault.example`'s answer contain them? Will `shop.example`'s?

**Task 3.** Add listener `vault-tls` to Gateway `shared` (the full Gateway is in `solution/task3/cp.sh`)
and apply the TLSRoute, then fetch both names from `client`.

```bash on:client
curl -s -m3 --cacert /opt/pyite/lab-ca/ca.crt --resolve vault.example:8443:198.51.100.20 https://vault.example:8443/
echo
curl -s -m3 --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 https://shop.example/ | grep -c '"tls"'
```

```text
{
 "path": "/",
 "host": "vault.example:8443",
 "method": "GET",
 "proto": "HTTP/2.0",
 "headers": {
  "Accept": [
   "*/*"
  ],
  "User-Agent": [
   "curl/8.14.1"
  ]
 },
 "httpPort": "3000",
 "namespace": "vault",
 "ingress": "",
 "service": "vault",
 "pod": "vault-6747cd89-dvz6b",
 "tls": {
  "version": "TLSv1.3",
  "serverName": "vault.example",
  "negotiatedProtocol": "h2",
  "cipherSuite": "TLS_AES_128_GCM_SHA256"
 }
}
0
```

`grep -c '"tls"'` counts the lines that contain `"tls"` instead of printing them: `0` means the answer
has no TLS block.

### What happened

`vault.example`'s answer comes from namespace `vault` and has a `"tls"` block: the version, the cipher
suite and `"serverName": "vault.example"`, as the pod itself saw the handshake. `shop.example`'s answer
has none (`0`): there, Envoy ended TLS and the pod got plain HTTP. The certificate the client checked for
`vault.example` came from the pod's Secret; the Gateway never held a key for it.

You also saw the cost. The Gateway can't add a header, match a path or mirror a request for the
vault, because it never sees one. All it did was read a name and copy bytes. In exchange, a break-in
at the Gateway would not expose the vault's key.

```quiz
question: "The vault team asks for a redirect from /old to /new on vault.example. Can the Gateway do it?"
choices:
  - text: "Yes, with a RequestRedirect filter in the TLSRoute"
    why: "TLSRoute has no HTTP filters; it never sees paths."
  - text: "No, not with passthrough: the Gateway sees only the SNI name, so the vault pod must redirect itself"
    correct: true
    why: "In Passthrough mode the HTTP stream stays encrypted end to end."
  - text: "Yes, if the listener's protocol is changed to HTTP"
    why: "Then the connection is no longer TLS at all, and nothing would accept the client's ClientHello."
```

## Part 4 — Rotating the certificate

**Why.** The security team wants the organization in every certificate's subject, and `shop-cert` must
change long before it expires anyway. The shop must not notice: no new address, no change to the
Gateway, no restarted proxy.

**How.** Read what the Gateway serves now, issue a new certificate for the same name with `--org Shop`,
and replace the Secret's data in place.

```bash on:client
openssl s_client -connect 198.51.100.20:443 -servername shop.example -CAfile /opt/pyite/lab-ca/ca.crt </dev/null 2>/dev/null |
  openssl x509 -noout -subject -serial -enddate
```

```text
subject=CN=shop.example
serial=7EE6C9B30C0AA6F7C0EF280CD3C2B106
notAfter=Mar 25 22:06:02 2027 GMT
```

The first `openssl` prints the handshake, including the server's certificate; the second reads that
certificate from its input and prints only the subject, the serial number (unique per certificate the
CA issues; `pyite-cert` picks a random one) and the `notAfter` date.

```bash on:cp
pyite-cert shop.example --org Shop
kubectl -n infra create secret tls shop-cert --cert=/root/certs/shop.example.crt --key=/root/certs/shop.example.key \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl -n kube-system get pods -l k8s-app=cilium-envoy
```

| Command | Does |
|---|---|
| `pyite-cert shop.example --org Shop` | a new key and certificate for the same name, with `O=Shop` in the subject, over the old files in `/root/certs/` |
| `create secret tls … --dry-run=client -o yaml` | builds the Secret as YAML (YAML Ain't Markup Language) without sending it; `create` alone would fail, since the Secret exists |
| `| kubectl apply -f -` | sends that YAML as an update to the existing Secret: same name, new `tls.crt` and `tls.key` |
| `get pods -l k8s-app=cilium-envoy` | the Envoy pods, one per node, with their restart counts and ages |

```show
title: A new certificate, the same Secret
text: Step through the rotation, from the new Secret data to the next handshake.
simplifies: One Envoy, on w2; the operator's copy of the Secret and Envoy's configuration update are one arrow each.
scene:
  type: ladder
  parties: [{cp: "cp, kubectl"}, {api: "API server"}, {op: "Cilium operator"}, {envoy: "Envoy (w2)"}, {client: client}]
  from: "gw-edge-tls, Task 4; Cilium v1.20.6 secretsync"
simulate:
  - caption: kubectl apply updates Secret infra/shop-cert. The Gateway still names shop-cert, so it doesn't change.
    send: [{from: cp, to: api, label: "update Secret shop-cert"}]
  - caption: Cilium's operator watches the Secrets that Gateways name, and copies the new data to where Cilium's Envoy configuration reads it.
    send: [{from: api, to: op, label: "Secret changed"}, {from: op, to: envoy, label: "new certificate"}]
    mark: {envoy: {text: "no restart", tone: info}}
  - caption: The next TLS handshake gets the new certificate, with the new serial and O=Shop. Connections already open keep the old one until they close.
    send: [{from: client, to: envoy, label: "ClientHello, SNI shop.example"}, {from: envoy, to: client, label: "certificate O=Shop, new serial"}]
    mark: {client: {text: "verify 0 (ok)", tone: ok}}
```

**Predict.** Will the Envoy pods' `RESTARTS` count change? How long after `apply` does `client` see the
new serial?

**Task 4.** Re-issue `shop.example` with `--org Shop`, replace Secret `shop-cert`'s data, then read the
certificate from `client` again and compare.

```bash on:client
openssl s_client -connect 198.51.100.20:443 -servername shop.example -verify_hostname shop.example \
  -CAfile /opt/pyite/lab-ca/ca.crt </dev/null 2>/dev/null | grep -E '^subject=|Verify return code'
openssl s_client -connect 198.51.100.20:443 -servername shop.example -CAfile /opt/pyite/lab-ca/ca.crt </dev/null 2>/dev/null |
  openssl x509 -noout -serial -enddate
```

```text
subject=O=Shop, CN=shop.example
Verify return code: 0 (ok)
serial=9A8321D74033F4CFDC7B072B3FD56369
notAfter=Mar 25 22:10:55 2027 GMT
```

And on `cp`, the Envoy pods, before the rotation and after it:

```text
NAME                 READY   STATUS    RESTARTS   AGE
cilium-envoy-dhx9c   1/1     Running   0          20m
cilium-envoy-m7zsk   1/1     Running   0          20m
cilium-envoy-nn4bz   1/1     Running   0          20m
…
NAME                 READY   STATUS    RESTARTS   AGE
cilium-envoy-dhx9c   1/1     Running   0          24m
cilium-envoy-m7zsk   1/1     Running   0          24m
cilium-envoy-nn4bz   1/1     Running   0          24m
```

### What happened

The subject now carries `O=Shop`, the serial changed from `7EE6…B106` to `9A83…6369`, and the
`notAfter` date moved with the new issue time, 90 days on; the check still says `Verify return code: 0
(ok)`. Gateway `shared` was not touched, and the same three Envoy pods kept running with 0 restarts,
only 4 minutes older.

In production this is
cert-manager's job: it renews a Certificate before it expires (by default two thirds of the way through
its lifetime) and writes the new pair into the same Secret, exactly as you just did by hand.

Nobody had to coordinate anything: one team replaced data in a Secret, and the listener that names
it began to serve the new pair. That is the benefit of the reference. A tool can do this on a schedule,
with no right to touch the Gateway.

```quiz
question: "A certificate in Secret infra/shop-cert expires next week. What is the smallest change that rotates it?"
choices:
  - text: "Write a new certificate and key into the same Secret; the Gateway names the Secret, so nothing else changes"
    correct: true
    why: "The listener's certificateRefs points at the Secret by name; the implementation serves whatever data it holds."
  - text: "Create a new Gateway with a new Secret, and move every route to it"
    why: "That changes the address and every route for what is only new data in one Secret."
  - text: "Restart the Envoy pods, so they read the certificate again"
    why: "Cilium picks up the Secret's new data on its own; a restart only drops connections."
```

## Part 5 — TLS to the backend with a BackendTLSPolicy

**Why.** The shop's new orders service handles personal data, and the shop's rules say it travels
encrypted everywhere, including inside the cluster. The Gateway must still read the requests, so
passthrough is out: it must decrypt, route, and encrypt again to the pod.

**How.** The orders service is an echo server that serves HTTPS itself on port 8443, with a certificate
for `orders.shop.svc` from the lab CA. Then three objects in `shop`: a ConfigMap with the CA that signed
the pod's certificate, a BackendTLSPolicy that tells the Gateway to use TLS to Service `orders` and how to
check it, and a route for `/orders`.

```bash on:cp
pyite-cert orders.shop.svc
kubectl -n shop create secret tls orders-cert --cert=/root/certs/orders.shop.svc.crt --key=/root/certs/orders.shop.svc.key
kubectl -n shop create configmap lab-ca --from-file=ca.crt=/opt/pyite/lab-ca/ca.crt
kubectl apply -f - <<'Y'
apiVersion: apps/v1
kind: Deployment
metadata: {name: orders, namespace: shop}
spec:
  replicas: 1
  selector: {matchLabels: {app: orders}}
  template:
    metadata: {labels: {app: orders}}
    spec:
      containers:
        - name: echo
          image: registry.k8s.io/gateway-api/echo-basic:v1.5.1
          env:
            - {name: POD_NAME, valueFrom: {fieldRef: {fieldPath: metadata.name}}}
            - {name: NAMESPACE, valueFrom: {fieldRef: {fieldPath: metadata.namespace}}}
            - {name: SERVICE_NAME, value: orders}
            - {name: TLS_SERVER_CERT, value: /certs/tls.crt}
            - {name: TLS_SERVER_PRIVKEY, value: /certs/tls.key}
          volumeMounts: [{name: certs, mountPath: /certs, readOnly: true}]
      volumes: [{name: certs, secret: {secretName: orders-cert}}]
---
apiVersion: v1
kind: Service
metadata: {name: orders, namespace: shop}
spec:
  selector: {app: orders}
  ports: [{name: https, port: 8443, targetPort: 8443}]
---
apiVersion: gateway.networking.k8s.io/v1
kind: BackendTLSPolicy
metadata: {name: orders-tls, namespace: shop}
spec:
  targetRefs: [{group: "", kind: Service, name: orders}]
  validation:
    caCertificateRefs: [{group: "", kind: ConfigMap, name: lab-ca}]
    hostname: orders.shop.svc
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: orders, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop-https}]
  hostnames: [shop.example]
  rules:
    - matches: [{path: {type: PathPrefix, value: /orders}}]
      backendRefs: [{name: orders, port: 8443}]
Y
```

| Field | Means |
|---|---|
| `create configmap lab-ca --from-file=ca.crt=…` | a ConfigMap whose key `ca.crt` holds the lab CA's certificate; the specification's core support is one ConfigMap with that key |
| `targetRefs: [{group: "", kind: Service, name: orders}]` | the policy applies to every route's traffic to Service `orders` (`""` is the core API group) |
| `caCertificateRefs` | the CAs the Gateway trusts for this backend, and only these |
| `hostname: orders.shop.svc` | sent as SNI to the pod, and the name the pod's certificate must carry |
| a route of its own | route `orders` sits next to route `shop` on listener `shop-https`; `/orders` is the longer prefix, so it wins over `/` |

```show
title: Decrypt, route, encrypt again
text: Step through a request for https://shop.example/orders with the BackendTLSPolicy in place.
simplifies: Both TLS handshakes are one arrow each; Envoy on w2 stands for the Gateway.
scene:
  type: ladder
  parties: [{client: client}, {envoy: "Envoy, shop-https"}, {orders: "orders pod :8443"}]
  from: "gw-edge-tls, Task 5; Gateway API BackendTLSPolicy"
simulate:
  - caption: client's TLS ends at Envoy with the shop.example certificate, as in Part 1. Envoy reads GET /orders and route orders matches.
    send: [{from: client, to: envoy, label: "TLS: GET /orders"}]
  - caption: Service orders has a BackendTLSPolicy, so Envoy opens TLS to the pod with SNI orders.shop.svc.
    send: [{from: envoy, to: orders, label: "ClientHello, SNI orders.shop.svc"}]
  - caption: The pod presents its certificate for orders.shop.svc. Envoy checks it against ConfigMap lab-ca and the hostname, then sends the request inside that TLS connection.
    send: [{from: orders, to: envoy, label: "certificate orders.shop.svc"}, {from: envoy, to: orders, label: "TLS: GET /orders"}]
    mark: {envoy: {text: "lab-ca, name ok", tone: ok}}
  - caption: "The pod answers over TLS, and its answer reports the TLS it saw: TLSv1.3, serverName orders.shop.svc."
    send: [{from: orders, to: envoy, label: "200 (TLS)"}, {from: envoy, to: client, label: "200"}]
```

**Predict.** Without the BackendTLSPolicy, Envoy would send plain HTTP to port 8443, where the pod
expects TLS. What would `client` get? And with the policy but a `hostname` the pod's certificate
doesn't carry?

**Task 5.** Create the orders service, the ConfigMap, the BackendTLSPolicy and route `orders`, then fetch
`/orders` from `client` and read the policy's status on `cp`.

```bash on:client
curl -s -m3 --cacert /opt/pyite/lab-ca/ca.crt --resolve shop.example:443:198.51.100.20 https://shop.example/orders |
  grep -E '"(namespace|service|serverName|version)"'
```

```text
 "namespace": "shop",
 "service": "orders",
  "version": "TLSv1.3",
  "serverName": "orders.shop.svc",
```

```bash on:cp
kubectl -n shop get backendtlspolicy orders-tls -o jsonpath='{range .status.ancestors[*]}{.ancestorRef.name}: {range .conditions[*]}{.type}={.status}({.reason}) {end}{"\n"}{end}'
```

```text
shared: Accepted=True(Accepted) ResolvedRefs=True(ResolvedRefs)
```

A policy's status lists its *ancestors*, the Gateways whose traffic it applies to, each with conditions,
as a route's status lists its parents.

### What happened

The answer comes from Service `orders` in `shop` and carries a `"tls"` block, with `"serverName":
"orders.shop.svc"`: the pod ended a TLS connection itself, and the name in it is the policy's `hostname`,
sent by Envoy. `client` still checked `shop.example`'s certificate at the Gateway, so this request was
encrypted twice, once per hop, and decrypted at Envoy in between.

The policy's status shows it accepted
on Gateway `shared`. Unlike Part 3, the Gateway reads the request, so routing by path still works;
unlike Part 1, nothing crosses the cluster network in plain text.

Compare the trust on the two hops. The client trusts the shop's public name; Envoy trusts a private
name, checked against the one CA the policy lists. The two certificates are checked separately,
so the pod's can be replaced without the shop's users, or Chihiro, taking any part
in it.

```quiz
question: "The orders team replaces its pod's certificate with one issued by another CA. The BackendTLSPolicy still names ConfigMap lab-ca. What happens?"
choices:
  - text: "Envoy refuses the pod's certificate, and client gets a 5xx error from the Gateway"
    correct: true
    why: "The specification says connections whose backend certificate fails validation must fail, with an HTTP 5xx to the client."
  - text: "Envoy falls back to plain HTTP"
    why: "A BackendTLSPolicy never downgrades; that is the point of it."
  - text: "client sees the orders pod's certificate and a browser warning"
    why: "client's TLS ends at Envoy with the shop.example certificate; it never sees the pod's."
```

Cilium 1.20's conformance report lists BackendTLSPolicy as supported but `BackendTLSPolicySANValidation`
as unsupported: it checks the `hostname`, not the optional `subjectAltNames` list.

## Summary

- A client accepts a certificate only if its signature chains to an authority it trusts and one of its names is the host it asked for. You checked both from the client.
- The client sends the host name in its first message, before any encryption, so the Gateway can pick a listener and a certificate. Anyone on the path can read that name.
- When the Gateway ends TLS it can route on paths and headers, and it can also read everything. The certificate then belongs to the listener, through a Secret.
- The redirect needed a route of its own on the plain listener, and it works because the shop's content had already moved to the HTTPS listener.
- With passthrough the vault pod ended TLS with its own key. The Gateway read only the server name, so it can't redirect, match a path or add a header there.
- You rotated the certificate by replacing the Secret's data. The next handshake showed a new serial number, and neither the Gateway object nor the Envoy pods changed.
- A BackendTLSPolicy makes the Gateway open TLS to a Service and check the pod's certificate against a listed authority and one name. The request is encrypted on both hops and readable at the Gateway in between.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Certificate | A public key and the names it is for, signed by a certificate authority | Concepts for this lab |
| Certificate authority (CA) | The signer a client must already trust to accept a certificate | Concepts for this lab |
| Subject alternative name (SAN) | The part of a certificate that lists the names it is for | Concepts for this lab |
| Server Name Indication (SNI) | The host name a client sends in its first TLS message, unencrypted | Concepts for this lab |
| Terminate | The listener mode in which the Gateway decrypts and then routes on the request | Concepts for this lab |
| Passthrough | The listener mode in which the Gateway reads only the server name and forwards the bytes still encrypted | Part 3 — Passthrough with a TLSRoute |
| Redirect filter | A route filter that answers a request itself with a new location | Part 2 — HTTP to HTTPS |
| Rotation | Putting a new certificate and key in the listener's Secret before the old one expires | Part 4 — Rotating the certificate |
| Re-encryption | The Gateway decrypts, routes, and opens TLS again to the pod | Part 5 — TLS to the backend with a BackendTLSPolicy |
| BackendTLSPolicy | A policy on a Service that tells the Gateway to use TLS to it and how to check its certificate | Part 5 — TLS to the backend with a BackendTLSPolicy |

## Verify

```console
labctl check gw-edge-tls
```

## Security lens

- The Gateway's Secret holds `shop.example`'s private key. Anyone who can read Secrets in `infra` can
  impersonate the shop. Notice it: `kubectl auth can-i get secrets -n infra --as=…` for each team. Stop
  it: only the platform team reads Secrets in the Gateway's namespace.
- With `Terminate`, traffic from Envoy to the pod is plain HTTP inside the cluster. Notice it: the
  answer's `"tls"` block is missing. Stop it: a BackendTLSPolicy to re-encrypt, as in Part 5, or
  passthrough where the application must hold its own key.
- A BackendTLSPolicy trusts exactly the CAs in its `caCertificateRefs`. Pointing it at a broad bundle
  (`wellKnownCACertificates: System`) for an in-cluster service means any certificate from any public CA
  for that name passes. Stop it: a private CA per environment, and a `hostname` per Service.
- Rotation that depends on someone remembering fails eventually. Notice it: alert on certificates whose
  `notAfter` is close (`openssl x509 -noout -enddate`). Stop it: let cert-manager renew them.
- A 301 is remembered by browsers, so a wrong redirect outlives its fix. Stop it: test with 302 (found, not
  permanent) first, then switch to 301.

## Further consideration

1. You rotated `shop-cert` by hand in Part 4. With cert-manager doing it, which object would you write
   instead, where does its renewal show, and what would you alert on in case it fails?
2. Vault ends its own TLS, so the Gateway can't log its paths or block attacks in them. When is that
   trade worth it?

## Reference

- [Gateway API: TLS configuration](https://gateway-api.sigs.k8s.io/guides/user-guides/tls/): listener protocols and modes, `certificateRefs`, Passthrough ignoring TLS settings, cross-namespace certificates with a ReferenceGrant, BackendTLSPolicy (Concepts, Parts 1 and 3, Security lens)
- [Gateway API: TLSRoute](https://gateway-api.sigs.k8s.io/reference/api-types/tlsroute/): SNI matching, passthrough, `TLSRouteModeTerminate` (Concepts, Part 3)
- [Gateway API: HTTP redirects and rewrites](https://gateway-api.sigs.k8s.io/guides/user-guides/http-redirect-rewrite/): `RequestRedirect` with `scheme` and `statusCode`, the redirect route on the plain listener (Part 2)
- [Gateway API v1.6.3: Cilium conformance report](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/conformance/reports/v1.5/cilium/experimental-v1.20.0-pre.2-default-report.yaml): Cilium v1.20.0-pre.2 against Gateway API v1.5.1; TLSRoute Terminate mode unsupported, redirects supported (Concepts)
- [Gateway API v1.5.1: echo-basic](https://github.com/kubernetes-sigs/gateway-api/blob/v1.5.1/conformance/echo-basic/echo-basic.go): the version this lab runs; HTTPS on 8443 with `TLS_SERVER_CERT` and `TLS_SERVER_PRIVKEY`, the `"tls"` block with `serverName` when the server ends TLS itself (Parts 3 and 5)
- [Gateway API v1.6.3 standard-install.yaml](https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml): BackendTLSPolicy `v1` fields (`targetRefs`, `caCertificateRefs` with key `ca.crt` in a ConfigMap as core support, `hostname` as SNI and for the certificate check, 5xx when validation fails, `ancestors` in status); RequestRedirect port left out for a default port (Concepts, Parts 2 and 5)
- [Kubernetes blog, Gateway API v1.4 (2025-11-06)](https://kubernetes.io/blog/2025/11/06/gateway-api-v1-4/): BackendTLSPolicy in Standard (Concepts)
- [Gateway API conformance report v1.6, Cilium v1.20.0, Standard channel](https://github.com/kubernetes-sigs/gateway-api/blob/main/conformance/reports/v1.6/cilium/standard-v1.20.0-default-report.yaml): BackendTLSPolicy supported, `BackendTLSPolicySANValidation` unsupported (Part 5)
- [Cilium v1.20.6 source, secretsync](https://github.com/cilium/cilium/blob/v1.20.6/operator/pkg/secretsync/secretsync.go): the operator copies the Secrets Gateways reference into its own namespace and keeps them in sync (Part 4)
- [cert-manager: Certificate resource](https://cert-manager.io/docs/usage/certificate/): default lifetime 90 days, renewal two thirds of the way through (Concepts, Part 4)
- [cert-manager: Annotated Gateway resource](https://cert-manager.io/docs/usage/gateway/): certificates for a Gateway's listeners (Part 4)
- [Kubernetes: kubectl create secret tls](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/kubectl_create_secret_tls/) and [kubectl apply](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_apply/): `--dry-run=client -o yaml` piped to `apply` to update a Secret (Part 4)
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): Server Name Indication (Concepts)
- [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446.html): TLS 1.3, the ClientHello and the server's certificate (Part 1)
- [RFC 9110 §4.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-4.2.2): the `https` URI scheme and its default port, 443 (Part 2)
- [RFC 9110 §15.4.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4.2): 301 Moved Permanently, which clients may remember (Concepts, Security lens)
- [OpenSSL: s_client](https://docs.openssl.org/3.0/man1/openssl-s_client/): `-servername`, `-verify_hostname`, `-CAfile`, `Verify return code` (Task 1)
- [RFC 3546 §3.1](https://www.rfc-editor.org/rfc/rfc3546.html#section-3.1): the first definition of Server Name Indication, June 2003, and its reason (Introduction)
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2): in TLS 1.3, handshake messages after the ServerHello are encrypted (Concepts)
- [Gateway API: GEP-2643 TLSRoute](https://gateway-api.sigs.k8s.io/geps/gep-2643/): backends that need passthrough (Concepts)
- [RFC 9113 §9.1.1](https://www.rfc-editor.org/rfc/rfc9113.html#section-9.1.1): reusing one HTTP/2 connection for several hosts, and status 421 (Concepts)
- [Gateway API: GEP-3567 connection coalescing](https://gateway-api.sigs.k8s.io/geps/gep-3567/) and the [v1.6.3 Gateway types](https://github.com/kubernetes-sigs/gateway-api/blob/v1.6.3/apis/v1/gateway_types.go): a reused connection and the wrong listener, when a Gateway should answer 421 (Concepts)
- [Gateway API: GEP-1897 BackendTLSPolicy](https://gateway-api.sigs.k8s.io/geps/gep-1897/): its narrow scope, the Service as target, the same namespace (Concepts)
- [RFC 9110 §15.4.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4.2): a client may change POST to GET after a 301; 308 avoids it (Concepts)
