# Route selection: the same prefix from three sources

## Introduction

**What this lab is about.** A router often hears about the same destination from more than one source: a routing protocol inside the network, another from a carrier, a static route someone typed in. It can install only one of them, and it can't compare the protocols' own numbers, because a cost and a count of networks crossed are different units. So every router ranks the sources themselves, with a number called **administrative distance** or **route preference**, and the lowest wins.

**Where it came from.** The module's first lesson, `routing-primer`, introduced the document every Internet Protocol (IP) router follows: Request for Comments (RFC) 1812, "Requirements for IP Version 4 Routers", edited by F. Baker of Cisco Systems and published in June 1995 ([RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html)). Ranking sources is its idea. Its §5.2.4.4 suggests an "administrative preference" from 0 (most preferred) to 255 (never use), and leaves the actual values to each vendor. Concepts explains why it was only ever a suggestion.

**Where this lab fits.** This is the second of the module's three labs on gateways and route choice, after `routing-vrrp` and the reading `routing-reading-gateway-and-route-choice`. The next lab, `routing-redistribution`, copies routes between two protocols and shows what mismatched rankings can do.

## Before you start

This lab assumes the static routing lab:

<!-- only: srl -->
- `routing-static`: how a router reads its route table, how longest-prefix match picks a row, and how to configure static routes and next-hop groups.
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: how a router reads its route table, how longest-prefix match picks a row, and how to configure static routes and floating statics.
<!-- /only -->
- `routing-vrrp` comes before this lab in the course, but nothing here depends on it.
- You don't need to know Open Shortest Path First (OSPF) or Border Gateway Protocol (BGP) yet. Here they are just two sources of routes; their own modules explain how they work.

## Scenario

Your company has two offices, west (`h1`, `192.168.1.0/24`) and east (`h2`, `192.168.2.0/24`), and
two ways between them. The **north** path through `r2` is your own fiber, running OSPF. The **south** path through `r3` is a carrier's network, which talks BGP to you. Each company running BGP is an Autonomous System (AS) with its own
number. The plan says: north is primary, south is the backup.

<!-- only: srl -->
Your edge routers come from different vendors: `r1` in the west is Nokia SR Linux, `r4` in the
east is FRRouting (FRR). Both hear about the other office's Local Area Network (LAN) from OSPF *and* from BGP. Users
<!-- /only -->
<!-- only: frr -->
All four routers run FRRouting (FRR), but different teams set up the two edges. The west team
came from a Juniper shop and gave `r1` Juniper's default preferences: OSPF `10`, BGP `170`. The
east team left `r4` at FRR's defaults.

Both edges hear about the other office's Local Area Network (LAN) from OSPF *and* from BGP. Users
<!-- /only -->
say the link "works, but traceroutes look weird". Your job: find out which route each router
picked and why, make them agree, and add a static backup that stays out of the way until it's
needed.

| Node | Role | Addresses |
|---|---|---|
| `h1` | west office host | eth1 `192.168.1.10/24`, gateway `.1` |
<!-- only: srl -->
| `r1` | west edge, SR Linux, AS 65001 | e1-1 `10.0.1.0/31` → r2 (OSPF), e1-2 `10.0.2.0/31` → r3 (eBGP), e1-3 `192.168.1.1/24`, system0 `10.255.0.1/32` |
<!-- /only -->
<!-- only: frr -->
| `r1` | west edge, FRR, AS 65001 | eth1 `10.0.1.0/31` → r2 (OSPF), eth2 `10.0.2.0/31` → r3 (eBGP), eth3 `192.168.1.1/24`, lo `10.255.0.1/32` |
<!-- /only -->
| `r2` | north, FRR, OSPF only | eth1 `10.0.1.1/31`, eth2 `10.0.3.0/31`, lo `10.255.0.2/32` |
| `r3` | south carrier, FRR, AS 65003, BGP only | eth1 `10.0.2.1/31`, eth2 `10.0.4.0/31`, lo `10.255.0.3/32` |
| `r4` | east edge, FRR, AS 65004 | eth1 `10.0.3.1/31` → r2 (OSPF), eth2 `10.0.4.1/31` → r3 (eBGP), eth3 `192.168.2.1/24`, lo `10.255.0.4/32` |
| `h2` | east office host | eth1 `192.168.2.10/24`, gateway `.1` |

## Concepts for this lab

For the full background on first-hop redundancy, route preference and redistribution, read `routing-reading-gateway-and-route-choice`. Everything this lab needs is taught here.

### One prefix, several sources

An edge router often hears about the same destination from more than one place. In this lab, `r1` hears about the east office from your own fiber, running OSPF, and from the carrier link, running external BGP (eBGP). Later you add a third source: a static route an operator types in.

The router can install only one winner. But it can't compare the protocols' own numbers. OSPF measures a cost (say `36`). BGP counts how many networks (ASes) the route crossed, its AS path (say `2`). Those are different units.

So the router ranks the **sources themselves**. Each source gets a trust score from `0` to `255`, and the lowest wins:

- FRR and Cisco's Internetwork Operating System (IOS) call it **Administrative Distance (AD)**.
- Nokia SR Linux and Juniper Junos call it **route preference**.

<!-- only: srl -->
It's the same idea under two names. The scores are **local to each router**: they never travel in OSPF or BGP updates. And each vendor ships its own defaults, which don't agree. Part 1 puts the two tables side by side.
<!-- /only -->
<!-- only: frr -->
It's the same idea under two names. The scores are **local to each router**: they never travel in OSPF or BGP updates. And each vendor ships its own defaults, which don't agree. Part 1 puts the two tables side by side, and shows what happens when `r1` uses one and `r4` the other.
<!-- /only -->

### Three steps, always in this order

When several routes cover a destination Internet Protocol (IP) address, the router narrows them down in three steps. RFC 1812 §5.2.4.3 describes the same order: longest match, then the best metric within one protocol, then "vendor policy". Its §5.2.4.4 suggests an administrative preference as that policy.

1. **Longest-Prefix Match (LPM).** The most specific prefix (the most matching mask bits) *always* wins, whichever protocol learned it. A `/25` from BGP beats a `/24` from a static route.
2. **Distance or preference.** This breaks ties **only** between different sources for the **exact same prefix and mask**.
3. **Protocol metric.** This breaks ties between routes for the same prefix at the same distance. Almost always they come from the *same* source, such as two OSPF paths. Equal-cost paths from one source are installed together, as Equal-Cost Multi-Path (ECMP). Two *different* sources reach this step only if someone gave them the same distance; the FRR fold below shows what happens then.

**Worked example.** An FRR router knows three routes that cover `198.51.100.12`:

| Route | Source | AD |
|---|---|---|
| `198.51.100.0/24` | static | 1 |
| `198.51.100.0/25` | OSPF | 110 |
| `198.51.100.0/25` | eBGP | 20 |

Step 1 removes the `/24` at once: a `/25` matches 25 bits, not 24. The static's AD of `1` is never even compared. Step 2 compares the two `/25` routes, and eBGP's `20` beats OSPF's `110`. So the eBGP `/25` goes into the Forwarding Information Base (FIB), the table the router forwards with.

```mermaid
flowchart TD
  A["Packet to 198.51.100.12"] --> B["1. Longest prefix match"]
  B --> C["2. Lowest administrative distance"]
  C --> D["3. Best protocol metric"]
  D --> E["Install in FIB (ties: ECMP)"]
```

<details class="deeper"><summary>Going deeper: after distance, how each source breaks its own ties</summary>

Distance picks the *source*. If that source offers several routes for the same prefix, its own rules pick among them, and they differ a lot by protocol:

