# Route selection: the same prefix from three sources

## Before you start

- `routing-static`: route tables, longest-prefix match, static routes and next-hop groups.
- `routing-vrrp` comes before this lab in the course, but nothing here depends on it.
- You don't need to know Open Shortest Path First (OSPF) or Border Gateway Protocol (BGP) yet. Here they are just two sources of routes; their own modules explain how they work.

## Scenario

Your company has two offices, west (`h1`, `192.168.1.0/24`) and east (`h2`, `192.168.2.0/24`), and
two ways between them. The **north** path through `r2` is your own fiber, running OSPF. The **south** path through `r3` is a carrier's network, which talks BGP to you. Each company running BGP is an Autonomous System (AS) with its own
number. The plan says: north is primary, south is the backup.

Your edge routers come from different vendors: `r1` in the west is Nokia SR Linux, `r4` in the
east is FRRouting (FRR). Both hear about the other office's Local Area Network (LAN) from OSPF *and* from BGP. Users
say the link "works, but traceroutes look weird". Your job: find out which route each router
picked and why, make them agree, and add a static backup that stays out of the way until it's
needed.

| Node | Role | Addresses |
|---|---|---|
| `h1` | west office host | eth1 `192.168.1.10/24`, gateway `.1` |
| `r1` | west edge, SR Linux, AS 65001 | e1-1 `10.0.1.0/31` → r2 (OSPF), e1-2 `10.0.2.0/31` → r3 (eBGP), e1-3 `192.168.1.1/24`, system0 `10.255.0.1/32` |
| `r2` | north, FRR, OSPF only | eth1 `10.0.1.1/31`, eth2 `10.0.3.0/31`, lo `10.255.0.2/32` |
| `r3` | south carrier, FRR, AS 65003, BGP only | eth1 `10.0.2.1/31`, eth2 `10.0.4.0/31`, lo `10.255.0.3/32` |
| `r4` | east edge, FRR, AS 65004 | eth1 `10.0.3.1/31` → r2 (OSPF), eth2 `10.0.4.1/31` → r3 (eBGP), eth3 `192.168.2.1/24`, lo `10.255.0.4/32` |
| `h2` | east office host | eth1 `192.168.2.10/24`, gateway `.1` |

## Concepts for this lab

If you want the full background on first-hop redundancy, route preference, and redistribution, read `routing-reading-gateway-and-route-choice`. Everything you need for this lab is taught here.

### Why routers need a trustworthiness score

A production edge router often hears the exact same destination prefix from multiple sources at once—for example, an internal fiber running Open Shortest Path First (OSPF), a carrier link running external Border Gateway Protocol (eBGP), and an emergency static route typed by an operator. The router cannot compare OSPF's bandwidth cost (`36`) against BGP's Autonomous System (AS)-path length (`2 hops`) because those numbers measure completely different things. Instead, the router ranks the **sources themselves** using a local trustworthiness score (`0–255`, lowest wins), called **Administrative Distance (AD)** on FRRouting (FRR) and Cisco Internetwork Operating System (IOS), and **route preference** on Nokia SR Linux and Juniper Junos.

### The three-step route selection hierarchy

When multiple routes cover a destination Internet Protocol (IP) address, routers apply three rules in strict order. Request for Comments (RFC) 1812 §5.2.4.3 lists the same pruning (longest match, then best metric within one protocol, then "vendor policy"), and its §5.2.4.4 suggests administrative preference as that policy:

1. **Longest-Prefix Match (LPM):** the most specific prefix (most matching mask bits) *always* wins, regardless of which protocol learned it. A `/25` from BGP always beats a `/24` from a static route.
2. **Administrative Distance (AD) / Route Preference:** breaks ties **only** between different sources advertising the **exact same prefix and mask**.
3. **Protocol metric:** breaks ties between routes for the same prefix with the same distance, almost always routes from the *same* source (for example, two OSPF paths). Equal-cost paths from one source install together as Equal-Cost Multi-Path (ECMP). Two *different* sources only reach this step if someone gave them the same distance; how FRR handles that is in the fold below.

