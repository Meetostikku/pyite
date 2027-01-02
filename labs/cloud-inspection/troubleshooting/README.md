# Inspection troubleshooting: a page that never loads, a sensor gone quiet, and a status page no one gets

## Introduction

**What this lab is about.** Finding where a flow breaks in a cloud. On its way to a server, a packet meets
route tables, security groups and network access control lists (network ACLs), appliances, sensors and the
virtual machine (VM). Each of them decides part of the flow's way, and none of them reports the rest.

**Why it takes more than one tool.** Each tool of this module sees a different slice of a flow: route
tables, flow logs, connection tables and packet captures each answer a different question about it. The reading
`cloud-inspection-primer` tells where each tool came from, and its Part 8 shows why the configuration, the
flow log and the packets each answer a different part of the question.

**Where this lab fits.** This is the last lesson of the module *Inspection and visibility*, after the six
labs of the series `cloud-inspection-path`, from `cloud-inspection-path-flow-logs` to
`cloud-inspection-path-network-firewall`. It starts from the network that series built, with three tickets
to work, using the same tools.

## Before you start

- `cloud-inspection-path-flow-logs`: what a flow log record says, and what `ACCEPT` and `REJECT` prove.
- `cloud-inspection-path-traffic-mirroring`: a mirror session, its filter's rules, and Suricata on the sensor.
- `cloud-inspection-path-ingress-routing` and `cloud-inspection-path-gwlb-geneve`: a gateway route table, a gateway
  load balancer (GWLB) with its endpoint, and why both directions must pass the same appliance.
- `cloud-inspection-path-inspection-hub`: the inspection Virtual Private Cloud (VPC) behind the transit gateway,
  with appliance mode on.
- Editing OpenTofu code, reading a plan and applying it, as in every lab of the series.

## Scenario

Fenwick Pay's payment site runs on `web1`, in `vpc-web` in Amazon Web Services (AWS). Traffic from the Internet reaches it through the internet
gateway, whose gateway route table sends it to a gateway load balancer endpoint; the load balancer hands each flow
to one of two firewall appliances, `fw1` and `fw2`, in the inspection VPC.

A mirror session copies web1's web
traffic to the security team's `sensor`, where Suricata, an intrusion detection system (IDS), watches for requests
for administration pages. A flow log records web1's traffic. Traffic between `vpc-web` and `vpc-app` passes the
same appliances through the transit gateway.

That is how the series `cloud-inspection-path` left it. Since then,
three changes went in, and this morning three tickets are waiting. Work them in order: the first one hides the
second.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, `flow-logs` | `10.250.0.10` (provider control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and cloudsync, which builds the lab's network from them | `10.250.0.5` |
| `web1` | the payment pages (port 80) and, since CHG-3112, a status page (port 8080) | `10.30.1.10`; elastic Internet Protocol (IP) address `198.51.100.10` |
| `sensor` | the security team's sensor, the mirror's target, running Suricata | `10.30.9.10` |
| `gwlb` | the gateway load balancer and its endpoint `vpce-web` | `10.50.5.10`; endpoint `10.30.8.20` |
| `fw1`, `fw2` | the firewall appliances, one per zone | `10.50.1.10`, `10.50.2.10` |
| `app1` | the payments application in `vpc-app`; its monitoring polls web1 | `10.40.2.10` |
| `inet` | a user on the Internet | `203.0.113.10` |
| `wrouter`, `arouter`, `irouter`, `hub`, `igw` | the cloud's own routers; read them, as the provider's support desk would | |

| Ticket | Reported by | Text |
|---|---|---|
| 1 | customer support | "Since yesterday afternoon customers can't load the payment page. The browser waits and gives up. The monitoring from inside the company says web1 is up." |
| 2 | the security team | "Our sensor raised no alert for administration page requests from the Internet for two days. Our weekly test from the office network still alerts, so the sensor works." |
| 3 | the payments team | "Our monitoring in vpc-app can't reach web1's new status page on port 8080: every poll times out. We checked the flow log: it says ACCEPT for every attempt, so the network lets it through. Can you look at the cloud side again?" |

Each ticket's check tells you when it is fixed. A fix should leave the rest as the series left it: every web request
from the Internet through one appliance, both directions; the mirror copying web1's web traffic; appliance mode on.

## Concepts for this lab

### Follow one flow, both directions

An appliance in a cloud is in the path only because route tables say so, and a stateful one needs to see **both**
directions of a flow (the primer, Part 2). So for any flow that fails through an appliance, write down each
direction's hops and the one table entry that decided each hop:

| Hop | Request: decided by | Answer: decided by |
|---|---|---|
| into the VPC from the Internet | the internet gateway's gateway route table | |
| from the endpoint back into the VPC | the endpoint subnet's route table | |
| leaving web1's subnet | | web1's subnet's route table |
| through the appliance | the gateway load balancer's choice for the flow | the same choice, if the answer comes back by the endpoint |

`cloud-show routes` on `ctl` lists every route table with its associations. On an appliance, `conntrack -L`
shows what the appliance has seen of each flow: a Transmission Control Protocol (TCP) entry stuck in `SYN_SENT` with no `ASSURED` flag means the
appliance saw the client's first packet and never the server's answer.

### What a mirror filter copies

A mirror filter's rules are evaluated per direction, "from the lowest value to the highest value", and only what an
`accept` rule matches is copied; with no rule matching, nothing is (AWS, *Traffic mirror filters*). A rule matches on
protocol, ports **and** source and destination ranges. A test that passes from one place says nothing about traffic
from another.

### What a flow log's ACCEPT proves

A flow log record is written at the network interface (AWS, *Logging IP traffic using VPC Flow Logs*). `ACCEPT`
says that the cloud's security groups and network ACLs let the packets reach the
interface. It says nothing about what the VM did with them next: a service that
isn't listening, an application that never answers. A record marks one point on the packet's way; what lies
past that point needs looking at with other tools.

Why a flow log stops at the interface is in its design. It is collected by the provider's network, "outside of
the path of your network traffic", which is what lets it run without slowing anything down (AWS, *Logging IP
traffic using VPC Flow Logs*).

