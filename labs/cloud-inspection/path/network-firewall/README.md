# An inline IPS like AWS Network Firewall: stateless and stateful rule groups on the appliances

## Introduction

**What it is.** An intrusion prevention system (IPS) sits in the path of the traffic and can drop a request
it doesn't like, not only log it. Amazon Web Services (AWS) Network Firewall is one that AWS runs for you: a
managed firewall in the virtual private cloud (VPC), with stateless rules that judge each packet alone and
stateful rules, run by the open-source engine Suricata, that read whole flows (AWS, *What is AWS Network
Firewall?*).

**The problem it solves.** A firewall that only tracks connections decides by address, port and protocol. It
can't look inside a request, so it can't stop a bad one on an allowed port.

**Where it came from.** AWS launched Network Firewall in November 2020, because customers asked for things
its security groups, network access control lists (network ACLs) and other filters didn't do; the reading
`cloud-inspection-primer` tells that launch, and where Suricata comes from.

**Where it's used today.** Azure Firewall Premium and Google Cloud's Next Generation Firewall (NGFW)
Enterprise offer intrusion detection and prevention too ("The real cloud against what we built", below).

**Where this lab fits.** The last of six labs in the series `cloud-inspection-path`, in the module
*Inspection and visibility*. It keeps the inspection VPC of `cloud-inspection-path-inspection-hub` as it is
and teaches `fw1` and `fw2` to read what crosses them, the way Network Firewall would. After the series,
`cloud-inspection-troubleshooting` puts the whole module to work on three tickets.

## Before you start

- `cloud-inspection-path-inspection-hub`: the inspection VPC, the transit gateway's two route tables and
  appliance mode, which this lab keeps as they are.
- `cloud-inspection-path-traffic-mirroring`, Part 4: a Suricata rule, read on mirrored copies.
- `cloud-inspection-path-flow-logs`, Part 4: a custom flow log format.
- nftables: chains, rules read top to bottom, and counters, as in the earlier labs of this series.

## Scenario

Traffic between `web1` and `app1` now crosses `fw1` or `fw2` in the inspection VPC, with appliance mode keeping
both directions of a flow on one of them. The appliances only track connections: they can't look inside a
request.

The security team plans to move to AWS Network Firewall, and wants the appliances to work the same
way first, so that the rules they write now carry over: a **stateless rule group** that judges each packet
alone, then a **stateful engine**, Suricata, an open-source IPS, that reads whole flows and can drop a request it doesn't like.

You
build both on `fw1` and `fw2`, write the team's rule group, find out why a rule written first didn't win, fix
it, read the engine's alert log as the evidence, and look at the appliance's own flow log.

| Node | Role | Addresses, zone |
|---|---|---|
| `fw1`, `fw2` | the appliances: nftables and now Suricata, in `vpc-insp` | `fw1` `10.50.1.10` (us-east-1a), `fw2` `10.50.2.10` (us-east-1b) |
| `web1` | the web tier in `vpc-web` | `10.30.1.10` |
| `app1` | the payments application in `vpc-app`, page "hello from app1" | `10.40.2.10` |
| `hub`, `irouter` | the transit gateway and `vpc-insp`'s router, unchanged from the last lab | |
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, `flow-logs` | `10.250.0.10` |
| `inet`, `igw`, `gwlb`, `sensor` | the Internet path through the gateway load balancer; unchanged | |

## Concepts for this lab

**AWS Network Firewall.** A managed firewall that AWS runs in **firewall endpoints**, one in a subnet of each
Availability Zone you choose. Route tables send traffic to the endpoint, as they sent it to `fw1` and `fw2` in
this series (AWS, *What is AWS Network Firewall?*). With a transit gateway, the firewall sits in an inspection
VPC, and its attachment gets appliance mode on automatically (AWS, *How AWS Transit Gateway works*).

What the
endpoint does to a packet comes from a **firewall policy**: stateless rule groups, a stateless default action,
stateful rule groups and, with strict order, stateful default actions (AWS, *Firewall policy settings*).

**Rules that carry over.** The service's stateful rules are Suricata-compatible, and AWS's launch post points out
that rules can be imported from community Suricata rulesets ([Yun, 2020](https://aws.amazon.com/blogs/aws/aws-network-firewall-new-managed-firewall-service-in-vpc/)).
Writing the team's rules in that language now is what lets them carry over.

**Stateless rules.** The stateless engine "examines each packet in isolation": no direction, no connection. A
rule matches the 5-tuple (and optionally Transmission Control Protocol (TCP) flags), has a unique **priority**, and the engine processes rules
"starting from the lowest numbered priority setting"; AWS suggests steps of 100.

The action is one of **pass**
(no more inspection), **drop**, or **forward to stateful rules**. A packet no rule matches gets the policy's
stateless default action, chosen from the same three (AWS, *Working with stateless rule groups*; *Defining rule
actions*).

**Why two engines.** AWS compares each engine to a control you already know. The stateless engine "prioritizes
the speed of evaluation" and is "similar in behavior and use" to network ACLs; the stateful engine supports more
complex rules and logging, is similar to security groups, and "might delay packet delivery to group packets for
inspection" ([AWS, *Network Firewall stateless and stateful rules engines*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-rules-engines.html)).

In AWS's processing flow the stateless engine sees each packet first and may drop it, pass it, or forward it to the stateful engine, so a packet it settles never reaches the stateful engine.

One difference from security groups matters in an audit: by default the stateful engine lets traffic pass,
where a security group denies it (same page). So a policy that forwards traffic to the stateful engine with no
rules and no default drop blocks nothing there.

**Stateful rules.** The stateful engine reads Suricata-compatible rules and sees flows, both directions, and
the application layer: a Hypertext Transfer Protocol (HTTP) request's path, a Transport Layer Security (TLS) server name.

A rule's action is **pass**, **drop**,
**reject** or **alert**. Drop, reject and alert write an entry to the **alert log**; pass doesn't (AWS,
*Logging network traffic from AWS Network Firewall*).

**Two evaluation orders.** In **action order**, Suricata's own default, the engine evaluates all `pass` rules
before any `drop`, `reject` or `alert` rule, whatever order you wrote them in; a pass match ends inspection of
the flow.

In **strict order**, AWS's recommendation, rule groups go by priority and rules "in the order in which
they're defined", and you pick default actions for what nothing matched, such as **drop established** (AWS,
*Managing evaluation order for Suricata compatible rules*).

