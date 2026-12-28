# From the cloud to the data center: an outbound endpoint and rules

## Before you start

- `cloud-dns-resolve-split-horizon`: private zones, and how the most specific one answers. This lab starts where it ended, with the private zones `cloud.corp.example` (in both Virtual Private Clouds (VPCs)) and `example.com` (in `vpc-app`).
- `cloud-dns-primer`, Part 3: outbound endpoints and forwarding rules, which this lab builds one leg of the path at a time.
- `basics-dns`: Unbound, the program both the data center's server and the lab's cloud resolvers run.
- The cloud hybrid module: the site-to-site Virtual Private Network (VPN) with two tunnels, and the routing sessions that carry routes over it.
- The cloud foundations module: route tables, the transit gateway and stateful security groups.

## Scenario

Kestrel Water's billing application on `app1` must reach the meter-reading database in the data center, `db.corp.example`. Only the data center's own Domain Name System (DNS) server, `dcdns`, knows that name. Today `app1` asks its VPC's resolver, the resolver asks the Internet's DNS, and the Internet has never heard of `corp.example`.

You give the cloud's resolver a way out to `dcdns`: a route to the server's subnet, an **outbound endpoint** (two addresses in `vpc-app` that forwarded queries leave from), a **forwarding rule** for `corp.example`, and permission on `dcdns` for those two addresses. Then you find out that the rule also takes away a name the cloud should keep, `api.cloud.corp.example`, and give it back with a **system rule**.

The query you build a path for crosses the whole lab. It starts at the billing virtual machine (VM), goes to the VPC's resolver, leaves from an outbound endpoint in the same VPC, passes the VPC's router and the transit gateway, crosses the VPN to the data center's router, and ends at the data center's DNS server. The second VPC is not attached to the transit gateway and stays as it was, so you can compare. The table gives every node.

| Node | Role here | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` (provider control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them | `10.250.0.5` |
| `rsa` | `vpc-app`'s resolver, the Route 53 VPC Resolver as the VPC sees it; it also holds the endpoint addresses you create | `10.20.0.2` and `169.254.169.253`; outbound endpoint `10.20.2.20` (subnet `res-a`, zone a) and `10.20.3.20` (subnet `res-b`, zone b) |
| `vra` | `vpc-app`'s router (`10.20.0.0/16`); route table `rt-app` sends `192.168.0.0/16` to the transit gateway | attachment `10.255.1.0/31` |
| `app1` | a VM in `vpc-app`, subnet `app` | `10.20.1.10`, resolver `10.20.0.2` |
| `rsb`, `vrb`, `db1` | `vpc-data` (`10.30.0.0/16`): its resolver, router and VM; not attached to the transit gateway | `db1` `10.30.1.10`, resolver `10.30.0.2` |
| `hub` | the transit gateway `tgw`, route table `tgw-rt`, autonomous system (AS) 64512; the cloud's end of the VPN | tunnels to `onprem1` (inside `169.254.10.0/30`, `169.254.10.4/30`) |
| `inet`, `pubdns` | the Internet, and the lab's stand-in for its DNS | `pubdns` `10.250.0.53` and `203.0.113.53` |
| `onprem1` | the data center's router and VPN customer gateway, AS 65010; Border Gateway Protocol (BGP) over both tunnels | `198.51.100.10`; local area network (LAN) `192.168.10.1/24` (`eth2`), DNS subnet `192.168.20.1/24` (`eth3`) |
| `dcdns` | the data center's DNS server: NSD holds `corp.example`, Unbound answers the data center's machines | `192.168.20.53` |
| `lan1` | a server in the data center, asking `dcdns` | `192.168.10.10` |
| `svc`, `ctrl` | the service of the last lab (idle here); the provider control network bridge | |

The zone `corp.example` on `dcdns` has `db` at `192.168.10.20`, `lan1` at `192.168.10.10` and `dcdns` at `192.168.20.53`. Your OpenTofu code goes in a new file, `/root/cloud/resolver.tf`.

## Concepts for this lab

**The plain idea.** A cloud resolver knows the private zones you gave it and anything on the Internet. A name that lives only on a server in your data center is neither: you tell the resolver "for this domain, ask that server", and give it a door in your network to ask through. Unbound's `forward-zone`, which `basics-dns` used, is the same idea on one machine; the cloud splits it into pieces you create through its API.

**What forwarding is, in the DNS's own words.** Every DNS query carries a Recursion Desired (RD) bit,
which "directs the name server to pursue the query recursively" when set. Request for Comments (RFC) 9499
defines forwarding as "one server sending a DNS query with the RD bit set to 1 to another server to
resolve that query" ([RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6)); the bit itself is
defined in RFC 1035 ([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)).

The VPC resolver passes the question on and asks the target to finish it; the answer it gets back is the
one it caches and hands to the VM.

**The pieces in Amazon Web Services (AWS)** (Route 53, *How Resolver endpoints forward DNS queries from your VPCs to your network*):

| Piece | What it is | In this lab |
|---|---|---|
| outbound endpoint | addresses in your VPC's subnets that forwarded queries leave from; AWS makes one elastic network interface per address | `out-app`: `10.20.2.20` and `10.20.3.20` |
| its security group | must allow outbound Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) on port 53 to your servers | `dns-out` |
| forwarding rule | a domain name, the target servers' addresses, and the outbound endpoint to use | `corp`: `corp.example` → `192.168.20.53` |
| rule association | turns a rule on for one VPC | `corp` on `vpc-app` |
| system rule | a subdomain the VPC resolver answers itself, although a forwarding rule covers its parent | `cloud`: `cloud.corp.example` (Part 4) |

AWS asks for two or more addresses in different Availability Zones per endpoint, so one zone's failure doesn't stop name resolution, and one outbound endpoint is usually enough per Region (Route 53, *Considerations when creating inbound and outbound endpoints*).

The endpoint needs a connection to your network: AWS Direct Connect, a VPN or a network address translation (NAT) gateway; here, the VPN.

Before 2018 AWS had none of these managed pieces, and customers built DNS servers and forwarders of their own for the job (Background).

**Why the group needs TCP as well as UDP.** DNS messages over UDP "are restricted to 512 bytes", and
"Longer messages are truncated", with a truncation bit set in the header to say so ([RFC 1035 §4.2.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.2.1));
the asker then retries over TCP.

RFC 7766 made TCP "a REQUIRED part of a full DNS protocol implementation" and says recursive
servers and forwarders "MUST support TCP so that they do not prevent large responses" from reaching their
clients ([RFC 7766 §5](https://www.rfc-editor.org/rfc/rfc7766.html#section-5)). A group that allows UDP alone
passes small answers and loses the ones that need TCP.

**Which rule wins.** A forwarding rule applies to its domain and all its subdomains: `corp.example` covers `db.corp.example` and `api.cloud.corp.example` alike. When several rules match a name, the resolver uses the most specific one (Route 53, *Resolving DNS queries between VPCs and your network*).

A rule also takes precedence over a private hosted zone of the same name (Route 53, *Considerations when working with a private hosted zone*).

For names no rule covers, an automatic rule named **Internet Resolver** makes the resolver look them up on the Internet, as it did in the earlier labs (Route 53, *Using rules to control which queries are forwarded*).

**The path of a forwarded query.** Each leg needs something:

| Leg | From → to | Needs |
|---|---|---|
| 1 | `app1` → `10.20.0.2` | nothing: the VPC resolver is always there |
| 2 | the resolver decides | a rule for the name, associated with `vpc-app` (Task 2) |
| 3 | `10.20.2.20` or `10.20.3.20` → `192.168.20.53` | the endpoint (Task 2) and a route all the way: `rt-app`, then `tgw-rt`, then the VPN (Task 1) |
| 4 | `dcdns` accepts it | the endpoint's addresses allowed to ask (Task 3) |
| 5 | the answer back | a route to `10.20.0.0/16` in the data center (already there: BGP from the cloud) |

The data center never sees `app1`'s address: the query comes from the endpoint, which matters for leg 4.

**Unbound's access control.** Unbound answers a client only if an `access-control` line allows the client's address block. Without one, queries from localhost are allowed and every other source is *refused*: Unbound sends back a REFUSED error rather than an answer (Unbound, *unbound.conf(5)*). `dcdns` allows `127.0.0.0/8` and the data center's `192.168.0.0/16` only. Its `log-queries` setting writes one line per query: the client's address, the name, the type and the class.

<details class="deeper"><summary>Going deeper: where the lab differs from AWS</summary>

Both endpoint addresses live on one node, `rsa`, next to the VPC's resolver; in AWS each is its own network interface in its own zone. `cloudsync` builds a forwarding rule as a forward zone in the resolver's Unbound, sending from the endpoint's addresses through the subnets' route table.

`dns-out`'s outbound rules are enforced on `vra`, where the endpoint's link from `rsa` meets the VPC: a forwarded query that no rule allows is dropped there, so the resolver hears nothing back, as in AWS (Part 5). Answers to allowed queries come back, as a stateful security group lets them.

The rules' order follows AWS's documented behavior as the lab reads it: rules are checked before private zones, which is why Part 4 needs a system rule.

</details>

## Part 1 — A route to the data center's DNS server

**Why.** Before any DNS piece, the packets must be able to travel. Forwarded queries go from an address in `vpc-app` to `192.168.20.53`, in the data center's DNS subnet. Since `cloud-hybrid` the VPN carries one data center range, the LAN `192.168.10.0/24`; the DNS subnet was never announced, so the cloud has no route to it.

**How.** `vpc-app`'s route table `rt-app` sends all of `192.168.0.0/16` to the transit gateway, so the first hop is fine. The transit gateway then looks up `tgw-rt`, which holds only what the VPN's BGP sessions taught it, and has nothing for `192.168.20.0/24`: the packet is dropped there. Fix it where the routes come from, on `onprem1`.

Look first. From `app1`, ask `dcdns` directly, bypassing the VPC resolver:

```bash on:app1
dig +time=2 +tries=1 @192.168.20.53 db.corp.example
```

```text
;; communications error to 192.168.20.53#53: timed out