The same placement means it knows only what the network decided. AWS defines
the two actions in those terms: ACCEPT, the traffic was accepted; REJECT, for example "the traffic was not allowed
by the security groups or network ACLs, or packets arrived after the connection was closed" (AWS, *Flow log
records*). Neither value can speak for a program inside the VM, because the flow log never sees one.

## Part 1 — Ticket 1: the page that never loads

```show
title: "Where to look: one connection, two directions"
text: "Simulated: the troubleshooting order for a connection through an appliance that fails, drawn as questions, not as the answer."
simplifies: "The gateway load balancer and its endpoint are one node; each question is one look at one table or one connection list."
stage:
  nodes:
    inet: {at: [60, 160], kind: host, label: "inet"}
    igw: {at: [250, 160], kind: router, label: "igw"}
    vr: {at: [460, 160], kind: router, label: "wrouter"}
    gw: {at: [460, 20], kind: server, label: "gwlb + endpoint"}
    fw: {at: [760, 20], kind: server, label: "fw1 / fw2"}
    web: {at: [760, 160], kind: host, label: "web1"}
  links: [inet-igw, igw-vr, vr-gw, gw-fw, vr-web]
tables:
  "questions":
    columns: [hop, look at]
    rows: []
simulate:
  - caption: "First, the request: which table sends it from the internet gateway, and to what?"
    send: [{path: [inet, igw, vr], label: "request", color: "#e8590c"}]
    tables: {"questions": {set: [["igw to wrouter", "cloud-show routes: the edge association"]]}}
  - caption: "Does an appliance get it, and which? Its connection list shows the flow."
    send: [{path: [vr, gw, fw], label: "Geneve", color: "#1c7ed6"}]
    tables: {"questions": {set: [["igw to wrouter", "cloud-show routes: the edge association"], ["the appliance", "conntrack -L on fw1, fw2"]]}}
  - caption: "Then the answer: which table decides where web1's answer goes first?"
    send: [{from: web, to: vr, label: "answer", color: "#c2255c"}]
    tables: {"questions": {set: [["igw to wrouter", "cloud-show routes: the edge association"], ["the appliance", "conntrack -L on fw1, fw2"], ["web1's answer", "cloud-show routes: web1's subnet"]]}}
  - caption: "In the end, compare the two directions' paths: they must cross the same appliance."
```

**Predict.** Customers' browsers wait and give up; the monitoring from inside says web1 is up. Before you look at
anything: name two places where a request from the Internet could get through but its connection still never
completes.

**Task 1.** Work ticket 1. Follow one connection from `inet` to web1, both directions, and find the hop where they
part. Fix it in the OpenTofu code on `ctl` and apply it; `tofu plan` must then show no changes.

Useful commands, all read-only:

```bash on:inet
curl -v -m 4 http://198.51.100.10/
```