**Why the two orders exist.** Suricata loads rules "in the order of which they appear in files", but
processes them in a different one, by action; "The default order is: pass, drop, reject, alert" (Suricata 8.0.8
User Guide, *Action-order*). Its guide describes the order without giving the reasoning behind it.

Network
Firewall keeps that behavior as action order and adds strict order, recommended "because you can specify the
exact order in which the stateful engine evaluates your rules" (AWS, *Managing evaluation order for Suricata
compatible rules*). The choice is made once: the rule order of a policy can be set only when the policy is
created (AWS, *Firewall policy settings*).

**In this lab.** moto, the lab's cloud, has Network Firewall's firewall object but no policies or rule groups
(moto, *Network Firewall* coverage), so the engine is built on the appliances themselves, where Network
Firewall's endpoints would be.

The stateless rule group is an nftables chain on `fw1` and `fw2`; its last rule,
`queue num 0`, hands each packet to user space through a **netfilter queue** (NFQUEUE), where Suricata 8.0.8
reads it with `-q 0` and gives it a verdict, accept or drop: Suricata's IPS mode (Suricata, *Setting up
IPS/inline for Linux*). Its rules here are ordinary threat-detection rules, which Suricata evaluates in action
order. Suricata 8 also has a firewall mode, whose own rules are evaluated "as rules are in the file(s)"; its
documentation says the mode is still subject to change, and this lab doesn't use it (Suricata, *Firewall Mode
Design*).

<details class="deeper"><summary>Going deeper: a packet's way through fw1 after Task 1</summary>

