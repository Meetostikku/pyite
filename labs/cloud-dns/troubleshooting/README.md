# Hybrid DNS troubleshooting: three names that stopped answering

## Introduction

**What it is and the problem it solves.** A hybrid Domain Name System (DNS) lookup crosses several
servers, each run by a different team or by the provider: a virtual machine's (VM's) resolver in the
cloud, an endpoint, a virtual private network (VPN), a DNS server in the data center. When a name stops
answering, the user sees only the last step, a timeout or an error code. Troubleshooting it means following one query hop by hop until the trail stops, and then finding
the setting behind that hop.

**Where it came from.** `cloud-dns-primer` tells the story of the cloud's resolver, its endpoints and its
rules. The words you read while you troubleshoot are far older: the response codes `dig` prints were
defined in 1987 in Request for Comments (RFC) 1035 ([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)),
and Concepts explains what each one says about where a query stopped.

**Where this lab fits.** This is the last lab of the `cloud-dns` module. It comes after the `resolve`
series, from `cloud-dns-resolve-vpc-resolver` to `cloud-dns-resolve-query-logging`, and starts from the
design that series built. Nothing new is taught: you use the series' tools on three tickets.

## Before you start

- `cloud-dns-resolve-vpc-resolver` and `cloud-dns-resolve-split-horizon`: the Virtual Private Cloud (VPC) resolver, private hosted zones and their association with VPCs.
- `cloud-dns-resolve-outbound-forwarding` and `cloud-dns-resolve-inbound-endpoint`: resolver endpoints, forwarding and system rules, and the data center's conditional forwarder.
- `cloud-hybrid-dc-vpn-two-tunnels`: the VPN and Border Gateway Protocol (BGP) sessions that carry every query between the cloud and the data center.
- The basic DNS and OpenTofu lessons: reading an answer from dig, and reading and applying a plan.

## Scenario

Kestrel Water's DNS names work the way the series `cloud-dns-resolve` left them: `vpc-app`'s VMs resolve the data center's `corp.example` through an outbound endpoint, the data center resolves the cloud's private zone `cloud.corp.example` through an inbound endpoint, and the analytics team in `vpc-data` was promised the cloud's names too. Then came a busy week of changes on both sides, and the analytics team's move into `vpc-data`. Three tickets are waiting. Work them in order: each one can hide the next.

The lab has the series' layout. The cloud side has two VPCs, each with its own router, resolver and VM, and a transit gateway. The data center side has a router, a DNS server and an office server. The VPN joins the transit gateway to the data center's router. The table gives every node.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud` (`network.tf`, `dns.tf`, `resolver.tf`, `endpoints.tf`), `cloud-show dns`, `cloud-show vpc` | `10.250.0.10` |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them; `http://127.0.0.1:5001/files/dns.txt` says which zone or rule wins per name | `10.250.0.5` |
| `rsa`, `rsb` | the resolvers of `vpc-app` and `vpc-data`; `rsa` also holds the endpoints `in-app` (`10.20.2.10`, `10.20.3.10`) and `out-app` (`10.20.2.20`, `10.20.3.20`) | `10.20.0.2`, `10.30.0.2` |
| `vra`, `vrb`, `app1`, `db1` | the VPC routers and their VMs | `app1` `10.20.1.10`, `db1` `10.30.1.10` |
| `hub` | the transit gateway, route table `tgw-rt`, the VPN's cloud end, autonomous system (AS) 64512 | |
| `onprem1` | the data center's router and VPN customer gateway, AS 65010 | local area network (LAN) `192.168.10.1`, DNS subnet `192.168.20.1` |
| `dcdns` | the data center's DNS server (Unbound and NSD) | `192.168.20.53` |
| `lan1` | a server in the data center, asking `dcdns` | `192.168.10.10` |
| `pubdns`, `inet`, `svc`, `ctrl` | the Internet's DNS, the Internet, the cloud services, the control network | |

