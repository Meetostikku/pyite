# Security groups: stateful allow lists

## Before you start

- The earlier labs of this series: the Virtual Private Cloud (VPC) router with one port per virtual machine (VM), the public and private subnets, and the Network Address Translation (NAT) gateway.
- The access list lesson: a stateless list against a stateful filter, and connection tracking.
- Basic nftables: a chain of rules read from top to bottom, and a set of addresses or ports a rule can name.

## Scenario

Everything in the Virtual Private Cloud (VPC) can reach everything else, on every port. The app servers only need one thing from the web tier: Transmission Control Protocol (TCP) port 8080. In this lab you give `app1` and `app2` a *security group*, `sg-app`, that allows exactly that, from any member of the web tier's group `sg-web`, and you watch replies pass without a rule.

| Group | Members (virtual machine, address, `vrouter` port) | Inbound rules after this lab |
|---|---|---|
| `sg-web` | `web1` `10.20.1.10` `eth1`; later `lb` `10.20.1.30` `eth3` | none here (not enforced in this lab) |
| `sg-app` | `app1` `10.20.2.10` `eth4`, `app2` `10.20.2.11` `eth5` | TCP 8080 from `sg-web` |

## Concepts for this lab

**Where a security group sits — and why.** Traditional data center firewalls sit at subnet or perimeter boundaries, leaving hosts inside the same subnet free to talk to each other on any port. Once an attacker compromises one web server, nothing obstructs lateral movement, the step from that server to its neighbors in the subnet. Placing a stateful firewall on every virtual machine's (VM's) network interface closes that gap.

In Amazon Web Services (AWS) every elastic network interface has at least one security group and, by default quota, at most five (adjustable to 16) ([AWS, VPC quotas](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html)). The groups apply to the traffic entering and leaving that interface. AWS lists a few exceptions, such as Domain Name System (DNS) and Dynamic Host Configuration Protocol (DHCP) traffic and instance metadata ([AWS, security groups](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html)). Two VMs in the same subnet still pass through each other's groups: there is no "inside" to hide in.

**Allow lists only — and why AWS left out deny rules.** An AWS security group has no deny rules. A packet is let in if *any* rule across any attached group allows it (a logical union), and everything else is implicitly dropped. Because security groups only allow and AWS evaluates all rules before deciding, you can attach several groups to one interface, for example a base management group plus an application group, and their rules combine; AWS's documentation doesn't say this was the design reason.

The trade-off is that you cannot use a security group to carve out a single blocked Internet Protocol (IP) address from a wider allow rule — that job belongs to a stateless network access control list (ACL) at the subnet boundary.

