# Route order: which route wins when several sources offer the same prefix

## Introduction

**What this lesson is about.** A transit hub joins many networks, and its route tables decide where each
packet goes (`cloud-transit-primer` tells the hub's story and teaches its route tables, association and
propagation). Once several sources can add routes to one table, they will sooner or later offer the same
destination: a Virtual Private Cloud (VPC) propagates its range, a data center announces it over a Virtual
Private Network (VPN), and someone adds a static route. Then the hub has to pick one, much as a Border Gateway Protocol (BGP)
router compares the attributes of two routes for one prefix in a fixed order.

A cloud hub also compares routes in a fixed order, with its own list. This lesson is that list, as Amazon Web Services
(AWS) publishes it, and the smaller lists Azure and Google Cloud publish.

**Where the first rule came from.** AWS's list starts with the longest prefix (Part 1), a rule much older than
the cloud. It comes from Classless Inter-Domain Routing (CIDR), whose history is told in the Introduction of
`cloud-design-zones-address-plan`, in the Cloud design module.

**Where this lesson fits.** This is the second lesson of the module *Transit at scale*, after the primer. The
first lab of the series `cloud-transit-hub`, `cloud-transit-hub-route-evaluation`, checks this order on a
running hub, and `cloud-transit-hub-inter-region-peering` relies on it for static routes.

## Before you start

- `cloud-transit-primer`: hub route tables, association, propagation and blackhole routes. Its Part 5, how the labs
  build a hub from Linux Virtual Routing and Forwarding (VRF) tables, is needed only for this lesson's last section.
- `bgp`: the Border Gateway Protocol (BGP) best-path idea. When two routes for one prefix arrive, a router compares
  attributes in a fixed order.
- From the cloud foundations: a Virtual Private Cloud (VPC), and the route table each of its subnets uses.

## Concepts for this lesson

- **Source** (AWS: *route type* and *attachment type*). Where a route came from: you added it (static), an
  attachment propagated it (from a VPC, a Direct Connect gateway or a Virtual Private Network, VPN), or the hub installed it (system).
- **Longest prefix match.** Of all routes whose prefix contains the destination, the one with the longest
  prefix (the most specific) wins. `10.50.1.0/24` beats `10.50.0.0/16` for `10.50.1.7`.
- **Tie.** Two or more routes with exactly the same prefix. Only then does the source order matter.
- **Direct Connect.** AWS's private circuit service; a *Direct Connect gateway* attaches circuits to a
  transit gateway. Covered in "VPN and private circuits"; here it is one source among others.
- **Virtual private gateway.** The VPN and Direct Connect endpoint of one VPC, without a transit
  gateway.
- **AS path and MED.** BGP attributes: the list of autonomous systems a route crossed (shorter is preferred)
  and the Multi-Exit Discriminator, a hint from a neighbor about which of its entry points to use (lower is
  preferred).

## Part 1 — Longest prefix first

Every route table in this lesson starts the same way: AWS's transit gateway page puts "the most specific route
for the destination address" first in its evaluation order, and the VPC user guide's priority list starts
with "longest prefix" (AWS, *How transit gateways work*; *How route priority works*). The source of a route
matters only between routes with identical prefixes.

That matters in practice because sources often overlap without being equal. A data center may advertise
`10.50.0.0/16` over Direct Connect and, for one site, `10.50.1.0/24` over a VPN. Traffic to `10.50.1.7` takes the
VPN, though Direct Connect ranks higher as a source, because no source order is ever consulted: the `/24` wins
on length before sources are compared.

**Why length comes first.** Longest match isn't a cloud invention; it is how the Internet forwards. The rule belongs
to Classless Inter-Domain Routing (CIDR), which answered fast-growing routing tables with aggregation: one
short prefix advertised for many networks. The current CIDR document, Request for Comments (RFC) 4632, states the forwarding
rule plainly: "Forwarding in the
Internet is done on a longest-match basis" ([RFC 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1)).

Aggregates need exceptions, and longest match is what lets them through. RFC 4632's example is an
organization that changes provider without renumbering: that "has the effect of 'punching a hole'" in the
old provider's aggregate, and the new provider's specific route "is preferred over provider aggregates
because it is a longer match" ([RFC 4632 §4.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-4.1)). The
data center's one site above, a longer prefix carved out of the summary and sent another way, is that hole.
If a hub let source rank beat length, an exception would be lost whenever its summary came from a
higher-ranked source; with source rank breaking only ties, the exceptions keep working.

**Predict.** A transit gateway route table holds `10.50.0.0/16` propagated from a Direct Connect gateway, and
`10.50.1.0/24` propagated from a VPN. Where does a packet for `10.50.1.7` go, and one for `10.50.2.7`?

