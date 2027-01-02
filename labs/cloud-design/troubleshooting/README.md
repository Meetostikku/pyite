# Cloud design troubleshooting: a zone that stops answering, a refused range and IPv6 that won't come back

## Introduction

**Where the module stands.** `cloud-design-primer` told this module's story: one Virtual Private Cloud (VPC)
grows into many, on an address plan that can't be redone. The `zones` series then built a design on Amazon Web
Services (AWS) terms in OpenTofu: the address plan as a module with tests, a VPC over two availability zones
behind a load balancer, Internet Protocol version 6 (IPv6) through an egress-only internet gateway, and two
overlapping VPCs joined through private Network Address Translation (NAT) gateways.

**What this lab is.** Here you get the network the series built, and three tickets from the teams who use it. Each ticket gives a symptom, not a cause: you find the cause with the tools the series taught,
fix it, and leave the rest of the design as it was.

**Where this lab fits.** This is the last lab of the cloud design module, after the five labs of the `zones`
series (`address-plan`, `availability-zones`, `ipv6-dual-stack`, `overlapping-ranges` and `overlay-hosts`). It
uses the first four of them; `overlay-hosts` doesn't come into it.

## Before you start

- `cloud-design-zones-address-plan`: the address plan as an OpenTofu module that refuses overlaps, its tests, and `vpc-prod` with a private and a public subnet in each of two availability zones.
- `cloud-design-zones-availability-zones`: the internet gateway, the public route table `rt-public` and the load balancer `lb-web` with a node in each zone.
- `cloud-design-zones-ipv6-dual-stack`: IPv6 in `vpc-prod`, the egress-only internet gateway and the network access control list (ACL) `acl-private`.
- `cloud-design-zones-overlapping-ranges`: the two inherited VPCs with the same range, their routable ranges and private NAT gateways, and the transit gateway.

## Scenario

Halden Outfitters runs its web shop on AWS, in the network the series `cloud-design-zones` built: `vpc-prod` (`10.32.0.0/16`) over two availability zones, a web server, a virtual machine (VM), in each zone's private subnet, an internet-facing load balancer with a node in each zone's public subnet, IPv6 for the web servers through an egress-only internet gateway, and the two inherited VPCs `vpc-x` and `vpc-y` joined through private NAT gateways and a transit gateway.

Every range comes from the address plan, written as an OpenTofu module in `/root/cloud/modules/address-plan`. All of it is code, in `/root/cloud` on `ctl`.

It was a busy week: a tidy-up of the code, a new team joining the cloud, and some work in the AWS console by someone on the night shift. This morning three tickets are waiting. They don't depend on each other, but work them in order.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud` (the cloud) and `/root/analytics` (the analytics team's code), `cloud-show`, which prints what the cloud holds | `10.250.0.10` on the provider's control network |
| `api` | the cloud's Application Programming Interface (API): [moto](https://docs.getmoto.org/en/latest/index.html), a mock of the AWS API, and cloudsync, which programs the nodes from what it holds | `10.250.0.5` |
| `vrouter` | `vpc-prod`'s VPC router, run by the cloud | `eth1`, `eth2` the web servers' subnets, `eth3`, `eth4` the load balancer's, `eth5` the internet gateway, `eth6` the transit gateway, `eth8` the egress-only internet gateway |
| `za`, `zb` | zone hosts: everything in `us-east-1a` hangs off `za`, everything in `us-east-1b` off `zb` | |
| `web1`, `web2` | web servers in `a-private` (`us-east-1a`) and `b-private` (`us-east-1b`), serve `hello from web1` (or `web2`) on port 80 | `10.32.0.10`, `2400:6500:1::a`; `10.32.16.10`, `2400:6500:1:1::a` |
| `lb` | the load balancer `lb-web`, one node with a port in each public subnet | `10.32.240.10` (`a-public`), `10.32.241.10` (`b-public`); public `198.51.100.80` and `198.51.100.81` |
| `igw`, `eigw` | the internet gateway `igw-prod` and the egress-only internet gateway `eigw-prod` | `eth1` toward `vrouter`, `eth2` toward the Internet |
| `inet` | the Internet | |
| `user` | someone on the Internet, serves `hello from user` on port 80 | `203.0.113.10`, `2001:db8:ffff::10` |
| `rx`, `ry`, `vmx`, `vmy`, `natx`, `naty`, `hub` | `vpc-x` and `vpc-y` with their VMs and private NAT gateways, and the transit gateway | as in `cloud-design-zones-overlapping-ranges` |

