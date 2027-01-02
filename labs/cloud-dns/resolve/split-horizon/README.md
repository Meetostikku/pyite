# Split horizon: one name, two answers

## Introduction

**What it is and the problem it solves.** Split horizon gives one Domain Name System (DNS) name two
answers, chosen by who is asking: a private answer inside your own networks, a public one for the
Internet. It solves a naming problem. A name gets written into code, links and emails, and the company
wants its own machines to reach an internal copy of the service under that same name, without publishing
the internal address.

**Where it came from.** The idea is older than the cloud, and was never standardized. The Internet Engineering Task Force's DNS terminology,
Request for Comments (RFC) 9499, says the terms "split DNS" and
"split-horizon DNS" "have long been used in the DNS community without formal definition". It describes
servers that give "partly or completely different answers" depending on the source of the query, and notes
that views, a server feature that can do it, are "often used to provide more names or different addresses
to queries from "inside" a protected network than to those "outside" that network", yet "are not a
standardized part of the DNS" ([RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6)).

What it
buys is one name everyone can use. What it costs is that nothing in the protocol says what the inside view
does with a name it lacks; each provider decides, which is the trap Part 2 walks into.

Who wrote RFC 9499, and RFC 2308, the rules for the negative answers this lab runs into, is in the Introduction
of `cloud-dns-primer`. How the cloud's resolver and its private zones
came about is told in `cloud-dns-primer`; here they meet this older idea. In the cloud the inside is a
Virtual Private Cloud (VPC), and the inside copy is a private zone.

**Where it's used today.** All three big providers support it: Amazon Web Services (AWS) calls it
split-view DNS (Route 53, *Considerations when working with a private hosted zone*), and Azure Private
DNS and Google Cloud DNS document split horizon with a private and a public zone of the same name
(Microsoft Learn, *What is Azure Private DNS?*; Cloud DNS, *DNS zones overview*).

**Where this lab fits.** This is the second lab of the `resolve` series in the `cloud-dns` module. It
starts where `cloud-dns-resolve-vpc-resolver` ended, with a private zone in both VPCs, and gives a private
zone the name of a public one. The next lab, `cloud-dns-resolve-outbound-forwarding`, sends names from the
cloud to the data center.

## Before you start

- `cloud-dns-resolve-vpc-resolver`: the resolver of a VPC, a private hosted zone and its association with a VPC, and records in OpenTofu. This lab starts where it ended. The private hosted zone `cloud.corp.example` answers in both VPCs, `vpc-app` and `vpc-data`, and `vpc-data` has its DNS hostnames turned on.
- `cloud-dns-primer`, Part 2: private zones and split horizon, which this lab builds and breaks.
- The basic DNS lab: record types, time to live and caching.

## Scenario

Kestrel Water runs a customer portal at `portal.example.com`. On the Internet the name points at the public web site, `203.0.113.80`. Kestrel's own billing servers in the cloud should use the internal copy of the portal on `app1` (`10.20.1.10`) instead, so that their traffic never leaves the cloud. Both must keep the same name: the billing code has `portal.example.com` written into it, and so do the links in Kestrel's emails.

You give `vpc-app` a private hosted zone named `example.com`, the same name as the public zone, holding the internal address. Then you find out what happens to the names in the public zone that you didn't copy, starting with `www.example.com`.

Three machines ask for the same name in this lab, each through its own DNS server. The billing virtual machine (VM) asks the resolver of its VPC, the analytics VM asks the resolver of the other VPC, and the data center's server asks the data center's DNS server. All three DNS servers pass public names on to one stand-in for the Internet's DNS, which holds the public zone. The private zone you add sits only in the billing VPC's resolver. The table gives every node.