- **Static routes** have no metric worth the name (FRR shows `0`, as in `[1/0]`). Two static routes with the same distance are both installed, as ECMP.
- **OSPF** (RFC 2328 §16) ranks by *path type* before cost: intra-area beats inter-area, which beats external type 1, which beats external type 2. Only within the same type does the lower total cost win, and equal costs give ECMP.
- **BGP** (RFC 4271 §9.1, plus vendor steps) runs a long list until one path is left: highest local preference, then shortest AS path, then lowest origin type, then lowest Multi-Exit Discriminator (MED) from the same neighboring AS, then eBGP over iBGP, then the lowest Interior Gateway Protocol (IGP) cost to the next hop, then tie-breaks such as the lowest router ID. Only BGP's single best path (or several, with multipath enabled) is offered to the Routing Information Base (RIB).

That last point matters when you read this lab's outputs. BGP's own table can call a path `best` while the RIB uses OSPF: BGP chose a winner *among BGP paths*, then lost to OSPF on distance one level up. Two tables, two decisions.

</details>


<details class="deeper"><summary>Going deeper: how FRR's zebra actually picks the winner</summary>

<!-- only: srl -->
On FRR, the decision is made by **zebra**, the daemon that holds the RIB for `r2`, `r3` and `r4`. Every
<!-- /only -->
<!-- only: frr -->
On FRR, the decision is made by **zebra**, the daemon that holds the RIB for every router in this lab. Every
<!-- /only -->
routing daemon (ospfd, bgpd, staticd) hands zebra its best route for a prefix, and zebra compares
the candidates two at a time in `rib_choose_best()` (FRR 10.4, `zebra/zebra_rib.c`):

1. A **local** route (the router's own address) beats everything, then a **connected** route (the
   subnet on an interface) beats every other type, whatever its distance. No static route can
   override a directly attached subnet.
2. Otherwise, the **lower distance** wins.
3. At **equal distance**, the **lower metric** wins, even between different protocols. Give a
<!-- only: srl -->
   static route distance 110 on `r4` and it ties with OSPF's 110; the static's metric is 0, and an
   OSPF route's metric is a sum of interface costs, each greater than zero (RFC 2328 §C.3), so the
   static wins.
<!-- /only -->
<!-- only: frr -->
   static route distance 110 on `r4` and it ties with OSPF's 110; the static's metric is 0 and
   OSPF's here is 30, so the static wins.
<!-- /only -->
4. At equal distance *and* metric, nothing you configure decides: the winner is whichever
   candidate zebra compared last. That's why equal distances across protocols are a design smell.

Only the winner is marked selected (`best` in `show ip route`), and only it is programmed into the
Linux kernel's forwarding table, where the leading `*` confirms it. The losers stay in zebra's RIB,
which is how a withdrawal promotes the next candidate without any protocol re-sending anything.

</details>

**A suggestion, with a warning attached.** RFC 1812 calls the idea administrative preference, and offers it as only "one suggested mechanism" for the vendor-policy step. It then warns that the policy "can easily be misused to create routing loops", because no protocol checks that one router's preferences agree with its neighbors' ([RFC 1812 §5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.4)).

Each score is local, so nothing stops two routers from ranking the same sources differently. The redistribution lab builds a loop and then breaks it with tags and distance.

### The losers wait in line

Losing routes are not thrown away. Every candidate stays in the Routing Information Base (RIB), the router's list of everything it has learned. For one prefix, the RIB works like a queue. If the winning source withdraws its route, the RIB promotes the next-best candidate into the FIB, with no manual action:

<!-- only: srl -->
```mermaid
flowchart LR
  A["1. OSPF (pref 10)<br/>Active in FIB"] -. "link fails" .-> B["2. eBGP (pref 170)<br/>Promoted to FIB"]
  B -. "session drops" .-> C["3. Floating static (pref 200)<br/>Promoted to FIB"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  A["1. OSPF (distance 10)<br/>Active in FIB"] -. "link fails" .-> B["2. eBGP (distance 170)<br/>Promoted to FIB"]
  B -. "session drops" .-> C["3. Floating static (distance 200)<br/>Promoted to FIB"]
```
<!-- /only -->

<!-- only: srl -->
A **floating static route** uses that queue on purpose. It is a static route given a preference or distance **higher** than every dynamic protocol. For example, `200` on SR Linux is above BGP's `170`. On FRR or Cisco, `250` is above internal BGP (iBGP) at `200`. The floating static sits inactive (`Active: False`) until all the dynamic routes vanish. Part 3 shows what it can and can't do then.
<!-- /only -->
<!-- only: frr -->
The distances in that picture are `r1`'s, set by its Juniper-trained team.

A **floating static route** uses that queue on purpose. It is a static route given a preference or distance **higher** than every dynamic protocol. For example, `200` on `r1` is above the `170` its team gave BGP. On a router with FRR or Cisco defaults, `250` is above internal BGP (iBGP) at `200`. The floating static sits in the RIB without `best` until all the dynamic routes vanish. Part 3 shows what it can and can't do then.
<!-- /only -->

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
<!-- only: srl -->
| `Active: True / False` (SR Linux `route-table`) | Whether this RIB candidate won selection and is installed in the FIB |
| `Pref` / `Metric` (SR Linux `route-table`) | Route preference (lowest wins across sources) and protocol metric |
| `Valid` vs `Used` (SR Linux `bgp routes`) | `Valid` means BGP can use the next hop; `Used` is false when another protocol with better preference won the RIB |
| `distance 110, metric 20, best` (FRR `show ip route`) | AD, protocol metric, and `best` marking the winning RIB candidate |
| `* 10.0.3.0, via eth1` (FRR `show ip route`) | Leading `*` confirms the next hop is programmed into the Linux kernel FIB |
<!-- /only -->
<!-- only: frr -->
| `Known via "ospf"` / `"bgp"` / `"static"` (`show ip route <prefix>`) | One RIB candidate per source; all of them stay listed |
| `distance 10, metric 30, best` (`show ip route`) | AD, protocol metric, and `best` marking the winning RIB candidate |
| `distance 170, metric 0` with no `best` (`show ip route`) | A losing candidate: BGP still holds its route, but another source won the RIB |
| `* 10.0.1.1, via eth1` (`show ip route`) | Leading `*` confirms the next hop is programmed into the Linux kernel FIB |
| `distance 10` / `distance bgp 170 170 170` (`show running-config`) | Distances changed from FRR's defaults, set under `router ospf` and `router bgp` |
<!-- /only -->

## Part 1 — Two routers, two opinions

### The idea

A router can learn the same prefix from several places at once: a static route someone typed, an
OSPF neighbor, a BGP neighbor. It can install only one of them (or several equal ones) in its
forwarding table, so it needs a way to choose.

It can't compare the protocols' own metrics. OSPF says "cost 36", BGP says "two networks away":
that's like comparing a price in dollars with a distance in miles. So the router asks a simpler
question first: **how much do I trust this source?** Every source has a fixed rank, and the lowest
<!-- only: srl -->
number wins. Cisco and FRR call it **administrative distance**; SR Linux and Juniper call it
<!-- /only -->
<!-- only: frr -->
number wins. Cisco and FRR call it **administrative distance**; Juniper and Nokia call it
<!-- /only -->
**route preference**. It's the same idea.

```mermaid
flowchart TD
  A["several routes for the destination"] --> B["1. longest prefix wins (/25 beats /24)"]
  B --> C{"same prefix length, different sources?"}
  C -->|yes| D["2. lowest preference / distance wins"]
  C -->|no| E["3. same source: that protocol's own metric decides"]
```

Preference only ever breaks ties between routes for the **same prefix**. A `/25` from the least
<!-- only: srl -->
trusted source still beats a `/24` from the most trusted one (`routing-static`).
<!-- /only -->
<!-- only: frr -->
trusted source still beats a `/24` from the most trusted one (`routing-static-frr`).
<!-- /only -->

### See it happen

**Predict:** `r1` and `r4` each have an OSPF route north and a BGP route south for the other
office. Will traffic from `h1` to `h2` take the same path as the replies?

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
show running-config ospfd
```
<!-- /only -->

```vendors
junos:
  cmd: show route 192.168.2.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