```show
title: "Longest prefix first, whatever the source"
text: "Simulated: one hub route table, two routes that overlap but aren't equal. Each packet's destination picks its own route."
simplifies: "The data center's two links are one node each; BGP and the circuits themselves are not shown."
stage:
  nodes:
    vpc: {at: [80, 180], kind: host, label: "prod VPC"}
    hub: {at: [400, 180], kind: router, label: "transit gateway"}
    dx: {at: [720, 60], kind: router, label: "Direct Connect gateway"}
    vpn: {at: [720, 300], kind: router, label: "VPN"}
    dc: {at: [960, 180], kind: cloud, label: "data center"}
  links: [vpc-hub, hub-dx, hub-vpn, dx-dc, vpn-dc]
tables:
  "hub route table":
    columns: [destination, from, type]
    rows:
      - ["10.50.0.0/16", "Direct Connect gateway", "propagated"]
      - ["10.50.1.0/24", "VPN", "propagated"]
simulate:
  - caption: "A packet for 10.50.1.7 matches both routes. The /24 is longer, so it wins at the first step and the source is never compared."
    send: [{path: [vpc, hub, vpn, dc], label: "to 10.50.1.7", color: "#e8590c"}]
  - caption: "A packet for 10.50.2.7 matches only the /16, so it takes Direct Connect."
    send: [{path: [vpc, hub, dx, dc], label: "to 10.50.2.7", color: "#e8590c"}]
  - caption: "Withdraw the /24 and 10.50.1.7 matches only the /16 too. Advertising a more specific prefix is how you steer traffic, whatever the source order says."
    tables: {"hub route table": {del: ["10.50.1.0/24"]}}
    send: [{path: [vpc, hub, dx, dc], label: "to 10.50.1.7", color: "#e8590c"}]
```

**What happened.** Each packet's destination chose among the routes that contain it, and length decided
before anything else. That is why AWS's VPN guide recommends advertising more specific BGP routes to
influence routing decisions (AWS, *Route tables and VPN route priority*).

```quiz
question: "A hub table has 0.0.0.0/0 static to an egress VPC and 10.0.0.0/8 propagated from a VPN. Where does a packet for 10.9.9.9 go?"
choices:
  - text: "To the VPN: the /8 is the longer matching prefix"
    correct: true
    why: "Longest prefix comes first. Static over propagated only applies between routes for the same prefix."
  - text: "To the egress VPC, because static beats propagated"
    why: "That rule breaks ties between identical prefixes; 0.0.0.0/0 and 10.0.0.0/8 aren't identical."
  - text: "It is dropped, because the two routes conflict"
    why: "Overlapping routes are normal; the most specific one that matches is used."
```

## Part 2 — Same prefix, different sources: the transit gateway's order

When two routes have the same prefix but come from different attachment types, AWS gives this order, most
preferred first (AWS, *How transit gateways work*, "Route evaluation order"):

| Rank | Source |
|---|---|
| 1 | static routes (for example, Site-to-Site VPN static routes) |
| 2 | system routes (installed by the transit gateway for 1:1 network address translation, NAT) |
| 3 | prefix list referenced routes |
| 4 | VPC-propagated routes |
| 5 | Direct Connect gateway-propagated routes |
| 6 | Transit Gateway Connect-propagated routes |
| 7 | Site-to-Site VPN over private Direct Connect-propagated routes |
| 8 | Site-to-Site VPN-propagated routes |
| 9 | Site-to-Site VPN Concentrator-propagated routes |
| 10 | Client VPN-propagated routes |
| 11 | Transit Gateway peering-propagated routes (Cloud WAN, a wide area network service) |