| Node | Role here | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` (provider control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them | `10.250.0.5` |
| `rsa` | `vpc-app`'s resolver, the Route 53 VPC Resolver as the VPC sees it | `10.20.0.2` and `169.254.169.253`; `10.250.0.31` toward `pubdns` |
| `rsb` | `vpc-data`'s resolver | `10.30.0.2` and `169.254.169.253`; `10.250.0.32` toward `pubdns` |
| `vra`, `vrb` | the VPC routers of `vpc-app` (`10.20.0.0/16`) and `vpc-data` (`10.30.0.0/16`) | |
| `app1` | a VM in `vpc-app`, subnet `app`; serves "hello from app1" on port 80 | `10.20.1.10`, resolver `10.20.0.2` |
| `db1` | a VM in `vpc-data`, subnet `data` | `10.30.1.10`, resolver `10.30.0.2` |
| `pubdns` | the lab's stand-in for the Internet's DNS: the public zone `example.com` | `10.250.0.53` (for the cloud's resolvers), `203.0.113.53` (on the Internet) |
| `hub`, `inet` | the transit gateway (autonomous system (AS) 64512, with the Virtual Private Network (VPN) to the data center) and the Internet | |
| `onprem1` | the data center's router, AS 65010 | `198.51.100.10`; local area network (LAN) `192.168.10.1`, DNS subnet `192.168.20.1` |
| `dcdns` | the data center's DNS server: `corp.example`, and every other name from `pubdns` | `192.168.20.53` |
| `lan1` | a server in the data center, asking `dcdns` | `192.168.10.10` |
| `svc`, `ctrl` | the service of the last lab (idle here); the provider control network bridge | |

The public zone on `pubdns`, `example.com`, has `portal` at `203.0.113.80` and `www` at `203.0.113.81`. Those addresses are names only: no web server answers on them in the lab.

## Concepts for this lab

**Split horizon, the plain idea.** One name, two answers, chosen by who is asking.

A company switchboard works like this: an outside caller asking for "billing" gets the public help line, while a colleague dialing "billing" from a desk phone is put straight through to the team's room. The name is the same; the directory used depends on where the call comes from.

In DNS the "where" is the network the query comes from, and the two directories are two zones with the same name.

AWS calls it split-view DNS, also known as split-horizon DNS (Route 53, *Considerations when working with a private hosted zone*).

**The recipe in AWS.** AWS lists three steps: create a public and a private hosted zone with the same name, associate one or more VPCs with the private zone, and create records in each. Records in the public zone decide where Internet users go; records in the private zone decide where your VPCs go.

The public side doesn't have to be Route 53: split-view DNS still works when another DNS service hosts the public zone. That is how this lab does it, with the public zone on `pubdns`.

**A private hosted zone, in OpenTofu.** The previous lab made one, `cloud.corp.example`. An `aws_route53_zone` becomes private when it has a `vpc` block; the block's `vpc_id` names a VPC to associate, and you repeat the block for more VPCs (Terraform AWS provider, *aws_route53_zone*). A private zone must always have at least one VPC.

Each record is an `aws_route53_record`: the `zone_id` of the zone that holds it, the record's `name` and `type`, a `ttl` (time to live, in seconds) and its `records`, the values (Terraform AWS provider, *aws_route53_record*).

Both VPC attributes `enableDnsSupport` and `enableDnsHostnames` must be true, as they are on `vpc-app`.

**How the VPC resolver picks a zone.** For each query from an associated VPC, the resolver first looks for a private zone whose name matches: either the same name, or a parent of it. `www.example.com` matches a zone `example.com`. When several match, the most specific wins. When none matches, the query is resolved publicly, as a regular DNS query. When one matches, that zone decides alone:

| The matching private zone has… | The VPC gets |
|---|---|
| a record of the name and type asked | that record |
| the name, but not that type (an `A` record, asked for `AAAA`) | NODATA: "the name exists, with no data of this type" |
| no such name | NXDOMAIN ("non-existent domain"), and the resolver doesn't try public DNS |

The last row is the trap of split horizon, and Part 2 walks into it on purpose. AWS offers a way out, **public DNS fallback**, which Part 2 explains (Route 53, *Public DNS fallback for private hosted zones*).

**Caching.** A resolver keeps every answer for its TTL, so after a change it may hand out the old answer until that time runs out. The public records here have a TTL of 300 seconds, the lab's value. The lab's resolver, `rsa`, starts again with an empty cache when a zone it serves changes, so you see a change at once; with a real resolver, plan for the old answer to linger.

**Why "no such name" is cached too.** NXDOMAIN is the DNS's Name Error code, which "signifies that the
domain name referenced in the query does not exist" ([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)).
Resolvers keep these negative answers as well as positive ones. RFC 2308 sets
the rules, on the grounds that negative caching "reduces the response time for negative answers" and
the messages between resolvers and name servers ([RFC 2308, Abstract](https://www.rfc-editor.org/rfc/rfc2308.html#section-abstract)).

How long a negative answer lives comes from the zone's start of authority (SOA) record: the smaller of its
minimum field and its own TTL ([RFC 2308 §5](https://www.rfc-editor.org/rfc/rfc2308.html#section-5)).

The same RFC names NODATA, the second row of the table: "the name is valid, for the given class, but are no records
of the given type" (§1). So the NXDOMAIN of Part 2 can outlive the fix on a real resolver, for as long as
that negative TTL.

**Where the lab differs from AWS.**

| In AWS | In this lab |
|---|---|
| the public zone is a Route 53 public hosted zone, or another DNS service | another DNS service: Unbound on `pubdns`, static data, the lab's whole "Internet" |
| the resolver is spread over the provider's hosts | one node per VPC, `rsa` and `rsb`, built by `cloudsync` from what the API holds; each logs its commands in `/var/log/cloudsync.log` |
| public DNS fallback can be turned on per private zone | moto, the lab's mock of the AWS API, has no such setting, so Task 2 uses the other way out: copying the record |

## Part 1 — The private copy of a public name

**Why.** Today every VM asks its resolver for `portal.example.com`, the resolver finds no private zone for it and asks the Internet's DNS, and the billing servers get the public address. Their traffic would leave the cloud to reach a site that has an internal copy next door. You want the inside answer for the inside askers and nothing else to change.

**How.** A private zone named exactly like the public one, `example.com`, associated with `vpc-app` only. `vpc-app`'s resolver now has a matching private zone for every name under `example.com`, so it answers them from there.

`vpc-data` isn't associated: its resolver still finds no matching private zone and asks public DNS. The data center's machines ask `dcdns`, which asks `pubdns` for every name outside `corp.example`: no cloud zone reaches them.

First look at the answers before the change, from three places:

```bash on:app1
dig +short portal.example.com
```

```bash on:db1
dig +short portal.example.com
```

```bash on:lan1
dig +short portal.example.com
```

All three print `203.0.113.80`. `+short` prints only the answer's values.

```show
title: "One name, three askers"
text: "Simulated: portal.example.com asked from vpc-app, vpc-data and the data center, before and after the private zone example.com is associated with vpc-app."
simplifies: "Each VPC's resolver is one box (rsa, rsb); the VPC routers, the transit gateway and the VPN are left out. dcdns asks pubdns across the Internet, drawn as one link."
stage:
  nodes:
    app1: {at: [60, 40], kind: host, label: "app1 10.20.1.10"}
    db1: {at: [60, 180], kind: host, label: "db1 10.30.1.10"}
    lan1: {at: [60, 320], kind: host, label: "lan1 192.168.10.10"}
    rsa: {at: [340, 40], kind: server, label: "rsa: vpc-app resolver"}
    rsb: {at: [340, 180], kind: server, label: "rsb: vpc-data resolver"}
    dcdns: {at: [340, 320], kind: server, label: "dcdns 192.168.20.53"}
    pub: {at: [700, 180], kind: cloud, label: "pubdns (public zone)"}
  links: [app1-rsa, db1-rsb, lan1-dcdns, rsa-pub, rsb-pub, dcdns-pub]
