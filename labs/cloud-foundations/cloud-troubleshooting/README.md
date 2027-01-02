# Cloud networking troubleshooting

## Introduction

**What this lab is.** Four tickets in a Virtual Private Cloud (VPC) built like the ones of
`platform-cloud-vpc` and `platform-cloud-connect`. It teaches no new construct. It adds a method: read the
objects the cloud's router obeys, in the order a packet meets them, and capture on the endpoints you
control.

**The problem it solves.** In a public cloud you can't log in to the router or capture on a gateway, so the
methods you use on a physical network don't carry over. Concepts explains what replaces them.

**Where it came from.** The cloud primer, `platform-cloud-primer`, tells how cloud networks became objects
behind an Application Programming Interface (API). Amazon Web Services (AWS) announced VPC Reachability
Analyzer, a tool that works out a path from the configuration instead of a capture, on 10 December 2020,
because connectivity faults caused by misconfiguration take longer to resolve as customers' networks grow
more complex ([Kameda, 2020](https://aws.amazon.com/blogs/aws/new-vpc-insights-analyzes-reachability-and-visibility-in-vpcs/)).
A fold in Concepts compares such tools with live captures.

**Where this lab fits.** This is the last lab of the `cloud-foundations` module and draws on both of its
series. The later modules of the Cloud networking area ask for the same constructs through the API.

## Before you start

This lab uses what the two cloud series built. Each line says what you should already be comfortable with:

- `platform-cloud-vpc-no-layer2`: a Virtual Private Cloud (VPC) router that owns `.1` on every virtual machine (VM) port, a `/32` route per VM, proxy Address Resolution Protocol (ARP).
- `platform-cloud-vpc-route-tables` and `platform-cloud-vpc-nat-gateway`: one route table per subnet as an `ip rule iif` rule, the main route table, a private subnet's default route to the Network Address Translation (NAT) gateway.
- `platform-cloud-vpc-security-groups`: a security group as an nftables chain, groups as sets of member addresses, `ct state established,related`.
- `platform-cloud-vpc-network-acls`: a network access control list (ACL) as two numbered, stateless nftables chains, rule `*`, and the ephemeral ports a client picks for its side of a connection.
- `platform-cloud-connect-peering`: a peering connection, routes on both sides, and why peering is not transitive.
- From the Linux and Transmission Control Protocol (TCP) lessons: reading a packet capture, and TCP's opening exchange of three packets.

## Scenario

Larkspur Freight runs its booking system in one VPC, VPC A (`10.20.0.0/16`). The
inventory team runs its own VPC, VPC B (`10.30.0.0/16`), and the two were joined last night by a peering
connection, `pcx-ab`. The same change window also tidied up a security group, finished the new batch
subnet and gave the public subnet a network ACL of its own. This morning four
tickets are waiting:

1. **Ticket 1, the batch team:** "The nightly job on `batch1` couldn't download its update from
   `http://203.0.113.10:8080/`. It times out. Funny thing: from `batch1` we can still reach `app1`."
2. **Ticket 2, the web team:** "Since last night our front end on `web1` gets timeouts calling the app application programming interface (API) on
   `app1` and `app2`, port 8080. The app team says their servers are up, and `app2` can call `app1` fine."
3. **Ticket 3, the app team:** "`app1` can't reach the inventory service at `http://10.30.1.10:8080/` in
   VPC B. Networking says the peering connection is active and the route is in place."
4. **Ticket 4, the operations team:** "Our uptime monitor at `203.0.113.20` has reported the booking site
   `http://198.51.100.10:8080/` down since last night. It isn't down: from our office at `203.0.113.10` it
   loads fine, and so it does from `app1`. Please fix the monitoring, or tell us what changed."

| Node | Role | Addresses |
|---|---|---|
| `vrouter` | VPC A's router: the cloud's software-defined network, one port per VM | `.1` on each VM port; `eth6` `10.20.255.0/31` (internet gateway), `eth7` `10.255.12.0/31` (`pcx-ab`) |
| `web1` | web tier and the booking site's front end (port 8080), public subnet `10.20.1.0/24`, group `sg-web` | `10.20.1.10`, elastic Internet Protocol (IP) address `198.51.100.10` |
| `natgw` | NAT gateway, public subnet, no security group | `10.20.1.20`, elastic IP `198.51.100.20` |
| `app1`, `app2` | app tier, private subnet `10.20.2.0/24`, group `sg-app` | `10.20.2.10`, `10.20.2.11` |
| `batch1` | batch job, batch subnet `10.20.3.0/24` (new last week) | `10.20.3.10` |
| `igw` | internet gateway (one-to-one NAT for elastic IPs) | `10.20.255.1`, `203.0.113.1` |
| `inet` | the Internet, three hosts on one node: the update server and the operations team's office (`.10`), the uptime monitor (`.20`), another host (`.25`) | `203.0.113.10`, `.20`, `.25` |
| `vpcb` | VPC B's router (FRR) | `10.30.1.1`, `eth2` `10.255.12.1/31` (`pcx-ab`) |
| `inv1` | the inventory service in VPC B | `10.30.1.10` |

The network design, written before the change window, says:

| Construct | Design |
|---|---|
| Route tables | `rt-public`: default route to the internet gateway. `rt-private`: default route to the NAT gateway, and VPC B through `pcx-ab`. The main route table `rt-main` keeps only the VPC's local route |
| Subnets | public → `rt-public`; private → `rt-private`; batch → like private: out through the NAT gateway |
| `sg-app` | inbound Transmission Control Protocol (TCP) port 8080 from `sg-web` only; everything else inbound dropped |
| `pcx-ab` | VPC A's private subnet and VPC B reach each other; nothing else crosses it |
| `nacl-public` | the public subnet's network ACL. Inbound: nothing from `203.0.113.25`, a scanner the security team blocks; then everything from inside the VPC, the booking site (TCP 8080) from anywhere, and replies to connections the public subnet opened. Outbound: everything into the VPC, the requests the NAT gateway forwards (TCP 8080), and replies to every client on the Internet. Everything else is dropped |
<!-- leak-ok: 203.0.113.25 (the design: the one address the security team blocks; the learner must know it) -->

A ticket is closed when the user's own test passes, and the design still holds: the main route table stays
private, only the web tier reaches the app tier, peering stays non-transitive, and the public subnet is open
to the Internet only where `nacl-public` says. The **Checks** panel tests both.

> **What's real here.** In Amazon Web Services (AWS) you would read these objects through the console or the API (`aws ec2
> describe-route-tables`, `describe-security-groups`). Here each one is the Linux that
> `platform-cloud-vpc` and `platform-cloud-connect` built for it: a route table is an `ip route` table, an
> association is an `ip rule`, a security group is an nftables chain and its sets, a network ACL is a pair
> of nftables chains with no connection state. Reading them is the same
> job: which object decided about this packet, and what does it say?

## Concepts for this lab

This lab teaches no new construct. What it adds is a method for clouds, where you can't capture on the
router, but you can read every object the router obeys.

**Why cloud troubleshooting works differently from a physical network.** On an on-premises network you can
log in to a switch or firewall, inspect its live forwarding table, and run a packet capture on any transit
interface. In a public cloud, the virtual router, internet gateway, peering fabric, and subnet filters are
software distributed across hypervisor hosts that you never log in to. What that design buys the provider is
isolation and scale; what it costs you during an outage is direct hop-by-hop command-line interface (CLI) access.

Because the virtual network is defined by objects in the cloud API, troubleshooting shifts from tracing
cables to reading those objects in the order a packet meets them, paired with captures on the endpoints you
do control.

### A packet's path is a list of decisions

In a physical network you find a fault by following the cable. In a cloud you follow the decisions. A packet
from a VM in one VPC to a VM in another meets them in a fixed order, and each one is an object you can read:

| # | Decision | The object | In this lab |
|---|---|---|---|
| 1 | may this VM send from this address? | the source/destination check | `nft list chain inet vpc prerouting` |
| 2 | which route table does this subnet use? | the subnet's route table association | `ip rule show` on `vrouter` |
| 3 | which route wins for this destination? | the route table | `ip route show table rt-private` |
| 4 | may it leave the source's subnet? | the source subnet's network ACL, outbound rules | `nft list chain inet vpc nacl_public_out` (only the public subnet has one here) |
| 5 | may it leave through this gateway or connection? | the gateway or peering's own rules | `nft list chain inet vpc forward`, `inet peering` on `vpcb` |
| 6 | may it enter the destination's subnet? | the destination subnet's network ACL, inbound rules | `nft list chain inet vpc nacl_public_in` |
| 7 | may it enter the destination VM's interface? | the destination's security group | `nft list chain inet vpc sg_app_in` |
| 8 | and the reply: steps 1 to 7 again, from the other side | the other side's association, table, ACLs and gateway | the same objects, read for the reply |

The last row is where many "it's active, but it doesn't work" tickets live. A reply is a new packet. It is
routed by the **destination's** route table, in the destination's network, which may be owned by another
team. A security group remembers a connection, so a reply to an allowed request needs no rule of its own.
A route table, a network ACL and the source/destination check remember nothing: each decides about the
reply as if it were the first packet it ever saw, with its own addresses and its own ports.

### Three questions for every ticket

1. **Does the first packet leave the source's subnet the right way?** `ip route get` with `iif` tells you the
   route the router would use for a packet that came in on a given port, without sending anything.
2. **Does it arrive?** A capture on the destination VM answers yes or no, and nothing else can.
3. **Does the reply leave, and where does it go?** The same capture shows replies leaving; captures further
   along the path, and the objects on the way back, say how far they get.

And one question before all three: **does it fail for everyone?** A fault that hits some clients or some
tries and not others lives in something that differs between them. A TCP connection is named by five fields
(protocol, both addresses, both ports). Put a request that worked next to one that didn't, compare them field
by field, and look for the decisions on the path that read the fields that differ.

### Read the object, then the design

The router's objects say what happens to a packet; the design table in the Scenario says what should. For
each decision on the path, read the object and compare it with its row. A row that matches rules that object
out. A row that differs is your lead, and it is only a lead until a capture or a counter shows the packet
meeting it. Where an object points at another one (a rule names a table, a rule names a set of addresses),
read the one it points at too: what a rule allows is whatever its reference holds right now.

**Why cloud filters time out instead of refusing.** When an application on a server is not listening on a
port, the server's operating system immediately replies with a TCP reset, so the client fails in
milliseconds. Cloud network filters and blackhole routes typically drop packets without sending any reply, so the client sees a timeout rather than an error.

The consequence for troubleshooting: a silent timeout points at a missing route or a network filter on the forward or return path, whereas an immediate connection refusal strongly suggests the packet reached a host.

<details class="deeper"><summary>Going deeper: path analyzers against live packet captures</summary>

Because reading every route table, security group, and subnet list by hand across multiple accounts is slow,
each major cloud has tools for this: AWS Reachability Analyzer, Azure Network Watcher IP flow verify and next hop, and Google Cloud Connectivity Tests. AWS says Reachability Analyzer builds a model of your network configuration and does not send packets or analyze the data plane ([AWS, how it works](https://docs.aws.amazon.com/vpc/latest/reachability/how-reachability-analyzer-works.html)); Google's Connectivity Tests analyze your configuration and, in some cases, also perform live data plane analysis ([Google Cloud, Connectivity Tests](https://docs.cloud.google.com/network-intelligence-center/docs/connectivity-tests/concepts/overview)).

Their blind spot is the inside of your virtual machines: a configuration analyzer sees the cloud's own objects, not a guest operating system firewall or a crashed application process, so live
captures on the endpoints remain the final proof.

</details>

## Part 1 — Method: read the decisions for a healthy flow

### The idea

Before any ticket, follow a flow that works and read each decision on its way, so that a broken one looks
different. `app1` fetching a page from `inet` crosses almost every construct in VPC A: the private subnet's
association, `rt-private`, the public subnet's network ACL (the NAT gateway sits in the public subnet, so
the request and the reply each cross it twice), the NAT gateway, `rt-public` for the NAT gateway's own port, and the internet gateway.

```show
title: "The decisions for app1 → inet, and for the reply"
text: "Simulated: app1 opens a connection to the Internet server. Each row of the table is one decision vrouter makes, and the object that made it."
tables:
  "decisions":
    columns: [packet, "came in on", "table looked up", "next hop"]
    rows: []
simulate:
  - caption: "app1's request arrives on vrouter eth3. The rule for eth3 says: look up rt-private. Its default route points at the NAT gateway. Entering the public subnet, nacl-public's inbound rule 100 (everything from inside the VPC) lets it in."
    send:
      - {path: [app1, vrouter, natgw], label: "SYN → 203.0.113.10", color: "#e8590c"}
    tables: {"decisions": {set: [["request", "eth3 (private)", "rt-private", "natgw 10.20.1.20"]]}}
  - caption: "The NAT gateway rewrites the source to its own address and sends the packet back to vrouter, now on eth2. eth2 is in the public subnet, so rt-public decides: default via the internet gateway. Leaving the public subnet, outbound rule 110 (TCP 8080) lets it out."
    send:
      - {path: [natgw, vrouter, igw, inet], label: "SYN from 10.20.1.20", color: "#e8590c"}
    tables: {"decisions": {set: [["request, translated", "eth2 (public)", "rt-public", "igw 10.20.255.1"]]}}
  - caption: "The reply comes back to the NAT gateway's elastic IP. The destination is inside the VPC, so the local route decides, before any subnet's table: the /32 for 10.20.1.20 on eth2. Its destination port is the NAT gateway's port for this connection; inbound rule 120 (TCP 1024-65535) lets it in."
    send:
      - {path: [inet, igw, vrouter, natgw], label: "SYN-ACK", color: "#c2255c"}
    tables: {"decisions": {set: [["reply", "eth6 (gateway)", "main (local route)", "natgw on eth2"]]}}
  - caption: "The NAT gateway translates the reply back to app1's address. Outbound rule 100 (everything into the VPC) lets it leave the public subnet, and vrouter sends it out of eth3, where sg-app's chain accepts it as part of a connection it already tracks."
    send:
      - {path: [natgw, vrouter, app1], label: "SYN-ACK → 10.20.2.10", color: "#c2255c"}
    tables: {"decisions": {set: [["reply, translated", "eth2 (public)", "main (local route)", "app1 on eth3"]]}}
```

### The tools and the questions

On `vrouter`, read the associations first. Rules are checked from the lowest number up, and the first one
that matches and finds a route decides:

```bash on:vrouter
ip rule show
```

| Part of a line | What it means |
|---|---|
| `10: from all to 10.20.0.0/16 lookup main` | the VPC's local route: any destination inside the VPC is looked up in the main table first, whatever port it came from |
| `103: from all iif eth3 lookup rt-private` | an association: packets that came in on `eth3` (`app1`'s port) use `rt-private` |
| `903: from all iif eth3 blackhole` | the end of the line for `eth3`: if the table had no route, the packet is dropped |

Then ask the router the question for one packet, without sending anything. `iif eth3` says "as if it came in
on `app1`'s port"; `from` gives its source address:

```bash on:vrouter
ip route get 203.0.113.10 from 10.20.2.10 iif eth3
ip route show table rt-private
```

```text
203.0.113.10 from 10.20.2.10 via 10.20.1.20 dev eth2 table rt-private
    cache iif eth3
default via 10.20.1.20 dev eth2 onlink
10.30.0.0/16 via 10.255.12.1 dev eth7
```

The first line is the decision: next hop `10.20.1.20` (the NAT gateway), out of `eth2`, found in
`rt-private`. The table itself has two routes: everything to the NAT gateway, and VPC B through the peering
connection.

Now run the flow for real. **Tests** has the commands too.

```bash on:app1
curl -s -m 3 http://203.0.113.10:8080/
```

```text
server=inet client=198.51.100.20:47716 xff=-
```

The Internet server saw the NAT gateway's elastic IP, `198.51.100.20`, not `app1`: both translations
happened.

The network ACL counted the flow too. Its outbound list is the one the request and the reply both left the
public subnet through: the request toward the internet gateway, the reply toward `app1`:

```bash on:vrouter
nft list chain inet vpc nacl_public_out
```

Read it top down, as the ACL does: the first rule that matches decides, and its counter moves. Rule 110
(TCP 8080) should have counted `app1`'s request on its way to the internet gateway, and rule 100 (into the
VPC) the reply on its way to `app1`. A `counter` with `packets 0` is a rule nothing has matched since the lab
started.

**Predict.** `ip route get` with `iif eth5` asks the same question for a packet from `batch1`'s port. Before
you run it, read the `ip rule` lines for `eth5`. Which table will it name, and what will the answer be?

### What happened

Every decision was readable: an `ip rule` line picked a table, a route in that table picked a next hop, and
the reply used the VPC's local route, and a numbered ACL rule's counter showed which line let each packet
into the public subnet. That is the whole method for the tickets: name the packet, name the port it arrives
on, and read the one rule, the one route and the one filter line that decide about it. A cloud console shows the
same things, as a subnet's "Route table" tab and a table's "Routes" tab.

## Part 2 — Ticket 1: the batch job can't reach the Internet

### The symptom

`batch1` reaches `app1` but not `inet`. Read that as evidence: traffic inside the VPC works, traffic out of it
doesn't. Inside the VPC the local route decides, before any subnet's table. So the part that fails is
everything after the local route: the subnet's association, its table, or the NAT gateway.

```show
title: "Inside works, outside doesn't: which decisions differ"
text: "Simulated: batch1 sends two packets, one to app1 and one to the Internet server. Only the second one needs batch1's subnet's route table."
tables:
  "decisions":
    columns: [destination, "decided by", result]
    rows: []
simulate:
  - caption: "batch1 → app1 (10.20.2.10). The destination is inside the VPC, so rule 10 and the local route decide. The batch subnet's own table is never read."
    send:
      - {path: [batch1, vrouter, app1], label: "to 10.20.2.10", color: "#2b8a3e"}
    tables: {"decisions": {set: [["10.20.2.10 (app1)", "the local route", "delivered"]]}}
  - caption: "batch1 → inet (203.0.113.10). Rule 10 doesn't match, so vrouter reads the rule for batch1's port and looks up the table it names. A table with no matching route passes the packet on to the next rule, and the last rule for every port is a blackhole."
    send:
      - {path: [batch1, vrouter], label: "to 203.0.113.10", color: "#c92a2a", drop: "not delivered"}
    tables: {"decisions": {set: [["203.0.113.10 (inet)", "the batch subnet's table", "no answer"]]}}
  - caption: "So the question for vrouter is narrow: which table does a packet from eth5 look up, and what does that table hold?"
```

### The tools and the questions

1. Run the user's test, **batch1 fetches its nightly update**. Note how it fails: at once with an error, or
   after a wait (curl exit code 28 is a timeout).
2. On `vrouter`, ask for the decision as `batch1` would get it:

   ```bash on:vrouter
   ip route get 203.0.113.10 from 10.20.3.10 iif eth5
   ```

   An answer with a `via` and a `dev` is a route. An error such as `RTNETLINK answers: Invalid argument` (or a
   route of type `blackhole`) means the packet would be dropped.
3. Read `ip rule show` for `eth5`, and **VPC A's route tables**. Which table does `eth5` look up? Does that
   table have a route out of the VPC?
4. Compare with the design table in the Scenario. Is the batch subnet's table the one the design names, or
   is the table the design names missing a route?

The difference matters. A change to a table changes every subnet that uses it; a change to one subnet's
association changes that subnet only. Before you change anything, list which subnets use the table you are
about to touch.

**Predict.** If the batch subnet's table turns out to be the right one but empty, what else in the VPC would
fail the same way? And if it is the wrong table, what would change for the other subnets when you fix it?

**Task 1.** Make `batch1` reach the Internet through the NAT gateway, as the design says, with every route
table still holding what the design table says.

### Confirm it

Repeat `ip route get` from step 2: it should now name the NAT gateway. Then run the user's test from
`batch1`:

```bash on:batch1
curl -s -m 3 http://203.0.113.10:8080/
```

The Internet server should name the NAT gateway's elastic IP as the client. **VPC A's route tables** should
still match the design table.

**Close the ticket:** one sentence for the batch team, and one for your own team. Then answer: what check would
have caught this before the batch team did, and why did a subnet that was "finished" last week work for
everything inside the VPC?

## Part 3 — Ticket 2: the front end gets timeouts from the app API

### The symptom

`web1` gets timeouts from `app1` and `app2`; `app2` reaches `app1` fine. The difference is the caller, not the
app servers: something treats `web1`'s packets and `app2`'s packets differently. Two of the decisions on the
list read who the sender is: a subnet's network ACL (steps 4 and 6) and the destination's security group
(step 7). `app2` and `app1` share a subnet, so between them no ACL applies; from `web1`, both kinds do.

```show
title: "A rule that names a group allows that group's members"
text: "Simulated: a security group rule whose source is another group. What the rule allows is whoever is in the group it names, at the moment the packet arrives."
start:
  ports:
    vrouter:eth3: {text: "sg-app", tone: info}
    vrouter:eth4: {text: "sg-app", tone: info}
tables:
  "the rule's source, resolved":
    columns: [step, "the rule names", "members right now"]
    rows: []
simulate:
  - caption: "A SYN for port 8080 reaches app1's port. sg-app's chain first asks: is this part of a connection already tracked? A new connection is not."
    send:
      - {path: [web1, vrouter], label: "SYN :8080", color: "#e8590c"}
  - caption: "Then each inbound rule in turn. A rule with a group as its source looks up that group's members now: the rule holds a reference, not a copy of the addresses."
    tables: {"the rule's source, resolved": {set: [["1", "a group (an nftables set)", "the set's elements"]]}}
  - caption: "If the sender's address is in that set and the port matches, the SYN is accepted and delivered. If no rule matches, the final drop counts it, and the sender sees a timeout."
    send:
      - {path: [vrouter, app1], label: "SYN :8080 ?", color: "#e8590c"}
  - caption: "So read three things: which group the rule names, who is in that group now, and which counter moves when the caller tries again."
```

### The tools and the questions

1. Run **Capture on app1 for 12 seconds**, then **web1 calls the app on app1 and app2**. Does the request
   (a `SYN`) reach `app1`'s interface? A security group on the router's port drops it before it gets there.
2. Read **Security group sg-app and the groups it can name**. For the `tcp dport 8080 accept` rule, which set
   is its source, and which addresses are in that set?
3. Look at the rule's counters, and at the final `drop`'s counter. Run the web tier's test again: which
   counter moves?
4. Compare the rule with the design in the Scenario.

Two facts help:

- nftables writes `ip saddr @sg_web_members` for "the source address is in the set `sg_web_members`". Here each set holds the members of
  one security group, as in `platform-cloud-vpc-security-groups`.
- `ct state established,related accept` is the first rule: replies to connections the app servers opened pass
  without any rule, so a broken inbound rule never shows up in the app servers' own outbound calls.

**Predict.** Before you read the rule: the ticket has two callers with two results. For each kind of rule
source you know (an address range, a group), what would have to be true for `web1` to time out and `app2`
to get in?

**Task 2.** Make `web1` reach the app tier on port 8080 again, with `sg-app` allowing exactly what the design
says.

### Confirm it

Run **web1 calls the app on app1 and app2**: both answer. Then check the design still holds, from the two
callers that must not get in:

```bash on:app2
curl -s -m 2 http://10.20.2.10:8080/; echo "exit $?"
```

```bash on:natgw
curl -s -m 2 http://10.20.2.11:8080/; echo "exit $?"
```

Both should end with `exit 28`, a timeout: their `SYN` is dropped by the final rule, as the design says.

**Close the ticket:** one sentence for the web team. Then answer: of the two facts in the ticket, which one
narrowed the search more, and why?

## Part 4 — Ticket 3: app1 can't reach the inventory service

### The symptom

"The peering connection is active and the route is in place." Both may be true. A peering connection carries
traffic that both VPCs' objects let through, in both directions: "active" says the two owners agreed to the
connection, and nothing about what each side's route tables, ACLs and groups do with a packet. A connection
that times out needs both halves checked: the request on its way to `inv1`, and the reply on its way back.

```show
title: "A request and its reply, each routed by the VPC it is in"
text: "Simulated: app1 opens a connection to inv1 across pcx-ab. Each VPC routes the packets inside it with its own objects, so the request and the reply meet different route tables."
tables:
  "who decides":
    columns: [packet, "in VPC A", "in VPC B"]
    rows: []
simulate:
  - caption: "app1's SYN arrives on vrouter's eth3. VPC A's objects decide: eth3's association, rt-private, the peering rule on vrouter."
    send:
      - {path: [app1, vrouter, vpcb], label: "SYN → 10.30.1.10", color: "#e8590c"}
    tables: {"who decides": {set: [["SYN", "eth3's table, the peering rule", "…"]]}}
  - caption: "On the far side of pcx-ab, VPC B's objects decide about delivering it to inv1."
    send:
      - {path: [vpcb, inv1], label: "SYN → 10.30.1.10", color: "#e8590c"}
    tables: {"who decides": {set: [["SYN", "eth3's table, the peering rule", "VPC B's route table, the peering rule"]]}}
  - caption: "inv1 answers. The SYN-ACK is a new packet for 10.20.2.10, and now VPC B's objects decide first, VPC A's after."
    send:
      - {path: [inv1, vpcb], label: "SYN-ACK → 10.20.2.10", color: "#c2255c"}
    tables: {"who decides": {set: [["SYN-ACK", "the local route, sg-app", "VPC B's route table, the peering rule"]]}}
  - caption: "A capture on each side of each decision tells you how far each packet got. Start where the ticket's own test ends: the destination."
```

### The tools and the questions

1. Start **Capture on inv1 for 12 seconds**, then run **app1 calls the inventory service**. Does the `SYN`
   from `10.20.2.10` arrive? Does a `SYN-ACK` leave? How many times does each appear?
2. If the answers are "yes, yes, several times", the request path works and the reply is lost after it leaves
   `inv1`. On `vpcb`, ask where a packet for `app1` would go:

   ```bash on:vpcb
   ip route get 10.20.2.10
   ```

   ```on:vpcb
   show ip route 10.20.2.10
   ```

3. Read VPC B's whole route table, as FRR holds it:

   ```on:vpcb
   show ip route
   ```

   Which routes does it hold, and which one would carry a reply to VPC A? **VPC B's routes in the kernel**
   shows the same table as the kernel forwards with.
4. Then check the other side's half, so you know you fixed the only missing piece: on `vrouter`,
   `ip route show table rt-private`.

`show ip route ADDRESS` asks FRR for the route that covers one address; `% Network not in table` means it has
none. `ip route get` asks the kernel the same question, and answers with the error `RTNETLINK answers:
Network unreachable` when no route matches. In `show ip route`, the letter in front of each line says where
the route came from: `C` connected, `S` static, `K` kernel; a static route to `blackhole` drops what it
matches.

```show
title: "Live: the packets that cross pcx-ab at VPC B's end"
text: "Live: TCP on vpcb's eth2, the peering connection's end in VPC B. Start the card, then run app1 calls the inventory service. Each dot is a real packet: note which way each one travels, and which kinds you see."
live:
  link: vpcb:eth2
  filter: TCP
```

**Predict.** Before you read VPC B's routes: if a reply leaves `inv1` but never reaches `app1`, which objects
on the decision list could have stopped it, and on which side of `pcx-ab` is each one?

**Task 3.** Make `app1` reach the inventory service, with the peering connection still carrying only traffic
between the two VPCs.

### Confirm it

Repeat the capture and the test. The capture should now show one `SYN`, one `SYN-ACK`, and the rest of the
exchange; the test prints `server=inv1 client=10.20.2.10:…`. The inventory service sees `app1`'s own address:
peering translates nothing.

**Close the ticket:** one sentence for the app team, and one for the team that owns the object you changed.
Then answer: which part of "the peering connection is active and the route is in place" was true, and which
question did it not answer?

## Part 5 — Ticket 4: the uptime monitor says the booking site is down

### The symptom

The site answers the office and doesn't answer the monitor: same server, same port, same path from the
internet gateway in. Read that as evidence: whatever stops the monitor reads something that differs between
the two clients. From `app1`, inside the VPC, the site loads too, so the decision is on the Internet side of
`web1`: the internet gateway, the decisions about packets entering or leaving the public subnet, or `web1`
itself.

```show
title: "Two clients, one site: which fields differ"
text: "Simulated: the office and the uptime monitor each load the booking site. A connection is named by five fields; put the two side by side."
tables:
  "requests":
    columns: [client, protocol, "client address:port", "server address:port", result]
    rows: []
simulate:
  - caption: "The office connects to the site's elastic IP. The internet gateway translates the destination to web1's address, vrouter delivers the SYN, and web1's SYN-ACK goes back the same way."
    send:
      - {path: [inet, igw, vrouter, web1], label: "SYN :8080", color: "#e8590c"}
      - {path: [web1, vrouter, igw, inet], label: "SYN-ACK", color: "#c2255c", at: 2.2}
    tables: {"requests": {set: [["office", "TCP", "203.0.113.10:port A", "198.51.100.10:8080", "page loaded"]]}}
  - caption: "The monitor connects to the same address and port, through the same gateway. Its packets differ from the office's in two fields: the client address, and the client port, which every new connection picks anew."
    send:
      - {path: [inet, igw], label: "SYN :8080", color: "#e8590c"}
    tables: {"requests": {set: [["monitor", "TCP", "203.0.113.20:port B", "198.51.100.10:8080", "…"]]}}
  - caption: "A client port changes on every try, and the office's tries keep working. So the field worth following is the address: which decisions on the path read the source address, and in what order?"
```

### The tools and the questions

1. Run the user's test, **The monitor and the office load the booking site**. How does the monitor's try
   fail: at once with an error, or after a wait? Which client address does `web1` print for the office?
2. Start **Capture on vrouter's internet gateway port for 12 seconds**, then run the test again. A capture on
   `eth6` sees what vrouter receives from the internet gateway and what it sends back. Does the monitor's
   `SYN` arrive here? Does anything go back?
3. Start **Capture on web1 for 12 seconds**, and run the test again. Does the monitor's `SYN` reach `web1`?
   If it reaches `eth6` but not `web1`, the decision is on vrouter, between those two ports.
4. Walk the decision list from `eth6` to `web1`'s port, and read each object. **The public subnet's network
   ACL** shows both lists with their counters. Run the test once more: which counter moves for the
   monitor's try?
5. Compare what you read with the design's `nacl-public` row, line by line, and in order.

Two facts help:

- nftables writes `ip saddr 192.0.2.0/24` for "the source address is in 192.0.2.0/24", and a rule with no `tcp` or `udp`
  part matches every protocol and port.
- The lists are checked top down, the first match decides, and `rule *` is the last line of each list. A
  rule further down never sees a packet an earlier rule already decided about.

**Predict.** Before you read the ACL: if the security group on `web1` were the decision that stopped the
monitor, where would the monitor's `SYN` stop showing up in your two captures? And if it were the network
ACL?

```show
title: "Live: the packets between VPC A and the internet gateway"
text: "Live: TCP on vrouter's eth6, VPC A's side of the internet gateway. Start the card, then run The monitor and the office load the booking site. Each dot is a real packet: count the ones coming in and the ones going back out."
live:
  link: vrouter:eth6
  filter: TCP
```

**Task 4.** Make the uptime monitor load the booking site, with `nacl-public` still dropping exactly what the
design says, and nothing changed on the Internet hosts.

### Confirm it

Run **The monitor and the office load the booking site** again: both answer, and `web1` prints each
client's own address. Then check that the design still holds, from the host the security team blocks and
from the Internet to a port the design doesn't open:

```bash on:inet
curl -s -m 2 --interface 203.0.113.25 http://198.51.100.10:8080/; echo "exit $?"
curl -s -m 2 http://198.51.100.10:22/; echo "exit $?"
```

Both should end with `exit 28`, a timeout: the ACL drops the `SYN` before `web1` could answer or refuse it.

**Close the ticket:** one sentence for the operations team, and one for the team that owns the object you
changed. Then answer: why did every request from `app1` and from the office work the whole time?

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| A subnet nobody configured | implicitly associated with the VPC's main route table | gets the system routes; a route table (user-defined routes) is associated with zero or one per subnet | routes belong to the VPC network, not to subnets, so there is no per-subnet association to forget | the port's rule names `rt-main` |
| Firewall source by group | security group as the source: the interfaces in that group | application security group as the source or destination (its interfaces must be in the same virtual network) | network tags or service accounts, or address ranges | `ip saddr @sg_web_members` |
| Routes for a peering | added by hand to the route tables of the subnets on both sides | added by Azure to every subnet on both sides once both peering links are created and Connected | subnet routes exchanged automatically once both sides configure the peering and it is active | static routes on `vrouter` and `vpcb` |
| A filter on the subnet | network ACL: stateless, rules checked in number order from the lowest, the first match decides, deny rules allowed, a reply needs a rule of its own | no stateless one: a network security group can be associated with a subnet, but its rules are stateful, so a reply to an allowed flow needs no rule | no subnet filter: VPC firewall rules are stateful and apply to the VMs' network interfaces | `nacl_public_in` / `nacl_public_out`: nftables chains with no `ct state` |
| Transitive peering | not supported | not through peering alone (gateway transit or an appliance is needed) | not supported | `inet peering` / `inet vpc` drop rules |
| Tool that reads the decisions for you | VPC Reachability Analyzer: names the blocking component, network ACL rules included | Network Watcher: IP flow verify, next hop, effective security rules | Connectivity Tests: analyzes the configured forwarding path, and in some cases sends live probes | `ip route get … iif`, `ip rule`, nft counters |

The method carries over even where the objects differ: in every cloud a packet meets an ordered list of
decisions, each one readable through the console or the API, and a reply meets its own list on the way back.
What changes is which of those decisions keep state and which ones each team owns.

## Summary

- In a cloud you can't capture on the router, but you can read every object the router obeys.
- A packet's path is a fixed list of decisions, and each decision is an object you can read.
- Three questions order the search: does the first packet leave the right way, does it arrive, and where does the reply go?
- Ask first whether it fails for everyone. If not, compare a request that worked with one that didn't, field by field.
- The objects say what happens and the design says what should happen. A difference is a lead until a capture or a counter confirms it.
- You worked four tickets this way, and closed each one only when the user's own test passed and the design still held.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Decision | one step on a packet's path where an object says what happens to it | A packet's path is a list of decisions |
| Object | a piece of the network's configuration that you can read through the console or the API | Concepts for this lab |
| Design table | what the network should do, to compare each object with | Read the object, then the design |
| Lead | a difference between an object and the design, not yet confirmed by a capture or a counter | Read the object, then the design |
| Five fields | the protocol, both addresses and both ports, which together name a TCP connection | Three questions for every ticket |
| Timeout | no answer at all, as when a packet is dropped on the way | Read the object, then the design |
| Refusal | an immediate TCP reset, which suggests the packet reached a host | Read the object, then the design |
| Path analyzer | a tool that works out a path from the configuration instead of a capture | Concepts for this lab |

## Verify

```console
labctl check platform-cloud-troubleshooting
```

## Further consideration

1. AWS's Reachability Analyzer reads the same objects you read here and names the one that blocks. What does
   such a tool *not* see that a capture on the destination VM would? Think about a VM's own firewall, and an
   application that isn't listening.
2. The batch subnet worked for every destination inside the VPC. Write one check, as a script or a policy,
   that would have failed the day the subnet was created.
3. Flow logs record each flow an interface or subnet accepted or rejected. For each of the four tickets, would
   a flow log have pointed at the decision that failed, and at which end of the path would you have read it?

## Reference

- AWS, *Amazon VPC User Guide*: [Subnet route tables](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-route-tables.html) (implicit association with the main route table; leave the main route table in its original state and explicitly associate each new subnet), [Security group rules](https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html) (a group as the source; no rules copied from the referenced group)
- AWS, *VPC Peering*: [Update your route tables for a VPC peering connection](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-routing.html) (routes on both sides), [VPC peering basics](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html) (no transitive peering, no overlapping CIDR blocks)
- AWS, *Amazon VPC User Guide*: [Custom network ACLs for your VPC](https://docs.aws.amazon.com/vpc/latest/userguide/custom-network-acl.html) (rules evaluated from the lowest number, deny rules placed earlier than the allow rules they carve out of, Reachability Analyzer finds network ACL rules), [Logging IP traffic using VPC Flow Logs](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs.html) (accepted and rejected traffic)
- AWS, [What is Reachability Analyzer?](https://docs.aws.amazon.com/vpc/latest/reachability/what-is-reachability-analyzer.html) (identifies the blocking component); [How Reachability Analyzer works](https://docs.aws.amazon.com/vpc/latest/reachability/how-reachability-analyzer-works.html) (models the configuration; "does not send packets or analyze the data plane")
- Google Cloud, [*Connectivity Tests overview*](https://docs.cloud.google.com/network-intelligence-center/docs/connectivity-tests/concepts/overview) (configuration analysis and, in some cases, live data plane analysis)
- Microsoft Learn: [Virtual network traffic routing](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview) (system routes, route tables per subnet, peering routes), [Virtual network peering](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-peering-overview), [Create, change, or delete a peering](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-manage-peering) (both sides Connected), [Application security groups](https://learn.microsoft.com/en-us/azure/virtual-network/application-security-groups), [Network security groups overview](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview) (rules stateful through flow records), [Network Watcher overview](https://learn.microsoft.com/en-us/azure/network-watcher/network-watcher-overview)
- Google Cloud: [Routes](https://docs.cloud.google.com/vpc/docs/routes) (routing defined at the VPC network level), [VPC Network Peering](https://docs.cloud.google.com/vpc/docs/vpc-peering) (subnet routes exchanged), [About peering connections](https://docs.cloud.google.com/vpc/docs/about-peering-connections) (ACTIVE on both sides), [VPC firewall rules](https://docs.cloud.google.com/firewall/docs/firewalls) (stateful; targets by network tag or service account, applied to instances' network interfaces), [Connectivity Tests overview](https://docs.cloud.google.com/network-intelligence-center/docs/connectivity-tests/concepts/overview)
- ip-rule(8), ip-route(8) (`ip route get … iif`), nft(8) (sets, counters), tcpdump(1); curl exit code 28 (Everything curl, "exit codes")
- Harunobu Kameda, [*New – VPC Reachability Analyzer*](https://aws.amazon.com/blogs/aws/new-vpc-insights-analyzes-reachability-and-visibility-in-vpcs/), AWS News Blog, 10 December 2020 (launch, the problem it was built for, no packets sent)
