# Transit troubleshooting: a spoke cut off, a page that won't load, and one VPC with no way out

## Introduction

**What this lab is about.** A transit hub joins many networks through a handful of route tables
(`cloud-transit-primer` tells its story). At each step a packet is looked up in one table, and the
answer decides where it goes next. So troubleshooting a hub is a method more than a command. You follow each packet, request and reply, through every table it meets, and
ask of each table what it holds and where that came from.

**Where this lab fits.** This is the last lab of the module *Transit at scale*. It runs on the topology of
the series `cloud-transit-hub` and draws on `cloud-transit-hub-route-evaluation`,
`cloud-transit-hub-segmentation` and `cloud-transit-hub-centralized-egress`. You work through tickets from
users, find the cause of each, and fix it.

## Before you start

- `cloud-transit-hub-segmentation`: two Amazon Web Services (AWS) transit gateway route tables, `rt-spokes` for the Virtual Private Clouds (VPCs) prod and dev and `tgw-rt` for the rest; the default route to the egress VPC and the blackhole that guards it.
- `cloud-transit-hub-centralized-egress`: the spokes' Internet traffic through `vpc-egress`'s Network Address Translation (NAT) gateway, and the route tables in `vpc-egress` that make it work.
- `cloud-transit-hub-route-evaluation`: longest prefix first, then the source of the route.

## Scenario