```on:r4
show ip route 192.168.1.0/24
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

```bash on:h2
traceroute -n -q1 -w1 192.168.1.10
```

### What happened

<!-- only: srl -->
The two routers disagree.
<!-- /only -->
<!-- only: frr -->
The two routers disagree. `r1` lists both routes and marks OSPF `best`:
<!-- /only -->

<!-- only: srl -->
**On `r1`**, the route table has the OSPF route (`ospfv2`, Pref `10`) active, via `10.0.1.1`,
north. The BGP route is still known, but only in BGP's own table:
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 192.168.2.0/24
  Known via "ospf", distance 10, metric 30, best
  * 10.0.1.1, via eth1, weight 1

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 170, metric 0
    10.0.2.1, via eth2, weight 1
```
<!-- /only -->

<!-- only: srl -->
- `Path 2`, from `neighbor 10.0.2.1`, is the carrier's route, with AS path `[65003, 65004]`. It is
  marked `Valid` but not `Used`, because preference `170` lost to `10`.
- `Path 1`, from `neighbor 0.0.0.0`, was not learned from any peer. A source of `0.0.0.0` means
  local: it is the active OSPF route seen by BGP. It has the same next hop, `10.0.1.1`, and its
  Multi-Exit Discriminator (`MED is 36`) equals the OSPF metric `36`. `Path 1 was advertised to: [ ]`
  means the export policy sends it nowhere.
<!-- /only -->
<!-- only: frr -->
Right after the lab starts, `r1` may list only the BGP route. OSPF takes a little longer than BGP
to bring its adjacency up. In our run the OSPF route appeared within a minute of the start, so run
the command again if it's missing.
<!-- /only -->

<!-- only: srl -->
**On `r4`**, both routes for `192.168.1.0/24` are listed. BGP (`distance 20`) beats OSPF
(`distance 110`), so `r4` sends south.
<!-- /only -->
<!-- only: frr -->
`show running-config ospfd` shows why OSPF wins: `distance 10` under `router ospf`. The BGP
section has `distance bgp 170 170 170`. Those are the Juniper-style numbers `r1`'s team chose.
<!-- /only -->

<!-- only: srl -->
```show
title: Two candidates, two rankings
text: Step through each router's candidates for the other office's LAN, before Task 1. Each hears it from OSPF (north, via r2) and from eBGP (south, via r3).
simplifies: One prefix on each router and four of each table's fields; r1's BGP route is in BGP's own table, merged in here as a row.
scene:
  type: table
  from: "routing-route-selection at start, r1 (SR Linux 25.10.1) and r4 (FRR 10.4) route tables"
tables:
  "r1 (SR Linux): 192.168.2.0/24":
    columns: [source, via, rank (Pref), in use]
    rows:
      - [OSPF (ospfv2), "10.0.1.1 (r2)", "10", "yes (Active)"]
      - [eBGP, "10.0.2.1 (r3)", "170", "no (Valid, not Used)"]
  "r4 (FRR): 192.168.1.0/24":
    columns: [source, via, rank (distance), in use]
    rows:
      - [eBGP, "10.0.4.0 (r3)", "20", "yes (best, *)"]
      - [OSPF, "10.0.3.0 (r2)", "110", "no"]
simulate:
  - caption: "Same prefix length on both sides, so each router ranks the sources, lowest number first. r1 (SR Linux) gives OSPF 10 and BGP 170, so OSPF wins and h1's traffic goes north: hop 2 of its traceroute is 10.0.1.1, r2."
    mark: {"r1 (SR Linux): 192.168.2.0/24": {"OSPF (ospfv2)": ok, eBGP: muted}}
  - caption: "r4 (FRR) gives eBGP 20 and OSPF 110, so eBGP wins and h2's replies go south: hop 2 of h2's traceroute is 10.0.4.0, r3."
    mark: {"r4 (FRR): 192.168.1.0/24": {eBGP: ok, OSPF: muted}}
  - caption: "Neither router compared OSPF's cost of 36 with BGP's AS path. Only the rank of the source mattered, and the two vendors rank the sources in opposite order."
    mark: {"r1 (SR Linux): 192.168.2.0/24": {"OSPF (ospfv2)": {rank (Pref): info}, eBGP: {rank (Pref): info}}, "r4 (FRR): 192.168.1.0/24": {eBGP: {rank (distance): info}, OSPF: {rank (distance): info}}}
```
<!-- /only -->
<!-- only: frr -->
`r4` lists the same two kinds of route for `192.168.1.0/24`, and picks the other one:

```text
Routing entry for 192.168.1.0/24
  Known via "ospf", distance 110, metric 30
    10.0.3.0, via eth1, weight 1

Routing entry for 192.168.1.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.4.0, via eth2, weight 1
```

```show
title: Two candidates, two rankings
text: r1 and r4 each hear the other office's LAN from OSPF (north) and eBGP (south).
tables:
  "r1 (Juniper-style distances): 192.168.2.0/24":
    columns: [source, via, distance, active]
    rows: [[OSPF, "10.0.1.1 (r2)", "10", "yes"], [eBGP, "10.0.2.1 (r3)", "170", "no"]]
  "r4 (FRR): 192.168.1.0/24":
    columns: [source, via, distance, active]
    rows: [[OSPF, "10.0.3.0 (r2)", "110", "no"], [eBGP, "10.0.4.0 (r3)", "20", "yes"]]
simulate:
  - caption: Same prefix length on both sides, so each router ranks the sources. r1 picks OSPF (10 beats 170) and sends north.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: r4 picks eBGP (20 beats 110) and sends south. Neither router compared OSPF cost with BGP path length; only the source's rank mattered.
    send: [{path: [h2, r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
```
<!-- /only -->

The defaults differ by vendor:

<!-- only: srl -->
| Source | SR Linux / Junos preference | FRR / Cisco distance |
<!-- /only -->
<!-- only: frr -->
| Source | Junos / Nokia preference | FRR / Cisco distance |
<!-- /only -->
|---|---|---|
| connected | 0 | 0 |
| static | 5 | 1 |
| OSPF internal (intra- and inter-area) | 10 | 110 |
| OSPF external | 150 | 110 |
| eBGP | 170 | 20 |
| iBGP | 170 | 200 |

Remember that these numbers are local: each router uses its own table and tells no one. Both
tables are reasonable:

- Juniper-style ranking puts every routing protocol you run inside your network above BGP.
<!-- only: srl -->
- Cisco-style ranking puts eBGP above the interior protocols.
<!-- /only -->
<!-- only: frr -->
- Cisco-style ranking (FRR's default) puts eBGP above the interior protocols.
<!-- /only -->

<!-- only: srl -->
In a one-vendor network you'd never notice. In a mixed one, the same prefix can win differently on
each router.

```show
title: There by one road, back by another
text: h1's packets go north (r1 trusts OSPF); h2's replies come back south (r4 trusts eBGP).
simulate:
  - caption: "h1 pings h2. r1 is SR Linux and ranks OSPF (preference 10) above eBGP (170), so it sends the echo request north: r1 → r2 → r4 → h2."
    send:
      - path: [h1, r1, r2, r4, h2]
        label: "echo request (north)"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, r1 picks: "OSPF, via 10.0.1.1"}
        tag: [r1 picks]
  - caption: "r4 is FRR and ranks eBGP (distance 20) above OSPF (110), so its route back to 192.168.1.0/24 goes south. The echo reply returns r4 → r3 → r1 → h1: there by one road, back by another."
    send:
      - path: [h2, r4, r3, r1, h1]
        label: "echo reply (south)"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, r4 picks: "eBGP, via 10.0.4.0"}
        tag: [r4 picks]
```
<!-- /only -->
<!-- only: frr -->
In a network where every router ranks the same way, you'd never notice. Mix vendors, or copy one
vendor's numbers onto some sites only, and the same prefix can win differently on each router.
<!-- /only -->

The traceroutes show it, once you know how to read them. From `h1`, hop 2 is `10.0.1.1` (north),
but hop 3 is `10.0.4.1`, `r4`'s *south* address. Why? Each hop of a traceroute is a router
answering with an Internet Control Message Protocol (ICMP) Time Exceeded message. A router sources
that message from the interface it sends it out of (RFC 1812 §4.3.2.4).

`r4` sends everything for
`192.168.1.0/24` south, so its answer carries its south address. From `h2`, hop 2
is `10.0.4.0` (south) and hop 3 is `10.0.1.0`, `r1`'s north address, for the same reason.

That's an **asymmetric** path: packets leave on one road and return on another. It works here,
but it costs you three ways:

- It doubles the places a fault can hide.
- A stateful firewall that sees only one direction drops the session.
- Your "north is primary" plan is only half true.

<!-- only: frr -->
```show
title: There by one road, back by another
text: h1's packets go north (r1 trusts OSPF); h2's replies come back south (r4 trusts eBGP).
simulate:
  - caption: h1's Echo Request reaches r1, which uses its OSPF route (distance 10) and sends it north through r2 to r4 and h2.
    send: [{path: [h1, r1, r2, r4, h2], label: "echo request (north)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: "192.168.1.10", Destination IP: "192.168.2.10"}, tag: [Destination IP]}]
  - caption: h2's Echo Reply reaches r4, which uses its eBGP route (distance 20) and sends it south through r3. Each router made a sound choice alone; together they built an asymmetric path.
    send: [{path: [h2, r4, r3, r1, h1], label: "echo reply (south)", color: "#c2255c", pdu: {proto: ICMP Echo Reply, Source IP: "192.168.2.10", Destination IP: "192.168.1.10"}, tag: [Destination IP]}]
```

<!-- /only -->
```show
title: Why hop 3 is r4's south address
text: traceroute from h1 to h2 before Task 1.
simulate:
  - caption: The probe with time-to-live (TTL) 3 goes north and expires on r4, arriving on eth1 (10.0.3.1).
    send: [{path: [h1, r1, r2, r4], label: "TTL 3", color: "#e8590c"}]
  - caption: r4's route for 192.168.1.0/24 egresses eth2 (south), so its Time Exceeded carries source address 10.0.4.1, the south interface.
    send: [{path: [r4, r3, r1, h1], label: Time Exceeded, color: "#1c7ed6", pdu: {proto: ICMP Time Exceeded, Type/Code: 11 / 0, Source IP: "10.0.4.1", Destination IP: "192.168.1.10"}, tag: [Source IP]}]
```

<!-- only: srl -->
**Task 1.** Make `r4` rank eBGP like SR Linux does (170), so OSPF wins in both directions and BGP
<!-- /only -->
<!-- only: frr -->
**Task 1.** Make `r4` rank eBGP like `r1` does (170), so OSPF wins in both directions and BGP
<!-- /only -->
stays as the backup:

```on:r4
configure terminal
router bgp 65004
 address-family ipv4 unicast
  distance bgp 170 200 200
 exit-address-family
exit
end
```

A few seconds later:

```on:r4
show ip route 192.168.1.0/24
```

```bash on:h2
traceroute -n -q1 -w1 192.168.1.10
```

### What happened

`distance bgp 170 200 200` sets the distance for external, internal and local BGP routes. `r4` now
marks the OSPF route (`110`) best and keeps the BGP route (`170`) without a `*`: known, not
used. The traceroute from `h2` goes through `10.0.3.0` (north), and both directions agree.

<!-- only: srl -->
You could have fixed it on the other side instead, making SR Linux trust eBGP more
(`protocols bgp preference ebgp`). Which router you change doesn't matter. What matters is that
<!-- /only -->
<!-- only: frr -->
You could have fixed it on the other side instead, removing `r1`'s `distance` lines so it falls
back to FRR's defaults. Which router you change doesn't matter. What matters is that
<!-- /only -->
the whole network ranks sources the same way, written down once.

```show
title: Task 1 makes both ends agree
text: r4 sets distance bgp 170 200 200.
tables:
  "r4 (FRR): 192.168.1.0/24":
    columns: [source, via, distance, active]
    rows: [[OSPF, "10.0.3.0 (r2)", "110", "no"], [eBGP, "10.0.4.0 (r3)", "20", "yes"]]
simulate:
  - caption: eBGP's distance on r4 becomes 170. OSPF (110) now wins, and the BGP route stays known but unused.
    tables: {"r4 (FRR): 192.168.1.0/24": {set: [[OSPF, "10.0.3.0 (r2)", "110", "yes"], [eBGP, "10.0.4.0 (r3)", "170", "no"]]}}
  - caption: Requests and replies both use the north path. The south path is now the backup on both routers.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h2, r4, r2, r1, h1], label: "dst 192.168.1.10", color: "#c2255c", at: 1.5}
```

<!-- only: srl -->
```quiz
question: "Why doesn't r4 just compare OSPF's cost with BGP's AS-path length to choose?"
choices:
  - text: "The metrics measure different things, so the router ranks the sources by administrative distance first"
    correct: true
    why: "Like comparing dollars with miles. Protocol metrics only decide between routes from the same source."
  - text: "Because BGP routes always win over OSPF"
    why: "That's FRR's default (20 vs 110), not a rule. SR Linux ranks them the other way."
  - text: "Because OSPF has no metric"
    why: "OSPF has a cost; it just can't be compared with BGP's attributes."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why doesn't r4 just compare OSPF's cost with BGP's AS-path length to choose?"
choices:
  - text: "The metrics measure different things, so the router ranks the sources by administrative distance first"
    correct: true
    why: "Like comparing dollars with miles. Protocol metrics only decide between routes from the same source."
  - text: "Because BGP routes always win over OSPF"
    why: "That's FRR's default (20 vs 110), not a rule. r1 here ranks them the other way."
  - text: "Because OSPF has no metric"
    why: "OSPF has a cost; it just can't be compared with BGP's attributes."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Before Task 1, why did the path between the offices end up asymmetric?"
choices:
  - text: "SR Linux ranks OSPF above eBGP, FRR ranks eBGP above OSPF, so each edge picked a different path for its direction"
    correct: true
    why: "Each router decides alone, using its own vendor's defaults."
  - text: "Because OSPF is broken on r4"
    why: "OSPF is fine on r4; its route was simply outranked by eBGP."
  - text: "Because traceroute always shows different interfaces"
    why: "The different interfaces were a symptom of the asymmetry, not its cause."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Before Task 1, why did the path between the offices end up asymmetric?"
choices:
  - text: "r1 was given Juniper-style distances (OSPF 10, BGP 170) while r4 kept FRR's (eBGP 20, OSPF 110), so each edge picked a different path"
    correct: true
    why: "Each router decides alone, using its own distances."
  - text: "Because OSPF is broken on r4"
    why: "OSPF is fine on r4; its route was simply outranked by eBGP."
  - text: "Because traceroute always shows different interfaces"
    why: "The different interfaces were a symptom of the asymmetry, not its cause."
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: when eBGP's low distance hurts</summary>

The Cisco-style ranking has a trap. Suppose two sites of one company are linked both by their own fiber, running OSPF, and through a carrier, over eBGP. Each site's prefix arrives at the other via OSPF (110) *and* via eBGP (20). eBGP wins, so traffic between your own sites goes out through the carrier even though your fiber is up: exactly the asymmetry in this lab.

There are three ways to fix it, and they work at different scopes:

- **Change the distance for the whole protocol**, as in Task 1. Simple, but it applies to every BGP route, including real Internet routes, where you may have wanted eBGP to win.
- **Change it for one prefix.** FRR's distance 200 192.168.1.0/24 under router bgp sets the distance for that route only, so the IGP wins for it (FRR documentation). Cisco IOS's BGP command reference also lists a `network ... backdoor` command; read its entry before relying on it.
- **Don't accept the prefix over eBGP at all**, with an inbound filter. Then the carrier path can't serve as a backup for it, which may or may not be what you want.

Whichever you choose, the decision belongs in the network's design document, so every router, and every engineer, ranks sources the same way.

</details>

## Part 2 — Why a static route beats OSPF

### The idea

<!-- only: srl -->
A static route has the lowest preference of any learned route: 5 on SR Linux and Junos, 1 on FRR
and Cisco. Only connected routes rank higher.
<!-- /only -->
<!-- only: frr -->
A static route has the lowest distance of any learned route: 1 on FRR and Cisco, 5 on Junos. Only
connected routes rank higher. Even on `r1`, where OSPF was moved
up to 10, a static at 1 still wins.
<!-- /only -->

That's useful, and also how a single forgotten line takes over a network.

### See it happen

During a maintenance window last year, someone sent the east office south "for an hour" with a
<!-- only: srl -->
static route on `r1`. **Predict:** what happens to `h1`'s traffic the moment it's committed, even
<!-- /only -->
<!-- only: frr -->
static route on `r1`. **Predict:** what happens to `h1`'s traffic the moment it's entered, even
<!-- /only -->
though OSPF is healthy?

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default next-hop-groups group via-r3 admin-state enable
set / network-instance default next-hop-groups group via-r3 nexthop 1 ip-address 10.0.2.1
set / network-instance default static-routes route 192.168.2.0/24 admin-state enable
set / network-instance default static-routes route 192.168.2.0/24 next-hop-group via-r3
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ip route 192.168.2.0/24 10.0.2.1
end
show ip route 192.168.2.0/24
```
<!-- /only -->

```vendors
ios-xe:
  cmd: ip route 192.168.2.0 255.255.255.0 10.0.2.1
  doc: https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html
junos:
  cmd: set routing-options static route 192.168.2.0/24 next-hop 10.0.2.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

<!-- only: srl -->
The static route (Pref `5`) is now active and the OSPF route (Pref `10`) is listed as inactive.
<!-- /only -->
<!-- only: frr -->
`r1` now lists three routes for the prefix, and the static one wins:

```text
Routing entry for 192.168.2.0/24
  Known via "static", distance 1, metric 0, best
  * 10.0.2.1, via eth2, weight 1

Routing entry for 192.168.2.0/24
  Known via "ospf", distance 10, metric 30
    10.0.1.1, via eth1, weight 1

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 170, metric 0
    10.0.2.1, via eth2, weight 1
```

<!-- /only -->
`h1`'s traceroute goes through `10.0.2.1`, south, over the expensive carrier, and nothing is broken
to tell you so. OSPF is still healthy; it simply lost the ranking. The replies still come back
north (`r4` doesn't know about `r1`'s static), so you've made the path asymmetric again.

<!-- only: srl -->
```show
title: A forgotten static outranks a healthy OSPF
text: The maintenance static on r1, 192.168.2.0/24 via 10.0.2.1, at the default preference 5.
tables:
  "r1: 192.168.2.0/24":
    columns: [source, preference, active]
    rows: [[OSPF, "10", "yes"], [BGP, "170", "no"]]
simulate:
  - caption: The commit adds a static at preference 5, which beats OSPF's 10. r1 switches to it at once.
    tables: {"r1: 192.168.2.0/24": {set: [[static via r3, "5", "yes"], [OSPF, "10", "no"]]}}
  - caption: h1's traffic now egresses e1-2 toward the carrier. r4 knows nothing about r1's static and still replies north, so the path is asymmetric again. Nothing is broken, so nothing alarms.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h2, r4, r2, r1, h1], label: "dst 192.168.1.10", color: "#c2255c", at: 1.5}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A forgotten static outranks a healthy OSPF