1. The transit gateway sends a packet of `web1`'s flow to `vpc-insp`; `irouter` routes it to `fw1`'s `eth1`.
2. `fw1` forwards it back out of `eth1` (its route to `10.0.0.0/8` is the subnet's router). On the forward hook,
   nftables runs base chains by priority: `inet nfw` at `filter - 10` first, the stateless rule group.
3. A rule there accepts it (pass: the next base chain runs, Suricata never sees it), drops it, or queues it.
4. A queued packet waits in the kernel until Suricata, reading queue 0, answers. Accept: the packet goes on to
   `inet fw` at priority `filter`, the connection tracking rules of the last lab. Drop: it's gone, and for a TCP
   flow Suricata drops the rest of the flow too.
5. The queue rule has no `bypass` flag: with no program reading queue 0, the kernel drops what it would queue
   (Suricata, *Setting up IPS/inline for Linux*). The appliance fails closed.

</details>

## Part 1 — The stateless rule group, and the hand-off

**Why.** Cheap decisions first. A rule about addresses and ports needs no flow state, so it can be decided on
each packet before the stateful engine spends work on it. The security team has two: Internet Control Message Protocol (ICMP) traffic between the spokes
is fine and needn't be inspected, and nothing in `vpc-app` should ever open a connection to the web tier's port
80. Everything else goes to the stateful engine.

```show
title: "Three packets, three stateless verdicts"
text: "Simulated: after Task 1, a ping from web1, a request from app1 to web1's port 80, and a request from web1 to app1, each at fw1's stateless rule group."
simplifies: "The transit gateway and irouter are folded into one link each way; the reply packets are left out."
stage:
  nodes:
    web1: {at: [60, 60], kind: host, label: "web1"}
    app1: {at: [60, 260], kind: host, label: "app1"}
    fw1: {at: [440, 160], kind: server, label: "fw1: inet nfw"}
    sfe: {at: [820, 160], kind: server, label: "Suricata (queue 0)"}
  links: [web1-fw1, app1-fw1, fw1-sfe]
tables:
  "stateless rule group":
    columns: [priority, match, action]
    rows:
      - ["10", "ICMP", "pass"]
      - ["20", "10.40.0.0/16 to 10.30.0.0/16 TCP 80", "drop"]
      - ["default", "anything else", "forward to stateful"]
simulate:
  - caption: "web1's echo request matches priority 10: pass. It goes on to app1 without the stateful engine."
    send: [{from: web1, to: fw1, label: "ICMP echo", color: "#2b8a3e"}]
  - caption: "app1's SYN to web1's port 80 matches priority 20: drop. The stateless engine doesn't know or care that it is a new connection."
    send: [{from: app1, to: fw1, label: "SYN :80", color: "#c92a2a", drop: "priority 20: drop"}]
  - caption: "web1's SYN to app1's port 80 matches no rule. The default action hands it to queue 0; Suricata, with no stateful rules yet, accepts it."
    send: [{from: web1, to: fw1, label: "SYN :80", color: "#e8590c"}, {from: fw1, to: sfe, label: "queue 0", color: "#1c7ed6", at: 1}]
  - caption: "In the end each packet got the first verdict that matched it, and only the third reached the stateful engine. app1's answers to web1 come from port 80, not to it, so the priority 20 rule leaves them alone."
```

**Predict.** The priority 20 rule drops TCP from `vpc-app` to the web tier's port 80. Does it break `web1`'s requests to
`app1`, whose answers come from `app1` (`vpc-app`) to `web1`?

**Task 1.** On `fw1`, start Suricata in IPS mode on queue 0 with an empty stateful rule group, then load the
stateless rule group. Do the same on `fw2`: either appliance may carry any flow.

```bash on:fw1
mkdir -p /etc/nfw /var/log/suricata
touch /etc/nfw/stateful.rules
suricata -c /etc/suricata/suricata.yaml -q 0 -S /etc/nfw/stateful.rules -l /var/log/suricata \
  --pidfile /var/run/suricata.pid -D
until grep -q "Engine started" /var/log/suricata/suricata.log; do sleep 1; done
cat > /etc/nfw/stateless.nft <<'NFT'
table inet nfw
delete table inet nfw
table inet nfw {
  chain forward {
    type filter hook forward priority filter - 10; policy accept;
    iifname "eth1" oifname "eth1" jump stateless comment "from the transit gateway and back to it: the inspection VPC's path"
  }
  chain stateless {
    meta l4proto icmp counter accept comment "priority 10, pass: ICMP, not sent to the stateful engine"
    ip saddr 10.40.0.0/16 ip daddr 10.30.0.0/16 tcp dport 80 counter drop comment "priority 20, drop: vpc-app to the web tier's port 80"
    counter queue num 0 comment "default action: forward to the stateful engine (Suricata, queue 0)"
  }
}
NFT
nft -f /etc/nfw/stateless.nft
```

Run the same block on `fw2`. The arguments:

- `suricata -q 0`: read packets from netfilter queue 0 and give each a verdict (IPS mode); `-c` the
  configuration file, `-S` the only rule file to load, `-l` the log folder, `--pidfile` where its process id
  goes, `-D` run in the background. Suricata first, then the queue rule: until something reads queue 0, the
  kernel drops what it queues. The `until` loop waits for Suricata's log to say its engine has started.
- `table inet nfw` then `delete table inet nfw`: create the table if it's missing and empty it, so the file can
  be loaded again without doubling its rules.
- `priority filter - 10`: before the `inet fw` table of the last lab (priority `filter`).
- `iifname "eth1" oifname "eth1"`: only what comes from the transit gateway and goes back to it. The gateway load
  balancer's Geneve traffic arrives on `gnv0` and keeps its own rules.
- The rules in the `stateless` chain are evaluated top to bottom, so their order is their priority; the first
  verdict ends the chain. `counter` counts the packets each rule matched.

Then test from both sides:

```bash on:app1
curl -s -m 3 http://10.30.1.10/ || echo "no answer"
```

```bash on:web1
curl -s -m 3 http://10.40.2.10/
ping -c 3 -W 1 10.40.2.10
```

```bash on:fw1
nft list table inet nfw
```

On `app1`:

```text
no answer
```

On `web1`:

```text
hello from app1
PING 10.40.2.10 (10.40.2.10) 56(84) bytes of data.
64 bytes from 10.40.2.10: icmp_seq=1 ttl=57 time=3.45 ms
64 bytes from 10.40.2.10: icmp_seq=2 ttl=57 time=0.949 ms
64 bytes from 10.40.2.10: icmp_seq=3 ttl=57 time=0.331 ms

--- 10.40.2.10 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2027ms
rtt min/avg/max/mdev = 0.331/1.577/3.453/1.349 ms
```

On `fw1`:

```text
table inet nfw {
	chain forward {
		type filter hook forward priority filter - 10; policy accept;
		iifname "eth1" oifname "eth1" jump stateless comment "from the transit gateway and back to it: the inspection VPC's path"
	}

	chain stateless {
		meta l4proto icmp counter packets 4 bytes 336 accept comment "priority 10, pass: ICMP, not sent to the stateful engine"
		ip saddr 10.40.0.0/16 ip daddr 10.30.0.0/16 tcp dport 80 counter packets 0 bytes 0 drop comment "priority 20, drop: vpc-app to the web tier's port 80"
		counter packets 191 bytes 17234 queue to 0 comment "default action: forward to the stateful engine (Suricata, queue 0)"
	}
}
```

This is one of the lab's test runs; your counters differ. In it, the drop counter grew on `fw2`, not `fw1`:
the hash had sent `app1`'s attempts there.

### What happened

`app1` gets no answer: its synchronize (SYN) packet matched priority 20 and was dropped, on whichever appliance its flow's hash
picked. `web1` still gets the page and its pings are answered.

The answer to the Predict: no. `app1`'s answers
have source port 80 and a destination port of `web1`'s choosing, so the priority 20 rule (destination port 80) doesn't match
them, and they are queued to Suricata like the requests.

That is the stateless engine's limit: it can't tell an
answer from a request, so each rule must be written with both directions in mind, as the network ACL in the
`flow-logs` lab had to be. The counters say how many packets took each way; a counter on `fw2` grows only for
flows the hash gave it.

```quiz
question: "The stateless rule group passes ICMP at priority 10. What does that mean for a stateful rule about ICMP?"
choices:
  - text: "It never sees ICMP: a pass in the stateless group ends inspection of the packet"
    correct: true
    why: "Pass permits the packet at once; only packets forwarded to the stateful engine reach it."
  - text: "It sees ICMP after the stateless pass"
    why: "Pass means no more inspection. Forward to stateful is the action that hands a packet on."
  - text: "It sees the echo replies only"
    why: "Priority 10 matches every ICMP packet, request or reply: the stateless engine knows no direction."
```

## Part 2 — A stateful rule group, in the order it was written

**Why.** The team's change request lists the stateful rules as their policy reads, top to bottom: log ICMP
between the spokes, never let anyone fetch an admin page, then allow the web tier's requests to the app tier.
Read top to bottom, an admin request should be dropped.

```show
title: "One admin request, two matching rules"
text: "Simulated: after Task 2, web1 asks app1 for /admin; the request reaches Suricata on fw1."
simplifies: "The TCP handshake before the request, and the transit gateway on the way, are left out."
stage:
  nodes:
    web1: {at: [60, 160], kind: host, label: "web1"}
    fw1: {at: [440, 160], kind: server, label: "fw1: Suricata"}
    app1: {at: [820, 160], kind: host, label: "app1"}
  links: [web1-fw1, fw1-app1]
tables:
  "stateful rule group (as written)":
    columns: [line, rule, "matches /admin?"]
    rows:
      - ["1", "alert icmp", "no"]
      - ["2", "drop http /admin", "yes"]
      - ["3", "pass http web tier to app tier", "yes"]
simulate:
  - caption: "The request GET /admin reaches the engine. Two rules match it: line 2, drop, and line 3, pass."
    send: [{from: web1, to: fw1, label: "GET /admin", color: "#e8590c"}]
  - caption: "In action order, every pass rule is evaluated before any drop rule. Line 3 matches first: the flow is passed, and line 2 is never reached."
    send: [{from: fw1, to: app1, label: "GET /admin", color: "#2b8a3e"}]
  - caption: "In the end app1 answers (here with 404: it has no admin page). Nothing is written to the alert log: pass rules log nothing."
    send: [{path: [app1, fw1, web1], label: "404", color: "#c2255c"}]
```

**Predict.** After Task 2, `web1` asks `app1` for `/admin`. Does it get an answer? Does the alert log get an
entry? And does the `alert icmp` rule ever fire?

**Task 2.** On `fw1`, write the stateful rule group and tell Suricata to reload its rules. Then the same on
`fw2`.

```bash on:fw1
cat > /etc/nfw/stateful.rules <<'RULES'
# Fenwick Pay's stateful rule group (Suricata rules, as AWS Network Firewall accepts them)
alert icmp any any -> any any (msg:"NFW ICMP between the spokes"; sid:1000101; rev:1;)
drop http any any -> any any (msg:"NFW request for an admin page"; flow:to_server; http.uri; content:"/admin"; startswith; sid:1000102; rev:1;)
pass http 10.30.0.0/16 any -> 10.40.0.0/16 80 (msg:"NFW web tier to the app tier"; flow:to_server; sid:1000103; rev:1;)
RULES
kill -USR2 "$(cat /var/run/suricata.pid)"
sleep 3; tail -n 4 /var/log/suricata/suricata.log
```

A Suricata rule is an action, a header (protocol, source, `->`, destination) and options in parentheses
(Suricata, *Rules Format*):

- `http` in the header: the rule applies to flows Suricata has identified as HTTP, whatever the port.
- `flow:to_server`: only packets from the client toward the server.
- `http.uri; content:"/admin"; startswith;`: the request's path, normalized, must begin with `/admin`.
- `msg`: the text the alert log shows; `sid` the rule's number, unique; `rev` its revision.
- `kill -USR2`: the signal that makes Suricata load its rule files again while it keeps running (Suricata,
  *Rule Reloads*); its log says when the new rules are in, as the `tail` shows.

```bash on:web1
for i in 1 2 3 4; do curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://10.40.2.10/admin; done
ping -c 3 -W 1 10.40.2.10
```

```bash on:fw1
grep -c '"event_type":"alert"' /var/log/suricata/eve.json
```

On `web1`:

```text
404
404
404
404
PING 10.40.2.10 (10.40.2.10) 56(84) bytes of data.
64 bytes from 10.40.2.10: icmp_seq=1 ttl=57 time=1.80 ms
64 bytes from 10.40.2.10: icmp_seq=2 ttl=57 time=1.50 ms
64 bytes from 10.40.2.10: icmp_seq=3 ttl=57 time=0.754 ms

--- 10.40.2.10 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2004ms
rtt min/avg/max/mdev = 0.754/1.348/1.796/0.437 ms
```

On `fw1`:

```text
0
```

### What happened

Every admin request is answered (`404`: app1 has no such page, but it got the request), and the alert log is
empty. The answer to the Predict: the pass rule won. Suricata ordered the rules by action, pass before drop,
exactly as AWS describes action order; that the drop rule was written above it doesn't matter.

And `alert icmp`
never fires: the stateless group passes ICMP at priority 10, so no ICMP packet reaches the stateful engine.
Network Firewall's own logging works the same way: it is "only available for traffic that you forward to the
stateful rules engine" (AWS, *Logging network traffic from AWS Network Firewall*).

```quiz
question: "In action order, a flow matches a pass rule and an alert rule. What does the alert log show?"
choices:
  - text: "Nothing for this flow: pass rules are evaluated first and end inspection of the flow"
    correct: true
    why: "AWS: if a packet matches a pass rule, Suricata doesn't scan the other packets in that flow."
  - text: "An alert, because alert rules always log"
    why: "Only rules that are evaluated can log; a pass match stops the evaluation."
  - text: "An alert with action blocked"
    why: "Nothing blocked the flow; and the pass rule logs nothing."
```

## Part 3 — Strict order, and a rule group that doesn't depend on order

**Why.** A rule group that means something different from what it says is a finding in any audit. Network
Firewall gives you two ways out: a policy in **strict order**, where line 2 would be reached first and drop the
request, or rules that don't overlap, so that their order doesn't matter.

```show
title: "The same request, three ways"
text: "Simulated: web1's GET /admin under the Part 2 rules in action order, the same rules in strict order, and the fixed rules in action order."
simplifies: "Each way is one step; the TCP handshake is left out."
stage:
  nodes:
    web1: {at: [60, 160], kind: host, label: "web1"}
    fw1: {at: [440, 160], kind: server, label: "fw1: stateful engine"}
    app1: {at: [820, 160], kind: host, label: "app1"}
  links: [web1-fw1, fw1-app1]
tables:
  "verdict for GET /admin":
    columns: [rules, order, first match, result]
    rows: []
simulate:
  - caption: "Part 2's rules in action order (this lab's Suricata, and Network Firewall's action order): the pass rule is evaluated first. Passed."
    send: [{path: [web1, fw1, app1], label: "GET /admin", color: "#2b8a3e"}]
    tables: {"verdict for GET /admin": {set: [["Part 2", "action", "line 3 pass", "answered"]]}}
  - caption: "The same rules in a Network Firewall policy with strict order: line 2 is reached first. Dropped, with an alert. (Not built here: this lab's Suricata evaluates in action order.)"
    send: [{from: web1, to: fw1, label: "GET /admin", color: "#c92a2a", drop: "line 2: drop"}]
    tables: {"verdict for GET /admin": {set: [["Part 2", "strict (AWS)", "line 2 drop", "dropped"]]}}
  - caption: "Task 3's rules in action order: the pass rule excludes admin pages, so only the drop rule matches. In the end it is dropped in either order, and the alert log has the evidence."
    send: [{from: web1, to: fw1, label: "GET /admin", color: "#c92a2a", drop: "only the drop matches"}]
    tables: {"verdict for GET /admin": {set: [["Task 3", "action", "line 2 drop", "dropped"]]}}
```

**Predict.** After Task 3, `web1` asks for `/admin` sixteen times, each a new connection. Which appliance's
alert log will have the entries?

**Task 3.** On `fw1` and on `fw2`, change line 3 so that it no longer covers admin pages, and reload.

```bash on:fw1
sed -i 's|msg:"NFW web tier to the app tier"; flow:to_server; sid:1000103; rev:1;|msg:"NFW web tier to the app tier, not its admin pages"; flow:to_server; http.uri; content:!"/admin"; startswith; sid:1000103; rev:2;|' /etc/nfw/stateful.rules
grep 1000103 /etc/nfw/stateful.rules
kill -USR2 "$(cat /var/run/suricata.pid)"
```

- `content:!"/admin"; startswith;`: the `!` negates the match: the path must **not** begin with `/admin`.
- `rev:2`: a changed rule keeps its `sid` and gets a new revision.

```bash on:web1
for i in $(seq 16); do curl -s -m 2 -o /dev/null -w "%{http_code} " http://10.40.2.10/admin; done; echo
curl -s -m 3 http://10.40.2.10/
```

```show
title: "web1's link, live: the admin request that gets no answer"
text: "Run the test \"web1 asks app1 for /admin\" while this card is live, after Task 3: web1 opens the connection and sends its request, and retransmits it, but no answer comes back."
live:
  link: web1:eth1
  filter: HTTP
  after: 3
```

```bash on:fw1
grep '"event_type":"alert"' /var/log/suricata/eve.json | tail -n 1
```

```text
{"timestamp":"2026-12-26T00:54:08.015069+0000","flow_id":58964327335845,"event_type":"alert","src_ip":"10.30.1.10","src_port":50346,"dest_ip":"10.40.2.10","dest_port":80,"proto":"TCP","pkt_src":"wire/pcap","tx_id":0,"alert":{"action":"blocked","gid":1,"signature_id":1000102,"rev":1,"signature":"NFW request for an admin page","category":"","severity":3},"http":{"hostname":"10.40.2.10","url":"/admin","http_user_agent":"curl/8.14.1","http_method":"GET","protocol":"HTTP/1.1","length":0},"app_proto":"http","direction":"to_server","flow":{"pkts_toserver":3,"pkts_toclient":1,"bytes_toserver":243,"bytes_toclient":60,"start":"2026-12-26T00:54:08.013728+0000","src_ip":"10.30.1.10","dest_ip":"10.40.2.10","src_port":50346,"dest_port":80}}
```

The newest alert of one of the lab's test runs; your ports, flow id and times differ.

### What happened

`000` sixteen times: no answer within 2 seconds. The page itself still loads. Each blocked request left an
alert event in Suricata's Extensible Event Format (EVE) JavaScript Object Notation (JSON), the format Network Firewall's alert logs use too (AWS, *Contents of a AWS Network
Firewall log*): the flow's addresses and ports, the rule's `signature_id` and `signature`, and `"action":
"blocked"`.

The answer to the Predict: both. Appliance mode hashes each new connection to one zone, so the
sixteen are split between `fw1` and `fw2`, and each logs only its own; read both, or in AWS, the log
destination both endpoints write to.

A drop sends nothing back to the client, so `curl` waits for its
time-out rather than getting a reset; `reject` would send one (Suricata, *Rules Format*, Action).

```quiz
question: "Why does AWS recommend strict order, when the fixed rule group works in action order?"
choices:
  - text: "With strict order the rules are evaluated as written, so a rule group means what it says without rewriting rules to avoid overlaps"
    correct: true
    why: "AWS: strict order lets you specify the exact order in which the stateful engine evaluates your rules."
  - text: "Action order can't drop HTTP requests"
    why: "Task 3 dropped them in action order."
  - text: "Strict order is faster"
    why: "AWS's reason is control over the order, not speed."
```

## Part 4 — The appliance's own flow log

**Why.** The alert log says what the engine blocked. The flow log on the appliance's interface says what it
passed on, and from where. On an interface that forwards traffic, the default fields name the interface itself
as source or destination; the custom fields keep the real client.

```show
title: "One request through fw1, in fw1's flow log"
text: "Simulated: after Task 4, a request from web1 to app1 that the hash gives to fw1; two records on fw1's interface."
simplifies: "irouter and the transit gateway are folded into the links; only the request's direction is drawn."
stage:
  nodes:
    web1: {at: [60, 160], kind: host, label: "web1 10.30.1.10"}
    fw1: {at: [440, 160], kind: server, label: "fw1 10.50.1.10"}
    app1: {at: [820, 160], kind: host, label: "app1 10.40.2.10"}
  links: [web1-fw1, fw1-app1]
tables:
  "flow-fw1":
    columns: [direction, srcaddr, pkt-srcaddr, dstaddr, pkt-dstaddr]
    rows: []
simulate:
  - caption: "The request arrives at fw1's interface: ingress. dstaddr is fw1's own address; pkt-dstaddr is app1, where the packet is really going."
    send: [{from: web1, to: fw1, label: "SYN :80", color: "#e8590c"}]
    tables: {"flow-fw1": {set: [["ingress", "10.30.1.10", "10.30.1.10", "10.50.1.10", "10.40.2.10"]]}}
  - caption: "fw1 passes it on: egress. srcaddr is fw1's own address; pkt-srcaddr is web1, the real client."
    send: [{from: fw1, to: app1, label: "SYN :80", color: "#e8590c"}]
    tables: {"flow-fw1": {set: [["egress", "10.50.1.10", "10.30.1.10", "10.40.2.10", "10.40.2.10"]]}}
  - caption: "In the end the default fields alone would say the traffic came from fw1; pkt-srcaddr says who started it."
```

**Predict.** In `fw1`'s egress records for `web1`'s requests, which address will `srcaddr` show?

**Task 4.** On `ctl`, add a flow log on `fw1`'s network interface with a custom format, to a log group
`flow-fw1`, and apply. Then open eight connections from `web1` to `app1`: about half cross `fw1`.

```bash on:ctl
cat > /root/cloud/fwflow.tf <<'TF'
resource "aws_cloudwatch_log_group" "flow_fw1" {
  name = "flow-fw1"
}

resource "aws_flow_log" "fw1" {
  eni_id                   = aws_network_interface.fw1.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_fw1.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  log_format               = "$${version} $${interface-id} $${flow-direction} $${srcaddr} $${pkt-srcaddr} $${dstaddr} $${pkt-dstaddr} $${dstport} $${protocol} $${tcp-flags} $${traffic-path} $${action}"
  tags                     = { Name = "flow-fw1" }
}
TF
cd /root/cloud && tofu apply
```

The arguments are those of `flow-logs` Part 4; note the order of the address fields here: `srcaddr`,
`pkt-srcaddr`, `dstaddr`, `pkt-dstaddr`.

```bash on:web1
for i in $(seq 8); do curl -s -m 3 -o /dev/null -w "%{http_code} " http://10.40.2.10/; done; echo
```

After about 10 seconds:

```bash on:ctl
flow-logs flow-fw1
```

```text
5 eni-04ec6c9bbd5aae972 ingress 10.30.1.10 10.30.1.10 10.50.1.10 10.40.2.10 80 6 3 - ACCEPT
5 eni-04ec6c9bbd5aae972 egress 10.50.1.10 10.30.1.10 10.40.2.10 10.40.2.10 80 6 3 1 ACCEPT
5 eni-04ec6c9bbd5aae972 ingress 10.40.2.10 10.40.2.10 10.50.1.10 10.30.1.10 48586 6 19 - ACCEPT
5 eni-04ec6c9bbd5aae972 egress 10.50.1.10 10.40.2.10 10.30.1.10 10.30.1.10 48586 6 19 1 ACCEPT
```

Four records of one request and its answer, from one of the lab's test runs; the log has more, among them
the load balancer's health checks from `10.50.5.10`. Your interface id and ports differ.

### What happened

The answer to the Predict: `fw1`'s own address, `10.50.1.10`, with `web1`'s `10.30.1.10` in `pkt-srcaddr`. That
is AWS's rule for every intermediate interface, as in its transit gateway and network address translation (NAT) gateway examples (AWS, *Flow
log record examples*). Ingress records name `fw1` as `dstaddr` and `app1` as `pkt-dstaddr`. `traffic-path` is
`1` on the egress records: the packets leave toward the transit gateway's attachment, a resource in the same
VPC.

