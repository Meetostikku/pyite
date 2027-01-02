# Network ACLs: stateless and ordered

## Introduction

**What it is.** A network access control list (network ACL) is a stateless filter on a subnet. Its rules are
numbered and checked in order, the first match decides, allow or deny, and every packet, replies included,
is judged on its own.

**The problem it solves.** Security groups sit on each interface, only allow, and are edited by the teams
that own the machines. A network ACL adds a second, independent line at the edge of the subnet that can
also deny. Amazon Web Services (AWS) describes it as defense in depth in case an instance is launched
without the correct security group (Concepts).

**Where it came from.** Network ACLs arrived on 14 March 2011, in the release that gave the Virtual Private Cloud (VPC) route tables, an internet gateway and security groups; a fold in the filters section of `platform-reading-cloud` tells where both filter layers came from.

**Where this lab fits.** This is the fifth lab of the series `platform-cloud-vpc` in the `cloud-foundations`
module. The security group `sg-app` from `platform-cloud-vpc-security-groups` stays in place, and the
comparison between the two filters is the point. Next comes `platform-cloud-vpc-load-balancers`.

## Before you start

- The previous lab of this series: a stateful security group in front of the app servers, which lets replies through on its own.
- The access list lesson: rules checked in order, where the first match decides.
- Transmission Control Protocol (TCP) ports: a client's temporary source port and a server's fixed port, and how a reply swaps them.

## Scenario

A security auditor asks for a second line of defense on the private subnet of the Virtual Private Cloud (VPC), independent of the security groups the app team edits. Amazon Web Services (AWS) offers one: a *network access control list* (network ACL) on the subnet. You write it the way you'd write a security group, and it breaks things in a way that teaches exactly how it differs.

| Subnet | `vrouter` ports | Existing controls |
|---|---|---|
| private `10.20.2.0/24` | `eth4` (`app1`), `eth5` (`app2`) | `sg-app`: Transmission Control Protocol (TCP) 8080 from `sg-web` |
| public `10.20.1.0/24` | `eth1`–`eth3` | none |

## Concepts for this lab

**Where a network ACL sits — and why AWS has both layers.** Security groups protect individual virtual machine (VM) interfaces, but they are allow-only, so they have no explicit deny rule. AWS describes network ACLs as an effective secondary control, for example to deny a specific subset of traffic, or as high-level subnet guard rails, and as defense in depth in case an instance is launched without the correct security group.

A network ACL is a second, stateless filter on the subnet boundary itself: a network ACL checks traffic entering the subnet from anywhere else, and traffic leaving it. Traffic between two VMs in the same subnet never crosses the boundary, so the ACL never sees it; the security groups on each interface still do.

**Stateless — what it buys us and what it costs.** AWS: network ACLs "are *stateless*, which means that information about previously sent or received traffic is not saved." Because a network ACL keeps no connection state, a rule that blocks traffic breaks existing connections right away, whereas a security group's tracked connections continue until they time out. The trade-off: every packet is judged alone, replies included. A security group admits a reply because it remembers the request, whereas a network ACL needs an explicit rule for the reply itself (AWS, security group connection tracking).

**What a reply looks like — and why ephemeral ranges vary.** The Internet Assigned Numbers Authority (IANA) divides the 16-bit port space into System Ports (0–1023), User Ports (1024–49151), and Dynamic or ephemeral ports (49152–65535), documented in Request for Comments (RFC) 6335 ([Section 6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6)). IANA never assigns ports 49152–65535, so they are free for local use as ephemeral ports.

When `web1` connects to `app1` on port 8080, `web1`'s kernel picks a temporary source port from its *ephemeral range*. On these Linux VMs it is:

```bash on:app1
sysctl net.ipv4.ip_local_port_range
```

```text
net.ipv4.ip_local_port_range = 32768	60999
```

The reply from `app1` therefore has source port 8080 and a destination port somewhere between 32768 and 60999. Other systems use other ranges (Windows uses 49152–65535, and the AWS Network Address Translation (NAT) gateway 1024–65535), which is why most network ACLs allow 1024–65535 for replies.