text: The maintenance static on r1, 192.168.2.0/24 via 10.0.2.1, at the default distance 1.
tables:
  "r1: 192.168.2.0/24":
    columns: [source, distance, active]
    rows: [[OSPF, "10", "yes"], [BGP, "170", "no"]]
simulate:
  - caption: The new line adds a static at distance 1, which beats OSPF's 10. r1 switches to it at once.
    tables: {"r1: 192.168.2.0/24": {set: [[static via r3, "1", "yes"], [OSPF, "10", "no"]]}}
  - caption: h1's traffic now egresses eth2 toward the carrier. r4 knows nothing about r1's static and still replies north, so the path is asymmetric again. Nothing is broken, so nothing alarms.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h2, r4, r2, r1, h1], label: "dst 192.168.1.10", color: "#c2255c", at: 1.5}
```
<!-- /only -->

<!-- only: srl -->
```show
title: The static route in r1's table
text: Step through what r1 prints right after the maintenance static is committed.
simplifies: Six of the table's twelve columns, and h1's traceroute without its times.
scene: {type: terminal, host: "r1 (SR Linux)", prompt: "A:r1#", from: "routing-route-selection Part 2, SR Linux 25.10.1 and traceroute on h1"}
simulate:
  - caption: "Two routes for the same prefix. The static (Pref 5) is in use (Active True). The healthy OSPF route (Pref 10) is still there, but not used."
    run:
      cmd: show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
      out: |
        |           Prefix           | Route Type |  Active  | Metric  |    Pref    |    Next-hop     |
        | 192.168.2.0/24             | ospfv2     | False    | 36      | 10         | ethernet-1/1.0  |
        | 192.168.2.0/24             | static     | True     | 1       | 5          | ethernet-1/2.0  |
      hl: {"| static     | True ": ok, "| ospfv2     | False ": warn}
  - caption: "h1's traffic now leaves by ethernet-1/2.0 toward the carrier: hop 2 is 10.0.2.1, r3. Nothing failed, so nothing alarms."
    run:
      from: "routing-route-selection Part 2, traceroute on h1 (pyite/host)"
      cmd: traceroute -n -q1 -w1 192.168.2.10
      out: |
        traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
         1  192.168.1.1
         2  10.0.2.1
         3  10.0.4.1
         4  192.168.2.10
      hl: {"10.0.2.1": warn}
```
<!-- /only -->
<!-- only: frr -->
**Task 2.** Keep the static, but make it a **floating static**: give it a distance higher than
every dynamic route for the prefix, so it sits in the table unused and "floats up" only when OSPF
and BGP are both gone. On `r1` that's above BGP's 170. FRR keys a static route by prefix, next hop
*and* distance, so you remove the old line and add the new one:
<!-- /only -->

<!-- only: srl -->
**Task 2.** Keep the static, but make it a **floating static**: give it a preference higher than
every dynamic route for the prefix, so it sits in the table unused and "floats up" only when OSPF
and BGP are both gone. On SR Linux that's above BGP's 170:

```on:r1
enter candidate
set / network-instance default static-routes route 192.168.2.0/24 preference 200
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
no ip route 192.168.2.0/24 10.0.2.1
ip route 192.168.2.0/24 10.0.2.1 200
end
show ip route 192.168.2.0/24
```
<!-- /only -->

```vendors
ios-xe:
  cmd: ip route 192.168.2.0 255.255.255.0 10.0.2.1 200
  doc: https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html
junos:
  cmd: set routing-options static route 192.168.2.0/24 qualified-next-hop 10.0.2.1 preference 200
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

<!-- only: srl -->
OSPF is active again and the static shows `Active False`, Pref `200`. The traceroute is back on
<!-- /only -->
<!-- only: frr -->
OSPF is `best` again and the static shows `distance 200` with no `*`. The traceroute is back on
<!-- /only -->
`10.0.1.1`. The route is the same; only its rank changed, so it went from "overrides everything"
<!-- only: srl -->
to "last in line". In `routing-static` you built a floating static against another static
<!-- /only -->
<!-- only: frr -->
to "last in line". In `routing-static-frr` you built a floating static against another static
<!-- /only -->
route; this one floats beneath two routing protocols, which is how it's used in practice.