; <<>> DiG 9.18.49 <<>> +time=2 +tries=1 @192.168.20.53 db.corp.example
; (1 server found)
;; global options: +cmd
;; no servers could be reached
```

And on the transit gateway:

```bash on:hub
ip route show vrf tgw-rt
```

```text
10.20.0.0/16 via 10.255.1.0 dev eth1 onlink
10.255.1.0/31 dev eth1 proto kernel scope link src 10.255.1.1
169.254.10.0/30 dev vpn0t1 proto kernel scope link src 169.254.10.1
169.254.10.4/30 dev vpn0t2 proto kernel scope link src 169.254.10.5
192.168.10.0/24 nhid 65 proto bgp metric 20
	nexthop via 169.254.10.2 dev vpn0t1 weight 1
	nexthop via 169.254.10.6 dev vpn0t2 weight 1
```

The first lines are the VPC's `10.20.0.0/16` and the two tunnels' own `/30`s; the `nhid` number differs from run to run. `192.168.10.0/24` has two next hops, one per tunnel, as `cloud-hybrid-dc-vpn-two-tunnels` built them. `192.168.20.0/24` isn't there.

```show
title: "A query that dies at the transit gateway"
text: "Simulated: app1 sends a query straight to 192.168.20.53, before and after onprem1 announces the DNS subnet."
simplifies: "The VPC router and the VPN are one hop each; both tunnels are one link. The VPC resolver isn't involved yet: this is only about the route."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1 10.20.1.10"}
    vra: {at: [280, 160], kind: router, label: "vra: rt-app"}
    hub: {at: [500, 160], kind: router, label: "hub: tgw-rt"}
    onprem1: {at: [720, 160], kind: router, label: "onprem1 AS 65010"}
    dcdns: {at: [920, 60], kind: server, label: "dcdns 192.168.20.53"}
    lan1: {at: [920, 260], kind: host, label: "lan1 192.168.10.10"}
  links: [app1-vra, vra-hub, {hub-onprem1: VPN}, onprem1-dcdns, onprem1-lan1]
tables:
  "hub, tgw-rt":
    columns: [prefix, next hop]
    rows:
      - [10.20.0.0/16, vpc-app]
      - [192.168.10.0/24, "both tunnels"]
simulate:
  - caption: "app1 sends a query to 192.168.20.53. rt-app's route for 192.168.0.0/16 takes it to the transit gateway."
    send: [{path: [app1, vra, hub], label: "to 192.168.20.53"}]
  - caption: "tgw-rt has nothing for 192.168.20.53, only the LAN. The packet is dropped, and dig times out."
    send: [{from: hub, to: onprem1, label: "no route", color: "#c92a2a", drop: "no route"}]
  - caption: "Task 1: onprem1 announces 192.168.20.0/24 over both BGP sessions, and the transit gateway learns it with the same two next hops."
    send: [{from: onprem1, to: hub, label: "UPDATE 192.168.20.0/24", color: "#2b8a3e"}]
    tables: {"hub, tgw-rt": {set: [["192.168.20.0/24", "both tunnels"]]}}
  - caption: "Now the query reaches dcdns. dcdns refuses it, because 10.20.1.10 isn't on its list, but a REFUSED answer arriving back proves the round trip works."
    send: [{path: [app1, vra, hub, onprem1, dcdns], label: "query"}, {path: [dcdns, onprem1, hub, vra, app1], label: REFUSED, color: "#e8590c", at: 2.2}]
```

**Predict.** Once `onprem1` announces the DNS subnet, what does `dig +short db.corp.example` on `app1`, through its normal resolver, print?

**Task 1.** On `onprem1`, announce the data center's DNS subnet `192.168.20.0/24` in BGP, next to the LAN.

```on:onprem1
configure terminal
router bgp 65010
 address-family ipv4 unicast
  network 192.168.20.0/24
 exit-address-family
end
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: |
    router bgp 65010
     network 192.168.20.0 mask 255.255.255.0
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-15/configuration_guide/rtng/b_1715_rtng_9400_cg/configuring_bgp.html
```

`network 192.168.20.0/24` tells BGP to announce the prefix, as long as the router has a route for it; here it is `eth3`'s own subnet.

FRR sends the new route to both cloud neighbors, `169.254.10.1` and `169.254.10.5`, because neither has a policy that filters what `onprem1` sends. Then look on the cloud's side, and ask `dcdns` directly again:

```bash on:hub
ip route show vrf tgw-rt 192.168.20.0/24
```

```text
192.168.20.0/24 nhid 65 proto bgp metric 20
	nexthop via 169.254.10.2 dev vpn0t1 weight 1
	nexthop via 169.254.10.6 dev vpn0t2 weight 1