```figure
type: header
title: TCP ports of app1's reply to web1
fields:
  - {name: Source port, bits: 16, value: 8080, about: "the port web1 asked for"}
  - {name: Destination port, bits: 16, value: "32768-60999", highlight: true, about: "web1's ephemeral port: what an outbound ACL rule must allow"}
  - {name: Sequence number, bits: 32}
  - {name: Acknowledgment number, bits: 32}
```

**Numbered rules, first match wins, deny allowed.** A security group evaluates all its rules, but a network ACL evaluates its rules in ascending number order until one matches. Each rule carries a number from 1 to 32766, the lowest is checked first, and the first rule that matches decides, allow or deny.

AWS recommends numbering rules in increments (for example 10 or 100) so you can insert new rules later without renumbering the entire list. The last rule, `*`, denies everything and can't be removed. In nftables a chain does the same thing from top to bottom, so this lab writes the rule number in each rule's comment and keeps `rule *` at the bottom.

```mermaid
flowchart LR
  P["packet crossing<br/>the subnet boundary"] --> R100{"rule 100?"}
  R100 -->|match| A["allow"]
  R100 -->|no| R110{"rule 110?"}
  R110 -->|match| A
  R110 -->|no| D["rule *: deny"]
```

## Part 1 — A network ACL written like a security group

The first version allows what the app needs and nothing else: inbound TCP 8080 from the public subnet, outbound TCP 8080 to anywhere (the app servers call the Internet server on 8080).

**Predict.** After Task 1, does `web1` still get an answer from `app1:8080`? Does `app1` still get an answer from `inet:8080`? For each, which rule drops what?

```show
title: The stateless list drops the reply
text: Simulated, step by step. The same request a security group admitted, judged by a stateless network ACL.
start:
  ports:
    vrouter:eth4: {text: "ACL + sg-app", tone: info}
simulate:
  - caption: web1 sends a request with destination port 8080. Inbound rule 100 allows TCP 8080 from 10.20.1.0/24, and sg-app allows it too.
    send:
      - {path: [web1, vrouter, app1], label: "→ :8080", color: "#e8590c"}
  - caption: app1 replies with destination port web1's ephemeral port, somewhere in 32768-60999. Outbound rule 100 is about destination port 8080, so no rule matches until rule *.
    send:
      - {path: [app1, vrouter], label: "8080 → :ephemeral", color: "#c92a2a", drop: "rule *"}
  - caption: web1 waits and retransmits. The request keeps getting in; the reply never gets out. The connection times out.
    send:
      - {path: [web1, vrouter, app1], label: "→ :8080 again", color: "#e8590c"}
  - caption: After Task 2, outbound rule 110 allows destination ports 1024-65535, and the reply leaves.
    send:
      - {path: [app1, vrouter, web1], label: "8080 → :ephemeral", color: "#c2255c"}
    ports: {vrouter:eth4: {text: "rule 110 added", tone: ok}}
```

**Task 1.** On `vrouter`, build the private subnet's network ACL: a set of its ports, two numbered rule lists, and a base chain that runs before the security groups (priority `filter - 10`) and skips traffic that stays inside the subnet.

```bash on:vrouter
nft add set inet vpc private_ports '{ type ifname; elements = { "eth4", "eth5" }; }'
nft add chain inet vpc nacl_private_in
nft add rule inet vpc nacl_private_in ip saddr 10.20.1.0/24 tcp dport 8080 counter accept comment '"rule 100: TCP 8080 from the public subnet"'
nft add rule inet vpc nacl_private_in counter drop comment '"rule *: deny"'
nft add chain inet vpc nacl_private_out
nft add rule inet vpc nacl_private_out tcp dport 8080 counter accept comment '"rule 100: TCP 8080 to anywhere"'
nft add rule inet vpc nacl_private_out counter drop comment '"rule *: deny"'
nft add chain inet vpc nacl '{ type filter hook forward priority filter - 10; policy accept; }'
nft add rule inet vpc nacl iifname @private_ports oifname @private_ports accept comment '"inside the subnet: no ACL"'
nft add rule inet vpc nacl oifname @private_ports jump nacl_private_in
nft add rule inet vpc nacl iifname @private_ports jump nacl_private_out
```

