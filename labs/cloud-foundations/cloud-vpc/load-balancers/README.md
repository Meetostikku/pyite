# Load balancers: layer 4 and layer 7

## Introduction

**What it is.** A load balancer gives several servers one address and spreads the clients' connections
across them, and stops sending to a server that fails its health checks. Clouds offer two kinds: a layer 7
proxy that ends the client's connection and opens its own to a server, and a layer 4 pass-through that only
rewrites where the packets go.

**The problem it solves.** A web application wants routing on the content of a request, which needs the
Hypertext Transfer Protocol (HTTP) parsed. Other protocols can't be parsed as HTTP and often need low
latency and the client's real address. The two need opposite things, so clouds offer both (Concepts).

**Where it came from.** Amazon Web Services (AWS) launched Elastic Load Balancing in May 2009; a fold in the load balancer section of `platform-reading-cloud` tells that launch.

The split into two products came later. The layer 7 Application Load Balancer, announced on 11 August 2016, added routing on the content of the request, and the original became the Classic Load Balancer ([Barr, 2016](https://aws.amazon.com/blogs/aws/new-aws-application-load-balancer/)). The Network Load Balancer followed on 7 September 2017, designed for tens of millions of requests per second at very low latency, with one static address per Availability Zone ([Barr, 2017](https://aws.amazon.com/blogs/aws/new-network-load-balancer-effortless-scaling-to-millions-of-requests-per-second/)).

**Where this lab fits.** This is the sixth lab of the series `platform-cloud-vpc` in the `cloud-foundations`
module. It uses the elastic addresses of `platform-cloud-vpc-route-tables` and the groups of
`platform-cloud-vpc-security-groups`. The series ends with `platform-cloud-vpc-middlebox`, where the layer
7 load balancer keeps running.

## Before you start

- The earlier labs of this series: the app tier's security group and the web tier's group, the subnet's network access control list (ACL), and elastic addresses at the internet gateway.
- The address translation lesson: destination translation and connection tracking.
- Hypertext Transfer Protocol (HTTP) requests and headers, and the difference between a Transmission Control Protocol (TCP) connection and a request inside it.

## Scenario

The app runs on two servers in the private subnet, and the Internet must reach it at one public address. Clouds offer two kinds of load balancer for that, and they hand the backends very different packets. You build both in the Virtual Private Cloud (VPC) of this series: a layer 7 proxy with HAProxy on `lb` (elastic Internet Protocol (IP) address `198.51.100.30`), and a layer 4 pass-through load balancer inside `vrouter`, the cloud's fabric, at `10.20.1.100` (elastic IP `198.51.100.100`). `inet` plays the customer.

| Node | Role | Address |
|---|---|---|
| `inet` | the client on the Internet | `203.0.113.10` |
| `lb` | layer 7 load balancer (HAProxy), in `sg-web` | `10.20.1.30`, public `198.51.100.30` |
| `vrouter` | layer 4 load balancer, in the Software-Defined Networking (SDN) fabric | `10.20.1.100`, public `198.51.100.100` |
| `app1`, `app2` | backends; each answers with the source address and `X-Forwarded-For` it saw | `10.20.2.10`, `10.20.2.11`, port 8080 |

## Concepts for this lab

**Why two different load-balancer architectures exist.** Spreading traffic across several servers sounds like one job, but web applications and raw network protocols need opposite things. A web application often wants path-based routing, Transport Layer Security (TLS) termination, header rewriting, and web application firewall inspection — none of which are possible without decrypting and parsing Hypertext Transfer Protocol (HTTP) at layer 7. A database, mail server, or high-throughput non-HTTP protocol cannot be parsed as HTTP and often needs minimal latency and the client's real IP address preserved at layer 4. Clouds therefore offer two distinct products whose internal designs trade visibility against transparency.

**Layer 7: a proxy.** A layer 7 load balancer (Application Load Balancer in Amazon Web Services (AWS), Azure Application Gateway, Google Cloud's Application Load Balancers) is a server. It accepts the client's Transmission Control Protocol (TCP) connection, reads the HTTP request, picks a backend and opens a *new* connection with it.

Terminating the connection buys content-based routing, TLS offload, and per-request load balancing even over long-lived client connections; the trade-off is extra proxy latency and losing the client's source IP at the network layer. The backend sees the load balancer's address as the source. To keep the client's address, the proxy adds an `X-Forwarded-For` header; AWS says its Application Load Balancer "stores the IP address of the client in the X-Forwarded-For request header".

**Layer 4: pass-through.** A layer 4 load balancer (AWS Network Load Balancer, Azure Load Balancer, Google Cloud passthrough Network Load Balancer) never ends the connection. It picks a backend per connection and rewrites only where the packets go.

That buys protocol independence (any TCP or User Datagram Protocol (UDP) traffic works), very low latency, and client IP preservation; the trade-off is zero visibility into HTTP headers and per-connection (not per-request) balancing. The backend sees the client's own address. Google Cloud's passthrough load balancer "preserves the source IP addresses of incoming packets", and its replies go "directly to the clients", known as direct server return.

```mermaid
sequenceDiagram
  participant C as inet
  participant L as lb (layer 7)
  participant A as app1
  C->>L: TCP connect, GET /
  L->>A: new TCP connect, GET / + X-Forwarded-For
  A->>L: 200
  L->>C: 200
```

**Health checks — and their thresholds.** A load balancer must stop sending to a backend that died. Health checks therefore count consecutive failures before marking a target down and consecutive successes before bringing it back. HAProxy's `check` sends a request every `inter 2s`; after `fall 2` failures the server is marked down, after `rise 2` successes it is marked up again.

AWS target groups check every 30 seconds by default with a healthy threshold of 5 and an unhealthy one of 2 (the Network Load Balancer defaults, [AWS, health checks](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/target-group-health-checks.html)): a target leaves rotation after fewer consecutive failures than the successes it needs to return, and the AWS documentation doesn't say why. The bare nftables balancer you build in Part 2 has no health checks at all, which is the point of the What if.

**Security rules follow the source address.** Behind a proxy, the backends' security group must allow the proxy. Behind a pass-through balancer, it must allow the clients, because they are the source. The same app needs different rules depending on which load balancer you choose.

AWS has one way around the second case: since August 2023 a Network Load Balancer can have a security group of its own (only if it gets one when it is created; [AWS, August 2023](https://aws.amazon.com/about-aws/whats-new/2023/08/network-load-balancer-supports-security-groups), [AWS, security groups for a Network Load Balancer](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html)), and a target rule that names that group lets the traffic in "even if you enable client IP preservation", while clients still can't reach the targets directly.

## Part 1 — A layer 7 load balancer

**Predict.** Through HAProxy, what will `app1` report as `client=`, and what as `xff=`? Which security group rule from lab 4 lets HAProxy reach the app servers?

```show
title: A proxy makes two connections
text: Simulated, step by step. The client's connection ends at lb.
simulate:
  - caption: inet connects to 198.51.100.30:8080. igw translates the destination to 10.20.1.30, lb's address.
    send:
      - {path: [inet, igw, vrouter, lb], label: "GET / src .113.10", color: "#e8590c"}
  - caption: HAProxy accepts the connection, picks app1 and opens its own connection, from 10.20.1.30. It adds X-Forwarded-For with the client's address.
    send:
      - {path: [lb, vrouter, app1], label: "GET / XFF .113.10", color: "#e8590c"}
    ports: {lb:eth1: {text: "2 connections", tone: info}}
  - caption: app1 answers lb, its client. lb answers inet on the first connection.
    send:
      - {path: [app1, vrouter, lb], label: "200", color: "#c2255c"}
      - {path: [lb, vrouter, igw, inet], label: "200", color: "#c2255c", at: 2.8}
  - caption: Every 2 seconds HAProxy checks both servers itself. These health checks are what lets it skip a dead one.
    send:
      - {path: [lb, vrouter, app2], label: "health check", color: "#1c7ed6"}
```

**Task 1.** On `lb`, write HAProxy's configuration and start it: a frontend on port 8080 that adds `X-Forwarded-For`, and a round-robin backend of both app servers with HTTP health checks. The last frontend is HAProxy's statistics page, on `lb`'s loopback address only, so the Internet can't read it.

```bash on:lb
cat > /etc/haproxy/haproxy.cfg <<'CFG'
global
    stats socket /run/haproxy.sock mode 600 level admin
defaults
    mode http
    timeout connect 2s
    timeout client 10s
    timeout server 10s
frontend web
    bind :8080
    option forwardfor
    default_backend app
backend app
    balance roundrobin
    option httpchk GET /
    server app1 10.20.2.10:8080 check inter 2s fall 2 rise 2
    server app2 10.20.2.11:8080 check inter 2s fall 2 rise 2
frontend stats
    bind 127.0.0.1:8404
    stats uri /stats
    stats refresh 2s
CFG
haproxy -D -f /etc/haproxy/haproxy.cfg
```

```bash on:inet
for i in 1 2 3 4; do curl -s http://198.51.100.30:8080/; done
```

```text
server=app2 client=10.20.1.30:54592 xff=203.0.113.10
server=app1 client=10.20.1.30:45862 xff=203.0.113.10
server=app2 client=10.20.1.30:54606 xff=203.0.113.10
server=app1 client=10.20.1.30:45864 xff=203.0.113.10
```

The port after `10.20.1.30:` is the ephemeral port `lb` picked for its own connection, new each time, so yours will differ.

```show
title: "Live: two connections for every request"
text: "Live: TCP on app1's link to vrouter, after Task 1. Start the card, then run inet asks the layer 7 load balancer. The packets you see come from lb's address, 10.20.1.30, never from inet: HAProxy's own connection, plus its health checks every 2 seconds."
live:
  link: app1:eth1
  filter: TCP
  after: 1
```

### What happened

Round robin alternated the servers. Each saw `lb` (`10.20.1.30`) as its client, from a port `lb` chose, and the real client only in the header. That's why `sg-app` let it in: `lb` joined `sg-web` in lab 4. Logs, rate limits and allow lists on the backends must read `X-Forwarded-For` now, and trust it only when it comes from the proxy, because any client can send that header itself.

```quiz
question: "Behind the HAProxy load balancer, what does app1 see as the TCP connection's source address?"
choices:
  - text: "lb's 10.20.1.30, because the proxy opens its own connection; the client is only in X-Forwarded-For"
    correct: true
    why: "A layer 7 load balancer ends the client's connection and starts a new one from itself."
  - text: "inet's 203.0.113.10, because load balancers preserve the client address"
    why: "Only pass-through load balancers do; a proxy can only pass the client on in a header."
  - text: "The elastic IP 198.51.100.30"
    why: "The elastic IP is translated to 10.20.1.30 at igw on ingress, and lb then uses its own private address toward the backends."
```

## Part 2 — A layer 4 pass-through load balancer

A cloud's layer 4 load balancer isn't a virtual machine (VM); it is a rule in the fabric. Here that's a destination Network Address Translation (NAT) rule on `vrouter` that picks a backend with `numgen inc mod 2`, an nftables counter that alternates 0 and 1 for each new connection. Connection tracking keeps every later packet of a connection on the backend it got.

There is a catch you'd never see in a real cloud. The replies from `app1` arrive on `eth4`, whose route table `rt-private` sends everything outside the VPC to the NAT gateway. Replies to `inet` would leave through the NAT gateway `natgw`, translated a second time, and the client would drop them. A cloud's fabric sends them back the way they came. Here you mark each balanced connection (`ct mark set 100`), copy the mark onto its packets, and add a rule that looks those up in `rt-public`.

**Predict.** Through the layer 4 load balancer, what will `app1` report as `client=`? Which security group change does that force?

```show
title: Pass-through rewrites only the destination
text: Simulated, step by step. One connection, end to end, client address intact.
simulate:
  - caption: inet connects to 198.51.100.100:8080. igw translates the destination to 10.20.1.100.
    send:
      - {path: [inet, igw, vrouter], label: "dst 10.20.1.100", color: "#e8590c"}
  - caption: vrouter's destination NAT rule picks app2, rewrites the destination to 10.20.2.11 and marks the connection. The source is still 203.0.113.10.
    ports: {vrouter:eth5: {text: "ct mark 100", tone: info}}
  - caption: Without a rule for clients, sg-app drops the packet at app2's port. Its source is not in sg-web.
    send:
      - {path: [vrouter, app2], label: "src .113.10", color: "#c92a2a", drop: "sg-app"}
  - caption: With the rule, app2 answers 203.0.113.10. The mark sends the reply to rt-public, and conntrack puts back 10.20.1.100 as the source.
    send:
      - {path: [app2, vrouter, igw, inet], label: "200 src 10.20.1.100", color: "#c2255c"}
```

**Task 2.** Build the layer 4 load balancer on `vrouter`, open `sg-app` to clients on 8080, and give the load balancer its elastic IP on `igw`.

```bash on:vrouter
nft add table ip vpc_lb
nft add chain ip vpc_lb prerouting '{ type nat hook prerouting priority dstnat; policy accept; }'
nft add rule ip vpc_lb prerouting ip daddr 10.20.1.100 tcp dport 8080 ct mark set 100 counter dnat to numgen inc mod 2 map '{ 0 : 10.20.2.10, 1 : 10.20.2.11 }'
nft add chain ip vpc_lb replies '{ type filter hook prerouting priority mangle; policy accept; }'
nft add rule ip vpc_lb replies ct mark 100 meta mark set ct mark
ip rule add pref 50 fwmark 100 lookup rt-public
nft insert rule inet vpc sg_app_in tcp dport 8080 accept comment '"inbound: TCP 8080 from anywhere (pass-through load balancer)"'
```

```bash on:igw
nft add element ip igw eip_in  '{ 198.51.100.100 : 10.20.1.100 }'
nft add element ip igw eip_out '{ 10.20.1.100 : 198.51.100.100 }'
```

```bash on:inet
for i in 1 2 3 4; do curl -s http://198.51.100.100:8080/; done
```

```text
server=app2 client=203.0.113.10:44256 xff=-
server=app1 client=203.0.113.10:44262 xff=-
server=app2 client=203.0.113.10:44270 xff=-
server=app1 client=203.0.113.10:44282 xff=-
```

```bash on:vrouter
conntrack -L -p tcp --dport 8080 | grep 10.20.1.100
```

```text
conntrack v1.4.8 (conntrack-tools): 46 flow entries have been shown.
tcp      6 109 TIME_WAIT src=203.0.113.10 dst=10.20.1.100 sport=44270 dport=8080 src=10.20.2.11 dst=203.0.113.10 sport=8080 dport=44270 [ASSURED] mark=100 use=1
tcp      6 109 TIME_WAIT src=203.0.113.10 dst=10.20.1.100 sport=44256 dport=8080 src=10.20.2.11 dst=203.0.113.10 sport=8080 dport=44256 [ASSURED] mark=100 use=1
tcp      6 101 TIME_WAIT src=203.0.113.10 dst=10.20.1.100 sport=38526 dport=8080 src=10.20.2.10 dst=203.0.113.10 sport=8080 dport=38526 [ASSURED] mark=100 use=1
tcp      6 109 TIME_WAIT src=203.0.113.10 dst=10.20.1.100 sport=44262 dport=8080 src=10.20.2.10 dst=203.0.113.10 sport=8080 dport=44262 [ASSURED] mark=100 use=1
tcp      6 109 TIME_WAIT src=203.0.113.10 dst=10.20.1.100 sport=44282 dport=8080 src=10.20.2.10 dst=203.0.113.10 sport=8080 dport=44282 [ASSURED] mark=100 use=1
```

### What happened

Both samples come from one run; `inet`'s client ports, and the seconds left in `TIME_WAIT` (the third column), will differ on yours. The backends saw `inet`'s own address and port: the connection was never ended in the middle, only redirected. The `conntrack` entries show it, one per connection (port `38526` here is the lab's own check, a little earlier): the original direction is addressed to `10.20.1.100`, the reply comes from `10.20.2.10` or `10.20.2.11`, and `mark=100` steered the reply.

The network access control list (ACL) let it in through rule 110, which allows every high port, including 8080, from anywhere (lab 5); `sg-app` needed the new rule. In AWS this is the Network Load Balancer with client IP preservation, enabled by default for instance targets; as with any pass-through design, the targets' security groups must then allow the clients' addresses.

### What if a backend dies?

Stop `app2`'s web server, wait five seconds, and ask both load balancers four times:

```bash on:app2
pkill -f whoami.py
```

```bash on:lb
echo "show servers state app" | socat - UNIX:/run/haproxy.sock | awk 'NR>2 && NF>5 {print $4, "op_state=" $6}'
```

```text
app1 op_state=2
app2 op_state=0
```

**In the browser.** [Open HAProxy stats](web:lb:8404) and find the `app` backend. In the **Status**
column `app2` is `DOWN` (with how long ago it changed) and `app1` `UP`; **LastChk** says why:
`L4CON` for `app2`, a connection problem on layers 1 to 4 (here the refused connection), and
`L7OK/200` for `app1`, a health check that passed at layer 7 (HAProxy 2.8 Management Guide, `check_status`).
The page reloads every 2 seconds (`stats refresh 2s`), so leave it open when you start `app2`'s server
again below and watch its row turn back to `UP`.

```bash on:inet
for i in 1 2 3 4; do curl -s -m 2 http://198.51.100.30:8080/ || echo L7 failed; done
for i in 1 2 3 4; do curl -s -m 2 http://198.51.100.100:8080/ || echo L4 failed; done
```

HAProxy marked `app2` down (operational state `0`; `2` is running) after two failed checks, and all four requests went to `app1`. The nftables balancer kept sending every second connection to `app2`: two of its four requests printed `L4 failed`. Real layer 4 load balancers have health checks too; ours doesn't, and that's the difference between a rule and a service.

**Measure it.** The **Runs** tab repeats this experiment on a clock: it stops `app2`'s server 3 s into the run, asks both load balancers twice a second, reads HAProxy's server states on `lb`, and starts the server again at 22 s. It counts the failed requests through each balancer and the seconds until HAProxy marked `app2` down.

Run it once, pin the run, set the lever for HAProxy's check interval (`inter`, 1 to 5 s) to 5 s, and run again: the interval decides how long HAProxy keeps sending clients to a dead server, while the layer 4 balancer's failures don't move. Start the server again before you finish:

```bash on:app2
(python3 /usr/local/bin/whoami.py </dev/null >/dev/null 2>&1 &)
```

```quiz
question: "Why did sg-app need a new rule for the layer 4 load balancer but not for HAProxy?"
choices:
  - text: "Pass-through keeps the client's address as the source, so the backend's group must allow the clients themselves"
    correct: true
    why: "Only the destination was rewritten; packets reached app1 with source 203.0.113.10, which is not in sg-web."
  - text: "The layer 4 load balancer uses a different port"
    why: "Both send to port 8080; the difference is the source address."
  - text: "Destination NAT in nftables bypasses connection tracking"
    why: "Destination NAT relies on conntrack; the drop came from the security group's source check."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Layer 7 proxy | Application Load Balancer | Application Gateway, Front Door | Application Load Balancers (regional, global) | HAProxy on `lb` |
| Client address at the backend (L7) | `X-Forwarded-For` (append by default) | `X-Forwarded-For` | `X-Forwarded-For`: client, then load balancer | `option forwardfor` |
| Layer 4 pass-through | Network Load Balancer | Azure Load Balancer | passthrough Network Load Balancer (direct server return) | destination NAT in `vrouter` |
| Client address at the backend (L4) | preserved (instance targets, default) | preserved | preserved; the packet still has the load balancer's address as destination | preserved |
| Security group on the L4 load balancer | Network Load Balancer: optional, since August 2023, only at creation; targets may name it even with client IP preservation | — | — | none |
| Health checks | every 30 s; healthy 5, unhealthy 2 (Network Load Balancer defaults) | health probes | health checks | HAProxy: 2 s, fall 2, rise 2; none at L4 |
| Where the replies go | back through the load balancer's fabric | the fabric | straight to the client | `ct mark` and an `ip rule` |

<details class="deeper"><summary>Going deeper: how a Network Load Balancer decides a target is healthy, and what happens when none is</summary>

The plain idea: a health check is a small probe repeated on a timer, and a target changes state only after several results in a row agree. AWS documents every knob for its Network Load Balancer:

| Setting | Default | Range |
|---|---|---|
| Protocol | TCP; HTTP and HTTP Secure (HTTPS) are options | — |
| Interval | 30 s | 5–300 s |
| Timeout | 10 s for TCP and HTTPS, 6 s for HTTP | 2–120 s |
| Healthy threshold | 5 consecutive successes | 2–10 |
| Unhealthy threshold | 2 consecutive failures | 2–10 |
| HTTP success codes | 200–399 | 200–599 |

So with the defaults a dead target leaves the pool after two failed checks, roughly a minute, and a repaired one comes back only after five good ones, roughly two and a half minutes. AWS adds that the checks are distributed across the load balancer's nodes and decided by consensus, so a target receives more checks than the interval suggests.

Three behaviors worth knowing before an incident:

- **Unhealthy target, open connections.** When a target becomes unhealthy, the Network Load Balancer answers packets of client connections bound to it with a TCP reset (RST).
- **Fail open.** If every target in every enabled Availability Zone fails at once, or the target group is empty, the load balancer *fails open* and sends traffic to all targets regardless of health. A health check that fails everywhere (a wrong path, a blocked port) therefore looks like "health checks are ignored".
- **A whole zone unhealthy.** With no healthy target in one zone, AWS removes that zone's load balancer address from the Domain Name System (DNS) name.

The bare nftables balancer of Part 2 has no checks, so it keeps sending to a dead backend forever.

</details>

## Summary

- A layer 7 load balancer is a proxy: it ends the client's connection, reads the request and opens a new connection to a backend.
- A layer 4 pass-through load balancer never ends the connection. It picks a backend per connection and rewrites only where the packets go.
- You built both. Behind the proxy the backends saw the load balancer's address and read the client from a header; behind the pass-through one they saw the client's own address.
- The backends' security rules follow the source address they see, so the same app needs different rules behind each kind.
- A health check counts failures and successes in a row before it changes a target's state.
- You stopped one backend: the proxy took it out of rotation after two failed checks, while the plain nftables rule kept sending it every second connection.
- A backend should trust the client address in the header only when its own proxy wrote it, because any client can send that header.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Layer 7 load balancer | a proxy that reads HTTP requests and opens its own connection to a backend | Concepts for this lab |
| Layer 4 load balancer | forwards connections without ending them, so the backend sees the client's address | Concepts for this lab |
| Backend | one of the servers a load balancer spreads the traffic across | Concepts for this lab |
| Forwarded-for header | the HTTP header in which a proxy writes the client's address | Concepts for this lab |
| Direct server return | replies go straight from the backend to the client | Concepts for this lab |
| Health check | a repeated probe that decides whether a target may receive traffic | Concepts for this lab |
| Threshold | how many results in a row must agree before a target changes state | Concepts for this lab |
| Client IP preservation | AWS's name for keeping the client's address as the source at layer 4 | Part 2 |

## Verify

```console
labctl check platform-cloud-vpc-load-balancers
```

Leave `app2`'s server running: the next lab, `platform-cloud-vpc-middlebox`, uses both app servers.

## Security lens

- A layer 7 load balancer is an attack surface of its own (HTTP parsing, Transport Layer Security (TLS) termination) but also a place to filter: web application firewalls hang off it.
- `X-Forwarded-For` is just a header. A client can send `X-Forwarded-For: 10.0.0.1` itself; trust only the last address your own proxy added.
- Notice it: HAProxy's `show servers state` here, target health in a real cloud. A backend flapping between up and down often means its health check is too strict, not that it's broken.

## Further consideration

1. Google Cloud's passthrough load balancer delivers packets whose destination is still the load balancer's address. What must each backend VM do to accept them, and why doesn't our destination NAT version need that?
2. A layer 4 load balancer picks a backend per connection, not per request. Your clients hold one long-lived connection each. What does that do to the balance between two backends?

## Reference

- AWS, [*Update the security groups for your Network Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html) (groups only at creation; target rules naming the load balancer's group work with client IP preservation; health checks and outbound rules); [AWS What's New, August 2023: Network Load Balancer supports security groups](https://aws.amazon.com/about-aws/whats-new/2023/08/network-load-balancer-supports-security-groups)
- AWS, *Elastic Load Balancing*: "Target groups for your Network Load Balancers" (client IP preservation), ["Health checks for Network Load Balancer target groups"](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/target-group-health-checks.html) (defaults and ranges, consensus checks, RST for an unhealthy target, fail open, DNS removal per zone), "HTTP headers and Application Load Balancers" (`X-Forwarded-For`)
- Microsoft Learn, *What is Azure Load Balancer?* (pass-through, health probes), *What is Azure Application Gateway?*
- Google Cloud, *External passthrough Network Load Balancer overview* (source IP preserved, direct server return) and *External Application Load Balancer overview* (`X-Forwarded-For`)
- HAProxy 2.8 Configuration Manual: `option forwardfor`, `option httpchk`, `server … check inter fall rise`, `stats uri`, `stats refresh`; Management Guide: `show servers state`, the `check_status` codes
- nft(8): `numgen`, `dnat`, `ct mark`, `meta mark`; ip-rule(8): `fwmark`
- Jeff Barr, [*New – AWS Application Load Balancer*](https://aws.amazon.com/blogs/aws/new-aws-application-load-balancer/), AWS News Blog, 11 August 2016 (layer 7, content-based routing; the original renamed Classic Load Balancer)
- Jeff Barr, [*New Network Load Balancer – Effortless Scaling to Millions of Requests per Second*](https://aws.amazon.com/blogs/aws/new-network-load-balancer-effortless-scaling-to-millions-of-requests-per-second/), AWS News Blog, 7 September 2017 (tens of millions of requests per second, one static IP address per Availability Zone)