**Worked example.** Suppose an FRR router knows three routes covering `198.51.100.12`: a static route `198.51.100.0/24` (AD `1`), an OSPF route `198.51.100.0/25` (AD `110`), and an eBGP route `198.51.100.0/25` (AD `20`). Step 1 (LPM) eliminates the `/24` immediately because `/25` matches 25 bits instead of 24—static AD `1` is never even compared. Step 2 compares the two `/25` routes: eBGP's AD `20` beats OSPF's AD `110`, so the eBGP `/25` enters the Forwarding Information Base (FIB).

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
- **BGP** (RFC 4271 §9.1, plus vendor steps) runs a long list until one path is left: highest local preference, then shortest AS path, then lowest origin type, then lowest Multi-Exit Discriminator (MED) from the same neighbouring AS, then eBGP over iBGP, then the lowest Interior Gateway Protocol (IGP) cost to the next hop, then tie-breaks such as the lowest router ID. Only BGP's single best path (or several, with multipath enabled) is offered to the Routing Information Base (RIB).

That last point matters when you read this lab's outputs. BGP's own table can call a path `best` while the RIB uses OSPF: BGP chose a winner *among BGP paths*, then lost to OSPF on distance one level up. Two tables, two decisions.

</details>


<details class="deeper"><summary>Going deeper: how FRR's zebra actually picks the winner</summary>

On FRR, the decision is made by **zebra**, the daemon that holds the RIB for `r2`, `r3` and `r4`. Every
routing daemon (ospfd, bgpd, staticd) hands zebra its best route for a prefix, and zebra compares
the candidates two at a time in `rib_choose_best()` (FRR 10.4, `zebra/zebra_rib.c`):

1. A **local** route (the router's own address) beats everything, then a **connected** route (the
   subnet on an interface) beats every other type, whatever its distance. No static route can
   override a directly attached subnet.
2. Otherwise, the **lower distance** wins.
3. At **equal distance**, the **lower metric** wins, even between different protocols. Give a
   static route distance 110 on `r4` and it ties with OSPF's 110; the static's metric is 0, and an
   OSPF route's metric is a sum of interface costs, each greater than zero (RFC 2328 §C.3), so the
   static wins.
4. At equal distance *and* metric, nothing you configure decides: the winner is whichever
   candidate zebra compared last. That's why equal distances across protocols are a design smell.

Only the winner is marked selected (`best` in `show ip route`), and only it is programmed into the
Linux kernel's forwarding table, where the leading `*` confirms it. The losers stay in zebra's RIB,
which is how a withdrawal promotes the next candidate without any protocol re-sending anything.

</details>

### Local scope and multi-vendor defaults

AD and route preference are **strictly local to each router**—they are never advertised in OSPF or BGP updates. Because vendors disagree on whether internal routing or external peering is more trustworthy, their default tables invert OSPF and eBGP:

| Route source | SR Linux / Junos preference | FRR / Cisco Internetwork Operating System (IOS) distance |
|---|---|---|
| Connected / local | 0 | 0 |
| Static | 5 | 1 |
| OSPF internal (intra/inter-area) | 10 | 110 |
| OSPF external | 150 | 110 |
| eBGP | 170 | 20 |
| internal BGP (iBGP) | 170 | 200 |

Juniper and SR Linux rank OSPF (`10`) ahead of eBGP (`170`) on the theory that an Interior Gateway Protocol (IGP) you operate yourself knows your internal topology best. Cisco and FRR rank eBGP (`20`) ahead of OSPF (`110`) on the theory that a route received directly from an external neighbor is authoritative while an internal copy may be a redistributed echo.

In a mixed-vendor network, that mismatch produces **asymmetric routing**: packets leave along one transit path and return along another. Stateful firewalls sitting on only one path drop asymmetric Transmission Control Protocol (TCP) sessions, and faults become twice as hard to isolate. You spot asymmetry directly in `traceroute` because routers source Internet Control Message Protocol (ICMP) Time Exceeded replies from the outgoing interface toward the probe's source (RFC 1812 §4.3.2.4), revealing the return path's interface IP.

### RIB priority queue, floating statics, and failover cascades

