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

When multiple routes cover a destination Internet Protocol (IP) address, Request for Comments (RFC) 1812 §5.2.4.3 applies three rules in strict order:

1. **Longest-Prefix Match (LPM):** the most specific prefix (most matching mask bits) *always* wins, regardless of which protocol learned it. A `/25` from BGP always beats a `/24` from a static route.
2. **Administrative Distance (AD) / Route Preference:** breaks ties **only** between different sources advertising the **exact same prefix and mask**.
3. **Protocol metric:** breaks ties only when multiple routes for the same prefix come from the *same* source (for example, two OSPF paths). Equal-cost winners install together as Equal-Cost Multi-Path (ECMP).

**Worked example.** Suppose an FRR router knows three routes covering `198.51.100.12`: a static route `198.51.100.0/24` (AD `1`), an OSPF route `198.51.100.0/25` (AD `110`), and an eBGP route `198.51.100.0/25` (AD `20`). Step 1 (LPM) eliminates the `/24` immediately because `/25` matches 25 bits instead of 24—static AD `1` is never even compared. Step 2 compares the two `/25` routes: eBGP's AD `20` beats OSPF's AD `110`, so the eBGP `/25` enters the Forwarding Information Base (FIB).

```mermaid
flowchart TD
  A["Packet to 198.51.100.12"] --> B["1. Longest prefix match"]
  B --> C["2. Lowest administrative distance"]
  C --> D["3. Best protocol metric"]
  D --> E["Install in FIB (ties: ECMP)"]
```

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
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
via `10.0.1.1`, north. The BGP route is still known: it's in BGP's own table as `Valid` but not
`Used`, because preference `170` lost to `10`. `r4` lists both routes for `192.168.1.0/24` and
picks BGP (`distance 20`) over OSPF (`distance 110`), so it sends south.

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
  - {path: [h1, r1, r2, r4, h2], label: "echo request (north)", color: "#e8590c", at: 0}
  - {path: [h2, r4, r3, r1, h1], label: "echo reply (south)", color: "#c2255c", at: 3}
```

The traceroutes show it, once you know how to read them. From `h1`, hop 2 is `10.0.1.1` (north),
but hop 3 is `10.0.4.1`, `r4`'s *south* address. A router answers a traceroute from the interface
it sends the answer out of, and `r4` sends everything for `192.168.1.0/24` south. From `h2`, hop 2
is `10.0.4.0` (south) and hop 3 is `10.0.1.0`, `r1`'s north address, for the same reason.

That's an **asymmetric** path. It works here, but it doubles the places a fault can hide, a
firewall that sees only one direction drops the session, and your "north is primary" plan is
half true.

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

The static route (Pref `5`) is now active and the OSPF route (Pref `10`) is listed as inactive.
`h1`'s traceroute goes through `10.0.2.1`, south, over the expensive carrier, and nothing is broken
to tell you so. OSPF is still healthy; it simply lost the ranking. The replies still come back
north (`r4` doesn't know about `r1`'s static), so you've made the path asymmetric again.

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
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
  - {path: [h1, r1, r2, r4, h2], label: "OSPF route (pref 10)", color: "#e8590c", at: 0}
  - {from: r2, to: r4, label: "link down", color: "#c92a2a", at: 2.5}
  - {path: [h1, r1, r3, r4, h2], label: "BGP route (pref 170)", color: "#e8590c", at: 4}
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

Once the link and the session are back (give OSPF up to a minute to reform), OSPF wins again,
because preferences are compared every time the set of routes changes.

## Implementation notes

- **Where the losing routes live.** FRR's `show ip route` lists every source for a prefix, with
  `>` on the winner. SR Linux's route table listed the OSPF route and the inactive static, while
  the losing BGP path stayed in BGP's own table (`Valid`, not `Used`). When debugging on SR Linux,
  look in both.
- **Two OSPF kinds, two numbers.** SR Linux and Junos rank OSPF routes from inside the network
  (10) apart from routes imported from elsewhere (OSPF external, 150). FRR gives every OSPF route
  110 unless you set `distance ospf external`.
- **Maximum Transmission Unit (MTU).** `r2`'s link to `r1` is set to a 1500-byte MTU at boot (see `exec` in `lab.yaml`). FRR's
  default is 9500, SR Linux's Internet Protocol (IP) MTU is 1500, and OSPF refuses to form an adjacency until they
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

- [RFC 1812 §5.2.4.3](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.4.3): how a router picks a next hop: longest match first, then policy between sources (Parts 1–3)
- [Cisco: What is administrative distance](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html): default distances (connected 0, static 1, eBGP 20, OSPF 110, iBGP 200) and the floating static (Parts 1–2)
- [Juniper: default route preference values](https://juniper.net/documentation/en_US/junos12.2/topics/reference/general/routing-protocols-default-route-preference-values.html): static 5, OSPF internal 10, OSPF external 150, BGP 170 (Part 1)
- [Juniper: static routes](https://www.juniper.net/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html): static preference 5 and changing it (Part 2)
- [SR Linux 25.7: network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): static routes and their preference in the route table (Part 2)
- [FRR: BGP `distance bgp`](https://docs.frrouting.org/en/latest/bgp.html): administrative distance for external, internal and local BGP routes (Task 1)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): static route distance (Part 2)