```bash on:ctl
cloud-show routes
```

```bash on:fw1
conntrack -L 2>/dev/null | grep 203.0.113.10
```

- `curl -v`: shows how far the connection gets before it waits.
- `conntrack -L`: the appliance's connection list; the state and the `[ASSURED]` flag say whether it saw both
  directions.

### What happened

Work it out before you read on; the check confirms it. Once inet's page loads six times out of six, ask what made
the change look harmless to whoever wrote it, and what would have warned them before it went in.

## Part 2 — Ticket 2: the sensor that stopped seeing

```show
title: "Which copies reach the sensor"
text: "Simulated: the question a mirror filter answers for each packet, for two sources."
simplifies: "One packet stands for each source's request; the VPC router makes the copies."
stage:
  nodes:
    inet: {at: [60, 160], kind: host, label: "inet 203.0.113.10"}
    office: {at: [60, 20], kind: host, label: "a test from 10.x"}
    vr: {at: [460, 160], kind: router, label: "wrouter: mirror filter"}
    web: {at: [840, 160], kind: host, label: "web1"}
    sensor: {at: [460, 20], kind: server, label: "sensor"}
  links: [inet-vr, office-vr, vr-web, vr-sensor]
tables:
  "copied?":
    columns: [source, matched rule]
    rows: []
simulate:
  - caption: "A request reaches web1's interface. The filter's inbound rules are tried lowest number first; the first match decides."
    send: [{path: [office, vr, web], label: "GET /admin", color: "#e8590c"}]
    tables: {"copied?": {set: [["a test from inside", "?"]]}}
  - caption: "Another request, from somewhere else. Same rules, different addresses."
    send: [{path: [inet, vr, web], label: "GET /admin", color: "#e8590c"}]
    tables: {"copied?": {set: [["a test from inside", "?"], ["inet", "?"]]}}
  - caption: "In the end, each '?' is answered by reading every field of the rules against each packet: protocol, ports, and both ranges."
```

**Predict.** The weekly test from the office network still alerts; requests from the Internet don't. Which
fields of a mirror filter rule could make that difference, and which could not?

**Task 2.** Work ticket 2 once ticket 1 is fixed (until then, inet's requests never get as far as the request
itself). Make inet's requests for administration pages alert on the sensor again, with a fix in the code on `ctl`.

```bash on:sensor
timeout 20 tcpdump -nni eth1 -c 6 udp port 4789
```

```bash on:inet
curl -s -o /dev/null -w "%{http_code}\n" http://198.51.100.10/admin/login
```

```bash on:sensor
tail -n 3 /var/log/suricata/eve.json
```

```bash on:ctl
cd /root/cloud && tofu state show aws_ec2_traffic_mirror_filter_rule.http_in
```

- `tcpdump … udp port 4789`: do copies of inet's packets arrive at all?
- `eve.json`: Suricata's event log, one JSON (JavaScript Object Notation) object per line; an alert names its
  `signature_id` and `src_ip`.
- `tofu state show`: the rule as OpenTofu last applied it.

### What happened

Before you read the check's result: what would a better test than "from the office network" have been, so that
this change couldn't have passed it?

## Part 3 — Ticket 3: ACCEPT, and still no page

```show
title: "What ACCEPT covers"
text: "Simulated: a poll from app1 to web1's port 8080, and where a flow log record is written along its way."
simplifies: "The transit gateway and the appliance are one hop here; the record is written where the packet meets web1's interface."
stage:
  nodes:
    app: {at: [60, 160], kind: host, label: "app1"}
    path: {at: [330, 160], kind: router, label: "tgw + appliance"}
    vr: {at: [600, 160], kind: router, label: "wrouter + flow log"}
    web: {at: [860, 160], kind: host, label: "web1"}
  links: [app-path, path-vr, vr-web]
tables:
  "flow-web":
    columns: [srcaddr, dstport, action]
    rows: []
simulate:
  - caption: "app1's SYN for port 8080 crosses the transit gateway and an appliance, and reaches vpc-web's router."
    send: [{path: [app, path, vr], label: "SYN :8080", color: "#e8590c"}]
  - caption: "The security group and the network ACL allow it: the flow log writes ACCEPT, and the packet is handed to web1's interface."
    send: [{from: vr, to: web, label: "SYN :8080", color: "#e8590c"}]
    tables: {"flow-web": {set: [["10.40.2.10", "8080", "ACCEPT"]]}}
  - caption: "In the end the record marks where the poll was seen and allowed. What happened to it after that point is not in the record."
```

