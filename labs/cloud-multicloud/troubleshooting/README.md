# Multicloud troubleshooting: a name, a route table and a security group

## Introduction

**What this lab practices.** When an application across two clouds and a data center "can't reach the
database", the report names a symptom, not a cause. The path between the two ends is run by two cloud
providers and by you, and no single console shows all of it. The skill this lab trains is the method from
`cloud-hybrid-troubleshooting`, stretched over one more cloud: follow the traffic one layer at a time, the
name, then the path both ways, then the filters, and stop at the first one that fails.

**Where it came from.** `cloud-multicloud-primer` tells the module's story: why two clouds are joined
gateway to gateway, and which defaults differ between Amazon Web Services (AWS) and Microsoft Azure. The
Domain Name System (DNS) ideas this lab leans on are older than the clouds, and Concepts traces them to
their standards.

**Where this lab fits.** This is the last lesson of `cloud-multicloud`, the Cloud area's last module. It
works on the network the `cloud-multicloud-net` series built (`cloud-multicloud-net-cloud-to-cloud`,
`cloud-multicloud-net-mtu-path`, `cloud-multicloud-net-as-code` and `cloud-multicloud-net-cloud-dns`),
after two teams have changed it, with three tickets to work in order.

## Before you start

- `cloud-multicloud-net-cloud-to-cloud`: the virtual private network (VPN) between the Amazon Web Services (AWS) side's transit gateway and Azure's VPN gateway, its two tunnels and Border Gateway Protocol (BGP), and the route and security group rules that BGP doesn't give you.
- `cloud-multicloud-net-mtu-path`: why large transfers across the tunnels hang, and the segment size clamp on `azgw`.
- `basics-dns`: how a resolver asks authoritative servers for a name, and what a forwarder is.
- `cloud-hybrid-troubleshooting`: the habit this lab builds on: check one layer at a time, and fix the cloud in the code.

## Scenario

Kestrel Water's network is as the series `cloud-multicloud-net` left it: a Virtual Private Cloud (VPC) `vpc-app` (`10.20.0.0/16`) on the AWS side, Azure's hub virtual network `vnet-hub` (`10.30.0.0/16`), and the data center, joined by two site-to-site VPNs on the AWS side's transit gateway.

Since then two teams have been busy. The data team built the meter database `db1` in a new subnet of `vpc-app`, `data` (`10.20.2.0/24`), with its own route table, `rt-data`, and its own security group, `db` (change CHG-2502, in the OpenTofu code in `/root/cloud` on `ctl`).

The analytics team moved its meter-analytics service to `azvm`, a virtual machine (VM) in Azure, which must reach the database by its name, `db.kestrel.internal`. Kestrel Water's internal names live in the zone `kestrel.internal` on `dns1`, the data center's Domain Name System (DNS) server, and Azure's side forwards queries for that zone there.

This morning three tickets are waiting. Work them in order: each one can hide the next.

**Built by hand.** The lab's cloud Application Programming Interface (API) doesn't run DNS for this lab, so its DNS is built by hand and labeled so. `dns1` runs NSD, an authoritative DNS server, for `kestrel.internal`. `azdns` runs Unbound and stands in for two Azure pieces: Azure's own DNS at `168.63.129.16`, which `azvm` asks, and an Azure DNS Private Resolver whose outbound endpoint, `10.30.2.4`, sends queries that match its forwarding ruleset to the rule's target servers.

The ruleset `rs-hub` is the file `/etc/unbound/ruleset-rs-hub.conf` on `azdns`, one `forward-zone` per rule, as Azure's portal would list them. As in the series, `azgw` plays `vnet-hub`'s routing and its VPN gateway.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, `vpn-config` | `10.250.0.10` (control network) | |
| `api` | the AWS side's API: moto, a mock of AWS that stores what the code creates, and cloudsync, which builds the network from it | `10.250.0.5` | |
| `vrouter` | `vpc-app`'s router | `.1` of each subnet; `10.255.1.0` to the transit gateway | |
| `app1` | a VM in subnet `app`, serves "hello from app1" on port 80 | `10.20.1.10` | |
| `db1` | the meter database in subnet `data`, Transmission Control Protocol (TCP) port 5432 | `10.20.2.20` | |
| `hub` | transit gateway `tgw`, route table `tgw-rt` (a virtual routing and forwarding (VRF) table on `hub`) | VPN endpoints on `203.0.113.0/24` | 64512 |
| `inet` | the Internet between the three sites | | |
| `onprem1` | the data center's VPN router | `198.51.100.10`; local area network (LAN) `192.168.10.1`; DNS subnet `192.168.20.1` | 65010 |
| `lan1` | a server on the data center LAN, where the monitoring runs | `192.168.10.10` | |
| `dns1` | the data center's DNS server, zone `kestrel.internal` (NSD) | `192.168.20.53` | |
| `azgw` | `vnet-hub`'s routing and its VPN gateway (by hand) | `192.0.2.10`; `10.30.1.1`, `10.30.2.1`; tunnels `169.254.21.2`, `169.254.22.2` | 65515 |
| `azvm` | the meter-analytics VM in subnet `workload` | `10.30.1.10`; DNS server `168.63.129.16` | |
| `azdns` | Azure's DNS and the private resolver's outbound endpoint (by hand, Unbound) | `168.63.129.16`; `10.30.2.4` in subnet `dns-outbound` | |