tables:
  "A portal.example.com":
    columns: [asker, answer, from]
    rows: []
simulate:
  - caption: "Before the change: app1 asks rsa. No private zone associated with vpc-app matches example.com, so rsa resolves the name publicly and gets the public site."
    send: [{path: [app1, rsa, pub], label: "A portal?"}, {path: [pub, rsa, app1], label: "203.0.113.80", color: "#1c7ed6", at: 1.6}]
    tables: {"A portal.example.com": {set: [["app1, before", "203.0.113.80", "public zone"]]}}
  - caption: "You create the private zone example.com with portal at 10.20.1.10 and associate it with vpc-app. Now rsa has a matching private zone and answers from it, without asking pubdns."
    send: [{from: app1, to: rsa, label: "A portal?"}, {from: rsa, to: app1, label: "10.20.1.10", color: "#2b8a3e", at: 0.9}]
    tables: {"A portal.example.com": {set: [["app1, after", "10.20.1.10", "private zone"]]}}
  - caption: "db1 asks rsb. vpc-data isn't associated with the new zone, so nothing changed for it: the public answer."
    send: [{path: [db1, rsb, pub], label: "A portal?"}, {path: [pub, rsb, db1], label: "203.0.113.80", color: "#1c7ed6", at: 1.6}]
    tables: {"A portal.example.com": {set: [["db1", "203.0.113.80", "public zone"]]}}
  - caption: "lan1 asks dcdns, which asks the Internet's DNS. A private zone never leaves the cloud, so the data center still gets the public site."
    send: [{path: [lan1, dcdns, pub], label: "A portal?"}, {path: [pub, dcdns, lan1], label: "203.0.113.80", color: "#1c7ed6", at: 1.6}]
    tables: {"A portal.example.com": {set: [["lan1", "203.0.113.80", "public zone"]]}}