| Ticket | Reported by | Text |
|---|---|---|
| 1 | the billing team | "Since Tuesday, billing on `app1` can't look up `db.corp.example`, and the office says no cloud name works for them either. The office can still reach `app1` by its address." |
| 2 | the office help desk | "`api.cloud.corp.example` hangs for a few seconds and then fails, from the office and from `app1`. The status page, `status.cloud.corp.example`, opens fine." |
| 3 | the analytics team | "We moved our job to `db1` in `vpc-data` as agreed. It can't resolve `api.cloud.corp.example`; the name doesn't exist, it says. And `portal.example.com` takes us to an address we can't reach." |

Each ticket's checks tell you when it is fixed. A last check confirms that the OpenTofu code and the API agree: change the cloud in its code, not around it.

## Concepts for this lab

**Follow the query, one hop at a time.** A hybrid lookup crosses several servers, and each hop can stop it. Write the path down first, then test each hop on its own.

For `app1` asking for `db.corp.example` the path is `app1` → `rsa` (the VPC resolver, matching a rule) → out of `out-app`'s address → the transit gateway and the VPN → `dcdns` → and the same way back.

For `lan1` asking for a cloud name it is `lan1` → `dcdns` (its forwarder) → `in-app` on `rsa` → the answer back.

Amazon Web Services (AWS) documents both paths and that an inbound or outbound endpoint needs a VPN or Direct Connect connection to the network on the other side (Route 53, *Considerations when creating inbound and outbound endpoints*).

**Three ways a query fails, and what each looks like.**

| What `dig` shows | What it points to |
|---|---|
| `connection timed out; no servers could be reached` after a few seconds, or SERVFAIL from a resolver that waited | somewhere on the way an answer never came: the query didn't arrive, or its answer didn't come back, or a server asked another one that never answered |
| `status: REFUSED` | a server got the query and won't answer this client |
| `status: NXDOMAIN` | a server answered: the name doesn't exist where it looked. Ask which zone it looked in |

**Why the codes mean what they mean.** The status words are the DNS's response codes, defined in 1987 in
RFC 1035. Name Error, shown as NXDOMAIN, "signifies that the domain name referenced
in the query does not exist", and is meaningful only from an authoritative server.

Server failure,
SERVFAIL, means "The name server was unable to process this query due to a problem with the name server."
Refused means "The name server refuses to perform the specified operation for policy reasons"
([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)).

A timeout is not a code at all:
no answer came back, so no server had its say. That is why a timeout sends you hop by hop to find where the
trail stops, while REFUSED and NXDOMAIN name a server that did answer.

**Tools for each hop.**

- `dig @<server> <name>` asks one server directly, skipping the ones in front of it. `+short` prints only the answer.
- `tcpdump -ni eth1 udp port 53` on `dcdns` shows each query that arrives, from which address, and the answer that leaves. `-n` prints addresses, not names.
- `/var/log/unbound-*.log` on `rsa` and `rsb` hold the queries each resolver got and the answers it sent.
- `cloud-show dns` on `ctl` lists the zones and their VPCs, the endpoints and the rules with the VPCs they're associated with; `curl -s http://127.0.0.1:5001/files/dns.txt` on `api` adds which zone or rule wins for each name.
- `tofu plan` on `ctl` compares the code in `/root/cloud` with what the API holds; `grep -n` through the `.tf` files finds the code behind a rule or zone you saw in `cloud-show dns`.
- `ip route get <address>` on a router prints the one route it would use for that address, and the interface it leaves by.

**Rules and zones, in the lab's model.** A forwarding rule covers its domain and every subdomain, the most specific rule wins, and a system rule keeps a subdomain with the VPC resolver (Route 53, *Using rules to control which queries are forwarded*).

A rule for a name takes precedence over a private zone of the same name (Route 53, *Considerations when working with a private hosted zone*). The lab applies rules before zones throughout, as `cloud-dns-resolve-outbound-forwarding` showed.

## Part 1 — Ticket 1: data center names from the cloud, cloud names from the office

**Why.** Two directions fail at once, and the VPN still carries traffic to `app1`. Before you guess, find out how far a query gets in each direction.

**Where to look.**

```bash on:app1
dig db.corp.example
```

```bash on:dcdns
tcpdump -ni eth1 -c 10 udp port 53
```

```bash on:lan1
dig status.cloud.corp.example
ping -c 2 10.20.1.10
```

```bash on:ctl
cloud-show dns
```