Every candidate route stays in the Routing Information Base (RIB), forming a priority queue for that prefix. If the winning source withdraws its route, the RIB automatically promotes the next-best candidate into the FIB with no manual action:

```mermaid
flowchart LR
  A["1. OSPF (pref 10)<br/>Active in FIB"] -. "link fails" .-> B["2. eBGP (pref 170)<br/>Promoted to FIB"]
  B -. "session drops" .-> C["3. Floating static (pref 200)<br/>Promoted to FIB"]
```

- **Floating static route:** a static route given a preference or distance **higher** than every dynamic protocol (for example, `200` on SR Linux above BGP's `170`, or `250` on FRR/Cisco above iBGP's `200`). It sits inactive (`Active: False`) until all dynamic routes vanish.
- **Unidirectional limit:** a static route only steers packets leaving the router where it is configured. If the remote side has no matching return route after a failure, packets arrive at the destination and replies are silently dropped.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `Active: True / False` (SR Linux `route-table`) | Whether this RIB candidate won selection and is installed in the FIB |
| `Pref` / `Metric` (SR Linux `route-table`) | Route preference (lowest wins across sources) and protocol metric |
| `Valid` vs `Used` (SR Linux `bgp routes`) | `Valid` means BGP can use the next hop; `Used` is false when another protocol with better preference won the RIB |
| `distance 110, metric 20, best` (FRR `show ip route`) | AD, protocol metric, and `best` marking the winning RIB candidate |
| `* 10.0.3.0, via eth1` (FRR `show ip route`) | Leading `*` confirms the next hop is programmed into the Linux kernel FIB |

## Part 1 — Two routers, two opinions

### The idea

A router can learn the same prefix from several places at once: a static route someone typed, an
OSPF neighbor, a BGP neighbor. It can install only one of them (or several equal ones) in its
forwarding table, so it needs a way to choose.

It can't compare the protocols' own metrics. OSPF says "cost 36", BGP says "two networks away":
that's like comparing a price in dollars with a distance in miles. So the router asks a simpler
question first: **how much do I trust this source?** Every source has a fixed rank, and the lowest
number wins. Cisco and FRR call it **administrative distance**; SR Linux and Juniper call it
**route preference**. It's the same idea.

```mermaid
flowchart TD
  A["several routes for the destination"] --> B["1. longest prefix wins (/25 beats /24)"]
  B --> C{"same prefix length, different sources?"}
  C -->|yes| D["2. lowest preference / distance wins"]
  C -->|no| E["3. same source: that protocol's own metric decides"]
```

Preference only ever breaks ties between routes for the **same prefix**. A `/25` from the least
trusted source still beats a `/24` from the most trusted one (`routing-static`).

### See it happen

**Predict:** `r1` and `r4` each have an OSPF route north and a BGP route south for the other
office. Will traffic from `h1` to `h2` take the same path as the replies?

```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
```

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

The two routers disagree. `r1`'s route table has the OSPF route (`ospfv2`, Pref `10`) active,
via `10.0.1.1`, north. The BGP route is still known: it's in BGP's own table as `Path 2`, from
`neighbor 10.0.2.1` with AS path `[65003, 65004]`, marked `Valid` but not `Used`, because preference `170` lost to `10`.
`Path 1`, from `neighbor 0.0.0.0`, is not learned from any peer: a route source of `0.0.0.0` means local,
and it matches the active OSPF route (same next hop `10.0.1.1`, `MED is 36` like the OSPF metric `36`). `Path 1 was advertised to: [ ]`: the export policy sends it nowhere. `r4` lists both routes for `192.168.1.0/24` and
picks BGP (`distance 20`) over OSPF (`distance 110`), so it sends south.