```

**Predict.** After Task 1, which of `app1`, `db1` and `lan1` gets `10.20.1.10`, and which still gets `203.0.113.80`? And what does `app1` get for `www.example.com`, which you won't put in the private zone?

**Task 1.** On `ctl`, add a private hosted zone `example.com` associated with `vpc-app`, and in it an `A` record `portal.example.com` → `10.20.1.10` with a TTL of 300 seconds. Then apply.

```bash on:ctl
cat > /root/cloud/split.tf <<'TF'
# Split horizon: the same name as Kestrel Water's public zone, but only vpc-app sees it
resource "aws_route53_zone" "example" {
  name = "example.com"
  vpc {
    vpc_id = aws_vpc.app.id
  }
}

resource "aws_route53_record" "portal" {
  zone_id = aws_route53_zone.example.zone_id
  name    = "portal.example.com"
  type    = "A"
  ttl     = 300
  records = ["10.20.1.10"]
}
TF
cd /root/cloud && tofu apply
```

The new file `split.tf` sits beside the `dns.tf` of the last lab, and OpenTofu reads every `.tf` file in the folder, so the zone `cloud.corp.example` stays as it is.

`tofu apply` compares your files with what the API holds, prints a plan (`Plan: 2 to add, 0 to change, 0 to destroy.`) and waits: type `yes`. The `vpc` block is what makes the zone private; without it, OpenTofu would ask for a public hosted zone.

`aws_route53_zone.example.zone_id` is the new zone's identifier, which OpenTofu fills in once the API has created the zone, so the record lands in this zone and not in a public one of the same name.

Read what the API holds, then ask from the three places again:

```bash on:ctl
cloud-show dns
```

```text
zone cloud.corp.example. VBGZGN4X59K884FL7D42BO private, associated with vpc-app, vpc-data
  api.cloud.corp.example. A 10.20.1.10
zone example.com. T2CIG72EBK8ET4KGAPPFZ3 private, associated with vpc-app
  portal.example.com. A 10.20.1.10
