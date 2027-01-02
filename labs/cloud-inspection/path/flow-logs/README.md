# Flow logs: who talked to web1, and what refused them

## Introduction

**What a flow log is.** A flow log is a cloud provider's record of the Internet Protocol (IP) traffic at a
network interface: one summary line per flow, saying who talked to whom, on which port and protocol, how much
moved, and whether the cloud's filters allowed it. Amazon Web Services (AWS) can keep one for a Virtual
Private Cloud (VPC), a subnet or one network interface (AWS, *Logging IP traffic using VPC Flow Logs*; *Flow
log records*). This lab builds one in AWS terms.

**The problem it solves.** In a cloud you can't put a tap on a cable, and a capture on each virtual machine
(VM) needs access to that VM. A flow log is written by the provider's network instead, "outside of the path
of your network traffic", so it needs nothing on the VM and doesn't slow the traffic down (AWS, *Logging IP
traffic using VPC Flow Logs*).

**Where it came from.** The reading `cloud-inspection-primer` tells the story: AWS launched VPC Flow Logs in
June 2015, when customers had been collecting flow data with agents on their own instances ([Barr,
2015](https://aws.amazon.com/blogs/aws/vpc-flow-logs-log-and-view-network-traffic-flows/)). The record itself
has grown since; Part 4 tells when and why.

**Where it's used today.** AWS's guide lists the tasks flow logs help with: diagnosing overly restrictive
security group rules, monitoring the traffic that reaches an instance, and determining the direction of the
traffic to and from network interfaces (AWS, *Logging IP traffic using VPC Flow Logs*). Azure and Google
Cloud have their own flow logs; "Three clouds compared" below lines them up.

**Where this lab fits.** This is the first of six labs in the series `cloud-inspection-path`, in the module
*Inspection and visibility*, after the reading `cloud-inspection-primer`. Here you only watch: a flow log on
web1's interface, and what it says when a network access control list (network ACL) refuses traffic. Next,
`cloud-inspection-path-traffic-mirroring` copies the packets themselves, and the labs after it put firewalls
in the path.

## Before you start

- `cloud-inspection-primer`, Part 3: what a flow log record is, its fields, and what it leaves out.
- `platform-cloud-vpc-security-groups`: a security group built by hand, stateful, allow-only.
- `auto-opentofu`: writing resources, and `tofu plan` and `tofu apply`, which change the cloud in this lab.
- The cloud foundations module: subnets, network interfaces, the internet gateway and the transit gateway.
- Basic networking: ports, how a connection opens, and ping.

The lab starts here when you deploy it.

## Scenario

Fenwick Pay, a small payments company, runs its public payment pages on `web1` in a VPC,
`vpc-web`, and its payments application on `app1` in a second VPC, `vpc-app`. The security team has an
inspection VPC, `vpc-insp`, with two firewall appliances that nothing sends traffic to yet, and a sensor in
`vpc-web`.

Over this series you put them to work. First, the auditors want two things: a record of who talks to
web1, and a network ACL on web1's subnet. You turn on a VPC flow log for web1's
network interface, read what it says about allowed and refused traffic, add the auditors' network ACL, and use
the flow log to find out why ping stopped working.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, `flow-logs` | `10.250.0.10` (provider control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and cloudsync, which builds the lab's network from them | `10.250.0.5` |
| `web1` | the payment pages, subnet `web-a` (zone `us-east-1a`), security group `web` | `10.30.1.10`; elastic Internet Protocol (IP) address `198.51.100.10` |
| `wrouter` | `vpc-web`'s VPC router, where security groups, network ACLs and the flow log are built | |
| `igw`, `inet` | the internet gateway, and a user on the Internet | `inet` `203.0.113.10` |
| `sensor`, `app1`, `arouter`, `irouter`, `fw1`, `fw2`, `gwlb`, `hub` | the rest of Fenwick Pay's cloud, for the next labs | |

## Concepts for this lab

**A flow log.** AWS can record the IP traffic of a VPC, a subnet or
one network interface, and deliver the records to Amazon CloudWatch Logs, Amazon S3 or Amazon Data Firehose.
The records are collected outside the path of the traffic, so they don't slow it down (AWS, *Logging IP traffic
using VPC Flow Logs*).

A flow log needs three things: what to watch (here web1's network interface), which
traffic (`ALL`, `ACCEPT` or `REJECT`), and where to send it (here a CloudWatch Logs *log group*, a named
container of log streams).

**A record.** One line per flow, per direction, per aggregation interval, in the default **version 2** format:
`version account-id interface-id srcaddr dstaddr srcport dstport protocol packets bytes start end action
log-status` (AWS, *Flow log records*). `action` is `ACCEPT`, or `REJECT` when a security group or a network ACL
didn't allow the traffic. `protocol` is the Internet Assigned Numbers Authority (IANA) number: 6 for the
Transmission Control Protocol (TCP), 17 for the User Datagram Protocol (UDP), 1 for the Internet Control Message
Protocol (ICMP).

**A network ACL.** A list of numbered allow and deny rules at the edge of a subnet, inbound and outbound. AWS
evaluates them "in order, starting with the lowest numbered rule", the first match decides, and what no rule
matches meets the rule numbered `*`, which denies it. Network ACLs are **stateless**: "responses to that traffic
are not automatically allowed", unlike security groups, which are stateful (AWS, *Control subnet traffic with
network access control lists*; *Custom network ACLs for your VPC*). They apply when traffic enters or leaves the
subnet, not between two addresses in it.

**Why both security groups and network ACLs exist.** AWS calls security groups "the primary mechanism" and
says you can secure instances with them alone ([AWS, *Infrastructure security in Amazon VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/infrastructure-security.html)).
They are the more versatile tool: stateful, so replies need no rule, and able to name other security groups.

Their limit is in the comparison table on the same page: "Allow rules only". A network ACL has allow and deny
rules, read in ascending order until one matches, and covers the whole subnet. So AWS suggests it as a
secondary control, "for example, to deny a specific subset of traffic", or as defense in depth "in case an
instance is ever launched without the correct security group".

The price is statelessness: return traffic
"Must be explicitly allowed", which is what Part 3 is about.

**What out of band buys, and what it costs.** A flow log is written by the provider's network, not by web1,
and "outside of the path of your network traffic", so creating or deleting one carries no risk to network
performance (AWS, *Logging IP traffic using VPC Flow Logs*).

What you give up is time and detail. A record
sums up a flow over an aggregation interval of up to 10 minutes by default, or 1 minute if you ask; delivery
then takes typically about 5 minutes to CloudWatch Logs and about 10 to Amazon S3, and "log delivery is on a
best effort basis" (AWS, *Flow log records*). A flow log tells you what happened, minutes later; it isn't an
alarm for the next second.

**In this lab's cloud.** moto, the lab's mock of the AWS API, stores the flow log and the log group. cloudsync,
the lab's reconciler, makes the records on `wrouter`: nftables logs each packet of web1's port that the security
groups and network ACLs accepted, and each one they dropped, with a prefix that says which; a small reader turns
them into version 2 records about every 10 seconds (this lab's value) and sends them to `api`.

`flow-logs
<log group>` on `ctl` prints what has been delivered, oldest first.

## Part 1 — A flow log on web1's network interface

**Why.** When a user says "the site doesn't load", the first question is whether their packets reached web1 at
all. On a virtual machine (VM) you could run a packet capture, if you can log in and if it is still happening. A flow log answers
from outside the VM, afterwards, for every flow.

```show
title: "From tofu apply to the first record"
text: "Simulated: an aws_flow_log on web1's interface, then one web request from inet, followed to its two records."
simplifies: "cloudsync and the node agent poll and records come in batches; one batch is one step here, and one record stands for each direction of the flow."
stage:
  nodes:
    ctl: {at: [80, 40], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [460, 40], kind: cloud, label: "api: moto + cloudsync"}
    vr: {at: [460, 220], kind: router, label: "wrouter"}
    inet: {at: [80, 220], kind: host, label: "inet 203.0.113.10"}
    web: {at: [840, 220], kind: host, label: "web1 10.30.1.10"}
  links: [ctl-api, api-vr, inet-vr, vr-web]
tables:
  "flow-web":
    columns: [srcaddr, dstaddr, dstport, action]
    rows: []
simulate:
  - caption: "The AWS provider sends CreateLogGroup and CreateFlowLogs. moto stores them; no packet has moved yet."
    send: [{from: ctl, to: api, label: "CreateFlowLogs", color: "#1c7ed6"}]
  - caption: "cloudsync reads the flow log and tells wrouter's agent to log web1's port: what is accepted, and what is dropped and by which rule set."
    send: [{from: api, to: vr, label: "desired state", color: "#2b8a3e"}]
  - caption: "inet fetches the page. The request crosses the internet gateway, whose one-to-one network address translation (NAT) turns 198.51.100.10 into web1's private address, and reaches web1."
    send: [{path: [inet, vr, web], label: "TCP :80", color: "#e8590c"}]
  - caption: "web1 answers. Each direction is its own flow on web1's interface."
    send: [{path: [web, vr, inet], label: "answer", color: "#c2255c"}]
    tables: {"flow-web": {set: [["203.0.113.10", "10.30.1.10", "80", "ACCEPT"], ["10.30.1.10", "203.0.113.10", "(client's)", "ACCEPT"]]}}
  - caption: "In the end two records arrive in the log group, both ACCEPT, both naming web1's private address, not its elastic IP."
```

**Predict.** web1 is reached from the Internet at `198.51.100.10`. Which address will the flow log record show
as `dstaddr` for inet's request, the elastic IP address or web1's private address, and why?

**Task 1.** On `ctl`, write `/root/cloud/flowlogs.tf` with a CloudWatch Logs group named `flow-web` and a flow
log on web1's network interface that records all traffic, with a one-minute aggregation interval. Apply it.

```bash on:ctl
cat > /root/cloud/flowlogs.tf <<'TF'
resource "aws_cloudwatch_log_group" "flow_web" {
  name = "flow-web"
}

resource "aws_flow_log" "web1" {
  eni_id                   = aws_network_interface.web1.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_web.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  tags                     = { Name = "flow-web1" }
}
TF
cd /root/cloud && tofu apply
```

Type `yes` at the plan of two resources. The arguments (Terraform AWS provider, *aws_flow_log*):

- `eni_id`: the network interface to watch. `vpc_id` or `subnet_id` instead would cover every interface in it.
- `traffic_type`: `ACCEPT`, `REJECT` or `ALL`. `ALL` is what you want for troubleshooting: you need both kinds.
- `log_destination_type` and `log_destination`: CloudWatch Logs (the default) and the log group's Amazon
  Resource Name (ARN).
- `iam_role_arn`: the Identity and Access Management (IAM) role AWS uses to write into the log group. The lab's
  cloud checks no permissions, so any ARN of the right shape works here; in AWS the role
  must exist and allow it.
- `max_aggregation_interval`: 60 seconds or 600 (the default). It is how long AWS may collect a flow before it
  writes a record. The lab's records come every 10 seconds whatever you choose.

Now give the flow log something to record. On `inet`:

```bash on:inet
curl -s http://198.51.100.10/
```

After about 10 seconds, read the log group on `ctl`:

```bash on:ctl
flow-logs flow-web
```

```text
2 123456789012 eni-a50c5297a467ac6d9 203.0.113.10 10.30.1.10 41952 80 6 7 449 1798164297 1798164297 ACCEPT OK
2 123456789012 eni-a50c5297a467ac6d9 10.30.1.10 203.0.113.10 80 41952 6 6 522 1798164297 1798164297 ACCEPT OK
```

These are the last two lines of the log in one of the lab's test runs; the lines above them were earlier
requests of the same kind. Your interface id, ports, counts and times differ.

### What happened

Read the first record against the field list: version `2`; the account (moto's fixed `123456789012`); web1's
network interface; source `203.0.113.10` port 41952; destination `10.30.1.10` port 80; protocol 6, TCP; 7
packets and 449 bytes; the first and last packet's times in Unix seconds; `ACCEPT`; `OK`, meaning the record
itself was written normally. The second record is the other direction: web1's answers.

That answers the Predict:
the record shows web1's **private** address. The internet gateway translates the elastic IP address before the
packet reaches web1's interface, and the flow log watches the interface, not the gateway.

`ACCEPT` on both says that nothing in the cloud refused this flow. It does not say that the page loaded: a
record is written for what crossed the interface, whatever the VM did with it.

```quiz
question: "A flow log on web1's interface has an ACCEPT record from inet to port 80 and no record from web1 back to inet. What does that tell you?"
choices:
  - text: "The request reached web1's interface, and web1 sent nothing back in that interval"
    correct: true
    why: "Each direction is its own record; no answer record means no answer packets crossed the interface."
  - text: "The security group refused web1's answer"
    why: "A refused answer would show as a REJECT record, and a security group allows answers to allowed traffic anyway."
  - text: "The internet gateway dropped the request"
    why: "Then nothing would have reached web1's interface: no record at all."
```

## Part 2 — A connection the security group refused

**Why.** Most "it doesn't connect" tickets are a rule. A flow log can't tell you which rule, but it can tell
you whether the cloud refused the traffic or never saw it, which halves the search.

```show
title: "A REJECT record from a security group"
text: "Simulated: inet tries port 22 on web1; security group web allows only port 80 and ICMP."
simplifies: "One record stands for the connection attempt's retransmissions in one interval."
stage:
  nodes:
    inet: {at: [80, 160], kind: host, label: "inet"}
    vr: {at: [460, 160], kind: router, label: "wrouter: sg web"}
    web: {at: [840, 160], kind: host, label: "web1"}
  links: [inet-vr, vr-web]
tables:
  "flow-web":
    columns: [srcaddr, dstaddr, dstport, action]
    rows: []
simulate:
  - caption: "inet sends a TCP synchronize (SYN) packet to port 22, the Secure Shell (SSH) port. It crosses the internet gateway and reaches the VPC router at web1's port."
    send: [{from: inet, to: vr, label: "SYN :22", color: "#e8590c"}]
  - caption: "Security group web has no inbound rule for port 22, so the packet never reaches web1."
    send: [{from: vr, to: web, label: "SYN :22", color: "#c92a2a", drop: "sg web: no rule for 22"}]
    tables: {"flow-web": {set: [["203.0.113.10", "10.30.1.10", "22", "REJECT"]]}}
  - caption: "inet tries again a few times and gives up. In the end there are inbound REJECT records only, one or two depending on how its retries fall into batches, and no record in the other direction: web1 never saw the request."
```

**Predict.** After inet's Secure Shell (SSH) attempt, how many records about port 22 do you expect, and in which direction?

**Task 2.** From `inet`, try an SSH connection to web1, then find its record on `ctl`.

```bash on:inet
nc -z -w 2 198.51.100.10 22 || echo "no answer"
```

- `nc -z`: only open the TCP connection, send nothing; `-w 2`: give up after 2 seconds.

```bash on:ctl
flow-logs flow-web | grep " 22 6 "
```

```text
2 123456789012 eni-a50c5297a467ac6d9 203.0.113.10 10.30.1.10 46679 22 6 1 60 1798164547 1798164547 REJECT OK
2 123456789012 eni-a50c5297a467ac6d9 203.0.113.10 10.30.1.10 46679 22 6 1 60 1798164548 1798164548 REJECT OK
```

(The last lines of the log in one of the lab's test runs. An earlier attempt in the same run left a single
record with 2 packets: how the packets of one attempt fall into records depends on when the lab writes its
next batch.)

### What happened

Inbound `REJECT` records for one source port, here two of 1 packet each: the synchronize (SYN) packet and its
retransmission a second later, which the lab wrote in two batches.

There is no record from web1
back, because nothing reached web1 to answer. That is the shape of a refusal on the way **in**: `REJECT` inbound,
no reply record (AWS, *Flow log record examples*). From the record alone you know the cloud refused it; the
place to look is security group `web`'s inbound rules (`cloud-show` can't show security groups yet; read
`web.tf`). There is no rule for port 22, so the security group is doing its job.

```quiz
question: "inet's SSH attempt left only inbound REJECT records and nothing from web1. Why is there no outbound record?"
choices:
  - text: "The security group refused the SYN, so web1 never saw it and never answered"
    correct: true
    why: "A refused packet never reaches the instance; with no answer, there is nothing outbound to record."
  - text: "Flow logs record only inbound traffic"
    why: "Part 1 showed records in both directions for the accepted web request."
  - text: "Outbound records are written only for ACCEPT"
    why: "Outbound traffic can be rejected and recorded too, as Part 3 shows."
```

## Part 3 — The auditors' network ACL, and the ping that broke

**Why.** A network ACL is a second, coarser layer at the subnet's edge, often asked for by auditors as defense
in depth. Because it is stateless, every rule needs a partner for the answers, and a missing partner breaks
things in a way that looks like the far end is down.

**Why the return rule is so wide.** A client opening a connection to web1's port 80 picks its own source
port, and the answer goes back to that port. The Internet Assigned Numbers Authority (IANA) sets aside 49152 to
65535 as "the Dynamic Ports, also known as the Private or Ephemeral Ports" (Request for Comments (RFC) 6335, [§6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6)),
but clients don't all use that range. AWS's own list: many Linux kernels use 32768 to 61000, Windows Server 2008
and later 49152 to 65535, and Elastic Load Balancing, a network address translation (NAT) gateway and AWS Lambda functions 1024 to 65535.

A stateless rule can't remember which port a client chose, so to cover every kind of client AWS suggests
opening 1024 to 65535, with deny rules for ports you don't want placed earlier in the table ([AWS, *Custom
network ACLs for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/custom-network-acl.html#nacl-ephemeral-ports)).
That wide range is the price of statelessness, and one reason the security group behind it still matters.

```show
title: "ACCEPT in, REJECT out: the network ACL's signature"
text: "Simulated: inet pings web1 after nacl-web is applied; nacl-web allows ICMP in but has no outbound ICMP rule."
simplifies: "The VPC router stands for the subnet edge where the network ACL applies; one record per direction."
stage:
  nodes:
    inet: {at: [80, 160], kind: host, label: "inet"}
    vr: {at: [460, 160], kind: router, label: "web-a edge: nacl-web"}
    web: {at: [840, 160], kind: host, label: "web1"}
  links: [inet-vr, vr-web]
tables:
  "flow-web":
    columns: [srcaddr, dstaddr, protocol, action]
    rows: []
simulate:
  - caption: "The echo request arrives. nacl-web's inbound rule 110 allows ICMP, and security group web allows it too: web1 gets it."
    send: [{path: [inet, vr, web], label: "echo request", color: "#e8590c"}]
    tables: {"flow-web": {set: [["203.0.113.10", "10.30.1.10", "1", "ACCEPT"]]}}
  - caption: "web1 answers. The security group is stateful and lets the answer out."
    send: [{from: web, to: vr, label: "echo reply", color: "#c2255c"}]
  - caption: "nacl-web is stateless. Its outbound rules allow TCP to ports 1024-65535 and TCP 80 to vpc-app, nothing for ICMP, so the * rule denies the answer."
    send: [{from: vr, to: inet, label: "echo reply", color: "#c92a2a", drop: "nacl-web outbound: *"}]
    tables: {"flow-web": {set: [["10.30.1.10", "203.0.113.10", "1", "REJECT"]]}}
  - caption: "In the end the pair ACCEPT in, REJECT out says: the request was fine, the answer was refused at the subnet. A security group would never refuse that answer."
```

**Predict.** Read nacl-web's rules in Task 3 before you apply them. Which of these still works afterwards from
inet: fetching the page, ping? What will the flow log show for each?

**Task 3.** The change request gives the network ACL for subnet `web-a`. On `ctl`, write it as
`/root/cloud/nacl.tf`, as written, and apply it.

```bash on:ctl
cat > /root/cloud/nacl.tf <<'TF'
resource "aws_network_acl" "web" {
  vpc_id     = aws_vpc.web.id
  subnet_ids = [aws_subnet.web_a.id]
  tags       = { Name = "nacl-web" }

  ingress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 80
    to_port    = 80
  }
  ingress {
    rule_no    = 110
    protocol   = "icmp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
    icmp_type  = -1
    icmp_code  = -1
  }
  ingress {
    rule_no    = 120
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  egress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }
  egress {
    rule_no    = 110
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "10.40.0.0/16"
    from_port  = 80
    to_port    = 80
  }
}
TF
cd /root/cloud && tofu apply
```

The arguments (Terraform AWS provider, *aws_network_acl*):

- `subnet_ids`: the subnets it applies to. A subnet has exactly one network ACL; associating this one replaces
  the VPC's default network ACL for `web-a` (AWS, *Control subnet traffic with network access control lists*).
- `ingress` / `egress` blocks: the inbound and outbound rules. The provider warns that inline rules can't be
  mixed with separate `aws_network_acl_rule` resources for the same network ACL.
- `rule_no`: the order. AWS suggests numbering in steps of 10 or 100 so that rules can be inserted later.
- `protocol`: `tcp`, `udp`, `icmp`, or `-1` for all (then both ports must be 0).
- `icmp_type`, `icmp_code`: `-1` means every type and code. Their default is 0, which is only the echo reply.
- Rule 120 in and rule 100 out are the **ephemeral ports**: the ports clients pick for their side of a
  connection. AWS lists the ranges (many Linux kernels 32768-61000, Windows Server 2008 and later 49152-65535,
  Elastic Load Balancing and network address translation (NAT) gateways 1024-65535) and says that to cover them all "you can open ephemeral
  ports 1024-65535" (AWS, *Custom network ACLs for your VPC*). Outbound 100 carries web1's answers to web clients;
  inbound 120 carries the answers to web1's own requests, such as its calls to vpc-app (outbound 110).

Now test from `inet`, then read the records:

```bash on:inet
curl -s -m 3 http://198.51.100.10/
ping -c 3 -W 1 198.51.100.10
```

```bash on:ctl
flow-logs flow-web | grep -E " (0|8) [0-9]+ 1 "
```

```text
2 123456789012 eni-a50c5297a467ac6d9 203.0.113.10 10.30.1.10 0 0 1 3 252 1798164838 1798164840 ACCEPT OK
2 123456789012 eni-a50c5297a467ac6d9 10.30.1.10 203.0.113.10 0 0 1 3 252 1798164838 1798164840 REJECT OK
```

(The last two lines in one of the lab's test runs: your three pings, 84 bytes each. The lines above them are
earlier pings, ACCEPT both ways from before nacl-web, then ACCEPT and REJECT pairs.)

(The ports of an ICMP record may read `0 0`, as in AWS's example, or carry the ICMP type, depending on how
the record was made: the `grep` takes both.)

### What happened

The page still loads: inbound 100 lets the request in, outbound 100 lets the answer out to inet's ephemeral
port. Ping fails. The two ICMP records are the signature from AWS's own example: `ACCEPT` for the request
coming in, `REJECT` for the answer going out. A security group would never produce that pair, because it
allows the answers to anything it let in. So the refusal is at the subnet's edge, in nacl-web's **outbound**
rules, and none of them matches ICMP: the `*` rule denied it.

```show
title: "web1's own link, live: the answers web1 sends"
text: "Run the test \"inet pings web1\" while this card is live, after Task 3: each echo request reaches web1 and web1 sends an echo reply on this link. The reply is dropped one hop later, at the subnet's edge."
live:
  link: web1:eth1
  filter: ICMP
  after: 3
```

The card shows what the records only imply: web1 **did** answer; the answer died at the subnet's edge.

**Task 4.** Add the partner rule: outbound rule 120 in `nacl.tf`, allowing ICMP of every type and code to
anywhere, inside the `aws_network_acl` resource after rule 110. Apply it, ping again from `inet` and read the
records.

```hcl
  egress {
    rule_no    = 120
    protocol   = "icmp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
    icmp_type  = -1
    icmp_code  = -1
  }
```

```bash on:ctl
cd /root/cloud && tofu apply
```

```bash on:inet
ping -c 3 -W 1 198.51.100.10
```

The ping is answered, and the newest ICMP records are both `ACCEPT`. Task 3's `REJECT` records stay: a log is history.
The current state is the **newest** record of the answers, as the check reads it:

```bash on:ctl
flow-logs flow-web | awk '$4 == "10.30.1.10" && $5 == "203.0.113.10" && $8 == 1 {a = $0} END {print a}'
```

<details class="deeper"><summary>Going deeper: the awk command, argument by argument</summary>

- `awk` reads the records line by line; `$4`, `$5` and `$8` are the 4th, 5th and 8th fields (`srcaddr`,
  `dstaddr`, `protocol`), so the condition keeps ICMP from web1 to inet.
- `{a = $0}` keeps the whole line each time one matches; `END {print a}` prints the last one kept, the newest,
  because `flow-logs` prints the log oldest first.

</details>

```text
2 123456789012 eni-61e9f2e2c110ca417 10.30.1.10 203.0.113.10 0 0 1 2 168 1798244897 1798244898 ACCEPT OK
```

```quiz
question: "A colleague adds an outbound deny rule 90 for TCP 1024-65535 to 192.0.2.0/24 in nacl-web. A client at 192.0.2.7 then can't load the page. What will web1's flow log show?"
choices:
  - text: "ACCEPT for the client's request to port 80, REJECT for web1's answers to the client's ephemeral port"
    correct: true
    why: "Inbound 100 lets the request in; outbound 90 comes before 100 and denies the answers. The stateless pair again."
  - text: "One REJECT for the request, nothing else"
    why: "The request matches inbound rule 100 and is allowed; only the answers meet rule 90."
  - text: "Nothing: network ACL drops aren't recorded"
    why: "Traffic a network ACL refuses is recorded as REJECT."
```

## Part 4 — A custom format: the fields the default leaves out

**Why.** The default format says who talked to whom and whether it was allowed. It doesn't say which way a
flow went relative to the interface, which TCP packets it carried, or where the packet went next; and on an
interface that only passes traffic on, such as a NAT gateway or a firewall appliance, it doesn't show the real
client. A **custom format** adds those fields.

**Why the format grew.** At first the default fields were the whole record. AWS let you add more because the old
record "required additional computation and lookup to match IP addresses to instance IDs or to guess the
directionality of the flow".

Version 3 brought, among others, the TCP flags, which "allows to understand who
initiated or terminated the connection", and the packet-level addresses, which tell the address of "an
intermediate layer through which traffic flows, such as a NAT gateway" from the original one ([Stormacq,
2019](https://aws.amazon.com/blogs/aws/learn-from-your-vpc-flow-logs-with-additional-meta-data/)). Flow
direction and traffic path came in version 5 (AWS, *Flow log records*). Each field you add in Task 5 removes
one of those guesses.

<details class="deeper"><summary>Going deeper: when the format grew</summary>

The default fields were the whole record until September 2019, when AWS let you add more. Sébastien Stormacq
announced the change on the AWS News Blog, in the post this Part quotes for the reason ([Stormacq,
2019](https://aws.amazon.com/blogs/aws/learn-from-your-vpc-flow-logs-with-additional-meta-data/)).

</details>

**How.** A flow log's format is set when you create it, in its `log_format`. Rather than replace `flow-web1`,
whose records the earlier Tasks read, you add a **second** flow log on the same interface, with its own log
group, and keep the first. The fields you will add are `flow-direction`, `pkt-srcaddr` and `pkt-dstaddr`, `tcp-flags` and `traffic-path`
(AWS, *Flow log records*, Available fields; the fold below lists their values).

<details class="deeper"><summary>Going deeper: the custom fields of Task 5, and their values</summary>

| Field | Version | What it holds |
|---|---|---|
| `flow-direction` | 5 | `ingress` or `egress`, relative to the interface the record is for |
| `pkt-srcaddr`, `pkt-dstaddr` | 3 | the packet's own source and destination; `srcaddr` and `dstaddr` give the interface's own address instead where the interface is not the packet's sender (outgoing) or final receiver (incoming) |
| `tcp-flags` | 3 | finish (FIN) 1, synchronize (SYN) 2, reset (RST) 4, SYN-ACK 18, ORed over the interval: 3 is SYN and FIN, 19 is SYN-ACK and FIN; acknowledgment (ACK) and push (PSH) aren't recorded |
| `traffic-path` | 5 | for egress only: 1 through another resource in the same VPC (a transit gateway attachment is one), 8 through an internet gateway, 4 through a VPC peering connection in the Region, and others; `-` for ingress |


</details>

The record's `version` field becomes the highest version of the fields you chose: with a version 5 field in
it, every record starts with `5`.

```show
title: "One web request, two flow logs on the same interface"
text: "Simulated: inet fetches web1's page after Task 5; the default flow log and the custom one each write their own records for the same packets."
simplifies: "One record per direction per log group; the batching of records is left out."
stage:
  nodes:
    inet: {at: [80, 160], kind: host, label: "inet"}
    vr: {at: [460, 160], kind: router, label: "wrouter"}
    web: {at: [840, 160], kind: host, label: "web1"}
  links: [inet-vr, vr-web]
tables:
  "flow-web (default)":
    columns: [srcaddr, dstaddr, action]
    rows: []
  "flow-web-v5 (custom)":
    columns: [direction, srcaddr, dstaddr, tcp-flags, traffic-path]
    rows: []
simulate:
  - caption: "The request reaches web1's interface: one record in each log group. The custom one says ingress, and has no traffic-path: AWS fills it for egress only."
    send: [{path: [inet, vr, web], label: "SYN, GET /", color: "#e8590c"}]
    tables: {"flow-web (default)": {set: [["203.0.113.10", "10.30.1.10", "ACCEPT"]]}, "flow-web-v5 (custom)": {set: [["ingress", "203.0.113.10", "10.30.1.10", "SYN (2) ...", "-"]]}}
  - caption: "web1's answer leaves the interface: egress, and the router sends it to the internet gateway, so traffic-path is 8."
    send: [{path: [web, vr, inet], label: "SYN-ACK, page", color: "#c2255c"}]
    tables: {"flow-web (default)": {set: [["10.30.1.10", "203.0.113.10", "ACCEPT"]]}, "flow-web-v5 (custom)": {set: [["egress", "10.30.1.10", "203.0.113.10", "SYN-ACK (18) ...", "8"]]}}
  - caption: "In the end the default records tell you the flow was allowed both ways; the custom ones add which way each went, which TCP flags it carried and that the answer left through the internet gateway."
```

**Predict.** web1 also calls app1 on port 80, through the transit gateway. What `traffic-path` will the record
of web1's request to app1 show, and why not 8?

**Task 5.** On `ctl`, add a second flow log on web1's interface that writes to a new log group, `flow-web-v5`,
in a custom format. Apply it, then make traffic both ways: from `inet` to web1, and from web1 to app1.

```bash on:ctl
cat > /root/cloud/flowlogs-v5.tf <<'TF'
resource "aws_cloudwatch_log_group" "flow_web_v5" {
  name = "flow-web-v5"
}

resource "aws_flow_log" "web1_v5" {
  eni_id                   = aws_network_interface.web1.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_web_v5.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  log_format               = "$${version} $${interface-id} $${flow-direction} $${srcaddr} $${dstaddr} $${pkt-srcaddr} $${pkt-dstaddr} $${dstport} $${protocol} $${tcp-flags} $${traffic-path} $${action}"
  tags                     = { Name = "flow-web1-v5" }
}
TF
cd /root/cloud && tofu apply
```

Type `yes` at the plan of two resources. The new argument (Terraform AWS provider, *aws_flow_log*):

- `log_format`: the fields, in order, each written `${field}` as AWS wants it. In the HashiCorp Configuration Language (HCL) of `.tf`
  files, `${...}` starts an expression, so a literal `${` is written `$${`: OpenTofu sends AWS `${version}`.
- The rest is the same as Task 1. `flow-direction` and `traffic-path` make this a version 5 format.

```bash on:inet
curl -s http://198.51.100.10/
```

```bash on:web1
curl -s http://10.40.2.10/
```

After about 10 seconds, on `ctl`:

```bash on:ctl
flow-logs flow-web-v5
```

```text
5 eni-61e9f2e2c110ca417 ingress 203.0.113.10 10.30.1.10 203.0.113.10 10.30.1.10 80 6 3 - ACCEPT
5 eni-61e9f2e2c110ca417 egress 10.30.1.10 203.0.113.10 10.30.1.10 203.0.113.10 58846 6 19 8 ACCEPT
5 eni-61e9f2e2c110ca417 egress 10.30.1.10 10.40.2.10 10.30.1.10 10.40.2.10 80 6 3 1 ACCEPT
5 eni-61e9f2e2c110ca417 ingress 10.40.2.10 10.30.1.10 10.40.2.10 10.30.1.10 59884 6 19 - ACCEPT
5 eni-61e9f2e2c110ca417 ingress 203.0.113.10 10.30.1.10 203.0.113.10 10.30.1.10 0 1 0 - ACCEPT
5 eni-61e9f2e2c110ca417 egress 10.30.1.10 203.0.113.10 10.30.1.10 203.0.113.10 0 1 0 8 ACCEPT
5 eni-61e9f2e2c110ca417 ingress 203.0.113.10 10.30.1.10 203.0.113.10 10.30.1.10 0 1 0 - ACCEPT
5 eni-61e9f2e2c110ca417 egress 10.30.1.10 203.0.113.10 10.30.1.10 203.0.113.10 0 1 0 8 ACCEPT
```

### What happened

- **The direction is no longer a guess.** Each record of web1's answers to inet says `egress`, the requests
  `ingress`, whatever web1's address.
- **The path answers the Predict.** web1's answers to inet leave through the internet gateway: `8`. Its request
  to app1 goes to the transit gateway's attachment in vpc-web, which AWS counts as "another resource in the same
  VPC": `1`. The `ingress` records have `-`, because AWS fills `traffic-path` for egress only.
- **`pkt-srcaddr` equals `srcaddr` here**, because web1 sends and receives everything on its interface itself.

<details class="deeper"><summary>Going deeper: the TCP flags, and where pkt-srcaddr differs from srcaddr</summary>

- **The flags tell the story of the connection.** The request records carry SYN (2), with FIN (1) where the
  connection also closed in the same batch (3); web1's answers carry SYN-ACK (18), or 19 with FIN, the same
  values as AWS's *TCP flag sequence* example.
- **`pkt-srcaddr` equals `srcaddr` here.** web1 is the real sender and receiver of everything on its interface.
  The two pairs differ on an interface that passes traffic on: AWS's own examples show a NAT gateway's
  interface, where `dstaddr` is the NAT gateway's private address and `pkt-dstaddr` the host on the Internet, and
  a transit gateway's interface, where `srcaddr` is the transit gateway's address and `pkt-srcaddr` the client in
  the other VPC (AWS, *Flow log record examples*). The firewall appliances of this series are interfaces of that
  kind; the last lab of the series, `cloud-inspection-path-network-firewall`, puts this flow log on `fw1`.

</details>

```quiz
question: "A custom-format flow log on a NAT gateway's interface shows srcaddr 10.0.0.220 (the NAT gateway) and pkt-srcaddr 203.0.113.5 for a record. What is this record?"
choices:
  - text: "An answer from the host on the Internet, passed on by the NAT gateway to the instance behind it"
    correct: true
    why: "srcaddr is the interface's own address for outgoing traffic; pkt-srcaddr keeps the packet's real source, the Internet host."
  - text: "Traffic the NAT gateway itself started"
    why: "Then the packet's own source would be the NAT gateway too, and pkt-srcaddr would equal srcaddr."
  - text: "A rejected packet"
    why: "Addresses say nothing about the action; that is the action field."
```

<details class="deeper"><summary>Going deeper: other flow logs, and reading many records</summary>

- **More places to log.** AWS can also log a transit gateway's own traffic (Transit Gateway Flow Logs, with
  fields for the attachments a packet crossed), which this lab's cloud doesn't build (AWS, *Logging network
  traffic using Transit Gateway Flow Logs*). AWS Network Firewall writes flow logs of its own beside its alert
  logs, the subject of the `network-firewall` lab.
- **Reading at scale.** Real flow logs are millions of lines. AWS's answers are CloudWatch Logs Insights for a
  log group and Amazon Athena for an S3 bucket, both a query language over the fields. The same question over
  this lab's records is a line of `awk`: `flow-logs flow-web-v5 | awk '$3 == "egress" {n[$11]++} END {for (p in
  n) print p, n[p]}'` counts the egress records by traffic path.
- **Timing.** AWS delivers to CloudWatch Logs in about 5 minutes and to S3 in about 10, best effort (AWS, *Flow
  log records*, Aggregation interval). The lab's records come every 10 seconds.

</details>

## Three clouds compared

| What it does | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| record flows | VPC Flow Logs, for a VPC, subnet or network interface | virtual network flow logs, enabled on a virtual network | VPC Flow Logs, from sampled packets | cloudsync's reader on the VPC router, from nftables log rules: every packet, no sampling |
| format | default version 2 fields, or a custom format (versions 3 to 5 and later), one line per flow and direction | JSON (JavaScript Object Notation) flow tuples, with direction (`I`, `O`) and flow state (`B`, `C`, `E`, `D` for deny) | records in Cloud Logging | version 2, or a custom format: the version 2 to 5 fields it can know; AWS service names, tags and container fields are `-` |
| interval | 1 or 10 minutes | 1 minute | 5 seconds by default | about 10 seconds; `max_aggregation_interval` is stored but not used |
| denied traffic | `REJECT` records | flow state `D` | no record for ingress packets that firewall rules denied | `REJECT` records, from the security group's or network ACL's drop rule |
| subnet-edge stateless filter | network ACL | none: network security groups are stateful | none: VPC firewall rules are stateful | network ACLs as nftables rules on the VPC router |

Sources: the primer's Part 3 and its Reference (AWS *Flow log records*, the "This lab" column: cloudsync's
`flowlogs.py` and `flowlogd.py` in `images/auto/cloudsync`; Microsoft Learn *Virtual network flow
logs*, Google Cloud *VPC Flow Logs*). The last row: Azure network security groups and Google Cloud firewall
rules are both described as stateful on the pages in the Reference.

## Summary

- A flow log records the traffic of a VPC, a subnet or one network interface from outside the virtual machine, without slowing the traffic down.
- You created a flow log on web1's network interface with OpenTofu and read its records field by field; each direction of a flow has its own record, and web1 appears by its private address.
- ACCEPT says the cloud allowed the flow, not that the application answered it.
- A connection the security group refused leaves only inbound REJECT records, because web1 never saw it and had nothing to answer.
- A network ACL is stateless, so each allowed request needs a partner rule for its answers, and the answers go to the client's ephemeral port.
- You showed the network ACL's signature, an accepted request and a rejected answer, and fixed it by adding the missing outbound rule.
- A custom format adds what the default leaves out: you read each record's direction, its TCP flags and the path the packet took out of the interface.
- Real flow logs arrive minutes later and on a best-effort basis, while this lab's records come about every 10 seconds.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Log group | a named container of log streams in CloudWatch Logs, where a flow log can deliver | Concepts for this lab |
| Flow log record | one line per flow, per direction, per aggregation interval | Concepts for this lab |
| Aggregation interval | how long AWS may collect a flow before it writes a record | Concepts for this lab |
| Network ACL | a list of numbered allow and deny rules at the edge of a subnet | Concepts for this lab |
| Stateless | judging every packet by the rules alone, so that answers aren't allowed automatically | Concepts for this lab |
| Elastic IP address | web1's public address, which the internet gateway translates to its private one | Part 1 |
| Ephemeral ports | the ports clients pick for their side of a connection | Part 3 |
| Custom format | the fields, and their order, that you choose when you create a flow log | Part 4 |
| Flow direction | ingress or egress, relative to the interface the record is for | Part 4 |
| Packet-level addresses | the packet's own source and destination, kept even where an interface only passes traffic on | Part 4 |
| Traffic path | the way an outgoing packet left: 8 for an internet gateway, 1 for another resource in the same VPC | Part 4 |

## Verify

```bash
labctl check cloud-inspection-path-flow-logs
```

Every check reads either the flow log's records on `ctl` or a ping from `inet`. The records come in batches
about every 10 seconds: if a check fails right after a Task, run it again.

## Security lens

- **Flow logs are evidence; keep them where an attacker can't edit them.** The log group (or bucket) belongs in
  an account the workload's operators can't change, with a retention the auditors set.
- **`ACCEPT` is not "safe".** It says the cloud allowed the flow, nothing about what was in it. Part of the next
  lab, traffic mirroring, exists for that.
- **Wide ephemeral ranges are a trade-off.** Inbound rule 120 lets anyone reach TCP 1024-65535 at the subnet's
  edge; the security group is what keeps those ports closed on web1. AWS's advice is to put deny rules for
  ports you know are dangerous before the wide allow.
- **A flow log can't see everything.** AWS lists traffic it never records, among them the Amazon Domain Name System (DNS) server,
  the Dynamic Host Configuration Protocol (DHCP) and the instance metadata address 169.254.169.254 (AWS, *Flow log limitations*): don't build a detection
  that depends on them.

## Further consideration

1. web1's flow log shows 40 `REJECT` records a minute from many addresses to port 22. Is that an incident? What
   would you compare it with before you page anyone?
2. The auditors ask you to log every VPC in every account. Which choice between `ALL`, `ACCEPT` and `REJECT`,
   and between 60 and 600 seconds, would you make, and what does each cost you in detail or volume?
3. In production the record of Part 3's refused answer could arrive minutes after the ping. Which tool would you
   use instead to test a network ACL change before you apply it?

## Reference

- Amazon VPC User Guide, [*Logging IP traffic using VPC Flow Logs*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs.html) (collected outside the traffic path, no risk to performance, tasks flow logs help with); [*Flow log records*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-log-records.html) (version 2 fields, action, log-status, aggregation interval, typical delivery times and best-effort delivery, the version each field came in); [*Flow log record examples*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs-records-examples.html) (accepted and rejected records; the security group and network ACL ping example); [*Flow log limitations*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs-limitations.html)
- Amazon VPC User Guide, [*Control subnet traffic with network access control lists*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-network-acls.html) (one network ACL per subnet, rule order, stateless); [*Custom network ACLs for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/custom-network-acl.html) (the `*` rule, ephemeral port ranges by client, 1024-65535 with deny rules placed earlier)
- RFC 6335, [*Internet Assigned Numbers Authority (IANA) Procedures for the Management of the Service Name and Transport Protocol Port Number Registry*](https://www.rfc-editor.org/rfc/rfc6335.html) (Section 6, the Dynamic or Ephemeral Ports, 49152-65535)
- Amazon VPC User Guide, [*Infrastructure security in Amazon VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/infrastructure-security.html) (security groups as the primary mechanism; network ACLs as a secondary control and defense in depth; the comparison table)
- Jeff Barr, [*VPC Flow Logs – Log and View Network Traffic Flows*](https://aws.amazon.com/blogs/aws/vpc-flow-logs-log-and-view-network-traffic-flows/), AWS News Blog, June 10, 2015 (agents on instances before)
- Sébastien Stormacq, [*Learn From Your VPC Flow Logs With Additional Meta-Data*](https://aws.amazon.com/blogs/aws/learn-from-your-vpc-flow-logs-with-additional-meta-data/), AWS News Blog, September 11, 2019 (why version 3 fields were added: TCP flags, packet-level addresses)
- Terraform AWS provider, [*aws_flow_log*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/flow_log); [*aws_network_acl*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/network_acl)
- Microsoft Learn, [*Virtual network flow logs*](https://learn.microsoft.com/en-us/azure/network-watcher/vnet-flow-logs-overview); [*Network security groups*](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview)
- Google Cloud, [*VPC Flow Logs*](https://docs.cloud.google.com/vpc/docs/flow-logs); [*VPC firewall rules*](https://docs.cloud.google.com/firewall/docs/firewalls)
- moto documentation, [*EC2* coverage](https://docs.getmoto.org/en/latest/docs/services/ec2.html) (flow logs)