Two rows need a word. A *prefix list* is a named set of address ranges that route tables refer to by its id (Amazon VPC
User Guide, [*Prefix lists*](https://docs.aws.amazon.com/vpc/latest/userguide/managed-prefix-lists.html)). A *Connect*
attachment joins the transit gateway to third-party virtual appliances running in a VPC (AWS,
[*Connect attachments and Connect peers*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-connect.html)).

Three things on the same page change how you read a route table:

- **A static route hides the propagated one.** When a static and a propagated route share a destination, the
  propagated route isn't included in the table. Delete the static route and the propagated one comes back.
- **The table shows only the preferred route.** If the same prefix arrives over a Direct Connect gateway and
  over a VPN, you see only the Direct Connect route. The VPN route appears only when the Direct Connect route
  is no longer advertised. A table that "has no backup" may have one waiting.
- **The order is per prefix.** Rank decides between routes for one prefix only; Part 1's rule always runs
  first.

**Predict.** The data center's `10.50.0.0/16` reaches the hub three ways: propagated from a Direct Connect
gateway, propagated from a VPN, and as a static route someone added to the VPN attachment. Which one does the
table show? Then the static route is deleted: which one now? Then the circuit fails?

```show
title: "One prefix, three sources, one winner at a time"
text: "Simulated: 10.50.0.0/16 offered by three sources to one transit gateway route table. The table shows only the winner; the losers wait."
simplifies: "Only this one prefix is shown, and each change happens at once; BGP timers and failure detection are left out."
stage:
  nodes:
    vpc: {at: [80, 180], kind: host, label: "prod VPC"}
    hub: {at: [400, 180], kind: router, label: "transit gateway"}
    dx: {at: [720, 60], kind: router, label: "Direct Connect gateway"}
    vpn: {at: [720, 300], kind: router, label: "VPN"}
    dc: {at: [960, 180], kind: cloud, label: "data center"}
  links: [vpc-hub, hub-dx, hub-vpn, dx-dc, vpn-dc]
tables:
  "candidates for 10.50.0.0/16":
    columns: [source, rank, shown]
    rows:
      - ["static, to the VPN", "1", "yes"]
      - ["Direct Connect gateway", "5", "no"]
      - ["VPN-propagated", "8", "no"]
simulate:
  - caption: "The static route ranks first, so the table shows only it, and traffic takes the VPN, though the circuit is up."
    send: [{path: [vpc, hub, vpn, dc], label: "to 10.50.1.7", color: "#e8590c"}]
  - caption: "Someone deletes the static route. The Direct Connect gateway-propagated route outranks the VPN-propagated one, so it is now the one shown."
    tables: {"candidates for 10.50.0.0/16": {del: ["static, to the VPN"], set: [["Direct Connect gateway", "5", "yes"]]}}
    send: [{path: [vpc, hub, dx, dc], label: "to 10.50.1.7", color: "#e8590c"}]
  - caption: "The circuit fails and the Direct Connect gateway stops advertising the prefix. Only now does the VPN route appear in the table."
    tables: {"candidates for 10.50.0.0/16": {del: ["Direct Connect gateway"], set: [["VPN-propagated", "8", "yes"]]}}
    send: [{path: [vpc, hub, vpn, dc], label: "to 10.50.1.7", color: "#e8590c"}]
```

**What happened.** The forgotten static route made the backup path the primary, and the table gave no sign of
the better route behind it, because the hub shows only the preferred route. Here is how a VPN can end
up carrying traffic meant for a circuit: someone added a static route during a migration and never removed
it. To find it, compare the route's type (static or propagated) with what you expect, not just its target.

```quiz
question: "A VPC's range 10.1.0.0/16 is propagated from its VPC attachment, and the data center also advertises 10.1.0.0/16 over a VPN by mistake. Which route does the hub use?"
choices:
  - text: "The VPC-propagated route: VPC-propagated ranks above VPN-propagated for the same prefix"
    correct: true
    why: "Rank 4 (VPC-propagated) beats rank 8 (Site-to-Site VPN-propagated) in AWS's order."
  - text: "The VPN route, because it was learned last"
    why: "The order is by source, not by age."
  - text: "Both, with traffic shared between them"
    why: "AWS doesn't support equal-cost multipath between different attachment types; one route is evaluated and used."
```

```quiz
question: "The hub table shows only the Direct Connect route for 10.50.0.0/16. Can you conclude the VPN isn't advertising it?"
choices:
  - text: "No: the hub shows only the preferred route, and the VPN route appears only if the Direct Connect route goes away"
    correct: true
    why: "AWS says the backup route is displayed only when the preferred one is no longer advertised."
  - text: "Yes: every route the hub learned is listed"
    why: "A transit gateway route table lists the preferred route per prefix, not every candidate."
  - text: "Yes, unless the VPN is down"
    why: "Even with the VPN up and advertising, its route for the same prefix stays hidden behind the Direct Connect one."
```

## Part 3 — Same prefix, same source: AS path, then MED

Two VPN connections from two data center routers both advertise `10.50.0.0/16`. Same prefix, same attachment
type: the source order can't decide. AWS's page goes on: for routes with the same CIDR and the same attachment
type, BGP attributes decide, in this order:

1. shorter AS path length,
2. lower MED value,
3. eBGP routes (learned from another autonomous system) over iBGP routes (learned inside the same one), if the
   attachment supports it.

Two details from the same page shape real designs:

- **Default MEDs.** For routes advertised to a transit gateway without a MED, AWS assigns 0 on Direct Connect
  attachments and 100 on VPN and Connect attachments.
- **No promise after that.** AWS can't guarantee a consistent order for routes with the same CIDR, attachment
  type and BGP attributes. Two equal routes are a coin you don't control, so make them unequal on purpose.

**Where the two attributes come from.** Both are BGP's own, from RFC 4271. The AS path identifies the autonomous systems that a route's information
has passed through, and in the standard's tie-breaking, the first step removes every route that doesn't
have the smallest number of AS numbers in its AS path ([RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)).

The Multi-Exit Discriminator (MED) is "intended to be used on external (inter-AS) links to discriminate among
multiple exit or entry points" ([RFC 4271 §5.1.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.4)):
the data center telling the hub which of its doors it would rather be entered by. That is the situation two
VPN attachments from one data center create.

The standard also limits the MED: "MULTI_EXIT_DISC is only comparable between routes learned from the same
neighboring AS" (§9.1.2.2). Two details differ from AWS's page:

- RFC 4271 compares one more attribute between the two, the Origin, which AWS's list doesn't mention.
- The standard treats a route with no MED as having the lowest possible value, where AWS assigns 100 on VPN
  and Connect attachments. So a habit carried over from a plain BGP router, that a route without a MED wins,
  doesn't hold for a VPN attachment. AWS doesn't say why it chose 100.

**Predict.** Router A advertises `10.50.0.0/16` with AS path `65010`, router B with `65010 65010` (one prepend),
both over VPN attachments, neither with a MED. Which wins? Then B removes the prepend and sets MED 50: which
wins now?

```show
title: "Two VPN attachments, one prefix: AS path, then MED"
text: "Simulated: two data center routers advertise 10.50.0.0/16 to the hub over two VPN attachments. Each step changes one attribute."
simplifies: "Each VPN attachment is drawn as one link; its two tunnels and the BGP sessions are left out."
stage:
  nodes:
    vpc: {at: [80, 180], kind: host, label: "prod VPC"}
    hub: {at: [400, 180], kind: router, label: "transit gateway"}
    ra: {at: [720, 60], kind: router, label: "router A"}
    rb: {at: [720, 300], kind: router, label: "router B"}
    dc: {at: [960, 180], kind: cloud, label: "data center"}
  links: [vpc-hub, hub-ra, hub-rb, ra-dc, rb-dc]
tables:
  "10.50.0.0/16 on the hub":
    columns: [via, "AS path", MED, wins]
    rows:
      - ["router A", "65010", "100 (assigned)", "yes"]
      - ["router B", "65010 65010", "100 (assigned)", "no"]
simulate:
  - caption: "Both are VPN-propagated, so rank can't decide. A's AS path is shorter, so A wins; neither sent a MED, so both got AWS's 100 for VPN."
    send: [{path: [vpc, hub, ra, dc], label: "to 10.50.1.7", color: "#e8590c"}]
  - caption: "B removes its prepend and sends MED 50. The AS paths are now equal length, so the lower MED decides: B wins."
    tables: {"10.50.0.0/16 on the hub": {set: [["router A", "65010", "100 (assigned)", "no"], ["router B", "65010", "50", "yes"]]}}
    send: [{path: [vpc, hub, rb, dc], label: "to 10.50.1.7", color: "#e8590c"}]
  - caption: "If B sent MED 100 as well, the attributes would be equal and AWS doesn't guarantee which one wins. Keep one path deliberately better."
    tables: {"10.50.0.0/16 on the hub": {set: [["router A", "65010", "100 (assigned)", "?"], ["router B", "65010", "100", "?"]]}}
```

**What happened.** Inside one source the hub behaves like a BGP router with a short best-path list: AS path
length, then MED. The default MED of 100 matters: a router that sends MED 50 wins against one that sends
nothing, and one that sends MED 150 loses against it. Prepending and MED are the two levers you hold from the
data center side.

Parts 1 to 3 together are the whole decision on a transit gateway route table:

```mermaid
flowchart TD
  A["routes that contain<br/>the destination"] --> B{"one longest<br/>prefix?"}
  B -->|yes| W["use it"]
  B -->|"no, a tie"| C{"one best source<br/>by AWS's rank?"}
  C -->|yes| W
  C -->|"no, same type"| D["shorter AS path,<br/>then lower MED,<br/>then eBGP over iBGP"]
  D --> W
```

```quiz
question: "Over two VPN attachments, A advertises 10.50.0.0/16 with AS path 65010 and MED 200; B advertises it with AS path 65010 65010 and MED 0. Which wins?"
choices:
  - text: "A: AS path length is compared before MED, and A's is shorter"
    correct: true
    why: "AWS's order for the same attachment type is shorter AS path, then lower MED; MED only matters between equal AS path lengths."
  - text: "B: its MED is lower"
    why: "MED is compared only when the AS path lengths are equal."
  - text: "Either, because AWS doesn't guarantee an order"
    why: "That caveat covers routes whose attributes are all equal; these differ in AS path length."
```

<details class="deeper"><summary>Going deeper: when the BGP standard was written</summary>

**The BGP standard.** RFC 4271, which defines the AS path and the MED, is from January 2006, edited by Y. Rekhter,
T. Li and S. Hares ([RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html)).

</details>

## Part 4 — The VPC route table is a different list

A VPC's own route table, the one a subnet uses, ranks routes differently. The VPC user guide gives this
summary (AWS, *How route priority works*):

1. longest prefix,
2. static routes (such as VPC peering and internet gateway routes),
3. prefix list routes,
4. propagated routes, in this order: Direct Connect BGP routes, then VPN static routes, then VPN BGP routes.

The VPN guide adds the rule that makes a VPC table special: a propagated route from a VPN or Direct Connect
that overlaps the VPC's **local** route loses to the local route, even when the propagated route is more
specific (AWS, *Route tables and VPN route priority*). The transit gateway page says the same in its example:
the local route has the highest priority, then the most specific routes. So on a VPC table, Part 1's rule has
one exception, and it protects the VPC's own range from anything learned outside.

A **virtual private gateway** has its own list for the routes it learned, applied when the prefixes are the
same and all tunnel endpoints are healthy (tunnel health comes first):

1. BGP routes from Direct Connect,
2. static routes added to a VPN connection,
3. BGP routes from a VPN. Between two of these, the shorter AS path wins; when AS path lengths and the first AS
   match, the lower MED wins.

(AWS, *Route tables and VPN route priority*.)

Now compare the two places a VPN static route can rank:

| Same prefix from | On a transit gateway route table | On a VPC route table with a virtual private gateway |
|---|---|---|
| VPN static route | rank 1, "static" | below Direct Connect BGP |
| Direct Connect | rank 5, Direct Connect gateway-propagated | first among propagated routes |
| VPN BGP | rank 8 | last |

The same configuration, a static route on a VPN connection, beats Direct Connect on a transit gateway and loses
to it on a virtual private gateway. When a design moves from one to the other, the backup can become the
primary without anyone changing a route.

**Predict.** A VPC table has local `10.0.0.0/16`, a static `172.31.0.0/24` to an internet gateway, and
`172.31.0.0/24` propagated from the virtual private gateway. Which does traffic to `172.31.0.9` use? And a
propagated `10.0.5.0/24` from the gateway: does it take any traffic for `10.0.5.9`?

```show
title: "A VPC route table: static over propagated, local over everything"
text: "Simulated: one subnet's route table in a VPC with range 10.0.0.0/16, attached to a virtual private gateway with propagation on. This is AWS's own example, extended by one route."
simplifies: "The subnet's VMs are one node, and the internet gateway and VPN gateway are one box each."
stage:
  nodes:
    vm: {at: [80, 180], kind: host, label: "VM in 10.0.1.0/24"}
    rt: {at: [400, 180], kind: router, label: "subnet route table"}
    igw: {at: [720, 60], kind: router, label: "internet gateway"}
    vgw: {at: [720, 300], kind: router, label: "virtual private gw"}
    local: {at: [400, 360], kind: host, label: "10.0.5.9 in this VPC"}
  links: [vm-rt, rt-igw, rt-vgw, rt-local]
tables:
  "subnet route table":
    columns: [destination, target, kind]
    rows:
      - ["10.0.0.0/16", "local", "local"]
      - ["172.31.0.0/24 (a)", "igw", "static"]
      - ["172.31.0.0/24 (b)", "vgw", "propagated"]
simulate:
  - caption: "Traffic to 172.31.0.9: two routes with the same prefix. The static route to the internet gateway outranks the propagated one."
    send: [{path: [vm, rt, igw], label: "to 172.31.0.9", color: "#e8590c"}]
  - caption: "The data center now advertises 10.0.5.0/24, more specific than the VPC's own range, and it is propagated."
    tables: {"subnet route table": {set: [["10.0.5.0/24", "vgw", "propagated"]]}}
  - caption: "Traffic to 10.0.5.9 still stays in the VPC: a propagated route that overlaps the local route loses, even when it is more specific."
    send: [{path: [vm, rt, local], label: "to 10.0.5.9", color: "#e8590c"}]
  - caption: "On a transit gateway route table there is no such exception: the most specific route wins first. That is the main difference between the two tables."
```

**What happened.** The VPC table protected the VPC's own range, and broke a tie with static over propagated,
as the hub does. The difference is in what each table guards: a VPC table always keeps local traffic local; a
hub table has no local range and follows the longest prefix.

```quiz
question: "A team moves its VPN from a virtual private gateway to a transit gateway, keeping a static route on the VPN for 10.50.0.0/16 and Direct Connect advertising the same prefix. What changes?"
choices:
  - text: "The VPN becomes the preferred path: on a transit gateway a VPN static route ranks as static, above Direct Connect gateway-propagated routes"
    correct: true
    why: "On a virtual private gateway Direct Connect BGP routes beat VPN static routes; on a transit gateway static routes rank first."
  - text: "Nothing: both rank Direct Connect first"
    why: "Only the virtual private gateway's list puts Direct Connect above VPN static routes."
  - text: "Traffic is shared across both"
    why: "AWS doesn't support equal-cost multipath between different attachment types on a transit gateway."
```

## Part 5 — Two tables on one path

A packet from a virtual machine (VM) in one VPC to a VM in another meets at least two route tables, and each direction meets
different ones. Going out: the source subnet's VPC table (does a route send this destination to the transit
gateway?), then the hub table associated with the source's attachment. Coming back: the destination subnet's
VPC table, then the hub table associated with the destination's attachment. Each table applies its own list:
the VPC list in the VPCs, the hub list on the hub.

Two mistakes come from forgetting this:

- **The VPC table never sends it to the hub.** A propagated range in the hub table does nothing if the source
  VPC's table has no route to the transit gateway. AWS's examples add one, such as `0.0.0.0/0` to the
  transit gateway in each VPC.
- **The reply uses other tables.** A hub table with a perfect route toward shared says nothing about shared's
  way back, which is in shared's VPC table and the hub table shared is associated with.

**Predict.** prod (`10.1.0.0/16`) and shared (`10.3.0.0/16`) both have `10.0.0.0/8` to the transit gateway in
their VPC tables. Shared's VPC table also has `10.1.0.0/16` to a peering connection left over from before the
hub. Which way does shared's reply to prod go?

```show
title: "Four lookups for one ping"
text: "Simulated: prod's VM pings shared's VM through the hub. Each step names the table that decides."
simplifies: "Each VPC's router stands for its subnet route table, and the old peering is drawn as a link between the two VPCs."
stage:
  nodes:
    p1: {at: [80, 60], kind: host, label: "prod VM 10.1.1.10"}
    prod: {at: [80, 280], kind: router, label: "prod VPC table"}
    hub: {at: [480, 280], kind: router, label: "transit gateway"}
    shared: {at: [880, 280], kind: router, label: "shared VPC table"}
    s1: {at: [880, 60], kind: host, label: "shared VM 10.3.1.10"}
  links: [p1-prod, prod-hub, hub-shared, shared-s1, {prod-shared: old peering}]
tables:
  "lookups":
    columns: [table, destination, match]
    rows: []
simulate:
  - caption: "prod's VPC table: 10.3.1.10 isn't local, so 10.0.0.0/8 sends it to the transit gateway."
    send: [{path: [p1, prod, hub], label: "echo request", color: "#e8590c"}]
    tables: {"lookups": {set: [["prod VPC", "10.3.1.10", "10.0.0.0/8 → tgw"]]}}
  - caption: "The hub table associated with prod's attachment: shared's propagated range sends it to shared."
    send: [{path: [hub, shared, s1], label: "echo request", color: "#e8590c"}]
    tables: {"lookups": {set: [["hub, prod's table", "10.3.1.10", "10.3.0.0/16 → shared"]]}}
  - caption: "shared's VPC table, for the reply: 10.1.0.0/16 to the peering is longer than 10.0.0.0/8, so the reply takes the old peering, not the hub."
    send: [{path: [s1, shared, prod, p1], label: "echo reply", color: "#c2255c"}]
    tables: {"lookups": {set: [["shared VPC", "10.1.1.10", "10.1.0.0/16 → peering"]]}}
  - caption: "The ping works, but the two directions take different paths. A firewall on the hub path would see only half the flow; remove the leftover route to make it symmetric."
```

**What happened.** Longest prefix decided in shared's VPC table, before the hub was ever consulted. The forward
path used two tables, the return path one, and they disagreed about the route. Reading a path means reading
every table in both directions.

```quiz
question: "The hub table associated with prod's attachment has a route to shared, but prod's VMs can't reach shared at all. The hub shows no traffic from prod. What do you check first?"
choices:
  - text: "prod's VPC route table: does it send shared's range to the transit gateway?"
    correct: true
    why: "If the hub sees nothing from prod, the packet never left the VPC toward it; the first table on the path is the VPC's own."
  - text: "The hub table associated with shared's attachment"
    why: "That table matters for shared's replies; the hub hasn't received prod's request yet."
  - text: "Shared's propagation"
    why: "Shared's range is already in the table prod's attachment uses; the gap is before the hub."
```

## Azure and Google Cloud, where they publish an order

| Cloud | Order for one destination, as published |
|---|---|
| Azure, subnet route table | longest prefix; then for the same prefix: user-defined route, then BGP route, then system route. Exception: system routes for the virtual network, peerings and service endpoints are preferred even if a BGP route is more specific (Microsoft Learn, *Virtual network traffic routing*) |
| Azure Virtual WAN hub | static routes in a hub route table take precedence over learned routes for the same prefix (Microsoft Learn, *About virtual hub routing*) |
| Azure Route Server | by default, routes learned over ExpressRoute take precedence over the same routes learned over VPN or a software-defined wide area network (SD-WAN); routing preference can change that (Microsoft Learn, *Route Server frequently asked questions*) |
| Google Cloud VPC network | special routing paths; policy-based routes; a matching subnet route, which ends the search; then the most specific destination; then the custom route type (local custom routes, then Network Connectivity Center dynamic routes, then peering custom routes); then usable next hops, priority, and a preference category (Google Cloud, *Routes*, "Routing order") |

The shapes rhyme with AWS's. Azure's system routes for the VNet's own range and Google Cloud's subnet routes
play the role of AWS's local route: the network's own addresses aren't taken away by something learned. And all
three put longest prefix ahead of the source, except for those own-range routes.

**Predict.** A spoke VNet is peered with a VNet whose range is `10.1.0.0/16`. The data center then advertises
`10.1.0.0/16` and `10.1.5.0/24` over BGP through the spoke's VPN gateway. Where does vm1's traffic to
`10.1.5.9` go: over the peering, or to the data center? And after someone adds a user-defined route (UDR) for `10.1.0.0/16` to
a network virtual appliance (NVA)?

```show
title: "One prefix three ways on an Azure subnet"
text: "Simulated: vm1's subnet sees 10.1.0.0/16 as a peering system route, then as a BGP route too, then as a UDR. Follow which one each packet uses."
simplifies: "One subnet's effective routes, only the 10.1 entries; the NVA at 10.0.100.4 is the address Microsoft's own example uses. The VPN gateway's tunnels and BGP session are one link."
stage:
  nodes:
    vm: {at: [80, 190], kind: host, label: "vm1"}
    rt: {at: [400, 190], kind: router, label: "subnet route table"}
    peer: {at: [720, 40], kind: host, label: "peered VNet 10.1.0.0/16"}
    nva: {at: [720, 190], kind: router, label: "NVA 10.0.100.4"}
    gw: {at: [720, 340], kind: router, label: "VPN gateway"}
    dc: {at: [960, 340], kind: cloud, label: "data center"}
  links: [vm-rt, rt-peer, rt-nva, rt-gw, gw-dc]
tables:
  "vm1's effective routes, 10.1":
    columns: [prefix, source, "next hop type", used]
    rows:
      - ["10.1.0.0/16 (system)", "Default", "Virtual network peering", "yes"]
simulate:
  - caption: "The peering added a system route for the peered VNet's range. vm1's packet to 10.1.5.9 goes over the peering."
    send: [{path: [vm, rt, peer], label: "to 10.1.5.9", color: "#e8590c"}]
  - caption: "The data center advertises 10.1.0.0/16 and 10.1.5.0/24 over BGP. Azure adds them with the gateway as source and next hop."
    send: [{from: dc, to: gw, label: "BGP 10.1.0.0/16, 10.1.5.0/24", color: "#1c7ed6"}]
    tables: {"vm1's effective routes, 10.1": {set: [["10.1.0.0/16 (BGP)", "Virtual network gateway", "Virtual network gateway", "no"], ["10.1.5.0/24 (BGP)", "Virtual network gateway", "Virtual network gateway", "no"]]}}
  - caption: "For the same prefix BGP normally beats a system route, and the /24 is longer. But system routes for peerings are preferred even over more specific BGP routes, so 10.1.5.9 still goes over the peering."
    send: [{path: [vm, rt, peer], label: "to 10.1.5.9", color: "#e8590c"}]
  - caption: "Someone adds a UDR: 10.1.0.0/16, next hop type Virtual appliance, 10.0.100.4. A UDR overrides the system route for the same prefix, so traffic to 10.1.0.9 now goes to the NVA."
    tables: {"vm1's effective routes, 10.1": {set: [["10.1.0.0/16 (UDR)", "User", "Virtual appliance", "yes"], ["10.1.0.0/16 (system)", "Default", "Virtual network peering", "no"]]}}
    send: [{path: [vm, rt, nva], label: "to 10.1.0.9", color: "#c2255c"}]
```

**What happened.** Azure's order for one prefix is UDR, then BGP, then system route, and the card used the
two ends of it: the UDR won outright. In between sits the exception Microsoft spells out: a system route for
the virtual network, a peering or a service endpoint is preferred even when a BGP route is more specific.
That is Azure's equivalent of AWS's local route: the data center can't take a peered range away by
advertising it, but your own UDR can.

```quiz
question: "On a spoke subnet with a peering to 10.1.0.0/16 and no UDRs, the data center advertises 10.1.5.0/24 over BGP. Where does traffic to 10.1.5.9 go?"
choices:
  - text: "Over the peering: system routes for peerings are preferred even over more specific BGP routes"
    correct: true
    why: "Microsoft's route selection note makes peering system routes win against BGP routes, whatever their length."
  - text: "To the data center: the /24 is the longest matching prefix"
    why: "Longest prefix match is the rule in general, but Microsoft names this exception for virtual network, peering and service endpoint routes."
  - text: "To the data center: BGP routes beat system routes"
    why: "That ordering applies between routes with the same prefix, and peering system routes are an exception to it."
```

## How this module's labs build the order

In the labs the hub is a Linux node with VRFs, built by `cloudsync` from what your OpenTofu stored in moto. Two
kinds of route meet in one VRF there. A route propagated from a VPC and a static route are **kernel routes**:
`cloudsync` writes each with `ip route replace`, the static one after, so it replaces a propagated route for
the same prefix, as on AWS.

Routes from the VPN come from **FRR's BGP**, which installs them in the kernel
with metric 20 (FRRouting, *Zebra*). FRR ranks a kernel route at administrative distance 0 and an eBGP route
at 20, and the lowest distance is selected, so for the same prefix the kernel route wins: static, then
VPC-propagated, then VPN-propagated, the order AWS documents for those three sources. Longest prefix match
still runs first, so a longer BGP route wins over a shorter kernel route.

That is an emulation: the result follows the order on this page for the sources the route evaluation lab
offers, but the mechanism is ordinary Linux and FRR routing, not the hub's own algorithm, and the lab says so.
The card replays that lab's own output, from its first task.

```show
title: "In the lab: a kernel route and a BGP route in one VRF"
text: "From cloud-transit-hub-route-evaluation, Task 1: the VPN is up and propagates into tgw-rt. vpc-shared's 10.3.0.0/16 is there already; the data center announces 10.3.0.0/16 and 10.3.1.0/24."
simplifies: "Three commands from the lab's Task 1, trimmed; message counts, nhid and timers left out."
scene: {type: terminal, host: "root@hub", prompt: "#", from: "cloud-transit-hub-route-evaluation, Task 1, FRR 10 on hub"}
simulate:
  - caption: "vpc-shared's propagated range, written by cloudsync with ip route replace. The kernel prints no metric for it: metric 0, which FRR reads as administrative distance 0."
    run:
      cmd: ip route show vrf tgw-rt 10.3.0.0/16
      out: |
        10.3.0.0/16 via 10.255.3.0 dev eth3 onlink
      hl: {"10.3.0.0/16 via 10.255.3.0 dev eth3 onlink": ok}
  - caption: "The data center announces 10.3.0.0/16 too, over BGP, yet the VRF lists one route for it: the kernel route at distance 0 beats eBGP at 20. VPC-propagated over VPN-propagated, as on AWS."
    run:
      hl: {"dev eth3": ok}
  - caption: "10.3.1.0/24 exists only as a BGP route, so FRR installs it in the VRF, with the metric 20 FRR gives every route it installs, over both tunnels."
    run:
      cmd: ip route show vrf tgw-rt 10.3.1.0/24
      out: |
        10.3.1.0/24 proto bgp metric 20
            nexthop via 169.254.10.2 dev vpn0t1 weight 1
            nexthop via 169.254.10.6 dev vpn0t2 weight 1
      hl: {"proto bgp metric 20": warn}
  - caption: "For 10.3.1.10 the /24 is the longest match, so the BGP route carries it to the data center: longest prefix first, before any source is compared."
    run:
      cmd: vtysh -c "show ip route vrf tgw-rt 10.3.1.10"
      out: |
        Routing entry for 10.3.1.0/24
          Known via "bgp", distance 20, metric 0, vrf tgw-rt, best
          * 169.254.10.2, via vpn0t1, weight 1
          * 169.254.10.6, via vpn0t2, weight 1
      hl: {"Known via \"bgp\", distance 20": warn}
  - caption: "In the lab's Task 2 a static 10.3.1.0/24 to vpc-shared becomes a kernel route for the same prefix, and wins over the BGP /24 the same way."
```

## Summary

- A transit gateway route table takes the longest matching prefix first; the source of a route matters only between
  routes with identical prefixes.
- For the same prefix, AWS ranks static routes first, then, among others, VPC-propagated, Direct Connect
  gateway-propagated and Site-to-Site VPN-propagated routes.
- The table shows only the preferred route for a prefix, so a backup route can be waiting without being listed.
- Between routes of the same prefix and attachment type, the shorter AS path wins, then the lower MED; AWS gives a VPN
  route without a MED the value 100 and promises no order once everything is equal.
- A VPC route table keeps traffic for its own local range in the VPC, even when a propagated route is more specific; a
  transit gateway route table has no such exception.
- A VPN static route beats Direct Connect on a transit gateway and loses to it on a virtual private gateway, so moving
  between the two can swap primary and backup.
- Each direction of a flow crosses its own VPC table and may cross its own hub table, so reading a path means reading
  every table in both directions.
- Azure prefers a user-defined route, then a BGP route, then a system route for the same prefix, and both Azure and
  Google Cloud protect the network's own ranges.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Longest prefix match | of all routes that contain the destination, the most specific one wins | Part 1 |
| Tie | two or more routes with exactly the same prefix | Concepts for this lesson |
| Source | where a route came from: added by you, propagated by an attachment or installed by the hub | Part 2 |
| Static route | a route you added yourself; it hides a propagated route for the same destination | Part 2 |
| AS path | the list of autonomous systems a route crossed; the shorter one is preferred | Part 3 |
| Multi-Exit Discriminator (MED) | a neighbor's hint about which of its entry points to use; the lower value is preferred | Part 3 |
| Local route | the route for the VPC's own range, which no propagated route can override | Part 4 |
| Virtual private gateway | the VPN and Direct Connect endpoint of one VPC, without a transit gateway | Part 4 |
| Direct Connect | AWS's private circuit service | Concepts for this lesson |
| System route (Azure) | a route Azure adds itself, such as the one for a peered virtual network | Azure and Google Cloud, where they publish an order |

## Check your understanding

1. On a transit gateway, `10.50.0.0/16` is static to a VPN and `10.50.0.0/17` is propagated from a Direct
   Connect gateway. Where does `10.50.1.1` go?

   <details class="deeper"><summary>Answer</summary>

   To Direct Connect. The `/17` is the longer matching prefix, so it wins before the static-over-propagated
   rule is ever applied. (`10.50.200.1` isn't in the `/17` and takes the VPN.)

   </details>

2. Why might a transit gateway route table show only one route for a prefix that two attachments advertise?

   <details class="deeper"><summary>Answer</summary>

   The table shows the preferred route only. The other appears when the preferred one is no longer advertised.

   </details>

3. Two VPN attachments advertise one prefix with equal AS paths. One sends no MED, the other sends MED 120.
   Which wins?

   <details class="deeper"><summary>Answer</summary>

   The one with no MED: AWS assigns it 100 on a VPN attachment, and 100 is lower than 120.

   </details>

4. A route learned over the VPN is more specific than part of the VPC's own range. On the VPC route table,
   does it take traffic?

   <details class="deeper"><summary>Answer</summary>

   No. A propagated route that overlaps the local route loses to it, even when it is more specific.

   </details>

## Where you'll see this

- `cloud-transit-primer`: the hub route tables these rules run in.
- `platform-cloud-connect-transit`: static routes and VRFs on a hub built by hand.
- `platform-reading-cloud`: VPC route tables and longest prefix match.
- The route evaluation lab of this module, where one prefix arrives static, from a VPC and from a VPN, and you
  predict the winner, then check; and the module "VPN and private circuits", where Direct Connect and VPN
  offer the same prefixes.

## Reference

- AWS, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html), "Route evaluation order" and "VPC and transit gateway route table differences": the order by source, BGP attributes, default MEDs, preferred route only, static over propagated
- AWS, [*How route priority works*](https://docs.aws.amazon.com/vpc/latest/userguide/route-tables-priority.html) (Amazon VPC User Guide): longest prefix, static, prefix list, propagated routes in order
- AWS, [*Route tables and VPN route priority*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-route-priority.html): the local route over propagated routes, the virtual private gateway's order, tunnel health first, more specific routes to steer
- Microsoft Learn, [*Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview), "How Azure selects routes": UDR, then BGP, then system route; peering and virtual network system routes preferred even over more specific BGP routes; the routing example (UDRs overriding peering routes, NVA 10.0.100.4)
- Microsoft Learn, [*About virtual hub routing*](https://learn.microsoft.com/en-us/azure/virtual-wan/about-virtual-hub-routing); [*Azure Route Server frequently asked questions*](https://learn.microsoft.com/en-us/azure/route-server/route-server-faq)
- Google Cloud, [*Routes*](https://docs.cloud.google.com/vpc/docs/routes), "Routing order"
- FRRouting, [*Zebra*](https://docs.frrouting.org/en/latest/zebra.html): administrative distances (kernel 0, eBGP 20, lowest selected), the metric of a kernel route read as distance, routes installed with metric 20
- RFC 4271, [*A Border Gateway Protocol 4 (BGP-4)*](https://www.rfc-editor.org/rfc/rfc4271.html), section 9.1.2.2 (AS path length, MED)
- RFC 4271, Y. Rekhter, T. Li, S. Hares (editors), January 2006, [§5.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.2) (what the AS path identifies), [§5.1.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.4) (what the MED is for) and [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2) (tie-breaking order, Origin between AS path and MED, MED comparable only from the same neighboring AS, a missing MED as the lowest value) (Part 3)
- RFC 4632, [*Classless Inter-domain Routing (CIDR): The Internet Address Assignment and Aggregation Plan*](https://www.rfc-editor.org/rfc/rfc4632.html), V. Fuller, T. Li, August 2006: §4.1 (punching a hole, the longer match preferred), §5.1 (longest-match forwarding) (Part 1)