```

```bash on:app1
dig +time=2 +tries=1 @192.168.20.53 db.corp.example
dig +short db.corp.example
```

```text
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, id: 52917
```

The first `dig` is trimmed to its header; the second prints nothing.

### What happened

The transit gateway learned `192.168.20.0/24` over both tunnels, as the propagation of the VPN's attachment into `tgw-rt` writes every prefix BGP hears there. The direct `dig` now gets an answer, `REFUSED`: `dcdns` received the query and replied, so the path works both ways, and Unbound turned `app1` away because `10.20.1.10` isn't in its access list.

That is fine: no VM should talk to `dcdns` directly, and Task 3 lets in only the endpoint.

The answer to the Predict: nothing. `app1`'s resolver still has no rule for `corp.example`, so it asks public DNS, which answers NXDOMAIN. A route is necessary for forwarding, but it changes no DNS decision.

```quiz
question: "Why did dig to 192.168.20.53 time out before Task 1, although vpc-app's route table sends 192.168.0.0/16 to the transit gateway?"
choices:
  - text: "The transit gateway's route table tgw-rt had no route for 192.168.20.0/24, so it dropped the packet"
    correct: true
    why: "Each hop looks up its own table. rt-app got the packet to the transit gateway; tgw-rt only knew the prefixes onprem1 announced over BGP."
  - text: "dcdns dropped queries from the cloud"
    why: "dcdns refuses with an answer, which the second dig showed; a timeout means nothing came back."
  - text: "The VPN tunnels were down"
    why: "The tunnels carried 192.168.10.0/24 all along; only the DNS subnet was missing."
```

## Part 2 — An outbound endpoint and a forwarding rule

**Why.** The road exists; now the resolver needs a reason and a door. The reason is a rule: "names under `corp.example` go to `192.168.20.53`". The door is the outbound endpoint: forwarded queries leave from addresses in your subnets, which your routes and firewalls can handle.

**How.** Three resources, plus a security group:

- `aws_security_group` `dns-out`, in `vpc-app`: two `egress` blocks, UDP and TCP, `from_port` and `to_port` 53, to `cidr_blocks = ["192.168.20.53/32"]`. DNS uses UDP for most queries and TCP for answers too large for UDP, so AWS asks for both.
- `aws_route53_resolver_endpoint` `out`: `direction = "OUTBOUND"`, the `security_group_ids` list, a `name` (`out-app`, the name `cloud-show` prints), and one `ip_address` block per address, each with the `subnet_id` it lives in and the fixed `ip` you choose. Without `ip`, the provider lets AWS pick an address in the subnet (Terraform AWS provider, *aws_route53_resolver_endpoint*).
- `aws_route53_resolver_rule` `corp`: `domain_name = "corp.example"`, `rule_type = "FORWARD"`, the `resolver_endpoint_id` to send from, and a `target_ip` block per server, with `ip` and an optional `port` that defaults to 53 (Terraform AWS provider, *aws_route53_resolver_rule*).
- `aws_route53_resolver_rule_association` `corp_app`: the `resolver_rule_id` and the `vpc_id` it applies to (Terraform AWS provider, *aws_route53_resolver_rule_association*).

A rule does nothing until it is associated.

```show
title: "A forwarded query, through the outbound endpoint"
text: "Simulated: app1 asks for db.corp.example after the rule corp is associated with vpc-app, before dcdns lets the endpoint in."
simplifies: "The resolver and the outbound endpoint are two boxes on one node in the lab (rsa); the VPC router, the transit gateway and the VPN are one link. Which endpoint address sends a query is drawn as one of the two."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1 10.20.1.10"}
    res: {at: [300, 160], kind: server, label: "resolver 10.20.0.2"}
    out: {at: [540, 160], kind: router, label: "out-app .2.20 / .3.20"}
    dcdns: {at: [880, 160], kind: server, label: "dcdns 192.168.20.53"}
    pub: {at: [300, 20], kind: cloud, label: "pubdns"}
  links: [app1-res, res-out, {out-dcdns: VPN}, res-pub]
tables:
  "rules on vpc-app":
    columns: [domain, type, target]
    rows:
      - [".", "recursive (Internet Resolver)", "public DNS"]
simulate:
  - caption: "Before Task 2: no rule covers corp.example, so the Internet Resolver rule applies and the resolver asks public DNS, which answers NXDOMAIN."
    send: [{path: [app1, res, pub], label: "A db.corp.example?"}, {path: [pub, res, app1], label: NXDOMAIN, color: "#c92a2a", at: 1.6}]
  - caption: "Task 2 adds the forwarding rule corp, sent from the outbound endpoint out-app, and associates it with vpc-app."
    tables: {"rules on vpc-app": {set: [["corp.example", "forward", "192.168.20.53 via out-app"]]}}
  - caption: "Now db.corp.example matches corp.example. The resolver forwards the query from one of the endpoint's addresses, across the VPN, to dcdns."
    send: [{path: [app1, res, out, dcdns], label: "from 10.20.2.20"}]
  - caption: "dcdns doesn't allow 10.20.2.20 to ask, so it answers REFUSED. The resolver has no answer for app1: the lookup fails."
    send: [{path: [dcdns, out, res], label: REFUSED, color: "#c92a2a"}, {from: res, to: app1, label: "no answer", color: "#c92a2a", at: 1.6}]
```

**Predict.** After Task 2, but before you touch `dcdns`, what will `tcpdump` on `dcdns` show for `app1`'s lookup of `db.corp.example`: which source address, and which reply?

**Task 2.** On `ctl`, write `/root/cloud/resolver.tf` with the security group `dns-out`, the outbound endpoint `out-app` on `10.20.2.20` (subnet `res-a`) and `10.20.3.20` (subnet `res-b`), the forwarding rule `corp` for `corp.example` to `192.168.20.53`, and its association with `vpc-app`. Apply.

```bash on:ctl
cat > /root/cloud/resolver.tf <<'TF'
# The outbound endpoint's security group: DNS out to the data center's server, over UDP and TCP
resource "aws_security_group" "dns_out" {
  name   = "dns-out"
  vpc_id = aws_vpc.app.id
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["192.168.20.53/32"]
  }
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
}

# Queries the VPC resolver forwards leave from these two addresses, one per availability zone
resource "aws_route53_resolver_endpoint" "out" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "out-app"
  direction          = "OUTBOUND"
  security_group_ids = [aws_security_group.dns_out.id]
  ip_address {
    subnet_id = aws_subnet.res_a.id
    ip        = "10.20.2.20"
  }
  ip_address {
    subnet_id = aws_subnet.res_b.id
    ip        = "10.20.3.20"
  }
}

# corp.example and every name under it go to the data center's server
resource "aws_route53_resolver_rule" "corp" {
  name                 = "corp"
  domain_name          = "corp.example"
  rule_type            = "FORWARD"
  resolver_endpoint_id = aws_route53_resolver_endpoint.out.id
  target_ip {
    ip = "192.168.20.53"
  }
}

resource "aws_route53_resolver_rule_association" "corp_app" {
  resolver_rule_id = aws_route53_resolver_rule.corp.id
  vpc_id           = aws_vpc.app.id
}
TF
cd /root/cloud && tofu apply
```

The plan adds four resources; type `yes`. OpenTofu creates them in the order the references require.

```bash on:ctl
cloud-show dns
```

```text
zone cloud.corp.example. VBGZGN4X59K884FL7D42BO private, associated with vpc-app, vpc-data
  api.cloud.corp.example. A 10.20.1.10