**Predict.** The flow log shows `ACCEPT` records from app1 to port 8080, and none from web1 back. List, in the
order a packet meets them, the things on web1 itself that could keep the poll from being answered.

**Task 3.** Work ticket 3. Make app1's poll of `http://10.30.1.10:8080/` answered. Fix the setting where it
lives, and change nothing beyond what the ticket needs: whatever refused traffic before, other than this poll,
still refuses it.

```bash on:ctl
flow-logs flow-web | grep " 8080 "
```

```bash on:app1
curl -v -m 5 http://10.30.1.10:8080/
```

```bash on:web1
ss -ltn
```

- `ss -ltn`: the TCP ports web1 listens on (`-l` listening, `-t` TCP, `-n` numbers, not names).

### What happened

The payments team was right that the cloud let it through. Write down, for the ticket, which piece answered their
question ("does the network let it through?") and which piece answered the real one ("does web1 accept it?").

## Where each of these settings lives

| Setting | Where | Who changes it |
|---|---|---|
| a subnet's route table, a gateway route table | the cloud's API (OpenTofu on `ctl`) | the cloud team |
| a mirror filter's rules | the cloud's API | the security team, with the cloud team |
| the appliances' policy | `fw1`, `fw2` (nftables) | the security team |
| a VM's own settings: services, host firewall, applications | the VM | whoever owns the VM |

## Summary

- An appliance in a cloud is in the path only because route tables say so, and a stateful appliance needs to see both directions of a flow.
- For a flow that fails through an appliance, write down each direction's hops and the one table entry that decided each hop, then compare the two paths.
- An appliance's connection table shows what the appliance itself has seen of a flow, which routing tables alone can't tell you.
- A mirror filter is evaluated per direction, lowest rule number first, and only what an accept rule matches is copied.
- A flow log record is written at the network interface, and its action states what the cloud's own filters decided there.
- You worked three tickets in order, each from evidence to a fix, and ran a check to confirm each one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Gateway route table | the internet gateway's own route table, which decides where arriving traffic goes | Follow one flow, both directions |
| Endpoint | the load balancer's address in the web VPC, which route tables send traffic to | Follow one flow, both directions |
| Connection table | an appliance's list of the flows it has seen and their states | Follow one flow, both directions |
| Mirror filter | the rules that decide, per direction, what a mirror copies | What a mirror filter copies |
| Flow log record | a note of what the network decided, written at the network interface | What a flow log's ACCEPT proves |
| ACCEPT and REJECT | the two actions of a record: the traffic was accepted, or it was not allowed | What a flow log's ACCEPT proves |

## Verify

```bash
labctl check cloud-inspection-troubleshooting
```

## Security lens

- **Test a change the way traffic really arrives.** A test from inside the company proves little about a path from
  the Internet. Run the checks for an inspection change from outside, and in both directions of a flow.
- **Silence is not evidence.** A sensor that raises no alert, a firewall whose counters don't move, a log with no
  errors: each may mean nothing happened or that nothing reached it. Have a known test that must produce a result.
- **List every layer.** A connection to a VM in a cloud crosses route tables, security groups, network ACLs,
  appliances and the VM itself. A change that opens a path needs each layer on the list, and a ticket's fix should
  change only the layer at fault.

## Further consideration

1. Which single test, run after every change to Fenwick Pay's cloud, would have caught all three of these changes?
2. Ticket 3's flow log was read as "the network is fine". What would a flow log on the appliances' interfaces, or on
   the endpoint, have added?
3. Should the mirror filter copy requests from inside the company at all? What does each choice cost the sensor?

## Reference

- Amazon VPC User Guide, [*Logging IP traffic using VPC Flow Logs*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs.html) (collected outside the traffic path); [*Flow log records*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-log-records.html) (the ACCEPT and REJECT actions); [*Flow log record examples*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs-records-examples.html); [*Gateway route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/gateway-route-tables.html)
- Traffic Mirroring Guide, [*Traffic mirror filters*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-filters.html)
- Elastic Load Balancing, [*What is a Gateway Load Balancer?*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/introduction.html)
- Suricata documentation, [*EVE JSON output*](https://docs.suricata.io/en/latest/output/eve/eve-json-output.html)
- Linux manual pages, [*conntrack(8)*](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html); [*ss(8)*](https://man7.org/linux/man-pages/man8/ss.8.html); [*nft(8)*](https://www.netfilter.org/projects/nftables/manpage.html)
