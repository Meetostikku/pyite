# Incident: the store, on two clusters

## Introduction

**Where this lab starts.** `k8sops-reading-method`, the first lesson of this module, gave cluster network tickets one order of six questions, and `k8sops-packet-walk` walked one working request through two clusters, hop by hop. This lab uses both on a real ticket.

**The problem it solves.** A drill tells you which part of the network to look at. An incident doesn't. A user reports what they saw, several teams changed things in the same week, and the evidence is spread over layers that each keep their own records. The work is to get from the report to what actually broke, with evidence at every step, and to fix it where it lives.

**Where it came from.** Handling incidents is a practice with its own literature. Google's book on site reliability engineering (SRE) defines a postmortem as a written record of an incident: its impact, the actions taken to mitigate or resolve it, the root causes, and the follow-up actions that keep it from happening again. The book calls blameless postmortems a tenet of SRE culture, focused on the contributing causes, not on indicting a person or a team ([SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/)). The Further consideration questions at the end of this lab ask for such follow-up actions.

**Where this lab fits.** This is the third lesson of the packet walk and troubleshooting module, on the same two clusters and fabric as `k8sops-packet-walk`. `k8sops-dns-debug` comes next and goes deep on the first of the six questions, the name.

## Before you start

- `k8sops-reading-method`: the triage order for "the app can't reach X" and the tool that answers each question, from the Domain Name System (DNS) on, on flannel and on Cilium. This lab is that method, on a real ticket.
- `k8sops-packet-walk`: the same two clusters on the same fabric, walked hop by hop when everything worked. Its walk is your picture of how things should be.

## Scenario