Start the `tcpdump` on `dcdns`, then run `dig` again on `app1` and on `lan1`. `-c 10` stops after ten packets.

```show
title: "Where does each query stop?"
text: "Simulated: the hops of a lookup from app1 and one from lan1, each with the question to ask there. The answers are yours to find."
simplifies: "The VPC router, the tunnels and the inside addresses are folded into the transit gateway. The lab's checks, not this card, say which hop fails."
stage:
  nodes:
    app1: {at: [40, 60], kind: host, label: "app1"}
    rsa: {at: [230, 160], kind: server, label: "rsa: endpoints"}
    hub: {at: [430, 160], kind: router, label: "hub: tgw-rt"}
    onprem1: {at: [620, 160], kind: router, label: "onprem1"}
    dcdns: {at: [820, 160], kind: server, label: "dcdns"}
    lan1: {at: [820, 300], kind: host, label: "lan1"}
  links: [app1-rsa, rsa-hub, hub-onprem1, onprem1-dcdns, lan1-dcdns]
tables:
  "the hops, both ways":
    columns: [hop, question, answer]
    rows:
      - [rsa, "which rule or zone, from which address?", "?"]
      - [hub, "a route to the target?", "?"]
      - [onprem1, "a route to the sender?", "?"]
      - [dcdns, "does the query arrive, does an answer leave?", "?"]
simulate:
  - caption: "app1's query: rsa matches a rule and sends it from an outbound endpoint address, through the transit gateway and the VPN to dcdns."
    send: [{path: [app1, rsa, hub, onprem1, dcdns], label: "A db.corp.example?"}]
  - caption: "lan1's query: dcdns forwards cloud names to the inbound endpoint's addresses on rsa, the same path the other way."
    send: [{path: [lan1, dcdns, onprem1, hub, rsa], label: "A status.cloud?", color: "#1c7ed6"}]
  - caption: "Every answer goes back to the address its query came from. Each router on the way picks its own route for that address."
```

```show
title: "DNS on dcdns's link, live"
text: "Live. Start the tcpdump above, then run dig on app1 and lan1, or the test Ticket 1: app1 gets 192.168.10.20 for db.corp.example: each dot is one DNS packet on dcdns's eth1, queries and answers."
live:
  link: dcdns:eth1
  filter: udp port 53
  label: DNS
  color: "#1c7ed6"
```

**Predict.** `tcpdump` on `dcdns` shows `app1`'s query arriving from `10.20.2.20` and an answer leaving. `app1` still times out. Which routers are left to ask, and what do you ask each one?

**Task 1.** Make `db.corp.example` resolve for `app1` and cloud names resolve for `lan1` again: follow the query and its answer until you find where the answer goes, and fix the cause where it lives. The checks expect `192.168.10.20` on `app1` and `10.20.1.10` for `status.cloud.corp.example` on `lan1`.

**What the checks confirm.** `dig +short db.corp.example` on `app1` prints `192.168.10.20`; `dig +short status.cloud.corp.example` on `lan1` prints `10.20.1.10`.

## Part 2 — Ticket 2: one cloud name that hangs

**Why.** `status.cloud.corp.example` works and `api.cloud.corp.example`, in the same zone, doesn't. Two names that share a zone and differ in their fate point at something that treats the two names differently.

**Where to look.**

```bash on:lan1
dig api.cloud.corp.example
dig status.cloud.corp.example
```

```bash on:rsa
tail -f /var/log/unbound-*.log
```

```bash on:ctl
cloud-show dns
```

Stop `tail -f` with Ctrl+C. On `api`, `curl -s http://127.0.0.1:5001/files/dns.txt` shows, for every name that has a rule or a zone, what `vpc-app`'s resolver does with it.