```show
title: Two candidates, two rankings
text: r1 and r4 each hear the other office's LAN from OSPF (north) and eBGP (south).
tables:
  "r1 (SR Linux): 192.168.2.0/24":
    columns: [source, via, preference, active]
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

The defaults differ by vendor:

| Source | SR Linux / Junos preference | FRR / Cisco distance |
|---|---|---|
| connected | 0 | 0 |
| static | 5 | 1 |
| OSPF (inside the area) | 10 | 110 |
| external BGP (eBGP) | 170 | 20 |
| internal BGP (iBGP) | 170 | 200 |

Both are reasonable. Juniper-style ranking says "any routing protocol you run inside your network
knows your network better than BGP". Cisco-style ranking says "a route a neighbor network handed
you over eBGP is the real thing, and an internal copy of it is probably a redistributed echo". In
a one-vendor network you'd never notice. In a mixed one, the same prefix can win differently on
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

The traceroutes show it, once you know how to read them. From `h1`, hop 2 is `10.0.1.1` (north),
but hop 3 is `10.0.4.1`, `r4`'s *south* address. A router answers a traceroute from the interface
it sends the answer out of, and `r4` sends everything for `192.168.1.0/24` south. From `h2`, hop 2
is `10.0.4.0` (south) and hop 3 is `10.0.1.0`, `r1`'s north address, for the same reason.

That's an **asymmetric** path. It works here, but it doubles the places a fault can hide, a
firewall that sees only one direction drops the session, and your "north is primary" plan is
half true.

```show
title: Why hop 3 is r4's south address
text: traceroute from h1 to h2 before Task 1.
simulate:
  - caption: The TTL-3 probe goes north and expires on r4, arriving on eth1 (10.0.3.1).
    send: [{path: [h1, r1, r2, r4], label: "TTL 3", color: "#e8590c"}]
  - caption: r4's route for 192.168.1.0/24 egresses eth2 (south), so its Time Exceeded carries source address 10.0.4.1, the south interface.
    send: [{path: [r4, r3, r1, h1], label: Time Exceeded, color: "#1c7ed6", pdu: {proto: ICMP Time Exceeded, Type/Code: 11 / 0, Source IP: "10.0.4.1", Destination IP: "192.168.1.10"}, tag: [Source IP]}]
```

**Task 1.** Make `r4` rank eBGP like SR Linux does (170), so OSPF wins in both directions and BGP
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

You could have fixed it on the other side instead, making SR Linux trust eBGP more
(`protocols bgp preference ebgp`). Which router you change doesn't matter. What matters is that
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

<details class="deeper"><summary>Going deeper: when eBGP's low distance hurts, the backdoor problem</summary>

The Cisco-style ranking has a well-known trap. Suppose two sites of one company are linked both by their own fibre, running OSPF, and through a carrier, over eBGP. Each site's prefix arrives at the other via OSPF (110) *and* via eBGP (20). eBGP wins, so traffic between your own sites goes out through the carrier even though your fibre is up: exactly the asymmetry in this lab.

There are three standard ways to fix it, and they work at different scopes:

- **Change the distance for the whole protocol**, as in Task 1. Simple, but it applies to every BGP route, including real Internet routes, where you may have wanted eBGP to win.
- **Change it for one prefix.** Cisco IOS's `network ... backdoor` statement marks a prefix learned over eBGP as a "backdoor" and gives it distance 200, so the IGP wins for that prefix only.
- **Don't accept the prefix over eBGP at all**, with an inbound filter. Then the carrier path can't serve as a backup for it, which may or may not be what you want.

Whichever you choose, the decision belongs in the network's design document, so every router, and every engineer, ranks sources the same way.

</details>

## Part 2 — Why a static route beats OSPF

### The idea

A static route has the lowest preference of any learned route: 5 on SR Linux and Junos, 1 on FRR
and Cisco. Only connected routes rank higher. The reasoning: a person typed it on purpose, for
this exact router, so it should override anything a protocol works out by itself.

That's useful, and also how a single forgotten line takes over a network.

### See it happen

During a maintenance window last year, someone sent the east office south "for an hour" with a
static route on `r1`. **Predict:** what happens to `h1`'s traffic the moment it's committed, even
though OSPF is healthy?

```on:r1
enter candidate
set / network-instance default next-hop-groups group via-r3 admin-state enable
set / network-instance default next-hop-groups group via-r3 nexthop 1 ip-address 10.0.2.1
set / network-instance default static-routes route 192.168.2.0/24 admin-state enable
set / network-instance default static-routes route 192.168.2.0/24 next-hop-group via-r3
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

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