| Ticket | Reported by | Text |
|---|---|---|
| 1 | the analytics team | "The meter-analytics service on `azvm` won't start: it stops with `could not translate host name "db.kestrel.internal"`. The network to AWS is fine: `app1`'s page at `10.20.1.10` opens from `azvm`. The DNS team says the name has been in the zone since Friday." |
| 2 | data center operations | "`db1` (`10.20.2.20`) has never turned green in our monitoring: `lan1`'s pings get no reply. `app1`, in the same VPC, answers `lan1` fine. The data team says `db1`'s security group lets the data center in." |
| 3 | the analytics team | "To get around the name we tried the address `10.20.2.20` directly: the connection to port 5432 times out." |

Each ticket's check tells you when it is fixed. A fix should leave the rest as it was: both VPNs up, `app1` reachable from Azure and the data center, and the cloud's code in step with what the API holds.

## Concepts for this lab

### Follow the traffic, both ways, one hop at a time

An application that "can't reach the database" has three things to get right, in this order: the **name** (does it get the right address?), the **path** (does every router on the way, and on the way back, have a route?) and the **filters** (does every security rule on the way let the connection through?). Each depends on the one before, so check them in that order and stop at the first that fails.

| Question | How to answer it | In this lab |
|---|---|---|
| Does the name resolve, and to what? | ask the resolver the client uses, then each server after it, yourself | `dig` on `azvm`; `dig @<server>` on `azdns`; the logs on `azdns` and `dns1` |
| Does a packet reach the destination? | capture on the destination's port | `tcpdump -ni <port>` on the router in front of it |
| Does the reply get back? | capture where the reply should pass; ask each router how it would route the reply | `ip route get` on the routers; `cloud-show rt`, `cloud-show subnets` on `ctl` |
| Does each filter let it through? | read the rules against the exact source address, protocol and port | `cloud-show sg`, `cloud-show allows` on `ctl` |

Two habits save time. Test each hop on its own, from the hop before it, rather than only end to end: an end-to-end test tells you something is wrong, a hop-by-hop test tells you where. And always check the way back: a request that arrives but whose reply is lost looks exactly like a request that never arrived, from the client's side.

### Conditional forwarding

A resolver that receives a query for a name it isn't authoritative for usually finds the answer itself, starting from the root servers. A **conditional forwarder** changes that for chosen domains: queries for that domain and every name under it go to named servers instead, and their answer comes back to the client through the resolver.

The idea is older than the clouds. The DNS terminology document, Request for Comments (RFC) 9499, quotes RFC 2308's description of a forwarder: "a nameserver used to resolve queries instead of directly using the authoritative nameserver chain", which "typically either has better access to the internet, or maintains a bigger cache" ([RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6)). A conditional forwarder applies the same idea to chosen domains, and here the reason is different: a private zone isn't reachable from the root servers at all, so a resolver has to be told which server holds it.

Azure DNS Private Resolver builds this from three pieces (Microsoft Learn, *What is Azure DNS Private Resolver?*):

- an **outbound endpoint**, in a dedicated subnet of the virtual network that can be delegated only to `Microsoft.Network/dnsResolvers`, at least a /28 and at most a /24. Queries forwarded by the resolver leave Azure from there.
- a **DNS forwarding ruleset**, a group of up to 1,000 rules, each with a domain name and one or more target DNS servers, each with an address, a port and a protocol. A ruleset is attached to an outbound endpoint and linked to virtual networks.
- **virtual network links**: for a VM in a linked virtual network that uses Azure-provided DNS, Azure checks its private DNS zones first, then the linked ruleset's rules. "If a suffix match is found, the query is forwarded to the specified address"; with several matches the longest suffix wins; with none, Azure DNS answers.

The VM changes nothing: it keeps asking Azure's DNS. Azure provides DNS, with other basic services such as the Dynamic Host Configuration Protocol (DHCP), through Microsoft's virtual addresses `168.63.129.16` and `169.254.169.254`; a VM's DNS server is `168.63.129.16` (Microsoft Learn, *Azure network security groups overview*). In this lab `azdns` answers at that address and sends forwarded queries from `10.30.2.4`.

So a forwarded query crosses the network twice, and both hops need a path, a route back and filters that let them through: from the VM to Azure's DNS, and from the outbound endpoint to the target server, here across the tunnels to AWS, through the transit gateway, and across the data center's VPN to `dns1`.

Answers that fail somewhere along the way come back to the client as a failure, not as a reason: a resolver whose forwarder doesn't answer returns `SERVFAIL` or nothing at all, and the application says it couldn't translate the name.