<!-- only: srl -->
Pick the number with every vendor in mind: on FRR or Cisco, iBGP is also 200, so a floating
static at 200 would tie with it there. Some networks use 250 for backup statics for that reason.
<!-- /only -->
<!-- only: frr -->
Pick the number with every router in mind: with FRR's default ranking, iBGP is also 200, so a
floating static at 200 would tie with it on `r4`. Some networks use 250 for backup statics for
that reason.
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why does a static route at the default preference override a healthy OSPF route?"
choices:
  - text: "Statics rank just after connected routes (5 on SR Linux, 1 on FRR), because someone typed them on purpose"
    correct: true
    why: "That's useful for deliberate overrides, and dangerous when one is forgotten."
  - text: "Because static routes have a longer prefix"
    why: "Both routes here are /24. Preference decided it."
  - text: "Because OSPF stops advertising when a static exists"
    why: "OSPF keeps its route; it just loses the ranking on r1."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does a static route at the default distance override a healthy OSPF route?"
choices:
  - text: "Statics rank just after connected routes (distance 1 on FRR, preference 5 on Junos), because someone typed them on purpose"
    correct: true
    why: "That's useful for deliberate overrides, and dangerous when one is forgotten."
  - text: "Because static routes have a longer prefix"
    why: "Both routes here are /24. Distance decided it."
  - text: "Because OSPF stops advertising when a static exists"
    why: "OSPF keeps its route; it just loses the ranking on r1."
```
<!-- /only -->

```quiz
question: "On FRR, why would 250 be a safer backup-static distance than 200?"
choices:
  - text: "FRR's iBGP distance is also 200, so a static at 200 would tie with iBGP routes"
    correct: true
    why: "Pick a floating-static value above every dynamic source on every vendor in the network."
  - text: "Because 200 is reserved for connected routes"
    why: "Connected routes are 0."
  - text: "Because distances above 200 are always floating"
    why: "Nothing magic happens at a number; it floats only because the dynamic routes rank better."
```

## Part 3 — Three sources, one queue

### The idea

`r1` now has `192.168.2.0/24` from three sources: OSPF (10), BGP (170) and the floating static
(200). Think of it as a queue at a counter: only the first in line is served, but the others keep
their place. When the active route disappears, the next one is installed straight away, with no
new configuration.

### See it happen

**Predict:** you pull the cable between `r2` and `r4`, then later the carrier's BGP session to
`r1` drops while its link stays up. Which route does `r1` use after each event? Does `h1` still
reach `h2` after the second one?

Start a steady ping from `h1` in the **Tests** panel (**Steady ping h1 → h2**) to watch along.

<!-- only: srl -->
```show
title: The next in line steps up
text: When OSPF's path dies, r1 installs the BGP route it already had. No new configuration.
simulate:
  - caption: "r1 holds 192.168.2.0/24 from three sources. OSPF (preference 10) is first in line, so h1's traffic goes north: r1 → r2 → r4 → h2."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "OSPF route (pref 10)", color: "#e8590c"}
    ports: {r1:e1-1: {text: "OSPF · active", tone: ok}, r1:e1-2: {text: "BGP · waiting", tone: muted}}
  - caption: "The r2–r4 cable is pulled. OSPF no longer has a path for the prefix, so r1 removes the OSPF route."
    links: {r2:eth2: down}
    ports: {r1:e1-1: {text: "OSPF · gone", tone: bad}}
  - caption: "BGP (170) was already waiting in r1's table, so r1 installs it at once, with no new configuration. Traffic now goes south via r3."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "BGP route (pref 170)", color: "#e8590c"}
    ports: {r1:e1-2: {text: "BGP · active", tone: ok}}
```

```show
title: The queue in r1's route table
text: Step through r1's routes for 192.168.2.0/24 after Task 2, then after the r2–r4 cable is pulled.
simplifies: Three fields of each route; the BGP route was waiting in BGP's own table, where it is listed as Valid but not Used.
scene:
  type: table
  from: "routing-route-selection Part 3, r1 route-table, SR Linux 25.10.1"
tables:
  "r1: 192.168.2.0/24":
    columns: [source, rank (Pref), in use (Active)]
    rows:
      - [OSPF (ospfv2), "10", "True"]
      - [floating static, "200", "False"]
simulate:
  - caption: "OSPF (10) is first in line and in use. The floating static (200) waits in the table. BGP's route (170) waits in BGP's own table."
    mark: {"r1: 192.168.2.0/24": {OSPF (ospfv2): ok, floating static: muted}}
  - caption: "The r2–r4 cable is pulled. Within seconds OSPF has no path, and its route is gone."
    tables: {"r1: 192.168.2.0/24": {del: [OSPF (ospfv2)]}}
  - caption: "BGP (170) beats the static (200), so r1 installs it with no new configuration. h1's pings get 3 of 3 replies, now via 10.0.2.1, r3."
    tables: {"r1: 192.168.2.0/24": {set: [[BGP, "170", "True"]]}}
    mark: {"r1: 192.168.2.0/24": {BGP: ok, floating static: muted}}
```

<!-- /only -->
First event, from your own shell (not a router's command line):

<!-- only: srl -->
```console
labctl link routing-route-selection r2:eth2 down
```
<!-- /only -->
<!-- only: frr -->
```console
labctl link routing-route-selection-frr r2:eth2 down
```
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
```
<!-- /only -->

```bash on:h1
ping -c3 -W1 192.168.2.10
```

Second event: shut `r1`'s BGP session to `r3`.

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols bgp neighbor 10.0.2.1 admin-state disable
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router bgp 65001
 neighbor 10.0.2.1 shutdown
exit
end
show ip route 192.168.2.0/24
```
<!-- /only -->

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 -m4 192.168.2.10
```

```on:r4
show ip route 192.168.1.0/24
```

Put everything back:

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols bgp neighbor 10.0.2.1 admin-state enable
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router bgp 65001
 no neighbor 10.0.2.1 shutdown
exit
end
```
<!-- /only -->

<!-- only: srl -->
```console
labctl link routing-route-selection r2:eth2 up
```
<!-- /only -->
<!-- only: frr -->
```console
labctl link routing-route-selection-frr r2:eth2 up
```
<!-- /only -->

### What happened

After the cable pull, OSPF on `r1` loses the north route within a few seconds and the BGP route
<!-- only: srl -->
(Pref `170`) becomes active; pings keep working, now through `r3`. With BGP shut too, the static
(Pref `200`) floats up and becomes active. Exactly as designed.
<!-- /only -->
<!-- only: frr -->
(distance `170`) becomes `best`; pings keep working, now through `r3`. With BGP shut too, the
static (distance `200`) floats up:
<!-- /only -->

<!-- only: srl -->
And yet the ping fails: `100% packet loss`, and the traceroute dies after the first hop. `r1` is
sending correctly, but look at `r4`: `% Network not in table`. With OSPF and BGP both gone, `r4`
has no route back to `192.168.1.0/24`, and neither does `r3`, which learned it from `r1` over
the session you just shut. **A static route only covers one direction, on one router.** The
backup needs a matching route on every router on the way back, or a dynamic protocol that still
works.
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 192.168.2.0/24
  Known via "static", distance 200, metric 0, best
  * 10.0.2.1, via eth2, weight 1
```
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart TD
  O["OSPF, pref 10: active"] -->|"r2–r4 link fails"| B["BGP, pref 170: active"]
  B -->|"BGP session drops"| S["static, pref 200: active"]
  S --> R["…but r4 has no route back"]