```show
title: "Where a cloud name goes from the office"
text: "Simulated: dcdns forwards cloud.corp.example to the inbound endpoint. Step through who decides what, for one name."
simplifies: "The VPN and the transit gateway are drawn as one link. Timers are left out: a real resolver gives up after its own time-out."
stage:
  nodes:
    lan1: {at: [40, 160], kind: host, label: "lan1"}
    dcdns: {at: [280, 160], kind: server, label: "dcdns: forwarder"}
    rsa: {at: [620, 160], kind: server, label: "rsa: in-app endpoint"}
  links: [lan1-dcdns, dcdns-rsa]
tables:
  "a query for a cloud name":
    columns: [at, decision]
    rows: []
simulate:
  - caption: "lan1 asks dcdns. dcdns has a forward zone for cloud.corp.example and sends the query to the inbound endpoint."
    send: [{path: [lan1, dcdns, rsa], label: "A …cloud.corp.example?"}]
    tables: {"a query for a cloud name": {set: [["dcdns", "forward to 10.20.2.10, 10.20.3.10"]]}}
  - caption: "rsa answers inbound queries with vpc-app's view: its private zones and its rules. Whichever is most specific for this exact name decides what happens next."
    tables: {"a query for a cloud name": {set: [["rsa", "?"]]}}
```

**Predict.** `cloud-show dns` lists every rule and zone `vpc-app` uses. For `api.cloud.corp.example` and for `status.cloud.corp.example`, which one wins at `rsa`, and what would the log on `rsa` and `tcpdump` on `dcdns` show for each?

**Task 2.** Make `api.cloud.corp.example` resolve again for `lan1` and `app1`: find what treats it differently from `status`, then change the cloud from `ctl`, in the OpenTofu code. The checks expect `10.20.1.10` on both.

**What the checks confirm.** `lan1` and `app1` each get `10.20.1.10` for `api.cloud.corp.example`.

## Part 3 — Ticket 3: the name doesn't exist in vpc-data

**Why.** NXDOMAIN is an answer: `rsb` looked somewhere and didn't find the name. Find out where it looked. The second symptom, an address for `portal.example.com` the team can't reach, is a clue to the same question.

**Where to look.**

```bash on:db1
dig api.cloud.corp.example
dig portal.example.com
```

```bash on:lan1
dig +short portal.example.com
```

```bash on:ctl
cloud-show dns
cloud-show vpc
```

On `api`, `dns.txt` lists the zones each VPC's resolver serves.

```show
title: "Where a VPC's resolver looks for a name"
text: "Simulated: the order in which rsb decides where a name's answer comes from, for any name db1 asks."
simplifies: "One VPC and its resolver; the API's objects are drawn as a table, not as moto's records."
stage:
  nodes:
    db1: {at: [60, 160], kind: host, label: "db1 10.30.1.10"}
    rsb: {at: [360, 160], kind: server, label: "rsb 10.30.0.2"}
    pub: {at: [660, 160], kind: cloud, label: "pubdns"}
  links: [db1-rsb, rsb-pub]
tables:
  "rsb's order for a name":
    columns: [step, "looks at"]
    rows:
      - ["1", "rules associated with vpc-data"]
      - ["2", "private zones associated with vpc-data (both DNS attributes on)"]
      - ["3", "public DNS"]
simulate:
  - caption: "db1 asks its VPC's resolver, rsb, at 10.30.0.2. rsb goes down the table and stops at the first step that matches the name."
    send: [{from: db1, to: rsb, label: "A name?"}]
  - caption: "A matching private zone answers alone, and a name missing from it is NXDOMAIN. With no rule and no zone, rsb asks the Internet's DNS."
    send: [{path: [db1, rsb, pub], label: "A name?"}]
```

**Predict.** For each of the two names `db1` asked, which step of the card's table answered?

**Task 3.** Make `api.cloud.corp.example` resolve for `db1`, and `portal.example.com` give `db1` the Internet's answer: find what `vpc-data` has and lacks, change it in the OpenTofu code on `ctl` and apply. The checks expect `10.20.1.10` and `203.0.113.80`.

**What the checks confirm.** `db1` gets `10.20.1.10` for `api.cloud.corp.example` and `203.0.113.80` for `portal.example.com`, and `tofu plan` on `ctl` shows no changes.

## Where each of these settings lives

| Setting | Where it lives | How you change it |
|---|---|---|
| routes in the cloud | `tgw-rt` on `hub` (from VPC attachments and BGP) and each subnet's route table | OpenTofu on `ctl`; BGP from the data center |
| routes in the data center | `onprem1`'s FRR configuration: static routes and BGP | the data center's network team, `vtysh` on `onprem1` |
| rules, their associations, endpoints | the cloud's API, from `/root/cloud/resolver.tf` and the other `.tf` files | OpenTofu on `ctl` |
| private zones and their VPCs | the cloud's API, from `/root/cloud/dns.tf` and the other `.tf` files | OpenTofu on `ctl` |
| the data center's forwarders and who may ask | `/etc/unbound/conf.d/` on `dcdns` | the data center's DNS team |