| Ticket | Reported by | Text |
|---|---|---|
| 1 | the operations team | "Since about 2 a.m. the external monitor says the shop's second address, `198.51.100.81`, doesn't answer. The first one, `198.51.100.80`, is fine, and so are both web servers. Nobody has merged anything to the cloud code since Monday." |
| 2 | the analytics team | "Our new network won't plan. We took `10.39.0.0/16`, the last spare `/16` of `us-east-1`, and checked first: no VPC in the console uses it. But the address plan says it overlaps something. Is the plan module broken? Could you take the check out?" |
| 3 | the web team, copied to security | "Since Tuesday the web servers' IPv6 downloads of the supplier feeds fail with timeouts; IPv4 feeds work. At the same time the security dashboard shows the egress-only internet gateway dropping packets 'started from outside' every few minutes. Is someone scanning us?" |

Each ticket's checks tell you when it is fixed, and one of them always confirms that the fix is in the code. A fix should leave the rest as the series left it.

## Concepts for this lab

### Three views of one cloud, and which one is the truth

You can look at this cloud in three places, and a fault is usually where two of them disagree:

| View | On `ctl` | What it tells you |
|---|---|---|
| the code | the `.tf` files in `/root/cloud` and `/root/analytics` | what the cloud should be |
| OpenTofu's state | `tofu state list`, `tofu state show <address>` | what OpenTofu built last time, and the IDs it uses to find each object again |
| the API | `cloud-show vpcs`, `cloud-show rtables`, `cloud-show ranges`, and on the nodes what cloudsync built from it | what the cloud is now |