```vendors
ios-xe:
  cmd: |
    ip access-list extended FROM-APPS
     permit tcp any any established
     deny ip any any
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html
junos:
  cmd: show firewall
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/example/firewall-filter-stateless-example-match-port-and-protocol.html
```
```bash on:web1
curl -s -m 3 http://10.20.2.10:8080/ || echo no answer
```

```bash on:app1
curl -s -m 3 http://203.0.113.10:8080/ || echo no answer
```

```text
no answer
no answer
```

Read which rule decided:

```bash on:vrouter
nft list chain inet vpc nacl_private_in
nft list chain inet vpc nacl_private_out
```

```text
table inet vpc {
	chain nacl_private_in {
		ip saddr 10.20.1.0/24 tcp dport 8080 counter packets 3 bytes 180 accept comment "rule 100: TCP 8080 from the public subnet"
		counter packets 7 bytes 420 drop comment "rule *: deny"
	}
}
table inet vpc {
	chain nacl_private_out {
		tcp dport 8080 counter packets 3 bytes 180 accept comment "rule 100: TCP 8080 to anywhere"
		counter packets 8 bytes 480 drop comment "rule *: deny"
	}
}
```

Your counts may differ by one or two: they depend on how many times each side retransmitted before `curl` gave up after 3 seconds.

```show
title: "Live: the reply that never gets out"
text: "Live: TCP on app1's link to vrouter, after Task 1. Start the card, then run web1 asks app1 for the app. The SYN arrives and app1 answers with a SYN-ACK, again and again: the reply leaves app1, and the network ACL drops it on its way out of the subnet."
live:
  link: app1:eth1
  filter: TCP
  after: 1
```

### What happened

Both requests got through their rule 100, and both replies died at `rule *`. `web1`'s request was allowed inbound; `app1`'s reply, outbound to an ephemeral port, matched nothing. `app1`'s request to `inet` was allowed outbound; `inet`'s reply, inbound with source port 8080 and an ephemeral destination port, matched nothing either. The security group would have let both replies through on its own. The network ACL is checked first and can't see that they are replies.

```quiz
question: "With the first network ACL, web1's request reaches app1, but no answer comes back. Why?"
choices:
  - text: "The ACL is stateless: app1's reply has an ephemeral destination port that no outbound rule allows, so rule * drops it"
    correct: true
    why: "Outbound rule 100 allows destination port 8080 only; the reply's destination port is web1's 32768-60999 client port."
  - text: "The security group drops the reply"
    why: "sg-app judges packets toward app1, and replies are established in conntrack anyway; the counters show rule * outbound dropped them."
  - text: "The request is dropped by inbound rule *"
    why: "The request matched inbound rule 100 (TCP 8080 from 10.20.1.0/24), so it was allowed; only the reply was lost."
```

## Part 2 — Rule 110: the replies

**Predict.** Rule 110 must let the replies out and in. What destination ports do the replies have in each direction, and what else will the rule let in that you didn't intend?

```show
title: Rule 110 opens both directions, and a little more
text: Simulated, step by step. A stateless list judges every packet on its own, in each direction.
start:
  ports:
    vrouter:eth4: {text: "in: 100, *  out: 100, *", tone: warn}
simulate:
  - caption: Before Task 2. web1's request has destination port 8080, so inbound rule 100 accepts it.
    send:
      - {path: [web1, vrouter, app1], label: "dport 8080", color: "#e8590c"}
  - caption: app1's reply has web1's ephemeral port (32768-60999) as its destination port. Outbound rule 100 only knows 8080, so rule * drops it.
    send:
      - {path: [app1, vrouter], label: "dport ephemeral", color: "#c92a2a", drop: "out: rule *"}
  - caption: The same happens the other way round. app1's request, destination inet on port 8080, may leave under outbound rule 100, but inet's reply has an ephemeral destination port, and inbound rule * drops it.
    send:
      - {path: [app1, vrouter, natgw], label: "dport 8080", color: "#e8590c"}
      - {path: [natgw, vrouter], label: "dport ephemeral", color: "#c92a2a", drop: "in: rule *"}
  - caption: Task 2 inserts rule 110, destination ports 1024-65535, before rule * in both lists.
    ports: {vrouter:eth4: {text: "in: 100, 110, *  out: 100, 110, *", tone: ok}}
  - caption: Both replies now match rule 110 and pass.
    send:
      - {path: [app1, vrouter, web1], label: "dport ephemeral", color: "#c2255c"}
      - {path: [natgw, vrouter, app1], label: "dport ephemeral", color: "#c2255c"}
  - caption: The price. Rule 110 doesn't know it was meant for replies, so a new connection with any destination port in that range gets past the network ACL too. Only sg-app still drops it.
    send:
      - {path: [web1, vrouter, app1], label: "dport 5000, new", color: "#c92a2a", drop: "sg-app: no rule"}
```

