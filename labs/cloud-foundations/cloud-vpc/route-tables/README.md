# Route tables and the internet gateway

## Before you start

- The previous lab of this series: a Virtual Private Cloud (VPC) router with one port per virtual machine (VM), a host route for each VM, and no shared layer 2.
- The Linux namespaces lesson, its part on policy routing: several numbered routing tables, and rules that choose between them.
- The address translation lesson: source and destination address translation, and the connection tracking table.

## Scenario

The Virtual Private Cloud (VPC) from the last lab routes between its two subnets, and nothing else. Every subnet uses the *main* route table, which knows only the VPC itself. In this lab you make the public subnet public: give it its own route table with a default route to the internet gateway, and follow `web1`'s packets as the gateway swaps its private address for a public one. In the table, an *elastic* address is a public address you allocate and keep; Part 2 associates one with a machine.

| Node | Address inside the VPC | Public (elastic) Internet Protocol (IP) address |
|---|---|---|
| `web1` | `10.20.1.10` | `198.51.100.10`, already associated |
| `natgw` | `10.20.1.20` | `198.51.100.20`, already associated |
| `lb` | `10.20.1.30` | none yet (Task 2) |
| `igw` | `10.20.255.1` toward `vrouter`, `203.0.113.1` toward the Internet | holds the translations |
| `inet` | | `203.0.113.10`, a server on the Internet that reports the source address it sees |

## Concepts for this lab

**A route table belongs to subnets, not to machines — and why.** In a cloud, routing lives in a subnet's route table rather than inside each virtual machine (VM), so one change governs every VM in that subnet. In Amazon Web Services (AWS) every subnet is associated with exactly one route table; a subnet you never associated uses the VPC's *main* route table. Microsoft Azure attaches route tables to subnets the same way. Google Cloud attaches routes to the whole network instead, and narrows them with network tags.

Whichever cloud, the VM doesn't see the table: it sends everything to its gateway at `.1`, and the cloud decides by the table of the subnet the packet came from.

**The local route.** Every AWS route table holds a `local` route for the VPC's own range that you can't delete, so subnets always reach each other. A default route (`0.0.0.0/0`) is less specific, so it never replaces it, and until August 2021 nothing could.