zone example.com. T2CIG72EBK8ET4KGAPPFZ3 private, associated with vpc-app
  portal.example.com. A 10.20.1.10
  www.example.com. A 203.0.113.81
endpoint out-app rslvr-out-068cc70830a2d091a outbound in vpc-app: 10.20.2.20, 10.20.3.20
rule corp forward corp.example. -> 192.168.20.53, associated with vpc-app
```

The zones are the earlier labs'; your identifiers differ. Now watch `dcdns` in a second terminal while `app1` asks:

```bash on:dcdns
timeout 20 tcpdump -c 4 -ni eth1 udp port 53
```

```bash on:app1
dig db.corp.example
```

```text
03:25:04.652715 IP 10.20.2.20.40482 > 192.168.20.53.53: 41977+ [1au] A? db.corp.example. (44)
03:25:04.652781 IP 192.168.20.53.53 > 10.20.2.20.40482: 41977 Refused- [0q] 0/0/0 (12)
03:25:04.653396 IP 10.20.3.20.45761 > 192.168.20.53.53: 35875+ [1au] A? db.corp.example. (44)
03:25:04.653431 IP 192.168.20.53.53 > 10.20.3.20.45761: 35875 Refused- [0q] 0/0/0 (12)
```

```show
title: "The forwarded query on dcdns's link, live"
text: "Live. Run dig db.corp.example on app1, or the test Task 3: app1 gets 192.168.10.20 for db.corp.example: the query arrives on dcdns's eth1 from an endpoint address, and dcdns's answer goes back (Refused until Task 3, the answer after it)."
live:
  link: dcdns:eth1
  filter: udp port 53
  label: DNS
  color: "#1c7ed6"
  after: 2
```

The resolver tried both endpoint addresses, `10.20.2.20` and then `10.20.3.20`, and got `Refused` from each; yours may differ in order, ports and query IDs. On `app1`, `dig` shows an error status, SERVFAIL (server failure), instead of an answer.

### What happened

The answer to the Predict: the query arrives from an endpoint address, `10.20.2.20` or `10.20.3.20`, never from `app1`'s `10.20.1.10`, and `dcdns` replies `Refused`. The resolver followed the rule: `db.corp.example` matched `corp.example`, the more specific rule beat the Internet Resolver rule, and the rule named `out-app` as its door. The query then left by `rt-app` and `tgw-rt`, the route Task 1 made.

The resolver can't pass a refusal on as an answer, so `app1` gets a failure. The leg that failed is leg 4 of the path table: the server's own access policy, which no cloud setting can change. Notice too that `vpc-data` is untouched: the rule is associated with `vpc-app` only, so `db1` still gets NXDOMAIN for `db.corp.example`.

```quiz
question: "You created the rule corp but forgot the aws_route53_resolver_rule_association. What does app1 get for db.corp.example?"
choices:
  - text: "NXDOMAIN, from public DNS: the rule isn't on for vpc-app, so the Internet Resolver rule applies"
    correct: true
    why: "Rules apply only to the VPCs they are associated with."
  - text: "The data center's answer, since the rule names its outbound endpoint in vpc-app"
    why: "The endpoint's VPC doesn't turn a rule on; the association does."
  - text: "SERVFAIL, because the rule has no VPC"
    why: "An unassociated rule is simply unused; the name is resolved as if it didn't exist."
```

## Part 3 — The data center decides who may ask

**Why.** `dcdns` is Kestrel's server, outside any cloud API, and it refuses strangers. That is the right default: an open resolver answers anyone who can reach it, and can be used to flood others with answers. Let in exactly the two addresses the cloud's queries come from, and nothing else.

**How.** On `dcdns`, Unbound reads its main file and then every file in `/etc/unbound/conf.d/`, through its `include:` line. A new file with a `server:` clause and two `access-control` lines adds the endpoint's addresses as `/32`s, one host each. `unbound-control reload` makes the running Unbound read its configuration again; it also empties its cache. `-c /etc/unbound/unbound.conf` tells `unbound-control` which configuration names the control interface.

**Predict.** After Task 3, `app1` asks for `db.corp.example` twice in a row. Does `dcdns`'s log show one query or two, and from which address?

**Task 3.** On `dcdns`, allow the outbound endpoint's two addresses to ask, in a file of their own under `/etc/unbound/conf.d/`, and reload Unbound.

```bash on:dcdns
cat > /etc/unbound/conf.d/cloud-outbound.conf <<'CONF'
server:
  # vpc-app's outbound resolver endpoint (out-app), one address per zone
  access-control: 10.20.2.20/32 allow
  access-control: 10.20.3.20/32 allow
CONF
unbound-control -c /etc/unbound/unbound.conf reload
```

```bash on:app1
dig +short db.corp.example
dig +short db.corp.example
```

```text
192.168.10.20
192.168.10.20
```

```bash on:dcdns
tail -n 3 /var/log/unbound.log
```

```text
[1798169157] unbound[57:0] info: 10.20.2.20 db.corp.example. A IN
```

The log line is trimmed to the one that matters; the number in brackets is the time.

```show
title: "Allowed in, answered, cached"
text: "Simulated: app1 asks for db.corp.example twice after dcdns allows the endpoint's addresses."
simplifies: "NSD behind Unbound on dcdns is one box; the VPN path is one link. The resolver's cache is a table."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1"}
    res: {at: [300, 160], kind: server, label: "vpc-app resolver"}
    out: {at: [540, 160], kind: router, label: "out-app"}
    dcdns: {at: [880, 160], kind: server, label: "dcdns: Unbound + NSD"}
  links: [app1-res, res-out, {out-dcdns: VPN}]
tables:
  "dcdns access-control":
    columns: [block, action]
    rows:
      - [127.0.0.0/8, allow]
      - [192.168.0.0/16, allow]
      - ["everything else", "refuse (default)"]
  "resolver cache":
    columns: [name, answer]
    rows: []
simulate:
  - caption: "Task 3 adds the endpoint's two addresses to dcdns's list and reloads Unbound."
    tables: {"dcdns access-control": {set: [["10.20.2.20/32", allow], ["10.20.3.20/32", allow]]}}
  - caption: "app1 asks. The rule sends the query out of the endpoint; dcdns now accepts it, asks NSD for its own zone corp.example, and logs one line."
    send: [{path: [app1, res, out, dcdns], label: "A db.corp.example?"}]
  - caption: "The answer comes back the same way, and the VPC resolver keeps it for its TTL."
    send: [{path: [dcdns, out, res, app1], label: "192.168.10.20", color: "#2b8a3e"}]
    tables: {"resolver cache": {set: [["db.corp.example", "192.168.10.20"]]}}
  - caption: "The second lookup is answered from the resolver's cache. Nothing crosses the VPN, and dcdns logs nothing new."
    send: [{from: app1, to: res, label: "A db?"}, {from: res, to: app1, label: "192.168.10.20 (cached)", color: "#2b8a3e", at: 0.9}]