```

Your zone identifiers differ: moto makes new ones each time. `cloud-show` hides each zone's SOA (start of authority) and NS (name server) records, which every zone gets when it is made.

```bash on:app1
dig +short portal.example.com
curl -s http://portal.example.com/
dig www.example.com
```

```text
10.20.1.10
hello from app1
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 10926
```

The `dig` output is trimmed to its header line. `db1` and `lan1` still print `203.0.113.80` for `portal.example.com`, and both get `203.0.113.81` for `www.example.com`. On `rsa`, the zone's arrival is in the log:

```bash on:rsa
tail -n 8 /var/log/cloudsync.log
```

Each line names the API object it comes from, here the new hosted zone.

### What happened

The answer to the Predict: only `app1` gets the private address, because only `vpc-app` is associated with the zone. `db1`'s resolver has no matching private zone, so it resolves publicly; `lan1` never asks a cloud resolver at all. `curl` connected to `app1` itself: the billing servers now reach the internal portal by its public name, and no packet leaves the VPC.

The `www` part of the Predict is the surprise. `app1` got NXDOMAIN although `www.example.com` exists on the Internet. The private zone `example.com` matches every name under `example.com`, so the resolver looks only there, finds no `www`, and stops. That is the rule from the Concepts table working as designed, and Part 2 deals with it.

```quiz
question: "Kestrel associates the private zone example.com with vpc-data too. What does lan1 in the data center get for portal.example.com?"
choices:
  - text: "203.0.113.80, the public answer: lan1 asks dcdns, which asks public DNS"
    correct: true
    why: "A private zone answers only queries from associated VPCs (and, in later labs, queries that come in through an inbound endpoint). dcdns asks pubdns for names outside corp.example."
  - text: "10.20.1.10, because both VPCs now share the zone"
    why: "Associating more VPCs changes their answers, not the data center's: no data center query reaches a cloud resolver yet."
  - text: "NXDOMAIN, because two zones with the same name conflict"
    why: "Split view is built on two zones with the same name; the asker's network picks which one answers."
```

```quiz
question: "Why does the record need zone_id = aws_route53_zone.example.zone_id?"
choices:
  - text: "It puts the record into this private zone; without the right zone, the record could land in another zone of the same name"
    correct: true
    why: "With split view there are two zones named example.com. A record belongs to one zone, chosen by its identifier, never by its name."
  - text: "It makes the record private"
    why: "Records have no visibility of their own; the zone they belong to is private or public."
  - text: "It associates the record with vpc-app"
    why: "VPCs are associated with zones, in the zone's vpc block; records follow their zone."
```

## Part 2 — The name the private zone forgot

**Why.** The billing servers also fetch help pages from `www.example.com`, and since Task 1 they fail. Nobody touched `www`: you added a zone, and a name you never thought about disappeared inside the VPC. This is the most common split-horizon mistake, and the reason it is worth seeing once in a lab.

**How.** Inside `vpc-app` the private zone is now authoritative for the whole of `example.com`. AWS spells out the result: if the queried name doesn't exist in the matching private zone, the resolver returns NXDOMAIN and doesn't retry against public DNS (Route 53, *Considerations when working with a private hosted zone*).

A name exists or it doesn't; the resolver doesn't ask a second zone, not even a less specific private zone such as a parent.

There are two ways out (Route 53, *Public DNS fallback for private hosted zones*):

| Way out | What you do | What it costs |
|---|---|---|
| copy the record | add every public name the VPC needs to the private zone, with the public value | two copies to keep in step: if the public `www` moves, the private copy still points at the old address |
| public DNS fallback | turn it on for the private zone; a missing name is retried against public DNS and gets the public answer | available only for private zones in the `ADVANCED` tier; it is off by default |

Public DNS fallback has limits of its own. It never applies to the zone's apex, `example.com` itself, which always exists (every zone has its SOA and NS records): any apex record your VMs need, such as the web site's address or mail records, must be in the private zone too.

It doesn't apply to names matched by a wildcard record, or when a Resolver forwarding rule covers the same name.

And a change to the setting doesn't touch answers already cached: a name that returned NXDOMAIN just before you turn fallback on can keep returning it for up to 15 minutes with the default SOA record.

moto has no fallback setting, so this lab takes the first way. It is also the way AWS calls "the usual workaround".

```show
title: "rsa's questions to the Internet's DNS, live"
text: "Live. On app1, run dig www.example.com, then dig portal.example.com. A dot on rsa's eth2 means rsa asked pubdns. Before Task 2, neither name sends one: the private zone example.com answers both, NXDOMAIN for www. (Lab tests skip this card: it shows traffic that should not happen.)"
live:
  link: rsa:eth2
  filter: udp port 53 and host 10.250.0.53
  label: DNS to pubdns
  color: "#1c7ed6"
  test: false