A search for `web1`'s traffic in the inspection VPC's flow logs must use `pkt-srcaddr`; the default format
would hide it.

```quiz
question: "An analyst searches the inspection VPC's default-format flow logs for srcaddr 10.30.1.10 and finds only ingress records on fw1. Why are the egress records missing from the search?"
choices:
  - text: "On fw1's egress records srcaddr is fw1's own address; web1's address is only in pkt-srcaddr, which the default format lacks"
    correct: true
    why: "For outgoing traffic, srcaddr is the address of the interface sending it."
  - text: "fw1 dropped web1's traffic"
    why: "Then web1's requests would fail; and a drop by the appliance itself isn't a flow log REJECT."
  - text: "Flow logs on an appliance record ingress only"
    why: "They record both directions, as Task 4's records show."
```

## The real cloud against what we built

| | AWS Network Firewall | Azure Firewall Premium | Google Cloud Next Generation Firewall (NGFW) Enterprise | This lab |
|---|---|---|---|---|
| Where it sits | firewall endpoints in a subnet per zone; route tables send traffic to them | the firewall, as the next hop of route tables | firewall endpoints, a zonal resource, for virtual machines in VPC networks | `fw1` and `fw2`, reached by the route tables and transit gateway of the last lab |
| Stateless rules | stateless rule groups: priority, pass, drop, forward to stateful | none: network rules are stateful | none: firewall rules are stateful | an nftables chain, top to bottom; the last rule queues to Suricata |
| Stateful engine | Suricata-compatible rules, action or strict order | signature-based intrusion detection and prevention, each signature disabled, alert, or alert and deny | intrusion detection and prevention with a default set of threat signatures | Suricata 8.0.8 in IPS mode on netfilter queue 0, action order only |
| Evidence | alert, flow and TLS logs, in Suricata's EVE JSON | alerts in the network rule logs | threat logs | `/var/log/suricata/eve.json` on each appliance; the VPC flow log on `fw1` |
| Managed for you | capacity, zones, engine updates | the same | the same | nothing: you start and reload Suricata yourself |

