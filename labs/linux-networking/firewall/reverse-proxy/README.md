# nginx as a reverse proxy and load balancer

## Introduction

**What it is.** A **reverse proxy** is a server that stands in front of other servers. It takes each web
request itself, picks one of the servers behind it, and passes the request on over a connection of its own. That
lets one public address be served by several machines, so one can be down for maintenance, which address
translation alone can't do. `hostnet-primer` introduced the idea in a few lines; this lab builds one with
**nginx**.

**Where nginx came from.** Dan Kegel gave the problem of serving very many clients a name, C10K (ten thousand clients at once). Hardware was no
longer the bottleneck, he argued, so web servers ought to handle ten thousand clients at once
([Kegel, "The C10K problem"](http://www.kegel.com/c10k.html)). Igor Sysoev's nginx was aimed at exactly that, Andrew Alexeev
writes in his history of nginx. Its first lines date from 2002, and it was released to the public in 2004
([Alexeev, "nginx"](https://aosabook.org/en/v2/nginx.html)).

**Where this lab fits.** This is the fifth and last lab of the series on host firewalls, Network Address
Translation (NAT) and proxies. It keeps the office gateway `gw1` from `hostnet-firewall-forwarding-nat`, its NAT
and its forward chain, and puts nginx on it in front of `srv1` and `el1`. After the series, `hostnet-monitoring`
reads what a host's own counters say about its traffic.

## Before you start

- `hostnet-firewall-forwarding-nat`: `gw1`'s NAT and forward chain, which stay in place.
- From the nftables lab earlier in this group: which packets the input, forward and output hooks see.
- `hostnet-primer`: what a reverse proxy is, in a few lines ("Filters, translators and proxies on the host").

## Scenario

`gw1` now routes, translates and filters. It publishes `srv1` on its public port 8080 with destination
NAT. The office wants more: the web site on the normal port, 80, served by both
web servers on the local area network (LAN), `srv1` and `el1`, so that one can be down for maintenance. NAT
can send a port to one address only.

So you put nginx on `gw1` as a **reverse proxy**. It takes each request from the Internet itself and passes
it on to a **backend**, one of the web servers behind it, spreading the load and telling the backends who really asked.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `gw1` | Linux (Debian 13, nginx 1.26.3) | the gateway; nginx installed, not running | `eth1` `203.0.113.1/24` (Internet side); `eth2` `192.168.10.1/24` (LAN side) |
| `ext1` | Linux (Debian 13) | a client on the Internet | `eth1` `203.0.113.10/24` |
| `srv1` | Linux (Debian 13, nginx 1.26.3) | backend; its page prints the client address and `X-Forwarded-For` | `eth1` `192.168.10.10/24` |
| `el1` | Linux (AlmaLinux 10, nginx 1.26.3) | backend; same page, and `http` open in firewalld's `public` zone | `eth1` `192.168.10.11/24` |
| `ws1` | Linux (Debian 13) | the administrator's workstation | `eth1` `192.168.10.20/24` |
| `sw1` | Linux bridge | the LAN switch | — |

> **What's real here.** Every node is a Linux container on the lab's virtual machine, sharing its kernel.
> nginx is the real Debian and AlmaLinux package, and every request, connection and capture is real. The animated cards are simulations that replay what the
> commands do, step by step.

> **What stands in for the real world.** The Internet is a stand-in: one link and one client, `ext1`, with addresses from `203.0.113.0/24`, a
> documentation range (Request for Comments (RFC) 5737). The backends' pages are small test pages that
> print who asked. The number of nginx worker processes in Part 2 depends on the processor cores this lab's
> machine has, so yours may differ.

## Concepts for this lab

### NAT forwards packets, a proxy forwards requests

With destination NAT, `gw1` rewrites one address in each packet. The Transmission Control Protocol (TCP)
connection, opened by `ext1`'s synchronize (SYN) segment, runs from `ext1` all the way to `srv1`.

A **reverse proxy** ends the client's connection itself. `ext1` talks to `gw1`, and `gw1` opens a second,
separate connection to a backend and passes the request along. It is like a receptionist: visitors talk to
the front desk, the front desk calls whoever is free in the back, and the people in the back see a call from
the front desk, not from the visitor.

Because the proxy reads each Hypertext Transfer Protocol (HTTP) request, it can do things NAT can't: choose
a backend per request, retry another when one fails, and add headers.

The HTTP standard calls this role a **gateway**, and gives reverse proxy as its other name. Seen from the client, a gateway behaves
as the real web server. An ordinary proxy is the other way round: the client chooses it, usually
in its settings, to fetch things on its behalf. The standard names what gateways are for: wrapping legacy or
untrusted services, improving server performance through caching, and partitioning or load balancing
across several machines ([RFC 9110 §3.7](https://www.rfc-editor.org/rfc/rfc9110.html#section-3.7)). The last is what the office needs. This lesson calls the
role "proxy", because "gateway" here already means the office router.

Nothing is free, and most of this lab's surprises come from the price. The proxy has to understand the
request, so it does more work than a router that swaps an address. It becomes the one door everybody uses: if
the gateway's nginx stops, the site is gone even though both backends are healthy. And because the second connection
is its own, the backends lose sight of the visitor, which Part 3 repairs.

| | destination NAT (Part 3 of `hostnet-firewall-forwarding-nat`) | reverse proxy (this lab) |
|---|---|---|
| connections | one, end to end | two: client–proxy, proxy–backend |
| backend sees as source | the client, `203.0.113.10` | the proxy, `192.168.10.1` |
| backends | one per rule | a group, chosen per request |
| works at | addresses and ports | HTTP requests |

### Why nginx is good at standing in front

Imagine a waiter who takes one order, walks to the kitchen, and stands at the table until the guest has finished
eating. That is how older web servers worked: Apache was designed to give each new connection its own copy of the
server. A slow guest makes it expensive. Andrew Alexeev's history of nginx works through an example: a page of
100 kilobytes is ready in a fraction of a second, but takes 10 seconds to send to a client at 80 kilobits per
second, and the server's memory for that connection is tied up all the while
([Alexeev, "nginx"](https://aosabook.org/en/v2/nginx.html)).

nginx was aimed at exactly this problem, serving very many clients at once, Alexeev writes. A few processes each look
after thousands of connections and turn to whichever one has something to do, like a waiter who serves a whole room.

For a reverse proxy, this is the useful part: nginx can deal with the slow guests so that the backends don't have
to. By default it takes the backend's answer as fast as the backend can give it, holds it, and passes it on at
the client's speed (ngx_http_proxy_module, response buffering). The cost is memory, and sometimes disk, on the
proxy.

### nginx's pieces

nginx reads `/etc/nginx/nginx.conf`, which on Debian includes every file in `/etc/nginx/sites-enabled/`. The
convention is to write a site in `sites-available/` and link it into `sites-enabled/`. Four directives do
the work here:

| Directive | Example | What it does |
|---|---|---|
| `upstream` | `upstream office_web { server 192.168.10.10:80; }` | a named group of backend servers (ngx_http_upstream_module) |
| `listen` | `listen 203.0.113.1:80;` | the address and port this site answers on |
| `proxy_pass` | `proxy_pass http://office_web;` | pass requests to a server or to a group (ngx_http_proxy_module) |
| `proxy_set_header` | `proxy_set_header Host $host;` | set a header on the request sent to the backend |

`nginx -t` tests the configuration without applying it. `systemctl reload nginx` applies a changed one
without dropping connections.

How can it swap its settings while people are being served? One master process looks after the worker
processes that handle requests. On a reload the master checks the new configuration first. If it can't be
applied, nginx carries on with the old one. If it can, the master starts new workers and asks the old ones to
finish: they take no new connections, serve the clients they have, and then exit
([nginx documentation, "Controlling nginx"](https://nginx.org/en/docs/control.html)).

For a moment both
generations run side by side. A restart has no such overlap, and for a server that everything passes through, that matters.

### Spreading the load, and failing over

By default nginx spreads requests over a group's servers "using a weighted round-robin balancing method"
(ngx_http_upstream_module). With equal weights, as here, that means one each, in turn.

Taking turns is like dealing cards: simple, and fair as long as every card is alike. nginx's own guide adds the
same conditions, that there are enough requests and that they are handled evenly and quickly. When some requests
take much longer than others, equal turns no longer mean equal work, and for that nginx offers a method that
picks the server with the fewest active connections
([nginx documentation, "Using nginx as HTTP load balancer"](https://nginx.org/en/docs/http/load_balancing.html)).
Turns also mean that one visitor's requests land on different servers. A backend that keeps a shopping cart in its
own memory will seem to lose it on every second click.

When a backend fails, nginx tries the next one. By default it does so on an `error` or a `timeout`
(`proxy_next_upstream error timeout`, ngx_http_proxy_module). Each server also has two settings
(ngx_http_upstream_module):

- `max_fails`, by default 1: how many failures count;
- `fail_timeout`, by default 10 seconds: the window for counting them, and how long the server is then left
  out.

So one failure within 10 seconds marks the server unavailable for the next 10 seconds. This is **passive**
health checking: nginx learns that a backend is down from real requests failing, not by probing it.

The passive way costs nothing while all is well, since there is no extra traffic and nothing to set up. The bill comes when
something breaks: a real visitor's request has to be the one that finds out. The return is tested the same way. When
the time is up, nginx sends the server live requests again and sees how it does
([nginx documentation, "Health checks"](https://nginx.org/en/docs/http/load_balancing.html#nginx_load_balancing_health_checks)).

The timeout is a compromise between two annoyances. Make it short, and a dead server is tried again and again; make
it long, and a repaired one stands idle. Regular probing, independent of visitors, is part of nginx's commercial version
(ngx_http_upstream_module).

### Who asked: Host and X-Forwarded-For

An HTTP request carries headers: lines of text such as `Host: 203.0.113.1`, the name the client asked for.
Unless told otherwise, nginx sends the backend two headers of its own (ngx_http_proxy_module):

- `Host: $proxy_host`, which is the name in `proxy_pass` (here, `office_web`);
- `Connection: close`.

nginx's documentation doesn't say why it replaces these two. The following is the lesson's own reading of the HTTP
standard: each header can mean something different on the second connection.

- **Host** tells a server that holds many sites which one is wanted
  ([RFC 9110 §7.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.2)). It is like the name on a letter to a
  shared house. nginx addresses its letter to the backend it is writing to, which is right when the backend is a
  separate site and wrong when it is the same site, one step further in.
- **Connection** describes only the link it travels on. The standard therefore has every intermediary remove it, or
  replace it with its own, before passing a request along
  ([RFC 9110 §7.6.1](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.6.1)). What the client wants done with
  its connection to the proxy says nothing about the proxy's connection to the backend.

The client's address is lost, since the backend's connection comes from the proxy. The usual fix is the
`X-Forwarded-For` header, a list of the addresses a request has come through. nginx fills it from
`$proxy_add_x_forwarded_for`: the client's own `X-Forwarded-For` "with the `$remote_addr` variable appended
to it, separated by a comma", or just `$remote_addr` if there was none (ngx_http_proxy_module).
`$remote_addr` is the address the connection came from. RFC 7239 standardized the same idea as the
`Forwarded` header, which nginx does not set by itself.

<details class="deeper"><summary>Going deeper: why a standard came after the habit</summary>

RFC 7239 calls X-Forwarded-For a non-standard header field, one of several that proxies used to disclose what
proxying hides. The RFC adds that, most of the time, that loss is not the purpose of using a proxy. RFC 7239, written by Andreas Petersson and Martin Nilsson of Opera
Software in June 2014, names three jobs that need the real address: finding faults, controlling access and
dealing with abuse ([RFC 7239 §1](https://www.rfc-editor.org/rfc/rfc7239.html#section-1)).

Why not just keep the old headers? The RFC lists X-Forwarded-For, X-Forwarded-By and X-Forwarded-Proto, and says that
with them it is impossible to know which information belongs together. Forwarded combines it all in one header field
([RFC 7239 §1](https://www.rfc-editor.org/rfc/rfc7239.html#section-1)).

HTTP already had a header listing intermediaries, called Via. But Via describes the proxy itself and leaves out
the client, and it was too widely deployed for its format to change
([RFC 7239 §7.3](https://www.rfc-editor.org/rfc/rfc7239.html#section-7.3)).

The authors also saw a cost. The RFC points to the sensitive nature of the data in this header, and says it
should be turned off by default ([RFC 7239 §4](https://www.rfc-editor.org/rfc/rfc7239.html#section-4)). Your backends' logs
will hold visitors' addresses after Task 3, and deserve the same care.

</details>

## Part 1 — A proxy in front of srv1

### The idea

Start with one backend, so the only new thing is the proxy itself. nginx on `gw1` listens on the public
address, port 80, and passes every request to `srv1`.

Nothing in `gw1`'s firewall has to change. The request arrives for `gw1` itself, so it goes through the
`input` hook, which `gw1` doesn't filter. The new connection to `srv1` is `gw1`'s own outgoing traffic, in
the `output` hook. Neither is forwarded, so the forward chain from the last lab never sees them.

**Predict.** `ext1` will fetch the same page twice, through port 80 (the proxy) and port 8080 (NAT). What
address will `srv1` report each time?

```show
title: "Two connections where NAT had one"
text: "Live: the web on the gw1–srv1 link. Run the curl to port 80 in Task 1."
simplifies: "Each connection's handshake is left out; each request and answer is drawn as one message."
live: {link: "srv1:eth1", filter: HTTP, label: "HTTP", color: "#e8590c"}
tables:
  "the TCP connections":
    columns: [connection, from, to]
    rows: []
simulate:
  - caption: "ext1 opens a connection to 203.0.113.1:80 and sends GET /. nginx on gw1 accepts it: this connection ends at gw1."
    send: [{from: ext1, to: gw1, label: "GET / → gw1:80", color: "#e8590c"}]
    tables: {"the TCP connections": {set: [["1", "203.0.113.10", "203.0.113.1:80"]]}}
  - caption: "nginx picks a server of the upstream group, srv1, and opens a second connection from its LAN address."
    send: [{path: [gw1, sw1, srv1], label: "GET / → srv1:80", color: "#e8590c"}]
    tables: {"the TCP connections": {set: [["2", "192.168.10.1", "192.168.10.10:80"]]}}
  - caption: "srv1 answers on connection 2. Its page says the request came from 192.168.10.1, the proxy."
    send: [{path: [srv1, sw1, gw1], label: "200 OK", color: "#c2255c"}]
  - caption: "nginx copies the answer to ext1 on connection 1. ext1 got srv1's page, but neither end ever had a connection to the other."
    send: [{from: gw1, to: ext1, label: "200 OK", color: "#c2255c"}]
```

**Task 1.** Write the site, enable it in place of Debian's default site, test the configuration, and start
nginx now and at boot:

```bash on:gw1
cat > /etc/nginx/sites-available/office <<'CONF'
# gw1: the office web site, published on the public address and served by the LAN's web servers
upstream office_web {
    server 192.168.10.10:80;
}
server {
    listen 203.0.113.1:80;
    location / {
        proxy_pass http://office_web;
    }
}
CONF
ln -sf ../sites-available/office /etc/nginx/sites-enabled/office
rm -f /etc/nginx/sites-enabled/default
nginx -t && systemctl enable nginx.service && systemctl restart nginx.service
ss -ltn 'sport = :80'
```

Piece by piece:

| Piece | What it does |
|---|---|
| `cat > FILE <<'CONF'` … `CONF` | writes every line up to the closing `CONF` into the site file |
| `upstream office_web { server …; }` | the group, with one server for now |
| `server { listen …; location / { proxy_pass …; } }` | a site on `203.0.113.1:80` that passes every path (`/` and below) to the group |
| `ln -sf ../sites-available/office …/sites-enabled/office` | links the site into `sites-enabled`; `-s` makes a symbolic link, `-f` replaces one already there |
| `rm -f …/sites-enabled/default` | removes the link to Debian's default site; `-f` keeps quiet if it is already gone |
| `nginx -t && … && …` | tests the configuration; `&&` runs the next command only if the one before succeeded |
| `systemctl enable nginx.service` | starts nginx at every boot |
| `systemctl restart nginx.service` | starts it now with the new configuration |
| `ss -ltn 'sport = :80'` | lists listening (`-l`) TCP (`-t`) sockets, as numbers (`-n`), on local port 80 (ss(8)) |

```text
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
Synchronizing state of nginx.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable nginx
Created symlink '/etc/systemd/system/multi-user.target.wants/nginx.service' → '/usr/lib/systemd/system/nginx.service'.
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      511      203.0.113.1:80        0.0.0.0:*
```

Reading it: two lines from `nginx -t` (the file is fine), three from `systemctl enable` (Debian also keeps
its older start-up scripts in step, then the boot link), and the `ss` table. Its one row says nginx is
`LISTEN`ing on `203.0.113.1:80`, and on no other address. `0.0.0.0:*` in the peer column means any client
may connect.

Start a capture of new connections on `gw1`:

```bash on:gw1
tcpdump -ni any -c 2 'tcp[tcpflags] == tcp-syn and port 80'
```

`-n` prints numbers, `-i any` captures on every interface, `-c 2` stops after 2 packets. The filter keeps
TCP packets with only the SYN flag set, to or from port 80: the first packet of each web connection
(pcap-filter(7)).

Then fetch both ways from the Internet:

```bash on:ext1
curl -s -m3 http://203.0.113.1/
curl -s -m3 http://203.0.113.1:8080/
```

`-s` hides the progress bar and `-m3` gives up after 3 seconds (curl(1)).

```text
srv1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 203.0.113.10, X-Forwarded-For: 
```

`srv1`'s page prints the address its connection came from, then the `X-Forwarded-For` header (empty for
now).

The capture on `gw1` shows the first fetch:

```text
17:15:25.044946 eth1  In  IP 203.0.113.10.54788 > 203.0.113.1.80: Flags [S], seq 1320447474, win 64240, options [mss 1460,sackOK,TS val 79126610 ecr 0,nop,wscale 7], length 0
17:15:25.045215 eth2  Out IP 192.168.10.1.45206 > 192.168.10.10.80: Flags [S], seq 315877046, win 64240, options [mss 1460,sackOK,TS val 1953602538 ecr 0,nop,wscale 7], length 0
2 packets captured
```

Each line: the time, the interface and direction (`eth1 In`, `eth2 Out`), source and destination as
address.port, `Flags [S]` for a SYN, and `seq`, the sequence number the sender picked.

### What happened

Compare this capture with the one from the NAT lab. There, one SYN appeared twice with the same sequence
number and only an address changed. Here there are two different SYNs: different source addresses,
different ports, different sequence numbers. They are two connections, and `srv1` only ever saw the second,
from `192.168.10.1`. The 8080 fetch still goes through NAT, which is why `srv1` sees `ext1`'s address there.

`listen 203.0.113.1:80` binds nginx to the public address only; on the LAN side, port 80 on `192.168.10.1`
stays closed. Removing the `default` site matters too: it listens on port 80 on every address.

Two connections also make two separate places for things to go wrong, and that helps when you troubleshoot. If
the client can't connect at all, look at the first connection: nginx, its address, the public side. If the client
connects but gets a 502 or a 504 error, the first connection is fine and the second is the suspect. HTTP made these
codes for gateways: 502 means the server behind gave an invalid response, and 504 that it didn't answer
in time ([RFC 9110 §15.6](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.6)). With NAT there is
only one connection, so no such split exists.

```show
title: "Two TCP connections, captured on gw1"
text: "Step through one request from ext1 as tcpdump on gw1 saw it: a connection from ext1 to nginx, and a second one from nginx to srv1."
simplifies: "From a run of this lab after its tasks (tcpdump -ni any tcp port 80 on gw1); the pure ACKs and the closing FINs are left out."
scene:
  type: ladder
  from: "hostnet-firewall-reverse-proxy on gw1: tcpdump -ni any tcp port 80, curl from ext1 (lab run)"
  parties: [{ext1: "ext1 (client)"}, {gw1: "gw1 (nginx)"}, {srv1: "srv1 (backend)"}]
simulate:
  - caption: "ext1 opens connection 1 to gw1's public address, port 80, from its port 36814. nginx itself answers the handshake: this connection ends at gw1."
    send:
      - {from: ext1, to: gw1, label: "SYN → 203.0.113.1:80", time: "22.418102"}
      - {from: gw1, to: ext1, label: "SYN-ACK", time: "22.418710"}
  - caption: "ext1 sends its request on connection 1: GET / HTTP/1.1."
    send: [{from: ext1, to: gw1, label: "GET / HTTP/1.1", time: "22.419064"}]
    mark: {gw1: {text: "connection 1", tone: info}}
  - caption: "2.6 ms later nginx opens connection 2, from its LAN address 192.168.10.1, port 54418, to srv1's port 80. This is a new connection, with its own handshake."
    send:
      - {from: gw1, to: srv1, label: "SYN → 192.168.10.10:80", time: "22.421674"}
      - {from: srv1, to: gw1, label: "SYN-ACK", time: "22.422795"}
  - caption: "nginx sends the request on, as HTTP/1.0, and srv1 answers 200 OK on connection 2. srv1's access log names 192.168.10.1, the proxy, as the client."
    send:
      - {from: gw1, to: srv1, label: "GET / HTTP/1.0", time: "22.423091"}
      - {from: srv1, to: gw1, label: "HTTP/1.1 200 OK", time: "22.424073"}
    mark: {gw1: {text: "connection 2", tone: info}}
  - caption: "nginx copies the answer to ext1 on connection 1. ext1 got srv1's page, but no packet ever went between ext1 and srv1: each end only had a connection to gw1."
    send: [{from: gw1, to: ext1, label: "HTTP/1.1 200 OK", time: "22.424610"}]
    mark: {gw1: {text: "two connections", tone: ok}}
```

```quiz
question: "The office's forward chain on gw1 drops new connections from eth1 unless they were translated with dnat. Why does the proxied request to srv1 get through?"
choices:
  - text: "It is not forwarded: ext1's connection ends at gw1, and the connection to srv1 is gw1's own output"
    correct: true
    why: "The forward hook only sees packets passing through; a proxy terminates one connection and originates another."
  - text: "nginx adds a dnat rule for every request"
    why: "nginx doesn't touch nftables; it works with sockets."
  - text: "The established rule accepts it"
    why: "The first packet of the connection to srv1 is new; it never reaches the forward chain at all."
```

## Part 2 — Two backends, round robin

### The idea

Add `el1` to the group and nginx sends the next request to it, and the one after to `srv1` again.

There is one detail the defaults hide. nginx runs several **worker processes**, the processes that handle
requests. With `worker_processes auto`, as on Debian, it tries to start one per available central processing
unit (CPU) core (ngx_core_module).

Why one per core? Alexeev writes that a separate worker per core allows full use of multicore machines, and that the
workers take new requests from a shared listening socket ([Alexeev, "nginx"](https://aosabook.org/en/v2/nginx.html)). He
also notes that heavy proxy or disk work may call for more workers than cores. In the lesson's own reading, workers that
don't share their notes can't know whose turn it is, which is the surprise that follows.

Each worker keeps its own round-robin turn unless the group has a **shared memory zone**. The zone "keeps
the group's configuration and run-time state that are shared between worker processes"
(ngx_http_upstream_module, `zone`). Without one, a few requests that land on different workers can all start
at the same first server. On this lab's machine, four requests from `ext1` all went to `srv1`, where
`ps -C nginx` shows 13 processes: a master and 12 workers.

**Predict.** With `el1` stopped, will `ext1` see any error at all?

```show
title: "Round robin, and a backend that stops"
text: "Step through requests from ext1 after Task 2, then with el1's nginx stopped."
simplifies: "Shows the steady state, where requests alternate. In the measured run just after the reload, the first three requests went to srv1 before they began to alternate."
tables:
  "office_web":
    columns: [server, state, last request]
    rows:
      - ["192.168.10.10 (srv1)", up, "-"]
      - ["192.168.10.11 (el1)", up, "-"]
simulate:
  - caption: "Request 1 goes to srv1, the first server in the group."
    send: [{from: ext1, to: gw1, label: "GET /", color: "#e8590c"}, {path: [gw1, sw1, srv1], label: "GET /", color: "#e8590c", at: 0.8}]
    tables: {"office_web": {set: [["192.168.10.10 (srv1)", up, "1"]]}}
  - caption: "Request 2 goes to el1, the next in turn: the shared zone keeps the turn for all workers."
    send: [{from: ext1, to: gw1, label: "GET /", color: "#e8590c"}, {path: [gw1, sw1, el1], label: "GET /", color: "#e8590c", at: 0.8}]
    tables: {"office_web": {set: [["192.168.10.11 (el1)", up, "2"]]}}
  - caption: "el1's nginx stops. The next request for el1 gets a TCP reset: an error, so nginx counts one failure and marks el1 unavailable for 10 seconds."
    send: [{path: [gw1, sw1, el1], label: "SYN :80", color: "#c92a2a", drop: "connection refused"}]
    tables: {"office_web": {set: [["192.168.10.11 (el1)", "unavailable 10 s", "3: refused"]]}}
  - caption: "nginx passes the same request to srv1 at once; ext1 gets srv1's page and never sees the error. Requests 4, 5 and on also go to srv1 until el1's 10 seconds are up."
    send: [{path: [gw1, sw1, srv1], label: "GET / (retry)", color: "#e8590c"}, {from: gw1, to: ext1, label: "200 OK", color: "#c2255c", at: 1.4}]
    tables: {"office_web": {set: [["192.168.10.10 (srv1)", up, "3 (retry), 4, 5 …"]]}}
```

**Task 2.** Add `el1` to the group and give the group a shared zone, then fetch the page six times:

```bash on:gw1
sed -i 's/^    server 192.168.10.10:80;$/    zone office_web 64k;\n    server 192.168.10.10:80;\n    server 192.168.10.11:80;/' /etc/nginx/sites-available/office
sed -n 2,7p /etc/nginx/sites-available/office
nginx -t && systemctl reload nginx.service
```

- `sed -i 's/old/new/' FILE` edits the file in place, replacing the old text with the new. Here the old text
  is the line `    server 192.168.10.10:80;` (`^` and `$` pin it to the whole line). The new text is three
  lines, split by `\n`: the zone, `srv1` and `el1`.
- `zone office_web 64k` names the shared memory zone and gives it 64 kilobytes.
- `sed -n 2,7p FILE` prints only lines 2 to 7, to show the result.
- `systemctl reload` applies the new configuration without dropping connections.

```text
upstream office_web {
    zone office_web 64k;
    server 192.168.10.10:80;
    server 192.168.10.11:80;
}
server {
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

```bash on:ext1
for i in 1 2 3 4 5 6; do curl -s -m3 http://203.0.113.1/; done
```

```text
srv1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
el1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
el1: you are 192.168.10.1, X-Forwarded-For: 
```

Six requests: four to `srv1`, two to `el1`. The first three all went to `srv1`; from the fourth on, they
alternate.

Now watch the failover. Stop nginx on `el1`:

```bash on:el1
systemctl stop nginx
```

```bash on:ext1
for i in 1 2 3 4; do curl -s -m3 http://203.0.113.1/; done
```

```text
srv1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
```

```bash on:gw1
tail -1 /var/log/nginx/error.log
```

`tail -1` prints the last line of the file.

```text
2026/12/15 17:17:56 [error] 755#755: *204 connect() failed (111: Connection refused) while connecting to upstream, client: 203.0.113.10, server: , request: "GET / HTTP/1.1", upstream: "http://192.168.10.11:80/", host: "203.0.113.1"
```

Read it from the left:

| Part | Meaning |
|---|---|
| `2026/12/15 17:17:56 [error]` | when, and how serious |
| `755#755: *204` | nginx's numbers for the worker process and the client connection |
| `connect() failed (111: Connection refused)` | the TCP connection to the backend was refused |
| `while connecting to upstream` | it happened while opening the connection to a backend |
| `client: 203.0.113.10` | the client whose request it was: `ext1` |
| `request: "GET / HTTP/1.1"` | the client's request |
| `upstream: "http://192.168.10.11:80/"` | the backend that refused: `el1` |
| `host: "203.0.113.1"` | the name the client asked for |

Start it again, wait out `fail_timeout`, and `el1` is back in turn:

```bash on:el1
systemctl start nginx
```

```bash on:ext1
sleep 15; for i in 1 2 3 4; do curl -s -m3 http://203.0.113.1/; done
```

`sleep 15` waits 15 seconds, longer than the 10-second `fail_timeout`, before the four requests.

```text
srv1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
el1: you are 192.168.10.1, X-Forwarded-For: 
srv1: you are 192.168.10.1, X-Forwarded-For: 
```

### What happened

With the zone, all workers share one turn, so the requests take turns. Right after a reload the first
requests may not alternate yet, as in this run; after that they do.

With `el1` stopped, its kernel answered the SYN with a TCP reset: firewalld lets port 80 in, but nothing
listens. nginx logged `Connection refused`, which is an `error` for `proxy_next_upstream`, and passed the
same request to `srv1`. `ext1` saw four good answers.

Quietly trying again is only safe because of what was asked. HTTP calls a method idempotent when doing it several
times has the same intended effect as doing it once, and fetching a page is of that kind. The standard makes the
distinction precisely so that a request can be repeated automatically when a connection fails
([RFC 9110 §9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2)). There is a second condition: nginx can
only move on while nothing has been sent to the client yet (ngx_http_proxy_module). Once half a page is out, it can't
be taken back.

The one failure was enough (`max_fails=1`) to take `el1` out of turn for 10 seconds. So later requests didn't
even try it: one error in the log, not four. Once `el1` answers again it comes back into turn; in this run,
after the 15-second wait, the third request went to it.

A backend that hangs instead of refusing costs more: nginx waits for `proxy_connect_timeout`, 60 seconds by
default, before it moves on (ngx_http_proxy_module). A backend that accepts the connection and then says nothing
is caught by a different timer, the read timeout, also 60 seconds by default.

In both cases the visitor sits in
front of an empty page meanwhile, so a server that is clearly dead is a kinder failure than one that is half alive.
You can set shorter times, but too short has its own danger: a slow but healthy backend gets marked as down, and its
load moves to the others.

```quiz
question: "srv1 is the only server in an upstream group and it stops for a minute. Does nginx mark it unavailable?"
choices:
  - text: "No: with a single server, max_fails and fail_timeout are ignored and it is never considered unavailable"
    correct: true
    why: "ngx_http_upstream_module says so; every request is tried against it, and clients get an error while it is down."
  - text: "Yes, for fail_timeout, and nginx answers from its cache"
    why: "Nothing here caches; and a lone server is never marked unavailable."
  - text: "Yes, and nginx sends requests to el1 instead"
    why: "Only servers in the group are candidates; el1 would have to be listed."
```

## Part 3 — Telling the backends who asked

### The idea

Both backends now log `192.168.10.1` for every visitor. That makes their logs useless and any per-client
decision impossible. The proxy knows the client's address, so it writes it into the request:
`X-Forwarded-For: 203.0.113.10`.

It should also pass on the name the client asked for in `Host`, so a backend that serves several sites picks
the right one. By default the backend receives `office_web`, the group's name. Two `proxy_set_header` lines
fix both.

A header is only text the sender wrote. `$proxy_add_x_forwarded_for` appends to whatever `X-Forwarded-For`
the client sent. So a backend may trust only the entry its own proxy added, the last one, and only if it is
reached through that proxy alone. RFC 7239 says the same of `Forwarded`: it "cannot be relied upon to be
correct".

It is like a visitors' book in which each guard adds a line under the last. You can trust the line your own guard
wrote, because you know him. The lines above it were there when the book reached him, and he has no idea who wrote
them. The RFC puts it in similar terms: even with a trusted proxy, the addresses listed before the request
reached it can't be trusted
([RFC 7239 §8.1](https://www.rfc-editor.org/rfc/rfc7239.html#section-8.1)).

Why append at all, rather than
start a clean list? This is the lesson's own reasoning: with several proxies in a row, each of them yours, the earlier
lines are the only record of the way the request came.

See the default `Host` first. Capture the request headers on `gw1`'s LAN side, and run one fetch from `ext1`
(`curl -s -m3 http://203.0.113.1/`) while it waits:

```bash on:gw1
timeout 10 tcpdump -ni eth2 -A -c 1 'tcp dst port 80 and tcp[tcpflags] & tcp-push != 0' | grep -E 'GET|Host|Forwarded|Connection'
```

| Piece | What it does |
|---|---|
| `timeout 10` | stops the capture after 10 seconds if nothing arrives |
| `-i eth2` | captures on the LAN side only, where nginx talks to the backends |
| `-A` | prints each packet's contents as text, so the HTTP headers are readable |
| `-c 1` | stops after one packet |
| `tcp[tcpflags] & tcp-push != 0` | keeps packets with the TCP push flag set, which here is the one carrying the request (pcap-filter(7)) |
| `grep -E 'GET\|Host\|Forwarded\|Connection'` | keeps only the request line and the headers this Part is about |

```text
....1..|GET / HTTP/1.0
Host: office_web
Connection: close
```

The first line starts with a few bytes of the packet's headers printed as text, then the request: `GET /`
over `HTTP/1.0`. `Host: office_web` and `Connection: close` are nginx's two defaults. There is no
`X-Forwarded-For` line.

The version number is a default as well. The client asked in version 1.1, but the second connection is nginx's own,
and before release 1.29.7 nginx spoke version 1.0 to backends unless told otherwise (ngx_http_proxy_module).
Together with the close header it means a fresh connection to the backend for every request. That is simple, but
every request pays for a new handshake. For reusing connections, nginx's documentation recommends version 1.1 or 2.

**Predict.** After Task 3, `ext1` sends its own `X-Forwarded-For: 198.51.100.66`. What will the backend's page
print?

```show
title: "What the backend is told"
text: "Step through one request from ext1 before and after Task 3."
simplifies: "Only the headers this Part changes are shown; XFF is short for X-Forwarded-For."
tables:
  "headers gw1 sends to the backend":
    columns: [header, value]
    rows:
      - [Host, office_web]
      - [X-Forwarded-For, "(none)"]
simulate:
  - caption: "Before Task 3: ext1 asks for Host 203.0.113.1. nginx sends the backend its default Host, the group's name, and no client address."
    send: [{from: ext1, to: gw1, label: "Host: 203.0.113.1", color: "#e8590c"}, {path: [gw1, sw1, srv1], label: "Host: office_web", color: "#e8590c", at: 0.8}]
  - caption: "After Task 3: nginx passes on the client's Host and appends ext1's address to X-Forwarded-For (XFF on the arrows)."
    send: [{from: ext1, to: gw1, label: "Host: 203.0.113.1", color: "#e8590c"}, {path: [gw1, sw1, el1], label: "XFF: 203.0.113.10", color: "#e8590c", at: 0.8}]
    tables: {"headers gw1 sends to the backend": {set: [[Host, "203.0.113.1"], [X-Forwarded-For, "203.0.113.10"]]}}
  - caption: "ext1 sends its own X-Forwarded-For: 198.51.100.66. nginx appends the real address after it; only the last entry is gw1's, so only the last entry can be trusted."
    send: [{from: ext1, to: gw1, label: "XFF: 198.51.100.66", color: "#c92a2a"}, {path: [gw1, sw1, srv1], label: "XFF: …66, 203.0.113.10", color: "#e8590c", at: 0.8}]
    tables: {"headers gw1 sends to the backend": {set: [[X-Forwarded-For, "198.51.100.66, 203.0.113.10"]]}}
```

**Task 3.** Add the two headers and reload:

```bash on:gw1
sed -i 's|^        proxy_pass http://office_web;$|        proxy_pass http://office_web;\n        proxy_set_header Host $host;\n        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;|' /etc/nginx/sites-available/office
cat /etc/nginx/sites-available/office
nginx -t && systemctl reload nginx.service
```

The `sed` works as in Task 2, with `|` instead of `/` between its parts, because the text itself contains
`/`. It finds the `proxy_pass` line and replaces it with itself plus the two `proxy_set_header` lines.
`cat` prints the whole file.

```text
# gw1: the office web site, published on the public address and served by the LAN's web servers
upstream office_web {
    zone office_web 64k;
    server 192.168.10.10:80;
    server 192.168.10.11:80;
}
server {
    listen 203.0.113.1:80;
    location / {
        proxy_pass http://office_web;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

```bash on:ext1
for i in 1 2; do curl -s -m3 http://203.0.113.1/; done
curl -s -m3 -H 'X-Forwarded-For: 198.51.100.66' http://203.0.113.1/
```

`-H 'NAME: VALUE'` adds a header to curl's request (curl(1)).

```text
srv1: you are 192.168.10.1, X-Forwarded-For: 203.0.113.10
el1: you are 192.168.10.1, X-Forwarded-For: 203.0.113.10
srv1: you are 192.168.10.1, X-Forwarded-For: 198.51.100.66, 203.0.113.10
```

### What happened

Both backends now see `ext1`'s real address in the header, while the connection itself still comes from
`192.168.10.1`. The third request shows why the header needs care. `ext1` claimed to be `198.51.100.66`
(another documentation address, RFC 5737), and nginx kept the claim and appended the truth. A backend that
logged the first entry would log a lie.

`$host` is the name from the request line or the `Host` header, or the server's name if the client sent
neither (ngx_http_core_module). So the backend now sees `203.0.113.1`, the name `ext1` used. nginx's own
access log on `gw1` keeps the real client address as `$remote_addr` in any case.

```show
title: "What srv1 and el1 were told, after Task 3"
text: "Step through three requests from ext1 after Task 3: the page each backend returns names the address it saw and the X-Forwarded-For header it got."
simplifies: "From a run of this lab after its tasks; each backend's page prints its client and the header, and srv1's access log keeps only the client."
scene: {type: terminal, host: "ext1 and srv1", prompt: "#", from: "hostnet-firewall-reverse-proxy, curl on ext1 and srv1's access log (lab run)"}
simulate:
  - caption: "On ext1: the backend sees its client as 192.168.10.1, the proxy, because nginx made the connection. X-Forwarded-For carries ext1's real address, 203.0.113.10, which nginx added."
    run:
      cmd: curl -s -m3 http://203.0.113.1/
      out: "srv1: you are 192.168.10.1, X-Forwarded-For: 203.0.113.10"
      hl: {"192.168.10.1": muted, "X-Forwarded-For: 203.0.113.10": ok}
  - caption: "The next request goes to el1, the other backend in the group, and carries the same header."
    run:
      cmd: curl -s -m3 http://203.0.113.1/
      out: "el1: you are 192.168.10.1, X-Forwarded-For: 203.0.113.10"
      hl: {"X-Forwarded-For: 203.0.113.10": ok}
  - caption: "ext1 sends its own X-Forwarded-For: 198.51.100.66. nginx appends the real address after it. Anyone can write the first entry; only the last one, added by gw1, can be trusted."
    run:
      cmd: 'curl -s -m3 -H "X-Forwarded-For: 198.51.100.66" http://203.0.113.1/'
      out: "srv1: you are 192.168.10.1, X-Forwarded-For: 198.51.100.66, 203.0.113.10"
      hl: {"198.51.100.66": warn, "203.0.113.10": ok}
  - caption: "On srv1: nginx's default access log names only the connection's client: 192.168.10.1 every time, the proxy. Without the header, the backend can't tell its visitors apart."
    run:
      cmd: tail -2 /var/log/nginx/access.log
      out: |
        192.168.10.1 - - [22/Dec/2026:04:34:22 +0000] "GET / HTTP/1.0" 200 58 "-" "curl/8.14.1"
        192.168.10.1 - - [22/Dec/2026:04:34:38 +0000] "GET / HTTP/1.0" 200 73 "-" "curl/8.14.1"
      hl: {"192.168.10.1": warn}
```

```quiz
question: "srv1 decides who may see an admin page by the first address in X-Forwarded-For. What can ext1 do?"
choices:
  - text: "Send its own X-Forwarded-For with an allowed address first; nginx appends and srv1 believes the claim"
    correct: true
    why: "$proxy_add_x_forwarded_for keeps what the client sent; only the last entry was written by gw1."
  - text: "Nothing: nginx replaces any X-Forwarded-For the client sends"
    why: "It appends to it, as the third request showed."
  - text: "Nothing: srv1 also checks the connection's source address"
    why: "The connection's source is always gw1, 192.168.10.1, so it tells srv1 nothing about the client."
```

## Summary

- Destination NAT forwards packets inside one connection. A reverse proxy ends the client's connection and opens a second
  one to a backend, so a capture shows two different SYNs.
- Because it reads whole requests, a proxy can choose a backend for each one, try another when one fails, and add
  headers. The price is that everybody depends on that one proxy.
- The proxied traffic never meets the forward chain: the client's connection arrives at gw1 itself, and the backend's
  connection is gw1's own output.
- Round robin gives each backend a turn. nginx's worker processes only share that turn when the group has a shared memory
  zone.
- Health checking here is passive: nginx learns that a backend is down from a real request that fails. One failure takes
  the backend out for 10 seconds by default.
- The backend sees the proxy as its client. The X-Forwarded-For header carries the real address, and only the last
  entry, the one your own proxy added, can be trusted.
- You published the office site on gw1's port 80, spread it over srv1 and el1, and stopped el1 without ext1 seeing an
  error. You then showed each backend who had really asked.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Reverse proxy | A server that ends the client's connection and passes the request to a backend over its own | NAT forwards packets, a proxy forwards requests |
| Backend | One of the web servers behind the proxy | Scenario |
| Worker process | One of the nginx processes that handle requests | Part 2 — Two backends, round robin |
| Upstream group | A named group of backend servers | nginx's pieces |
| Reload | Applying a changed configuration without dropping connections | nginx's pieces |
| Round robin | Giving each server of the group a request in turn | Spreading the load, and failing over |
| Passive health checking | Learning that a backend is down from real requests failing | Spreading the load, and failing over |
| Shared memory zone | Where the workers keep the group's state in common, the turn included | Part 2 — Two backends, round robin |
| Host header | The name the client asked for | Who asked: Host and X-Forwarded-For |
| X-Forwarded-For | A header listing the addresses a request has come through | Who asked: Host and X-Forwarded-For |
| Idempotent method | A request that has the same intended effect done once or several times | Part 2 — Two backends, round robin |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-firewall-reverse-proxy
```

## Security lens

- A backend that trusts `X-Forwarded-For` from anyone can be told any address. Trust it only from the
  proxy's address, and then only the entry the proxy added. On a backend, nginx's `ngx_http_realip_module`
  does this: for requests from an address listed in `set_real_ip_from`, it replaces the client address with
  the last address in the header named by `real_ip_header X-Forwarded-For` (with `real_ip_recursive` off,
  the default).
- The backends accept port 80 from any LAN address, so anyone on the LAN can bypass the proxy and anything
  it enforces. Allow port 80 on `srv1` and `el1` from `192.168.10.1` only, with the input chain and the zones
  of the earlier labs.
- `ext1` can still reach `srv1` through the old port 8080 forward, which skips the proxy. Remove the `dnat`
  rule once the proxy is the way in; `nft list table ip nat` shows what is still published.
- nginx's error log is the first sign of a backend going bad: `grep 'while connecting to upstream'
  /var/log/nginx/error.log` on `gw1`.

## Further consideration

1. nginx retried the `GET` on `srv1` when `el1` refused. Why does it, by default, not retry a `POST` that
   has already been sent to a backend, and what could go wrong if it did?
2. Passive checks only notice a dead backend when a real request fails. What would an active health
   check need to know about the backend's page to decide "healthy"?

## Reference

- [ngx_http_upstream_module](https://nginx.org/en/docs/http/ngx_http_upstream_module.html): `upstream`, `server`, weighted round robin, `max_fails` (default 1), `fail_timeout` (default 10 s), unsuccessful attempts defined by `proxy_next_upstream`, a single server never unavailable, `zone` (Concepts, Part 2)
- [ngx_http_proxy_module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html): `proxy_pass` to a server group, `proxy_set_header` defaults (`Host $proxy_host`, `Connection close`), `$proxy_add_x_forwarded_for`, `proxy_next_upstream error timeout` and non-idempotent requests (Concepts, Parts 2–3, Further consideration)
- [ngx_core_module, worker_processes](https://nginx.org/en/docs/ngx_core_module.html#worker_processes): `auto` tries to detect the number of CPU cores (Part 2)
- [ngx_http_core_module, embedded variables](https://nginx.org/en/docs/http/ngx_http_core_module.html#variables): `$host`, `$remote_addr` (Part 3)
- [ngx_http_realip_module](https://nginx.org/en/docs/http/ngx_http_realip_module.html): `set_real_ip_from`, replacing the client address from a trusted proxy's header (Security lens)
- [Controlling nginx](https://nginx.org/en/docs/control.html), nginx documentation: what a reload does, step by step (Concepts)
- [Using nginx as HTTP load balancer](https://nginx.org/en/docs/http/load_balancing.html), nginx documentation: when round robin is even, least connections, passive health checks and testing a failed server with live requests (Concepts)
- Andrew Alexeev, ["nginx"](https://aosabook.org/en/v2/nginx.html), in "The Architecture of Open Source Applications", volume 2: Igor Sysoev and nginx's history, the slow-client example, the worker model (Introduction, Concepts, Part 2)
- Dan Kegel, ["The C10K problem"](http://www.kegel.com/c10k.html), kegel.com: ten thousand clients at once (Introduction)
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html), "HTTP Semantics": gateways (§3.7), Host (§7.2), Connection (§7.6.1), idempotent methods (§9.2.2), 502 and 504 (§15.6) (Concepts, Parts 1–2)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-l`, `-t`, `-n` and the `sport` filter (Part 1)
- [tcpdump(8)](https://www.tcpdump.org/manpages/tcpdump.1.html) and [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): `-n`, `-i`, `-c`, `-A`, the `tcp[tcpflags]` filters (Parts 1, 3)
- [curl(1)](https://curl.se/docs/manpage.html): `-s`, `-m`, `-H` (Parts 1–3)
- [RFC 7239](https://www.rfc-editor.org/rfc/rfc7239.html): the `Forwarded` header, why it was standardized (§1), off by default (§4), its relation to Via (§7.3), and why it cannot be relied upon (§8.1) (Concepts, Part 3)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): `203.0.113.0/24` and `198.51.100.0/24` for documentation (Scenario, Part 3)