The static route (Pref `5`) is now active and the OSPF route (Pref `10`) is listed as inactive.
`h1`'s traceroute goes through `10.0.2.1`, south, over the expensive carrier, and nothing is broken
to tell you so. OSPF is still healthy; it simply lost the ranking. The replies still come back
north (`r4` doesn't know about `r1`'s static), so you've made the path asymmetric again.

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

**Task 2.** Keep the static, but make it a **floating static**: give it a preference higher than
every dynamic route for the prefix, so it sits in the table unused and "floats up" only when OSPF
and BGP are both gone. On SR Linux that's above BGP's 170:

```on:r1
enter candidate
set / network-instance default static-routes route 192.168.2.0/24 preference 200
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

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

OSPF is active again and the static shows `Active False`, Pref `200`. The traceroute is back on
`10.0.1.1`. The route is the same; only its rank changed, so it went from "overrides everything"
to "last in line". In `routing-static` you built a floating static against another static
route; this one floats beneath two routing protocols, which is how it's used in practice.

Pick the number with every vendor in mind: on FRR or Cisco, iBGP is also 200, so a floating
static at 200 would tie with it there. Many networks use 250 for backup statics for that reason.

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

First event, from your own shell (not a router's command line):

```console
labctl link routing-route-selection r2:eth2 down
```

```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```bash on:h1
ping -c3 -W1 192.168.2.10
```

Second event: shut `r1`'s BGP session to `r3`.

```on:r1
enter candidate
set / network-instance default protocols bgp neighbor 10.0.2.1 admin-state disable
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 -m4 192.168.2.10
```

```on:r4
show ip route 192.168.1.0/24
```

Put everything back:

```on:r1
enter candidate
set / network-instance default protocols bgp neighbor 10.0.2.1 admin-state enable
commit now
```

```console
labctl link routing-route-selection r2:eth2 up
```

### What happened

After the cable pull, OSPF on `r1` loses the north route within a few seconds and the BGP route
(Pref `170`) becomes active; pings keep working, now through `r3`. With BGP shut too, the static
(Pref `200`) floats up and becomes active. Exactly as designed.

And yet the ping fails: `100% packet loss`, and the traceroute dies after the first hop. `r1` is
sending correctly, but look at `r4`: `% Network not in table`. With OSPF and BGP both gone, `r4`
has no route back to `192.168.1.0/24`, and neither does `r3`, which learned it from `r1` over
the session you just shut. **A static route only covers one direction, on one router.** The
backup needs a matching route on every router on the way back, or a dynamic protocol that still
works.

```mermaid
flowchart TD
  O["OSPF, pref 10: active"] -->|"r2–r4 link fails"| B["BGP, pref 170: active"]
  B -->|"BGP session drops"| S["static, pref 200: active"]
  S --> R["…but r4 has no route back"]
```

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

Once the link and the session are back (give OSPF up to a minute to reform), OSPF wins again,
because preferences are compared every time the set of routes changes.

<details class="deeper"><summary>Going deeper: how fast each step of the cascade really is</summary>

Each promotion in the queue happens only when the router *notices* the higher-ranked route is gone, and each source notices at a different speed:

| Event | How it's noticed | Typical time |
|---|---|---|
| A link fails with loss of carrier | The interface goes down; routes using it are withdrawn at once | Fast, but platform dependent: carrier-detection delay, any configured carrier delay, and how many routes must be rewritten |
| An OSPF neighbour dies silently (carrier stays up) | Hellos stop; the dead interval expires | 40 s by default on Ethernet (hello 10 s) |
| A BGP session is shut by an operator | A NOTIFICATION message (Cease) closes it at once | As soon as the message arrives, plus the time to withdraw that peer's routes, which grows with how many it sent |
| A BGP neighbour dies silently | Keepalives stop; the hold timer expires | 180 s on FRR (its default); RFC 4271 §10 suggests 90 s, and other implementations differ |
| Any of the silent failures, with Bidirectional Forwarding Detection (BFD) | BFD detection time (interval × multiplier), then the client is told | Set by the configured timers: 900 ms with FRR's default 300 ms × 3 (`routing-bfd`) |