## Three clouds compared

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| see which rule or zone a name uses | Resolver rules and private hosted zones in the console or API | DNS forwarding ruleset and its virtual network links | forwarding zones and server policies |
| the data center asks the cloud | inbound endpoint | DNS Private Resolver inbound endpoint | inbound server policy |
| who sees a private zone | associated VPCs | linked virtual networks | authorized VPC networks |

## Summary

- A hybrid lookup crosses several servers and routers; write the path down first, then test each hop on its own.
- A timeout means that an answer never came back, so it sends you along the path to find where the trail stops.
- REFUSED means a server got the query and won't answer this client, and NXDOMAIN means a server answered that the name doesn't exist where it looked.
- Asking one server directly, capturing on its link and reading the resolvers' logs each test a single hop.
- A forwarding rule covers its domain and every subdomain, and the most specific rule wins.
- You worked three tickets from evidence and changed the cloud in its OpenTofu code, so that the code and the API still agree.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hop | one server or router on the path of a query or its answer | Concepts for this lab |
| Timeout | no answer came back, so no server had its say; it is not a response code | Concepts for this lab |
| SERVFAIL | the server was unable to process the query | Concepts for this lab |
| REFUSED | a server got the query and won't answer this client | Concepts for this lab |
| NXDOMAIN | a server answered that the name doesn't exist where it looked | Concepts for this lab |
| Forwarding rule | sends a domain and every subdomain to other servers | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-dns-troubleshooting
```

## Security lens

- **Narrow who may ask.** `dcdns` answers the cloud only from the outbound endpoint's two addresses, and the inbound endpoint's security group lets in only `dcdns`. Keep such lists as short as the paths you built.
- **Review DNS changes as you review route changes.** A rule, a zone association or a static route changes where names or answers go for a whole VPC or site, at once and for every client. Put them through the same review and the same tests after the change.
- **Keep the evidence.** Every ticket here was found from logs and captures: the resolvers' query logs, `tcpdump`, the code. In a real cloud, Resolver query logging keeps the same trail (`cloud-dns-primer`, Part 7).

## Further consideration

1. Billing noticed ticket 1 before any monitoring did. Which probe, run from where and asking which names, would have raised each of this week's tickets first?
2. After a change on either side, how would you test that every name in the table of who answers what still resolves from the cloud, the office and `vpc-data`?
3. Which of the three causes could a review of the change have caught, and which only a test after it?

## Reference

- [Route 53 Developer Guide, *Considerations when creating inbound and outbound endpoints*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-choose-vpc.html): the connection endpoints need, associating the zone with the inbound endpoint's VPC (Concepts)
- [Route 53 Developer Guide, *Using rules to control which queries are forwarded*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-vpc-to-network-using-rules.html): forwarding and system rules, subdomains (Concepts)
- [Route 53 Developer Guide, *Considerations when working with a private hosted zone*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-considerations.html): rule before zone of the same name, both VPC attributes (Concepts, Part 3)
- [Route 53 Developer Guide, *Resolver query logging*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs.html) (Security lens)
- [RFC 1035, *Domain Names – Implementation and Specification*, P. Mockapetris, November 1987](https://www.rfc-editor.org/rfc/rfc1035.html): §4.1.1 the response codes Name Error, Server failure and Refused (Introduction, Concepts)
- [Amazon VPC User Guide, *Understanding Amazon DNS*](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html): the VPC DNS attributes (Part 3)
- [Microsoft Learn, *Azure DNS Private Resolver endpoints and rulesets*](https://learn.microsoft.com/en-us/azure/dns/private-resolver-endpoints-rulesets) (comparison)
- [Cloud DNS, *DNS server policies*](https://docs.cloud.google.com/dns/docs/server-policies-overview) and [*Forwarding zones*](https://docs.cloud.google.com/dns/docs/zones/forwarding-zones) (comparison)