```

```show
title: "NXDOMAIN, and the copy that fixes it"
text: "Simulated: app1 asks for www.example.com while the private zone example.com holds only portal, then after www is copied into it."
simplifies: "One resolver box for vpc-app; the private zone's records are a table, the public zone one cloud. The fallback step is drawn, not run: moto doesn't offer it."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1 10.20.1.10"}
    rsa: {at: [360, 160], kind: server, label: "rsa: vpc-app resolver"}
    pz: {at: [360, 340], kind: server, label: "private zone example.com"}
    pub: {at: [700, 160], kind: cloud, label: "pubdns (public zone)"}
  links: [app1-rsa, rsa-pz, rsa-pub]
tables:
  "private zone example.com":
    columns: [name, type, value]
    rows:
      - [portal.example.com, A, 10.20.1.10]
simulate:
  - caption: "app1 asks for www.example.com. The private zone example.com is associated with vpc-app and matches, so rsa looks only there."
    send: [{from: app1, to: rsa, label: "A www?"}, {from: rsa, to: pz, label: lookup, at: 0.8}]
  - caption: "The zone has no www, so app1 gets NXDOMAIN. rsa doesn't ask pubdns, although the public zone has the name."
    send: [{path: [pz, rsa, app1], label: NXDOMAIN, color: "#c92a2a"}]
  - caption: "With public DNS fallback on (an AWS setting the lab's API lacks), rsa would retry the missing name against public DNS instead and return 203.0.113.81."
    send: [{path: [rsa, pub, rsa], label: "retry, public", color: "#868e96"}]
  - caption: "Task 2 copies the record instead: www.example.com, A, 203.0.113.81, in the private zone."
    tables: {"private zone example.com": {set: [["www.example.com", A, 203.0.113.81]]}}
  - caption: "Now the private zone has the name, and app1 gets the public site's address from it. pubdns isn't asked: the answer is a copy, which someone must keep in step."
    send: [{from: app1, to: rsa, label: "A www?"}, {from: rsa, to: pz, label: lookup, at: 0.8}, {path: [pz, rsa, app1], label: "203.0.113.81", color: "#2b8a3e", at: 1.6}]
```

**Predict.** After Task 2, `app1` asks for `mail.example.com`, a name in neither zone. What does it get, and who answered?

**Task 2.** On `ctl`, add `www.example.com` to the private zone `example.com`, as an `A` record with the public address `203.0.113.81` and a TTL of 300 seconds. Apply.

```bash on:ctl
cat > /root/cloud/split-www.tf <<'TF'
resource "aws_route53_record" "www" {
  zone_id = aws_route53_zone.example.zone_id
  name    = "www.example.com"
  type    = "A"
  ttl     = 300
  records = ["203.0.113.81"]
}
TF
cd /root/cloud && tofu apply
```

The plan adds one resource; type `yes`. Then check from `app1`:

```bash on:app1
dig +short www.example.com
dig +short portal.example.com
dig mail.example.com
```

```text
203.0.113.81
10.20.1.10
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 31508
```

`cloud-show dns` on `ctl` now lists two records under `zone example.com.`.

### What happened

`www` works inside again, but for a different reason than outside: `lan1` and `db1` get `203.0.113.81` from the public zone on `pubdns`, `app1` gets the same value from the private copy.

The answer to the Predict: `mail.example.com` is NXDOMAIN, and the private zone answered it, not the Internet's DNS. It would be NXDOMAIN outside too, since the public zone doesn't have it either, but inside, the private zone decides alone for every name under `example.com`, existing or not.

That is the price of copying records: the private zone must list every public name a VPC will ever ask for, and keep each value in step with the public one.

Public DNS fallback removes that work for missing names, while names you deliberately override, such as `portal`, keep their private answer. Either way, the fix is in the zone, not in the VMs: nothing on `app1` changed in this lab.

```quiz
question: "Kestrel moves its public web site: www.example.com becomes 203.0.113.90 in the public zone only. What does app1 get?"
choices:
  - text: "203.0.113.81, the old address, from the private copy"
    correct: true
    why: "The private zone has www and answers it alone inside vpc-app; nothing tells it the public record changed. This is the cost of copying records."
  - text: "203.0.113.90, because the resolver checks the public zone for changes"
    why: "The resolver never looks at the public zone for a name the matching private zone has."
  - text: "NXDOMAIN"
    why: "The name still exists in the private zone, so app1 gets its value."