Pellmoor Freight's cloud network runs four VPCs on one transit gateway, as the series `cloud-transit-hub` built them: `vpc-prod` (`10.1.0.0/16`) and `vpc-dev` (`10.2.0.0/16`) are associated with `rt-spokes` and kept apart, `vpc-shared` (`10.3.0.0/16`) holds the shared services, and `vpc-egress` (`10.4.0.0/16`) sends every spoke's Internet traffic through its NAT gateway. Last night a colleague merged a cleanup of the OpenTofu code: the data center is gone from the design, and the code was "simplified". It applied without errors. This morning three tickets are waiting.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` (provider control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the AWS API, and cloudsync, which builds on the nodes what the API holds | `10.250.0.5` |
| `hub` | transit gateway `tgw`, route tables `tgw-rt` and `rt-spokes` (one VRF, virtual routing and forwarding table, each) | `eth1` prod, `eth2` dev, `eth3` shared, `eth4` egress |
| `r-prod`, `r-dev`, `r-shared`, `r-egress` | each VPC's router: its subnets' route tables | |
| `prod1`, `dev1`, `shared1` | one virtual machine (VM) per spoke, each serves "hello from" its name on port 80 | `10.1.1.10`, `10.2.1.10`, `10.3.1.10` |
| `natgw`, `igw` | `vpc-egress`'s NAT gateway and internet gateway | `10.4.1.20`; the NAT gateway's elastic Internet Protocol (IP) address |
| `inet` | the Internet, with a web server | `203.0.113.80` |

| Ticket | Reported by | Text |
|---|---|---|
| 1 | the backup team | "The nightly backups from `shared1` to `dev1` failed. Backups to `prod1` ran fine." |
| 2 | the prod team | "`prod1` can't load the shared services page at `10.3.1.10` since this morning. Nothing changed in prod." |
| 3 | the dev team | "`dev1` can't reach anything on the Internet. Package updates time out. `prod1` updates fine." |

Each ticket's check tells you when it is fixed. Fix each one in the OpenTofu code and apply it; a fix must keep prod and dev apart, and leave `tofu plan` with no changes afterward (a check reads it).

## Concepts for this lab

### Two directions, up to four tables

A flow between two spokes, or to the Internet, crosses several route tables, and the reply crosses its own:

| Step | Request from `prod1` to `shared1` | Reply |
|---|---|---|
| the source VPC's subnet route table | `rt-prod` on `r-prod` | `rt-shared` on `r-shared` |
| the hub table of the attachment it *arrives from* | `rt-spokes` (prod's association) | `tgw-rt` (shared's association) |
| the destination VPC | its local route | its local route |

A transit gateway looks a packet up in the one route table its incoming attachment is associated with, and an attachment's range is in whichever tables it propagates to (AWS, *Transit gateway route tables*).

So for every ticket, ask two questions in each direction: which table is this packet looked up in, and does that table hold a route for its destination, from where?

**Why the fix goes in the code.** OpenTofu's plan reads the current state of the remote objects, compares
the configuration with that state, and proposes the changes that would make the remote objects match the
configuration; when nothing needs to change it reports that no actions need to be taken
([OpenTofu, *Command: plan*](https://opentofu.org/docs/cli/commands/plan/)). A fix made only in the cloud,
around the code, shows up in the next plan as a change to undo. A plan with no changes after your fix is the
evidence that the code and the cloud agree.

### Commands that answer those questions

| Question | Command |
|---|---|
| Which hub table is each attachment associated with, and where does it propagate? | `cloud-show tgw` on `ctl` |
| What does a hub table hold, by type and state? | `cloud-show routes <table>` on `ctl`; `ip route show vrf <table>` on `hub` |
| Which route does the hub use for one destination? | `ip route get <address> vrf <table>` on `hub` |
| Which table does a VPC router use for a subnet, and what is in it? | `ip rule` and `ip route show table <name>` on the VPC router |
| What did cloudsync build from the API? | `tail /var/log/cloudsync.log` on any cloud node |

`cloud-show tgw` and `cloud-show routes` read the API; `ip` reads what the hub really holds. They should agree; if they don't, `cloudsync.log` says why.

One difference is the simulator's, not a fault: `cloud-show` lists an unnamed default route table (`tgw-rtb-…`) next to each attachment's own table, although the lab's code disables default route table association. In AWS [each VPC or Virtual Private Network (VPN) attachment is associated with a single route table](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-transit-gateways.html).

## Part 1 — Ticket 1: shared can't reach dev

**Why.** "Backups to one spoke fail, to another they work" means the paths differ somewhere. The two spokes look alike in the design, so look for where they differ in what the API holds.

**Where to look.**

```bash on:shared1
curl -s -m 3 http://10.2.1.10/ || echo "no answer"
curl -s -m 3 http://10.1.1.10/ || echo "no answer"
```

```bash on:ctl
cloud-show tgw
cloud-show routes
```

```bash on:hub
ip route get 10.2.1.10 vrf tgw-rt
ip route get 10.3.1.10 vrf rt-spokes
```

```show
title: "Ticket 1: follow the request and the reply"
text: "Step through the questions for shared1 to dev1. The answers are yours to find on the lab's nodes."
simplifies: "Only the two hub tables are drawn; the VPC routers' own tables are left out."
stage:
  nodes:
    shared: {at: [760, 190], kind: host, label: "shared1 10.3.1.10"}
    hub: {at: [420, 190], kind: router, label: "hub"}
    dev: {at: [80, 300], kind: host, label: "dev1 10.2.1.10"}
    prod: {at: [80, 80], kind: host, label: "prod1 10.1.1.10"}
  links: [shared-hub, hub-dev, hub-prod]
tables:
  "what you found":
    columns: [question, answer]
    rows:
      - ["shared's request: looked up in", "?"]
      - ["does that table hold 10.2.0.0/16?", "?"]
      - ["dev's reply: looked up in", "?"]
      - ["does that table hold 10.3.0.0/16?", "?"]
simulate:
  - caption: "shared1's request enters the hub from shared's attachment. Which table is that attachment associated with?"
    send: [{from: shared, to: hub, label: "to 10.2.1.10", color: "#e8590c"}]
  - caption: "Does that table have a route for dev's range, and which attachment put it there?"
  - caption: "If the request gets through, the reply enters from dev's attachment: a different table. Check it too."
    send: [{from: dev, to: hub, label: "reply", color: "#c2255c"}]
