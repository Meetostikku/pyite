# Inspection and visibility: firewalls as route targets, flow logs and mirrors

## Introduction

**What this module is about.** Two jobs that every network with something to protect has: putting a
firewall or another inspection device in the path of the traffic, and seeing what that traffic is. In a
cloud both need the provider's help.

**The problem.** In a data center, putting a firewall between two networks is physical work: you cable the firewall in
between, and every packet has to cross it. A cloud has no cables you can reach. Your virtual machines (VMs) hang off the provider's virtual router, and a packet goes wherever the route table says. So a firewall in a cloud is a
VM (or a managed service) that traffic reaches only because a route names it as the next hop.

That one fact explains most of this module. A missing route, and traffic goes around the firewall. Two
routes that send a flow's request and its reply to different firewalls, and a stateful firewall drops the
reply.

And because you can't put a tap on a cable either, seeing traffic needs the provider's own tools:
flow logs, which summarize who talked to whom, and mirrors, which copy the packets themselves.

**Where it came from.** None of these tools is old. Amazon Web Services (AWS) added them one at a time
between 2015 and 2020, and each launch post names the gap the new tool filled.

**Flow logs, 2015 (Part 3).** AWS launched VPC Flow Logs in June 2015. Jeff Barr's launch post says that,
until then, customers collected flow data by installing agents on their instances, which cost each instance
some overhead and saw only the flows that instance could see; the first flow logs went to CloudWatch Logs,
in capture windows of about 10 minutes ([Barr, 2015](https://aws.amazon.com/blogs/aws/vpc-flow-logs-log-and-view-network-traffic-flows/)).

**Traffic Mirroring, 2019 (Part 4).** AWS launched Traffic Mirroring in June 2019. Jeff Barr's launch post calls it a
"virtual fiber tap" and sells it against the tools teams had: with copies of the packets you can detect and
respond to attacks "more quickly than is possible with traditional log-based tools". At launch it copied
from Nitro-based instances only, and the post already pointed at a design for scale: mirror to a Network Load
Balancer with an auto-scaled fleet of sensors behind it ([Barr, 2019](https://aws.amazon.com/blogs/aws/new-vpc-traffic-mirroring/)).

**Ingress routing, 2019, and the gateway load balancer, 2020 (Part 5).** AWS announced ingress routing in
December 2019 and the gateway load balancer in November 2020; the Introduction of `platform-cloud-vpc-middlebox`,
in `cloud-foundations`, tells what gap each one filled.

**Appliance mode, 2020 (Part 2).** AWS's document history for transit gateways lists it as added
on October 29, 2020 ([AWS, *Document history for transit gateways*](https://docs.aws.amazon.com/vpc/latest/tgw/doc-history.html)).

**Network Firewall, 2020 (Part 7).** AWS launched it in November 2020, after security groups, network access control lists (network ACLs),
the AWS WAF web application firewall and AWS Shield, against distributed denial of service attacks. Channy Yun's launch post says customers wanted things those didn't
do, such as Uniform Resource Locator (URL) filtering on outbound flows and "pattern matching on packet data beyond IP/Port/Protocol", and that
the new service could import rules from community Suricata rulesets ([Yun, 2020](https://aws.amazon.com/blogs/aws/aws-network-firewall-new-managed-firewall-service-in-vpc/)).
Suricata is developed by the Open Information Security Foundation, a non-profit that has looked after it since 2009
([Suricata documentation, *What is Suricata*](https://docs.suricata.io/en/latest/what-is-suricata.html)).

**Where it's used today.** All three large clouds now offer each of these jobs under their own names; the
table "One job, three clouds" near the end of this reading lines them up. AWS's own guide lists what flow
logs help with, starting with diagnosing overly restrictive security group rules and monitoring the traffic
that reaches an instance (AWS, *Logging IP traffic using VPC Flow Logs*). Its Security Reference Architecture
describes three ways to deploy Network Firewall: in each Virtual Private Cloud (VPC), in a central inspection VPC, or both combined
(AWS, *Security Reference Architecture*, Network account). Azure is moving its flow logs from network
security groups (NSGs) to virtual networks: NSG flow logs retire on September 30, 2027 (Microsoft Learn, *NSG flow
logs overview*).

**Where this lesson fits.** This is the reading that opens the module *Inspection and visibility* in the Cloud
networking area, after `cloud-foundations`. Its Parts explain what the hands-on series
`cloud-inspection-path` then builds, one lab at a time: `cloud-inspection-path-flow-logs`, `cloud-inspection-path-traffic-mirroring`,
`cloud-inspection-path-ingress-routing`, `cloud-inspection-path-gwlb-geneve`,
`cloud-inspection-path-inspection-hub` and `cloud-inspection-path-network-firewall`. The module ends with
`cloud-inspection-troubleshooting`, three tickets where those tools answer different parts of the question.

## Before you start

This module builds on four things, and doesn't teach them again:

- **Cloud networking:** `cloud-foundations`: a VPC, its subnets and its route tables. You
  have built stateful security groups (`platform-cloud-vpc-security-groups`) and stateless network access
  control lists, or network ACLs (`platform-cloud-vpc-network-acls`), by hand in Linux, and joined VPCs with a
  transit gateway (`platform-cloud-connect-transit`).
- **Firewalls:** `firewall-reading-inspection`: what a stateful firewall tracks, and why it drops a reply it
  has no state for. This reading builds on it.
- **OpenTofu:** `auto-opentofu`: writing resources, reading a plan and applying it. The labs after this reading
  are written in OpenTofu against a mock of the AWS application programming interface (API).
- **Networking basics:** Internet Protocol (IP) addresses and prefixes; ports in the Transmission Control
  Protocol (TCP) and the User Datagram Protocol (UDP); the TCP handshake, which starts with a synchronize (SYN)
  packet; and ping, which uses the Internet Control Message Protocol (ICMP).

## The big picture

The card below does the same firewall job twice, once with a cable and once with a route.

```show
title: "A cable on premises, a route in a cloud"
text: "Simulated: the same firewall job done twice, once with a cable in a data center and once with a route in a VPC."
simplifies: "One router stands for the data center's switches and for the provider's VPC router; the firewall's own onward route is left out."
stage:
  nodes:
    vm: {at: [60, 160], kind: host, label: "web server"}
    vr: {at: [360, 160], kind: router, label: "router"}
    fw: {at: [360, 20], kind: server, label: "firewall"}
    out: {at: [680, 160], kind: cloud, label: "internet"}
  links: [vm-vr, vr-fw, vr-out]
tables:
  "what puts the firewall in the path":
    columns: [where, how]
    rows: []
simulate:
  - caption: "In a data center, the firewall sits on the cable between the server and the way out. Every packet crosses it because there is no other wire."
    send: [{path: [vm, vr, fw], label: "packet", color: "#e8590c"}]
    tables: {"what puts the firewall in the path": {set: [["data center", "a cable"]]}}
  - caption: "In a cloud there is no cable to move. The provider's router reads the subnet's route table, and with a default route to the internet gateway the packet goes straight out."
    send: [{path: [vm, vr, out], label: "packet", color: "#c2255c"}]
    tables: {"what puts the firewall in the path": {set: [["cloud, no route to it", "nothing: bypassed"]]}}
  - caption: "In the end one route line naming the firewall as the next hop does the cable's job. Seeing the traffic also needs the provider's tools: flow logs and mirrors."
    send: [{path: [vm, vr, fw], label: "packet", color: "#e8590c"}]
    tables: {"what puts the firewall in the path": {set: [["cloud, route to it", "the route's next hop"]]}}
```

## Concepts for this lesson

- **Appliance.** A VM that forwards other machines' traffic and acts on it: a firewall, an intrusion
  prevention system (IPS), a proxy. Cloud documents also call it a middlebox or a network virtual
  appliance (NVA).
- **Next hop.** The target a route sends matching packets to. In a cloud route table it is an object: an
  internet gateway, a transit gateway, or an appliance's network interface.
- **Stateful.** Keeping a table of the connections seen, so a reply is judged as part of its connection.
  A stateful device must see both directions of a flow.
- **Flow.** The packets that share one 5-tuple: source and destination address, source and destination
  port, and protocol.
- **Flow log.** A summary record per flow and interval: the 5-tuple, packet and byte counts, and whether
  the traffic was accepted or rejected. No payload.
- **Traffic mirror.** A full copy of packets from one interface, sent to a sensor for inspection.
- **Encapsulation.** Wrapping a packet in another header so it can travel to a place its own addresses
  wouldn't take it. Mirrors use Virtual Extensible LAN (VXLAN); AWS's gateway load balancer uses Generic
  Network Virtualization Encapsulation (Geneve).

## Part 1 — A firewall is a route target, not a cable

**Why.** Picture an office where the firewall sits in the wiring closet. To bypass it, someone has to move
a cable, and you would notice. In a VPC, every VM's traffic goes first to the provider's VPC router, which
reads the subnet's route table. If the table's default route points at the internet gateway, traffic
leaves straight to the internet, and a firewall VM in the next subnet sees none of it.

**How.** You insert the appliance by changing one route's target. Each cloud names that target
differently:

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| the route that steers traffic | route table entry whose target is the appliance's network interface or a Gateway Load Balancer endpoint (Part 5) | user-defined route (UDR) with next hop type **Virtual appliance** and the appliance's private address | static route whose next hop is an appliance VM (`next-hop-instance`, or `next-hop-address`, an address assigned to a VM), or an internal passthrough Network Load Balancer in front of several appliances |
| what the appliance VM needs | source/destination checking disabled on its interface, so it may forward traffic not addressed to it (the check `platform-cloud-vpc-no-layer2` builds) | **Enable IP forwarding** on its network interface, plus forwarding in its own operating system | `can-ip-forward` set on the VM |
| where the appliance goes | a subnet separate from the source and destination traffic | its own subnet: Microsoft warns that the same subnet can make a routing loop | the route's VM, or the load balancer's backends |

The appliance's own subnet has a different route table, the one that sends traffic on to its real
destination. So the path is: VM, VPC router, appliance, VPC router again, destination. No cable moved;
only a line in a table changed.

**Why the check is on by default, and what turning it off costs.** An ordinary VM should only send and
receive its own traffic. AWS enforces that: each instance performs source/destination checks by default,
which means it "must be the source or destination of any traffic it sends or receives" ([AWS, *Disable
source/destination checks*](https://docs.aws.amazon.com/vpc/latest/userguide/work-with-nat-instances.html#EIP_Disable_SrcDestCheck)).

An appliance's whole job breaks that rule: it receives packets addressed to web1 and sends packets from the
client. So the check goes off on the appliance's interface only, and every other VM keeps it. The price is
that, on that interface, the provider no longer refuses traffic that isn't the VM's own; what the appliance
forwards is now decided by the appliance's own configuration.

**Why the appliance needs a subnet of its own.** AWS's route tables act on traffic that leaves a subnet
through its router; traffic between two interfaces of the same subnet goes over layer 2, "so the rules do not
apply to this traffic" ([AWS, *Gateway route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/gateway-route-tables.html)).

An appliance placed among the VMs it guards would be passed by their traffic to each other. AWS's appliance
considerations list the separate subnet as a requirement and say "You cannot route traffic between hosts in the
same subnet through an appliance" (AWS, *Example routing options*); they don't state a reason, but the layer 2
rule above fits both.

```show
title: "One route line puts a firewall in the path"
text: "Simulated: a VM's default route first points at the internet gateway, then at the firewall's network interface."
simplifies: "One VPC router stands for the provider's router in every subnet; the firewall's own subnet route table is one step."
stage:
  nodes:
    vm: {at: [80, 160], kind: host, label: "web1 10.0.1.10"}
    vr: {at: [380, 160], kind: router, label: "VPC router"}
    fw: {at: [380, 20], kind: server, label: "firewall eni-fw"}
    igw: {at: [680, 160], kind: gateway, label: "internet gateway"}
    inet: {at: [920, 160], kind: cloud, label: "internet"}
  links: [vm-vr, vr-fw, vr-igw, igw-inet]
tables:
  "web1's route table":
    columns: [destination, target]
    rows:
      - ["10.0.0.0/16", "local"]
      - ["0.0.0.0/0", "igw"]
simulate:
  - caption: "web1 sends a request to the internet. Its subnet's default route names the internet gateway, so the VPC router sends it straight out. The firewall never sees it."
    send: [{path: [vm, vr, igw, inet], label: "request", color: "#e8590c"}]
  - caption: "You change one line: 0.0.0.0/0 now targets the firewall's network interface, eni-fw."
    tables: {"web1's route table": {set: [["0.0.0.0/0", "eni-fw"]]}}
  - caption: "The next request goes from the VPC router to the firewall, which checks it against its policy."
    send: [{path: [vm, vr, fw], label: "request", color: "#e8590c"}]
  - caption: "The firewall's own subnet has a route table whose default route is the internet gateway, so the allowed request leaves there. In the end, no cable moved: a route target did."
    send: [{path: [fw, vr, igw, inet], label: "request", color: "#e8590c"}]
```

**Predict.** A second subnet in the same VPC still has a route table whose default route targets the
internet gateway. What does the firewall see of that subnet's traffic?

<details class="deeper"><summary>Answer</summary>

Nothing. Each subnet uses the route table associated with it, and that table sends traffic to the internet
gateway directly. Inspection covers exactly the subnets whose tables name the appliance, which is why the
troubleshooting lab starts by reading every subnet's table.

</details>

```quiz
question: "A firewall VM runs in its own subnet of a VPC, but its counters show no traffic from the web subnet. What do you check first?"
choices:
  - text: "The web subnet's route table: whether its routes name the firewall's network interface as the target"
    correct: true
    why: "In a cloud, traffic reaches an appliance only through a route that names it; there is no cable to put it in the path."
  - text: "The cable between the web subnet and the firewall"
    why: "There is no cable you control; the provider's router follows the route table."
  - text: "The firewall's own route table"
    why: "That table decides where the firewall sends traffic on, not whether traffic reaches it."
```

## Part 2 — Both directions through the same appliance

**Why.** A stateful firewall allows a reply because it saw the request (`firewall-reading-inspection`,
"Both directions, or nothing"). If the request passes appliance 1 and the reply comes back through
appliance 2, appliance 2 has no state for it and drops it. On premises one firewall pair shares state. In
a cloud you often run one appliance per availability zone, separate VMs that share nothing, so the
network has to keep each flow on one of them.

**How.** AWS's transit gateway shows the problem plainly. Without help, a transit gateway tries to keep
traffic in the availability zone it came from (AWS, *How AWS Transit Gateway works*). Take a client in zone
1 of VPC A and a server in zone 2 of VPC B, both inspected in a central inspection VPC with an appliance in
each zone:

1. The request enters the transit gateway in zone 1 and goes to the zone 1 appliance, which records it.
2. The server's reply enters in zone 2 and goes to the zone 2 appliance.
3. That appliance never saw the request and drops the reply. AWS's documentation draws exactly this case.

The fix is **appliance mode**, set on the inspection VPC's attachment. With it on, the transit gateway
picks one network interface in the appliance VPC with a flow hash, uses it for the life of the flow, and
sends the return traffic to the same one. AWS adds two conditions: connect exactly one transit gateway to
the appliance VPC, because transit gateways share no flow state, and expect drops when traffic reaches the
inspection VPC from a different gateway, such as an internet gateway, than the attachment it returns on.

**What appliance mode buys, and what it costs.** The fix lives in the transit gateway, the one device that
sees both directions of every flow; the appliances keep their own tables and share nothing with each other.
AWS's documentation doesn't say why zone-local forwarding is the default.

The page does say what changes when you leave it:
without appliance mode, traffic "is kept to the originating Availability Zone", crossing zones only when a
zone fails or the attachment has no subnet there; with it on, the transit gateway may send a flow to any zone
of the inspection VPC that has a subnet association, so turning it on for an existing attachment can move
flows that already run ([AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html)).

The other cost is the condition above: each transit gateway keeps its own session affinity, so the
inspection VPC can hang off only one.

The other clouds have their own versions of the same rule:

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| how symmetry is kept | transit gateway appliance mode; a Gateway Load Balancer's flow stickiness | Gateway Load Balancer keeps flow stickiness to one backend instance | internal passthrough Network Load Balancer with symmetric hashing: the same hash for both directions of a flow |
| a warning in the docs | gateway route tables (Part 5): return traffic must use the same appliance; asymmetric routing is not supported | UDR equal-cost multipath to several appliances doesn't ensure return-path symmetry | symmetric hashing supports only some session affinity settings |

```show
title: "Appliance mode off, then on"
text: "Simulated: a client in zone 1 and a server in zone 2, with an inspection appliance in each zone behind a transit gateway."
simplifies: "The transit gateway is one node and each VPC is one host; the inspection VPC's own route tables are left out."
stage:
  nodes:
    a: {at: [80, 160], kind: host, label: "client zone 1"}
    tgw: {at: [460, 160], kind: router, label: "transit gateway"}
    fw1: {at: [460, 20], kind: server, label: "appliance zone 1"}
    fw2: {at: [460, 300], kind: server, label: "appliance zone 2"}
    b: {at: [860, 160], kind: host, label: "server zone 2"}
  links: [a-tgw, tgw-fw1, tgw-fw2, tgw-b]
tables:
  "appliance state":
    columns: [appliance, knows the flow]
    rows:
      - ["zone 1", "no"]
      - ["zone 2", "no"]
simulate:
  - caption: "Appliance mode off. The client's SYN enters in zone 1, and the transit gateway keeps it in zone 1: the zone 1 appliance records the flow and passes it."
    send: [{path: [a, tgw, fw1], label: "SYN", color: "#e8590c"}, {path: [fw1, tgw, b], label: "SYN", color: "#e8590c", at: 1.6}]
    tables: {"appliance state": {set: [["zone 1", "yes"]]}}
  - caption: "The server's SYN-ACK enters in zone 2, so the transit gateway sends it to the zone 2 appliance. It has no state for this flow and drops it."
    send: [{path: [b, tgw], label: "SYN-ACK", color: "#c2255c"}, {from: tgw, to: fw2, label: "SYN-ACK", color: "#c92a2a", drop: "no state", at: 0.8}]
  - caption: "Appliance mode on, on the inspection VPC's attachment. The transit gateway hashes the flow and picks the zone 1 appliance for both directions."
    send: [{path: [b, tgw, fw1], label: "SYN-ACK", color: "#c2255c"}]
  - caption: "The zone 1 appliance matches the reply to the SYN it saw and passes it. In the end both directions crossed one appliance, and the connection opens."
    send: [{path: [fw1, tgw, a], label: "SYN-ACK", color: "#c2255c"}]
```

**Predict.** With appliance mode off, a client and a server in the *same* zone talk through the inspection
VPC. Does their connection work?

<details class="deeper"><summary>Answer</summary>

Yes. Both directions enter the transit gateway in the same zone, so both go to that zone's appliance. That
is why the problem hides in testing: it appears only for flows between zones, and only for some of them.
In `cloud-inspection-path-inspection-hub` you run crafted flows across zones with the lever off and on and
compare the runs.

</details>

```quiz
question: "Why does a central inspection VPC with one appliance per zone need transit gateway appliance mode?"
choices:
  - text: "Without it, a flow between zones can return through the other zone's appliance, which has no state for it and drops it"
    correct: true
    why: "The transit gateway keeps traffic in its source zone by default; appliance mode uses one interface, chosen by flow hash, for both directions."
  - text: "Without it, the transit gateway can't route to the inspection VPC at all"
    why: "Routing works; the problem is which appliance each direction reaches."
  - text: "It makes the two appliances share their connection tables"
    why: "The appliances share nothing; appliance mode avoids the need by keeping each flow on one of them."
```

## Part 3 — Flow logs: who talked to whom

**Why.** When an application can't reach a database, the first question is whether packets even arrived,
and whether a rule refused them. Running a capture on every VM is slow and needs access to the VM. A flow
log answers from outside: AWS records each flow on a network interface, with the decision, and collects it
outside the path of the traffic, so it doesn't slow the traffic down (AWS, *Logging IP traffic using VPC
Flow Logs*).

**What the design gains, and what it costs.** Before flow logs, customers
installed agents on each instance, which cost it some overhead and saw only the flows it could see (Introduction). Today's guide states one gain of the design: the data is collected "outside of the path of your network
traffic", so a flow log doesn't affect throughput or latency ([AWS, *Logging IP traffic using VPC Flow
Logs*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs.html)).

The price is the one the list below spells out:
records are summaries, delivered minutes later, and they carry no payload. Every field in a record answers
one question about a flow: who talked, on what port and protocol, how much moved, when, and whether the
cloud allowed it.

**How.** A flow log can be created for a VPC, a subnet or one network interface, and sent to Amazon
CloudWatch Logs, Amazon S3 or Amazon Data Firehose. Each record is one line of fields separated by spaces.
The default format is the version 2 fields, in a fixed order you can't change:

```text
2 123456789010 eni-1235b8ca123456789 172.31.16.139 172.31.16.21 20641 22 6 20 4249 1418530010 1418530070 ACCEPT OK
```

That is AWS's own example: Secure Shell (SSH) accepted to an interface. Read it field by field:

| # | Field | In the example | Meaning |
|---|---|---|---|
| 1 | `version` | `2` | the record format's version |
| 2 | `account-id` | `123456789010` | the account that owns the interface |
| 3 | `interface-id` | `eni-1235b8ca123456789` | the network interface the record is for |
| 4, 5 | `srcaddr`, `dstaddr` | `172.31.16.139`, `172.31.16.21` | source and destination address |
| 6, 7 | `srcport`, `dstport` | `20641`, `22` | source and destination port; 22 is SSH |
| 8 | `protocol` | `6` | the Internet Assigned Numbers Authority (IANA) protocol number: 6 is TCP, 17 UDP, 1 ICMP |
| 9, 10 | `packets`, `bytes` | `20`, `4249` | counted during the interval |
| 11, 12 | `start`, `end` | `1418530010`, `1418530070` | first and last packet in the interval, in Unix seconds |
| 13 | `action` | `ACCEPT` | `ACCEPT`, or `REJECT` when security groups or network ACLs didn't allow it |
| 14 | `log-status` | `OK` | `OK`; `NODATA` for no traffic in the interval; `SKIPDATA` when records were skipped |

The most useful trick is telling a security group from a network ACL. A security group is stateful: a
reply to allowed traffic is allowed. A network ACL is stateless: the reply needs its own rule. AWS's
example: a home computer pings an instance, the network ACL allows ICMP in but not out. The log shows two
records on the instance's interface, an `ACCEPT` for the request and a `REJECT` for the reply. If the
security group had refused the ping, there would be one `REJECT` and no reply record at all.

What a flow log is not:

- **Not every packet.** AWS lists traffic it never records, among them traffic to the Amazon Domain Name System (DNS) server,
  the Dynamic Host Configuration Protocol (DHCP), the instance metadata address `169.254.169.254`, the time service at `169.254.169.123`,
  the Address Resolution Protocol (ARP), and
  traffic to the VPC router's reserved address (AWS, *Flow log limitations*).
- **Not immediate.** A record covers an aggregation interval of up to 10 minutes by default, or 1 minute
  if you choose it (always 1 minute or less on Nitro-based instances). Delivery then takes typically about
  5 minutes to CloudWatch Logs and 10 to S3, on a best-effort basis.
- **Not the content.** No payload, no reason beyond the action. Which rule refused it isn't in the record.
- **Not editable.** A flow log's format can't be changed after it is created; you delete it and make a new
  one.

```show
title: "Two records that point at the network ACL"
text: "Simulated, after AWS's own example: a ping from a home computer to an instance whose network ACL allows ICMP in but not out."
simplifies: "The VPC router stands for the subnet edge where the network ACL applies; one record per direction, not per packet."
stage:
  nodes:
    home: {at: [80, 160], kind: host, label: "home 203.0.113.12"}
    vr: {at: [460, 160], kind: router, label: "subnet edge: NACL"}
    vm: {at: [860, 160], kind: host, label: "instance 172.31.16.139"}
  links: [home-vr, vr-vm]
tables:
  "flow log on the instance's interface":
    columns: [srcaddr, dstaddr, action]
    rows: []
simulate:
  - caption: "The echo request arrives. The network ACL's inbound rules allow ICMP and so does the security group: it reaches the instance."
    send: [{path: [home, vr, vm], label: "echo request", color: "#e8590c"}]
    tables: {"flow log on the instance's interface": {set: [["203.0.113.12", "172.31.16.139", "ACCEPT"]]}}
  - caption: "The instance answers. The security group is stateful, so the reply passes it even without an outbound rule."
    send: [{from: vm, to: vr, label: "echo reply", color: "#c2255c"}]
  - caption: "The network ACL is stateless and its outbound rules don't allow ICMP, so it drops the reply."
    send: [{from: vr, to: home, label: "echo reply", color: "#c92a2a", drop: "NACL: no outbound rule"}]
    tables: {"flow log on the instance's interface": {set: [["172.31.16.139", "203.0.113.12", "REJECT"]]}}
  - caption: "In the end the log shows ACCEPT in and REJECT out. A security group would have let the reply out, so the pair points at the network ACL."
```

The other clouds log flows too, in their own shapes. **Azure** records virtual network flow logs, in JSON
(JavaScript Object Notation) collected at one-minute intervals, with a direction (`I` or `O`) and a flow
state: `B` begin, `C` continuing, `E` end, `D` deny. Its older network security group (NSG) flow logs can
no longer be created and retire on September 30, 2027.

**Google Cloud**'s VPC Flow Logs work from
*sampled* packets, with a sampling rate that varies with the host's load, an aggregation interval of 5
seconds by default, and no record for ingress packets that firewall rules denied.

**Predict.** A flow log shows a `REJECT` record for packets from `198.51.100.7` to your web server on port
443, and no record in the other direction. Which do you suspect, the security group or the network ACL?

<details class="deeper"><summary>Answer</summary>

Either can do it on the way in: a single `REJECT` and no reply record means the request itself was
refused. To tell them apart, read both: the security group's inbound rules for 443, and the subnet network
ACL's inbound rules in order. The ACCEPT-then-REJECT pair is the pattern only a network ACL makes. You
practice both in `cloud-inspection-path-flow-logs`.

</details>

```quiz
question: "A default AWS flow log shows ACCEPT for a ping to an instance and REJECT for the instance's reply. What does that tell you?"
choices:
  - text: "A stateless network ACL refused the reply, because a stateful security group would have allowed it"
    correct: true
    why: "Security groups allow replies to allowed traffic; network ACLs judge the reply on its own rules."
  - text: "The security group refused the request"
    why: "Then the request would be REJECT and no reply would exist."
  - text: "The instance's own firewall dropped the request"
    why: "The request was recorded as ACCEPT on the interface; the reply was refused by the network."
```

## Part 4 — Traffic mirroring: a copy of the packets

**Why.** A flow log says that a flow happened; it can't say what was in it. An intrusion detection system
(IDS) or a troubleshooter often needs the packets themselves. On premises you'd use a switch's mirror port
(`security-detection-mirroring`). AWS's Traffic Mirroring does the same at a network interface and sends
the copies over the network to a sensor.

**How.** Four objects (AWS, *What is Traffic Mirroring?*):

| Object | What it is | Example |
|---|---|---|
| source | the network interface to copy from | web1's interface |
| target | where copies go: another instance's network interface, a Network Load Balancer with a UDP listener on port 4789, or a Gateway Load Balancer endpoint | the sensor's interface |
| filter | numbered inbound and outbound rules, lowest number first; the first match decides | rule 10: accept TCP to port 80 |
| session | ties one source, one filter and one target together, with a session number | session 1 |

Filters are strict. With no rules, nothing is mirrored, and with no outbound rules no outbound traffic is.
Sessions on one interface are evaluated by ascending session number, and each packet is mirrored once.

Each copy travels inside a VXLAN header (Request for Comments (RFC) 7348) to the target on UDP port 4789, the well-known VXLAN
port. The outer source address is the source interface's primary address; the VXLAN network identifier
(VNI) is the one you give the session, or a random one AWS picks. AWS warns that the VNI is only a label it
doesn't validate, so it is no proof of where a copy came from.

The sensor strips the outer headers and reads the original packet. One trap for later: flow logs don't
record the mirrored copies on the source interface, only at the target.

```show
title: "A filter decides what the sensor gets"
text: "Simulated: web1 is mirrored to a sensor with one filter rule, inbound accept TCP port 80."
simplifies: "The VPC router stands for the provider's network; one copy per request is drawn."
stage:
  nodes:
    client: {at: [80, 160], kind: host, label: "client"}
    vr: {at: [440, 160], kind: router, label: "VPC router"}
    web: {at: [820, 160], kind: host, label: "web1 (source)"}
    sensor: {at: [440, 20], kind: server, label: "sensor (target)"}
  links: [client-vr, vr-web, vr-sensor]
tables:
  "mirrored?":
    columns: [traffic, copy sent]
    rows: []
simulate:
  - caption: "The client sends an HTTP request to web1. It arrives as usual."
    send: [{path: [client, vr, web], label: "TCP 80", color: "#e8590c"}]
  - caption: "Inbound rule 10 matches TCP port 80, so a copy wrapped in VXLAN on UDP 4789 goes from web1's interface to the sensor."
    send: [{path: [web, vr, sensor], label: "VXLAN 4789 copy", color: "#1c7ed6"}]
    tables: {"mirrored?": {set: [["HTTP to web1", "yes"]]}}
  - caption: "The client opens SSH to web1. No rule matches port 22, so no copy is made."
    send: [{path: [client, vr, web], label: "TCP 22", color: "#e8590c"}]
    tables: {"mirrored?": {set: [["SSH to web1", "no rule matches"]]}}
  - caption: "web1's replies are outbound, and the filter has no outbound rules, so they aren't copied either. In the end the sensor sees only what the filter's rules name."
    send: [{path: [web, vr, client], label: "reply", color: "#c2255c"}]
    tables: {"mirrored?": {set: [["web1's replies", "no outbound rules"]]}}
```

**Azure** has virtual network TAP (Terminal Access Point), which streams a VM's traffic to a collector; Microsoft's page marks it
as public preview in selected regions, with limits such as no IPv6. The destination must allow traffic to UDP
port 4789, and Microsoft's own demonstration post describes the copies as VXLAN-encapsulated, on a port that
can't be changed.

**Google Cloud**'s Packet Mirroring copies all traffic and packet data, headers and payload,
without sampling, to collectors behind an internal passthrough Network Load Balancer, with filters by
protocol, address range and direction. It mirrors the packets without encapsulation; Google's newer
out-of-band Network Security Integration wraps its copies in Geneve on UDP 6081 instead.

**Predict.** Your sensor shows the clients' requests to web1 but none of web1's answers. What is the first
thing to look at?

<details class="deeper"><summary>Answer</summary>

The filter's outbound rules. AWS mirrors no outbound traffic when a filter has no outbound rules, and
web1's answers leave its interface outbound. `cloud-inspection-path-traffic-mirroring` has you add the rule
and watch the answers appear in the sensor's capture.

</details>

<details class="deeper"><summary>Going deeper: what a mirror costs the source, and what it can't copy</summary>

- **Bandwidth.** Mirrored traffic counts toward the source instance's bandwidth. When the instance's traffic
  goes over its bandwidth or packets-per-second limits, AWS drops the mirrored copies first, so production
  traffic keeps priority (AWS, *Traffic Mirroring limitations*). Google says the same of Packet Mirroring:
  mirroring consumes the mirrored instance's bandwidth, and mirrored egress adds to its normal egress.
- **Size.** The encapsulation adds 54 bytes to every IPv4 copy (74 for IPv6). With a single instance as the
  target, a copy bigger than the target's maximum transmission unit (MTU) is truncated, so AWS advises a source MTU 54 bytes below the
  target's (AWS, *Traffic Mirroring limitations*). Through a Gateway Load Balancer endpoint, whose load
  balancer takes packets up to 8,500 bytes, the largest original packet delivered whole is 8,446 bytes (AWS,
  *Traffic mirror targets*).
- **Rate.** For instances not in a placement group, AWS says a mirrored flow should stay under 2.5 Gbps or its
  copies are dropped, and small average packet sizes can drop copies at lower rates (AWS, *Traffic Mirroring
  limitations*).
- **What never reaches the copy.** Inbound traffic that the source's security group or network ACL drops is not
  mirrored, and mirrored outbound traffic isn't subject to the source's outbound security group rules (AWS,
  *Traffic mirror targets*).
- **Encrypted traffic.** A mirror copies what is on the wire. Inside a Transport Layer Security (TLS) connection the sensor gets encrypted
  bytes, not the request: this module's labs use plain Hypertext
  Transfer Protocol (HTTP) so the sensor can read the path. A firewall that
  must read inside TLS has to take part in the connection, as Network Firewall's and Azure Firewall Premium's
  TLS inspection do (Part 7).
- **Out of order.** With a Network Load Balancer or Gateway Load Balancer endpoint as the target, copies may
  arrive out of order; AWS suggests a network interface target for monitoring software that can't handle it.

</details>

<details class="deeper"><summary>Going deeper: why VXLAN on UDP 4789, and why the VNI is not a trust boundary</summary>

VXLAN wasn't designed for mirroring. RFC 7348 defined it to fix problems of virtualized data centers, among
them too few virtual LANs (VLANs): "The current VLAN limit of 4094
is inadequate", the spanning tree protocol blocks links to avoid loops, and top-of-rack switches had to learn
the address of every VM rather than one per server ([RFC 7348 §1, §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)).

Its answer is to carry the whole Ethernet frame inside UDP over an ordinary routed network, behind an 8-byte
header with a 24-bit VXLAN Network Identifier, which "allows up to 16 M VXLAN segments". AWS reused that
format for its mirrors: the launch post says copies are "encapsulated as specified in RFC 7348"
([Barr, 2019](https://aws.amazon.com/blogs/aws/new-vpc-traffic-mirroring/)), which is why any tool with a
VXLAN decoder can read them.

Three rules of the RFC show up in what a sensor receives. The outer UDP source port should be "calculated
using a hash of fields from the inner packet", in the dynamic range 49152 to 65535, "to enable a level of
entropy for the ECMP/load-balancing" of the traffic, ECMP being equal-cost multipath routing; AWS's copies likewise take their source port from a hash
of the original packet's 5-tuple, so one flow's copies keep one outer port ([RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5);
AWS, *Packet format*).

The outer UDP checksum "SHOULD be transmitted as zero", and receivers must accept that.
And "VTEPs MUST NOT fragment VXLAN packets" (§4.3), a VTEP being a VXLAN tunnel endpoint: the RFC asks
instead for network MTUs big enough for the extra headers. AWS's advice above, a source MTU 54 bytes below
the target's, answers the same lack of room, there to keep copies from being truncated.

The RFC is also frank about security. Its Section 7 says VXLAN "does not incorporate specific measures"
against a rogue endpoint injecting spoofed frames, and leans on what the IP network around it can do instead:
5-tuple access lists, which the UDP encapsulation makes possible, and IPsec where traffic needs authentication
([RFC 7348 §7](https://www.rfc-editor.org/rfc/rfc7348.html#section-7)).

AWS's warning is the same idea at
the cloud's scale: the VNI "is a caller-chosen label that AWS does not validate or authenticate", and it
isn't guaranteed unique across accounts that share one target (AWS, *Packet format*). What a sensor can rely
on is which addresses may reach it on UDP 4789, the job of the target's security group.

**The two encapsulations (Parts 4 and 5).** VXLAN came first, as RFC 7348 in August 2014; the Introduction of
`platform-cloud-vpc-no-layer2`, in `cloud-foundations`, tells who wrote it. Geneve's RFC 8926 is a
Standards Track document edited by J. Gross, I. Ganga of Intel and T. Sridhar of VMware and published in November
2020 ([RFC 8926](https://www.rfc-editor.org/rfc/rfc8926.html)).

</details>

```quiz
question: "What does a sensor receiving AWS traffic mirror copies have to do before it can inspect them?"
choices:
  - text: "Remove the outer VXLAN headers that carried each copy on UDP port 4789 to reach the original packet"
    correct: true
    why: "Mirrored traffic is encapsulated in VXLAN and sent to the target; the original packet is inside."
  - text: "Nothing: copies arrive as if the sensor were the destination"
    why: "The copies are addressed to the target inside an outer header; the inner packet keeps its own addresses."
  - text: "Decrypt them with the source's key"
    why: "Mirroring adds no encryption; a copy is encrypted only if the application encrypted it."
```

## Part 5 — Ingress routing and the gateway load balancer

**Why.** Parts 1 and 2 steer traffic that *leaves* a subnet. Traffic arriving from the internet is the
harder case: it enters through the internet gateway and goes straight to the subnet. And one appliance VM
per zone is fragile: when it fails, its zone loses inspection, and adding a second means splitting traffic
between them without breaking Part 2's rule.

AWS answers the first problem with ingress routing and the second with the gateway load balancer, which it added about a year later (Introduction).

**How.** **Ingress routing** is a route table associated with the internet gateway itself, a *gateway
route table* (AWS, *Gateway route tables*). Its routes may target only `local`, a Gateway Load Balancer
endpoint or an appliance's network interface, and their destinations must be the VPC's whole range or one
subnet's whole range. A route `10.0.1.0/24 → appliance` sends everything arriving for that subnet to the
appliance first. AWS states the condition again: the return traffic from the subnet must use the same
appliance, as asymmetric routing isn't supported.

A **Gateway Load Balancer** (GWLB) puts a fleet of appliances behind one next hop (AWS, *What is a Gateway Load
Balancer?*):

- It works at layer 3, listens for all IP packets on all ports, and sends each flow to a registered
  appliance.
- It keeps **flow stickiness** to one appliance by 5-tuple by default, or by 3-tuple or 2-tuple, so both
  directions of a flow reach the same appliance.
- It talks to the appliances with **Geneve** (RFC 8926) on UDP port 6081: it wraps the original packet,
  addresses and all, in a Geneve header. The appliance sees the client's real source address, decides, and
  sends the packet back the same way.
- Your VPC reaches it through a **Gateway Load Balancer endpoint**, a target your route tables can name,
  in a subnet of its own, separate from the application's.

AWS's Geneve header also carries its own information as Type-Length-Value (TLV) options, in option class
`0x0108`, which appliances must decapsulate. AWS documents the format in a blog post the target group page
links to.

**Why Geneve instead of VXLAN.** A mirror's copy only has to arrive. A gateway load balancer's packet has
to come back, and the load balancer must know where it belongs: AWS's integration blog post explains that
appliances may serve several customers with overlapping address ranges, so the load balancer sends extra
information with every packet, such as the endpoint's ID, a flow cookie and an attachment ID, as Geneve TLV
options. It also says AWS evaluated VXLAN and Generic Routing Encapsulation (GRE) as alternatives, and that
they "couldn't meet above requirements due to its fixed size fields" ([Kulkarni, 2020](https://aws.amazon.com/blogs/networking-and-content-delivery/integrate-your-custom-logic-or-appliance-with-aws-gateway-load-balancer/)).

Geneve's header can carry that: RFC 8926 gives the options a 6-bit length in 4-byte
multiples, so the header runs from 8 to 260 bytes, and a 16-bit Option Class as a namespace for an
option's type ([RFC 8926 §3.4, §3.5](https://www.rfc-editor.org/rfc/rfc8926.html#section-3.5)).

An
option's critical bit says what to do with one a receiver doesn't understand: if it is set, "the packet MUST
be dropped". The costs are the ones the fold
"the gateway load balancer's limits" lists, 68 bytes of headers and no fragmentation, and a tunnel that, like VXLAN, "does not have any inherent
security mechanisms" (RFC 8926 §6).

```mermaid
sequenceDiagram
  participant C as client
  participant I as igw
  participant E as GWLB endpoint
  participant G as GWLB
  participant A as appliance 1
  participant W as web1
  C->>I: request to web1
  I->>E: gateway route: 10.0.1.0/24
  E->>G: request
  G->>A: Geneve UDP 6081
  A->>G: Geneve, allowed
  G->>E: request
  E->>W: request
```

**Azure** has its own Gateway Load Balancer, chained to a public load balancer or a VM's public address
and carrying traffic to the appliances in VXLAN; in **Google Cloud**, third-party appliances sit behind the
internal load balancer from Part 1. Each cloud also sells a managed firewall that does the appliance's job
for you: AWS Network Firewall, Azure Firewall and Cloud Next Generation Firewall (NGFW), in Part 7.

```show
title: "In through a gateway load balancer, and back the same way"
text: "Simulated: the internet gateway's route table sends traffic for web1's subnet to a gateway load balancer endpoint."
simplifies: "Each gateway, endpoint and load balancer is one node; the provider's routers between them are left out."
stage:
  nodes:
    inet: {at: [60, 60], kind: cloud, label: "client"}
    igw: {at: [260, 60], kind: gateway, label: "internet gateway"}
    gwlbe: {at: [480, 60], kind: router, label: "GWLB endpoint"}
    web: {at: [480, 280], kind: host, label: "web1 10.0.1.10"}
    gwlb: {at: [720, 60], kind: router, label: "gateway LB"}
    a1: {at: [940, 20], kind: server, label: "appliance 1"}
    a2: {at: [940, 200], kind: server, label: "appliance 2"}
  links: [inet-igw, igw-gwlbe, gwlbe-web, gwlbe-gwlb, gwlb-a1, gwlb-a2]
tables:
  "igw route table":
    columns: [destination, target]
    rows:
      - ["10.0.0.0/16", "local"]
      - ["10.0.1.0/24", "GWLB endpoint"]
simulate:
  - caption: "A request for web1 arrives at the internet gateway. Its gateway route table sends web1's subnet to the endpoint, not straight to the subnet."
    send: [{path: [inet, igw, gwlbe], label: "to 10.0.1.10", color: "#e8590c"}]
  - caption: "The endpoint hands it to the gateway load balancer, which hashes the 5-tuple, picks appliance 1, and wraps the original packet in Geneve on UDP 6081."
    send: [{path: [gwlbe, gwlb, a1], label: "Geneve 6081", color: "#1c7ed6"}]
  - caption: "Appliance 1 sees the client's own source address, allows the request, and returns it in Geneve. The endpoint delivers it to web1."
    send: [{path: [a1, gwlb, gwlbe, web], label: "request", color: "#e8590c"}]
  - caption: "web1's subnet routes its default route to the endpoint, so the reply goes back the same way. Same 5-tuple, same appliance."
    send: [{path: [web, gwlbe, gwlb, a1], label: "reply", color: "#c2255c"}]
  - caption: "Appliance 1 matches the reply to the request it saw and passes it out. In the end both directions crossed appliance 1, and appliance 2 took none of this flow."
    send: [{path: [a1, gwlb, gwlbe, igw, inet], label: "reply", color: "#c2255c"}]
```

**Predict.** Appliance 2 is added to the target group while this flow is running. Does the flow move to
it?

<details class="deeper"><summary>Answer</summary>

No: stickiness keeps an existing flow on the appliance it started on, and new flows are spread over both.
What happens to existing flows when an appliance becomes unhealthy or is removed is a target group setting,
`rebalance` or `no_rebalance` (the default). `cloud-inspection-path-gwlb-geneve` lets you watch new flows
spread over the two appliances while old ones stay.

</details>

<details class="deeper"><summary>Going deeper: the gateway load balancer's limits that shape a design</summary>

- **Idle timeout.** The load balancer tracks each TCP flow and closes it after 350 seconds with no data, by
  default (60 to 6,000 seconds when you change it, with 5-tuple stickiness only). After that, the next SYN is a
  new flow and may go to another appliance, and data packets of the old one are dropped. UDP flows time out
  after 120 seconds, a value you can't change. Keepalives reset the timer (AWS, *Gateway Load Balancers*).
- **Zones.** Cross-zone load balancing is off by default: each zone's load balancer node uses the appliances in
  its own zone. Load balancing and health decisions are independent per zone even when it is on (AWS, *Health
  checks for Gateway Load Balancer target groups*).
- **Size.** The load balancer's interface takes packets up to 8,500 bytes, Geneve adds 68, so the appliance
  must take 8,568. It doesn't fragment and sends no "fragmentation needed" message, so path MTU discovery
  doesn't work through it (AWS, *Gateway Load Balancers*).
- **When every appliance is unhealthy.** The load balancer picks one at random for each flow, and that flow's
  traffic is dropped until the appliance is healthy again (AWS, *Health checks for Gateway Load Balancer target
  groups*).
- **One-sided flows.** It supports a flow whose reply skips it, if it saw the first packet, but AWS doesn't
  recommend it; it doesn't support a reply that reaches it when the first packet didn't (AWS, *Gateway Load
  Balancers*, "Asymmetric flows").

</details>

```quiz
question: "Why can a gateway load balancer spread flows over several stateful appliances without breaking them?"
choices:
  - text: "It keeps each flow on one appliance by hashing its tuple, so both directions reach the appliance that holds its state"
    correct: true
    why: "Flow stickiness, by 5-tuple by default, is what lets independent appliances share the load."
  - text: "The appliances copy their state to each other through Geneve"
    why: "Geneve carries the traffic, not the appliances' tables."
  - text: "Each packet goes to all appliances and the first answer wins"
    why: "Each flow goes to one appliance; sending every packet everywhere would duplicate traffic."
```

## Part 6 — How PYITE's labs build it, and where the model differs

**Why.** The labs of this module answer like AWS, but no AWS is involved. To trust a result, you need to
know which piece stands in for each construct, and what that piece leaves out.

**How.** As in `cloud-design`, you write OpenTofu with the real AWS provider. A mock of the AWS API,
**moto**, stores what you create and moves no packets; the **cloudsync** reconciler reads moto and turns
each object into Linux on the lab's nodes, logging every command it runs. For this module:

| Construct | In the lab | Faithful to | Differs |
|---|---|---|---|
| appliance as a route target | the route on the VPC router names the appliance node's address | one route line decides | |
| appliance mode | the hub hashes a flow to one zone's appliance both ways (on), or keeps the source zone (off) | the symmetry problem and its fix | |
| flow logs | records written from conntrack events (the kernel's connection tracking) and nftables log rules, in the version 2 fields | fields, order, `ACCEPT`/`REJECT` | no aggregation window and no delivery delay: a record appears within seconds |
| traffic mirroring | `tc` with the `mirred` action copies the source port's packets into a Linux VXLAN device on UDP 4789 | the encapsulation | filters and session numbers are simplified |
| ingress routing | a route table bound to the internet gateway node's inside interface | gateway route table | |
| gateway load balancer | Linux `geneve` devices on UDP 6081 and nftables hashing to two appliances | Geneve, stickiness by 5-tuple | AWS's own Geneve TLVs are not reproduced |
| appliances | `fw1` and `fw2`, Linux nodes with stateful nftables tables (`inet fw`, then `inet web` or `inet gwlb`) | a stateful appliance as a route target or a load balancer's target | no vendor software: the policy is yours, in nftables |
| intrusion detection on the mirror | the sensor runs Suricata, an open-source detection engine (Part 7), as an IDS on the copies only | Suricata rules, the syntax Network Firewall's stateful engine accepts | nothing inline: the sensor alerts, it doesn't block |

Two of those Linux tools, read before you meet them. A `tc` (traffic control) filter with the `mirred`
action copies or moves packets to another interface; the manual's own example copies ICMP arriving on
`eth0` to a device:

```text
tc qdisc add dev eth0 handle ffff: clsact
tc filter add dev eth0 ingress protocol ip u32 match ip protocol 1 0xff action mirred egress mirror dev dummy0
```

- `qdisc add … clsact`: attaches a hook where filters can see the interface's traffic.
- `filter add dev eth0 ingress`: a filter on packets arriving on `eth0`.
- `u32 match ip protocol 1 0xff`: match the IP protocol field equal to 1, ICMP.
- `action mirred egress mirror dev dummy0`: send a copy out of `dummy0`; `redirect` would move the
  packet instead of copying it.

In the lab, the device is a VXLAN interface to the sensor, so the copy leaves wrapped as AWS's does. For
the gateway load balancer, `ip link add … type geneve id <VNI> remote <address>` makes a Geneve device;
its default port is 6081.

Two moto gaps also shape the labs, from its coverage pages (checked December 23, 2026): Network Firewall
has the firewall itself but no firewall policies or rule groups, which is why the labs' policy lives on the
nodes, in nftables on the appliances and in Suricata rules on the sensor; and of Traffic Mirroring, moto has
targets, filters and sessions but not the call that adds filter rules, so each mirror lab says how its
filter's rules reach the lab.

```show
title: "A flow log, from tofu apply to a record"
text: "Simulated: an aws_flow_log on web1's interface, followed through the lab's programs to one version 2 record."
simplifies: "cloudsync and the node agent poll; each poll is one step here, and one record stands for the flow."
stage:
  nodes:
    ctl: {at: [80, 60], icon: "⌨", label: "ctl: tofu apply"}
    moto: {at: [440, 60], kind: cloud, label: "api: moto"}
    sync: {at: [800, 60], kind: server, label: "api: cloudsync"}
    vr: {at: [800, 260], kind: router, label: "VPC router"}
    web: {at: [440, 260], kind: host, label: "web1"}
  links: [ctl-moto, moto-sync, sync-vr, vr-web]
tables:
  "the flow log":
    columns: [where, form]
    rows: []
simulate:
  - caption: "The AWS provider sends CreateFlowLogs for web1's interface. moto stores the flow log; no packet has moved."
    send: [{from: ctl, to: moto, label: "CreateFlowLogs", color: "#1c7ed6"}]
    tables: {"the flow log": {set: [["moto", "flow log on web1's interface"]]}}
  - caption: "cloudsync reads it with an ordinary Describe call and tells the VPC router's agent to record web1's port."
    send: [{from: sync, to: moto, label: "DescribeFlowLogs", color: "#1c7ed6"}, {from: sync, to: vr, label: "desired state", color: "#2b8a3e", at: 0.8}]
    tables: {"the flow log": {set: [["VPC router", "conntrack and nftables log"]]}}
  - caption: "web1 receives an SSH connection. Connection tracking reports the new flow, and the agent writes it in the version 2 fields."
    send: [{from: vr, to: web, label: "TCP 22", color: "#e8590c"}]
    tables: {"the flow log": {set: [["record", "2 … 22 6 … ACCEPT OK"]]}}
  - caption: "The record appears within seconds. In the end the fields match AWS's, but real flow logs would aggregate the flow for up to 10 minutes and deliver it minutes later."
```

**Predict.** In the lab, a flow log record appears two seconds after your test. Your team plans to page
the on-call engineer from flow logs in production within 30 seconds of a refused connection. What does the
lab tell you about that plan?

<details class="deeper"><summary>Answer</summary>

Nothing good: the lab doesn't model the aggregation interval or the delivery delay. In AWS a record covers
up to 10 minutes (1 minute if chosen) and typically arrives about 5 minutes later in CloudWatch Logs, on a
best-effort basis. The lab teaches what a record says, not when you get it.

</details>

```quiz
question: "Which of these can a lab in this module show you faithfully?"
choices:
  - text: "That a flow between zones fails with appliance mode off and works with it on"
    correct: true
    why: "The hub's per-flow choice of appliance is what the model builds, so the symmetry problem and fix are real in the lab."
  - text: "How long AWS takes to deliver a flow log record"
    why: "The lab writes records within seconds; no aggregation window or delivery delay is modeled."
  - text: "That an appliance can read AWS's own Geneve options"
    why: "AWS's Geneve TLVs are not reproduced; the lab's Geneve carries the packet only."
```

## Part 7 — Managed firewalls: the provider runs the appliance

**Why.** An appliance fleet is work: images to patch, capacity to plan, health checks to watch, rules to keep
identical on every member (`cloud-inspection-path-gwlb-geneve` shows what happens when they differ). Each
cloud sells a firewall it runs for you. You still decide where traffic meets it and what the rules say, and
the order a firewall reads its rules in is the first thing to learn about it, because the same rules in a
different order make a different policy.

**Suricata.** Two parts of this module run on the same engine: the sensor's IDS and AWS Network Firewall's
stateful rules. Suricata is an open-source engine for intrusion detection, inline intrusion prevention and network
security monitoring ([Suricata documentation, *What is Suricata*](https://docs.suricata.io/en/latest/what-is-suricata.html)).

**How: AWS Network Firewall.** Three resources: a **firewall**, the **firewall policy** it uses, and the
**rule groups** the policy lists (AWS, *What is AWS Network Firewall?*).

- **Where it sits.** A firewall has one endpoint per Availability Zone, in a subnet you choose for it, and you
  route traffic to the endpoint like any appliance (Part 1). The endpoint protects the zone's subnets except its
  own, so nothing else goes in the firewall subnet: the firewall can't inspect traffic whose source or
  destination is in that subnet. It is transparent: it does no address translation and keeps the source and
  destination addresses (AWS, *Security Reference Architecture*, Network account).
- **Two engines, in order** (AWS, *How AWS Network Firewall filters network traffic*).
  - Each packet meets the policy's **stateless** rule groups first, lowest priority number first, and within a
    group its rules by priority. A stateless rule passes the packet, drops it, or forwards it to the stateful
    engine.
  - A packet that matches no stateless rule gets the policy's default stateless action, one for full packets and
    one for UDP fragments; fragments of other protocols are dropped silently.
  - Forwarded packets meet the **stateful** rule groups, run by the Suricata engine in the context of the packet's
    flow: pass, with or without an alert, or drop and alert.
- **Two orders for the stateful rules** (AWS, *Managing evaluation order for Suricata compatible rules*).
  - With **action order**, Suricata takes rules by their action: every `pass` rule first, then `drop`, then
    `reject`, then `alert`, whatever the rule groups' order, with Suricata's `priority` keyword ordering rules
    inside one action. A flow that matches a `pass` rule isn't scanned further.
  - With **strict order**, which AWS recommends, rule groups are taken by their priority, lowest first, and rules
    in the order written.
  - A strict order policy adds **default actions** for what matches nothing: *Drop all*, *Drop established* (lets
    the TCP handshake through, then drops what no rule passed), application-layer variants of it, and alert-only
    versions that log what a drop would have dropped.
- **Deployment models** (AWS, *Security Reference Architecture*).
  - **Distributed**: a firewall in each VPC.
  - **Centralized**: firewalls in a central inspection VPC for traffic between VPCs (east-west) or to and from the
    internet and on-premises networks (north-south), reached through a transit gateway as in Part 2.
  - **Combined**: a central VPC for east-west and part of north-south, firewalls in VPCs for the rest.
  - Attached to a transit gateway directly, the firewall's endpoints are Gateway Load Balancer endpoints with
    appliance mode on (AWS, *How AWS Transit Gateway works*).

```show
title: "One packet through Network Firewall's two engines"
text: "Simulated: a policy with one stateless rule group and one stateful rule group in strict order, and three packets."
simplifies: "The two engines are drawn as two hops inside the firewall; logging and the firewall endpoint's own subnet are left out."
stage:
  nodes:
    src: {at: [40, 160], kind: host, label: "client"}
    sl: {at: [300, 160], kind: server, label: "stateless engine"}
    sf: {at: [560, 160], kind: server, label: "stateful (Suricata)"}
    dst: {at: [840, 160], kind: host, label: "server"}
  links: [src-sl, sl-sf, sf-dst]
tables:
  "decisions":
    columns: [packet, stateless, stateful]
    rows: []
simulate:
  - caption: "A packet to port 23. The stateless group's rule at priority 10 matches telnet and drops it: the stateful engine never sees it."
    send: [{from: src, to: sl, label: "TCP :23", color: "#c92a2a", drop: "stateless drop"}]
    tables: {"decisions": {set: [["TCP :23", "drop (rule 10)", "-"]]}}
  - caption: "A SYN to port 443 matches no stateless rule, so the policy's default stateless action applies: forward to the stateful engine. With Drop established as the default action, the handshake may pass."
    send: [{path: [src, sl, sf, dst], label: "SYN :443", color: "#e8590c"}]
    tables: {"decisions": {set: [["SYN :443", "default: forward", "handshake allowed"]]}}
  - caption: "The ClientHello names a domain on the allow list. In strict order the first matching rule, a pass rule for that domain, decides for the flow."
    send: [{path: [src, sl, sf, dst], label: "TLS ClientHello", color: "#2b8a3e"}]
    tables: {"decisions": {set: [["ClientHello", "default: forward", "pass (domain list)"]]}}
  - caption: "In the end each packet met the stateless rules first; only what they forwarded reached Suricata's rules, in the order the policy set."
```

**How: Azure Firewall.** It denies everything until rules allow it, and its rules are terminating: processing
stops at the first match. Rules live in **rule collections** (all of one type: destination network address translation, or destination NAT (DNAT); network; or application)
inside **rule collection groups**, each with a priority from 100, the highest, to 65,000.

The order is fixed by
type first: every DNAT rule, then network rules, then application rules, whatever the priorities; within a type,
groups and then collections by priority, and a parent policy's groups before a child policy's. Threat
intelligence filtering, when on, comes before all of them.

Application rules match HTTP by the Host header and
HTTPS by the Server Name Indication (SNI) alone unless TLS inspection is on (Microsoft, *Azure Firewall rule
processing logic*).

It comes in three versions: Basic (up to 250 Mbit/s), Standard (up to 30 Gbit/s, with threat
intelligence, DNS proxy and web categories) and Premium (up to 100 Gbit/s, adding outbound TLS inspection, one of the
fully managed intrusion detection and prevention systems (IDPS), and Uniform Resource Locator (URL) filtering on the full path) (Microsoft,
*Choose the right Azure Firewall* version). In *Alert and Deny* mode the IDPS runs inline, after the rules.

**How: Google Cloud NGFW.** Google's firewall isn't a box traffic is routed to: it is a distributed service
whose rules apply at the VMs and supported load balancers themselves (Google, *Cloud NGFW overview*). Rules live
in **hierarchical firewall policies** (on the organization or folders), **global** and **regional network
firewall policies**, and the older **VPC firewall rules**.

By default Cloud NGFW evaluates hierarchical
policies, then regional system policies, then VPC firewall rules, then global and then regional network
firewall policies; a rule's `goto_next` action, or no match, moves evaluation to the next step. What
matches nothing gets the implied action: deny for ingress, allow for egress (Google, *Evaluation order for
firewall policies and rules*).

The tiers: Essentials (addresses, ports, protocols), Standard (adds fully
qualified domain name (FQDN) objects and threat intelligence) and Enterprise (adds URL filtering, a malware
sandbox and intrusion prevention).

<details class="deeper"><summary>Going deeper: why the order is the policy</summary>

Take two Network Firewall stateful rules: `pass` for traffic to `api.example.com`, and `drop` for everything
from one subnet. In action order the pass is evaluated first, whatever group it sits in, so the subnet still
reaches that domain; Suricata also stops scanning a flow once a pass rule matched it. In strict order the
groups' priorities decide, so the drop wins if its group comes first. The same two rules, two policies (AWS,
*Managing evaluation order for Suricata compatible rules*).

The default actions also need care. *Drop established* drops a connection's packets after the handshake when
no rule passed it, which is what domain-list rules need: the firewall must see an established connection to
read the domain.

For UDP, Network Firewall calls a connection established only after traffic from both sides,
and for ICMP and UDP *Drop established* drops every packet unless a rule allows it. If your rules match
application data that spans several packets, AWS warns that a default drop can fire on the first packet before
the rule has seen enough; it suggests application-layer drop rules instead (same page).

A managed firewall still lives by Part 2's rule: it needs both directions of a flow. Network Firewall in an
inspection VPC behind a transit gateway works because the attachment's appliance mode keeps each flow in one
zone. Network Firewall also doesn't see queries made by the VPC's own resolver, which is what Route 53 Resolver
DNS Firewall filters (AWS, *Security Reference Architecture*).

**Why two engines, and what happens when a stream breaks.** AWS describes the split by what each engine is
good at. The stateless engine "prioritizes the speed of evaluation" and behaves much like a network ACL; the
stateful engine supports more complex rules and logging, and "might delay packet delivery to group packets for
inspection" ([AWS, *Network Firewall stateless and stateful rules engines*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-rules-engines.html)).
In AWS's processing flow the stateless engine sees each packet first and may drop it, pass it, or forward it to
the stateful engine, so a packet it settles never reaches Suricata.
AWS recommends strict order "because you can specify the exact order in which the stateful engine evaluates
your rules"; Suricata's documentation says that "the most important signatures will be scanned first" and gives the default order pass, drop, reject, alert, but it doesn't say why pass comes first ([Suricata documentation, *Suricata.yaml*](https://docs.suricata.io/en/latest/configuration/suricata-yaml.html)).

A stateful engine also has to decide what to do with a connection it loses track of. Connections "can break
due to disruptions in external networks or within the firewall itself", and changing a stateful engine option
might require a restart of the engine (AWS, *Firewall policy settings*), so the policy's **stream exception policy** says what happens next
([AWS, *Stream exception policy options*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/stream-exception-policy.html)):

- **Drop**, the default when you create a policy with the API or the command line without one, fails closed
  and drops all subsequent traffic.
- **Reject** fails closed too, and also sends the client a TCP reject packet so it can open a new session at once; the
  console pre-selects it.
- **Continue** keeps applying rules without the context from before the break, so a rule that needed the
  start of the session, such as one matching HTTP, no longer matches. AWS offers it only for Classic policies.

</details>

**Predict.** A Network Firewall policy in strict order has a stateful pass rule for HTTP to `web1` and the
default action *Drop all*. A teammate's stateless rule group, priority 10, has one rule: pass TCP to port 80.
Does a request to `web1` ever reach the stateful pass rule?

<details class="deeper"><summary>Answer</summary>

No. A stateless rule that passes a packet sends it on without the stateful engine; only a stateless rule (or
default action) that forwards to the stateful engine hands it to Suricata. So port 80 is open to everything
that rule matches, and the stateful policy never sees it: for stateful decisions, the stateless rule must
forward.

</details>

Most of Fenwick Pay's labs keep the appliances' policy in nftables and run Suricata only as an IDS on the mirror.
The last lab of the series puts Suricata inline on the appliances, with rules in the syntax Network Firewall
accepts.

```quiz
question: "An Azure Firewall policy has an application rule collection at priority 100 that denies example.com, and a network rule collection at priority 500 that allows TCP 443 to any address. What happens to HTTPS to example.com?"
choices:
  - text: "It is allowed: network rules are processed before application rules whatever their priority, and rules stop at the first match"
    correct: true
    why: "Azure Firewall processes DNAT, then network, then application rules; the network allow matches first and ends processing."
  - text: "It is denied: priority 100 beats priority 500"
    why: "Priority orders collections within one rule type; the type order comes first."
  - text: "It is denied: Azure Firewall denies by default"
    why: "The default deny applies only when no rule matches; here the network rule matches."
```

```quiz
question: "In a Network Firewall policy with action order, a drop rule and a pass rule both match a flow. Which wins?"
choices:
  - text: "The pass rule: action order evaluates every pass rule before any drop rule"
    correct: true
    why: "Suricata's action order is pass, drop, reject, alert; group placement doesn't change it."
  - text: "Whichever rule group has the lower priority number"
    why: "That is strict order; with action order the rule's action decides first."
  - text: "The drop rule, because drops always win"
    why: "Not in action order: pass comes first, and a passed flow isn't scanned further."
```

## Part 8 — Asking the configuration: path analysis and flow logs at the hub

**Why.** Flow logs and mirrors tell you what packets did. When a connection fails, the faster question is
often what the configuration *would* do with a packet: which route, which security group rule, which firewall.
Each cloud has tools that answer it by reading the configuration, and some that also send test packets.

**How.** The tools, and what each answers:

| Tool | Cloud | What it does | Sends packets? |
|---|---|---|---|
| Reachability Analyzer | AWS | a configuration analysis between a source and a destination: when reachable, the hop-by-hop virtual path; when not, the blocking component (a security group, network ACL, route table or load balancer) | no |
| Network Access Analyzer | AWS | finds network paths that break your requirements: you write a Network Access Scope with paths to match and paths to exclude (for example, every path from an internet gateway to a network interface, except to the web servers), and each path found is a finding; static analysis | no |
| Transit Gateway Flow Logs | AWS | flow records for traffic through a transit gateway, with fields VPC Flow Logs don't have: the attachment, the source and destination VPC, subnet and zone (`tgw-src-az-id`, `tgw-dst-az-id`), `flow-direction`, and packets lost to no route, a blackhole route, the MTU or the time to live (TTL) | it records real traffic |
| IP flow verify, next hop, connection troubleshoot | Azure Network Watcher | IP flow verify: is a packet allowed or denied to or from a VM, and by which security rule; next hop: the next hop type, address and route table for a destination; connection troubleshoot: a test of one connection at a point in time | connection troubleshoot does |
| Connectivity Tests | Google Cloud | a configuration analysis that simulates a packet's forwarding path and gives a reachability result; on supported routes, a live data plane analysis that sends TCP or UDP probes and calls the path reachable when at least 95% arrive | the live analysis does |

Sources: AWS, *What is Reachability Analyzer?*, *What is Network Access Analyzer?*, *AWS Transit Gateway Flow
Logs*; Microsoft, *Azure Network Watcher overview*; Google, *Connectivity Tests overview*.

Two habits follow. Use the configuration tools **before and after** a change, as a test: AWS names "automate the
verification of your connectivity intent as your network configuration changes" as a use of Reachability
Analyzer, and its reference architecture says to run Network Access Analyzer regularly to check segmentation
and that firewalls sit on every path to an internet gateway.

And remember what they can't see: a configuration
analysis knows nothing of what runs inside a VM. A path the analyzer calls reachable can still fail at the
VM's own firewall or at a service that isn't listening, which is where packet evidence (a capture, a flow log
record in each direction) comes in.

Transit Gateway Flow Logs also answer the question `cloud-inspection-path-inspection-hub` asks by counters:
which zone did each direction of a flow use? Their records don't arrive in real time: creating one takes
several minutes to start, and a record's start and end can be up to 60 seconds after the packet (AWS, *AWS
Transit Gateway Flow Logs*).

```show
title: "What the configuration says, and what the packets did"
text: "Simulated: a connection from app1 to web1 that fails, examined first by a path analysis and then by packet evidence."
simplifies: "The analysis is one step; the transit gateway and the appliance are one hop."
stage:
  nodes:
    app: {at: [60, 160], kind: host, label: "app1"}
    path: {at: [330, 160], kind: router, label: "tgw + appliance"}
    vr: {at: [600, 160], kind: router, label: "VPC router"}
    web: {at: [860, 160], kind: host, label: "web1"}
  links: [app-path, path-vr, vr-web]
tables:
  "evidence":
    columns: [tool, answer]
    rows: []
simulate:
  - caption: "A path analysis reads the route tables, security groups and network ACLs from app1 to web1's port: every hop allows it. It sends nothing."
    tables: {"evidence": {set: [["path analysis (configuration)", "reachable"]]}}
  - caption: "A real attempt: app1's SYN crosses every hop, and the flow log on web1's interface writes ACCEPT."
    send: [{path: [app, path, vr, web], label: "SYN", color: "#e8590c"}]
    tables: {"evidence": {set: [["path analysis (configuration)", "reachable"], ["flow log, inbound", "ACCEPT"]]}}
  - caption: "No answer comes back, and the flow log has no record in the other direction."
    tables: {"evidence": {set: [["path analysis (configuration)", "reachable"], ["flow log, inbound", "ACCEPT"], ["flow log, outbound", "none"]]}}
  - caption: "In the end the configuration tools cleared the cloud's part; the question that is left is inside web1, where only a capture or the VM's own tools can look."
```

**Predict.** Reachability Analyzer says the path from an instance to a database's port 5432 is reachable, but
the application still times out. Name two places to look next.

<details class="deeper"><summary>Answer</summary>

Inside the database VM: whether anything listens on 5432 (`ss -ltn`) and whether its own firewall drops the
port; and packet evidence: a capture on the database's interface, or flow log records in both directions. The
analysis only reads the cloud's configuration.

</details>

```quiz
question: "Which tool tells you, without sending a packet, which security group or route table blocks a path between two instances in AWS?"
choices:
  - text: "Reachability Analyzer"
    correct: true
    why: "It analyzes the configuration between a source and a destination and names the blocking component."
  - text: "VPC Flow Logs"
    why: "Flow logs record real traffic and its accept or reject, not which rule refused it."
  - text: "Traffic Mirroring"
    why: "A mirror copies packets; it doesn't analyze the configuration."
```

```quiz
question: "Fenwick Pay must prove that no network interface in the payments VPC is reachable from an internet gateway except the web servers. Which AWS tool fits?"
choices:
  - text: "Network Access Analyzer, with a scope that matches paths from internet gateways and excludes the web servers"
    correct: true
    why: "Its Network Access Scopes describe the paths you don't allow; every path found is a finding."
  - text: "Reachability Analyzer, once per interface"
    why: "It tests one source and destination at a time; Network Access Analyzer searches for every path that breaks a rule."
  - text: "Transit Gateway Flow Logs"
    why: "They record traffic that happened, not every path that could exist."
```

## One job, three clouds

| What it does | AWS | Azure | Google Cloud |
|---|---|---|---|
| send a subnet's traffic to an appliance | route to the appliance's network interface or a Gateway Load Balancer endpoint | UDR, next hop **Virtual appliance** | static route, next hop an internal passthrough Network Load Balancer |
| inspect traffic arriving from the internet | gateway route table on the internet gateway | Gateway Load Balancer chained to the public frontend | Cloud NGFW rules; appliances behind a load balancer |
| a fleet of appliances behind one next hop | Gateway Load Balancer, Geneve UDP 6081 | Gateway Load Balancer, VXLAN | internal passthrough Network Load Balancer, symmetric hashing |
| keep both directions on one appliance | appliance mode; GWLB flow stickiness | Gateway Load Balancer flow stickiness | symmetric hashing |
| record flows | VPC Flow Logs (version 2 default format) | virtual network flow logs (NSG flow logs retiring) | VPC Flow Logs, sampled |
| copy packets to a sensor | Traffic Mirroring, VXLAN UDP 4789 | virtual network TAP (public preview), to UDP 4789 | Packet Mirroring, no encapsulation |
| managed firewall | AWS Network Firewall: stateless then stateful (Suricata-compatible) rule groups, action or strict order | Azure Firewall: DNAT, then network, then application rules; IDPS in Premium | Cloud NGFW: hierarchical, VPC and network firewall policies, applied at the VMs; IPS in Enterprise |
| ask the configuration | Reachability Analyzer, Network Access Analyzer | Network Watcher: IP flow verify, next hop, connection troubleshoot | Connectivity Tests |
| flows through the hub | Transit Gateway Flow Logs | virtual network flow logs | VPC Flow Logs |

```show
title: "One request, every tool of this module"
text: "Simulated: a request from the Internet to web1 in Fenwick Pay's VPC, and where each of this module's constructs acts on it."
simplifies: "One router stands for the provider's routers; the managed firewall and the appliance are drawn as one node, as either can be the route target."
stage:
  nodes:
    inet: {at: [40, 160], kind: cloud, label: "client"}
    vr: {at: [330, 160], kind: router, label: "VPC router"}
    fw: {at: [330, 20], kind: server, label: "firewall"}
    web: {at: [640, 160], kind: host, label: "web1"}
    sensor: {at: [640, 20], kind: server, label: "sensor"}
  links: [inet-vr, vr-fw, vr-web, vr-sensor]
tables:
  "which construct, where":
    columns: [job, AWS]
    rows: []
simulate:
  - caption: "A route names the inspection point as the next hop: a gateway route table, a Gateway Load Balancer endpoint or a Network Firewall endpoint."
    send: [{path: [inet, vr, fw], label: "request", color: "#e8590c"}]
    tables: {"which construct, where": {set: [["steer", "a route's target"]]}}
  - caption: "The firewall decides, then the request goes on to web1. Its reply must come back the same way: appliance mode or load balancer stickiness."
    send: [{path: [fw, vr, web], label: "request", color: "#e8590c"}, {path: [web, vr, fw], label: "reply", color: "#c2255c", at: 1.4}]
    tables: {"which construct, where": {set: [["steer", "a route's target"], ["both directions", "appliance mode, stickiness"]]}}
  - caption: "At web1's interface, a flow log writes one record per flow, and a mirror sends a copy in VXLAN to the sensor."
    send: [{from: vr, to: sensor, label: "VXLAN copy", color: "#1c7ed6"}]
    tables: {"which construct, where": {set: [["steer", "a route's target"], ["both directions", "appliance mode, stickiness"], ["record and copy", "flow log, mirror"]]}}
  - caption: "In the end a path analysis can check the whole path from the configuration alone, before any of this traffic exists."
    tables: {"which construct, where": {set: [["steer", "a route's target"], ["both directions", "appliance mode, stickiness"], ["record and copy", "flow log, mirror"], ["check in advance", "Reachability Analyzer"]]}}
```

## Summary

- A cloud firewall is in the path only because a route names it as the next hop, so a subnet whose route table doesn't name the appliance isn't inspected.
- A stateful appliance must see both directions of a flow; with one appliance per zone, transit gateway appliance mode keeps both directions on the same one.
- A flow log records who talked to whom and whether the cloud allowed it, as a summary delivered minutes later and without the payload.
- An accepted request with a rejected reply points at a stateless network ACL, because a stateful security group allows replies to traffic it let in.
- A traffic mirror sends a sensor full copies of the packets its filter accepts, wrapped in VXLAN on UDP port 4789; the VNI is a label, not proof of where a copy came from.
- A gateway route table steers traffic arriving from the internet to an appliance, and a gateway load balancer spreads flows over a fleet of appliances while keeping each flow on one of them.
- The order in which a managed firewall reads its rules is part of the policy: the same rules in action order and in strict order can decide differently.
- A configuration analysis says what the cloud's settings would do with a packet, but nothing about what happens inside a VM; packet evidence answers that.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Appliance | a VM that forwards other machines' traffic and acts on it, such as a firewall | Concepts for this lesson |
| Next hop | the target a route sends matching packets to; in a cloud route table, an object | Concepts for this lesson |
| Flow | the packets that share one 5-tuple: both addresses, both ports and the protocol | Concepts for this lesson |
| Appliance mode | the transit gateway setting that keeps both directions of a flow on one network interface of the appliance VPC | Part 2 |
| Flow log | a summary record per flow and interval, with counts and an accept or reject decision | Part 3 |
| Traffic mirror | a full copy of packets from one interface, sent to a sensor | Part 4 |
| VNI | the VXLAN network identifier a mirror session puts on its copies | Part 4 |
| Gateway route table | a route table associated with the internet gateway itself | Part 5 |
| Gateway Load Balancer | a layer 3 load balancer that puts a fleet of appliances behind one next hop | Part 5 |
| Flow stickiness | keeping both directions of a flow on the same appliance | Part 5 |
| Strict order | taking rule groups by priority and their rules in the order written | Part 7 |
| Configuration analysis | working out what the settings would do with a packet, without sending one | Part 8 |

## Check your understanding

1. A firewall VM is running and allows everything, but a subnet's traffic still doesn't reach it. Where
   is the mistake?

   <details class="deeper"><summary>Answer</summary>

   In that subnet's route table: no route names the firewall's interface (or endpoint), so the VPC router
   sends the traffic elsewhere. A cloud firewall is in the path only where a route puts it.

   </details>

2. Why does a flow between zones fail through a central inspection VPC with appliance mode off, while a
   flow inside one zone works?

   <details class="deeper"><summary>Answer</summary>

   The transit gateway keeps traffic in the zone it entered. Between zones the request and reply enter in
   different zones and reach different appliances; the second has no state and drops the reply. Inside one
   zone both directions reach the same appliance.

   </details>

3. Read this record: `2 123456789010 eni-0a1 10.0.2.15 10.0.1.10 51514 5432 6 3 180 1766400000 1766400060 REJECT OK`.

   <details class="deeper"><summary>Answer</summary>

   Version 2; on interface `eni-0a1`, 10.0.2.15 port 51514 tried TCP (protocol 6) to 10.0.1.10 port 5432
   (PostgreSQL's port); 3 packets, 180 bytes in the interval; refused by a security group or network ACL;
   logging was normal.

   </details>

4. Your sensor gets mirror copies, but they are all addressed to the sensor and none look like web
   traffic. What is missing in the sensor?

   <details class="deeper"><summary>Answer</summary>

   Decapsulation: each copy is a VXLAN packet on UDP 4789 to the sensor, with the original packet inside.
   The sensor has to strip the outer headers (or listen on a VXLAN interface) to see the web traffic.

   </details>

5. A Network Firewall endpoint sits in subnet `fw-a`, and someone puts a bastion host in `fw-a` too. Is the
   bastion's traffic inspected?

   <details class="deeper"><summary>Answer</summary>

   No. The endpoint protects the zone's subnets except its own: Network Firewall can't inspect traffic whose
   source or destination is in the firewall subnet, which is why AWS says to put nothing else there.

   </details>

6. A configuration analysis in Google's Connectivity Tests calls a path reachable, and Azure's IP flow verify
   says a packet to a VM is allowed. What can these answers still not tell you?

   <details class="deeper"><summary>Answer</summary>

   What happens inside the VM: whether a service listens, and whether the VM's own firewall or the application
   drops the packet. Both read the cloud's configuration (security rules, routes, firewall policies); neither
   reads the guest operating system.

   </details>

```quiz
question: "An appliance behind an AWS Gateway Load Balancer logs a connection. Which source address does it see?"
choices:
  - text: "The client's own address, because the load balancer wraps the original packet in Geneve without changing it"
    correct: true
    why: "Geneve carries the whole original packet; the appliance decapsulates it and sees the real addresses."
  - text: "The load balancer's address, as with a proxy"
    why: "A gateway load balancer is not a proxy; it forwards the original packet inside a tunnel."
  - text: "The internet gateway's address"
    why: "The internet gateway only routes; the packet keeps its source."
```

## Where you'll see this

- The `path` series of this module: flow logs from conntrack in the version 2 fields, a mirror into
  VXLAN read with tcpdump and Suricata, ingress routing on the internet gateway, a gateway load balancer
  with Geneve to two appliances, and a central inspection VPC with appliance mode as a lever.
- `firewall-reading-inspection` and `firewall-inspection-asymmetry`: what a stateful firewall's
  connection table shows when the two directions take different paths.
- `firewall-inspection-ips`: Suricata inline, the engine AWS Network Firewall's stateful rules run on.
- `cloud-inspection-troubleshooting`: three tickets where the configuration, the flow log and the packets each
  answer a different part of the question, as in Part 8.
- `security-detection-mirroring`: a mirror port on a switch, the on-premises version of Part 4.
- `platform-cloud-vpc-network-acls` and `platform-cloud-vpc-security-groups`: the stateless and stateful
  filters whose decisions a flow log records.

## Reference

- Amazon VPC User Guide, [*Logging IP traffic using VPC Flow Logs*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs.html) (destinations, collected outside the traffic path, tasks flow logs help with); [*Flow log records*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-log-records.html) (version 2 fields and order, action, log-status, aggregation interval, delivery time); [*Flow log record examples*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs-records-examples.html) (accepted and rejected records, security group and network ACL example); [*Flow log limitations*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs-limitations.html) (traffic not logged, format can't be changed)
- Amazon VPC User Guide, [*Example routing options*](https://docs.aws.amazon.com/vpc/latest/userguide/route-table-options.html) (routing for a middlebox appliance, appliance considerations: separate subnet, source/destination checking disabled, no routing between hosts of one subnet through an appliance); [*Gateway route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/gateway-route-tables.html) (ingress routing, allowed targets and destinations, no asymmetric routing, rules apply to traffic leaving a subnet and not to layer 2 traffic inside it)
- Traffic Mirroring Guide, [*What is Traffic Mirroring?*](https://docs.aws.amazon.com/vpc/latest/mirroring/what-is-traffic-mirroring.html); [*How Traffic Mirroring works*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-how-it-works.html) (targets); [*Filters*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-filters.html); [*Sessions*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-sessions.html); [*Packet format*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-packet-formats.html) (VXLAN, UDP 4789, VNI)
- Elastic Load Balancing, [*What is a Gateway Load Balancer?*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/introduction.html) (layer 3, Geneve on 6081, flow stickiness, endpoints); [*Target groups for your Gateway Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/target-groups.html) (GENEVE 6081, TLV option class 0x0108, stickiness types, target failover)
- Amazon VPC Transit Gateways, [*Document history for transit gateways*](https://docs.aws.amazon.com/vpc/latest/tgw/doc-history.html) (appliance mode added October 29, 2020)
- Amazon VPC Transit Gateways, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html) (appliance mode, behavior without it, the shared services appliance example, Network Firewall and GWLB attachments)
- AWS Network Firewall Developer Guide, [*What is AWS Network Firewall?*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/what-is-aws-network-firewall.html) (Suricata, firewall endpoints, resources); [*How AWS Network Firewall filters network traffic*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-policy-processing.html) (stateless rule groups by priority, pass, drop or forward, default stateless actions, fragments, the stateful engine); [*Managing evaluation order for Suricata compatible rules*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/suricata-rule-evaluation-order.html) (action order pass, drop, reject, alert; strict order recommended; default actions; Drop established for domain lists and UDP)
- AWS Prescriptive Guidance, [*Security Reference Architecture: Infrastructure OU – Network account*](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html) (Network Firewall endpoints per zone, no inspection inside the firewall subnet, no address translation, TLS decryption, distributed, centralized and combined deployment models, DNS Firewall versus Network Firewall, Network Access Analyzer as static analysis run regularly)
- Amazon VPC, [*What is Reachability Analyzer?*](https://docs.aws.amazon.com/vpc/latest/reachability/what-is-reachability-analyzer.html) (configuration analysis, hop-by-hop path, blocking component, use cases); [*What is Network Access Analyzer?*](https://docs.aws.amazon.com/vpc/latest/network-access-analyzer/what-is-network-access-analyzer.html) (Network Access Scopes, MatchPaths, ExcludePaths, findings); Amazon VPC Transit Gateways, [*AWS Transit Gateway Flow Logs*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-flow-logs.html) (fields, start and end up to 60 seconds late, minutes to begin)
- Traffic Mirroring Guide, [*Traffic Mirroring limitations*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-network-limitations.html) (bandwidth counts against the instance, copies dropped first, 2.5 Gbps per flow outside placement groups, truncation and the 54-byte margin); [*Understand traffic mirror target concepts*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-targets.html) (network interface, Network Load Balancer with UDP 4789 listeners, Gateway Load Balancer endpoint; 8,446 bytes; out-of-order delivery; dropped inbound traffic not mirrored)
- Elastic Load Balancing, [*Gateway Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/gateway-load-balancers.html) (idle timeout 350 s for TCP, 120 s for UDP, cross-zone off by default, MTU 8,500, 68 bytes of Geneve, no fragmentation, asymmetric flows); [*Health checks for Gateway Load Balancer target groups*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/health-checks.html) (all targets unhealthy: one picked at random, traffic dropped; zones independent)
- Microsoft Learn, [*Virtual network flow logs*](https://learn.microsoft.com/en-us/azure/network-watcher/vnet-flow-logs-overview); [*NSG flow logs overview*](https://learn.microsoft.com/en-us/azure/network-watcher/nsg-flow-logs-overview) (retirement on September 30, 2027); [*Azure virtual network TAP overview*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-tap-overview) (public preview); [*Azure virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview) (Virtual appliance next hop, IP forwarding, ECMP without symmetry); [*Gateway load balancer*](https://learn.microsoft.com/en-us/azure/load-balancer/gateway-overview) (chaining, flow stickiness, VXLAN); [*What is Azure Firewall?*](https://learn.microsoft.com/en-us/azure/firewall/overview); [*Azure Firewall rule processing logic*](https://learn.microsoft.com/en-us/azure/firewall/rule-processing) (deny by default, terminating rules, DNAT then network then application, priorities 100 to 65,000, parent policy first, threat intelligence first, IDPS modes, SNI and Host matching); [*Choose the right Azure Firewall version*](https://learn.microsoft.com/en-us/azure/firewall/choose-firewall-sku) (Basic, Standard, Premium: features and throughput); [*Azure Network Watcher overview*](https://learn.microsoft.com/en-us/azure/network-watcher/network-watcher-overview) (IP flow verify, next hop, connection troubleshoot); [*Create, change, or delete a virtual network TAP*](https://learn.microsoft.com/en-us/azure/virtual-network/tutorial-tap-virtual-network-cli) (destination must allow UDP 4789); Azure Networking Blog, [*A demonstration of Virtual Network TAP*](https://techcommunity.microsoft.com/blog/azurenetworkingblog/a-demonstration-of-virtual-network-tap/4479136) (April 15, 2026: copies VXLAN-encapsulated to UDP 4789)
- Google Cloud, [*VPC Flow Logs*](https://docs.cloud.google.com/vpc/docs/flow-logs) (sampling, aggregation interval); [*Packet Mirroring*](https://docs.cloud.google.com/vpc/docs/packet-mirroring); [*Cloud NGFW overview*](https://docs.cloud.google.com/firewall/docs/about-firewalls) (distributed, tiers, policy types); [*Evaluation order for firewall policies and rules*](https://docs.cloud.google.com/firewall/docs/firewall-policies-rule-eval-order) (default order, `goto_next`, implied ingress deny and egress allow); [*Out-of-band integration overview*](https://docs.cloud.google.com/network-security-integration/docs/out-of-band/out-of-band-integration-overview) (VPC Packet Mirroring without encapsulation; Geneve on UDP 6081 for Network Security Integration); [*Connectivity Tests overview*](https://docs.cloud.google.com/network-intelligence-center/docs/connectivity-tests/concepts/overview) (configuration analysis, live data plane analysis, 95%); [*Routes*](https://docs.cloud.google.com/vpc/docs/routes) (static route next hops: instance, address, internal passthrough Network Load Balancer); [*Internal passthrough Network Load Balancers as next hops*](https://docs.cloud.google.com/load-balancing/docs/internal/ilb-next-hop-overview) (third-party appliances, symmetric hashing, `can-ip-forward`)
- RFC 7348, [*Virtual eXtensible Local Area Network (VXLAN)*](https://www.rfc-editor.org/rfc/rfc7348.html) (front matter: authors, August 2014, Informational; Sections 1 and 3, the problems it addressed; Section 4, 24-bit VNI and 16 M segments; Section 4.3, no fragmentation; Section 5, 8-byte header, hashed source port in 49152-65535, zero UDP checksum; Section 7, security considerations); RFC 8926, [*Geneve: Generic Network Virtualization Encapsulation*](https://www.rfc-editor.org/rfc/rfc8926.html) (front matter: editors, November 2020, Standards Track; Section 3.4, Opt Len and header from 8 to 260 bytes; Section 3.5, Option Class and the critical bit; Section 6, no inherent security mechanisms)
- Amazon VPC User Guide, [*Enable private resources to communicate outside the VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/work-with-nat-instances.html), section *Disable source/destination checks* (checks on by default; the instance must be the source or destination of its traffic)
- AWS Network Firewall Developer Guide, [*Network Firewall stateless and stateful rules engines*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-rules-engines.html) (stateless engine prioritizes speed; stateful engine may delay delivery to group packets); [*Firewall policy settings*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-policy-settings.html) (stateful engine option changes may restart the engine); [*Stream exception policy options*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/stream-exception-policy.html) (Drop, Reject, Continue; API default Drop, console pre-selects Reject, Continue only for Classic policies)
- AWS blog posts, for history and design reasons: Jeff Barr, [*VPC Flow Logs – Log and View Network Traffic Flows*](https://aws.amazon.com/blogs/aws/vpc-flow-logs-log-and-view-network-traffic-flows/), AWS News Blog, June 10, 2015 (agents on instances before; CloudWatch Logs; 10-minute capture windows); Jeff Barr, [*New – VPC Traffic Mirroring – Capture & Inspect Network Traffic*](https://aws.amazon.com/blogs/aws/new-vpc-traffic-mirroring/), AWS News Blog, June 25, 2019 (copies encapsulated as in RFC 7348); Milind Kulkarni, [*Integrate your custom logic or appliance with AWS Gateway Load Balancer*](https://aws.amazon.com/blogs/networking-and-content-delivery/integrate-your-custom-logic-or-appliance-with-aws-gateway-load-balancer/), AWS Networking & Content Delivery Blog, November 16, 2020 (why Geneve: metadata TLVs for overlapping ranges; VXLAN and GRE evaluated and rejected for fixed-size fields); Channy Yun, [*AWS Network Firewall – New Managed Firewall Service in VPC*](https://aws.amazon.com/blogs/aws/aws-network-firewall-new-managed-firewall-service-in-vpc/), AWS News Blog, November 17, 2020 (what customers asked for; Suricata rulesets)
- Linux manual pages, [*tc-mirred(8)*](https://man7.org/linux/man-pages/man8/tc-mirred.8.html); [*ip-link(8)*](https://man7.org/linux/man-pages/man8/ip-link.8.html) (vxlan and geneve devices, Geneve default port 6081); [*conntrack(8)*](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html) (event mode)
- Suricata documentation, [*Suricata.yaml*](https://docs.suricata.io/en/latest/configuration/suricata-yaml.html) (the action-order default: pass, drop, reject, alert; "the most important signatures will be scanned first"; no reason given for the order)
- Suricata documentation, [*What is Suricata*](https://docs.suricata.io/en/latest/what-is-suricata.html) (IDS, inline IPS and network security monitoring; developed by the Open Information Security Foundation, stewardship since 2009)
- moto documentation, [*EC2* coverage](https://docs.getmoto.org/en/latest/docs/services/ec2.html) (flow logs, traffic mirror targets, filters and sessions; no filter-rule call); [*Network Firewall* coverage](https://docs.getmoto.org/en/latest/docs/services/network-firewall.html) (firewall only)