The lab's two events were both the fast kind: a cable pull and an administrative shutdown. A real carrier failure is often the slow kind, which is why a backup design that depends on BGP noticing a dead peer usually adds BFD to the session. And after every withdrawal the far end has to converge too: a route that's promoted on `r1` helps only once `r4` and every router between them have a route back.

</details>

## Implementation notes

- **Where the losing routes live.** FRR's `show ip route` lists every source for a prefix, with
  `>` on the winner. SR Linux's route table listed the OSPF route and the inactive static, while
  the losing BGP path stayed in BGP's own table (`Valid`, not `Used`). When debugging on SR Linux,
  look in both.
- **Two OSPF kinds, two numbers.** SR Linux and Junos rank OSPF routes from inside the network
  (10) apart from routes imported from elsewhere (OSPF external, 150). FRR gives every OSPF route
  110 unless you set `distance ospf external`.
- **Maximum Transmission Unit (MTU).** `r2`'s link to `r1` is set to a 1500-byte MTU at boot (see `exec` in `lab.yaml`). The
  container interfaces default to 9500 bytes (containerlab's default), SR Linux's Internet Protocol (IP) MTU is 1500, and OSPF refuses to form an adjacency until they
  match. The OSPF module explains why.
- **Changing distance is immediate.** FRR re-ran selection as soon as `distance bgp` changed, with
  no session reset. Changing a preference changes forwarding at once, so treat it like a change to
  the routes themselves.

## Verify

```console
labctl check routing-route-selection
```

## Further consideration

1. Your network mixes SR Linux and FRR routers in one OSPF area, with BGP at the edges. Write the
   one-line rule for preferences you'd put in the design document, and say which routers need
   configuration to follow it.
2. The floating static in Part 3 failed because the way back was missing. Design a backup for the
   south path that works in both directions. Is a pair of statics, BGP alone, or something like
   Bidirectional Forwarding Detection (BFD) on the BGP session the better answer, and why?
3. Someone proposes raising OSPF's distance on every FRR router to 250 "so BGP always wins". What
   breaks first: reachability to router loopbacks, the BGP sessions themselves, or something else?

## Reference

- [FRR 10.4 `zebra/zebra_rib.c`, `rib_choose_best()`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_rib.c): local, then connected, then lower distance, then lower metric at equal distance (Going deeper: how FRR's zebra picks)
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328#appendix-C.3): an interface's output cost must be greater than zero (Going deeper: how FRR's zebra picks)
- [RFC 1812 §5.2.4.3](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.4.3): how a router picks a next hop: longest match first, then policy between sources (Parts 1–3)
- [Cisco: What is administrative distance](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html): default distances (connected 0, static 1, eBGP 20, OSPF 110, iBGP 200) and the floating static (Parts 1–2)
- [Juniper: default route preference values](https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/reference/general/routing-protocols-default-route-preference-values.html): static 5, OSPF internal 10, OSPF external 150, BGP 170 (Part 1)
- [Juniper: static routes](https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html): static preference 5 and changing it (Part 2)
- [SR Linux 25.7: network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): static routes and their preference in the route table (Part 2)
- [FRR: BGP `distance bgp`](https://docs.frrouting.org/en/latest/bgp.html): administrative distance for external, internal and local BGP routes (Task 1)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): static route distance (Part 2)
- [RFC 2328 §16](https://www.rfc-editor.org/rfc/rfc2328#section-16) and [RFC 4271 §9.1, §10](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): OSPF path-type order; BGP decision process and the suggested 90 s Hold Time (tie-break and timing folds)
- [FRR source, `bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): default hold time 180 s, keepalive 60 s (timing fold)
- [Cisco Community: What is the BGP backdoor feature](https://community.cisco.com/t5/networking-knowledge-base/what-is-the-bgp-backdoor-feature/ta-p/3154898): `network ... backdoor` sets the eBGP route's distance to 200 (backdoor fold)
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328#appendix-C.3): default HelloInterval 10 s, RouterDeadInterval four hellos (timing fold)