Why does DNS say so little? The response code is a 4-bit field from the 1987 specification, RFC 1035, and code 2, "Server failure", means only that the server couldn't process the query "due to a problem with the name server" ([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)). RFC 8914 (W. Kumari, E. Hunt, R. Arends, W. Hardaker, D. Lawrence, October 2020) calls DNS's error signals "very limited", and says that applications and resolvers often have to "guess" at the cause. It adds Extended DNS Errors, an option that carries a reason next to the code ([RFC 8914 §1](https://www.rfc-editor.org/rfc/rfc8914.html#section-1)).

A server has to support it before you see one, so the method stays the same: ask each server yourself and read its log.

`dig` is the tool to ask each server yourself. `dig @<server> <name>` asks one server directly; `+short` prints only the answer; `-b <address>` sends from a chosen local address, as a resolver's outbound endpoint does. The `status:` in the header says how it went: `NOERROR` with an answer, `NXDOMAIN` for a name that doesn't exist, `SERVFAIL` when the server couldn't find out. In the `flags:` line, `aa` marks an answer from the authoritative server itself.

### Which route table a subnet uses

In a VPC, every subnet's traffic leaving the subnet is routed by exactly one route table. A **custom route table** is one you create and associate with subnets; the **main route table** comes with the VPC and "controls the routing for all subnets that are not explicitly associated with any other route table" (AWS, *Route table concepts*). Every table has the **local route** for the VPC's own range, so subnets of one VPC always reach each other.

On the AWS side here, `vrouter` plays the VPC's router. Its node agent puts each route table into its own Linux routing table and picks the table by the subnet a packet comes from, so `ip route get <destination> from <source> iif <port>` on `vrouter` shows the decision for a packet arriving on a subnet's port. On `ctl`, `cloud-show rt` lists each route table with its routes and its explicit subnet associations, and marks the VPC's main one; `cloud-show subnets` shows, as a console's subnet page does, the route table each subnet uses.

### Security groups: allow rules, kept state

A security group is a set of **allow** rules: for inbound traffic, a protocol, a port range and a source; there are no deny rules, and anything no rule allows is dropped, without a reply.

Security groups are **stateful**: "Responses to allowed inbound traffic are allowed to leave the instance, regardless of the outbound rules", and responses to traffic the instance sends come back in regardless of the inbound rules (AWS, *Control traffic to your AWS resources using security groups*). Each rule is matched on its own, so a group can admit ping from a range and refuse TCP from it, or the other way round.

**What keeping state buys, and costs.** Without it, you would need a second rule for every reply. With it, the group tracks each connection and lets the answer through. The memory has two side effects AWS documents. Each instance can track only so many connections, and packets are dropped past that number. And changing a rule doesn't immediately interrupt connections that are already tracked, so a change can look as if it had no effect on a connection that is already open (AWS, *Security group connection tracking*).

A dropped packet and a refused connection look different from the client: a host that has nothing on a port answers a TCP synchronize segment (SYN) with a reset, at once (`Connection refused`); a filter that drops the SYN leaves the client waiting until it gives up (`timed out`). So "times out" points at a filter or a lost reply, "refused" at the destination itself. On `ctl`, `cloud-show sg` prints every rule with its source; `cloud-show allows <group> <protocol> <port> <source address>` answers for one connection, and names the rule that admits it.

## Part 1 — Ticket 1: a name that doesn't resolve

**Why.** The analytics service gives up before it sends a single packet to the database: it never gets an address. The address itself would work at least as far as `app1`, so the path between the clouds is up. Somewhere between `azvm` and the zone on `dns1` a question goes unanswered.

**Where to look.** Ask the same question at every hop, starting from the client, and then from the hop before each server:

```bash on:azvm
cat /etc/resolv.conf
dig db.kestrel.internal
```

```bash on:azdns
tail -n 20 /var/log/unbound.log
cat /etc/unbound/unbound.conf /etc/unbound/ruleset-rs-hub.conf
dig -b 10.30.2.4 @192.168.20.53 db.kestrel.internal
```

```bash on:dns1
cat /etc/nsd/kestrel.internal.zone
tail -n 20 /var/log/nsd.log
```

- `tail /var/log/unbound.log` on `azdns`: Unbound logs every query it gets (`info: <client> <name> <type> IN`), every reply it sends, and why a query failed (`SERVFAIL <name>` with the reason).
- `dig -b 10.30.2.4 @192.168.20.53 ...` asks `dns1` directly from the outbound endpoint's address, the way a forwarded query leaves `azdns`: across both VPNs, and back.

```show
title: One name, two hops
text: Step through a query from the analytics VM to the zone that holds the name, and the answer back.
simplifies: The tunnels, the transit gateway and the data center's router are one path; which hop fails here is left to you.
stage:
  nodes:
    azvm: {at: [60, 80], kind: host, label: "10.30.1.10"}
    azdns: {at: [240, 80], kind: server, label: "Azure DNS · resolver"}
    azgw: {at: [240, 240], kind: router, label: "vnet-hub"}
    hub: {at: [440, 240], kind: router, label: "tgw-rt"}
    onprem1: {at: [620, 240], kind: router, label: "data center"}
    dns1: {at: [620, 80], kind: server, label: "kestrel.internal"}
  links: [azvm-azdns, azdns-azgw, azgw-hub, hub-onprem1, onprem1-dns1]
tables:
  "ask each hop yourself":
    columns: [ask, from, "answer?"]
    rows:
      - ["168.63.129.16", azvm, "?"]
      - ["192.168.20.53", "azdns, from 10.30.2.4", "?"]
      - ["the ruleset's target", "azdns, from 10.30.2.4", "?"]
simulate:
  - caption: "azvm asks Azure's DNS, 168.63.129.16, for db.kestrel.internal: the VM doesn't know or care where the zone is."
    send: [{from: azvm, to: azdns, label: "A? db.kestrel.internal", color: "#1c7ed6", pdu: {proto: DNS query, Dst port: "53", QNAME: db.kestrel.internal}}]
  - caption: "No private zone of vnet-hub holds the name, so Azure checks the linked ruleset: a rule whose domain is a suffix of the name sends it on, from the outbound endpoint, to the rule's target."
  - caption: "The forwarded query crosses the tunnels, the transit gateway and the data center's VPN. The server that holds the zone answers with the address; that answer must find its way back too."
    send: [{from: azdns, to: azgw, label: "A? db", color: "#1c7ed6"}, {from: azgw, to: hub, label: "A? db", color: "#1c7ed6", at: 0.15}, {from: hub, to: onprem1, label: "A? db", color: "#1c7ed6", at: 0.3}, {from: onprem1, to: dns1, label: "A? db", color: "#1c7ed6", at: 0.45}, {from: dns1, to: onprem1, label: "db A 10.20.2.20", color: "#2f9e44", at: 0.6}, {from: onprem1, to: hub, label: "answer", color: "#2f9e44", at: 0.7}, {from: hub, to: azgw, label: "answer", color: "#2f9e44", at: 0.8}, {from: azgw, to: azdns, label: "answer", color: "#2f9e44", at: 0.9}]
  - caption: "Only then does azdns answer azvm. Ask each server in the table the same question: the first that doesn't answer is where to look."
```

Then watch the real queries on the link between `vnet-hub`'s routing and `azdns`: the question from `azvm`, and anything `azdns` sends on its behalf.

```show
title: The queries azdns gets and sends
text: Live, before Task 1. Run the test "azvm resolves db.kestrel.internal" while the card is active. Each dot is one DNS packet on azdns's link; note each one's source and destination, and whether an answer comes back for every question.
live:
  link: azdns:eth1
  filter: DNS
  label: DNS
  color: "#1c7ed6"
```

**Predict.** `dig` on `azvm` waits, then gives up, or says `SERVFAIL`. If `dig -b 10.30.2.4 @192.168.20.53` on `azdns` gets the address back, which hops have you ruled out, and which are left?

**Task 1.** Make `db.kestrel.internal` resolve from `azvm`: find the first hop on the query's way that doesn't do what the design says, and fix it there. Unbound reads its configuration only when it starts: after a change, stop it (`pkill unbound`) and start it again with `unbound -c /etc/unbound/unbound.conf`.

**What the check confirms.** On `azvm`, `dig +short db.kestrel.internal` answers `10.20.2.20`.

### What happened

The method, hop by hop: `dig` on `azvm` showed the failure but not where it was. Asking the server that holds the zone directly, from the outbound endpoint's address, tested the zone, both VPNs and the way back in one step, and split the path in two: whatever that test showed, it told you which half to keep looking in.

Each resolver's log and configuration, read against the design, then took the remaining hops one at a time, until one of them did not do what the design says.

After your fix, the same three tests line up: `dig` on `azvm` gets `10.20.2.20`, the forwarded answer carries `dns1`'s `aa` flag, and the log on `azdns` shows each query from `10.30.1.10` with its reply. The analytics service can start, and its first connection goes to `10.20.2.20`: try it, and keep its result for the next tickets.

## Part 2 — Ticket 2: the database the monitoring never reaches

**Why.** `lan1` reaches `app1` and not `db1`, two VMs in one VPC, behind one router and one transit gateway attachment. Whatever differs between them is where to look: their subnets, those subnets' route tables, and their security groups. And a ping that gets no reply has two halves: the echo request on its way in, and the echo reply on its way back.

**Where to look.** Find out how far the echo request gets, then follow the reply:

```bash on:lan1
ping -c 3 10.20.2.20
```

```bash on:vrouter
tcpdump -ni eth4 -c 6 icmp
ip route get 192.168.10.10 from 10.20.2.20 iif eth4
ip route get 192.168.10.10 from 10.20.1.10 iif eth1
```

```bash on:ctl
cloud-show subnets
cloud-show rt
cloud-show sg
cd /root/cloud && ls *.tf && tofu state list
```

- `tcpdump -ni eth4 -c 6 icmp` on `vrouter`: the Internet Control Message Protocol (ICMP) packets on `db1`'s port, both directions, six at most. An `echo request` going to `10.20.2.20` and an `echo reply` coming from it mean `db1` got the ping and answered.
- `ip route get <destination> from <source> iif <port>`: how `vrouter` would route a packet from that source arriving on that port, the reply's first decision. Compare the answer for `db1`'s reply with the one for `app1`'s.

```show
title: A ping has two halves
text: Step through lan1's ping to db1, the request in and the reply back.
simplifies: The data center's VPN and the transit gateway are one hop each; which half fails here is left to you.
stage:
  nodes:
    lan1: {at: [60, 140], kind: host, label: "192.168.10.10"}
    onprem1: {at: [210, 140], kind: router, label: "AS 65010"}
    hub: {at: [360, 140], kind: router, label: "tgw-rt"}
    vrouter: {at: [510, 140], kind: router, label: "vpc-app"}
    app1: {at: [660, 50], kind: host, label: "app · 10.20.1.10"}
    db1: {at: [660, 230], kind: host, label: "data · 10.20.2.20"}
  links: [lan1-onprem1, onprem1-hub, hub-vrouter, vrouter-app1, vrouter-db1]
tables:
  "the round trip":
    columns: [half, decided by, "works?"]
    rows:
      - ["request, lan1 to db1", "tgw-rt, then the VPC's local route", "?"]
      - ["db1's security group, inbound", "the db group's rules", "?"]
      - ["reply, db1 to lan1", "the route table of db1's subnet", "?"]
simulate:
  - caption: "The echo request crosses the data center's VPN to the transit gateway, which sends anything in 10.20.0.0/16 to vpc-app's attachment."
    send: [{from: lan1, to: onprem1, label: "echo request", color: "#1c7ed6"}, {from: onprem1, to: hub, label: "echo request", color: "#1c7ed6", at: 0.4}]
  - caption: "Inside the VPC, the local route takes it to db1's subnet, and db1's security group decides whether it gets in."
    send: [{from: hub, to: vrouter, label: "echo request", color: "#1c7ed6"}, {from: vrouter, to: db1, label: "echo request", color: "#1c7ed6", at: 0.4}]
  - caption: "db1 answers. The reply leaves db1's subnet, so the route table that subnet uses decides where it goes: a route to the transit gateway for 192.168.0.0/16, or nothing."
    send: [{from: db1, to: vrouter, label: "echo reply", color: "#2f9e44"}]
  - caption: "app1's replies take the same way from a different subnet. Compare the two at each decision, and check which object is really in effect for each packet."
```

**Predict.** Before you run `tcpdump` on `vrouter`'s `eth4`: what would you see there if the request were lost on the way in, and what if only the reply were lost? Which rows of the card's table would each result check off?

**Task 2.** Make `db1` answer the data center: find where the ping is lost and why, fix it in the OpenTofu code on `ctl` as the data team's design intends, and apply. Don't work around the code in the API: the next `tofu apply` would undo it.

**What the check confirms.** On `lan1`, `ping 10.20.2.20` gets replies; on `ctl`, `tofu plan -detailed-exitcode` exits 0, and what the API holds for subnet `data` matches the data team's design.

### What happened

The method, hop by hop: `tcpdump` on `db1`'s port split the round trip in two. What it showed about the request cleared, or blamed, the transit gateway's route, the VPC's local route and the security group's ping rule in one capture. `ip route get` on `vrouter`, with `app1` as the working example beside `db1`, then showed each routing decision for both directions, and the objects on `ctl` (`cloud-show subnets`, `cloud-show rt`, `cloud-show sg`, the code) explained each one.

With the code fixed and applied, `ip route get 192.168.10.10 from 10.20.2.20 iif eth4` on `vrouter` leaves by `eth2`, the transit gateway attachment, and `traceroute -n 192.168.10.10` on `db1` crosses `hub` to `onprem1`. Azure's way back from `db1` works now too: a ping from `azvm` to `10.20.2.20` gets replies, and that matters for the last ticket.

## Part 3 — Ticket 3: a connection that times out

**Why.** With the name resolved and both ways routed, `azvm` can ping `db1`. Its connection to port 5432 still waits and gives up. "Times out", not "refused": something drops the SYN, or the SYN-ACK, rather than `db1` turning the connection down. Ping and a TCP connection to the same host can meet different decisions on the way: check which object is in effect for this packet, at each hop, in each direction.

**Where to look.**

```bash on:azvm
ping -c 2 10.20.2.20
timeout 6 socat -u TCP:db.kestrel.internal:5432,connect-timeout=4 -
```

```bash on:vrouter
tcpdump -ni eth4 -c 4 tcp port 5432
```

```bash on:ctl
cloud-show sg
cloud-show allows db tcp 5432 10.30.1.10
cloud-show allows db icmp - 10.30.1.10
```

- `socat -u TCP:<host>:5432,connect-timeout=4 -` opens a TCP connection and prints what the server sends; the stand-in database greets every connection with one line.
- `tcpdump -ni eth4 tcp port 5432` on `vrouter`: whether any SYN to port 5432 leaves `vrouter` toward `db1`. `vrouter` applies `db1`'s security group before the packet reaches that port.
- `cloud-show allows <group> <protocol> <port> <source>`: whether one of the group's inbound rules admits that connection, and which one.

```show
title: One host, two answers
text: Step through a ping and a TCP connection from azvm to db1, and what the database's security group does with each.
simplifies: The tunnels and the transit gateway are one hop; the security group is drawn at the VPC router, where this lab applies it; which rule decides is left to you.
stage:
  nodes:
    azvm: {at: [60, 140], kind: host, label: "10.30.1.10"}
    azgw: {at: [220, 140], kind: router, label: "vnet-hub"}
    hub: {at: [380, 140], kind: router, label: "tgw-rt"}
    vrouter: {at: [540, 140], kind: router, label: "security group db"}
    db1: {at: [690, 140], kind: server, label: "10.20.2.20:5432"}
  links: [azvm-azgw, azgw-hub, hub-vrouter, vrouter-db1]
tables:
  "inbound to db1, source 10.30.1.10":
    columns: [traffic, "a rule admits it?", "what azvm sees"]
    rows:
      - [ICMP echo, "?", "?"]
      - [TCP 5432, "?", "?"]
simulate:
  - caption: "A ping from azvm crosses the tunnels and the transit gateway to vpc-app. The security group reads its inbound rules: protocol ICMP, source 10.30.1.10."
    send: [{from: azvm, to: azgw, label: "echo request", color: "#1c7ed6"}, {from: azgw, to: hub, label: "echo request", color: "#1c7ed6", at: 0.25}, {from: hub, to: vrouter, label: "echo request", color: "#1c7ed6", at: 0.5}, {from: vrouter, to: db1, label: "echo request", color: "#1c7ed6", at: 0.75}]
  - caption: "A SYN to port 5432 takes the same path and meets the same group, matched against other rules: protocol TCP, port 5432, the same source."
    send: [{from: azvm, to: azgw, label: "SYN to 5432", color: "#1c7ed6", pdu: {proto: TCP SYN, Src: "10.30.1.10", Dst port: "5432"}}, {from: azgw, to: hub, label: "SYN to 5432", color: "#1c7ed6", at: 0.3}, {from: hub, to: vrouter, label: "SYN to 5432", color: "#1c7ed6", at: 0.6}]
  - caption: "No reset comes back from a security group: a packet no rule allows is dropped, and the client retries until it gives up. A reply to an allowed packet always gets out, as the group keeps state."
```

**Predict.** The ping from `azvm` gets replies and the connection to port 5432 times out. Which rows of the card's table does that answer, and what will you capture next to find where the SYN stops?

**Task 3.** Let the meter-analytics service on `azvm` connect to the database: find where the connection stops and why, fix it in the OpenTofu code on `ctl` without opening the database to more than the service needs, and apply.

**What the check confirms.** On `azvm`, a connection to `db.kestrel.internal` port 5432 gets the database's greeting; on `ctl`, `tofu plan -detailed-exitcode` exits 0, and `cloud-show allows db tcp 5432 10.30.1.10` says `allowed`.

### What happened

The method, hop by hop: the working ping set the routes in both directions aside. `tcpdump` on `db1`'s port then said whether the SYN got as far as `db1` at all, and `cloud-show allows`, asked for the exact protocol, port and source of this connection, said whether anything in the API admits it, and why.

After your fix, `cloud-show allows db tcp 5432 10.30.1.10` says `allowed`, the SYN reaches `db1`, the SYN-ACK goes back by the route fixed in ticket 2, and the greeting arrives. A working ping proves the path, never the port. All three tickets now meet in one connection: the name from ticket 1, the way back from ticket 2 and the rule from ticket 3.

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| the DNS a VM asks by default | the VPC's resolver, Route 53 Resolver, at the VPC's base + 2 | Azure-provided DNS at `168.63.129.16`, a virtual public Internet Protocol (IP) address that "facilitates communication channels to Azure platform resources"; by default its DNS traffic "isn't subject to the configured network security groups" | the metadata server, `169.254.169.254`, for Compute Engine internal DNS | `azdns`, a container with `168.63.129.16` on its loopback, reached through `azgw`: it is a hop you can capture on, and nothing exempts it from routing |
| private names in the cloud | Route 53 private hosted zones associated with VPCs | Azure Private DNS zones; a linked virtual network "can resolve all DNS records published in the private zone" | Cloud DNS private zones, visible to the networks you authorize | none: every `kestrel.internal` name lives on `dns1` in the data center (Further consideration 3) |
| a managed resolver that forwards | Route 53 Resolver endpoints and rules | DNS Private Resolver: outbound endpoint, rulesets, links | Cloud DNS forwarding zones and server policies | one Unbound on `azdns` plays both Azure's DNS and the outbound endpoint; the ruleset is a file, not an API object |
| forwarding a private domain to another network's DNS server | a Route 53 Resolver forwarding rule for the domain (it covers every subdomain), naming an outbound endpoint and the target addresses, associated with VPCs | a DNS forwarding rule in a ruleset attached to an outbound endpoint and linked to virtual networks; longest matching suffix wins | a Cloud DNS forwarding zone, visible to the VPC networks you authorize; queries to targets on premises come from `35.199.192.0/19`, which the other network must route back | `forward-zone` per rule in `/etc/unbound/ruleset-rs-hub.conf` on `azdns`; outbound address `10.30.2.4` |
| which routes a subnet's traffic uses | the route table explicitly associated with the subnet, else the VPC's main route table | the route table associated with the subnet (zero or one), combined with the system routes every subnet has | one routing table per VPC network, not per subnet; a static route can be limited to VMs with given network tags | `rt-app`, `rt-data` and the main table, each a Linux table on `vrouter`; `cloud-show subnets` on `ctl` |
| filtering traffic to a VM | security groups, associated with a VM's network interface: allow rules only, stateful | network security groups: allow and deny rules by priority (100 to 4096, lowest first), stateful; default rules include `AllowVNetInBound` and `DenyAllInbound` | VPC firewall rules: allow and deny by priority (0 to 65,535, lowest number first), stateful; implied deny ingress, allow egress | the `db` group in the code on `ctl`; cloudsync applies it on `vrouter`, in front of `db1`'s port, so `tcpdump` on that port shows only what the group let through |
| seeing what was dropped | VPC Flow Logs capture the IP traffic going to and from network interfaces | virtual network flow logs in Network Watcher | VPC Flow Logs, sampled packets, turned on for a subnet | `tcpdump` on any router port, and `cloud-show allows` on `ctl`: you can watch the provider's own routers, which no real cloud lets you do |

## Summary

- An application that reaches a server needs a name that resolves, a path in both directions and filters that let it through. Each depends on the one before, so you check them in that order.
- Testing each hop from the hop before it tells you where something is wrong; an end-to-end test tells you only that something is.
- A conditional forwarder sends the queries for chosen domains to named servers and passes their answers back, so a forwarded query crosses the network twice.
- DNS response codes say little about a cause. Asking each server yourself and reading its log says more.
- A security group holds allow rules only and keeps state, so the reply to an allowed connection needs no rule of its own.
- You closed three tickets with this method, and ended with cloud code whose plan shows no changes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Conditional forwarder | sends queries for chosen domains to named servers instead of starting from the root servers | Conditional forwarding |
| Outbound endpoint | where queries forwarded by Azure's resolver leave from, in a dedicated subnet | Conditional forwarding |
| SERVFAIL | the response code for a server that couldn't find out the answer | Conditional forwarding |
| NXDOMAIN | the response code for a name that doesn't exist | Conditional forwarding |
| Authoritative answer | an answer from the server that holds the zone, marked by a flag in the reply | Conditional forwarding |
| Extended DNS Errors | an option that carries a reason next to the response code | Conditional forwarding |
| Stateful | tracks each connection, so responses to allowed traffic pass regardless of the other direction's rules | Security groups: allow rules, kept state |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-multicloud-troubleshooting
```

## Security lens

- **Keep a database's rules as narrow as its clients.** A hurried fix under pressure often reaches for a wide range, or `0.0.0.0/0`; a rule should admit the clients that need the database and no more. `cloud-show sg` on `ctl` lists every source; review any range wider than the clients it is meant for.
- **A DNS forwarder is a path into your names.** Whoever controls a ruleset's target answers every query for that domain. Keep forwarding rules in code with review, test each rule when it is made, and watch the resolver's log for `SERVFAIL` and for answers from addresses you don't expect (`grep -E "SERVFAIL|reply" /var/log/unbound.log` on `azdns`).
- **Alarm on what monitoring never saw.** `db1` was never green and nobody noticed until a ticket: add a check for each new host when it is built, and alarm on hosts that have never answered as well as on those that stop.
- **Let the plan find drift.** A nightly `tofu plan -detailed-exitcode` on `ctl` (exit code 2 means a difference) shows any change made around the code, in a route table or a security group, before it becomes the next incident.

## Further consideration

1. Ticket 1 blocked every name in `kestrel.internal` for Azure, not only the database. How would you test a forwarding rule when it is made, and who should be told when the server it targets moves?
2. Each ticket today came from an object that looked right on its own. What would catch a change that is correct on paper and still not in effect, before a new host goes live: a review of the plan, a test in the change, or a monitoring check? Which is cheapest to keep?
3. Kestrel Water's names for Azure now depend on both VPNs and the data center's DNS server. What would a copy of `kestrel.internal` in Azure (a private DNS zone linked to `vnet-hub`) change, and what new problem would keeping two copies in step bring?
4. The database is reached across two clouds and the data center's DNS. Draw the failure of each piece in turn: which ones would the analytics team notice as a name problem, which as a timeout?

## Reference

- [Microsoft Learn, *What is Azure DNS Private Resolver?*](https://learn.microsoft.com/en-us/azure/dns/dns-private-resolver-overview): inbound and outbound endpoints, their dedicated subnets (/28 to /24, delegated to `Microsoft.Network/dnsResolvers`), rulesets of up to 1,000 rules, rule contents, the query process and the longest suffix (Scenario, Concepts, comparison)
- [Microsoft Learn, *Azure IP address 168.63.129.16 overview*](https://learn.microsoft.com/en-us/azure/virtual-network/what-is-ip-address-168-63-129-16): the virtual public address, DNS for VMs, not subject to network security groups by default (comparison)
- [Microsoft Learn, *What is an Azure Private DNS zone?*](https://learn.microsoft.com/en-us/azure/dns/private-dns-overview): private zones and virtual network links (comparison)
- [AWS, *Amazon DNS server*](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html): the VPC's resolver at the VPC range's base plus two (comparison)
- [Google Cloud, *Internal DNS*](https://docs.cloud.google.com/compute/docs/internal-dns): the metadata server `169.254.169.254` as a VM's resolver (comparison)
- [AWS, *Working with private hosted zones*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zones-private.html): private hosted zones associated with VPCs (comparison)
- [Google Cloud, *DNS zones overview*](https://docs.cloud.google.com/dns/docs/zones/zones-overview): private zones and authorized networks (comparison)
- [AWS, *Logging IP traffic using VPC Flow Logs*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs.html), [Microsoft Learn, *Virtual network flow logs*](https://learn.microsoft.com/en-us/azure/network-watcher/vnet-flow-logs-overview), [Google Cloud, *VPC Flow Logs*](https://docs.cloud.google.com/vpc/docs/flow-logs): what each cloud shows of dropped traffic (comparison)
- [Microsoft Learn, *Azure network security groups overview*](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview): `168.63.129.16` for DNS and other platform services; allow and deny rules, priorities 100 to 4096, flow records, default rules (Concepts, comparison)
- [Microsoft Learn, *Azure virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): system routes for every subnet, zero or one route table per subnet (comparison)
- [AWS, *Route table concepts*](https://docs.aws.amazon.com/vpc/latest/userguide/RouteTables.html): the main route table, custom route tables, the local route, subnet associations (Concepts, Part 2, comparison)
- [AWS, *Control traffic to your AWS resources using security groups*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html): security groups as allow rules, stateful (Concepts, Part 3, comparison)
- [AWS, *Forwarding outbound DNS queries to your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-vpc-to-network-using-rules.html): Route 53 Resolver forwarding rules and the subdomains they cover (comparison)
- [AWS, *Resolving DNS queries between VPCs and your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-choose-vpc.html): each rule names its outbound endpoint; rules associated with VPCs (comparison)
- [Google Cloud, *Forwarding zones*](https://docs.cloud.google.com/dns/docs/zones/forwarding-zones): forwarding zones, authorized networks, the `35.199.192.0/19` source range and its return route (comparison)
- [Google Cloud, *VPC firewall rules*](https://docs.cloud.google.com/firewall/docs/firewalls): allow and deny, stateful, priorities 0 to 65,535, implied rules (comparison)
- [Google Cloud, *Routes*](https://docs.cloud.google.com/vpc/docs/routes): one routing table per VPC network, routes limited by network tags (comparison)
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html) and [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html): resolvers, authoritative servers, response codes (RFC 1035 §4.1.1) (Concepts, Part 1)
- [RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6) (P. Hoffman, K. Fujiwara, March 2024): forwarding and forwarder defined, quoting RFC 2308 (Concepts)
- [RFC 8914 §1](https://www.rfc-editor.org/rfc/rfc8914.html#section-1) (W. Kumari et al., October 2020): why DNS errors say little, Extended DNS Errors (Concepts)
- [AWS, *Security group connection tracking*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html): stateful rules, the tracking limit, tracked connections after a rule change (Concepts)
- [RFC 9293 §3.10.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.10.7.1): a SYN to a closed port gets a reset (Concepts)
- [unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `forward-zone`, `forward-addr`, `outgoing-interface`, `log-queries` (Part 1)
- [NSD documentation](https://nsd.docs.nlnetlabs.nl/en/latest/): the authoritative server on `dns1` (Part 1)
- [OpenTofu documentation: tofu plan](https://opentofu.org/docs/cli/commands/plan/): `-detailed-exitcode` (Parts 2–3, Security lens)