```

### What happened

Every leg of the path now works, and `app1` gets the data center's answer. The answer to the Predict: one log line, from an endpoint address. The VPC resolver cached the answer for its time to live (TTL), 300 seconds in `dcdns`'s zone (the lab's value), so the second lookup never left the cloud.

The access list is as narrow as it can be: two `/32`s, not `10.20.0.0/16`. A VM that tries `dcdns` directly, as `app1` did in Part 1, is still refused: the only way in from the cloud is through the resolver and its rules, which you control in code.

**Measure it.** Open the **Viewer** and its **Experiments** tab. Set **The VPC resolver's cache** to *Emptied first* and press **▶ Run**: `app1` asks for `db.corp.example` five times, one second apart, and the tiles show the first answer's time against the four after it. Pin that run, set **Delay on the data center's DNS link** to 100 ms, and run again. Which of the five lookups pays for the delay, and why only that one? The **DNS** mode of the same tab draws each lookup as a ladder, hop by hop.

```quiz
question: "A colleague suggests allowing 10.0.0.0/8 on dcdns, 'so any VPC can use it'. Why are the two /32s better?"
choices:
  - text: "Only the outbound endpoint's addresses send forwarded queries; anything else asking from the cloud bypasses the rules you manage"
    correct: true
    why: "The resolver sends every forwarded query from the endpoint, so the endpoint's addresses are all dcdns needs to allow."
  - text: "Unbound accepts at most two access-control lines per file"
    why: "There is no such limit; the point is who should be able to ask."
  - text: "A /8 would also let in the Internet"
    why: "10.0.0.0/8 is private address space; the risk is VMs bypassing the resolver, not the Internet."
```

## Part 4 — Keeping a subdomain at home: the system rule

**Why.** The forwarding rule covers `corp.example` and every name under it, including `cloud.corp.example`, the private zone you made in the first lab of this series. Check what `app1` gets for the cloud's own API name now:

```bash on:app1
dig api.cloud.corp.example
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 38729
```

```bash on:dcdns
tail -n 2 /var/log/unbound.log
```

```text
[1798169159] unbound[57:0] info: 10.20.2.20 api.cloud.corp.example. A IN
```

The log is trimmed to this name's line. The query went to the data center, which has no such name. The private zone is still associated with `vpc-app`; it simply wasn't asked.

**How.** AWS's fix is a **system rule**: a rule with a domain name and no target, which makes the VPC resolver resolve that subdomain itself, overriding the forwarding rule for it (Route 53, *Using rules to control which queries are forwarded*). AWS's example is exactly this shape: forward `example.com`, keep `acme.example.com`.

For `api.cloud.corp.example`, both rules match; `cloud.corp.example` is more specific, so it wins, and "resolve it here" means the private zone answers.

In OpenTofu it is an `aws_route53_resolver_rule` with `rule_type = "SYSTEM"`, a `domain_name` and a `name`, but no `resolver_endpoint_id` and no `target_ip`, which only forwarding rules take. Like any rule, it needs an association.

```show
title: "Two rules, one name"
text: "Simulated: app1 asks for api.cloud.corp.example with only the forwarding rule corp, then with the system rule cloud added."
simplifies: "The resolver, its private zones and the outbound endpoint are three boxes; the VPN is one link."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1"}
    res: {at: [320, 160], kind: server, label: "vpc-app resolver"}
    pz: {at: [320, 340], kind: server, label: "zone cloud.corp.example"}
    out: {at: [580, 160], kind: router, label: "out-app"}
    dcdns: {at: [880, 160], kind: server, label: "dcdns 192.168.20.53"}
  links: [app1-res, res-pz, res-out, {out-dcdns: VPN}]
tables:
  "rules on vpc-app":
    columns: [domain, type, target]
    rows:
      - [corp.example, forward, 192.168.20.53]
simulate:
  - caption: "With only the corp rule, api.cloud.corp.example matches corp.example, so the resolver forwards it, although a private zone cloud.corp.example is associated."
    send: [{path: [app1, res, out, dcdns], label: "A api.cloud…?"}]
  - caption: "dcdns has no such name in corp.example and answers NXDOMAIN. The cloud's own name is lost inside the cloud."
    send: [{path: [dcdns, out, res, app1], label: NXDOMAIN, color: "#c92a2a"}]
  - caption: "Task 4 adds the system rule cloud for cloud.corp.example and associates it with vpc-app."
    tables: {"rules on vpc-app": {set: [["cloud.corp.example", "system", "the VPC resolver"]]}}
  - caption: "Both rules match; cloud.corp.example is the more specific, and it says 'resolve it here'. The private zone answers, and nothing crosses the VPN."
    send: [{from: app1, to: res, label: "A api.cloud…?"}, {from: res, to: pz, label: lookup, at: 0.8}, {path: [pz, res, app1], label: "10.20.1.10", color: "#2b8a3e", at: 1.6}]
  - caption: "db.corp.example matches only corp.example and still goes to the data center: the system rule carved out one subdomain, not the whole domain."
    send: [{path: [app1, res, out, dcdns], label: "A db.corp.example?"}, {path: [dcdns, out, res, app1], label: "192.168.10.20", color: "#2b8a3e", at: 2.2}]
```

**Predict.** After Task 4, `db1` in `vpc-data` asks for `api.cloud.corp.example` and for `db.corp.example`. What does it get for each, and why didn't Part 4 change either answer?

**Task 4.** On `ctl`, write `/root/cloud/system-rule.tf` with a system rule `cloud` for `cloud.corp.example`, associate it with `vpc-app`, and apply.

```bash on:ctl
cat > /root/cloud/system-rule.tf <<'TF'
# cloud.corp.example is the cloud's own (the private zone): resolve it here, don't forward it
resource "aws_route53_resolver_rule" "cloud" {
  name        = "cloud"
  domain_name = "cloud.corp.example"
  rule_type   = "SYSTEM"
}

resource "aws_route53_resolver_rule_association" "cloud_app" {
  resolver_rule_id = aws_route53_resolver_rule.cloud.id
  vpc_id           = aws_vpc.app.id
}
TF
cd /root/cloud && tofu apply
```

The plan adds two resources; type `yes`. Then:

```bash on:ctl
cloud-show dns
```

```text
zone cloud.corp.example. VBGZGN4X59K884FL7D42BO private, associated with vpc-app, vpc-data
  api.cloud.corp.example. A 10.20.1.10
zone example.com. T2CIG72EBK8ET4KGAPPFZ3 private, associated with vpc-app
  portal.example.com. A 10.20.1.10
  www.example.com. A 203.0.113.81