Not modeled: domain lists and TLS inspection, strict order and its default actions, the stream exception
policy, and AWS managed rule groups (the lab has no Internet to fetch rule sets from). The Azure and Google
columns are from the pages in the Reference.

## Summary

- AWS Network Firewall judges a packet twice: a stateless engine looks at each packet alone, and what it forwards goes to a stateful engine that reads whole flows.
- You built both engines on fw1 and fw2: an nftables chain as the stateless rule group, and Suricata on a netfilter queue as the stateful engine.
- A packet that the stateless rules pass or drop never reaches the stateful engine, so no stateful rule can see it or log it.
- In action order every pass rule is evaluated before any drop rule, which is why the admin request got through although the drop rule was written above the pass rule.
- Strict order reads rules as they are written; rules that don't overlap mean the same thing in either order, and that is how you fixed the rule group.
- The alert log is the evidence of what the engine blocked; each appliance logs only the flows it carried, so you have to read both.
- On an interface that forwards traffic, the default flow log fields name the appliance; the packet-level source address names the client that started the flow.
- With no program reading the queue the kernel drops what it would queue, so the appliance fails closed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Firewall endpoint | where AWS runs the firewall, one in a subnet of each zone you choose | Concepts for this lab |
| Firewall policy | the rule groups and default actions that decide what the endpoint does to a packet | Concepts for this lab |
| Stateless rule group | rules that examine each packet in isolation, by priority | Concepts for this lab |
| Stateful engine | the engine that sees flows in both directions and the application layer | Concepts for this lab |
| Action order | evaluating all pass rules before any drop, reject or alert rule | Concepts for this lab |
| Strict order | evaluating rule groups by priority and rules in the order they are defined | Concepts for this lab |
| Alert log | the record of drop, reject and alert matches; pass writes nothing to it | Concepts for this lab |
| IPS mode | Suricata giving each packet a verdict, accept or drop, instead of only watching | Concepts for this lab |
| Netfilter queue | the kernel's way to hand packets to a program in user space for a verdict | Concepts for this lab |
| Fail closed | stopping the traffic when the engine is not there to judge it | Concepts for this lab |
| Rule revision | the number that goes up when a rule changes and keeps its rule number | Part 3 |