```
<!-- /only -->
<!-- only: frr -->
Exactly as designed. And yet the ping fails: `100% packet loss`, and the traceroute dies after the
first hop. `r1` is sending correctly, but look at `r4`: `% Network not in table`. With OSPF and BGP
both gone, `r4` has no route back to `192.168.1.0/24`, and neither does `r3`, which learned it
from `r1` over the session you just shut. **A static route only covers one direction, on one
router.** The backup needs a matching route on every router on the way back, or a dynamic protocol
that still works.
<!-- /only -->

<!-- only: srl -->
```show
title: The queue on r1, and the missing return route
text: r1 has 192.168.2.0/24 from OSPF (10), BGP (170) and the floating static (200).
tables:
  "r1: 192.168.2.0/24":
    columns: [source, preference, active]
    rows: [[OSPF, "10", "yes"], [BGP, "170", "no"], [static, "200", "no"]]
  "r4: 192.168.1.0/24":
    columns: [source, active]
    rows: [[OSPF, "yes"], [BGP, "no"]]
simulate:
  - caption: The r2–r4 cable is pulled. OSPF loses the north route within seconds, and BGP is next in line.
    links: {r4:eth1: down}
    tables:
      "r1: 192.168.2.0/24": {del: [OSPF], set: [[BGP, "170", "yes"]]}
      "r4: 192.168.1.0/24": {del: [OSPF], set: [[BGP, "yes"]]}
    send: [{path: [h1, r1, r3, r4, h2], label: "via BGP", color: "#e8590c"}]
  - caption: r1's BGP session to r3 is shut. The static floats up on r1, but r4 loses its BGP route for the west office, and has nothing else.
    tables:
      "r1: 192.168.2.0/24": {del: [BGP], set: [[static, "200", "yes"]]}
      "r4: 192.168.1.0/24": {del: [BGP]}
  - caption: The request still reaches h2, but the reply dies at r4. A static route covers one direction, on one router.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {from: h2, to: r4, label: "dst 192.168.1.10", color: "#c92a2a", at: 1.5, drop: "r4: no route"}
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  O["OSPF, distance 10: best"] -->|"r2–r4 link fails"| B["BGP, distance 170: best"]
  B -->|"BGP session drops"| S["static, distance 200: best"]
  S --> R["…but r4 has no route back"]
```

```show
title: The next in line steps up
text: When OSPF's path dies, r1 installs the BGP route it already had. No new configuration.
tables:
  "r1: 192.168.2.0/24":
    columns: [source, distance, active]
    rows: [[OSPF, "10", "yes"], [BGP, "170", "no"], [static, "200", "no"]]
simulate:
  - caption: Before the cable pull, the OSPF route (distance 10) is first in line, so h1's traffic goes north through r2.
    send: [{path: [h1, r1, r2, r4, h2], label: "OSPF route (distance 10)", color: "#e8590c"}]
  - caption: The r2–r4 cable is pulled. Within a few seconds OSPF withdraws its route for 192.168.2.0/24, and r1 installs the BGP route it already had, distance 170.
    links: {r2:eth2: down}
    tables: {"r1: 192.168.2.0/24": {set: [[OSPF, "-", "gone"], [BGP, "170", "yes"]]}}
  - caption: h1's traffic now egresses r1's eth2 toward r3. Nobody changed any configuration.
    send: [{path: [h1, r1, r3, r4, h2], label: "BGP route (distance 170)", color: "#e8590c"}]
```

```show
title: The queue on r1, and the missing return route
text: r1 has 192.168.2.0/24 from OSPF (distance 10), BGP (170) and the floating static (200).
tables:
  "r1: 192.168.2.0/24":
    columns: [source, distance, active]
    rows: [[OSPF, "10", "yes"], [BGP, "170", "no"], [static, "200", "no"]]
  "r4: 192.168.1.0/24":
    columns: [source, active]
    rows: [[OSPF, "yes"], [BGP, "no"]]
simulate:
  - caption: The r2–r4 cable is pulled. OSPF loses the north route within seconds, and BGP is next in line.
    links: {r4:eth1: down}
    tables:
      "r1: 192.168.2.0/24": {del: [OSPF], set: [[BGP, "170", "yes"]]}
      "r4: 192.168.1.0/24": {del: [OSPF], set: [[BGP, "yes"]]}
    send: [{path: [h1, r1, r3, r4, h2], label: "via BGP", color: "#e8590c"}]
  - caption: r1's BGP session to r3 is shut. The static floats up on r1, but r4 loses its BGP route for the west office, and has nothing else.
    tables:
      "r1: 192.168.2.0/24": {del: [BGP], set: [[static, "200", "yes"]]}
      "r4: 192.168.1.0/24": {del: [BGP]}
  - caption: The request still reaches h2, but the reply dies at r4. A static route covers one direction, on one router.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {from: h2, to: r4, label: "dst 192.168.1.10", color: "#c92a2a", at: 1.5, drop: "r4: no route"}
```
<!-- /only -->

```quiz
question: "The north link and the BGP session have both failed, r1's floating static is active, yet h1's ping fails. Why?"
choices:
  - text: "r4 has no route back to 192.168.1.0/24, so the replies are dropped"
    correct: true
    why: "A static only covers one router and one direction. The backup needs a matching route on the way back."
  - text: "Floating statics never forward traffic"
    why: "It is active and r1 forwards with it; the request reaches h2."
  - text: "r3 drops the requests because BGP is down"
    why: "r3 still has connected and other routes toward r4; the traceroute shows the failure is on the return."
```

<!-- only: srl -->
```quiz
question: "The link and session come back. What happens to the static route on r1?"
choices:
  - text: "OSPF's route returns and wins at preference 10; the static goes back to waiting"
    correct: true
    why: "Preferences are compared every time the set of routes changes, so the queue reorders itself."
  - text: "The static stays active until someone removes it"
    why: "Nothing keeps a worse-ranked route installed once a better one exists."
  - text: "Both are installed for load sharing"
    why: "ECMP needs the same source and metric. Different preferences never share."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "The link and session come back. What happens to the static route on r1?"
choices:
  - text: "OSPF's route returns and wins at distance 10; the static goes back to waiting"
    correct: true
    why: "Distances are compared every time the set of routes changes, so the queue reorders itself."
  - text: "The static stays active until someone removes it"
    why: "Nothing keeps a worse-ranked route installed once a better one exists."
  - text: "Both are installed for load sharing"
    why: "ECMP needs the same source and metric. Different distances never share."