```

**Predict.** Backups to `prod1` work and to `dev1` don't. Which of the hub's two tables would you expect to differ for prod and dev, and in which direction of the flow?

**Task 1.** Find why `shared1`'s traffic doesn't reach `dev1`, fix it in the OpenTofu code on `ctl`, and apply. Keep prod and dev apart.

**What the check confirms.** `shared1` fetches `dev1`'s page, prod and dev still can't reach each other, and the hub's tables agree with the API.

### How to work it

- Write down, for each direction, the attachment the packet arrives from and the table that attachment is associated with (`cloud-show tgw`).
- In each of those tables, look for the destination's range and the attachment it points to (`ip route get` on `hub`, `cloud-show routes` on `ctl`).
- Compare dev's line in `cloud-show tgw` with prod's: two spokes built by the same code should differ only where the design says they do.
- Find the resource in `/root/cloud/*.tf` that produces the line that differs. Read `tofu plan` before you apply: it should change only what you meant to change.

## Part 2 — Ticket 2: one address in shared won't load

**Why.** "Nothing changed in prod" is true: the change is in a table prod's traffic is looked up in, not in prod's VPC.

**Where to look.**

```bash on:prod1
curl -s -m 3 http://10.3.1.10/ || echo "no answer"
traceroute -n -q1 -w1 10.3.1.10
```

```bash on:hub
ip route show vrf rt-spokes
ip route get 10.3.1.10 vrf rt-spokes
ip route get 10.3.200.1 vrf rt-spokes
```

```bash on:ctl
cloud-show routes rt-spokes
grep -n "10.3" /root/cloud/*.tf
```

```show
title: "Ticket 2: every route that contains the destination"
text: "Simulated: a lookup in one table, by longest prefix. Fill in the candidates you find for 10.3.1.10."
simplifies: "One table and one destination; the routes are the kinds this table can hold, not its contents."
stage:
  nodes:
    prod: {at: [80, 190], kind: host, label: "prod1"}
    hub: {at: [420, 190], kind: router, label: "hub: rt-spokes"}
    shared: {at: [760, 190], kind: host, label: "shared1 10.3.1.10"}
  links: [prod-hub, hub-shared]
tables:
  "routes containing 10.3.1.10":
    columns: [prefix, type, state]
    rows:
      - ["0.0.0.0/0", "?", "?"]
      - ["10.0.0.0/8", "?", "?"]
      - ["10.3.0.0/16", "?", "?"]
      - ["? (anything longer)", "?", "?"]
simulate:
  - caption: "prod1 sends to 10.3.1.10. The hub collects every route in rt-spokes that contains the address."
    send: [{from: prod, to: hub, label: "to 10.3.1.10", color: "#e8590c"}]
  - caption: "The longest one wins, whatever its type or next hop. Read the winner's type and state, not only its prefix."
```

**Predict.** `ip route get 10.3.200.1 vrf rt-spokes` works and `ip route get 10.3.1.10 vrf rt-spokes` doesn't. What does that difference tell you about the route that decides for `10.3.1.10`?

**Task 2.** Find why `prod1` can't load `10.3.1.10`, fix it in the code on `ctl`, and apply. Keep prod and dev apart.

```show
title: "prod1's page request on shared's attachment"
text: "Live, after Task 2: press Live, then run the test \"Who reaches whom\". prod1's request to shared1 crosses vpc-shared's attachment link (hub's eth3) only once the hub sends it there; before the fix, nothing for 10.3.1.10 shows up on this link."
live:
  link: hub:eth3
  filter: HTTP
  label: HTTP
  color: "#1c7ed6"
  after: 2
```

**What the check confirms.** `prod1` fetches `shared1`'s page, and `rt-spokes` reaches shared by shared's own propagated range.

### How to work it

- Two addresses in the same VPC behave differently, so the deciding route is longer than the VPC's range. List every route in the table that contains the failing address, from `/0` up.
- For each candidate, read its type (propagated or static) and its state (`cloud-show routes rt-spokes`).
- Find where the winning route comes from in the code (`grep -n` for its prefix), and ask whether the design still needs it.

## Part 3 — Ticket 3: dev has no way out

**Why.** Egress crosses four tables on the way out (dev's subnet, `rt-spokes`, `vpc-egress`'s attachment subnet, its public subnet) and three on the way back. One spoke working and one not narrows it to where the two differ.

**Where to look.**

```bash on:dev1
curl -s -m 3 http://203.0.113.80/ || echo "no answer"
traceroute -n -q1 -w1 203.0.113.80
```

```bash on:r-dev
ip rule
ip route show table all | grep -v "^local\|^broadcast" | head -20
```

```bash on:r-prod
ip rule
ip route show table all | grep -v "^local\|^broadcast" | head -20
```

```bash on:ctl
grep -n -B2 -A8 'aws_route_table" "spoke"' /root/cloud/network.tf
```

```show
title: "Ticket 3: the way out, one table at a time"
text: "Simulated: dev1's packet to the Internet and the four tables it must pass. Find the first one with no route."
simplifies: "The VPC routers, the hub and the egress VPC's two subnets are one box each; the reply's tables are left out."
stage:
  nodes:
    dev: {at: [60, 190], kind: host, label: "dev1"}
    rdev: {at: [260, 190], kind: router, label: "rt-dev"}
    hub: {at: [460, 190], kind: router, label: "hub: rt-spokes"}
    egress: {at: [660, 190], kind: router, label: "vpc-egress: NAT"}
    inet: {at: [860, 190], kind: cloud, label: "Internet"}
  links: [dev-rdev, rdev-hub, hub-egress, egress-inet]
tables:
  "route to 203.0.113.80 in each table":
    columns: [table, route]
    rows:
      - ["rt-dev (dev's subnet)", "?"]
      - ["rt-spokes (hub)", "?"]
      - ["rt-egress-tgw (attachment subnet)", "?"]
      - ["rt-egress-pub (NAT gateway's subnet)", "?"]
simulate:
  - caption: "dev1 sends to 203.0.113.80 by its default route, to its subnet's router. Which route in dev's subnet route table matches?"
    send: [{from: dev, to: rdev, label: "to 203.0.113.80", color: "#e8590c"}]
  - caption: "If one matches, the packet goes to the hub and on, table by table. The first table with no route is where it stops."
```

**Predict.** `prod1` and `dev1` share `rt-spokes` and the whole of `vpc-egress`. If `prod1` gets out, which tables are left that `dev1` uses alone?

**Task 3.** Find why `dev1` can't reach the Internet, fix it in the code on `ctl`, and apply.

**What the check confirms.** `dev1` fetches the page on `203.0.113.80`; `prod1` still can't reach `dev1`; `tofu plan` shows no changes.

### How to work it

- List the tables the request crosses and the tables the reply crosses. Strike out every table `prod1`'s working egress already proves.
- Read the tables that are left, on the VPC routers (`ip rule`, then `ip route show table <name>`).
- When one block of code builds several resources with `for_each`, read the expressions inside the block as carefully as the block's name: the resources it makes can differ.
- When all three tickets are closed, run `tofu plan` once more on `ctl`. It should print "No changes".

## Where each of these settings lives

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| which table looks up a spoke's traffic | the hub route table its attachment is associated with | the spoke subnet's route table (user-defined routes) and the hub appliance's own routes; in Virtual WAN (wide area network), the hub route table the connection is associated with | the Network Connectivity Center hub's routes for the spoke's group | `cloud-show tgw`; the VRF the attachment's link is a member of on `hub` |
| where a spoke's range is known | the hub tables it propagates to | the route tables a connection propagates to (Virtual WAN); otherwise user-defined routes | the hub's route tables, by the spokes' topology | `cloud-show tgw`; `ip route show vrf <table>` on `hub` |
| a route that drops | a blackhole route; most specific match decides | a user-defined route with next hop type None | not covered by this lab's sources | `ip route replace blackhole …` in the VRF |
| a spoke's default route to the hub | the spoke subnet's route table, `0.0.0.0/0` to the transit gateway | a user-defined route `0.0.0.0/0` to the firewall or appliance | a custom route or the hub's exported routes | the spoke routers' tables, from `network.tf` |

Sources: AWS, *Transit gateway route tables* and *Centralized egress* (whitepaper); Microsoft Learn, *Virtual network traffic routing* and *About virtual hub routing*; Google Cloud, *Routes*.

## Summary

- A flow crosses a route table in its source VPC and one on the hub, and the reply crosses its own pair, so each
  direction has to be checked separately.
- The transit gateway looks a packet up in the one route table that the attachment it arrives from is associated with.
- An attachment's range is found in whichever hub tables that attachment propagates to.
- The API shows what was asked for and the hub's kernel shows what was built; the two should agree, and the cloudsync
  log explains a difference.
- A fix belongs in the OpenTofu code, because a change made around the code appears in the next plan as something to
  undo.
- You closed three tickets this way, kept prod and dev apart throughout, and ended with a plan that shows no changes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Association | the one hub route table in which packets arriving from an attachment are looked up | Two directions, up to four tables |
| Propagation | puts an attachment's range into a hub route table | Two directions, up to four tables |
| Subnet route table | the table a VPC's router uses for packets leaving a subnet | Two directions, up to four tables |
| Local route | the destination VPC's own route, the last lookup in each direction of a flow | Two directions, up to four tables |
| Plan | OpenTofu's comparison of the code with the remote objects, and the changes it proposes | Two directions, up to four tables |
| cloudsync log | the record of what cloudsync built from the API | Commands that answer those questions |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-transit-troubleshooting
```

## Security lens

- **A "simplification" is a change.** All three faults came from one reviewed-looking cleanup that applied cleanly. Read a plan that touches associations, propagations, routes or route tables as carefully as one that touches security groups; `tofu plan` lists every changed route.
- **Segmentation must survive every fix.** Each ticket's check also confirms that prod and dev stay apart. An incident fix that opens a path between segments is a new incident.
- **Blackholes are security controls too.** The `10.0.0.0/8` blackhole in `rt-spokes` keeps the default route from joining prod and dev. Name every route by what it is for, and check that comments in the code still match the design.
- **One source of truth.** Here the API, the code and the hub agreed with each other; they were just wrong. Compare the design document's table of associations and propagations with `cloud-show tgw` after every change.

## Further consideration

1. A flow needs a route in two tables, one per direction. Why can a mistake in one hub table look like a one-way problem from one side, and which test would catch it in a pipeline before the apply?
2. All three faults were in code that applied without errors. What checks could run after `tofu apply` in a pipeline (reachability tests between segments, a diff of the hub tables against the design) and fail the change?

## Reference

- AWS, [*Transit gateway route tables*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-route-tables.html): association, propagation, static and blackhole routes.
- AWS, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): route tables, route evaluation order, the isolated VPCs with shared services scenario.
- AWS whitepaper, [*Using the NAT gateway for centralized IPv4 egress*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/using-nat-gateway-for-centralized-egress.html): the egress VPC, its route tables, and the blackhole routes that keep spokes apart.
- Microsoft Learn, [*Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): user-defined routes, next hop types including None.
- Microsoft Learn, [*About virtual hub routing*](https://learn.microsoft.com/en-us/azure/virtual-wan/about-virtual-hub-routing): association and propagation in Virtual WAN.
- Google Cloud, [*Routes*](https://docs.cloud.google.com/vpc/docs/routes): routing order, next hops.
- OpenTofu, [*Command: plan*](https://opentofu.org/docs/cli/commands/plan/): reading remote objects, comparing with the configuration, proposing changes, no changes (Concepts)