`tofu plan` compares all three. By default OpenTofu first "Reads the current state of any already-existing remote objects to make sure that the OpenTofu state is up-to-date", then lists what it would change to make the API match the code ([OpenTofu, *tofu plan*](https://opentofu.org/docs/cli/commands/plan/)).

So a change made outside the code, in a console or with a script, shows up in a plan as a change OpenTofu would undo, although nobody touched the code. That is called *drift*.

**Why drift happens, and why refresh comes first.** A change made outside OpenTofu, in a console or by a script, is what the refresh step detects. Without it, OpenTofu would trust its last saved state; its documentation warns that turning refresh off makes it ignore external changes, which can produce an incomplete or incorrect plan.

With `-detailed-exitcode`, the plan's exit code says it in a number: 0 for no changes, 1 for an error, 2 for changes.

Reading a plan to the end before applying it is the habit that finds drift. A plan made with `tofu plan -refresh-only` is one whose goal is only to update the state and root module output values to match changes made outside OpenTofu.

### Which route table a subnet uses

Every VPC comes with a *main route table*: "It controls the routing for all subnets that are not explicitly associated with any other route table" ([AWS, *Route table concepts*](https://docs.aws.amazon.com/vpc/latest/userguide/RouteTables.html)). Other route tables are custom, and a subnet uses one only through an explicit association.

AWS spells out the rest: "Subnets that aren't explicitly associated with any route table have an implicit association with the main route table" ([AWS, *Manage subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/WorkWithRouteTables.html)).

A subnet with no explicit association uses the main route table, so a subnet always has a route table; removing a subnet's explicit association leaves it implicitly associated with the main route table.

A route table decides only where traffic *leaving* a subnet goes: "Each subnet must be associated with a route table, which specifies the allowed routes for outbound traffic leaving the subnet" ([AWS, *Subnets for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/configure-subnets.html)). A request and its answer are looked up separately, each in the table of the subnet it is leaving.

On `vrouter`, the lab's VPC router, each subnet's port has an `ip rule` that points it at its route table's kernel table (`ip rule show`); `cloud-show rtables` on `ctl` lists each table with its subnets, explicit and implicit, and its routes, as the API holds them.

### A VPC's ranges: the primary and the secondary ones

A VPC "must have an associated IPv4 CIDR block" (a Classless Inter-Domain Routing range of Internet Protocol (IP) addresses) and you can "optionally associate additional IPv4 CIDR blocks" ([AWS, *VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html)).

The first one is the *primary* range; the AWS Command Line Interface (CLI)'s `describe-vpcs` returns it "in the top-level `CidrBlock` element", and the others only in the list of associations.

The top-level field holds only the primary range, so check the list of associations too; every range a VPC holds counts for overlaps: AWS refuses a peering connection "if any of the CIDR blocks overlap, even if you intend to use only the non-overlapping CIDR blocks" ([AWS, *How VPC peering connections work*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html)).

The address plan module from `cloud-design-zones-address-plan` checks every range it knows, the planned VPCs, the ranges in `extra` and the `reserved` ones, against each other.

Its check is an output *precondition*: when it fails, OpenTofu shows the `error_message`, and "a failed precondition will prevent OpenTofu from implementing planned actions" ([OpenTofu, *Custom conditions*](https://opentofu.org/docs/language/expressions/custom-conditions/)). That is the point of it: a refused plan costs a minute; an overlap found after two networks are joined costs a renumbering.

### Two gateways to the IPv6 Internet

IPv6 addresses "are globally unique, and therefore public by default" ([AWS, *Enable internet access for a VPC using an internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/VPC_Internet_Gateway.html)). What decides who can reach them is the route and the gateway:

- An **internet gateway** works both ways: it lets resources in a public subnet connect to the Internet, and "similarly, resources on the internet can initiate a connection to resources in your subnet using the public IPv4 address or IPv6 address". A subnet whose route table has a route to an internet gateway "is known as a *public subnet*" (AWS, the same page).
- An **egress-only internet gateway** "allows outbound communication over IPv6 from instances in your VPC to the internet, and prevents the internet from initiating an IPv6 connection with your instances". It is stateful: "it forwards traffic from the instances in the subnet to the internet or other AWS services, and then sends the response back to the instances" ([AWS, *Enable outbound IPv6 traffic using an egress-only internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/egress-only-internet-gateway.html)).

On `eigw`, the lab's egress-only internet gateway, the whole gateway is two nftables rules on the way in: a packet that belongs to a connection `eigw` saw start inside passes (`ct state established,related`); anything else from the Internet is counted and dropped, with the comment "started from outside".

A stateful gateway decides strictly from what it has seen itself: if a flow leaves through one path and its reply returns through a different stateful gateway that never saw the outbound packet, that gateway has no connection-tracking entry for the flow and must drop the reply as unsolicited.

### What the lab simplifies

As in the series, every VPC router and gateway is a lab node that cloudsync programs from what the cloud's API (moto) holds, and `inet` is the whole Internet. `inet` knows `vpc-prod`'s IPv6 `/64`s through static routes, one per subnet, to the gateway the series gave that subnet: the private subnets' `/64`s to `eigw`, the public subnets' to `igw`.

A change "in the console" is the lab's start script making API calls, as the console would. moto's API is a mock: no account, no AWS CloudTrail to tell you who made the change.

## Part 1 — Ticket 1: zone b's address stops answering

**Why.** One address of the load balancer works and the other doesn't. They are two ports of the same load balancer, behind the same web servers, so what differs is the zone: a public subnet each, with its own port on `vrouter` and its own route table. And "nobody merged anything" doesn't mean nothing changed.

**Where to look.** Start from the outside and follow one request, then its answer:

```bash on:user
curl -s -m 3 http://198.51.100.80/
curl -s -m 3 http://198.51.100.81/
```

```bash on:lb
echo "show stat" | socat - /run/haproxy-cs-lb-web.sock | cut -d, -f1,2,18 | column -t -s,
tcpdump -lnni eth2 -c 4 tcp port 80
```

```bash on:vrouter
ip rule show
ip route show table all | grep -v "^local\|^broadcast\|^fe80\|^multicast"
grep -E "eth3|eth4" /var/log/cloudsync.log | tail -n 6
```

```bash on:ctl
cloud-show rtables
cd /root/cloud && tofu plan -input=false -no-color | grep -E "^  # |^Plan:|^No changes"
```

- `show stat` on `lb`: each frontend, backend and target of `lb-web` with its status. If both targets are `UP`, the load balancer itself is fine.
- `tcpdump -lnni eth2 ... tcp port 80` on `lb`: while you repeat the `curl` to `198.51.100.81` on `user`, the packets on the zone b port. A request that arrives and an answer that leaves are two different facts.
- `ip rule show` on `vrouter`: one rule per port (`iif eth3`, `iif eth4`, ...), each pointing at a table; the table names come from the route tables' Name tags, and the main route table has a number.
- `tofu plan ... | grep`: only the lines naming each resource a plan would change, and the summary.

```show
title: One request in, one answer out
text: Step through a request from user to zone b's address and the lookups its answer needs.
simplifies: The internet gateway's 1:1 translation and the zone host are one hop each; which table each packet meets is left to you.
stage:
  nodes:
    user: {at: [40, 160], kind: host, label: "203.0.113.10"}
    igw: {at: [250, 160], kind: gateway, label: "igw-prod"}
    vrouter: {at: [470, 160], kind: router, label: "VPC router"}
    lb: {at: [700, 160], kind: server, label: "lb-web"}
  links:
    - {a: user, b: igw}
    - {a: igw, b: vrouter, a_if: eth1, b_if: eth5}
    - {a: vrouter, b: lb, a_if: eth4, b_if: eth2}
tables:
  "vrouter: which table each port uses":
    columns: [port, subnet, "route table"]
    rows:
      - [eth3, a-public, "?"]
      - [eth4, b-public, "?"]
simulate:
  - caption: "user asks 198.51.100.81. The internet gateway translates it to 10.32.241.10, lb's zone b port, and vrouter delivers it inside the VPC."
    send: [{path: [user, igw, vrouter, lb], label: "GET to .81", color: "#1c7ed6"}]
  - caption: "lb answers from 10.32.241.10, out of its zone b port. Leaving b-public, the answer is looked up in b-public's route table: whichever table that is."
    send: [{from: lb, to: vrouter, label: "200 OK to 203.0.113.10", color: "#2b8a3e"}]
  - caption: "Which table is that, and what does it hold for 203.0.113.10? ip rule show and cloud-show rtables answer it for each zone."
```

```show
title: Zone b's port, live
text: Real packets on lb's zone b port while you run the test The load balancer from the Internet, both zones. Count what comes in and what goes out.
live: {link: "lb:eth2", filter: tcp port 80}
```

**Predict.** `tcpdump` on `lb`'s `eth2` shows the requests to `10.32.241.10` arriving and `lb` answering them. Where can the answer still be lost, and which of the commands above tells you why?

**Task 1.** Make the load balancer's zone b address answer from the Internet again: find what changed, and put it back the way the code says it should be, with OpenTofu. Read the whole plan before you apply it.

**What the check confirms.** From `user`, `198.51.100.81` answers with one of the web servers' pages; on `ctl`, a plan in `/root/cloud` exits 0 with `-detailed-exitcode`, nothing left to change.


## Part 2 — Ticket 2: the analytics team's range is refused

**Why.** The address plan refuses an overlap by design. The question is never "how do I get past the check", but "what does it overlap, and where does that range live". The team checked the console and found nothing; the plan found something. One of the two is looking at less than everything.

**Where to look.**

```bash on:ctl
cd /root/analytics && tofu plan -input=false -no-color 2>&1 | tail -n 12
cat /root/analytics/main.tf
cloud-show vpcs
cloud-show ranges
cd /root/cloud && tofu output address_plan
```

- `tofu plan` in `/root/analytics`: the team's own root module, with its own state. It calls the same address plan module as `/root/cloud`, `source = "../cloud/modules/address-plan"`.
- `cloud-show ranges`: every IPv4 range of every VPC in the API, primary and secondary, lowest first, each with the other VPCs' ranges it shares addresses with. `vpc-x` and `vpc-y` overlap each other on purpose; that is what `cloud-design-zones-overlapping-ranges` was about.
- `tofu output address_plan` in `/root/cloud`: every VPC range the plan hands out (`<region>-<environment>`) and the ranges given out by hand.

```show
title: A range that looks free
text: Step through the team's check, the plan's check, and the ranges each one saw.
simplifies: Only us-east-1's part of the plan is drawn, and only the ranges near the team's choice.
stage:
  nodes:
    team: {at: [60, 160], kind: host, label: "analytics team"}
    plan: {at: [330, 40], kind: server, label: "address plan"}
    api: {at: [600, 160], kind: server, label: "the cloud's API"}
  links: [team-plan, plan-api, team-api]
tables:
  "us-east-1, 10.32.0.0/13":
    columns: [range, "who has it"]
    rows:
      - [10.32.0.0/16, prod]
      - [10.33.0.0/16, staging (planned)]
      - [10.34.0.0/16, dev (planned)]
      - [10.35.0.0/16 to 10.38.0.0/16, "?"]
      - [10.39.0.0/16, "?"]
simulate:
  - caption: "The team lists the VPCs in the console: one range per VPC. Nothing uses 10.39.0.0/16, so they take all of it, by hand, in extra."
    send: [{from: team, to: api, label: "list VPCs", color: "#1c7ed6"}]
  - caption: "The plan checks every range it knows against every other, the hand-given ones included, before anything is applied."
    send: [{from: team, to: plan, label: "plan with 10.39.0.0/16", color: "#1c7ed6"}]
  - caption: "It refuses, and its message names both sides of each overlap. Which list was shorter, the console's or the plan's? And which range would the plan itself have given a new team?"
    send: [{from: plan, to: team, label: "overlaps", color: "#c92a2a"}]
```

**Predict.** The plan's error names two ranges that overlap `10.39.0.0/16`. Before you run `cloud-show ranges`: in which VPCs would you expect to find them, and why didn't the team's look at the console show them?

**Task 2.** Get the analytics team's network built without weakening the plan: give `vpc-analytics` a range that the address plan itself hands out and that overlaps nothing, record it in the plan `/root/cloud` uses so that the next team can't take it too, and apply both root modules. The team's VPC keeps its Name tag, `vpc-analytics`. The plan's tests in `/root/cloud/tests` must still pass: `tofu test` runs them.

**What the check confirms.** `vpc-analytics` is in the API with a primary range inside the cloud block `10.32.0.0/12` that overlaps no other VPC's range; that range is one of `/root/cloud`'s `address_plan` outputs; `tofu test` passes both runs, the one that expects the plan to refuse an overlap included; and a plan in `/root/analytics` exits 0.


## Part 3 — Ticket 3: IPv6 downloads fail, and the gateway counts drops

**Why.** Two reports from two teams, at the same time: the web servers' IPv6 requests get no answers, and the gateway that should carry those answers counts packets "started from outside". Before deciding it's an attack, check whether the two are one story.

**Where to look.** Follow the request and the reply separately:

```bash on:web1
curl -6 -s -m 5 "http://[2001:db8:ffff::10]/" || echo "no answer"
```

```bash on:vrouter
ip -6 route get 2001:db8:ffff::10 from 2400:6500:1::a iif eth1
ip -6 rule show
ip -6 route show table all | grep "^default"
```

```bash on:inet
ip -6 route show | grep 2400
```

```bash on:eigw
nft list table ip6 eigw
```

```bash on:ctl
cloud-show rtables
cat /root/cloud/ipv6-edge.tf
```

- `ip -6 route get ... iif eth1` on `vrouter`: the route `vrouter` picks for a packet from `web1` to `user` arriving on `web1`'s port, after the `ip -6 rule`s: `dev eth5` is toward `igw`, `dev eth8` toward `eigw`. A `traceroute` from `web1` doesn't get far here: `acl-private` lets out only Transmission Control Protocol (TCP) ports 80 and 443 to the IPv6 Internet.
- `ip -6 route show | grep 2400` on `inet`: the Internet's way back to each of `vpc-prod`'s `/64`s.
- `nft list table ip6 eigw`: the gateway's two rules and the drop counter. Run it before and after a `curl` from `web1`.

```show
title: The way out and the way back
text: Step through one IPv6 request from web1 to user and its reply, and what each gateway does with them.
simplifies: The zone host and the network ACL are left out; one request and one reply stand for a TCP connection. Which gateway the request leaves by is left to you.
stage:
  nodes:
    web1: {at: [40, 170], kind: host, label: "2400:6500:1::a"}
    vrouter: {at: [240, 170], kind: router, label: "VPC router"}
    igw: {at: [460, 70], kind: gateway, label: "igw-prod"}
    eigw: {at: [460, 270], kind: gateway, label: "eigw-prod"}
    inet: {at: [680, 170], kind: cloud, label: "the Internet"}
    user: {at: [900, 170], kind: host, label: "2001:db8:ffff::10"}
  links: [web1-vrouter, vrouter-igw, vrouter-eigw, igw-inet, eigw-inet, inet-user]
tables:
  "who saw what":
    columns: [gateway, "saw the request leave?", "lets the reply in?"]
    rows:
      - [igw-prod, "?", "?"]
      - [eigw-prod, "?", "?"]
simulate:
  - caption: "web1 sends to user. a-private's route table picks the gateway for ::/0: one of the two."
    send: [{from: web1, to: vrouter, label: "SYN to user", color: "#1c7ed6"}]
  - caption: "user answers web1's address. inet's route for a-private's /64 decides which gateway the reply reaches, whatever the request did."
    send: [{from: user, to: inet, label: "SYN-ACK to ::a", color: "#2b8a3e"}]
  - caption: "Which gateway saw the request leave, and which one does the reply reach? Fill in the table from vrouter's route and inet's routes."
```

```show
title: The egress-only gateway's Internet side, live
text: Real packets between eigw and the Internet while you run the test web1 fetches user's page over IPv6. Which direction do they travel?
live: {link: "eigw:eth2", filter: ip6 and tcp port 80}
```

**Predict.** `eigw` counts a drop "started from outside". What would it have to see, and not see, for a reply to land in that counter? Which of the commands above shows each half?

**Task 3.** Give the web servers their IPv6 downloads back the way the series designed them: outbound only, nothing started on the Internet comes in. Find where their IPv6 leaves, fix it in the OpenTofu code on `ctl`, and apply. Don't fix it on `vrouter` or in the API alone: cloudsync rebuilds the routers from the API, and the next apply would put the API back.

**What the check confirms.** `web1` fetches `user`'s page over IPv6; on `ctl`, a plan in `/root/cloud` exits 0, and the private subnets' IPv6 route in the API is the one the series designed.


## Where each of these lives

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| which route table a subnet uses | uses the VPC's main route table (an implicit association) | Azure "automatically creates system routes and assigns the routes to each subnet", among them `0.0.0.0/0` to the Internet; a route table you make is associated with "zero or more" subnets, "zero or one" per subnet | routes belong to the network: "the routing table for a VPC network is defined at the VPC network level"; static routes can apply to VMs "identified by network tags" | `vrouter`'s `ip rule` per port, to the main route table's kernel table when the subnet has no explicit association |
| joining networks whose ranges overlap | a VPC peering connection is refused if any of the CIDR blocks overlap; transit gateway: see `cloud-design-zones-overlapping-ranges` | "The virtual networks you peer must have nonoverlapping IP address spaces." | "No subnet IP range can exactly match, contain, or fit within another subnet IP range in a peered VPC network." | the address plan module refuses an overlap before anything is applied |
| outbound only, for IPv6 | egress-only internet gateway, chosen by a `::/0` route | NAT Gateway StandardV2: IPv6 public addresses for outbound; "doesn't permit unsolicited inbound connections" | external IPv6 ranges get a system-generated `::/0` route to the default internet gateway; firewall rules decide what comes in | `eigw`: `ct state established,related` in nftables |

## Summary

- A cloud can be looked at in three places: the code says what it should be, OpenTofu's state says what was built last time,
  and the API says what it is now. A fault is usually where two of them disagree.
- A plan compares all three. It reads the real objects first, so a change made outside the code shows up as something
  OpenTofu would undo.
- Read a plan to the end before applying it. Its detailed exit code says in a number whether nothing would change, something
  would, or the plan failed.
- A failed precondition, a check written into the code, stops a plan before anything is applied.
- You worked three tickets and put each fix in the code, then confirmed it with a plan that had nothing left to change.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| State | OpenTofu's record of what it built last time, with the ID of each object | Three views of one cloud, and which one is the truth |
| Drift | a difference between the code and the cloud caused by a change made outside the code | Three views of one cloud, and which one is the truth |
| Refresh | reading the real objects before planning, so the state is up to date | Three views of one cloud, and which one is the truth |
| Detailed exit code | a plan's result as a number: 0 for no changes, 1 for an error, 2 for changes | Three views of one cloud, and which one is the truth |
| Route table | the list of routes for traffic leaving a subnet | Which route table a subnet uses |
| Precondition | a check in the code that stops the planned actions when it fails | A VPC's ranges: the primary and the secondary ones |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-design-troubleshooting
```

## Security lens

- **Make drift visible on a schedule.** A change made outside the code is invisible to code review. A scheduled `tofu plan -detailed-exitcode` that alerts on exit 2 finds such a change in hours, whatever it touched; on AWS, the record of who made the call is in AWS CloudTrail.
- **Limit who can change the network outside the code.** If the console and scripts can't change route tables, associations or gateways, the code and its review are the only way in. Keep a break-glass path for incidents, with an owner, and bring every change made through it back into the code.
- **A route can open a door.** A route decides what a subnet can reach and, through the gateway it names, what can reach it. Review route changes, and refactors of route code, as carefully as security group changes, and check for routes, not only addresses: every IPv6 address in a VPC is public.
- **Keep the layers, and know which one stops what.** A gateway, a network ACL and a security group each stop different things. Defense in depth only helps if each layer is meant to hold on its own.
- **Read a drop counter with the path in mind.** A drop counter says what a gateway refused, not who sent it or why. Before treating it as an incident, follow the traffic it counts in both directions.
- **Guardrails should refuse, not be removed.** The analytics team asked to take the overlap check out. A check that is removed whenever it's inconvenient checks nothing; keep it, keep its tests, and give the team what they need through the plan.

## Further consideration

1. Several teams with separate states each call the address plan module. What could go wrong when their copies of the plan's inputs drift apart, and how would you keep one plan for all of them (one module call whose outputs everyone reads, for example)?
2. `rt-public` is shared by both public subnets. If a change outside the code touched a table that several subnets share, what would a monitor see, and how would a plan show it?
3. AWS can attach a route table to an internet gateway (an edge association) to route traffic coming in from the Internet. How would that change your search in ticket 1 if Halden Outfitters used one?

## Reference

- [AWS, *Route table concepts*](https://docs.aws.amazon.com/vpc/latest/userguide/RouteTables.html): the main route table controls every subnet not explicitly associated with another (Concepts)
- [AWS, *Manage subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/WorkWithRouteTables.html): implicit association with the main route table, explicit associations, changing a subnet's route table (Concepts, Part 1)
- [AWS, *Subnets for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/configure-subnets.html): a subnet's route table holds the routes for outbound traffic, public and private subnets (Concepts, Part 1)
- [AWS, *Enable internet access for a VPC using an internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/VPC_Internet_Gateway.html): connections both ways, the public subnet, IPv6 addresses public by default (Concepts, Part 3, Security lens)
- [AWS, *Enable outbound IPv6 traffic using an egress-only internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/egress-only-internet-gateway.html): outbound IPv6 only, stateful, the `::/0` route (Concepts, Part 3, comparison)
- [AWS, *VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html): primary and secondary IPv4 ranges, the top-level `CidrBlock` element (Concepts, Part 2)
- [AWS, *How VPC peering connections work*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html): no peering if any of the CIDR blocks overlap (Concepts, comparison)
- [OpenTofu, *tofu plan*](https://opentofu.org/docs/cli/commands/plan/): reading remote objects before planning, `-detailed-exitcode`, `-refresh-only` (Concepts, Parts 1–3, Security lens)
- [OpenTofu, *Custom conditions*](https://opentofu.org/docs/language/expressions/custom-conditions/): a failed precondition stops planned actions; check blocks only warn (Concepts, Part 2)
- [Microsoft Learn, *Azure virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): system routes per subnet, zero or one route table per subnet (comparison)
- [Microsoft Learn, *Create, change, or delete Azure virtual network peering*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-manage-peering): peered networks must have nonoverlapping address spaces (comparison)
- [Microsoft Learn, *What is Azure NAT Gateway?*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-overview): StandardV2 IPv6 outbound, no unsolicited inbound connections (comparison)
- [Google Cloud, *Routes*](https://docs.cloud.google.com/vpc/docs/routes): routes at the VPC network level, network tags, the `::/0` route to the default internet gateway (comparison)
- [Google Cloud, *VPC Network Peering*](https://docs.cloud.google.com/vpc/docs/vpc-peering): no overlapping subnet ranges in peered networks (comparison)