```

```quiz
question: "With public DNS fallback turned on for the private zone example.com, which name would still need a copy in the private zone?"
choices:
  - text: "example.com itself, such as the site's apex address or its MX records"
    correct: true
    why: "The zone's apex always exists (its SOA and NS records), so a missing type there is NODATA, not NXDOMAIN, and nothing falls back."
  - text: "www.example.com"
    why: "A name missing from the zone is exactly what fallback retries against public DNS."
  - text: "portal.example.com"
    why: "portal is in the private zone on purpose, with a different value; fallback only acts on names the zone lacks."
```

## Three clouds compared

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| a private and a public zone with the same name | supported (split-view DNS); the public zone may be on another DNS service | supported (split-horizon DNS): a private DNS zone and a public zone share the name | supported (split horizon), public and private zones combined | private zone in the API, public zone on `pubdns` |
| who gets the private answers | VPCs associated with the private hosted zone | virtual networks (VNets) linked to the private DNS zone | VPC networks authorized to use the private zone | `vpc-app` only |
| a name missing from the private zone | NXDOMAIN, no retry against public DNS, unless public DNS fallback is on (`ADVANCED` tier) | "fallback to internet" (`NxDomainRedirect` on a virtual network link) exists only for Private Link zones | NXDOMAIN, even when a public zone has the record | NXDOMAIN; Task 2 copies the record |
| overlapping zones | most specific match | Microsoft's Private DNS pages say only that zones linked to the VNet are asked before Azure-provided DNS | longest suffix matching | most specific match |

## Summary

- Split horizon is one name with two answers, chosen by the network the query comes from: a private zone and a public zone share the name.
- No standard says what the private view should do with a name it lacks, so each provider decides.
- You gave one VPC a private zone with the public zone's name, and only that VPC's VM got the internal address; the other VPC and the data center kept the public one.
- A matching private zone decides alone for every name under it: a missing name is NXDOMAIN, and the resolver does not try public DNS.
- You saw a public web name vanish inside the VPC for that reason, and brought it back by copying its record into the private zone.
- A copied record must be kept in step with the public one; public DNS fallback avoids the copy for missing names, but not for the zone's apex.
- Resolvers also keep negative answers, so on a real resolver NXDOMAIN can outlive the fix.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Split horizon | one name with two answers, chosen by who is asking; AWS calls it split-view DNS | Concepts for this lab |
| Private hosted zone | a zone that answers only for the VPCs associated with it | Concepts for this lab |
| Most specific match | when several private zones match a name, the one with the longest name decides | Concepts for this lab |
| NXDOMAIN | the answer "no such name" | Concepts for this lab |
| NODATA | the answer "the name exists, with no data of this type" | Concepts for this lab |
| Negative caching | keeping a negative answer for a time set by the zone's start of authority record | Concepts for this lab |
| Public DNS fallback | a setting that retries a name missing from the private zone against public DNS | Part 2 |
| Zone apex | the zone's own name, which always exists, so fallback never applies to it | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-dns-resolve-split-horizon
```

## Security lens