endpoint out-app rslvr-out-068cc70830a2d091a outbound in vpc-app: 10.20.2.20, 10.20.3.20
rule cloud system cloud.corp.example., associated with vpc-app
rule corp forward corp.example. -> 192.168.20.53, associated with vpc-app
```

```bash on:app1
dig +short api.cloud.corp.example
dig +short db.corp.example
```

```text
10.20.1.10
192.168.10.20
```

### What happened

The system rule took `cloud.corp.example` back from the forwarding rule, and the private zone answered again; `db.corp.example` still goes to the data center. Each name went where its most specific rule sent it. `dcdns`'s log has no new line for `api.cloud.corp.example`: the query never left the cloud.

The answer to the Predict: `db1` gets `10.20.1.10` for `api.cloud.corp.example` and NXDOMAIN for `db.corp.example`, exactly as before this lab. Both rules are associated with `vpc-app` only, so `vpc-data`'s resolver has neither: it answers the private zone, which is associated with it, and resolves `corp.example` publicly.

Giving `vpc-data` the data center's names would take associations of both rules with it.

> **Think about it:** AWS says a rule takes precedence over a private zone of the same name. Is a private zone for a *subdomain* of a forwarded domain the same case? This lab follows the reading that rules come first; Azure and Google Cloud, below, document a different order.

<details class="deeper"><summary>Going deeper: how the lab's Unbound picks the closest rule, and what AWS does and doesn't say</summary>

**In the lab.** `cloudsync` gives the VPC's resolver one `forward-zone` per name that has a rule or a zone, each pointing at whatever wins for that name: here `corp.example.` to `out-app`'s Unbound, and `cloud.corp.example.` to the instance that holds the private zones. For a query, Unbound uses the forward zone whose name encloses the query's name most closely, so `api.cloud.corp.example` takes `cloud.corp.example.`.

`unbound.conf(5)` states that "closest name" rule for authority zones, not in so many words for forward zones; PYITE's platform tests check it for forward zones, and `dns.txt` on `api` prints the decision for every name, so you can see it in the lab rather than take it on trust.

**In AWS.** Three facts are documented:

- The most specific rule wins (Route 53, *Resolving DNS queries between VPCs and your network*).
- A rule beats a private hosted zone *of the same name* (Route 53, *Considerations when working with a private hosted zone*).
- A system rule hands a subdomain back to the resolver (Route 53, *Using rules to control which queries are forwarded*).

What AWS doesn't spell out is a private zone for a *subdomain* of a forwarded domain, with no system rule. The lab treats rules first; to be safe in a real account, write the system rule anyway: then every reading gives the same answer.

</details>

```quiz
question: "Why does the system rule need no outbound endpoint and no target?"
choices:
  - text: "It forwards nothing: it tells the VPC resolver to resolve the subdomain itself, from private zones or the Internet"
    correct: true
    why: "resolver_endpoint_id and target_ip are for FORWARD rules only; a SYSTEM rule hands the name back to the resolver."
  - text: "It inherits the corp rule's endpoint and target"
    why: "It overrides the corp rule for its subdomain; nothing is inherited."
  - text: "OpenTofu fills them in from the private zone"
    why: "A rule doesn't refer to a zone at all; the resolver finds the zone on its own once no forwarding rule wins."
```

```quiz
question: "Kestrel adds a forwarding rule for '.' (every name) to dcdns, associated with vpc-app. Which of these does app1 still resolve without dcdns?"
choices:
  - text: "api.cloud.corp.example, because of the more specific system rule, plus the AWS names the resolver never forwards"
    correct: true
    why: "The most specific rule still wins, and AWS keeps some of its own domains local even with a '.' rule."
  - text: "Every name, because '.' is the least specific rule"
    why: "Least specific means it loses to any other matching rule, but it matches every name no other rule covers."
  - text: "Only names in example.com, the private zone"
    why: "A forwarding rule beats the private zone; only a system rule, or AWS's own autodefined rules, keep names local."
```

## Part 5 — A security group change, and a timeout

**Why.** Security review SEC-0412 changes `dns-out` for DNS over Hypertext Transfer Protocol Secure (HTTPS), called DoH, and forwarding stops. Find where; fix it in code.

**How.** The change is an OpenTofu override file: its `egress` blocks replace *all* of the group's `egress` blocks in `resolver.tf` (OpenTofu, *Override Files*). `tofu state show ADDRESS` prints a resource as last applied, after that merge.

<details class="deeper"><summary>Going deeper: what AWS requires of the group, and why the fix is in its rules</summary>

The outbound endpoint's security group must have outbound rules allowing TCP and UDP on the port your DNS servers use, and you can't change an endpoint's security groups after you create it (Route 53, *Values that you specify when you create or edit outbound endpoints*): a fix changes the group's rules, not the group.

An outbound endpoint can forward with DoH, but only when its protocol is set to DoH; with none set, as `out-app` has, it uses Do53, plain DNS on port 53 (Route 53, *Considerations when creating inbound and outbound endpoints*).

An override file is any file whose name ends in `_override.tf`; OpenTofu loads it after the others and merges its blocks into the resource of the same name, and block types the override doesn't name stay as they were (OpenTofu, *Override Files*).

</details>

```show
title: "Refused or never answered"
text: "Simulated: app1 asks for a data center name before Task 3 (dcdns refuses the endpoint) and after Task 5 (dns-out has no rule for port 53)."
simplifies: "The resolver and the outbound endpoint are one box (rsa); vra stands for the VPC where the endpoint's security group applies; the transit gateway and the VPN are one link."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1"}
    rsa: {at: [280, 160], kind: server, label: "resolver + out-app"}
    vra: {at: [520, 160], kind: router, label: "dns-out (vra)"}
    dcdns: {at: [820, 160], kind: server, label: "dcdns"}
  links: [app1-rsa, rsa-vra, {vra-dcdns: VPN}]
simulate:
  - caption: "Before Task 3: the query reaches dcdns, which answers REFUSED at once. An answer, even a refusal, means the path works."
    send: [{path: [app1, rsa, vra, dcdns], label: "A db.corp.example?"}, {path: [dcdns, vra, rsa], label: REFUSED, color: "#c92a2a", at: 2.2}]
  - caption: "After Task 5: dns-out allows only TCP 443. The query from 10.20.2.20 to port 53 matches no outbound rule and is dropped where it leaves the endpoint."
    send: [{path: [app1, rsa, vra], label: "from 10.20.2.20", color: "#c92a2a"}]
  - caption: "The resolver tries the other address and tries again; nothing comes back. app1's dig times out, and in the end gets SERVFAIL; dcdns sees nothing at all."
    send: [{path: [rsa, vra], label: "from 10.20.3.20", color: "#c92a2a"}, {from: rsa, to: app1, label: "no answer", color: "#c92a2a", at: 1.6}]
