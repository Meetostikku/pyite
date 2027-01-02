# A web gateway at the point of presence: explicit and transparent

## Introduction

**What a web gateway is.** A web gateway is a web proxy with policy: users' web requests go to it, and it decides
what to do with each one before anything reaches the user (`sse-reading-web-gateway`). In a security service edge
(SSE) it no longer sits at head office but at the provider's **point of presence (PoP)**, because branches now
go to the Internet directly (`sse-primer`). Before a gateway can filter anything, the traffic has to reach it, and
that is this lab's problem: a client that can be told to use a proxy (an explicit proxy), and one that can't (a
transparent proxy).

**Where it came from.** Web proxies are older than any security service. Squid, the proxy at this lab's PoP,
began as a cache in the 1990s, and the proxy auto-configuration file from Part 2 is older still than SSE;
`sse-reading-web-gateway` and `sse-primer` tell both stories.

**Where it's used today.** Squid's own project page says some companies have embedded it in their home or office
firewall devices, and others run it in large-scale web proxy installations
([Squid: Introduction](http://www.squid-cache.org/Intro/)).

**Where this lab fits.** This is the first hands-on lab of the module, and the first of the nine `sse-pop` labs
on one network. It gets the branches' web traffic to the PoP's proxy. The next two labs build on
it: `sse-pop-categories-tls` decides what to decrypt and block, and `sse-pop-malware-scan` scans downloads.

## Before you start

- `sse-primer`: what a security service edge (SSE) is, and what a point of presence (PoP) does for a branch.
- `sse-reading-web-gateway`: explicit and transparent proxies, proxy auto-configuration files, and the Hypertext Transfer Protocol (HTTP) method `CONNECT`.
- `firewall-reading-next-generation`, in `cyber-firewalls`: where an interception proxy sits among the other
  ways a firewall reads traffic.

## Scenario

Harbor Freight Lines is moving its web security out of its branches and into a security service edge: a
provider runs **points of presence (PoPs)**, data centers near the company's sites, and every branch's web
traffic passes one of them on its way out. Two PoPs are in this lab: `pop1`, near the branches, and `pop2`, far
away (later labs use it). Each PoP is one Debian machine with Squid (a web proxy), a malware scanner, a firewall
and more; the labs turn the parts on one at a time.

Two branches use the PoP in different ways. Each has a local area network (LAN) behind an edge router:

| Site | Edge | LAN | How it reaches the Internet today |
|---|---|---|---|
| branch 1 (an office) | `br1` | `10.1.0.0/24` (`pc1` .10, a laptop) | straight out of its broadband, behind the edge's address `203.0.113.2` (Network Address Translation, NAT) |
| branch 2 (a shop) | `br2` | `10.2.0.0/24` (`pc2` .10, a till) | down a WireGuard tunnel to `pop1` (`10.250.0.5` ↔ `10.250.0.4`), and out from there |

`inet` is the Internet. `web` hosts the in-lab sites (`www.news.example`, `www.bank.example`,
`www.health.example`, `www.casino.example`, `files.example`, `saas.example`) and the lab's Domain Name System
(DNS) server, `192.0.2.53`. `pop1` is at `198.51.100.2`; its proxy isn't running yet.

The laptop in the office can be told to use a proxy. The tills in the shop can't: their software has no proxy
setting. In this lab you serve both.

## Concepts for this lab

### Explicit proxy: the client knows

A client with a proxy setting sends every web request to the proxy instead of the site. For plain HTTP it sends
the whole Uniform Resource Locator (URL), `GET http://www.news.example/ HTTP/1.1`, to the proxy, which makes the
request itself and passes the answer back. For HTTPS (HTTP Secure: HTTP inside Transport Layer Security, TLS) it can't, because the request is encrypted: it sends
`CONNECT www.news.example:443` and the proxy opens a Transmission Control Protocol (TCP) connection to the site and relays bytes both ways, a
tunnel (Request for Comments (RFC) 9110 §9.3.6, the HTTP standard). The proxy sees the site's name, not what is said inside. The next lab changes that.

Because the client sends the URL, the proxy can log, allow and refuse by name. Squid's access log has one line
per request. This lab's PoP writes it in its own format, the `logformat pop` line in `/etc/squid/squid.conf`:

| Field | Example | Meaning |
|---|---|---|
| time | `1798096717.797` | seconds since 1970, with milliseconds |
| client | `203.0.113.2` | the address the request came from |
| result/status | `TCP_MISS/200` | what Squid did (`TCP_MISS`: fetched from the site, not from a cache; this PoP caches nothing) and the HTTP status |
| method, URL | `GET http://www.news.example/` | the request |
| `sni=` | `-` | the name a TLS client asked for (later labs) |
| `tls=` | `-` | what Squid did with TLS (later labs) |

### Squid's configuration on the PoP

`/etc/squid/squid.conf` on `pop1` is the base the labs build on. It says who may use the proxy (an access control
list, ACL, named `branches`: the two branch LANs and branch 1's public address), refuses ports other than 80 and
443, writes the log, caches nothing, and then reads every file in `/etc/squid/conf.d/`. Each lab adds its part
there as a file of its own, so you can see what each part adds. The order matters: Squid checks `http_access`
lines from the top and stops at the first that matches, and the files come before the last two lines
(`allow branches`, `deny all`).

### A PAC file: the client asks where to go

Typing a proxy into every browser doesn't scale. A **proxy auto-configuration (PAC)** file is a small JavaScript
function, `FindProxyForURL(url, host)`, that a browser downloads and calls for every request; it returns
`DIRECT` or a list such as `PROXY pop1:3128; PROXY pop2:3128`, tried in order (Mozilla web docs, "Proxy Auto-Configuration
(PAC) file"). A web server serves it with the type `application/x-ns-proxy-autoconfig`. The list is also a
decision about failure: if every proxy in it fails, the browser fails. Adding `DIRECT` at the end would send
users straight out, uninspected. The `pop-outage` lab comes back to that choice.

The format is older than any security service (Introduction). Being code is its strength and its limit: because it is a function the browser runs, it can choose per host,
but nothing outside the browser runs it.

### Transparent proxy: the client doesn't know

A till that knows nothing about proxies sends its request to the site's own address. If that packet passes
through the PoP anyway, as branch 2's does in its tunnel, the PoP's firewall can **redirect** it to a local
port where Squid listens in `intercept` mode. Squid then reads the destination from the request's `Host:`
header and the connection's original address, and serves it like any other. Nothing changes on the till. The
cost: the proxy only sees what is routed through it, and an intercepted client can't be asked to sign in.

The standards call this an **interception proxy** (`sse-reading-web-gateway` says why the Internet Engineering
Task Force (IETF) chose that name over "transparent"), and RFC 9110 defines it as a proxy that "is not chosen by
the client". The till's request in Part 3 is exactly that.

## Part 1: an explicit proxy for branch 1

```show
title: An explicit proxy request
text: Step through pc1 asking pop1's proxy for a page, and pop1 fetching it.
simulate:
  - caption: pc1 is told to use pop1's proxy, so it sends the full URL to pop1, port 3128, not to the site.
    send:
      - {path: [pc1, br1, inet, pop1], label: "GET http://www.news…", color: "#e8590c", pdu: {proto: "HTTP request", Dst address: "198.51.100.2", Dst port: "TCP 3128", Request: "GET http://www.news.example/"}}
  - caption: Squid checks who is asking (branch 1's address, in the branches list) and fetches the page itself, from its own address.
    send:
      - {path: [pop1, inet, web], label: "GET /", color: "#e8590c", pdu: {proto: "HTTP request", Src address: "198.51.100.2", Request: "GET / (Host: www.news.example)"}, tag: [Src address]}
    ports: {pop1:eth1: {text: "squid :3128", tone: info}}
  - caption: The site answers pop1. Squid adds a Via header naming itself, logs the request and passes the page to pc1.
    send:
      - {path: [web, inet, pop1], label: "200 OK", color: "#c2255c"}
      - {path: [pop1, inet, br1, pc1], label: "200 OK · Via pop1", color: "#c2255c", at: 1}
```

**Predict.** The site `web` logs the address of whoever asked it for the page. Once the proxy works, whose
address will it log for `pc1`'s request?

**Task 1.** On `pop1`, give Squid a port for explicit proxy clients and start it:

```bash on:pop1
cat > /etc/squid/conf.d/10-explicit.conf <<'CONF'
# the explicit proxy: clients that are told about the proxy send it every request
http_port 3128
CONF
systemctl restart squid
```

`http_port 3128` tells Squid to listen for proxy requests on TCP port 3128, the port Squid has used by default
since its early days (squid.conf `http_port`). The file name begins with `10-` so later parts sort after it.
Now ask through the proxy from `pc1`; `-x` is curl's proxy option, `-D -` prints the response headers:

```bash on:pc1
curl -s -x http://pop1:3128 -D - -o /dev/null http://www.news.example/
```

```text
HTTP/1.1 200 OK
Server: nginx
Content-Type: text/html
Content-Length: 37
Cache-Status: pop1;detail=no-cache
Via: 1.1 pop1 (squid/6.13)
Connection: keep-alive
```

(The `Date`, `Last-Modified` and `ETag` lines are left out here.) And on `pop1`:

```bash on:pop1
tail -n 1 /var/log/squid/access.log
```

```text
1798096717.797 203.0.113.2 TCP_MISS/200 GET http://www.news.example/ sni=- tls=-
```

### What happened

`Via: 1.1 pop1 (squid/6.13)` is the proxy's mark on the answer: a proxy adds a `Via` header naming itself
(RFC 9110 §7.6.3), and `Cache-Status` says it served nothing from a cache. The header has jobs beyond a
signature: the RFC says it is for "tracking message forwards, avoiding request loops, and identifying the protocol
capabilities of senders" along the chain ([RFC 9110 §7.6.3](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.6.3)).
Every proxy must add its own entry, which is why later labs can read which PoP answered from one line. The log line names `203.0.113.2`, not
`10.1.0.10`: `br1` hides its LAN behind its broadband address, so that is all the PoP sees of branch 1. And the
answer to the Predict: `web` logs `198.51.100.2`, the PoP. To the Internet, every user behind the PoP is the PoP.

```quiz
question: "pc1 asks pop1's proxy for http://www.news.example/. Which address does the web site see the request come from?"
choices:
  - text: "pop1's address, 198.51.100.2"
    correct: true
    why: "The proxy makes the request itself, from its own address, and passes the answer back to pc1."
  - text: "pc1's address, 10.1.0.10"
    why: "pc1's packets end at the proxy. A new connection, from pop1, goes to the site."
  - text: "br1's address, 203.0.113.2"
    why: "That is the address pop1 sees for pc1. The site sees the proxy."
```

## Part 2: a PAC file

```show
title: A browser asks the PAC file where to go
text: Step through a browser loading the PAC file and using it for one request.
simulate:
  - caption: At start, the browser downloads the PAC file from the address it was given, http://pop1/proxy.pac.
    send:
      - {path: [pc1, br1, inet, pop1], label: "GET /proxy.pac", color: "#1c7ed6"}
      - {path: [pop1, inet, br1, pc1], label: "FindProxyForURL", color: "#1c7ed6", at: 1}
  - caption: For each request it calls FindProxyForURL. A name on the Internet gets the answer PROXY pop1:3128; PROXY pop2:3128.
    ports: {pc1:eth1: {text: "→ pop1, then pop2", tone: info}}
  - caption: So the request goes to pop1's proxy. If pop1 didn't answer, the browser would try pop2, and then give up.
    send:
      - {path: [pc1, br1, inet, pop1], label: "GET http://www.news…", color: "#e8590c"}
```

**Task 2.** On `pop1`, write the PAC file. The PoP's web server (nginx) already serves `/var/www/pop` with
the PAC type:

```bash on:pop1
cat > /var/www/pop/proxy.pac <<'PAC'
function FindProxyForURL(url, host) {
  // the company's own networks and plain host names: straight there, never through the PoP
  if (isPlainHostName(host) || isInNet(dnsResolve(host), "10.0.0.0", "255.0.0.0"))
    return "DIRECT";
  // everything else through the near PoP; if it doesn't answer, through the far one
  return "PROXY pop1:3128; PROXY pop2:3128";
}
PAC
```

| Function | Returns true when |
|---|---|
| `isPlainHostName(host)` | the name has no dot, such as `intranet` |
| `dnsResolve(host)` | gives the name's address (the browser asks DNS) |
| `isInNet(address, net, mask)` | the address is inside that network: here the company's `10.0.0.0/8` |

The return value is a list, tried left to right. Fetch it the way a browser does:

```bash on:pc1
curl -s -D - http://pop1/proxy.pac
```

The headers say `Content-Type: application/x-ns-proxy-autoconfig`, and the body is your function.

### What happened

The PAC file moved the decision from each laptop to one file the company controls. `pc1` has no browser in
this lab and curl doesn't run PAC files, so the tasks keep using `-x`; a browser pointed at
`http://pop1/proxy.pac` (or finding it on its own through Web Proxy Auto-Discovery) would follow the function.
Internal names go `DIRECT`, which keeps the PoP out of traffic that never leaves the company.

```quiz
question: "pop1 and pop2 both stop answering. What does a browser using this PAC file do with a request for www.news.example?"
choices:
  - text: "It fails: the list has no DIRECT at the end"
    correct: true
    why: "The browser tries each entry in order. With every proxy gone and no DIRECT, there is nothing left to try: the PAC file fails closed."
  - text: "It goes straight to the site"
    why: "Only if the list ended in DIRECT, which would let users out without inspection."
  - text: "It waits for pop1 to come back"
    why: "The browser moves on to the next entry, then reports the error."
```

## Part 3: a transparent proxy for branch 2

```show
title: Branch 2's web traffic is redirected at the end of its tunnel
text: Step through a till's request, which knows nothing about proxies.
start:
  ports: {br2:eth2: {text: "wg-pop1", tone: info}}
simulate:
  - caption: pc2 sends its request to the site's own address, 192.0.2.11, port 80. br2 sends everything into its tunnel to pop1.
    send:
      - {path: [pc2, br2, inet, pop1], label: "→ 192.0.2.11:80", color: "#e8590c", pdu: {proto: "HTTP in WireGuard", Inner dst: "192.0.2.11 TCP 80"}}
  - caption: pop1's firewall sees a packet from tunnel wg-br2 to port 80 and redirects it to its own port 3129, where Squid listens in intercept mode.
    ports: {pop1:eth1: {text: "80 → :3129", tone: warn}}
  - caption: Squid fetches the page from the site, and the answer goes back down the tunnel, with pop1's Via header in it.
    send:
      - {path: [pop1, inet, web], label: "GET /", color: "#e8590c"}
      - {path: [web, inet, pop1], label: "200 OK", color: "#c2255c", at: 1}
      - {path: [pop1, inet, br2, pc2], label: "200 OK · Via pop1", color: "#c2255c", at: 2}
```

**Predict.** `pc2` has no proxy setting. Before this task, does its request pass through Squid?

**Task 3.** On `pop1`, give Squid an intercept port and redirect branch 2's web traffic to it with nftables:

```bash on:pop1
cat > /etc/squid/conf.d/20-intercept.conf <<'CONF'
# intercepted traffic: clients that don't know about the proxy; nftables redirects it here
http_port 3129 intercept
CONF
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "wg-br2" tcp dport 80 redirect to :3129
  }
}
NFT
systemctl restart squid
```

| Part | Meaning |
|---|---|
| `http_port 3129 intercept` | a second port, for connections that were addressed to a site and redirected here; Squid reads the original destination (squid.conf `http_port`, mode `intercept`) |
| `table ip pop_intercept` then `delete table …` | the usual nftables way to replace a table in one go: create it if missing, delete it, write it fresh |
| `type nat hook prerouting priority dstnat` | a chain that sees packets as they arrive, before routing, where destination NAT happens |
| `iifname "wg-br2" tcp dport 80` | only packets arriving in branch 2's tunnel for port 80 |
| `redirect to :3129` | change the destination to this machine, port 3129 (nft(8), "REDIRECT") |

Now ask from `pc2`, with no proxy option:

```bash on:pc2
curl -s -D - -o /dev/null http://www.news.example/ | grep Via
curl -s http://www.news.example/
```

```text
Via: 1.1 pop1 (squid/6.13)
Harbor Daily News: today's headlines
```

On `pop1`, the log names the till itself:

```text
1798096771.029 10.2.0.10 TCP_MISS/200 GET http://www.news.example/ sni=- tls=-
```

And `web`'s log (`tail /var/log/nginx/sites.log` on `web`) still shows the PoP:

```text
198.51.100.2 www.news.example "GET / HTTP/1.1" 200 37
```

### What happened

Before the task, `pc2`'s packets already went through `pop1`, but only as a router: `pop1` forwarded them and
hid them behind its address, and Squid never saw them. That answers the Predict. The redirect hands them to
Squid without the till knowing. This time the log shows `10.2.0.10`, the till's own address, because branch 2
reaches the PoP through its tunnel without NAT: the PoP can tell one till from another. Branch 1 is still behind
`br1`'s NAT, so the PoP sees one address for the whole office.

```quiz
question: "Why does pop1's log show 10.2.0.10 for pc2, but 203.0.113.2 for pc1?"
choices:
  - text: "pc2's packets reach pop1 inside br2's tunnel, unchanged; pc1's pass br1's NAT first"
    correct: true
    why: "br1 rewrites its LAN's addresses to its broadband address. br2 doesn't NAT what it sends into the tunnel."
  - text: "Intercept mode logs the client's private address"
    why: "Squid logs the address its connection comes from, in either mode."
  - text: "pc2 sends its own address in a header"
    why: "Nothing in the request carries it; the address is the packet's source."
```

## Verify

```console
labctl check sse-pop-web-gateway
```

## Security lens

- A proxy is a choke point: everyone's web traffic, and its log, are in one place. That log is personal data
  (who visited what, when). Decide who may read it and how long it is kept before you collect it.
- The `branches` ACL is what stops the proxy being open to the whole Internet. An open proxy is soon found and
  used to hide other people's traffic behind your address. `squid -k parse` and a test from outside the list
  (`home`, later) are cheap checks after any change.
- Interception only sees what is routed through the PoP. A device that leaves another way, or speaks to a port
  other than 80, isn't covered by this rule: the firewall in `sse-pop-fwaas` closes the other ways.
- A PAC file that ends in `DIRECT` fails open. Choose that on purpose, not by copying an example.

## Further consideration

1. The PoP sees branch 1 as one address. What does that mean for a per-user policy, and what would you change
   (at the branch, or by asking users to sign in to the proxy) to get one?
2. A PAC file is fetched over plain HTTP here. What could someone on the path do by changing it, and how would
   you protect it?
3. Which devices in your own network can't take a proxy setting, and how would their traffic reach a PoP?

## Reference

- [RFC 9110 §9.3.6](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.3.6): the `CONNECT` method (Concepts)
- [RFC 9110 §7.6.3](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.6.3): the Via header and what it is for (Part 1); §3.7, the interception proxy "not chosen by the client" (Concepts)
- [Squid: Introduction](http://www.squid-cache.org/Intro/): Squid's origin as a cache, and who uses it today (Introduction)
- [squid.conf http_port](http://www.squid-cache.org/Doc/config/http_port/): the listening port and its `intercept` mode (Parts 1 and 3)
- [squid.conf http_access](http://www.squid-cache.org/Doc/config/http_access/) and [acl](http://www.squid-cache.org/Doc/config/acl/): first match wins (Concepts)
- [Squid wiki: interception](https://wiki.squid-cache.org/SquidFaq/InterceptionProxy): what a transparent proxy can and can't do (Concepts, Part 3)
- [Mozilla web docs: Proxy Auto-Configuration (PAC) file](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Proxy_servers_and_tunneling/Proxy_Auto-Configuration_PAC_file): `FindProxyForURL`, `isInNet`, the return list (Part 2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): NAT chains and `redirect` (Part 3)
- Lab runs on Dec 24, 2026: the headers and log lines above
