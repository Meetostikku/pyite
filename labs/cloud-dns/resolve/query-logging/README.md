# Resolver query logs: who asked what, and where it went

## Introduction

**What it is and the problem it solves.** When a name fails in the cloud, the first question is what
happened to the query: who asked, what the resolver answered, and whether the query left for another
server. In a data center you would read your own Domain Name System (DNS) server's log. In a Virtual
Private Cloud (VPC) the resolver is the provider's. **Resolver query logging** is the provider's answer:
it records the queries the VPC resolver handles, and their answers (Route 53, *Resolver query logging*).

**Where it came from.** `cloud-dns-primer` tells the story of the cloud's resolver; this lab's story is its
log. Amazon Web Services (AWS) launched Route 53 Resolver query logging as a new feature on August 27, 2020, with a
launch post by Martin Beeby ([AWS News Blog, 2020](https://aws.amazon.com/blogs/aws/log-your-vpc-dns-queries-with-route-53-resolver-query-logs/)).
The response codes in its records are much older: Request for Comments (RFC) 1035 defined them in 1987
([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)).

AWS runs the VPC resolver, so you have no server of your own to read its logs from.
The launch post of 2020 gives the reasons customers asked for it: "Some wanted the logs so that they could be compliant with
regulations, others wished to monitor DNS querying behavior, so they could spot security threats. Others
simply wanted to troubleshoot application issues that were related to DNS" ([AWS News Blog, 2020](https://aws.amazon.com/blogs/aws/log-your-vpc-dns-queries-with-route-53-resolver-query-logs/)).

**Where this lab fits.** This is the sixth and last lab of the `resolve` series in the `cloud-dns` module,
after `cloud-dns-resolve-private-endpoints`, and it uses everything the series built: private zones,
forwarding and both endpoints. After it comes the module's `cloud-dns-troubleshooting`, where the logs and
the rest of the series are the tools.

## Before you start

- `cloud-dns-resolve-private-endpoints`: the lab before this one, whose end is this lab's start. `vpc-app`'s resolver has the private zones `cloud.corp.example` and `example.com`, forwards `corp.example` to the data center through the outbound endpoint `out-app`, keeps `cloud.corp.example` at home with a system rule, and answers the data center through the inbound endpoint `in-app`.
- `cloud-dns-resolve-outbound-forwarding`, Part 4: why a forwarding rule hides a private zone under it, and the system rule that undoes it.
- `cloud-inspection-path-flow-logs`: a CloudWatch Logs group as a destination, made with OpenTofu. Flow logs record packets; this lab's records are about names.
- The earlier labs of this series: private zones, split horizon, and resolver endpoints in both directions.

## Scenario

Kestrel Water's billing team has made its own private zone, `billing.corp.example`, for the VPC `vpc-app` in AWS, with one name in it: `api.billing.corp.example`, their new application programming interface (API) on `app1`. They report that `app1` gets "no such name" (NXDOMAIN) for it, and that DNS is broken.

Instead of guessing, you turn on the evidence trail the cloud gives you: **Route 53 Resolver query logging**. Every query a VPC's resolver answers becomes a record of which VPC and address asked, what, the answer, and whether it passed through an endpoint. You read your first records, log a second VPC, and then use the billing team's own failed query to show where it went and why. One rule fixes it, and the next record proves it.

Two VPCs matter here, each with one virtual machine (VM) and its own resolver, because the resolver is where a query becomes a record. The billing VPC's resolver deals with two others: its own VM, and the data center's DNS server. That server asks through the inbound endpoint, and gets forwarded queries through the outbound endpoint. Both ways run over the virtual private network (VPN) between the cloud and the data center. The second VPC's resolver serves only its own VM. The records of both go to one log group, which you read from the control node. The table gives every node.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, `query-logs` | `10.250.0.10` (the provider's control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them | `10.250.0.5` |
| `vra`, `app1` | `vpc-app`'s router and its VM | `vpc-app` `10.20.0.0/16`; `app1` `10.20.1.10` |
| `rsa` | `vpc-app`'s resolver: in a real cloud you never log in to it | `10.20.0.2`, `169.254.169.253`; inbound endpoint `in-app` `10.20.2.10`, `10.20.3.10`; outbound endpoint `out-app` `10.20.2.20`, `10.20.3.20` |
| `vrb`, `db1`, `rsb` | `vpc-data`, its VM and its resolver | `vpc-data` `10.30.0.0/16`, resolver `10.30.0.2`; `db1` `10.30.1.10` |
| `hub`, `inet`, `onprem1` | the transit gateway, the Internet, the data center's router and the VPN between them | |
| `lan1` | a server in the data center; its resolver is `dcdns` | `192.168.10.10` |
| `dcdns` | the data center's DNS server: `corp.example` is its own zone, `cloud.corp.example` it forwards to `in-app` | `192.168.20.53` |
| `pubdns`, `svc` | the Internet's DNS and the cloud services of the last lab; idle here | |

## Concepts for this lab

**What a query log is.** Route 53 Resolver query logging records the DNS queries the VPC resolver handles: queries from the VPCs you choose and their answers, queries from your own network that arrive through an inbound endpoint, queries that leave through an outbound endpoint, and queries that DNS Firewall rules act on (Route 53, *Resolver query logging*).

A flow log, from `cloud-inspection-path-flow-logs`, tells you that `10.20.1.10` sent a few packets to `10.20.0.2` on port 53.

A query log tells you that it asked for `api.billing.corp.example`, got NXDOMAIN, and that the query left through `out-app`. That is the difference between "the VM talked to DNS" and "the VM asked for this name, and here is what happened".

This lab uses it for the third reason the Introduction gives. The post also names the three destinations and when each suits:
S3 for compliance mandates, Firehose for streaming to another analysis tool, CloudWatch Logs to search
and raise alarms, which is the one used here.

**Two objects and an association.** A **query logging configuration** has a name and a destination: a CloudWatch Logs group, an Amazon S3 bucket or a Firehose delivery stream (Route 53, *AWS resources that you can send VPC Resolver query logs to*).

It says nothing about VPCs. An **association** says "log this VPC's queries to that configuration"; one configuration can log many VPCs, but only VPCs in its own Region, and the destination must be in that Region too (Route 53, *Managing Resolver query logging configurations*).

Instead of associating VPCs one by one, you can associate the configuration with a Route 53 Profile, which applies it to every VPC of the Profile (same page).

In OpenTofu the three pieces are:

| Resource | Arguments used here | What it says |
|---|---|---|
| `aws_cloudwatch_log_group` | `name` | where the records land |
| `aws_route53_resolver_query_log_config` | `name`, `destination_arn` | a configuration, and the Amazon Resource Name (ARN) of its destination |
| `aws_route53_resolver_query_log_config_association` | `resolver_query_log_config_id`, `resource_id` | which configuration, and the VPC whose queries it logs |

(Terraform AWS provider, *aws_route53_resolver_query_log_config* and *aws_route53_resolver_query_log_config_association*.)

**A record, field by field.** Each record is one line of JavaScript Object Notation (JSON). The fields this lab reads (Route 53, *Values that appear in VPC Resolver query logs*):

| Field | What it says | What it proves |
|---|---|---|
| `vpc_id` | the VPC the query came from | which VPC's resolver handled it, and so which zones and rules applied |
| `query_timestamp` | when, in Coordinated Universal Time (UTC) | the order of events |
| `query_name`, `query_type`, `query_class` | the question: name, record type, class | exactly what was asked, with its final dot |
| `rcode` | the response code the resolver returned: `NOERROR`, `NXDOMAIN`, `SERVFAIL`... | whether it worked, in DNS's own words |
| `answers` | each answer's `Rdata` (an address for an `A` record), `Type` and `Class` | what the VM was told |
| `srcaddr`, `srcport`, `transport` | the address and port the query came from, and the protocol: User Datagram Protocol (UDP) or Transmission Control Protocol (TCP) | who asked, as the resolver saw it |
| `srcids.instance` | the instance the query came from | which machine, by ID, when it is an instance |
| `srcids.resolver_endpoint` | the resolver endpoint the query passed through | that it came in from your network, or went out to it |

AWS's own example adds `version`, `account_id` and `region`, and the DNS Firewall fields when a firewall rule matched (Route 53, *Route 53 VPC Resolver query log example*).

**The response codes are the DNS's own.** The rcode field carries the response code defined in
Request for Comments (RFC) 1035, and each one points at a different place to look. NXDOMAIN is Name Error,
which "signifies that the domain name referenced in the query does not exist", and is meaningful only from
an authoritative server.

SERVFAIL is Server failure: "The name server was unable to process this query due
to a problem with the name server." A third, Refused, means "The name server refuses to perform the
specified operation for policy reasons" ([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)).

So NXDOMAIN is an answer about the zone, while SERVFAIL and Refused are about the server that sent them: one
couldn't answer, the other wouldn't.

**Unique queries only.** A resolver keeps answers in its cache for their time to live (TTL) and answers repeats from there. Query logging logs only unique queries: if an instance asks for a name again within the TTL, the resolver answers from its cache and the second query is not logged (Route 53, *Resolver query logging*). A log is evidence that a name was asked at least once in a while, not a count of every lookup.

**What a log can't see.** The resolver records who sent it the query. When the data center's server forwards a query for `lan1`, the record says `192.168.20.53`, `dcdns`, and not `lan1`: the forwarder is the client. To follow the trail back to `lan1` you need `dcdns`'s own log. The same holds in the other direction: a record says a query left through `out-app`, and `dcdns`'s log says what it did with it.

**How the lab builds it.** moto, the lab's stand-in for the AWS API, stores the configuration and its associations; a lab patch adds the delete calls moto 5.2.7 lacks. `cloudsync` gives each VPC's resolver node (`rsa`, `rsb`) a firewall rule that copies each DNS answer it sends, and a reader, `pyite-qlogd`, that turns each answer into a record in AWS's format and puts it in the CloudWatch Logs group in moto.

The lab's VMs are network interfaces, not instances, so `srcids` has no `instance` here.

`query-logs` on `ctl` prints a log group's records, oldest first, one per line: the lab's stand-in for `aws logs filter-log-events`.

## Part 1 — Turn on the evidence trail

**Why.** The billing team's report is a claim. Before you change anything, you want the cloud to tell you what its resolver sees. Start with names you know work, so you know what a good record looks like.

**How.** Three resources in a new file, `/root/cloud/querylog.tf`.

The configuration's `destination_arn` refers to the log group's `arn` attribute, so OpenTofu creates the group first. The association's `resource_id` is the VPC's ID, `aws_vpc.app.id`.

```show
title: "One query, one record"
text: "Simulated: app1 asks vpc-app's resolver for api.cloud.corp.example after Task 1, then asks again."
simplifies: "The resolver, its cache and the reader that writes the record are one box; the record goes to the CloudWatch Logs group on api, drawn as a box of its own."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1 10.20.1.10"}
    res: {at: [360, 160], kind: server, label: "resolver 10.20.0.2"}
    logs: {at: [660, 160], kind: server, label: "resolver-queries"}
  links: [app1-res, res-logs]
tables:
  "resolver-queries":
    columns: [srcaddr, query_name, rcode, answer]
    rows: []
simulate:
  - caption: "Task 1 associates the configuration vpc-queries with vpc-app. app1 asks for api.cloud.corp.example."
    send: [{path: [app1, res], label: "A api.cloud.corp.example?"}, {path: [res, app1], label: "10.20.1.10", at: 1.2}]
  - caption: "The resolver answered a query from vpc-app, so it writes a record to the configuration's log group."
    send: [{path: [res, logs], label: "record"}]
    tables: {"resolver-queries": {set: [["10.20.1.10", "api.cloud.corp.example.", "NOERROR", "10.20.1.10"]]}}
  - caption: "app1 asks again within the TTL. The resolver answers from its cache, and AWS logs unique queries only: no new record."
    send: [{path: [app1, res], label: "A api.cloud.corp.example?"}, {path: [res, app1], label: "10.20.1.10 (cache)", at: 1.2}]
```

**Predict.** `app1` asks for `api.cloud.corp.example` twice in a row. How many records will the log group hold for it, and which field will say the query came from `vpc-app`?

**Task 1.** On `ctl`, write `/root/cloud/querylog.tf` with a CloudWatch Logs group `resolver-queries`, a query logging configuration `vpc-queries` that writes to it, and its association with `vpc-app`. Apply.

```bash on:ctl
cat > /root/cloud/querylog.tf <<'TF'
# Where the records go: a CloudWatch Logs group
resource "aws_cloudwatch_log_group" "resolver_queries" {
  name = "resolver-queries"
}

# The query logging configuration: a name and a destination, nothing about which VPCs
resource "aws_route53_resolver_query_log_config" "vpc_queries" {
  name            = "vpc-queries"
  destination_arn = aws_cloudwatch_log_group.resolver_queries.arn
}

# vpc-app's resolver logs every query it answers to that configuration
resource "aws_route53_resolver_query_log_config_association" "app" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.vpc_queries.id
  resource_id                  = aws_vpc.app.id
}
TF
cd /root/cloud && tofu apply
```

The plan adds three resources; type `yes`. Now ask from `app1`, twice for one name and once for a data center name:

```bash on:app1
dig +short api.cloud.corp.example A
dig +short api.cloud.corp.example A
dig +short db.corp.example A
```

```text
10.20.1.10
10.20.1.10
192.168.10.20
```

Read the records. `query-logs resolver-queries` prints every record in the group, one JSON object per line. `jq` (a command-line JSON processor) picks and reshapes them: `select(...)` keeps the records for which the condition is true, `==` compares a field with a value, and `and` joins two conditions. Without other options, `jq` prints each record it keeps indented, one field per line:

```bash on:ctl
query-logs resolver-queries | jq 'select(.srcaddr == "10.20.1.10" and .query_name == "api.cloud.corp.example.")'
```

```text
{
  "version": "1.100000",
  "account_id": "123456789012",
  "region": "us-east-1",
  "vpc_id": "vpc-880cb1b8cb7796d86",
  "query_timestamp": "2026-12-26T02:41:54Z",
  "query_name": "api.cloud.corp.example.",
  "query_type": "A",
  "query_class": "IN",
  "rcode": "NOERROR",
  "answers": [
    {
      "Rdata": "10.20.1.10",
      "Type": "A",
      "Class": "IN"
    }
  ],
  "srcaddr": "10.20.1.10",
  "srcport": "57050",
  "transport": "UDP",
  "srcids": {}
}
```

Your identifiers, times and ports differ. Read it against the table in Concepts: `vpc_id` is `vpc-app`'s ID, `srcaddr` is `app1`'s address, the question is an `A` record for `api.cloud.corp.example.` (with its final dot, as DNS writes names), `NOERROR`, one answer, `10.20.1.10`.

`srcids` is empty: no endpoint was involved, and `app1` is a network interface, not an instance.

One line per query, for all of `app1`'s: `-r` prints raw text instead of JSON strings, `[...] | @tsv` puts the fields in a tab-separated row, and `.srcids.resolver_endpoint // "-"` prints the field, or `-` when it is missing:

```bash on:ctl
query-logs resolver-queries | jq -r 'select(.srcaddr == "10.20.1.10") | [.query_name, .rcode, (.srcids.resolver_endpoint // "-")] | @tsv'
```

```text
api.cloud.corp.example.	NOERROR	-
db.corp.example.	NOERROR	rslvr-out-42a60263dcb2fe285
```

(Trimmed: test records left out.) `api.cloud.corp.example` appears once, not twice: the second query was a repeat within the TTL.

`db.corp.example` names an endpoint, `rslvr-out-...`: the rule `corp` sent it out through `out-app` to the data center. Compare with `cloud-show dns`:

```bash on:ctl
cloud-show dns | grep endpoint
```

```text
endpoint in-app rslvr-in-d0795107bd4e62d04 inbound in vpc-app: 10.20.2.10, 10.20.3.10
endpoint out-app rslvr-out-42a60263dcb2fe285 outbound in vpc-app: 10.20.2.20, 10.20.3.20
vpc endpoint vpce-d803f94612c2bf785 interface com.amazonaws.us-east-1.monitoring in vpc-app, private DNS true
vpc endpoint vpce-362ec94b95e50636f gateway com.amazonaws.us-east-1.s3 in vpc-app, private DNS false
```

Now the other way in. `lan1` asks its own server, `dcdns`, which forwards `cloud.corp.example` to `in-app`. `dcdns` keeps answers in its own cache too, and if it has this name cached it won't ask the cloud at all, so first empty that part of its cache.

`unbound-control flush_zone` removes every cached name at or under the one you give; `-c` names the configuration file that says how to reach the running Unbound:

```bash on:dcdns
unbound-control -c /etc/unbound/unbound.conf flush_zone cloud.corp.example
```

```bash on:lan1
dig +short api.cloud.corp.example A
```

```bash on:ctl
query-logs resolver-queries | jq -c 'select(.srcaddr == "192.168.20.53") | {query_name, rcode, srcaddr, srcids}'
```

```text
{"query_name":"api.cloud.corp.example.","rcode":"NOERROR","srcaddr":"192.168.20.53","srcids":{"resolver_endpoint":"rslvr-in-d0795107bd4e62d04"}}
```

`-c` prints each result on one line; `{query_name, rcode, srcaddr, srcids}` builds a smaller object with just those fields. The query came from `192.168.20.53`, `dcdns`, not from `lan1`, and `srcids.resolver_endpoint` is `in-app`'s ID: it arrived through the inbound endpoint. The cloud's log ends at the data center's forwarder.

### What happened

The answer to the Predict: one record, because the repeat came from the cache, and `vpc_id` says `vpc-app`. The association turned logging on for every query `vpc-app`'s resolver answers: its own VM's, and the data center's through `in-app`, because the inbound endpoint lives in `vpc-app`.

In the lab you can see the machinery on `rsa`, which in a real cloud you never could. The reader writes each record there too, one file per configuration, and the firewall table copies the answers:

```bash on:rsa
nft list table ip r53qlog
```

```text
table ip r53qlog {
	chain output {
		type filter hook output priority filter; policy accept;
		ip saddr { 10.20.0.2, 10.20.2.10, 10.20.3.10, 169.254.169.253 } udp sport 53 log prefix "qlog" group 4 snaplen 4096 comment "the resolver's answers, for query logging"
	}
}
```

The rule copies to the reader only answers that leave from the resolver's own addresses and the inbound endpoint's, over UDP from port 53.

```quiz
question: "dcdns forwards lan1's query for api.cloud.corp.example to in-app. What is the record's srcaddr?"
choices:
  - text: "192.168.20.53, dcdns's address, with in-app's ID in srcids.resolver_endpoint"
    correct: true
    why: "The resolver sees who sent it the query: the forwarder. lan1 shows only in dcdns's own log."
  - text: "192.168.10.10, lan1's address, carried through by the forwarder"
    why: "A forwarder sends its own query from its own address; nothing carries lan1's address along."
  - text: "10.20.2.10, the inbound endpoint's address"
    why: "That is where the query arrived, not where it came from."
```

## Part 2 — One configuration, two VPCs

**Why.** Kestrel's analytics team in `vpc-data` uses the same names. Security wants one log group for the company's DNS, not one per team, and to be able to tell the teams apart.

**How.** A second `aws_route53_resolver_query_log_config_association`, to the same configuration, with `resource_id = aws_vpc.data.id`. Nothing else changes: the configuration and its destination stay as they are.

```show
title: "Two VPCs, one log group"
text: "Simulated: app1 in vpc-app and db1 in vpc-data each ask for portal.example.com after Task 2."
simplifies: "Each VPC's resolver is drawn as one box; both write to the same log group on api."
stage:
  nodes:
    app1: {at: [60, 80], kind: host, label: "app1 (vpc-app)"}
    db1: {at: [60, 260], kind: host, label: "db1 (vpc-data)"}
    rsa: {at: [360, 80], kind: server, label: "resolver 10.20.0.2"}
    rsb: {at: [360, 260], kind: server, label: "resolver 10.30.0.2"}
    logs: {at: [680, 170], kind: server, label: "resolver-queries"}
  links: [app1-rsa, db1-rsb, rsa-logs, rsb-logs]
tables:
  "resolver-queries":
    columns: [vpc_id, srcaddr, query_name, answer]
    rows: []
simulate:
  - caption: "app1 asks vpc-app's resolver. vpc-app has the private zone example.com, so the answer is the private one."
    send: [{path: [app1, rsa], label: "A portal.example.com?"}, {path: [rsa, app1], label: "10.20.1.10", at: 1.2}, {path: [rsa, logs], label: "record", at: 2.0}]
    tables: {"resolver-queries": {set: [["vpc-app", "10.20.1.10", "portal.example.com.", "10.20.1.10"]]}}
  - caption: "db1 asks vpc-data's resolver. vpc-data has no such zone, so the answer is the public one from the Internet's DNS."
    send: [{path: [db1, rsb], label: "A portal.example.com?"}, {path: [rsb, db1], label: "public answer", at: 1.2}, {path: [rsb, logs], label: "record", at: 2.0}]
    tables: {"resolver-queries": {set: [["vpc-app", "10.20.1.10", "portal.example.com.", "10.20.1.10"], ["vpc-data", "10.30.1.10", "portal.example.com.", "public address"]]}}
  - caption: "Same name, same log group, two answers: vpc_id says which resolver, with which zones, answered."
```

**Predict.** `db1` and `app1` both ask for `portal.example.com`, the split-horizon name of `cloud-dns-resolve-split-horizon`. Which fields of the two records will differ?

**Task 2.** On `ctl`, add to `/root/cloud/querylog.tf` an association of `vpc-queries` with `vpc-data`. Apply.

```bash on:ctl
cat >> /root/cloud/querylog.tf <<'TF'

# One configuration, a second VPC: vpc-data's queries go to the same log group
resource "aws_route53_resolver_query_log_config_association" "data" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.vpc_queries.id
  resource_id                  = aws_vpc.data.id
}
TF
cd /root/cloud && tofu apply
```

The plan adds one resource. Then ask from both VPCs:

```bash on:db1
dig +short api.cloud.corp.example A
dig +short portal.example.com A
```

```bash on:app1
dig +short portal.example.com A
```

One row per record, with the VPC first; `.answers | map(.Rdata) | join(",")` lists every answer's value, separated by commas:

```bash on:ctl
query-logs resolver-queries | jq -r '[.vpc_id, .srcaddr, .query_name, .rcode, (.answers | map(.Rdata) | join(","))] | @tsv'
```

```text
vpc-880cb1b8cb7796d86	10.20.1.10	api.cloud.corp.example.	NOERROR	10.20.1.10
vpc-880cb1b8cb7796d86	10.20.1.10	db.corp.example.	NOERROR	192.168.10.20
vpc-880cb1b8cb7796d86	192.168.20.53	api.cloud.corp.example.	NOERROR	10.20.1.10
vpc-08e46b21096f89def	10.30.1.10	api.cloud.corp.example.	NOERROR	10.20.1.10
vpc-08e46b21096f89def	10.30.1.10	portal.example.com.	NOERROR	203.0.113.80
vpc-880cb1b8cb7796d86	10.20.1.10	portal.example.com.	NOERROR	10.20.1.10
```

(Trimmed: test records left out.)

```bash on:ctl
cloud-show vpc
```

```text
vpc-551faa680debe083d vpc-551faa680debe083d: enableDnsSupport true, enableDnsHostnames true
vpc-app vpc-880cb1b8cb7796d86: enableDnsSupport true, enableDnsHostnames true
vpc-data vpc-08e46b21096f89def: enableDnsSupport true, enableDnsHostnames true
```

### What happened

The answer to the Predict: `vpc_id`, `srcaddr` and the answer differ; the question is the same. `app1`'s record says `vpc-app` and the private address, `db1`'s says `vpc-data` and the public one.

With one configuration logging both VPCs, `vpc_id` is the field that keeps the teams apart, and it also tells you which set of zones and rules produced the answer: two VPCs, two views of the same name. `api.cloud.corp.example` answers `10.20.1.10` in both, because that zone is associated with both VPCs.

```quiz
question: "Two VPCs log to one configuration, and both ask for the same name. Which field tells you which VPC's zones and rules produced each answer?"
choices:
  - text: "vpc_id"
    correct: true
    why: "Each record names the VPC the query came from; that VPC's associations decide the answer."
  - text: "srcids.resolver_endpoint"
    why: "That is set only when an endpoint passed the query; most queries have none."
  - text: "query_name"
    why: "The question is the same in both records."
```

## Part 3 — Follow the billing team's query

**Why.** Now the report. Apply the billing team's change exactly as they wrote it, reproduce their failure, and let the record say where the query went.

**How.** The billing team's file makes a private hosted zone `billing.corp.example`, associated with `vpc-app` by its `vpc` block, and an `A` record for `api.billing.corp.example`, `10.20.1.10`, with a TTL of 300 seconds. It is the same shape as `cloud.corp.example` in `cloud-dns-resolve-vpc-resolver`.

```show
title: "The billing team's query, live"
text: "Live: the DNS query and answer between app1 and vpc-app's resolver on rsa's link to vra, after Task 3. Run the test \"app1 asks for the billing team's API name\" from the Tests panel; the dot carries the name and the response code."
live:
  link: rsa:eth1
  filter: DNS
  after: 3
```

**Predict.** The zone and the record exist. If `app1` gets NXDOMAIN, which two fields of its record will tell you whether the private zone answered, or something else did?

**Task 3.** On `ctl`, apply the billing team's file `/root/cloud/billing.tf` as written below. Ask from `app1`, then read the record of the query.

```bash on:ctl
cat > /root/cloud/billing.tf <<'TF'
# The billing team's private zone, associated with vpc-app, and the name its application calls
resource "aws_route53_zone" "billing" {
  name = "billing.corp.example"
  vpc {
    vpc_id = aws_vpc.app.id
  }
}

resource "aws_route53_record" "billing_api" {
  zone_id = aws_route53_zone.billing.zone_id
  name    = "api.billing.corp.example"
  type    = "A"
  ttl     = 300
  records = ["10.20.1.10"]
}
TF
cd /root/cloud && tofu apply
```

```bash on:app1
dig api.billing.corp.example A
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 26340
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
;; QUESTION SECTION:
;api.billing.corp.example.	IN	A
;; SERVER: 10.20.0.2#53(10.20.0.2) (UDP)
```

```bash on:ctl
query-logs resolver-queries | jq 'select(.query_name == "api.billing.corp.example.")'
```

```text
{
  "version": "1.100000",
  "account_id": "123456789012",
  "region": "us-east-1",
  "vpc_id": "vpc-880cb1b8cb7796d86",
  "query_timestamp": "2026-12-26T02:57:21Z",
  "query_name": "api.billing.corp.example.",
  "query_type": "A",
  "query_class": "IN",
  "rcode": "NXDOMAIN",
  "answers": [],
  "srcaddr": "10.20.1.10",
  "srcport": "51697",
  "transport": "UDP",
  "srcids": {
    "resolver_endpoint": "rslvr-out-42a60263dcb2fe285"
  }
}
```

(Trimmed to the last record.) The record's `rcode` is `NXDOMAIN`, and `srcids.resolver_endpoint` names `out-app`. Check the IDs against `cloud-show dns`:

```bash on:ctl
cloud-show dns
```

```text
zone cloud.corp.example. AZ69EHY6AUQ0V66NJGAO3X private, associated with vpc-app, vpc-data
  api.cloud.corp.example. A 10.20.1.10
zone example.com. 1T1GR7QUO194FAWAP5DSWO private, associated with vpc-app
  portal.example.com. A 10.20.1.10
  www.example.com. A 203.0.113.81
zone billing.corp.example. LVFKWGG8THTRDLPF9IBCKK private, associated with vpc-app
  api.billing.corp.example. A 10.20.1.10
endpoint in-app rslvr-in-d0795107bd4e62d04 inbound in vpc-app: 10.20.2.10, 10.20.3.10
endpoint out-app rslvr-out-42a60263dcb2fe285 outbound in vpc-app: 10.20.2.20, 10.20.3.20
rule cloud system cloud.corp.example., associated with vpc-app
rule corp forward corp.example. -> 192.168.20.53, associated with vpc-app
vpc endpoint vpce-d803f94612c2bf785 interface com.amazonaws.us-east-1.monitoring in vpc-app, private DNS true
vpc endpoint vpce-362ec94b95e50636f gateway com.amazonaws.us-east-1.s3 in vpc-app, private DNS false
```

The zone is private and associated with `vpc-app`, as the team said. And the query went to the data center anyway. `dcdns`'s own log closes the trail:

```bash on:dcdns
grep billing /var/log/unbound.log | tail -n 2
```

```text
[1798253235] unbound[56:0] info: 10.20.2.20 api.billing.corp.example. A IN
[1798253639] unbound[56:0] info: 10.20.3.20 api.billing.corp.example. A IN
```

### What happened

The answer to the Predict: `rcode` and `srcids.resolver_endpoint`. A private zone's answer would have no endpoint; this one passed through `out-app`, and `dcdns` confirms it received the query from one of `out-app`'s addresses. The data center has no `billing.corp.example`, so it said NXDOMAIN, and the resolver passed that on.

Why: the forwarding rule `corp` covers `corp.example` and every name under it, and in Route 53 a Resolver rule takes precedence over a private hosted zone (Route 53, *Considerations when working with a private hosted zone*).

The billing team's zone is correct; it is simply never asked. Nothing in the zone's own settings shows this: the evidence is in the query log, which shows the query left the VPC, and in the rules, which show why.

It is the same trap `cloud.corp.example` fell into in `cloud-dns-resolve-outbound-forwarding`, Part 4.

```show
title: "What happened: app1's query went to the data center"
text: "Step through Task 3's query the way the query log and dcdns's log recorded it."
tables:
  "resolver-queries: api.billing.corp.example.":
    columns: [field, value]
    rows: []
simulate:
  - caption: "app1 asks vpc-app's resolver, 10.20.0.2 on rsa, for the A record of api.billing.corp.example."
    send: [{path: [app1, vra, rsa], label: "A api.billing…?"}]
  - caption: "The private zone billing.corp.example is not asked. The resolver sends the query on from out-app's addresses, through vra, the transit gateway hub and the VPN, to dcdns."
    send: [{path: [rsa, vra, hub, inet, onprem1, dcdns], label: "via out-app", color: "#c92a2a"}]
    ports: {rsa:eth1: {text: out-app, tone: warn}}
  - caption: "dcdns logs a query from 10.20.2.20, one of out-app's addresses. Its zone corp.example has no billing.corp.example, so it answers NXDOMAIN."
    send: [{path: [dcdns, onprem1, inet, hub, vra, rsa], label: NXDOMAIN, color: "#c92a2a"}]
  - caption: "The resolver passes NXDOMAIN on to app1 and writes the record: the rcode, and the endpoint the query passed through."
    send: [{path: [rsa, vra, app1], label: NXDOMAIN, color: "#c92a2a"}]
    tables: {"resolver-queries: api.billing.corp.example.": {set: [[srcaddr, 10.20.1.10], [rcode, NXDOMAIN], [answers, "[]"], [resolver_endpoint, "rslvr-out-42a6… (out-app)"]]}}
```

```quiz
question: "A record shows rcode NXDOMAIN for a name in a private zone associated with the VPC, and srcids.resolver_endpoint names an outbound endpoint. What does that prove?"
choices:
  - text: "A forwarding rule won for the name, so the query left the VPC and the private zone was never asked"
    correct: true
    why: "An endpoint in srcids means the query passed through it; a rule takes precedence over a private zone."
  - text: "The private zone isn't associated with the VPC"
    why: "cloud-show dns shows it is; and an unassociated zone would give the public answer, not an outbound endpoint."
  - text: "The outbound endpoint's security group dropped the answer"
    why: "A dropped answer would give SERVFAIL after a timeout, not an NXDOMAIN from the data center."
```

## Part 4 — Fix it, and prove the fix

**Why.** The cure is the one you used for `cloud.corp.example`: a system rule for `billing.corp.example`, so the VPC resolver keeps that subdomain at home. A fix is finished when the evidence says so, not when `tofu apply` does.

**How.** An `aws_route53_resolver_rule` with `rule_type = "SYSTEM"`, `domain_name = "billing.corp.example"` and a `name`, no endpoint and no target, plus its `aws_route53_resolver_rule_association` with `vpc-app` (Route 53, *Using rules to control which queries are forwarded to your network*). For `api.billing.corp.example` both rules match now, and the more specific one, `billing.corp.example`, wins.

```show
title: "Before and after the system rule, in the records"
text: "Simulated: app1 asks for api.billing.corp.example before and after Task 4; the log group gets a record each time."
simplifies: "The resolver, its rules and the private zone are one box; the data center is drawn as dcdns alone."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1"}
    res: {at: [340, 160], kind: server, label: "resolver"}
    dcdns: {at: [640, 60], kind: server, label: "dcdns"}
    logs: {at: [640, 270], kind: server, label: "resolver-queries"}
  links: [app1-res, {res-dcdns: "out-app"}, res-logs]
tables:
  "resolver-queries":
    columns: [query_name, rcode, resolver_endpoint]
    rows:
      - ["api.billing.corp.example.", "NXDOMAIN", "out-app"]
simulate:
  - caption: "Before Task 4: corp.example is the only rule that matches, so the query goes out through out-app; dcdns has no such name."
    send: [{path: [app1, res, dcdns], label: "A api.billing...?"}, {path: [dcdns, res, app1], label: NXDOMAIN, color: "#c92a2a", at: 1.6}]
  - caption: "Task 4 adds the system rule billing.corp.example. It is more specific, so it wins: resolve here, in the private zone."
  - caption: "The resolver starts again with the new rule, its cache empty. The private zone answers, and the record has no endpoint."
    send: [{path: [app1, res], label: "A api.billing...?"}, {path: [res, app1], label: "10.20.1.10", at: 1.2}, {path: [res, logs], label: "record", at: 2.0}]
    tables: {"resolver-queries": {set: [["api.billing.corp.example.", "NXDOMAIN", "out-app"], ["api.billing.corp.example.", "NOERROR", "-"]]}}
```

**Predict.** After Task 4, `app1` asks again. Will there be a new record, even though the NXDOMAIN answer had a TTL? What will its `srcids` hold?

**Task 4.** On `ctl`, add to `/root/cloud/billing.tf` a system rule `billing` for `billing.corp.example` and its association with `vpc-app`. Apply, ask from `app1`, and find the new record.

```bash on:ctl
cat >> /root/cloud/billing.tf <<'TF'

# billing.corp.example is the cloud's own: resolve it here, don't forward it with corp.example
resource "aws_route53_resolver_rule" "billing" {
  name        = "billing"
  domain_name = "billing.corp.example"
  rule_type   = "SYSTEM"
}

resource "aws_route53_resolver_rule_association" "billing_app" {
  resolver_rule_id = aws_route53_resolver_rule.billing.id
  vpc_id           = aws_vpc.app.id
}
TF
cd /root/cloud && tofu apply
```

```bash on:app1
dig +short api.billing.corp.example A
```

```text
10.20.1.10
```

```bash on:ctl
query-logs resolver-queries | jq -c 'select(.query_name == "api.billing.corp.example.") | {rcode, answers, srcids}'
```

```text
{"rcode":"NXDOMAIN","answers":[],"srcids":{"resolver_endpoint":"rslvr-out-42a60263dcb2fe285"}}
{"rcode":"NOERROR","answers":[{"Rdata":"10.20.1.10","Type":"A","Class":"IN"}],"srcids":{}}
```

(Trimmed to the last two.)

### What happened

The answer to the Predict: yes, a new record, `NOERROR` with `10.20.1.10`, and `srcids` empty: no endpoint, the VPC resolver answered from the private zone. A new rule changes the resolver, which starts again with an empty cache, so the old NXDOMAIN wasn't served from the cache.

In the lab `cloudsync` restarts the resolver; in AWS the effect of a rule change on cached answers isn't covered by this lab's sources, so expect old answers until their TTL runs out.

The two records, one after the other, are the evidence trail for the ticket: the failure, the cause (the query left through `out-app`), and the fix.

```quiz
question: "You will close the ticket with evidence. Which pair of records makes the case?"
choices:
  - text: "The NXDOMAIN record with out-app in srcids, then the NOERROR record with 10.20.1.10 and no endpoint, after the rule"
    correct: true
    why: "The first shows where the query went and why it failed, the second that the same question now gets the private zone's answer."
  - text: "The NOERROR record alone"
    why: "It shows the fix works, not what was wrong; the ticket needs the cause too."
  - text: "Any record from db1 in vpc-data"
    why: "vpc-data has no billing zone and no corp rule; its records say nothing about vpc-app."
```

## Three clouds compared

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| What turns DNS query logs on | a Resolver query logging configuration, associated with VPCs or a Route 53 Profile | a DNS resolver policy linked to virtual networks (VNets) | a DNS server policy with logging enabled (`gcloud dns policies create` or `update` with `--enable-logging`) on the VPC network | `vpc-queries`, associated with `vpc-app` and `vpc-data` |
| Where the logs go | CloudWatch Logs, S3 or Firehose, in the configuration's Region | a storage account, a Log Analytics workspace or Event Hubs | Cloud Logging | the log group `resolver-queries` in moto; `/var/log/route53resolver` on the resolver node |
| Scope | one configuration for many VPCs in its Region | one policy for many VNets in its region; one policy per VNet | per VPC network | per VPC |
| What is logged | queries from the VPCs, from inbound endpoints, out through outbound endpoints, and DNS Firewall actions | public and private DNS traffic in the VNet | queries Cloud DNS resolves for the network, from VMs, containers, peering zones and inbound forwarding, with a `source_type` per entry | queries answered over UDP by the resolver and its inbound endpoint |
| Cached answers | not logged: unique queries only | not covered in this lab's sources | not logged by default; at least one earlier response is logged | not logged within the first answer's TTL, per address and name |
| Who asked | `srcaddr`, `srcids.instance`, `srcids.resolver_endpoint` | not covered in this lab's sources | `sourceIP`, `sourceNetwork`, and for a Compute Engine VM `vmInstanceId` and `vmInstanceName` | `srcaddr`, `srcids.resolver_endpoint` |
| Blocking names | Route 53 Resolver DNS Firewall: rules allow, alert or block, with an empty answer (NODATA, no data), NXDOMAIN or an override as the block response | DNS traffic rules in the same policy: allow, block or alert, by priority, on domain lists | not covered in this lab's sources | not modeled |

## The real cloud against what we built

| | AWS | This lab |
|---|---|---|
| Who writes the record | the Route 53 Resolver service | `pyite-qlogd` on the resolver node, from a copy of each answer |
| Delay | records appear within a few minutes of creating the configuration (Route 53, *Managing Resolver query logging configurations*) | a few seconds |
| Transport | UDP and TCP | UDP only; a query over TCP isn't logged |
| `srcids` | `instance`, `resolver_endpoint`, `resolver_network_interface` | `resolver_endpoint` only: the lab's VMs are network interfaces, not instances |
| The cache | the resolver's own | the resolver's TTLs, counted per address, name and type; 60 seconds for a negative answer without a start of authority (SOA) record (the lab's choice) |
| Destinations | CloudWatch Logs, S3, Firehose | CloudWatch Logs; S3 and Firehose are written on the node only |
| Log streams | not covered in this lab's sources | one stream per VPC, named by its ID |

## Summary

- Resolver query logging records what the VPC's resolver was asked, by whom, and what it answered; a flow log shows only that packets passed.
- A query logging configuration names a destination, and an association turns it on for a VPC; one configuration can serve many VPCs in its region.
- Each record names the VPC, the source address, the question, the response code, the answers and any resolver endpoint the query passed through.
- Only unique queries are logged, so a repeat answered from the cache leaves no record.
- The resolver sees who sent it the query: a forwarder in the data center appears in the record, and the machine behind it does not.
- You logged two VPCs to one log group and told them apart by the VPC field, although both asked for the same name.
- You traced the billing team's failed lookup to a forwarding rule that sent the name to the data center, so the private zone was never asked.
- You added a more specific system rule and proved the fix with the next record: an answer, and no endpoint.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Resolver query logging | the record of the DNS queries a VPC's resolver handles, and their answers | Concepts for this lab |
| Query logging configuration | a name and a destination for the records | Concepts for this lab |
| Configuration association | what tells one VPC's resolver to log to a configuration | Concepts for this lab |
| Response code | the DNS's own word for how a query ended, such as no error, NXDOMAIN or SERVFAIL | Concepts for this lab |
| NXDOMAIN | the code that says the name does not exist | Concepts for this lab |
| SERVFAIL | the code that says the server could not process the query | Concepts for this lab |
| Refused | the code that says the server won't answer, for policy reasons | Concepts for this lab |
| Unique query | a query the resolver did not answer from its cache; only these are logged | Concepts for this lab |
| System rule | a rule that keeps a subdomain of a forwarded domain with the VPC resolver | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-dns-resolve-query-logging
```

## Security lens

- **Turn it on before you need it.** A query log is evidence only for what happened after you associated the VPC. Make it part of every VPC's baseline, as Task 2 did for `vpc-data`, so the next incident starts with records, not with "we can't tell".
- **Query logs are sensitive.** They name every system your VMs talk to and every lookup they make, including mistakes. Keep the log group's access as narrow as the data in it, and set a retention period on purpose instead of keeping them forever.
- **Know where the trail breaks.** A forwarder hides its clients: Part 1's record names `dcdns`, not `lan1`. Keep `dcdns`'s own query log too, with synchronized clocks, so you can join the two halves of a trail by name and time.
- **Watch for names that should never leave.** A record for a private name with an outbound endpoint in `srcids` means that name is going somewhere you didn't intend. A regular search of the log for your own zones' names, with `srcids.resolver_endpoint` set, finds the next billing ticket before the users do.
- **Logs tell, firewalls stop.** Route 53 Resolver DNS Firewall can block names you never want resolved and logs each block in the same records (Route 53, *Rule actions in DNS Firewall*). This lab doesn't model it; the records are the evidence a DNS Firewall rule would act on.

## Further consideration

1. A query log that misses repeats from the cache is no count of lookups. How would you find out how often `app1` asks for a name, and does it matter for an investigation?
2. Kestrel has thirty VPCs in two Regions. How many query logging configurations do you need at least, and where would you create them so every team's VPCs log to one place? Consider Route 53 Profiles and sharing a configuration with other accounts.
3. A DNS Firewall rule with the action Alert lets the query through and logs it (Route 53, *Rule actions in DNS Firewall*). Why might you run a new block list as Alert for a week before switching it to Block, and what in the records would you look at?
4. `dcdns` logs queries too. Write the two `jq` and `grep` lines that would show, for one name, the cloud's record and the data center's line side by side by time.

## Reference

- [Route 53 Developer Guide, *Resolver query logging*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs.html): which queries are logged (VPCs, inbound and outbound endpoints, DNS Firewall), unique queries only and the cache example, the three destinations (Introduction, Concepts, Part 1, comparison)
- [Route 53 Developer Guide, *Values that appear in VPC Resolver query logs*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs-format.html): every field, `srcids` with `instance`, `resolver_endpoint` and `resolver_network_interface` (Concepts, Parts 1 to 4, the model table)
- [Route 53 Developer Guide, *Route 53 VPC Resolver query log example*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs-example-json.html): a record as AWS writes it, version `1.100000` (Concepts)
- [Route 53 Developer Guide, *Managing Resolver query logging configurations*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logging-configurations-managing.html): VPCs and destination in the configuration's Region, Route 53 Profiles, records within a few minutes (Concepts, the model table, Further consideration)
- [Route 53 Developer Guide, *AWS resources that you can send VPC Resolver query logs to*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs-choosing-target-resource.html): CloudWatch Logs, S3 and Firehose (Concepts, comparison)
- [Route 53 Developer Guide, *Considerations when working with a private hosted zone*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-considerations.html): a Resolver rule takes precedence over a private hosted zone (Part 3)
- [Route 53 Developer Guide, *Using rules to control which queries are forwarded to your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-vpc-to-network-using-rules.html): system rules for a subdomain of a forwarded domain (Part 4)
- [Route 53 Developer Guide, *Rule actions in DNS Firewall*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-dns-firewall-rule-actions.html): Allow, Alert and Block, and the NODATA, NXDOMAIN and OVERRIDE responses (comparison, Security lens, Further consideration)
- Terraform AWS provider: [*aws_route53_resolver_query_log_config*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_resolver_query_log_config.html.markdown) (`name`, `destination_arn`); [*aws_route53_resolver_query_log_config_association*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_resolver_query_log_config_association.html.markdown) (`resolver_query_log_config_id`, `resource_id`); [*aws_cloudwatch_log_group*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/cloudwatch_log_group.html.markdown) (`name`, the `arn` attribute) (Concepts, Tasks)
- [Microsoft Learn, *Overview of DNS resolver policy*](https://learn.microsoft.com/en-us/azure/dns/dns-security-policy): filtering and logging at the VNet level, the log destinations, virtual network links (one policy per VNet, same region), DNS traffic rules and their actions (comparison)
- [Cloud DNS, *Use logging and monitoring*](https://docs.cloud.google.com/dns/docs/monitoring): DNS server policies with `--enable-logging`, Cloud Logging, the `source_type` values, the log fields, cached responses (comparison)
- [Unbound, *unbound-control(8)*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html): `flush_zone` (Part 1)
- [RFC 1035, *Domain Names – Implementation and Specification*, P. Mockapetris, November 1987](https://www.rfc-editor.org/rfc/rfc1035.html): §4.1.1 the response codes Name Error, Server failure and Refused (Introduction, Concepts)
- [Martin Beeby, *Log your VPC DNS queries with Route 53 Resolver Query Logs*, AWS News Blog, August 27, 2020](https://aws.amazon.com/blogs/aws/log-your-vpc-dns-queries-with-route-53-resolver-query-logs/): the launch, why customers wanted query logs, which destination suits which use (Introduction, Concepts)
- [jq 1.7 Manual](https://jqlang.org/manual/v1.7/): `select`, `-r`, `-c`, `@tsv`, `//`, `map` and `join` (Parts 1 to 4)