## Verify

```bash
labctl check cloud-inspection-path-network-firewall
```

The Task 3 checks read each appliance's alert log: send the sixteen admin requests of Task 3, so that both
appliances get some.

## Security lens

- **Fail closed, on purpose.** Without the `bypass` flag a stopped Suricata stops the inspected traffic. That is
  the safe failure for payments traffic; watch the engine as you would a router.
- **Order is policy.** Review a rule group the way the engine reads it. Overlapping pass and drop rules in action
  order are a finding; strict order, or rules that can't overlap, close it.
- **Pass is a blind spot.** A stateless pass and a stateful pass both end inspection, and neither writes an
  alert. Pass what you must, as narrowly as you can.
- **Plain HTTP only.** Suricata read `/admin` because the request was in clear text. Inside HTTPS (HTTP over TLS), a firewall
  sees the TLS server name, not the path, unless it decrypts (Network Firewall's TLS inspection).
- **Same rules everywhere.** Either appliance carries any flow; both must load the same rule groups.

## Further consideration

1. The stateless group passes ICMP without inspection. What would you lose, and gain, by forwarding it to the
   stateful engine instead?
2. With strict order and the default action **drop established**, which rule would you have to add so that the
   web tier's requests to the app tier still work?
3. The team wants a weekly report of blocked admin requests by source. Which log, which fields, and which tool
   would you use in AWS?

## Reference

- AWS Network Firewall Developer Guide, [*What is AWS Network Firewall?*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/what-is-aws-network-firewall.html) (firewall endpoints, policies, rule groups); [*Firewall policy settings*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-policy-settings.html) (stateless default actions, stateful default actions with strict order, stream exception policy, HOME_NET, rule order set only at creation); [*Working with stateless rule groups*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/stateless-rule-groups-standard.html) (each packet in isolation, priority, steps of 100); [*Defining rule actions*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/rule-action.html) (pass, drop, forward to stateful; pass, drop, reject, alert)
- AWS Network Firewall Developer Guide, [*Network Firewall stateless and stateful rules engines*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-rules-engines.html) (stateless engine prioritizes speed and resembles network ACLs; stateful engine resembles security groups, may delay delivery, passes by default)
- Channy Yun, [*AWS Network Firewall – New Managed Firewall Service in VPC*](https://aws.amazon.com/blogs/aws/aws-network-firewall-new-managed-firewall-service-in-vpc/), AWS News Blog, November 17, 2020 (what customers asked for, Suricata rulesets)
- AWS Network Firewall Developer Guide, [*Managing evaluation order for Suricata compatible rules*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/suricata-rule-evaluation-order.html) (action order, strict order and why AWS recommends it, drop established); [*Logging network traffic from AWS Network Firewall*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-logging.html) (alert, flow and TLS logs; only traffic forwarded to the stateful engine); [*Contents of a AWS Network Firewall log*](https://docs.aws.amazon.com/network-firewall/latest/developerguide/firewall-logging-contents.html) (EVE JSON, alert action)
- Amazon VPC Transit Gateways, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html) (Network Firewall attachments with appliance mode on)
- Amazon VPC User Guide, [*Flow log records*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-log-records.html) and [*Flow log record examples*](https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs-records-examples.html) (srcaddr and pkt-srcaddr on an intermediate interface, traffic-path)
- Suricata 8.0.8 User Guide, [*Setting up IPS/inline for Linux*](https://docs.suricata.io/en/suricata-8.0.8/ips/setting-up-ipsinline-for-linux.html) (NFQUEUE, `-q`, no listener drops, `bypass`); [*Rules Format*](https://docs.suricata.io/en/suricata-8.0.8/rules/intro.html); [*HTTP Keywords*](https://docs.suricata.io/en/suricata-8.0.8/rules/http-keywords.html) (`http.uri`); [*Rule Reloads*](https://docs.suricata.io/en/suricata-8.0.8/rule-management/rule-reload.html) (SIGUSR2); [*Action-order*](https://docs.suricata.io/en/suricata-8.0.8/configuration/suricata-yaml.html#action-order) (loaded in file order, processed pass, drop, reject, alert); [*Firewall Mode Design*](https://docs.suricata.io/en/suricata-8.0.8/firewall/firewall-design.html) (firewall rules in file order, subject to change)
- moto documentation, [*Network Firewall* coverage](https://docs.getmoto.org/en/latest/docs/services/network-firewall.html)
- Microsoft Learn, [*Azure Firewall Premium features*](https://learn.microsoft.com/en-us/azure/firewall/premium-features) (intrusion detection and prevention)
- Google Cloud, [*Cloud Next Generation Firewall Enterprise intrusion prevention service overview*](https://docs.cloud.google.com/firewall/docs/about-intrusion-prevention) (firewall endpoints, threat signatures)