The store runs on the same fabric as in `k8sops-packet-walk`. Cluster A (k3s with flannel's Virtual Extensible Local Area Network (VXLAN) overlay, kube-proxy, MetalLB and Traefik) serves the shop for `store.example` at `198.51.100.10`. The shop's product page shows each product's price, which the shop asks for on every page view from the pricing service. The pricing team runs that service on cluster B (Cilium 1.20.6 with native routing, its Border Gateway Protocol (BGP) control plane and its Gateway) for `pricing.example` at `198.51.100.20`. The shop asks for the price by name, `http://pricing.example/price/1`.

Several teams made changes this week, as they do every week. This morning the store team opened one ticket:

> **Ticket, team store:** "Users say store.example is broken. The product page (`/cgi-bin/page`) opens, but says `price: unavailable`, and the product image (`/img/big`) starts loading and never finishes. The front page loads fine. The pricing team says their service is healthy: their monitor has said `ok` all day."

Your job: work the ticket until users get the page with a price and the whole image. Find each cause where it lives and fix it there. Every fault is a real misconfiguration of the kind a team makes in a busy week; no image, program or pod definition is broken.

Three rules hold for every task, as they would on a real shift. Fix each cause in the object or device where it lives, not with a workaround on another layer. Leave every team's applications, Deployments and monitors as they are, unless one of them is the cause. And open nothing wider than it was: whatever was closed to a sender before still is after your fix. **Check** tests these rules too, not only the symptom.

Each router is its own Autonomous System (AS), and every Internet Protocol (IP) address below is fixed by the lab.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `spine1` | FRR spine, AS 65001 | `eth1` `10.0.1.1/31` → leaf1, `eth2` `10.0.2.1/31` → leaf2 | eBGP to both leaves |
| `leaf1` | FRR leaf, rack 1, AS 65101 | `eth1` `10.0.1.0/31` → spine1; `br0` `192.168.1.1/24` over `eth2` a-cp, `eth3` b-cp, `eth4` reg | peer groups `KA` (AS 64512) and `KB` (AS 64513) |
| `leaf2` | FRR leaf, rack 2, AS 65102 | `eth1` `10.0.2.0/31` → spine1; `br0` `192.168.2.1/24` over `eth2` a-w, `eth4` b-w; `eth3` `192.168.20.1/24` users' LAN | the same two peer groups |
| `a-cp` | cluster A server, rack 1 | `eth1` `192.168.1.10/24` | the shop pod runs here; `kubectl` for cluster A |
| `a-w` | cluster A agent, rack 2 | `eth1` `192.168.2.12/24` | Traefik runs here |
| `b-cp` | cluster B server, rack 1 | `eth1` `192.168.1.20/24` | the pricing pod runs here; `kubectl`, `cilium`, `hubble` for cluster B |
| `b-w` | cluster B agent, rack 2 | `eth1` `192.168.2.22/24` | the pricing team's monitor, `probe`, runs here |
| `reg` | lab registry | `eth1` `192.168.1.5/24` | Cilium's images |
| `client` | a user | `eth1` `192.168.20.100/24` | `curl`, `tcpdump` |

## Concepts for this lab

### One ticket, more than one cause

A ticket describes what a user saw, not what broke. Two symptoms in one ticket may share one cause, or have one each, and one symptom may need two fixes before it goes away. So treat each symptom as its own thread, follow it in the triage order, and after every fix test again from the user's side: a symptom that stays after a real fix means the thread has another cause further along, not that the fix was wrong.

The people who report a problem usually add an explanation, and it is worth keeping apart from the report. "It fails" is an observation; "it's the network" is a theory. Google's book on site reliability engineering advises that a good report says what was expected, what happened instead and how to reproduce it ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). When those three are missing, getting them is your first task.

The book adds that real systems often fail through several factors, none of which would have been enough alone, so the first thing you find wrong may be real and still not be the end of the thread.

### Every layer keeps its own evidence

No single tool sees a whole request. Each layer records what it did in its own place, for its own reader, and most of them record nothing at the client. On this ticket's path the candidates are many:

| Layer | Where it can go wrong | Where its evidence is |
|---|---|---|
| Name | the pod's `/etc/hosts`, its search list and `ndots`, the cluster's DNS server, what that server forwards to or is configured with | `nslookup` from the pod, the DNS server's configuration and logs |
| Edge and proxy | a Gateway's listeners, an HTTPRoute's hostnames and backends, the proxy's own timeouts | the Gateway's and route's `status`, the proxy's error text |
| Policy | a NetworkPolicy or CiliumNetworkPolicy on either end, in either direction | Hubble's verdicts, `cilium-dbg monitor --type drop`, the policy objects |
| Service | a selector that matches no pod, a port that doesn't match, no ready backend | the EndpointSlice, the proxy's rules or eBPF maps |
| Routing | a missing or filtered BGP route, a wrong next hop, a host route | `show bgp`, `ip route` on each hop |
| Links and tunnels | a tunnel that doesn't reach, a link setting that differs from its neighbors', a queue or filter on a hop | captures on both sides of a hop, `ip -s link` counters, `tc -s qdisc` |
| Connection tracking | an entry that outlived its backend | `conntrack -L`, `cilium-dbg bpf ct list` |

The method works because it asks each layer the one question it can answer, in an order that rules out the cheap causes first.

Evidence also disappears. Counters start again when a device does, logs roll over, and an entry in a table lasts only as long as its timer. So read before you restart, and copy what you read.

In a real outage the first duty is to stop the harm, even if the cause is still unknown, but the SRE book says that quick triage doesn't rule out steps to preserve evidence, such as logs, for the root-cause analysis that follows. A restart that helps without an explanation is a loan: the cause is still there, and it will come back with less evidence than today.

### Comparing with something that works

The fastest evidence is a difference between a case that works and one that doesn't, when the two share almost everything: two requests of different sizes to the same address, the same request through two entrances, the same request from two places. Keep the part that differs, and look there. Then shrink the difference: a capture at each hop tells you the first place where the two cases part.

Comparing is also how you keep yourself honest. The same chapter lists the traps: chasing a symptom that isn't relevant, holding on to the cause of the last outage, and taking two things that happened together for cause and effect.

A comparison protects you, because it can come out against your theory. Before you run a test, say what you expect to see if you're right and what if you're wrong; if both answers look the same, choose another test. And when a test rules something out, write that down too. It is a result, it shortens the path for whoever takes over the ticket, and it keeps you from checking the same thing twice at the end of a long shift.

## How to work the ticket

1. Reproduce each symptom from client, the users' side, and write down exactly what you see: a timeout, an error message, a count of bytes.
2. For each symptom, find the path: which name, which address, which node, which proxy, which pod. `k8sops-packet-walk` is the map.
3. Walk the triage order on that path: name, policy, Service and EndpointSlice, node routing, encapsulation and Maximum Transmission Unit (MTU), connection tracking. Ask each question with the tool for that cluster.
4. Compare with a case that works, and keep the half where they differ.
5. Fix the cause where it lives, one change at a time, and test again from client. Then check that what you already fixed stays fixed.

```mermaid
flowchart TD
  A["Reproduce from client:<br/>what exactly fails?"] --> B["Find the path:<br/>name, address, node, proxy, pod"]
  B --> C["Find a case that works<br/>and shares most of the path"]
  C --> D["Capture or read evidence<br/>hop by hop on both cases"]
  D --> E{"First place where<br/>the two cases part?"}
  E --> F["Read that layer's own evidence<br/>and fix the cause there"]
  F --> G["Test again from client;<br/>earlier fixes still hold?"]
  G -->|symptom stays| B
```

## Part 1 — The image never finishes

**Why.** The front page loads, and the image doesn't, from the same address, through the same Gateway, to the same pod. Almost everything on the two paths is shared, so the difference between them is the best clue you have.

**How.** On client, compare `curl -s -o /dev/null -w '%{size_download}\n' -H 'Host: store.example' http://198.51.100.10/` with the same for `/img/big` (add `-m 20` so it gives up). `-s` silences the progress bar, `-o /dev/null` throws the body away, `-w '%{size_download}\n'` prints how many bytes arrived, and `-H` sets the `Host` header the Gateway routes by. A `tcpdump -nni eth1 host 198.51.100.10` on client while you fetch shows which packets arrive (`-nn`: no name or port lookups; `-i eth1`: the users' LAN interface).

Then follow the request and its reply along the walk's path, and at each hop compare what goes in with what comes out: `tcpdump` on the hop before and after, `ip -s link show` for each interface's settings and counters, `ip route` and `show bgp ipv4 unicast` for the routes, `tc -s qdisc show` for queues. The **Tests** tab has the image fetch as **The product image**.

```text
0 bytes in 20.002610 s
```

```show
title: Two requests, one path, captured hop by hop
text: Step through the comparison method on a path of several hops, for two requests that share everything but one property.
simplifies: A generic path; the hops stand for routers, nodes and proxies on the real one, and the replies for whole TCP exchanges.
stage:
  nodes:
    cli: {at: [40, 140], kind: host, label: "client"}
    h1: {at: [230, 140], kind: router, label: "hop 1"}
    h2: {at: [420, 140], kind: router, label: "hop 2"}
    srv: {at: [600, 140], kind: server, label: "server"}
  links: [cli-h1, h1-h2, h2-srv]
simulate:
  - caption: "Two requests leave client for the same address: one that works and one that fails. Write down exactly how each ends: an answer, an error, a count of bytes, a timeout."
    send: [{from: cli, to: h1, label: "request A"}, {from: cli, to: h1, label: "request B"}]
  - caption: "Capture on both sides of each hop while you repeat them. A packet seen going in and coming out passed that hop; the replies travel back the same way, often on another path."
    send: [{from: h1, to: h2, label: "A and B"}, {from: h2, to: srv, label: "A and B"}]
    ports: {h1:h2: {text: "capture", tone: info}, h2:srv: {text: "capture", tone: info}}
  - caption: "Follow the replies back. The first place where one case is seen going in and not coming out is where the two cases part."
    send: [{from: srv, to: h2, label: "replies"}, {from: h2, to: h1, label: "reply A only?"}]
    ports: {h2:h1: {text: "compare", tone: warn}}
  - caption: "Only then read that one place's state: its routes, filters, queues, interface settings and counters, each against its neighbors'. The hop that lost the packets is often the only one that kept any record."
    ports: {h2:h1: {text: "read its state", tone: info}}
```

**Predict.** If a reply stops somewhere on the path, what does a capture at client show, and what does a capture at the server show? How many captures does it take to find the hop where it stops?

**Task 1.** Make the whole product image download from client: `curl -s -m 20 -o /dev/null -w '%{size_download}\n' -H 'Host: store.example' http://198.51.100.10/img/big` prints `1048576`.

**Observe.** The download finishes with all 1048576 bytes, and the front page still loads.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Read the counters and settings you looked at again: which of them moved while the image stalled, and on which device? Nothing at the shop, at Traefik or at the client was wrong, and none of them could have told you.

leaf2's port to a-w had a smaller MTU than every other link on the fabric, so full-size frames between a-w and leaf2 were dropped on that link, and the only record was a drop counter on it. Small replies fit, which is why the front page looked healthy all along. A router that can't forward a packet with the Don't Fragment bit set is meant to send back an Internet Control Message Protocol (ICMP) "fragmentation needed" message ([Request for Comments (RFC) 1191](https://www.rfc-editor.org/rfc/rfc1191.html)), but a frame dropped on arrival never reaches the forwarding step, so nobody sent one. `ip link set eth2 mtu 9500` on leaf2 put it back ([ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html)).

Lowering an MTU inside cluster A instead would have hidden the symptom for this one path and left the fabric link wrong for everything else: that is why **Check** also sends a full-size frame across that link.

</details>

> **Think about it:** Which of today's commands would catch the same kind of mistake on a new link before a user does?

## Part 2 — The price, at the pricing service

**Why.** The pricing team's monitor says `ok`, and the shop gets no price. Both are true. Before blaming the shop's side, check whether the pricing service answers the way the shop reaches it: by name, at the Gateway's address, through cluster B's Gateway.

**How.** On client, `curl -s -m 10 -H 'Host: pricing.example' http://198.51.100.20/price/1` asks for the price through cluster B's Gateway, as the shop does but without the shop's name lookup. Compare that with the monitor: on b-cp, `kubectl -n pricing exec deploy/probe -- wget -q -T 3 -O - http://pricing/price/1` (`-q` quiet, `-T 3` a 3-second timeout, `-O -` the body to the screen). 

If one answers and the other doesn't, list what differs between the two paths: the sender, its node, the proxy in between, the address it asks for. Then ask cluster B about each difference: `kubectl -n pricing get gateway,httproute -o wide` and `kubectl -n pricing describe httproute pricing` for the edge, `kubectl -n pricing get endpointslices` for the backends, `kubectl get networkpolicy,ciliumnetworkpolicy -A` for the policies, and `hubble observe --namespace pricing --last 30` for what Cilium did with each flow (add `--verdict DROPPED` for drops only). **Hubble UI** opens from b-cp's node window: [Open Hubble UI](web:hubble-ui:80).

```text
upstream connect error or disconnect/reset before headers. reset reason: connection timeout
```

```show
title: Same pod, two ways in
text: Step through how to compare the monitor's request with a user's request through the Gateway, when one works and the other doesn't.
simplifies: One request each; the replies and the TCP handshake are left out.
stage:
  nodes:
    probe: {at: [40, 40], kind: host, label: "probe pod, ns pricing"}
    cli: {at: [40, 240], kind: host, label: "client"}
    gw: {at: [320, 240], kind: server, label: "cluster B's Gateway"}
    pod: {at: [600, 140], kind: host, label: "pricing pod"}
  links: [probe-pod, cli-gw, gw-pod]
simulate:
  - caption: "The monitor asks the pricing Service from inside the namespace, by the Service's name. Its answer proves the pod and the Service work for that sender."
    send: [{from: probe, to: pod, label: "GET /healthz"}]
    ports: {probe:pod: {text: "answers", tone: ok}}
  - caption: "A user's request takes another way: to the Gateway's address, through its listener and route, then from the Gateway's proxy to a backend."
    send: [{from: cli, to: gw, label: "GET /price/1"}, {from: gw, to: pod, label: "proxied request"}]
  - caption: "Write down every difference: the sender, the node it comes from, the proxy between, the route that picks the backend. Each one is a candidate."
    ports: {gw:pod: {text: "what differs?", tone: warn}}
  - caption: "Ask the layer that owns each candidate: the route's status, the backend list, the proxy's error text, Cilium's verdict for that flow in Hubble. One of them will tell the two cases apart."
    ports: {gw:pod: {text: "ask each layer", tone: info}}
```

**Predict.** The monitor runs on b-w, in rack 2, as the Gateway's proxy on b-w does for a user's request. What does that rule out about the path between the racks?

**Task 2.** Make client get the price through cluster B's Gateway: `curl -s -m 10 -H 'Host: pricing.example' http://198.51.100.20/price/1` prints `12`.

**Observe.** Hubble shows the Gateway's requests to the pricing pod as `FORWARDED`, and the monitor still says `ok`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The monitor tested a path no user takes. The pricing team's CiliumNetworkPolicy admitted only pods of namespace pricing. A request through the Gateway reaches the pod from Cilium's Envoy, which opens its own connection, and Cilium gives that traffic the reserved identity `ingress`, not a pod's, so the policy dropped it; only Hubble's verdicts showed the difference.

The fix adds a rule `fromEntities: [ingress]` on port 80 next to the namespace rule ([Cilium 1.20: Layer 3 policy, entities](https://docs.cilium.io/en/v1.20/security/policy/language/)). Deleting the policy, or admitting `world` or `all`, would also have brought the price back, and would have opened the pod to every other sender: **Check** tries one from another namespace. Is the shop's page fixed now? Try it before you go on.

</details>

> **Think about it:** What would the pricing team's monitor have to do to catch this kind of fault on the day it is made?

## Part 3 — The price, at the shop

**Why.** If the price still doesn't show, the thread isn't finished: the Gateway answers client, so whatever is left is between the shop pod and that Gateway, starting with the first thing the shop does.

**How.** The shop asks by name, from inside cluster A. On a-cp, `kubectl -n store exec deploy/shop -- nslookup pricing.example` shows what the shop gets for the name, and `kubectl -n store exec deploy/shop -- wget -q -T 3 -O - --header 'Host: pricing.example' http://pricing.example/price/1` repeats its request. Compare each step with what you know from Part 2.

A name can be answered from several places, and each has its own evidence: the pod's own `/etc/hosts` and `/etc/resolv.conf` (`kubectl -n store exec deploy/shop -- cat /etc/resolv.conf`), the cluster's DNS server and its configuration (`kubectl -n kube-system get configmaps`, `kubectl -n kube-system logs deploy/coredns`), and whatever that server forwards to. Once the address is right, the path from cluster A to the Gateway is the next candidate: `ip route get 198.51.100.20` on a-cp, and the leaves' BGP tables.

```show
title: Following a pod's own request, step by step
text: Step through the shop pod's request for a price as a list of steps, each with the evidence that proves it.
simplifies: The A query only; AAAA queries, caching and the TCP handshake are left out.
stage:
  nodes:
    shop: {at: [40, 140], kind: host, label: "shop pod, ns store"}
    dns: {at: [320, 40], kind: server, label: "cluster A's DNS"}
    gw: {at: [600, 140], kind: server, label: "the address it got"}
  links: [shop-dns, shop-gw]
simulate:
  - caption: "pricing.example has one dot, fewer than ndots:5, so the resolver first tries the pod's search domains, such as pricing.example.store.svc.cluster.local, and gets NXDOMAIN for each."
    send: [{from: shop, to: dns, label: "A? pricing.example.store.svc…"}, {from: dns, to: shop, label: NXDOMAIN}]
    ports: {shop:dns: {text: "not a Service", tone: muted}}
  - caption: "Then it asks for the name as written, and connects to whatever address comes back. nslookup from the pod shows that address and which server gave it."
    send: [{from: shop, to: dns, label: "A? pricing.example"}, {from: dns, to: shop, label: "an address"}]
  - caption: "Compare that address with the one you know the service has. A DNS answer looks the same whether it is right or wrong, so only the comparison tells."
    ports: {shop:dns: {text: "compare", tone: warn}}
  - caption: "Then follow the connection: does a route lead to that address, and does the request reach the Gateway's proxy? Each step either matches what you expect or is the next place to look."
    send: [{from: shop, to: gw, label: "GET /price/1"}]
    ports: {shop:gw: {text: "route? answer?", tone: info}}
```

**Predict.** What would the shop see if the name gave an address that no router has a route for? And what if it gave the right address, but Part 2 weren't fixed yet?

**Task 3.** Make the product page show a price: `curl -s -m 15 -H 'Host: store.example' http://198.51.100.10/cgi-bin/page` on client prints a line `price: ` followed by a number.

**Observe.** The page shows `price: 12`, the image downloads in full, and the pricing team's monitor still says `ok`. Run **Check**: every check passes.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

Cluster A's CoreDNS answered `pricing.example` from a server block in k3s's `coredns-custom` ConfigMap ([k3s: CoreDNS custom configuration imports](https://docs.k3s.io/advanced#coredns-custom-configuration-imports)), whose `hosts` plugin ([CoreDNS: hosts](https://coredns.io/plugins/hosts/)) held the address `198.51.100.21`, one digit off and announced by no one. The fix corrects the record to `198.51.100.20` and restarts CoreDNS so it reads the change at once.

A `hostAliases` entry in the shop's Deployment, or a line in the pod's `/etc/hosts`, would have fixed the page for one pod and left every other pod with the wrong answer: **Check** asks the cluster's DNS from the pod, and checks the Deployment.

One symptom, `price: unavailable`, had two causes on two clusters, and fixing either alone left the page exactly as broken as before. That is why the method tests again after every fix and keeps going while the symptom stays. The image had a cause of its own on the fabric, which neither cluster could see. Three teams, three layers, one ticket.

</details>

> **Think about it:** Each of today's faults was made by a different team in a normal week. Which review, of which change, would have caught each one?

## Implementation notes

- The clusters are built as in `k8sops-packet-walk`. Each server's start script `/pyite-init.sh` starts k3s and, in the background, the rest; its log is `/var/log/pyite-setup.log`. k3s logs to `/var/log/k3s.log`.
- The shop's product page is a small shell script run by BusyBox httpd's Common Gateway Interface (CGI) that asks for the price with `wget` each time it is opened, and prints `price: unavailable` when it gets no answer within 3 seconds.
- The pricing team's monitor writes its last result to `/tmp/status` in its pod every 10 seconds.
- `cilium-dbg` on b-cp and b-w runs the Cilium agent's own `cilium-dbg` on that node, for example `cilium-dbg monitor --type drop`.
- The routers run FRR 10.4; their BGP configuration is the running configuration in `vtysh`. Each router also has a Linux shell with `ip`, `tc` and `tcpdump`, as every node here does.

## Summary

- You worked one ticket on two clusters until every symptom was gone, and tested each fix from the side that reported it.
- A ticket describes what a user saw, not what broke. Follow each symptom as its own thread, because one symptom can have more than one cause.
- Keep observations apart from theories. A good report says what was expected, what happened instead and how to reproduce it.
- No single tool sees a whole request. Each layer keeps its own evidence, in its own place.
- The quickest evidence is a difference between a case that works and one that doesn't, when the two share almost everything. Look at the first place where they part.
- Before a test, say what you expect to see if you are right and what if you are wrong. If both look the same, choose another test.
- Read and copy evidence before you restart anything, because counters, logs and table entries don't last.
- Fix a cause where it lives, one change at a time, open nothing wider than it was, and check that earlier fixes still hold.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Symptom thread | One symptom followed through the triage order until it is gone | One ticket, more than one cause |
| Observation | What was seen, without an explanation | One ticket, more than one cause |
| Theory | A proposed cause, still to be tested | One ticket, more than one cause |
| Layer evidence | The record a layer keeps of what it did, in its own place | Every layer keeps its own evidence |
| Root-cause analysis | Finding out why it broke, after the harm has been stopped | Every layer keeps its own evidence |
| Comparison test | Two cases that share almost everything, used to find the part that differs | Comparing with something that works |
| Workaround | A change on another layer that hides a symptom and leaves its cause | Scenario |

## Verify

```console
$ labctl check k8sops-incident
```

## Security lens

- Every cause on this ticket was a change by a team with the right to make it. Least privilege narrows who can change shared configuration; review and an audit trail tell you who did, and when.
- A health check proves only the path it tests. Test each service the way its users and its callers reach it, and alert on that.
- When you fix under pressure, the quickest fix is often the widest one. Note what each fix opened or changed, and check it again when the incident is over.

## Further consideration

1. The store's ticket mixed two symptoms. What would you add to the ticket form so that the first engineer learns what was expected, what happened instead and how to reproduce it?
2. A team's own monitor says its service is healthy while the people who call it see failures. What would you change about what it tests, and who should own it?
3. The shop asks for a price on every page view and waits up to 3 seconds. What does that do to the store when pricing is slow, and what would you change?

## Reference

- [Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/): checking a name from inside a pod, then the Service, its endpoints and the proxy rules (How to work the ticket, Part 3).
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): the pod's search list and `ndots` (Part 3).
- [Kubernetes: Debugging DNS resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/): `nslookup` from a pod, the DNS server's configuration and logs (Part 3).
- [Gateway API: HTTPRoute](https://gateway-api.sigs.k8s.io/reference/api-types/httproute/): a route's hostnames, backends and status (Part 2).
- [Cilium 1.20: Hubble](https://docs.cilium.io/en/v1.20/observability/hubble/): `hubble observe` and its `--verdict` filter (Part 2).
- [Cilium 1.20: Troubleshooting](https://docs.cilium.io/en/v1.20/operations/troubleshooting/): `cilium-dbg monitor` and the agent's view of drops (Concepts, Part 2).
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): capture filters and `-nn`, `-i` (Part 1).
- [iproute2: ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `ip -s link show`, an interface's settings and counters (Part 1).
- [curl(1)](https://curl.se/docs/manpage.html): `-w` variables such as `size_download`, `-m`, `-H` (Part 1).
- [Google SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/), by Chris Jones: what a good report says, common pitfalls, keeping evidence while you stop the harm, several factors that are causes only together (Concepts).
- [Google SRE book, ch. 15, Postmortem Culture: Learning from Failure](https://sre.google/sre-book/postmortem-culture/), by John Lunney and Sue Lueder: what a postmortem records, blameless postmortems (Introduction).