```show
title: The two numbered lists, packet by packet
text: vrouter's two rule lists for the private subnet as Tasks 1 and 2 build them, read for each packet the card above sends.
simplifies: The counters are the ones Part 1 printed after the failed curls; Part 2 printed none. The ports are from this lab's curl output; yours differ.
scene:
  type: table
  from: "platform-cloud-vpc-network-acls, nft list chain on vrouter (Part 1), curl on web1 and app1 (Part 2)"
tables:
  "inbound (nacl_private_in)":
    columns: [rule, match, action, packets in Part 1]
    rows:
      - ["100", "from 10.20.1.0/24, TCP to 8080", accept, "3"]
      - ["110", "(added in Task 2)", "", ""]
      - ["*", everything else, drop, "4"]
  "outbound (nacl_private_out)":
    columns: [rule, match, action, packets in Part 1]
    rows:
      - ["100", "TCP to port 8080", accept, "3"]
      - ["110", "(added in Task 2)", "", ""]
      - ["*", everything else, drop, "5"]
simulate:
  - caption: web1's request to app1 has destination port 8080 and comes from the public subnet, so inbound rule 100 is the first match.
    mark: {"inbound (nacl_private_in)": {"100": ok}}
  - caption: app1's reply goes to web1's ephemeral port, somewhere in 32768-60999. Outbound rule 100 knows only port 8080, so the first match is rule *, and it drops.
    mark: {"inbound (nacl_private_in)": {"100": null}, "outbound (nacl_private_out)": {"100": muted, "*": bad}}
  - caption: The other way round. app1's request to inet:8080 leaves under outbound rule 100, but inet's reply, to an ephemeral port, meets only inbound rule *.
    mark: {"outbound (nacl_private_out)": {"100": ok, "*": null}, "inbound (nacl_private_in)": {"100": muted, "*": bad}}
  - caption: Task 2 inserts rule 110 in both lists, just before rule *, the way a lower ACL number goes earlier.
    tables:
      "inbound (nacl_private_in)": {set: [["110", "TCP to 1024-65535, any source", accept, "-"]]}
      "outbound (nacl_private_out)": {set: [["110", "TCP to 1024-65535, anywhere", accept, "-"]]}
    mark: {"inbound (nacl_private_in)": {"100": null, "*": null, "110": info}, "outbound (nacl_private_out)": {"100": null, "110": info}}
  - caption: Both replies now match rule 110. This run's curls got answers on client ports 43322 (web1) and 56716 (app1, as inet saw it behind the NAT gateway).
    mark: {"inbound (nacl_private_in)": {"110": ok}, "outbound (nacl_private_out)": {"110": ok}}
  - caption: The price. Rule 110 can't tell a reply from a new connection, so a new connection from the Internet to app1 on 8080 skips rule 100 (wrong source) and matches 110. Only sg-app still stops it.
    mark: {"outbound (nacl_private_out)": {"110": null}, "inbound (nacl_private_in)": {"100": muted, "110": warn}}
```

**Task 2.** Insert rule 110 in both lists, before `rule *`: TCP to destination ports 1024–65535.

```bash on:vrouter
h=$(nft -a list chain inet vpc nacl_private_in | sed -n 's/.*rule \*.*# handle \([0-9]*\)/\1/p')
nft insert rule inet vpc nacl_private_in position $h tcp dport 1024-65535 counter accept comment '"rule 110: replies, TCP 1024-65535 from anywhere"'
h=$(nft -a list chain inet vpc nacl_private_out | sed -n 's/.*rule \*.*# handle \([0-9]*\)/\1/p')
nft insert rule inet vpc nacl_private_out position $h tcp dport 1024-65535 counter accept comment '"rule 110: replies, TCP 1024-65535 to anywhere"'
```