```
<!-- /only -->

Once the link and the session are back (give OSPF up to a minute to reform), OSPF wins again,
<!-- only: srl -->
because preferences are compared every time the set of routes changes.
<!-- /only -->
<!-- only: frr -->
because distances are compared every time the set of routes changes.
<!-- /only -->

<details class="deeper"><summary>Going deeper: how fast each step of the cascade really is</summary>

Each promotion in the queue happens only when the router *notices* the higher-ranked route is gone, and each source notices at a different speed:

| Event | How it's noticed | Typical time |
|---|---|---|
| A link fails with loss of carrier | The interface goes down; routes using it are withdrawn at once | Fast, but platform dependent: carrier-detection delay, any configured carrier delay, and how many routes must be rewritten |
| An OSPF neighbor dies silently (carrier stays up) | Hellos stop; the dead interval expires | 40 s by default on Ethernet (hello 10 s) |
| A BGP session is shut by an operator | A NOTIFICATION message (Cease) closes it at once | As soon as the message arrives, plus the time to withdraw that peer's routes, which grows with how many it sent |
| A BGP neighbor dies silently | Keepalives stop; the hold timer expires | 180 s on FRR (its default); RFC 4271 §10 suggests 90 s, and other implementations differ |
<!-- only: srl -->
| Any of the silent failures, with Bidirectional Forwarding Detection (BFD) | BFD detection time (interval × multiplier), then the client is told | Set by the configured timers: 900 ms with FRR's default 300 ms × 3 (`routing-bfd`) |
<!-- /only -->
<!-- only: frr -->
| Any of the silent failures, with Bidirectional Forwarding Detection (BFD) | BFD detection time (interval × multiplier), then the client is told | Set by the configured timers: 900 ms with FRR's default 300 ms × 3 (`routing-bfd-frr`) |
<!-- /only -->

The lab's two events were both the fast kind: a cable pull and an administrative shutdown. A real carrier failure is often the slow kind, which is why a backup design that depends on BGP noticing a dead peer can add BFD to the session. And after every withdrawal the far end has to converge too: a route that's promoted on `r1` helps only once `r4` and every router between them have a route back.

</details>

## Implementation notes

<!-- only: srl -->
- **Where the losing routes live.** FRR's `show ip route <prefix>` lists every source for a
  prefix, with `best` (and `*` on its installed next hop) on the winner. SR Linux's route table listed the OSPF route and the inactive static, while
  the losing BGP path stayed in BGP's own table (`Valid`, not `Used`). When debugging on SR Linux,
  look in both.
- **Two OSPF kinds, two numbers.** SR Linux and Junos rank OSPF routes from inside the network
  (10) apart from routes imported from elsewhere (OSPF external, 150). FRR gives every OSPF route
  110 unless you set `distance ospf external`.
- **Maximum Transmission Unit (MTU).** `r2`'s link to `r1` is set to a 1500-byte MTU at boot (see `exec` in `lab.yaml`). The
  container interfaces default to 9500 bytes (containerlab's default), SR Linux's IP MTU is 1500, and OSPF refuses to form an adjacency until they
  match. The OSPF module explains why.
- **Changing distance is immediate.** FRR re-ran selection as soon as `distance bgp` changed, with
  no session reset. Changing a preference changes forwarding at once, so treat it like a change to
  the routes themselves.
<!-- /only -->
<!-- only: frr -->
- **Where the losing routes live.** FRR's `show ip route <prefix>` lists every source for a prefix,
  with `best` and `*` on the winner, so all three candidates are in one place. Some platforms keep a
  losing BGP path only in BGP's own table (on FRR, `show bgp ipv4 unicast 192.168.2.0/24` still
  calls it `best`: best *among BGP paths*, even when zebra didn't pick it).
- **Two OSPF kinds, two numbers.** Junos ranks OSPF routes from inside the network (10) apart from
  routes imported from elsewhere (OSPF external, 150). FRR's `distance 10` gives every OSPF route
  the same number unless you also set `distance ospf external`.
- **Maximum Transmission Unit (MTU).** `r1`'s and `r2`'s ends of their link are set to a 1500-byte
  MTU at boot (see `exec` in `lab.yaml`). OSPF refuses to form an adjacency until both ends of a
  link agree on the MTU. The OSPF module explains why.
- **Changing distance is immediate for BGP.** FRR re-ran selection as soon as `distance bgp`
  changed, with no session reset. (OSPF's `distance ospf external` is the exception: it applies to
  routes installed afterwards, see `routing-redistribution-frr`.) Changing a distance changes
  forwarding at once, so treat it like a change to the routes themselves.
<!-- /only -->

## Summary

- A router can hear about one prefix from several sources, and it can't compare their metrics because the units differ. It ranks the sources by a trust score, and the lowest score wins.
- Selection always runs in the same order: longest prefix first, then distance or preference between sources, then the metric.
- The score is called administrative distance or route preference, depending on the vendor. It is local to each router and never travels in routing updates.
- The two edge routers ranked OSPF and eBGP the other way round, so each direction took a different path. You made the rankings agree and the path became symmetric.
- A static route at its default score beats a healthy OSPF route, so one forgotten static can move traffic without any error.
- A floating static has a score higher than every dynamic source. It waits in the RIB and is used only when the others are gone.
- Losing routes stay in the RIB, so the next best one is promoted as soon as the winner is withdrawn.
- A static route covers one direction on one router. In the last test the backup was active, but replies had no route back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Longest-prefix match (LPM) | the rule that the most specific matching prefix always wins | Three steps, always in this order |
| Administrative distance or route preference | the trust score from 0 to 255 that ranks sources for the same prefix; the lowest wins | One prefix, several sources |
| Metric | a protocol's own measure, compared only after distance or preference | Three steps, always in this order |
| Routing Information Base (RIB) | the router's list of everything it has learned, losers included | The losers wait in line |
| Forwarding Information Base (FIB) | the table the router forwards with, which holds only the winners | Three steps, always in this order |
| Equal-Cost Multi-Path (ECMP) | installing equal-cost paths from one source together | Three steps, always in this order |
| Floating static route | a static route ranked below every dynamic source, so it acts as a backup | The losers wait in line |
| Asymmetric path | packets leaving on one road and returning on another | Part 1 — Two routers, two opinions |

## Verify

<!-- only: srl -->
```console
labctl check routing-route-selection
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check routing-route-selection-frr
```
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Your network mixes SR Linux and FRR routers in one OSPF area, with BGP at the edges. Write the
<!-- /only -->
<!-- only: frr -->
1. Your network mixes Junos and FRR routers in one OSPF area, with BGP at the edges. Write the
<!-- /only -->
   one-line rule for preferences you'd put in the design document, and say which routers need
   configuration to follow it.
2. The floating static in Part 3 failed because the way back was missing. Design a backup for the
   south path that works in both directions. Is a pair of statics, BGP alone, or something like
   Bidirectional Forwarding Detection (BFD) on the BGP session the better answer, and why?
3. Someone proposes raising OSPF's distance on every FRR router to 250 "so BGP always wins". What
   breaks first: reachability to router loopbacks, the BGP sessions themselves, or something else?

## Reference

- [FRR 10.4 `zebra/zebra_rib.c`, `rib_choose_best()`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_rib.c): local, then connected, then lower distance, then lower metric at equal distance (Going deeper: how FRR's zebra picks)
<!-- only: srl -->
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C): an interface's output cost must be greater than zero (Going deeper: how FRR's zebra picks); default HelloInterval 10 s, RouterDeadInterval four hellos (timing fold)
<!-- /only -->
- [RFC 1812 §5.2.4.3](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.3): how a router picks a next hop: longest match first, then policy between sources (Concepts, Parts 1–3); [§5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.4): administrative preference as that policy (Concepts); [§4.3.2.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.4): an ICMP message's source address is that of the interface it is sent out of (Part 1 traceroutes)
- [Cisco: What is administrative distance](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html): default distances (connected 0, static 1, eBGP 20, OSPF 110, iBGP 200) and the floating static (Parts 1–2)
- [Juniper: default route preference values](https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/reference/general/routing-protocols-default-route-preference-values.html): static 5, OSPF internal 10, OSPF external 150, BGP 170 (Part 1)
- [Juniper: static routes](https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html): static preference 5 and changing it (Part 2)
<!-- only: srl -->
- [SR Linux 25.7: network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): static routes and their preference in the route table (Part 2)
<!-- /only -->
<!-- only: frr -->
- [FRR: OSPFv2 `distance`](https://docs.frrouting.org/en/latest/ospfd.html): administrative distance for OSPF routes (Part 1)
<!-- /only -->
- [FRR: BGP `distance bgp`](https://docs.frrouting.org/en/latest/bgp.html): administrative distance for external, internal and local BGP routes (Task 1)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): static route distance (Part 2)
- [RFC 2328 §16](https://www.rfc-editor.org/rfc/rfc2328.html#section-16) and [RFC 4271 §9.1, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): OSPF path-type order; BGP decision process and the suggested 90 s Hold Time (tie-break and timing folds)
- [FRR source, `bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): default hold time 180 s, keepalive 60 s (timing fold)
- [FRR: BGP distance (1-255) A.B.C.D/M](https://docs.frrouting.org/en/latest/bgp.html): sets the distance for a particular route (backdoor fold)
- [Cisco IOS BGP Command Reference, M through N](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html): lists the `network ... backdoor` command (backdoor fold)
<!-- only: frr -->
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C): default HelloInterval 10 s, RouterDeadInterval four hellos (timing fold)
<!-- /only -->
- F. Baker (editor), [RFC 1812 §5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.4), June 1995: administrative preference as one suggested mechanism, and its warning about routing loops (Introduction; Concepts: a suggestion, with a warning attached)