```

**Predict.** After Task 5, what do `dig` on `app1` and `tcpdump` on `dcdns` show for a new name under `corp.example`?

**Task 5.** On `ctl`, write the security team's file `/root/cloud/dns-out_override.tf` as the change request has it, and apply.

```bash on:ctl
cat > /root/cloud/dns-out_override.tf <<'TF'
# Security review SEC-0412: outbound endpoint traffic encrypted from now on (DNS over HTTPS, TCP 443)
resource "aws_security_group" "dns_out" {
  egress {
    description = "DNS over HTTPS to dcdns, the data center DNS server"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
}
TF
cd /root/cloud && tofu apply
```

The plan changes one resource; type `yes`. `$(date +%s)`, the time in seconds, makes a name no cache holds.

```bash on:dcdns
timeout 20 tcpdump -c 4 -ni eth1 udp port 53
```

```bash on:app1
dig "check$(date +%s).corp.example" A
```

```text
;; communications error to 10.20.0.2#53: timed out
;; communications error to 10.20.0.2#53: timed out
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 1474
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
;; Query time: 1688 msec
;; SERVER: 10.20.0.2#53(10.20.0.2) (UDP)
```

(Trimmed.) The third try got SERVFAIL. On `dcdns`:

```text
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes

0 packets captured
```

No query reached `dcdns`, so look at the path, starting with the endpoint's own security group:

```bash on:ctl
cd /root/cloud && tofu state show aws_security_group.dns_out
```

```text
    egress                 = [
        {
            cidr_blocks      = [
                "192.168.20.53/32",
            ]
            description      = "DNS over HTTPS to dcdns, the data center DNS server"
            from_port        = 443
            ipv6_cidr_blocks = []
            prefix_list_ids  = []
            protocol         = "tcp"
            security_groups  = []
            self             = false
            to_port          = 443
        },
    ]
```

(Trimmed to the rules.)

One rule, TCP 443: the override replaced both of Task 2's.

**Task 6.** On `ctl`, fix `/root/cloud/dns-out_override.tf` so `dns-out` allows UDP and TCP 53 to `192.168.20.53` again, keeping the HTTPS rule. Apply, and ask again.

```bash on:ctl
cat > /root/cloud/dns-out_override.tf <<'TF'
# Security review SEC-0412, corrected: the endpoint speaks DNS over port 53 (Do53), so the group keeps UDP and TCP 53;
# the HTTPS rule stays for a later move to DNS over HTTPS
resource "aws_security_group" "dns_out" {
  egress {
    description = "DNS to dcdns, the data center DNS server, UDP"
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["192.168.20.53/32"]
  }
  egress {
    description = "DNS to dcdns, the data center DNS server, TCP"
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
  egress {
    description = "DNS over HTTPS to dcdns, the data center DNS server"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
}
TF
cd /root/cloud && tofu apply
```

```bash on:app1
dig "check$(date +%s).corp.example" A | grep status
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 536
```

### What happened

The answer to the Predict: timeouts, then SERVFAIL; `dcdns` saw nothing. In Part 2 the query arrived and `dcdns` refused it; here it never left the VPC. With the rules back, an NXDOMAIN from the data center proves the path works. The lab filters on `vra`:

```bash on:vra
nft list table ip r53out
```

```text
table ip r53out {
	chain forward {
		type filter hook forward priority filter - 5; policy accept;
		iifname "eth6" ct state established,related accept
		iifname "eth6" ip saddr { 10.20.2.20, 10.20.3.20 } ip daddr 192.168.20.53 tcp dport 443 accept comment "out-app: dns-out TCP 443 to 192.168.20.53/32"
		iifname "eth6" ip saddr { 10.20.2.20, 10.20.3.20 } ip daddr 192.168.20.53 udp dport 53 accept comment "out-app: dns-out UDP 53 to 192.168.20.53/32"
		iifname "eth6" ip saddr { 10.20.2.20, 10.20.3.20 } ip daddr 192.168.20.53 tcp dport 53 accept comment "out-app: dns-out TCP 53 to 192.168.20.53/32"
		iifname "eth6" ip saddr { 10.20.2.20, 10.20.3.20 } counter packets 0 bytes 0 drop comment "out-app: no security group rule allows it"
	}
}
```

Before Task 6 the drop had counted 28 packets.

```quiz
question: "Forwarded lookups suddenly time out. tcpdump on the data center's DNS server shows no queries from the endpoint's addresses. Which do you check first?"
choices:
  - text: "The outbound endpoint's security group, its outbound rules for UDP and TCP 53 to the target"
    correct: true
    why: "Nothing arrived, so the query was stopped on the way; the endpoint's own group is the first filter, and AWS requires those outbound rules."
  - text: "The data center server's access-control lines"
    why: "A server that refuses still answers REFUSED, and tcpdump would show the query arriving."
  - text: "The rule's association with the VPC"
    why: "Without an association the name would go to the Internet Resolver rule and come back NXDOMAIN, not time out."
```

## Three clouds compared

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| where forwarded queries leave | an outbound endpoint: one network interface per address, two or more in different Availability Zones; its security group allows outbound TCP and UDP 53 | an outbound endpoint in a dedicated subnet (`/28` to `/24`), delegated to `Microsoft.Network/dnsResolvers` | from `35.199.192.0/19`, a range shared by all customers; your network needs a route for it back through the VPN or Interconnect, and the target must reply from its own address | `out-app` on `rsa`: `10.20.2.20`, `10.20.3.20` |
| the rules | forwarding rules, each naming its outbound endpoint, associated with VPCs | a DNS forwarding ruleset of up to 1,000 rules, linked to up to 500 virtual networks (VNets) in its region | a forwarding zone, a kind of private zone, authorized for VPC networks | `corp`, `cloud` |
| several rules match | the most specific rule | the longest suffix | the longest suffix matching zone | the most specific rule |
| a private zone under a forwarded domain | a rule takes precedence over a private zone; a system rule keeps a subdomain with the VPC resolver | private zones linked to the VNet are consulted first, then the ruleset; no system-rule type, and `168.63.129.16` can't be a rule's target | a forwarding zone is a private zone, so the longer suffix wins: a private zone `cloud.corp.example` beats a forwarding zone `corp.example` | rules first, then the system rule (Part 4) |
| what the data center allows | the endpoint's addresses | the outbound endpoint's subnet: the endpoint is associated with a dedicated subnet but, unlike an inbound endpoint, isn't given an address of its own | TCP and UDP 53 from `35.199.192.0/19` | two `/32`s on `dcdns` |

## Summary

- A forwarded query needs every leg of its path: a rule for the name, an endpoint to leave from, routes both ways, and a server that accepts the asker.
- You announced the data center's DNS subnet over the VPN, and the first direct query changed from a timeout to a refusal, which proved that the path worked.
- You built an outbound endpoint and a forwarding rule; the data center sees queries from the endpoint's addresses, never from the VM.
- A rule does nothing until it is associated with a VPC, and it covers its domain and every subdomain.
- You allowed only the endpoint's two addresses on the data center's DNS server, so VMs can't go around the rules.
- The forwarding rule also took away a private zone under the same domain; a more specific system rule gave the name back to the VPC resolver.
- You broke and repaired the endpoint's security group: blocked queries time out and never reach the server, while a refusing server still sends an answer.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Outbound endpoint | addresses in your VPC's subnets that forwarded queries leave from | Concepts for this lab |
| Forwarding rule | a domain name, the servers to ask and the outbound endpoint to use | Concepts for this lab |
| Rule association | what turns a rule on for one VPC | Concepts for this lab |
| System rule | a subdomain the VPC resolver answers itself although a forwarding rule covers its parent | Part 4 |
| Internet Resolver rule | the automatic rule that looks up names no other rule covers on the Internet | Concepts for this lab |
| Recursion Desired | the query bit that asks the server to pursue the query to its end | Concepts for this lab |
| Truncation | cutting a UDP answer that is too long and marking it, so that the asker retries over TCP | Concepts for this lab |
| Access control (Unbound) | the list of client address blocks the server answers; others are refused | Concepts for this lab |
| REFUSED | an answer from a server that got the query and won't serve this client | Part 1 |
| Override file | an OpenTofu file loaded last, whose blocks replace the same blocks of a resource | Part 5 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-dns-resolve-outbound-forwarding
```

## Security lens

- **A forwarding rule is a trust decision.** Every VM in an associated VPC now believes whatever `192.168.20.53` says about `corp.example`. Point rules only at servers you run, over the VPN or a private circuit, never at an address on the Internet.
- **Keep the server closed.** `dcdns` lets in two `/32`s. `tcpdump -ni eth1 udp port 53` shows refused queries too; a VM asking `dcdns` directly bypasses the rules you manage in code.
- **The security group is the endpoint's own filter.** `dns-out` allows DNS to one address only. Review changes to it against the protocol the endpoint really uses: Part 5's change stopped every forwarded name.
- **Announce only what the cloud needs.** After Task 1 the cloud reaches all of `192.168.20.0/24`, not just port 53 on `dcdns`: a firewall on `onprem1` should allow only DNS from the endpoint's addresses there.
- **Rules can hide names.** A forwarding rule silently took `cloud.corp.example` away from the cloud. Review a new rule against every private zone associated with the same VPCs before you associate it.

## Further consideration

<details class="deeper"><summary>Five questions to think about</summary>

1. `dcdns` is one server. What happens to every name under `corp.example` in the cloud when it is down, and what would a second `target_ip` change?
2. `vpc-data` has no path to the data center at all. If its VMs need `db.corp.example`, what would you associate, and which connection would its queries actually use?
3. The resolver caches the data center's answers for their TTL. When the database moves, how long can VMs keep the old address, and who controls that?
4. AWS lets you share rules with other accounts, and with them the outbound endpoint. When one team owns the endpoint and many teams use it, who should own the rules?
5. In the next lab the data center asks the cloud, through an inbound endpoint. Could a forwarding rule in the cloud and a forwarder in the data center ever send one name back and forth between them, and what would stop it?

</details>

## Background

**Before the endpoints and rules existed.** Outbound endpoints and forwarding rules arrived on November 19, 2018. In the
launch post Shaun Ray of Amazon Web Services (AWS) remembers names that had to resolve across the connection to his on-premises
environment: "Back then we needed to build DNS servers and provide forwarders to achieve this." The managed
pieces, he wrote, save "the overhead of managing, operating and maintaining additional DNS
infrastructure" ([Shaun Ray, AWS News Blog, 2018](https://aws.amazon.com/blogs/aws/new-amazon-route-53-resolver-for-hybrid-clouds/)).
The price, in the same post: queries the resolver answers inside the VPC stay free, while the endpoint's
network interfaces are billed by the hour and forwarded queries by the million.

**RFC 7766.** The RFC that made TCP a required part of DNS is by J. Dickinson, S. Dickinson, R. Bellis, A. Mankin and D.
Wessels, March 2016 ([RFC 7766](https://www.rfc-editor.org/rfc/rfc7766.html)).

## Reference

- [Route 53 Developer Guide, *How Resolver endpoints forward DNS queries from your VPCs to your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-vpc-to-network.html): the outbound endpoint, one network interface per address, the security group with outbound TCP and UDP 53, rules associated with VPCs (Concepts, Part 2, comparison)
- [Route 53 Developer Guide, *Values that you specify when you create or edit outbound endpoints*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-forwarding-outbound-queries-endpoint-values.html): the security group must have outbound rules allowing TCP and UDP on the DNS port, and can't be changed after the endpoint is made (Part 5)
- [OpenTofu, *Override Files*](https://opentofu.org/docs/language/files/override/): `_override.tf` files, loaded last, and nested blocks that replace all blocks of their type (Part 5)
- [Route 53 Developer Guide, *Using rules to control which queries are forwarded to your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-vpc-to-network-using-rules.html): forwarding rules cover a domain and its subdomains, system rules with the `example.com` and `acme.example.com` example, the Internet Resolver rule, the "." rule and the domains it doesn't forward (Concepts, Part 4)
- [Route 53 Developer Guide, *Resolving DNS queries between VPCs and your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-DSN-queries-to-vpc.html): the most specific rule wins (Concepts, comparison)
- [Route 53 Developer Guide, *Considerations when creating inbound and outbound endpoints*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-choose-vpc.html): two or more addresses in different Availability Zones, one outbound endpoint usually enough, Direct Connect, VPN or NAT gateway, each rule names its outbound endpoint, sharing rules shares the endpoint (Concepts, Further consideration)
- [Route 53 Developer Guide, *Considerations when working with a private hosted zone*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-considerations.html): a Resolver rule takes precedence over a private hosted zone of the same name (Concepts, Part 4)
- Terraform AWS provider: [*aws_route53_resolver_endpoint*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_resolver_endpoint.html.markdown) (`direction`, `ip_address`, `security_group_ids`, `name`); [*aws_route53_resolver_rule*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_resolver_rule.html.markdown) (`domain_name`, `rule_type`, `resolver_endpoint_id` and `target_ip` for `FORWARD` only, port 53 by default); [*aws_route53_resolver_rule_association*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_resolver_rule_association.html.markdown) (`resolver_rule_id`, `vpc_id`) (Parts 2 and 4)
- [Microsoft Learn, *Azure DNS Private Resolver overview*](https://learn.microsoft.com/en-us/azure/dns/dns-private-resolver-overview): the query order (linked private zones, then ruleset rules, longest suffix, then Azure DNS), the dedicated subnet, `/28` to `/24`, up to 1,000 rules per ruleset (comparison)
- [Microsoft Learn, *Azure DNS Private Resolver endpoints and rulesets*](https://learn.microsoft.com/en-us/azure/dns/private-resolver-endpoints-rulesets): rulesets linked to up to 500 VNets in one region, rule properties and states, `168.63.129.16` not allowed as a target (comparison)
- [Cloud DNS, *Forwarding zones*](https://docs.cloud.google.com/dns/docs/zones/forwarding-zones): the source range `35.199.192.0/19`, the route back from on-premises, replies from the target itself, targets over Cloud VPN or Cloud Interconnect (comparison)
- [Cloud DNS, *DNS zones overview*](https://docs.cloud.google.com/dns/docs/zones/zones-overview): a forwarding zone is a kind of private zone, overlapping zones, longest suffix matching (comparison)
- [Unbound, *unbound.conf(5)*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `access-control` actions and the refuse-by-default rule, `log-queries` (Concepts, Part 3); [*unbound-control(8)*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html): `reload` (Part 3)
- [FRRouting, *BGP*](https://docs.frrouting.org/en/latest/bgp.html): the `network` command (Part 1)
- [Cisco, *Configuring BGP* (Catalyst 9400, IOS XE 17.15)](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-15/configuration_guide/rtng/b_1715_rtng_9400_cg/configuring_bgp.html): `network ... mask` under `router bgp` (Part 1, other vendors)
- [Shaun Ray, *New – Amazon Route 53 Resolver for Hybrid Clouds*, AWS News Blog, November 19, 2018](https://aws.amazon.com/blogs/aws/new-amazon-route-53-resolver-for-hybrid-clouds/): DNS servers and forwarders before, the launch of endpoints and conditional forwarding rules, launch pricing (Background)
- [RFC 9499, *DNS Terminology*, P. Hoffman, K. Fujiwara, March 2024](https://www.rfc-editor.org/rfc/rfc9499.html): §6 "Forwarding" (Concepts)
- [RFC 1035, *Domain Names – Implementation and Specification*, P. Mockapetris, November 1987](https://www.rfc-editor.org/rfc/rfc1035.html): §4.1.1 Recursion Desired, §4.2.1 the 512-byte UDP limit and truncation (Concepts)
- [RFC 7766, *DNS Transport over TCP – Implementation Requirements*, J. Dickinson, S. Dickinson, R. Bellis, A. Mankin, D. Wessels, March 2016](https://www.rfc-editor.org/rfc/rfc7766.html): §1 TCP required, §5 recursive servers and forwarders must support TCP (Concepts)