nftables numbers every rule with a *handle*; `insert … position <handle>` puts the new rule just before that one, the way a lower ACL number goes earlier. Test again:

```bash on:web1
curl -s http://10.20.2.10:8080/
```

```bash on:app1
curl -s http://203.0.113.10:8080/
```

```text
server=app1 client=10.20.1.10:59718 xff=-
server=inet client=198.51.100.20:56716 xff=-
```

The client ports are ephemeral, picked anew for each connection from the range above, so yours will differ.

### What happened

Both replies now match rule 110. Look at what rule 110 inbound really says, though: *any* TCP packet from *anywhere* to *any* port from 1024 up may enter the subnet. That includes 8080 itself from the Internet, and any database port. A stateless filter can't tell a reply from a new connection to a high port, so the network ACL is coarse by nature. That's why it is a second line: `sg-app` still drops a new connection to 8080 from anywhere but `sg-web`.

### What if you need ping?

`ping -c 1 -W 1 10.20.2.10` from `web1` fails, and fixing one layer isn't enough: the network ACL needs Internet Control Message Protocol (ICMP) rules in both directions, and `sg-app` needs an inbound ICMP rule. Two layers mean two places to open, which is the most common "I opened the port and it's still blocked" ticket in AWS.

```quiz
question: "Inbound rule 110 allows TCP to ports 1024-65535 from anywhere. What else does it let into the private subnet?"
choices:
  - text: "New connections from anywhere to any high port, 8080 included, because a stateless rule can't tell a reply from a request"
    correct: true
    why: "Only the ports are checked. The security group still stops those new connections, which is why the ACL is a second line."
  - text: "Nothing: the ACL checks that the packet is a reply"
    why: "A network ACL keeps no state, so it has nothing to check a reply against."
  - text: "Only traffic from the public subnet"
    why: "Rule 110 has no source restriction: it allows any source address."
```

## The real cloud against what we built

| | AWS network ACL | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Attached to | subnets (one ACL each) | no separate subnet ACL: a network security group (NSG) can be attached to a subnet, and it is stateful | none: firewall rules are network-wide | `vrouter`, `private_ports` |
| State | stateless | (stateful) | (stateful) | no `ct state` anywhere |
| Order | rule numbers 1–32766, lowest first, first match | — | — | chain order, number in the comment |
| Deny rules | yes | — | — | `drop` |
| Final rule | `*` deny, can't be removed | — | — | `counter drop` "rule *" |
| Default ACL | allows all in and out; a new custom ACL denies all | — | — | none until Task 1 |

Azure's network security group is its only list, and it is stateful; Google Cloud uses network-wide stateful firewall rules. AWS is the one major cloud with a stateless subnet list, which is why this lab is so AWS-shaped.

The `established` keyword of Cisco's Internetwork Operating System (IOS) is a middle way: still stateless, but it matches only TCP segments with the acknowledgment (ACK) or reset (RST) flag set, so a new connection (a bare synchronize, SYN, segment) to a high port is refused.

<details class="deeper"><summary>Going deeper: ephemeral ranges, rule limits and what a stateless list does to rule changes</summary>

The plain idea: because a network ACL remembers nothing, every reply needs its own rule, and the rule has to cover whatever port the *client's* operating system chose. AWS lists the ranges you will meet:

| Client | Ephemeral source ports |
|---|---|
| Many Linux kernels, including Amazon Linux | 32768–61000 (this lab's VMs report 32768–60999) |
| Windows through Windows Server 2003 | 1025–5000 |
| Windows Server 2008 and later | 49152–65535 |
| Elastic Load Balancing, NAT gateway, AWS Lambda | 1024–65535 |

AWS's own advice is to open 1024–65535 for replies and to put deny rules for known-bad ports in that range *before* the wide allow, since the first match wins.

Three more details from the AWS documentation:

- **IPv4 and IPv6 are separate.** A rule for `0.0.0.0/0` never matches IPv6 traffic; each family has its own `*` rule.
- **Rule limits.** The default quota is 20 rules per direction per ACL, adjustable up to 40 inbound and 40 outbound, with a warning that network performance might be affected ([AWS, VPC quotas](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html)).
- **Health checks.** A deny rule for all traffic from `0.0.0.0/0` or from the subnet's own range stops Elastic Load Balancing health checks reaching the instances behind it.

Being stateless also changes what a rule edit does. Removing an allow rule from a security group leaves tracked connections running until they time out; removing it from a network ACL stops the very next packet, because there is no connection to remember (`platform-reading-cloud`).

</details>

## Summary

- A network ACL filters at the subnet boundary, so it never sees traffic between two VMs of one subnet.
- It is stateless: every packet is judged alone, and a reply needs a rule of its own.
- Replies go to the client's ephemeral port, so the rule for them must cover the range that the client's operating system uses.
- Rules are checked from the lowest number up, the first match decides, and the last rule denies everything.
- You wrote a network ACL like a security group and saw both requests pass while both replies died at the last rule.
- You fixed it with a rule for the high ports, which also admits new connections to every port in that range. A stateless filter can't tell the two apart.
- With two layers of filters, both must allow the traffic, so opening one of them isn't enough.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network ACL | AWS's stateless, numbered filter on a subnet, with allow and deny rules | Concepts for this lab |
| Stateless | keeps no information about earlier traffic, so each packet is judged alone | Concepts for this lab |
| Ephemeral port | the temporary source port a client's kernel picks for a connection | Concepts for this lab |
| Ephemeral range | the ports that kernel picks from; it differs between operating systems | Concepts for this lab |
| First match wins | the lowest-numbered rule that matches decides, allow or deny | Concepts for this lab |
| Final rule | the last rule, which denies everything and can't be removed | Concepts for this lab |
| Defense in depth | a second control that still protects when the first one is wrong or missing | Concepts for this lab |
| Rule handle | the number nftables gives each rule, used to insert another rule before it | Part 2 |

## Verify

```console
labctl check platform-cloud-vpc-network-acls
```

Then go on with **Next lab ▶**.

## Security lens

- Rule 110 inbound opens every high port to the Internet at the subnet level. Narrow its source where you can, and never rely on the network ACL alone.
- Network ACLs are good at one thing security groups can't do: deny. Blocking one abusive address range for the whole subnet is a numbered deny rule placed before rule 100.
- Notice it: the `rule *` counters here, or `REJECT` records in VPC Flow Logs in AWS, show traffic the list refused.

## Further consideration

1. Rule 110 allows TCP only. A VM in the private subnet asks a Domain Name System (DNS) server outside the subnet a question over User Datagram Protocol (UDP) port 53. Which rules do the question and the answer need?
2. Why might an organization want a control on the subnet that only the network team can edit, even though the security groups already do the job?

## Reference

- [RFC 6335, *Internet Assigned Numbers Authority (IANA) Procedures for the Management of the Service Name and Transport Protocol Port Number Registry*](https://www.rfc-editor.org/rfc/rfc6335.html), Section 6 (System, User, and Dynamic/ephemeral port ranges 49152–65535)
- AWS, *Amazon VPC User Guide*: [*Compare security groups and network ACLs*](https://docs.aws.amazon.com/vpc/latest/userguide/infrastructure-security.html#VPC_Security_Comparison) (defense in depth), "Control subnet traffic with network access control lists" (stateless), "Network ACL rules" (numbers 1–32766, lowest first, the `*` rule, default and custom ACLs), [*Custom network ACLs for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/custom-network-acl.html) (ephemeral port ranges per client, IPv4 and IPv6 evaluated separately, deny rules before the wide allow, load balancer health checks), [*Amazon VPC quotas*](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html) (20 rules per direction, up to 40)
- [AWS, *Amazon EC2 security group connection tracking*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html): tracked connections survive a rule removal
- [Cisco, *Configuring IP Session Filtering (Reflexive Access Lists)*](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_data_acl/configuration/15-1mt/Configuring_IP_Session_Filtering_-_Reflexive_Access_Lists.html): the `established` keyword matches TCP packets with the ACK or RST bit set
- Microsoft Learn, *Network security groups: how it works* (subnet and interface association, stateful)
- Google Cloud, *VPC firewall rules*
- Linux kernel, `Documentation/networking/ip-sysctl.rst`: `ip_local_port_range`
- nft(8): rule handles, `insert … position`, counters