A new group starts with only an outbound rule that allows all traffic, so it starts closed for anything arriving ([AWS, *Create a security group*](https://docs.aws.amazon.com/vpc/latest/userguide/creating-security-groups.html)). Microsoft Azure's network security groups (NSGs) and Google Cloud's firewall rules add deny rules and priorities; the stateful core is the same.

**Stateful — what it buys us and what it costs.** A stateless filter such as a network ACL needs an explicit rule for response traffic, including a range of ephemeral ports (AWS, *Custom network ACLs*). AWS: "if you send a request from an instance, the response traffic for that request is allowed to reach the instance regardless of the inbound security group rules."

The enforcer remembers each connection, which is exactly Linux connection tracking (`conntrack`, `services-acls` and `services-nat`). A packet that belongs to a connection already seen is `established`; an Internet Control Message Protocol (ICMP) error about one is `related`. One rule, `ct state established,related accept`, lets every reply through.

The trade-off is finite state: Amazon Elastic Compute Cloud (EC2) limits the number of connections that can be tracked per instance, and changing a rule does not immediately interrupt already-tracked connections, which stay allowed until they time out ([AWS, connection tracking](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html)).

```mermaid
flowchart TD
  P["packet out of vrouter<br/>on eth4 or eth5"] --> S{"ct state<br/>established or related?"}
  S -->|yes| OK["accept"]
  S -->|no| R{"TCP 8080 from<br/>an sg-web member?"}
  R -->|yes| OK
  R -->|no| X["drop"]
```

**Rules that name groups.** In an autoscaling cloud, IP addresses are temporary: servers launch and terminate constantly, so address-based firewall rules drift out of date almost immediately. "Allow TCP 8080 from `sg-web`" means "from the current address of every interface in `sg-web`", wherever those addresses come from. A new web server in the group is allowed the moment it joins; nobody edits `sg-app`. The cloud keeps a list of member addresses behind each group, which is what an nftables *set* is:

```text
set sg_web_members { type ipv4_addr; elements = { 10.20.1.10 } }
set sg_app_ports   { type ifname; elements = { "eth4", "eth5" } }
```

`sg_app_ports` says which interfaces the group is attached to; `sg_web_members` is who the rule refers to.

## Part 1 — A security group for the app tier

Right now anything reaches the app servers on any port, including port 22, where a listener answers with its name:

```bash on:web1
curl -s http://10.20.2.10:8080/
socat -T1 - TCP:10.20.2.10:22,connect-timeout=2 </dev/null
```

```text
server=app1 client=10.20.1.10:59718 xff=-
app1 tcp/22
```

The client port after `10.20.1.10:` is an ephemeral port, new for every connection, so the ports in this lab's samples are examples; yours will differ.

**Predict.** After Task 1, `web1` still reaches port 8080. Will `web1`'s ping of `app1` work? Will `app2` reach `app1` on 8080, though both are in the same subnet and the same group? And `app1`'s own connection to `inet` through the Network Address Translation (NAT) gateway: is any inbound rule needed for its replies?

```show
title: sg-app lets replies in without a rule
text: Simulated, step by step. The enforcer is vrouter's port toward each VM.
start:
  ports:
    vrouter:eth4: {text: "sg-app", tone: info}
    vrouter:eth5: {text: "sg-app", tone: info}
simulate:
  - caption: web1 opens a connection with app1 on 8080. web1 is in sg-web, so the rule allows the first packet, and conntrack records the connection.
    send:
      - {path: [web1, vrouter, app1], label: "SYN :8080", color: "#e8590c"}
  - caption: web1 tries port 22. No rule allows it, so the packet stops at app1's port.
    send:
      - {path: [web1, vrouter, app1], label: "SYN :22", color: "#c92a2a", drop: "sg-app: no rule"}
  - caption: app2 tries 8080. Same subnet, same group, but app2 is not in sg-web.
    send:
      - {path: [app2, vrouter, app1], label: "SYN :8080", color: "#c92a2a", drop: "not sg-web"}
  - caption: app1 opens a connection with inet through the NAT gateway. Outbound is allowed by default.
    send:
      - {path: [app1, vrouter, natgw], label: "SYN, dst inet", color: "#e8590c"}
  - caption: inet's reply comes back toward app1's port. No inbound rule mentions inet, but conntrack knows the connection, so it passes.
    send:
      - {path: [natgw, vrouter, app1], label: "SYN-ACK", color: "#c2255c"}
```

```show
title: The rules, and the connection table that lets replies in
text: vrouter's sg_app_in chain after Task 1 and its conntrack table, from a run of this Part's tests.
simplifies: The rules are in plain words; nft prints them as in Task 1. One of conntrack's three entries (the same app1 connection after the NAT gateway) and the TIME_WAIT timers are left out. The drop count is for all three failed tests together.
scene:
  type: table
  from: "platform-cloud-vpc-security-groups, nft list chain and conntrack -L on vrouter (Part 1 tests)"
tables:
  "sg_app_in (toward app1, app2)":
    columns: [rule, matches, action]
    rows:
      - ["1", "a connection already seen", accept]
      - ["2", "from sg-web, TCP to 8080", accept]
      - ["3", anything else, drop]
  "vrouter: conntrack":
    columns: [entry, src, dst]
    rows: []
simulate:
  - caption: web1's SYN to app1:8080 is new, so rule 1 doesn't match. web1 is in sg-web, so rule 2 accepts it, and conntrack records the connection both ways.
    mark: {"sg_app_in (toward app1, app2)": {"1": muted, "2": ok}}
    tables: {"vrouter: conntrack": {set: [["web1, original", "10.20.1.10:56398", "10.20.2.10:8080"], ["web1, reply", "10.20.2.10:8080", "10.20.1.10:56398"]]}}
  - caption: web1's SYN to port 22 and its ping match neither rule 1 nor rule 2, so rule 3 drops them. No refusal goes back; socat waits for its own timeout.
    mark: {"sg_app_in (toward app1, app2)": {"1": null, "2": null, "3": bad}}
  - caption: app2's SYN to app1:8080. Same subnet, same group, but app2's address isn't in sg-web's set. Rule 3 again; its counter now reads 5 packets.
    mark: {"sg_app_in (toward app1, app2)": {"3": {action: bad}}}
  - caption: app1 opens a connection to inet:8080. Traffic leaving app1 isn't checked at all, and conntrack records it as it passes.
    mark: {"sg_app_in (toward app1, app2)": {"3": null}}
    tables: {"vrouter: conntrack": {set: [["app1, original", "10.20.2.10:39060", "203.0.113.10:8080"], ["app1, reply", "203.0.113.10:8080", "10.20.2.10:39060"]]}}
  - caption: inet's reply comes back toward app1. No rule names inet, but it matches the reply entry, so rule 1 accepts it. curl printed server=inet.
    mark: {"sg_app_in (toward app1, app2)": {"1": ok}, "vrouter: conntrack": {"app1, reply": ok}}
```

**Task 1.** On `vrouter`, create the group's sets and a chain for `sg-app`'s inbound rules, and send everything leaving toward `eth4` and `eth5` through it.

```bash on:vrouter
nft add set inet vpc sg_web_members '{ type ipv4_addr; elements = { 10.20.1.10 }; }'
nft add set inet vpc sg_app_ports '{ type ifname; elements = { "eth4", "eth5" }; }'
nft add chain inet vpc sg_app_in
nft add rule inet vpc sg_app_in ct state established,related accept
nft add rule inet vpc sg_app_in ip saddr @sg_web_members tcp dport 8080 accept comment '"inbound: TCP 8080, source sg-web"'
nft add rule inet vpc sg_app_in counter drop comment '"no rule allows it"'
nft add chain inet vpc forward '{ type filter hook forward priority filter; policy accept; }'
nft add rule inet vpc forward oifname @sg_app_ports jump sg_app_in
```

```vendors
junos:
  cmd: |
    # SRX security policies are stateful too: allow the request,
    # and replies match the session table
    show security flow session
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-flow-session.html
```
Test the Predict:

```bash on:web1
curl -s http://10.20.2.10:8080/
socat -T1 - TCP:10.20.2.10:22,connect-timeout=2 </dev/null
ping -c 1 -W 1 10.20.2.10
```

```text
server=app1 client=10.20.1.10:46928 xff=-
2026/12/25 02:35:34 socat[152] E connecting to AF=2 10.20.2.10:22: Operation timed out
PING 10.20.2.10 (10.20.2.10) 56(84) bytes of data.

--- 10.20.2.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

`socat` starts its error line with the date, the time and its own process ID, which will be different on yours.

```bash on:app1
curl -s http://203.0.113.10:8080/
```

```text
server=inet client=198.51.100.20:34640 xff=-
```


```show
title: "Live: a connection that gets no answer"
text: "Live: TCP on web1's link to vrouter, after Task 1. Start the card, then run web1 tries app1 on port 22. web1 sends a SYN, waits, and sends it again: sg-app drops it silently, so no reset and no reply ever comes back."
live:
  link: web1:eth1
  filter: TCP
  after: 1
```

### What happened

Port 22 and ping died silently: a security group drops, it doesn't send a refusal, so the client waits for its own timeout. `app1`'s Internet request worked with no inbound rule at all; its reply matched the `established` rule. Run `conntrack -L -p tcp --dport 8080` on `vrouter` and you'll find the entry that admitted it. And `app2` can't reach `app1` on 8080 (try `curl -s -m 2 http://10.20.2.10:8080/` on `app2`): being in the same group grants nothing unless a rule says so.

AWS's *default* security group is different: it has one rule allowing inbound traffic from its own members, which is why VMs left in it can all reach each other.

```quiz
question: "sg-app has no rule that mentions inet. Why does inet's reply to app1's request get through?"
choices:
  - text: "The group is stateful: the reply matches a connection already in conntrack, so ct state established accepts it"
    correct: true
    why: "Security groups remember connections; the first rule in sg_app_in admits any packet of a connection app1 opened."
  - text: "Outbound rules also allow the replies"
    why: "Outbound rules judge packets leaving the VM; the reply arrives toward app1 and is judged by the inbound side."
  - text: "Replies from the NAT gateway are exempt from security groups"
    why: "Nothing is exempt: app2's request to app1 on 8080 was dropped although it came from the same subnet."
```

## Part 2 — Rules that name a group

The load balancer `lb` will need to reach the app servers in lab 6. Today it can't:

```show
title: Change the group, not the rule
text: Simulated, step by step. sg-app's rule never changes; only the members of sg-web do.
start:
  ports:
    vrouter:eth4: {text: "sg-app: 8080 if source in sg-web", tone: info}
    vrouter:eth3: {text: "lb: no group", tone: warn}
simulate:
  - caption: lb opens a connection with app1 on 8080. lb's address 10.20.1.30 is not in sg-web, so the packet falls through to the counted drop.
    send:
      - {path: [lb, vrouter, app1], label: "10.20.1.30 → :8080", color: "#c92a2a", drop: "not in sg-web"}
  - caption: web1 sends the same request and passes, because 10.20.1.10 is a member.
    send:
      - {path: [web1, vrouter, app1], label: "10.20.1.10 → :8080", color: "#e8590c"}
  - caption: Task 2 adds 10.20.1.30 to the set sg_web_members. That is the whole change.
    ports: {vrouter:eth3: {text: "lb: sg-web", tone: ok}}
  - caption: lb's next connection request matches the same rule and is accepted; the reply passes as an established connection.
    send:
      - {path: [lb, vrouter, app1], label: "10.20.1.30 → :8080", color: "#e8590c"}
      - {path: [app1, vrouter, lb], label: "reply", color: "#c2255c"}
```

```bash on:lb
curl -s -m 2 http://10.20.2.10:8080/ || echo blocked
```

**Predict.** After `lb` joins `sg-web`, which rules in `sg_app_in` will have changed? Will `app2` be allowed too?

**Task 2.** Put `lb` in `sg-web`. Don't touch `sg-app`'s rules.

```bash on:vrouter
nft add element inet vpc sg_web_members '{ 10.20.1.30 }'
```

```bash on:lb
curl -s http://10.20.2.10:8080/
```

```text
server=app1 client=10.20.1.30:41926 xff=-
```

```bash on:vrouter
nft list chain inet vpc sg_app_in
```

```text
table inet vpc {
	chain sg_app_in {
		ct state established,related accept
		ip saddr @sg_web_members tcp dport 8080 accept comment "inbound: TCP 8080, source sg-web"
		counter packets 9 bytes 564 drop comment "no rule allows it"
	}
}
```

### What happened

The rule didn't change; its meaning did, because the group's membership changed. With dozens of web servers coming and going under autoscaling, rules that name groups are the only ones that stay right. The drop counter shows every packet the group refused so far: the port 22 attempt, the pings, `app2`, and `lb` before Task 2. How many that is depends on what you ran; in the lab's run it read 9 packets.

### What if web1 leaves sg-web?

Membership works in both directions. Take `web1` out of the group on `vrouter`:

```bash on:vrouter
nft delete element inet vpc sg_web_members { 10.20.1.10 }
nft list set inet vpc sg_web_members
```

```
table inet vpc {
	set sg_web_members {
		type ipv4_addr
		elements = { 10.20.1.30 }
	}
}
```

Predict: `web1` still has the same address, the same subnet and the same route. Does it still reach `app1`?

```bash on:web1
curl -s -m 3 http://10.20.2.10:8080/ || echo no answer
```

```
no answer
```

Nothing about `web1` changed except its group, and that was enough. The drop counter on `vrouter` counts the attempt: it goes up by 3 packets (from 9 to 12 in the lab's run), because the client sends its connection request (a TCP segment with the synchronize flag set) once and then retries it twice before `curl` gives up after 3 seconds:

```bash on:vrouter
nft list chain inet vpc sg_app_in
```

```
table inet vpc {
	chain sg_app_in {
		ct state established,related accept
		ip saddr @sg_web_members tcp dport 8080 accept comment "inbound: TCP 8080, source sg-web"
		counter packets 12 bytes 744 drop comment "no rule allows it"
	}
}
```

Put `web1` back, and the very next connection works again:

```bash on:vrouter
nft add element inet vpc sg_web_members { 10.20.1.10 }
```

```bash on:web1
curl -s -m 3 http://10.20.2.10:8080/
```

```
server=app1 client=10.20.1.10:35458 xff=-
```

In AWS this is the same as detaching a security group from an instance's network interface: the instance keeps running, and every rule elsewhere that names the group stops matching it at once.

```quiz
question: "You add lb to sg-web. Why does sg-app now allow lb without any change to its own rules?"
choices:
  - text: "Its rule names the group sg-web as the source, so it follows the group's current members"
    correct: true
    why: "The rule matches @sg_web_members; adding 10.20.1.30 to that set changed what the rule means."
  - text: "Everything in the public subnet is trusted by sg-app"
    why: "Before Task 2, lb is in the public subnet and was dropped, so subnet alone grants nothing."
  - text: "Security groups allow all traffic between their own members"
    why: "That's only the AWS default group's own rule; app2 and app1 share sg-app and still can't reach each other on 8080."
```

## The real cloud against what we built

| | AWS security group | Azure NSG (and application security groups) | Google Cloud firewall rule | This lab |
|---|---|---|---|---|
| Attached to | network interfaces | subnets and network interfaces | the network, targeted by tag or service account | `vrouter` port (`sg_app_ports`) |
| State | stateful | stateful | stateful | `ct state established,related` |
| Actions | allow only | allow and deny | allow and deny | allow, then a final drop |
| Order | all rules; any allow wins | priority 100–4096, first match | priority 0–65535, first match | top to bottom (only allows, so order doesn't matter) |
| Refer to a group | source = another security group | application security group | source tag or service account | `@sg_web_members` |
| Default for a new group | no inbound, all outbound | three built-in inbound rules (virtual network, load balancer, deny all) | implied deny all ingress, allow all egress | inbound drop, outbound not filtered |


<details class="deeper"><summary>Going deeper: how each cloud evaluates its rules, and what it allows by default</summary>

The plain idea: AWS asks "does *any* rule allow this?", while Azure and Google Cloud ask "what does the *first* matching rule say?". That difference decides whether rule order can ever matter.

- **AWS security groups** hold only allow rules, so order can't matter: the rules of every group on the interface are combined and any match allows. The default quota is 60 inbound and 60 outbound rules per group (counted separately for IPv4 and IPv6), and rules per group multiplied by groups per interface may not exceed 1,000. A prefix list referenced in a rule counts as its maximum number of entries.
- **Azure network security groups** have numbered rules from 100 to 4096; the lowest number that matches decides, allow or deny. Below your rules sit default rules you can override but not delete: inbound `AllowVNetInBound` (65000), `AllowAzureLoadBalancerInBound` (65001), `DenyAllInBound` (65500), and the outbound equivalents ending in `AllowInternetOutBound` (65001) and `DenyAllOutBound` (65500) ([Microsoft, NSG overview](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview)). `AllowVNetInBound` uses the `VirtualNetwork` service tag, which includes peered networks and on-premises prefixes learned through a gateway, so out of the box much more than "this network" can reach every port.
- **Google Cloud firewall rules** have priorities from 0 to 65535, lowest first; when an allow rule and a deny rule have the same priority, the deny wins. The implied rules, deny all ingress and allow all egress, apply only when nothing else matches, and traffic to and from the metadata server at `169.254.169.254` is never filtered.

All three are stateful, and a rule change doesn't cut connections already tracked; `platform-reading-cloud` explains AWS's tracked and untracked flows and their timeouts.

</details>

## Summary

- A security group filters at each VM's network interface, so two VMs in one subnet still pass through each other's groups.
- An AWS security group holds only allow rules. A packet gets in if any rule of any attached group allows it, and everything else is dropped without an answer.
- The filter is stateful: it remembers connections, so replies need no rule of their own.
- You built a group for the app tier that admits one TCP port from the web tier's group, and saw another port and a ping time out while the app still answered.
- A rule that names a group means the current addresses of that group's members. You added and removed members and changed who got in without touching the rule.
- Being in the same group grants nothing unless a rule says so.
- The connection table is finite, and changing a rule doesn't cut connections it already tracks.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Security group | AWS's stateful allow list attached to a network interface | Concepts for this lab |
| Stateful filter | a filter that remembers each connection and lets its replies through | Concepts for this lab |
| Implicit drop | what happens to a packet that no rule allows; the sender gets no refusal | Concepts for this lab |
| Established | the state of a packet that belongs to a connection already seen | Concepts for this lab |
| Related | the state of an ICMP error about a connection already seen | Concepts for this lab |
| Group reference | a rule whose source is another group: the current address of every interface in it | Concepts for this lab |
| Default security group | the AWS group with one inbound rule that allows its own members | Part 1 |
| Network security group | Azure's stateful filter, which adds deny rules and priorities | The real cloud against what we built |

## Verify

```console
labctl check platform-cloud-vpc-security-groups
```

Then go on with **Next lab ▶**.

## Security lens

- Rules like "TCP 22 from `0.0.0.0/0`" are the most common way cloud VMs get broken into. Prefer a group as the source, or a short list of administrative addresses.
- A stateful group can be filled: every allowed connection takes a `conntrack` entry, and AWS documents connection-tracking limits per instance type. Watch `conntrack -C` on `vrouter`.
- Outbound is open by default here and in AWS. A compromised app server can talk to anything; tighten outbound rules for servers that only need a few destinations.

## Further consideration

1. You remove the rule that admitted a connection that is still open. Does the connection keep working? Think about what `ct state established` means here, and why a stateful filter can be slow to forget.
2. Why can't a stateful group be placed on the subnet boundary of a network where replies might take a different path back (asymmetric routing)?

## Background

**Where it came from.** Security groups are older than the VPC. Werner Vogels lists them, with public addresses assigned when an instance started, among the features of the flat EC2-Classic network that Amazon Elastic Compute Cloud (EC2) launched with in 2006 ([Vogels, 2023](https://www.allthingsdistributed.com/2023/09/farewell-ec2-classic.html)). The first Amazon VPC beta in August 2009 left them out, because its subnets were there to isolate logically distinct functions ([Barr, 2009](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/)). They came to the VPC on 14 March 2011 with new abilities: outbound filtering, rules that match any Internet Protocol (IP) protocol, and adding or removing groups on a running instance ([Barr, 2011](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/)).

Microsoft announced general availability of NSGs at TechEd Europe in the week before its blog post of 4 November 2014 ([Annamalai, 2014](https://azure.microsoft.com/en-us/blog/network-security-groups/)).

## Reference

- AWS, *Amazon VPC User Guide*: [*Security groups*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html) (stateful; allow rules only; union of multiple security groups on an interface; referencing other groups), "Default security groups"; [*Compare security groups and network ACLs*](https://docs.aws.amazon.com/vpc/latest/userguide/infrastructure-security.html#VPC_Security_Comparison); [*Amazon VPC quotas*](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html), "Security groups": 5 groups per interface (up to 16), 60 rules per direction, product of the two at most 1,000, prefix lists counted by maximum entries
- [Microsoft Learn, *Azure network security groups overview*](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview) (priorities 100–4096, default rules and their priorities, flow records), [*Azure service tags overview*](https://learn.microsoft.com/en-us/azure/virtual-network/service-tags-overview) (`VirtualNetwork`) and *Application security groups*
- [Google Cloud, *VPC firewall rules*](https://docs.cloud.google.com/firewall/docs/firewalls) (implied rules, priorities 0–65535, deny wins ties, metadata server exempt, targets)
- nft(8): sets, `ct state`; conntrack(8)
- AWS, [*Create a security group*](https://docs.aws.amazon.com/vpc/latest/userguide/creating-security-groups.html) (a new security group starts with only an outbound rule that allows all traffic; inbound traffic needs rules you add)
- Narayan Annamalai, [*Network Security Groups*](https://azure.microsoft.com/en-us/blog/network-security-groups/), Microsoft Azure Blog, 4 November 2014 (general availability of NSGs announced at TechEd Europe the week before)
- AWS, [*Amazon EC2 security group connection tracking*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html) (changed rules do not immediately interrupt tracked connections; idle timeouts; per-instance tracking maximum)
- Werner Vogels, [*Farewell EC2-Classic, it's been swell*](https://www.allthingsdistributed.com/2023/09/farewell-ec2-classic.html), All Things Distributed, 1 September 2023 (the 2006 flat 10.0.0.0/8 network shared with other customers; security groups and public addresses at launch; VPC by 2013; last Classic instance shut down 15 August 2023)
- Jeff Barr, [*Introducing Amazon Virtual Private Cloud (VPC)*](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/), AWS News Blog, 25 August 2009 (limited beta; IPsec VPN to the customer's network; internet-bound traffic sent across that VPN; no internet-facing addresses; security groups not supported at first; VPN requirements)
- Jeff Barr, [*A New Approach to Amazon EC2 Networking*](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/), AWS News Blog, 14 March 2011 (route tables, internet gateway, network ACLs, security groups with outbound rules in a VPC, Elastic IP addresses, NAT instances, VPCs without a VPN)