- **Two answers can hide a mistake.** With split horizon, testing from your laptop at home tells you nothing about what a VM gets. Test each name from inside every associated VPC as well, as you did with `dig` on `app1` and `db1`.
- **Internal names in a public zone.** Split view lets internal-only names, such as an administration page, live only in the private zone. Keep them out of the public zone entirely: a public record is readable by anyone who asks.
- **The copy is a second source of truth.** A stale private copy can quietly send VMs to an address the public site has left, which might later be given to someone else. Keep public and private records in the same code, so one review sees both.
- **Who may change the zone.** Whoever can edit the private zone decides where every VM in its VPCs goes for those names. In AWS, keep the permission to change private hosted zones as narrow as the permission to change route tables.

## Further consideration

1. Public DNS fallback removes the copying, but `portal` keeps a private answer on purpose. How would you notice, in a large zone, that a private record overrides a public one by mistake?
2. `vpc-data` gets the public `portal` address. If the analytics team should also use the internal copy, would you associate the zone with `vpc-data`, or give it a zone of its own, and what does each choice mean for `www`?
3. The data center still gets the public answers. How could `dcdns` give `lan1` the internal portal address, and which later lab in this series builds the path for it?
4. Some teams avoid split horizon and use a separate internal name, such as `portal.cloud.corp.example`. What do they gain and lose compared with this lab's design?

## Reference

- [Route 53 Developer Guide, *Considerations when working with a private hosted zone*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-considerations.html): split-view DNS and its three steps, another DNS service for the public zone, the two VPC attributes, the most specific match, NXDOMAIN with no retry against public DNS, NODATA, a Resolver rule taking precedence over a private zone (Introduction, Concepts, Parts 1 and 2, comparison)
- [Route 53 Developer Guide, *Public DNS fallback for private hosted zones*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-public-dns-fallback.html): what fallback does, off by default, `ADVANCED` tier only, the apex, wildcards and forwarding rules, cached negative answers for up to 15 minutes, copying the record as "the usual workaround" (Part 2, comparison)
- [Terraform AWS provider, *aws_route53_zone*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_zone.html.markdown): the `vpc` block makes a zone private, `vpc_id`, at least one VPC, `zone_id` (Concepts, Part 1)
- [Terraform AWS provider, *aws_route53_record*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_record.html.markdown): `zone_id`, `name`, `type`, `ttl`, `records` (Concepts, Tasks 1 and 2)
- [Microsoft Learn, *What is Azure Private DNS?*](https://learn.microsoft.com/en-us/azure/dns/private-dns-overview): split-horizon support, linking a VNet to a private zone, linked zones asked before Azure-provided DNS (Introduction, comparison)
- [Microsoft Learn, *What is Azure Private DNS?*](https://learn.microsoft.com/en-us/azure/dns/private-dns-overview): linked zones are queried before Azure-provided DNS (comparison)
- [Microsoft Learn, *Fallback to internet for Azure Private DNS zones*](https://learn.microsoft.com/en-us/azure/dns/private-dns-fallback): `NxDomainRedirect` on a virtual network link, only for zones of Private Link resources (comparison)
- [Cloud DNS, *DNS zones overview*](https://docs.cloud.google.com/dns/docs/zones/zones-overview): split horizon with public and private zones, NXDOMAIN when the private zone lacks the record even if a public zone has it, longest suffix matching (Introduction, comparison)
- [moto, Route 53 coverage](https://docs.getmoto.org/en/latest/docs/services/route53.html): the hosted zone, VPC association and record calls the lab's API implements; `update_hosted_zone_features`, the call behind public DNS fallback, is not implemented (Concepts)
- [RFC 9499, *DNS Terminology*, P. Hoffman, K. Fujiwara, March 2024](https://www.rfc-editor.org/rfc/rfc9499.html): §6 "Split DNS" and "View" (Introduction)
- [RFC 1035, *Domain Names – Implementation and Specification*, P. Mockapetris, November 1987](https://www.rfc-editor.org/rfc/rfc1035.html): §4.1.1 the Name Error code (Concepts)
- [RFC 2308, *Negative Caching of DNS Queries (DNS NCACHE)*, M. Andrews, March 1998](https://www.rfc-editor.org/rfc/rfc2308.html): Abstract why negative caching, §1 NODATA, §5 the negative answer's TTL (Introduction, Concepts)