Since then AWS also accepts a route *more specific* than `local`, for the whole range of one subnet. Its target may be an appliance's network interface, a Gateway Load Balancer endpoint, a network address translation (NAT) gateway or a Network Firewall endpoint, so security teams can steer that subnet's traffic through an appliance ([AWS, August 2021](https://aws.amazon.com/about-aws/whats-new/2021/08/amazon-vpc-subnets)). You build that in the last lab of this series, `platform-cloud-vpc-middlebox`.

**Public means one route.** AWS has no "public" checkbox. A subnet is public because its route table sends `0.0.0.0/0` to an *internet gateway* — a horizontally scaled, redundant and highly available VPC component that, AWS says, does not cause availability risks or bandwidth constraints on your network traffic. Remove that route and the same subnet is private. AWS notes that without the route, an instance in the subnet can't reach the internet even if it has a public IP address.

**How this lab builds it.** Linux policy routing (`hostnet-linux-namespaces`, Part 4): a route table is a numbered Linux table, and an association is an `ip rule` that picks the table by *ingress interface*, the VM's port on `vrouter`.

```bash on:vrouter
ip rule
```

```text
0:	from all lookup local
10:	from all to 10.20.0.0/16 lookup main
101:	from all iif eth1 lookup rt-main
102:	from all iif eth2 lookup rt-main
103:	from all iif eth3 lookup rt-main
104:	from all iif eth4 lookup rt-main
105:	from all iif eth5 lookup rt-main
901:	from all iif eth1 blackhole
902:	from all iif eth2 blackhole
903:	from all iif eth3 blackhole
904:	from all iif eth4 blackhole
905:	from all iif eth5 blackhole
32766:	from all lookup main
32767:	from all lookup default
```

Rules run in order of their number (the preference). Rule 10 is the local route: any destination in `10.20.0.0/16` is looked up in `main`, which holds the `/32` per VM. Rules 101–105 are the associations, one per VM port. `rt-main` is empty, so a packet bound elsewhere falls through to rules 901–905, which drop it: a cloud with no route drops, it doesn't fall back to anything.

```mermaid
flowchart TD
  P["packet in on eth1"] --> L{"destination in<br/>10.20.0.0/16?"}
  L -->|yes, rule 10| M["main: /32 per VM"]
  L -->|no| A["rule 101: the subnet's table"]
  A -->|no match| D["rule 901: drop"]
```

**The internet gateway translates one to one — and the VM never holds its public address.** The VM's network interface holds only its private address; the internet gateway translates between it and the public (elastic) address. The consequence is operational surprise: any application that inspects its own interface sees only a private address.

The AWS documentation is explicit about Network Address Translation (NAT): an instance "is only aware of the private (internal) IP address space", and "the internet gateway logically provides the one-to-one NAT on behalf of your instance". One-to-one NAT maps one private address to one public address, both ways, with no port changes: unlike the port translation of `services-nat`, any number of connections in either direction use the same pair. `igw` keeps those pairs in two nftables maps, one per direction:

```bash on:igw
nft list map ip igw eip_in
```

```text
table ip igw {
	map eip_in {
		type ipv4_addr : ipv4_addr
		elements = { 198.51.100.10 : 10.20.1.10, 198.51.100.20 : 10.20.1.20 }
	}
}
```

Packets with a destination of a public address get it rewritten to the private one (destination NAT in the `prerouting` hook); packets leaving toward the Internet get their private source rewritten to the public one (source NAT in `postrouting`). A VM without an association has no public address, and `igw` drops its traffic.

## Part 1 — A route table for the public subnet

**Predict.** Right now `web1` can't reach `inet`. Which rule drops its packets, and on which node? Once it works, which source address will `inet` report: `10.20.1.10` or `198.51.100.10`? And will `ip addr` on `web1` show the public address?

```show
title: web1 to the Internet, through the route table and the gateway
text: Simulated, step by step. Watch the source address change at igw.
start:
  ports:
    vrouter:eth1: {text: "rt-main", tone: warn}
simulate:
  - caption: Before the task. web1 sends to 203.0.113.10. Its port uses rt-main, which has no default route, so rule 901 drops it.
    send:
      - {from: web1, to: vrouter, label: "10.20.1.10 → .113.10", color: "#e8590c", drop: "no route"}
  - caption: Task 1 associates eth1 with rt-public, whose default route points at the internet gateway.
    ports: {vrouter:eth1: {text: "rt-public", tone: ok}}
  - caption: The same packet now leaves toward igw, still with web1's private address as its source.
    send:
      - {path: [web1, vrouter, igw], label: "src 10.20.1.10", color: "#e8590c"}
  - caption: igw finds 10.20.1.10 in eip_out and rewrites the source to 198.51.100.10 on the way out.
    send:
      - {from: igw, to: inet, label: "src 198.51.100.10", color: "#e8590c"}
  - caption: inet answers 198.51.100.10. igw rewrites the destination back to 10.20.1.10, and vrouter delivers it.
    send:
      - {path: [inet, igw, vrouter, web1], label: "dst 198.51.100.10 → .10", color: "#c2255c"}
```

**Task 1.** On `vrouter`, give route table `rt-public` a default route to the internet gateway (`10.20.255.1` out of `eth6`), and associate the public subnet's three ports (`eth1`, `eth2`, `eth3`) with it.

```bash on:vrouter
ip route add default via 10.20.255.1 dev eth6 table rt-public
for i in 1 2 3; do
  ip rule del pref 10$i
  ip rule add pref 10$i iif eth$i lookup rt-public
done
ip route get 203.0.113.10 iif eth1 from 10.20.1.10
```

```text
203.0.113.10 from 10.20.1.10 via 10.20.255.1 dev eth6 table rt-public
    cache iif eth1
```

`ip route get … iif eth1` asks the kernel which table and route a packet arriving on `eth1` would use, the same question the cloud consoles' "effective routes" answer. Now ask `inet` who you are:

```bash on:web1
curl -s http://203.0.113.10:8080/
ip -br addr show eth1
```

```text
server=inet client=198.51.100.10:35748 xff=-
eth1@if7106      UP             10.20.1.10/24
```

And the other direction, from the Internet to `web1`'s public address:

```bash on:inet
curl -s http://198.51.100.10:8080/
```

```text
server=web1 client=203.0.113.10:57904 xff=-
```

The client ports (`35748`, `57904`) are ephemeral ports the clients' kernels pick for each connection, and the number after `@if` changes every time the lab starts, so yours will differ.


```show
title: "Live: web1's request on the Internet side"
text: "Live: TCP on igw's Internet side, after Task 1. Start the card, then run web1 asks the Internet server who it is. The packets that cross this link carry 198.51.100.10, the elastic IP; web1's private address never leaves the VPC."
live:
  link: igw:eth2
  filter: TCP
  after: 1
```

### What happened

`inet` saw `198.51.100.10`, while `web1`'s only address is `10.20.1.10`. The translation is in `igw`'s connection tracking table (the `conntrack` of `services-nat`), one entry per connection, each with its original and its reply direction:

```bash on:igw
conntrack -L -p tcp --dport 8080
```

```text
conntrack v1.4.8 (conntrack-tools): 2 flow entries have been shown.
tcp      6 105 TIME_WAIT src=203.0.113.10 dst=198.51.100.10 sport=57904 dport=8080 src=10.20.1.10 dst=203.0.113.10 sport=8080 dport=57904 [ASSURED] mark=0 use=1
tcp      6 88 TIME_WAIT src=10.20.1.10 dst=203.0.113.10 sport=35748 dport=8080 src=203.0.113.10 dst=198.51.100.10 sport=8080 dport=35748 [ASSURED] mark=0 use=1
```

The ports never change: in this sample `35748` on both sides; in yours, the port your `curl` reported. The third column is the seconds left before the entry expires, counting down from 120 in `TIME_WAIT`. That is what makes it one to one. And the inbound connection worked without any extra rule, because a public address is reachable from everywhere: in a real cloud, only a security group (lab 4) would stop it.

```quiz
question: "web1 opens a connection with inet. What source address does the packet have on the link between igw and inet, and where was it changed?"
choices:
  - text: "198.51.100.10, rewritten by igw's one-to-one NAT on egress toward the Internet"
    correct: true
    why: "web1 only knows 10.20.1.10; igw's eip_out map replaces it with the elastic IP, and the reply's destination is mapped back."
  - text: "198.51.100.10, set by web1, which holds the public address on eth1"
    why: "ip addr on web1 shows only 10.20.1.10: the public address lives in the gateway's map, not on any interface."
  - text: "10.20.1.10, because one-to-one NAT only translates inbound connections"
    why: "One-to-one NAT works both ways: outbound sources are rewritten too, which is why inet reported 198.51.100.10."
```

## Part 2 — Associating an elastic IP

`lb` is in the public subnet too, so its port now uses `rt-public`. Yet it still can't reach the Internet:

```show
title: A route is not enough, an elastic IP is the second half
text: Simulated, step by step. lb's port already uses rt-public; watch what igw does with its private source address.
start:
  ports:
    vrouter:eth3: {text: "rt-public", tone: ok}
    igw:eth2: {text: "EIPs: .10 .20", tone: info}
simulate:
  - caption: lb opens a connection with inet. rt-public's default route forwards the packet out of eth6 toward igw, with lb's private address 10.20.1.30 as its source.
    send:
      - {path: [lb, vrouter, igw], label: "src 10.20.1.30", color: "#e8590c"}
  - caption: igw looks up 10.20.1.30 in eip_out and finds nothing. There is no public address to translate to, so the forward chain counts the packet and drops it.
    send:
      - {from: igw, to: inet, label: "src 10.20.1.30", color: "#c92a2a", drop: "no public address"}
  - caption: Task 2 associates elastic IP 198.51.100.30 with 10.20.1.30. Only igw's maps change; lb and vrouter are untouched.
    ports: {igw:eth2: {text: "EIPs: .10 .20 .30", tone: ok}}
  - caption: The same packet now leaves igw with source 198.51.100.30.
    send:
      - {path: [lb, vrouter, igw, inet], label: "src → 198.51.100.30", color: "#e8590c"}
  - caption: inet can now open connections with 198.51.100.30 as well. igw rewrites the destination to 10.20.1.30 and vrouter delivers it to lb.
    send:
      - {path: [inet, igw, vrouter, lb], label: "dst 198.51.100.30 → 10.20.1.30", color: "#c2255c"}
```

```bash on:lb
curl -s -m 2 http://203.0.113.10:8080/ || echo no answer
```

```bash on:igw
nft list chain ip igw forward
```

```text
table ip igw {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		iifname "eth2" ct status dnat accept comment "inbound, destination is an elastic IP"
		oifname "eth2" ip saddr @eip_out accept comment "outbound, source has an elastic IP"
		counter packets 2 bytes 120 comment "no public address: dropped"
	}
}
```

A route to the internet gateway is necessary, not sufficient: the instance needs a public address too. AWS calls a public address you allocate and keep an *elastic IP*; Azure calls it a public IP address resource; Google Cloud, a static external IP address.

**Predict.** Associating an address changes state on which nodes: `lb`, `vrouter`, `igw`? Will `ip addr` on `lb` change?

**Task 2.** Associate the elastic IP `198.51.100.30` with `lb`'s private address `10.20.1.30`: one element in each of `igw`'s maps.

```bash on:igw
nft add element ip igw eip_in  '{ 198.51.100.30 : 10.20.1.30 }'
nft add element ip igw eip_out '{ 10.20.1.30 : 198.51.100.30 }'
```

```vendors
ios-xe:
  cmd: ip nat inside source static 10.20.1.30 198.51.100.30
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: |
    set security nat static rule-set from-isp from zone untrust
    set security nat static rule-set from-isp rule lb match destination-address 198.51.100.30/32
    set security nat static rule-set from-isp rule lb then static-nat prefix 10.20.1.30/32
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/nat.pdf
```
```bash on:inet
ping -c 2 198.51.100.30
```

```text
PING 198.51.100.30 (198.51.100.30) 56(84) bytes of data.
64 bytes from 198.51.100.30: icmp_seq=1 ttl=62 time=0.172 ms
64 bytes from 198.51.100.30: icmp_seq=2 ttl=62 time=0.152 ms

--- 198.51.100.30 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1046ms
rtt min/avg/max/mdev = 0.152/0.162/0.172/0.010 ms
```

### What happened

Nothing changed on `lb` or on `vrouter`. The association is pure provider state, which is why you can move an elastic IP between instances in seconds, and why a VM that runs a service bound to its public address fails: no interface holds that address.

### What if the private subnet uses the public route table?

A subnet is "public" only because of the table it's associated with. Associate `app1`'s port, `eth4`, with `rt-public` and see whether that is enough to put `app1` on the Internet:

```bash on:vrouter
ip rule del pref 104
ip rule add pref 104 iif eth4 lookup rt-public
ip rule show | grep -E "^10[1-5]:"
```

```
101:	from all iif eth1 lookup rt-public
102:	from all iif eth2 lookup rt-public
103:	from all iif eth3 lookup rt-public
104:	from all iif eth4 lookup rt-public
105:	from all iif eth5 lookup rt-main
```

Predict: `app1` now has a default route to the internet gateway. Does `inet` answer?

```bash on:app1
curl -s -m 3 http://203.0.113.10:8080/ || echo no answer
```

```
no answer
```

The packets do leave through `igw`'s attachment, but `app1` has no elastic IP, so `igw` has nothing to translate its private source address to. Its forward chain drops them and counts them. The counter is cumulative: it already holds the 2 packets from `lb`'s attempt in Part 2, and `app1`'s connection request and its two retries add 3, so it reads 5 packets and 300 bytes if you ran every command above:

```bash on:igw
nft list chain ip igw forward
```

```
table ip igw {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		iifname "eth2" ct status dnat accept comment "inbound, destination is an elastic IP"
		oifname "eth2" ip saddr @eip_out accept comment "outbound, source has an elastic IP"
		counter packets 5 bytes 300 comment "no public address: dropped"
	}
}
```

AWS behaves the same way: an instance in a subnet whose route table points at the internet gateway still needs a public or elastic IP address before it can reach the Internet. Put the private association back:

```bash on:vrouter
ip rule del pref 104
ip rule add pref 104 iif eth4 lookup rt-main
```

```quiz
question: "lb's port already used rt-public, with its default route to the internet gateway. Why couldn't lb reach inet before Task 2?"
choices:
  - text: "It had no elastic IP, so igw had nothing to translate its private source address to, and dropped it"
    correct: true
    why: "A route to the gateway is necessary but not sufficient; the forward chain's counter on igw counted those drops."
  - text: "Its route table had no default route"
    why: "Task 1 associated eth3 with rt-public too, so the packets did reach igw."
  - text: "The security group on lb blocked outbound traffic"
    why: "No security group is attached to lb in this series, and outbound is allowed by default anyway."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Route table attached to | subnet (one table each; default: main) | subnet | the network, narrowed by tags | an `ip rule` per VM port |
| VPC-local route | `local`, automatic | system route for the address space | subnet routes, automatic | rule 10 to `main` |
| A route more specific than the VPC-local one | allowed since 2021: a whole subnet's range, to a network interface, Gateway Load Balancer endpoint, NAT gateway or Network Firewall endpoint | a user-defined route to a virtual appliance overrides the system route | no static route inside a subnet route; policy-based routes come first | rule 5 in `platform-cloud-vpc-middlebox` |
| No matching route | dropped | dropped (next hop None) | dropped | rules 901–905, blackhole |
| Internet path | internet gateway in the table | system route "Internet" by default | default internet gateway route | default via `igw` in `rt-public` |
| Public address | elastic IP, one-to-one NAT at the gateway | public IP resource | external IP, one-to-one NAT | `eip_in` and `eip_out` maps on `igw` |
| Check the effective route | `aws ec2 describe-route-tables`, Reachability Analyzer | `az network nic show-effective-route-table` | `gcloud compute routes list`, Connectivity Tests | `ip route get … iif ethN` |


<details class="deeper"><summary>Going deeper: how a cloud route table picks one route</summary>

The plain idea is the same as on a router: the most specific prefix wins. AWS calls it the longest prefix match and treats IPv4 and IPv6 routes as independent tables. Its documented order, from strongest to weakest, is:

1. **Longest prefix.** `10.10.2.15/32` beats `10.10.2.0/24`, whatever the targets are.
2. **Static routes**, the ones you add with a target such as an internet gateway, NAT gateway, network interface, transit gateway, peering connection or gateway endpoint.
3. **Routes that reference a prefix list.**
4. **Propagated routes**, in this order: Direct Connect Border Gateway Protocol (BGP) routes, Virtual Private Network (VPN) static routes, VPN BGP routes.

So a propagated VPN route for `172.31.0.0/24` loses to a static route for the same `172.31.0.0/24`, but a propagated `172.31.0.0/25` would win over both, because it is more specific. If two prefix lists overlap with different targets, AWS picks one at random and then keeps that choice.

Azure picks by longest prefix too; when prefixes are equal, a user-defined route beats a BGP route, which beats a system route. A user-defined route with next hop **None** drops the traffic, the same job as this lab's blackhole rules.

In this lab the order is explicit: `ip rule` preferences decide which table is consulted, and inside a table Linux uses the longest prefix match.

</details>

## Summary

- A route table belongs to a subnet, not to a VM. The VM sends everything to its gateway, and the cloud decides by the table of the subnet the packet came from.
- Every route table holds a local route for the VPC's own range that you can't delete, and a default route is less specific, so it never replaces it.
- You made the public subnet public by associating it with a table whose default route points at the internet gateway.
- The internet gateway translates one private address to one public address with no port change, and the VM never holds the public address.
- You proved that a route is necessary but not sufficient: a VM with the route and no elastic IP gets no answer until the gateway holds a pair for it.
- Associating an elastic IP changes only the provider's state: nothing changed on the VM or on the VPC router.
- A subnet with no matching route drops the packet; it doesn't fall back to another table.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route table | the list of routes the cloud uses for packets that come from the subnets associated with it | Concepts for this lab |
| Association | the link between a subnet and its one route table; here a policy routing rule per VM port | Concepts for this lab |
| Main route table | the table a subnet uses when you never associated it with another | Concepts for this lab |
| Local route | the route for the VPC's own range, present in every table | Concepts for this lab |
| Internet gateway | the VPC component that connects public subnets to the Internet and translates their addresses | Concepts for this lab |
| Public subnet | a subnet whose route table sends the default route to an internet gateway | Concepts for this lab |
| One-to-one NAT | maps one private address to one public address, both ways, with no port changes | Concepts for this lab |
| Elastic IP | AWS's name for a public address you allocate and keep | Part 2 |

## Verify

```console
labctl check platform-cloud-vpc-route-tables
```

Then go on with **Next lab ▶**.

## Security lens

- An elastic IP exposes every port of the VM to the whole Internet unless something filters it; the route table only decides the path. That is the job of security groups (lab 4).
- A route-table change is invisible from inside the VM. Audit them: AWS CloudTrail records `CreateRoute` and `ReplaceRouteTableAssociation`.
- Notice abuse: `conntrack -L` on `igw` here, VPC Flow Logs in a real cloud, show who is talking to each public address.

## Further consideration

1. A team runs software that writes its own public address into a configuration file at start-up, using `ip addr`. What will it write in this VPC, and how would you give it the right answer?
2. Why does one-to-one NAT never run out of ports, while the port translation of the next lab can?

## Background

**Where it came from.** When Amazon VPC launched in August 2009 there was no internet gateway: all internet-bound traffic from a VPC's instances went across the customer's Virtual Private Network (VPN) connection, and the instances had no internet-facing addresses ([Barr, 2009](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/)). Route tables, with a main table in each VPC and further tables you attach to subnets, arrived on 14 March 2011 together with the internet gateway ([Barr, 2011](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/)).

## Reference

- AWS, *Amazon VPC User Guide*: "Route tables" (main and custom tables, subnet association, the local route), [*Internet gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/VPC_Internet_Gateway.html) (horizontally scaled, redundant, highly available; one-to-one NAT; the instance knows only its private address), "Elastic IP addresses"
- [AWS, *Amazon VPC User Guide*, "How route priority works"](https://docs.aws.amazon.com/vpc/latest/userguide/route-tables-priority.html): longest prefix, static over prefix list over propagated routes, IPv4 and IPv6 independent, overlapping prefix lists
- [Microsoft Learn, *Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): system routes, user-defined routes, next hop None, selection by longest prefix then user-defined, BGP, system
- Google Cloud, *Routes* (network-wide routes, tags, priorities) and *IP addresses* (external IP addresses)
- [AWS, *Subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-route-tables.html) (a route more specific than the local route: whole-subnet destination and its targets) and [*Routing for a middlebox appliance*](https://docs.aws.amazon.com/vpc/latest/userguide/route-table-options.html#route-tables-appliance-routing) (Network Firewall endpoint); [AWS What's New, August 2021](https://aws.amazon.com/about-aws/whats-new/2021/08/amazon-vpc-subnets); [Google Cloud, *Routes*](https://docs.cloud.google.com/vpc/docs/routes) (static routes and subnet routes, policy-based routes)
- ip-rule(8), ip-route(8): policy routing by ingress interface, `ip route get`
- nft(8): maps, `dnat to ip daddr map`, `snat to ip saddr map`
- Jeff Barr, [*Introducing Amazon Virtual Private Cloud (VPC)*](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/), AWS News Blog, 25 August 2009 (limited beta; IPsec VPN to the customer's network; internet-bound traffic sent across that VPN; no internet-facing addresses; security groups not supported at first; VPN requirements)
- Jeff Barr, [*A New Approach to Amazon EC2 Networking*](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/), AWS News Blog, 14 March 2011 (route tables, internet gateway, network ACLs, security groups with outbound rules in a VPC, Elastic IP addresses, NAT instances, VPCs without a VPN)
