# Redistribution without loops

## Before you start

- `routing-route-selection-frr`: administrative distance, and why a router trusts some sources more than others. It's the key to Part 2.
- `ospf-adjacencies-frr` helps, but you don't need to know how Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS) work inside. Here each is a source of routes, run by a different team.

## Scenario

Your company bought another one. Your west office runs OSPF; theirs, in
the east, runs IS-IS. Nobody wants to renumber or move
everything to one protocol this year, so two **border routers**, `r2` (north) and `r3` (south),
run both protocols and copy routes from one to the other. That copying is **redistribution**.

Today only `r2` redistributes, both ways, and everything works. The change on your desk adds `r3`
as a second redistribution point, "for redundancy". Your job: make that change, find out what it
breaks, and fix it so either border can fail without the two protocols feeding each other's routes
back in a circle.

| Node | Role | Addresses |
|---|---|---|
| `h1` | west office host | eth1 `192.168.1.10/24`, gateway `.1` |
| `r1` | west router, FRRouting (FRR), OSPF only | eth1 `10.0.1.0/31` → r2, eth2 `10.0.2.0/31` → r3, eth3 `192.168.1.1/24`, lo `10.255.0.1/32` |
| `r2` | border north, FRR, OSPF + IS-IS | eth1 `10.0.1.1/31` (OSPF), eth2 `10.0.3.0/31` (IS-IS), lo `10.255.0.2/32` |
| `r3` | border south, FRR, OSPF + IS-IS | eth1 `10.0.2.1/31` (OSPF), eth2 `10.0.4.0/31` (IS-IS), lo `10.255.0.3/32` |
| `r4` | east router, FRR, IS-IS only | eth1 `10.0.3.1/31` → r2, eth2 `10.0.4.1/31` → r3, eth3 `192.168.2.1/24`, lo `10.255.0.4/32` |
| `h2` | east office host | eth1 `192.168.2.10/24`, gateway `.1` |

## Concepts for this lab

If you want the full background on first-hop redundancy, route preference, and redistribution, read `routing-reading-gateway-and-route-choice`. Everything you need for this lab is taught here.

### How redistribution works: the Routing Information Base (RIB)-only rule and seed metrics

A routing protocol only exchanges routes with peers speaking the same protocol. When two domains run different Interior Gateway Protocols (IGPs)—such as Open Shortest Path First (OSPF) in one company and Intermediate System to Intermediate System (IS-IS) in an acquired company—a border router running both protocols bridges them through **redistribution**. In OSPF terminology, any router injecting routes from another routing domain is an **Autonomous System Boundary Router (ASBR)**.

Two strict rules govern every redistribution point:

1. **RIB-only rule:** a router redistributes **only** routes that are currently **active (`best`) in its own Routing Information Base (RIB)** for the source protocol (Cisco Internetwork Operating System (IOS) also copies the connected networks the source protocol is enabled on). Backup routes sitting inactive in a protocol's database are never redistributed.
2. **Metric translation (seed metric):** OSPF bandwidth costs and IS-IS interface metrics are incompatible, so the original cost is discarded at the boundary and replaced by a **seed metric**. In FRRouting (FRR), routes redistributed into OSPF enter as **Type 5 AS-External Link-State Advertisements (LSAs)** (Request for Comments (RFC) 2328 §A.4.5) with default metric `20` and metric type **E2**.

An **E2** (External Type 2) route keeps its seed metric unchanged across the entire OSPF domain, ignoring internal link costs to reach the ASBR. An **E1** (External Type 1) route adds the internal OSPF cost to reach the ASBR onto the seed metric.

**Worked example (E1 vs E2).** Suppose two border routers inject `198.51.100.0/24` with seed metric `20`, and an internal OSPF router sits at internal cost `5` from border A and cost `30` from border B. As E2 routes, both advertise external metric `20` (breaking the tie by internal cost to the ASBR only when external metrics match); as E1 routes, border A's total cost is `25` while border B's is `50`, so even if border B had seed metric `10`, border A (`5 + 20 = 25`) would still beat border B (`30 + 10 = 40`).

```figure
type: header
title: OSPF AS-External LSA, type 5
note: "Layout from RFC 2328 §A.4.5."
fields:
  - {name: LSA Header, bits: 160, about: "The 20-byte header shared by all LSAs (age, options, type 5, link state ID, advertising router, sequence number, checksum, length)"}
  - {name: Network Mask, bits: 32, about: "Mask of the external route's prefix"}
  - {name: E, bits: 1, highlight: true, about: "External metric type: 1 = E2 (metric is not changed inside OSPF), 0 = E1"}
  - {name: Reserved, short: Rsv, bits: 7, about: "Zero"}
  - {name: Metric, bits: 24, highlight: true, about: "The route's metric as seeded by the redistributing router"}
  - {name: Forwarding Address, short: Fwd Address, bits: 32, about: "Where traffic should be sent (0.0.0.0 = send to the advertising router)"}
  - {name: External Route Tag, short: Route Tag, bits: 32, about: "Opaque value for route policy; OSPF does not use it"}
```

<details class="deeper"><summary>Going deeper: what a redistributed route looks like inside each protocol</summary>

**In OSPF**, each redistributed prefix becomes one AS-External LSA (type 5, RFC 2328 §A.4.5), flooded to every area except stub areas (and not-so-stubby areas, RFC 3101). For `192.168.2.0/24` from `r2`, the LSA's Link State ID is `192.168.2.0`, the Advertising Router is `10.255.0.2`, and the body carries:

| Field | Size | Value here | Meaning |
|---|---|---|---|
| Network Mask | 32 bits | `255.255.255.0` | The prefix length |
| E bit | 1 bit | `1` | Type 2: don't add the internal cost |
| Metric | 24 bits | `20` | The seed metric |
| Forwarding Address | 32 bits | `0.0.0.0` | "Send traffic to me, the ASBR" |
| External Route Tag | 32 bits | `0`, later `100` | Free for policy; OSPF never reads it |

A non-zero Forwarding Address tells routers to send the traffic straight to a next hop on a shared segment instead of to the ASBR itself (RFC 2328 §16.4); FRR leaves it zero in this lab because the next hops aren't on OSPF links. Routers in other areas reach the ASBR through a type 4 ASBR-summary LSA, which is why external routes can't be used if the ASBR itself is unreachable.

**In IS-IS**, a redistributed IPv4 prefix is carried in the same Type-Length-Value (TLV) record as internal prefixes, TLV 135, Extended Internet Protocol (IP) Reachability (RFC 5305), with a 32-bit metric and an optional 32-bit **administrative tag** sub-TLV (RFC 5130). With wide metrics there's no separate "external" route type at all; an optional External flag in a later prefix-attributes extension (RFC 7794) marks it if the router supports it. FRR, for its part, has one distance for all IS-IS routes, 115, so redistributed and native IS-IS routes rank the same.

</details>

### Why two-point mutual redistribution causes suboptimal paths and loops

With a single border router, routes cross the boundary once and cannot circle back. Adding a second border router for redundancy creates a closed control-plane loop between the two protocols and triggers two classic failure modes:

- **Suboptimal routing via Administrative Distance (AD) inversion:** on FRR, OSPF has default AD `110` for both internal and external routes, while IS-IS has AD `115`. When border `r2` injects an east IS-IS prefix (`192.168.2.0/24`) into OSPF, border `r3` hears that OSPF external copy with AD `110` and prefers it over its own direct one-hop IS-IS route (AD `115`). Traffic from `r3` detours west through `r1` and `r2` just to reach its neighbor `r4`.
- **Self-sustaining redistribution loop:** because `r3` installed `r2`'s OSPF copy as its active RIB route (satisfying the RIB-only rule for OSPF), `r3`'s `redistribute ospf` command injects `192.168.2.0/24` right back into IS-IS. While the real Local Area Network (LAN) on `r4` is up, `r4`'s connected route (AD `0`) hides the echo. The moment that LAN fails, `r2` learns `r3`'s IS-IS echo and keeps advertising the OSPF copy, while `r3` keeps using `r2`'s OSPF copy and advertising the IS-IS echo. Packets circle (`r1 → r2 → r4 → r3 → r1`) until Time to Live (TTL) reaches `0`.

```mermaid
flowchart LR
  R2["r2 (IS-IS → OSPF)"] -->|"OSPF E2 (AD 110)"| R3["r3 (OSPF → IS-IS)"]
  R3 -->|"IS-IS echo (AD 115)"| R2
```

### Defences: route tags, route maps, and external distance

Production networks deploy two complementary defences symmetrically on **every** border router so either border can fail safely:

1. **Route tags + route maps (loop prevention):** every OSPF Type 5 LSA carries a 32-bit **External Route Tag** (RFC 2328 §A.4.5) that Shortest Path First (SPF) ignores but policy can read and write. When redistributing IS-IS into OSPF, a **route map** stamps `tag 100` ("originated in IS-IS"). When redistributing OSPF into IS-IS, a route map denies `match tag 100` in sequence `10` and permits everything else in sequence `20`. Because every route map ends with an **implicit deny**, omitting the final `permit` clause would block all legitimate west prefixes as well.
2. **External AD tuning (optimal pathing):** route tags break the feedback loop, but `r3` would still detour through OSPF (`110`) instead of taking its direct IS-IS link (`115`). Raising OSPF external AD on FRR (`distance ospf external 200`, above IS-IS's `115`) ensures every border prefers native IS-IS routes over OSPF external copies. FRR applies `distance ospf` only when routes are newly installed, so `clear ip ospf process` is required to refresh existing RIB entries.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `AS External Link States` / `Advertising Router: 10.255.0.2` (FRR `show ip ospf database external`) | OSPF Type 5 external LSAs and the Router ID of the ASBR that injected each one |
| `Metric Type: 2`, `Metric: 20` (FRR `ospf database external`) | E2 external route with seed metric 20 |
| `External Route Tag: 100` (FRR `ospf database external`) | 32-bit policy tag stamped by the border's route map |
| `distance 110 ... best` vs `distance 115` (FRR `show ip route`) | Competing OSPF and IS-IS candidates; `best` marks the RIB winner |

## Part 1 — What redistribution copies, and what it loses

### The idea

Each routing protocol keeps its own table and only talks to routers running the same protocol. `r1`
has never heard of IS-IS, and `r4` has never heard of OSPF. A border router running both can take
the routes one protocol installed in its route table and announce them in the other, as if they
were its own.

It's like translating a street map between two languages. The street names come across, but the
notes in the margin ("this road is slow", "this is a shortcut") don't translate, so the translator
writes their own.

```mermaid
flowchart TD
  W["west: OSPF (r1)"] --- B2["r2: OSPF + IS-IS"]
  W --- B3["r3: OSPF + IS-IS"]
  B2 --- E["east: IS-IS (r4)"]
  B3 --- E
```

### How it works

When `r2` redistributes IS-IS into OSPF, it creates one OSPF **external** route per prefix: a
Link-State Advertisement (LSA) of type 5 saying "I, `10.255.0.2`, can reach `192.168.2.0/24`". A
router that injects routes like this is an Autonomous System Boundary Router (ASBR).

Three things change on the way:

| | In IS-IS (on `r4`) | In OSPF (on `r1`) |
|---|---|---|
| metric | IS-IS cost, 10 from `r4` | replaced: FRR's default for a redistributed route is 20 |
| type | an IS-IS route like any other | **external**, type 2 (E2): the metric ignores the cost inside OSPF |
| who to ask | the next router towards `r4` | the ASBR, `r2` |
| preference / distance | IS-IS: 115 on FRR | OSPF external: 110 on FRR (150 on Junos) |

```show
title: r2 translates an IS-IS route into OSPF
text: Before Task 1. Only r2 redistributes.
tables:
  "r2: 192.168.2.0/24":
    columns: [source, metric, distance, active]
    rows: [[IS-IS via r4, "10 (IS-IS)", "115", "yes"]]
  "r1: 192.168.2.0/24":
    columns: [source, metric, distance, via]
    rows: []
simulate:
  - caption: r4 advertises its LAN in IS-IS with cost 10. r2 installs it as an IS-IS route.
    send: [{from: r4, to: r2, label: "IS-IS LSP", color: "#1c7ed6"}]
  - caption: Because the route is active in r2's table, redistribute isis copies it into OSPF as a type 5 LSA with r2 as the ASBR, a fresh metric 20, type E2 and an empty tag.
    send: [{from: r2, to: r1, label: "type 5 LSA", color: "#1c7ed6", pdu: {proto: OSPF Type 5 AS-External LSA, Link State ID: "192.168.2.0", Network mask: "/24", Adv Router: "10.255.0.2", Metric type: E2, Metric: "20", Route Tag: "0"}, tag: [Adv Router, Metric]}]
  - caption: r1 installs it as an OSPF route, metric 20, distance 110, via r2. The IS-IS cost of 10 is gone.
    tables: {"r1: 192.168.2.0/24": {set: [[OSPF external E2, "20", "110", "10.0.1.1 (r2)"]]}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```

The original cost is gone, so OSPF can't tell a near prefix from a far one. That's why you pick
the metric yourself when it matters (`redistribute isis metric 50`).

<details class="deeper"><summary>Going deeper: E1 vs E2, and redistribution into BGP</summary>

An **E2** route's metric stays the same everywhere in the OSPF area: 20 on `r1`, 20 on a router
five hops further. An **E1** route adds the internal cost to reach the ASBR, so routers prefer the
nearer border. You'd choose E1 when two ASBRs inject the same prefix and you want each router to
use the closer one (`redistribute isis metric-type 1`).

Redistribution into the Border Gateway Protocol (BGP) works the same way: the route arrives with
the origin "incomplete" (`?` in the table) because BGP didn't learn it from a BGP neighbor, and
FRR copies the route's metric into the Multi-Exit Discriminator (MED). Nothing on the way
remembers which protocol the route came from, unless you tag it (Part 3).

</details>

### See it happen

**Predict:** `r1` reaches `192.168.2.0/24` through OSPF. Which router will it say the route comes
from, and what will its metric be?

```on:r1
show ip route 192.168.2.0/24
show ip ospf database external
```

```on:r3
show ip ospf database external 192.168.2.0
```

### What happened

`r1` has `192.168.2.0/24` from OSPF, via `10.0.1.1`: north, towards `r2`:

```text
Routing entry for 192.168.2.0/24
  Known via "ospf", distance 110, metric 20, best
  * 10.0.1.1, via eth1, weight 1
```

The metric is `20`, FRR's default for a redistributed route, not anything IS-IS measured. The
database holds one AS-external-LSA per redistributed prefix, all with `Advertising Router:
10.255.0.2`: `192.168.2.0/24`, `r4`'s loopback `10.255.0.4/32` and the far link `10.0.4.0/31`.
`r2`'s own IS-IS link `10.0.3.0/31` isn't there: for `r2` it's a connected route, and
`redistribute isis` copies only routes `r2` learned *from* IS-IS.

On `r3` the same LSA shows `Metric Type: 2 (Larger than any link state path)`, `Metric: 20` and
`External Route Tag: 0`. Remember
that tag field: it's empty for now.

```quiz
question: "r4's LAN has IS-IS cost 10. What metric does r1 see for it in OSPF?"
choices:
  - text: "20, the seed metric r2 assigned when it redistributed the route"
    correct: true
    why: "Metrics don't translate between protocols. The border writes its own (FRR's default is 20)."
  - text: "10, copied across from IS-IS"
    why: "OSPF can't use an IS-IS cost; the border replaces it."
  - text: "20 plus r1's cost to reach r2, because it's an external route"
    why: "That's E1. This route is E2, so the metric is the same everywhere in OSPF."
```

```quiz
question: "r2 knows a prefix from both IS-IS and OSPF, and the OSPF copy is active. Does redistribute isis copy it into OSPF?"
choices:
  - text: "No: only routes active in the router's own route table, under the source protocol, are redistributed"
    correct: true
    why: "redistribute isis copies routes the router actually uses from IS-IS. That rule is what lets Part 2's choice turn into Part 3's loop."
  - text: "Yes: every route IS-IS knows is copied"
    why: "Routes that lost on distance aren't redistributed."
  - text: "Yes, but with metric 0"
    why: "It isn't copied at all."
```

## Part 2 — A second border, and the long way round

### The idea

`r3` sits on both networks, so it knows `192.168.2.0/24` twice: from IS-IS, straight from `r4`, and
from OSPF, as `r2`'s external route. It has to pick one. As in `routing-route-selection-frr`, it
doesn't compare metrics across protocols; it compares how much it trusts each source.

**Predict:** on FRR, OSPF's distance is 110 and IS-IS's is 115. Which way does `r3` send traffic
for the east office: one hop to `r4`, or back through `r1` and `r2`?

```on:r3
show ip route 192.168.2.0/24
```

### What happened

`r3` uses OSPF (`distance 110 … best`, via `10.0.2.0`, which is `r1`). The IS-IS route, one hop
from `r4`, is listed without `best`. Traffic from `r3` for the east office goes west to `r1`, north
to `r2`, and only then east.

```mermaid
flowchart TD
  R3["r3: two routes to 192.168.2.0/24"] --> I["IS-IS, via r4: distance 115"]
  R3 --> O["OSPF external, via r1 → r2: distance 110"]
  O --> W["lower distance wins: the long way"]
```

Distance was designed for one router hearing one prefix from several protocols. It was never
meant to know that the OSPF route is only a copy of the IS-IS one. Nothing is broken yet, but the
path is wrong, and you're about to make it worse.

```show
title: r3 takes the long way round
text: r3 knows 192.168.2.0/24 from IS-IS (r4, one hop) and from r2's OSPF external LSA.
tables:
  "r3: 192.168.2.0/24":
    columns: [source, via, distance, best]
    rows: [[OSPF external, "10.0.2.0 (r1)", "110", "yes"], [IS-IS, "10.0.4.1 (r4)", "115", "no"]]
simulate:
  - caption: FRR ranks OSPF (110) above IS-IS (115), even though the OSPF route is only r2's copy. Traffic from r3 for the east office egresses eth1 toward r1.
    send: [{path: [r3, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: The direct path, one hop out eth2 to r4, sits unused.
    ports: {r3:eth2: {text: "IS-IS route unused", tone: muted}}
```

**Task 1.** Make `r3` a second redistribution point, the same as `r2`:

```on:r3
configure terminal
router ospf
 redistribute isis
exit
router isis east
 redistribute ipv4 ospf level-2
exit
end
```

The new routes take a little while to reach `r4` (about 25 seconds in our run). Look at `r4`, and repeat until `192.168.1.0/24` lists two next hops:

```on:r4
show ip route 192.168.1.0/24
show ip route 192.168.2.0/24
```

### What happened

`r4` now reaches the west office through both borders: two next hops, `10.0.3.0` and `10.0.4.0`.
That part of the change worked.

The second command shows something new: next to its own connected Local Area Network (LAN), `r4` now has an IS-IS route
for `192.168.2.0/24`, its own network. `r3` uses `r2`'s OSPF copy of that prefix, and
`redistribute ospf` copies every OSPF route `r3` uses into IS-IS, so `r3` handed `r4` its own
prefix back. `r4` ignores it, because a connected route (distance 0) beats anything. For now.

```show
title: r3 hands r4 its own prefix back
text: After Task 1, r3 redistributes in both directions too.
tables:
  "r4: 192.168.2.0/24":
    columns: [source, distance, best]
    rows: [[connected eth3, "0", "yes"]]
simulate:
  - caption: r3's active route for 192.168.2.0/24 is OSPF. redistribute ospf copies every OSPF route r3 uses into IS-IS, this one included.
    send: [{from: r3, to: r4, label: "IS-IS: 192.168.2.0/24", color: "#c92a2a"}]
    tables: {"r4: 192.168.2.0/24": {set: [[IS-IS via r3, "115", "no"]]}}
  - caption: r4 ignores the echo for now, because its connected LAN (distance 0) beats it. But the echo no longer depends on the real network.
```

```quiz
question: "On FRR, why does r3 send traffic for the east office back through r1 and r2?"
choices:
  - text: "OSPF's distance 110 beats IS-IS's 115, and distance doesn't know the OSPF route is a copy of the IS-IS one"
    correct: true
    why: "Distance was designed to rank independent sources. Redistribution makes one source a copy of another."
  - text: "The OSPF metric 20 is lower than the IS-IS cost"
    why: "Metrics from different protocols are never compared."
  - text: "Because the r3–r4 link is down"
    why: "The IS-IS route via r4 is present, just not best."
```

```quiz
question: "After Task 1, r4 has an IS-IS route for its own LAN. Why isn't that a problem yet?"
choices:
  - text: "r4's connected route (distance 0) beats it, as long as the LAN is up"
    correct: true
    why: "The echo stays hidden until the real network disappears, which is Part 3."
  - text: "Because IS-IS discards routes for prefixes it originated"
    why: "r4 keeps the route; it just doesn't use it."
  - text: "Because r3's copy has a higher metric"
    why: "The connected route wins on distance; metrics don't come into it."
```

<details class="deeper"><summary>Going deeper: how other protocols and vendors avoid the distance trap</summary>

The trap in this Part exists because FRR, like Cisco, gives OSPF *external* routes the same distance as internal ones, 110, which is lower than IS-IS's 115. Other designs avoid it by ranking external routes worse than any internal route:

| Protocol / vendor | Internal routes | External (redistributed) routes |
|---|---|---|
| OSPF on FRR and Cisco | 110 | 110 (adjustable with `distance ospf external`) |
| OSPF on SR Linux and Junos | 10 | 150 |
| IS-IS on Junos and SR Linux | 15 (Level 1), 18 (Level 2) | 160 (Level 1), 165 (Level 2) |
| Cisco's Enhanced Interior Gateway Routing Protocol | 90 | 170 |

With external routes ranked below every internal route, a border always prefers the route learned natively over a copy that another border redistributed: Task 3's fix, built in. The general rule the numbers encode: **a redistributed route should never beat the original it was copied from.** Distances that break the rule turn every second redistribution point into a detour, and, as Part 3 shows, into a loop.

</details>

## Part 3 — The loop, and route tags

### The idea

A route has now made a full circle: IS-IS → `r2` → OSPF → `r3` → IS-IS. While `r4` still has the
real network, the echo is harmless. But the echo doesn't depend on the original any more: each
border is keeping the other's copy alive.

**Predict:** you unplug `h2`'s cable, so the real `192.168.2.0/24` disappears. Does the route
disappear from `r1`? What does a traceroute from `h1` show?

```console
labctl link routing-redistribution-frr r4:eth3 down
```

```bash on:h1
traceroute -n -q1 -w1 -m12 192.168.2.10
```

```on:r2
show ip route 192.168.2.0/24
```

### What happened

The route stays everywhere, and the traceroute goes round and round until it hits the hop limit:

```text
 1  192.168.1.1   r1
 2  10.0.1.1      r2
 3  10.0.4.1      r4
 4  10.0.2.1      r3
 5  192.168.1.1   r1   ← again
```

Hop 3 can also read `10.0.3.1`: `r4` has two equal routes back to `h1` (one per border), and answers from the interface it sends the reply out of.

`r2` now learns `192.168.2.0/24` only from IS-IS, from the copy `r3` injected, so it keeps
redistributing it into OSPF. `r3` keeps using that OSPF route, so it keeps injecting it into IS-IS.
Packets follow the same circle: `r1` → `r2` → `r4` → `r3` → `r1`, until their Time to Live (TTL)
runs out. This is a **redistribution loop**, and it survives until someone breaks the circle.

```show
title: A route that keeps itself alive
text: Each border redistributes the other's copy, so the prefix circles after the real network is gone.
start:
  links: {r4:eth3: down}
simulate:
  - caption: h2's cable is unplugged, so r4 loses its connected 192.168.2.0/24. But r3 is still injecting its own copy into IS-IS, and that copy reaches r2 through r4.
    send: [{path: [r3, r4, r2], label: "IS-IS: 192.168.2.0/24 (r3's copy)", color: "#1c7ed6"}]
  - caption: r2 now learns the prefix only from that IS-IS copy, and redistributes it into OSPF as an E2 route. r3 uses the OSPF route, so it keeps injecting it into IS-IS. The circle feeds itself.
    send: [{path: [r2, r1, r3], label: "OSPF E2: 192.168.2.0/24", color: "#1c7ed6", pdu: {proto: OSPF Type 5 AS-External LSA, Link State ID: "192.168.2.0", Adv Router: "10.255.0.2", Metric: 20 (E2), Route Tag: "0"}, tag: [Adv Router, Metric]}]
  - caption: Packets for h2 follow the same circle, r1, r2, r4, r3 and back to r1, until their TTL runs out.
    send: [{path: [h1, r1, r2, r4, r3, r1], label: "packet to h2, looping", color: "#c92a2a", drop: "TTL expires"}]
```

### Route tags

The fix is to make a route remember where it came from. OSPF external routes carry a **route tag**,
a number the network doesn't use for anything except policy (Request for Comments (RFC) 2328 §A.4.5). The plan:

1. When a border copies IS-IS into OSPF, it tags the copy `100`: "this came from IS-IS".
2. When a border copies OSPF into IS-IS, it refuses anything tagged `100`: "don't send IS-IS its own
   routes back".

```mermaid
flowchart TD
  A["IS-IS route at r2"] -->|"into OSPF: set tag 100"| B["OSPF E2, tag 100"]
  B --> C{"r3: into IS-IS?"}
  C -->|"tag 100: deny"| D["stays out of IS-IS"]
  C -->|"no tag: permit"| E["west routes go east as before"]
```

The rule is the same on both borders, so either can fail without losing it. The tag is set and
checked with a **route map**: an ordered list of `permit`/`deny` entries, each with `match` and
`set` lines, evaluated top to bottom with an **implicit deny** at the end (which is why `permit 20`
is required after `deny 10` so untagged west routes still cross into IS-IS).

```show
title: The tag breaks the circle
text: Task 2's route maps on both borders, with h2 still unplugged.
simulate:
  - caption: When r2 copies an IS-IS route into OSPF, route map isis-to-ospf sets tag 100.
    send: [{from: r2, to: r1, label: "LSA tag 100", color: "#1c7ed6", pdu: {proto: OSPF Type 5 AS-External LSA, Link State ID: "192.168.2.0", Adv Router: "10.255.0.2", Metric: 20 (E2), Route Tag: "100"}, new: [Route Tag], tag: [Route Tag]}]
  - caption: r3 tries to copy that OSPF route into IS-IS. Route map ospf-to-isis entry deny 10 matches tag 100, so the route stays out of IS-IS.
    send: [{from: r3, to: r4, label: "192.168.2.0/24", color: "#c92a2a", drop: "deny 10: tag 100"}]
  - caption: r1's own LAN, 192.168.1.0/24, has no tag. It falls through to permit 20 and still crosses into IS-IS.
    send: [{from: r3, to: r4, label: "192.168.1.0/24", color: "#2b8a3e"}]
  - caption: With no copy feeding the other, the stale route ages out, and h1's traceroute ends at r1 with !N.
    send: [{from: h1, to: r1, label: "dst 192.168.2.10", color: "#c92a2a", drop: "no route: !N"}]
```

**Task 2.** On **both** `r2` and `r3`, tag routes on the way into OSPF and refuse tagged routes on
the way into IS-IS. Leave `h2`'s cable unplugged for now:

```on:r2
configure terminal
route-map isis-to-ospf permit 10
 set tag 100
exit
route-map ospf-to-isis deny 10
 match tag 100
exit
route-map ospf-to-isis permit 20
exit
router ospf
 redistribute isis route-map isis-to-ospf
exit
router isis east
 redistribute ipv4 ospf level-2 route-map ospf-to-isis
exit
end
```

```vendors
ios-xe:
  cmd: |
    route-map isis-to-ospf permit 10
     set tag 100
    route-map ospf-to-isis deny 10
     match tag 100
    route-map ospf-to-isis permit 20
  doc: https://www.cisco.com/c/en/us/support/docs/ip/enhanced-interior-gateway-routing-protocol-eigrp/8606-redist.html
```

Do the same on `r3` (the commands are identical). Then:

```bash on:h1
traceroute -n -q1 -w1 -m6 192.168.2.10
```

```console
labctl link routing-redistribution-frr r4:eth3 up
```

```on:r3
show ip ospf database external 192.168.2.0
```

### What happened

Within about half a minute (29 seconds in our run; repeat the traceroute until it changes) the traceroute stops at `r1` with `!N` (network unreachable): the route has
gone, as it should while `h2` is unplugged. With the cable back, the external LSA shows
`External Route Tag: 100`, and `show ip route 192.168.2.0/24` on `r4` lists only the connected
route: no border is feeding IS-IS its own prefix any more.

The tag doesn't change how routes are chosen; it only stops the copy going back. Notice that `r1`'s
own LAN, `192.168.1.0/24`, still reaches IS-IS: it has no tag, so `permit 20` lets it through.

```quiz
question: "Why does the route survive after h2's cable is pulled?"
choices:
  - text: "Each border is redistributing the other's copy, so the prefix keeps being re-advertised without the real network"
    correct: true
    why: "IS-IS → r2 → OSPF → r3 → IS-IS: the circle needs no original once it has started."
  - text: "Because OSPF routes never expire"
    why: "They're withdrawn when the originator stops advertising; here the originators never stop."
  - text: "Because r4 keeps advertising its connected LAN"
    why: "r4's connected route went away with the cable."
```

```quiz
question: "Why does ospf-to-isis need permit 20 after deny 10?"
choices:
  - text: "A route map ends with an implicit deny, so without permit 20 no OSPF route would reach IS-IS at all"
    correct: true
    why: "deny 10 blocks tagged routes; permit 20 lets everything else, like 192.168.1.0/24, through."
  - text: "To set tag 200 on west routes"
    why: "permit 20 has no set lines here; it only permits."
  - text: "It doesn't; deny 10 only affects tagged routes"
    why: "Routes that match nothing hit the implicit deny."
```

```quiz
question: "Why must the tag rule be on both r2 and r3?"
choices:
  - text: "Either border can be the one copying a route back, so each must tag on the way in and refuse tags on the way out"
    correct: true
    why: "The rule being identical on both means either border can fail or be the only one active."
  - text: "Because OSPF needs the tag set twice"
    why: "One tag is enough; the point is that both borders follow the same policy."
  - text: "Only r3 needs it, since r3 caused the loop"
    why: "The circle runs through both; r2 would do the same if it were the one using the OSPF copy."
```

<details class="deeper"><summary>Going deeper: how a route map is evaluated</summary>

A route map is a small program, run once per route offered to it. FRR follows the same rules as Cisco IOS:

1. Entries run in order of their sequence number (`10`, then `20`).
2. Within one entry, every `match` line must match (different match types are ANDed). An entry with no `match` lines matches every route.
3. The first entry that matches decides. If it's `permit`, its `set` lines are applied and the route is accepted; if it's `deny`, the route is rejected. Later entries are not consulted.
4. A route that matches no entry is denied: the **implicit deny** at the end.

So `ospf-to-isis` reads: "entry 10: if the tag is 100, reject; entry 20: accept everything else". Swap the sequence numbers and nothing is ever rejected, because the match-all entry would come first. FRR also offers `on-match next` and `call` to continue into later entries or another map, for policies that need several `set` steps.

A route map attached to `redistribute` filters and rewrites only what crosses that boundary. It doesn't change what the source protocol itself uses, so `r2`'s own IS-IS table is untouched; only the copy in OSPF carries the tag.

</details>

<details class="deeper"><summary>Going deeper: why the loop never dies on its own</summary>

A routing loop inside one protocol eventually ends: OSPF and IS-IS recompute from a consistent database and the bad path disappears. A redistribution loop is different, because each protocol is correct about its own information. OSPF faithfully carries what `r2` injects; IS-IS faithfully carries what `r3` injects. Neither protocol can see that its source is the other protocol's copy of its own route.

The external LSA would only age out if its originator stopped refreshing it, which `r2` never does while IS-IS still offers it the prefix. So the circle is stable: nothing times out, no counter runs out, and only a change of policy, a tag, a filter or a distance, breaks it. IS-IS has a built-in version of the same idea for its own levels: the **up/down bit** (RFC 5302) marks prefixes leaked from Level 2 down into Level 1 so they are never leaked back up.

</details>

## Part 4 — Fixing the choice, too

### The idea

Tags broke the circle, but `r3` may still be taking the long way round from Part 2, and after a
failure the two borders can even end up each sending the east office's traffic to the other. The
root cause is the distance: on a border, an OSPF copy of an IS-IS route should never beat the
real IS-IS route.

**Predict:** if you raise the distance of OSPF *external* routes to 200 on the borders, which route
will `r3` use for `192.168.2.0/24`? Will `r1`'s routes change?

**Task 3.** On **both** borders, rank OSPF external routes below IS-IS, then make OSPF reinstall
its routes so the new distance applies:

```on:r3
configure terminal
router ospf
 distance ospf external 200
exit
end
clear ip ospf process
```

Do the same on `r2`. Wait about 30 seconds for OSPF to reform, then:

```on:r3
show ip route 192.168.2.0/24
```

### What happened

`r3` now marks the IS-IS route (`distance 115`) `best`, one hop via `10.0.4.1`, and keeps the OSPF
copy at `distance 200` as a spare. The distance itself is local to each border and doesn't touch
the routes OSPF hands to `r1`, but `r1` still notices a side effect:

```text
Routing entry for 192.168.2.0/24
  Known via "ospf", distance 110, metric 20, tag 100, best
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
```

FRR redistributes only routes the router uses. Now that `r3` uses its IS-IS route, it
redistributes it too, so `r1` gets two equal E2 copies, one per border, and uses both.

```show
title: External distance 200 puts IS-IS first on the borders
text: Task 3 on r3 (and the same on r2).
tables:
  "r3: 192.168.2.0/24":
    columns: [source, via, distance, best]
    rows: [[OSPF external, "10.0.2.0 (r1)", "110", "yes"], [IS-IS, "10.0.4.1 (r4)", "115", "no"]]
simulate:
  - caption: distance ospf external 200, then clear ip ospf process so OSPF reinstalls its routes with the new distance.
    tables: {"r3: 192.168.2.0/24": {set: [[OSPF external, "10.0.2.0 (r1)", "200", "no"], [IS-IS, "10.0.4.1 (r4)", "115", "yes"]]}}
  - caption: r3 now sends east-office traffic one hop out eth2 to r4. The OSPF copy stays as a spare.
    send: [{path: [r3, r4, h2], label: "dst 192.168.2.10", color: "#2b8a3e"}]
  - caption: Distance is local and isn't carried in the LSAs. But r3 now uses its IS-IS route, so it redistributes it too. r1 gets two equal E2 copies, tag 100, and uses both borders.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c", at: 0.4}
```

`clear ip ospf process` was needed because FRR applies a new OSPF distance only to routes it
installs after the change. It restarts OSPF on that router, so do it in a quiet moment.

So why do both fixes? The distance fixes the path on routers you configured, and only there. Tags
stop the circle even if one border is misconfigured, or a third border is added later by someone
who never read this lab. In real networks you use both, and you filter by prefix too, so a border
only redistributes the networks it's meant to.

```quiz
question: "After Task 3, what changes on r1?"
choices:
  - text: "r1 now has two equal E2 routes, one from each border, because r3 uses its IS-IS route and so redistributes it too"
    correct: true
    why: "The distance itself is local to the borders; the side effect comes from r3 now redistributing what it uses."
  - text: "r1's external routes get distance 200"
    why: "The borders changed their own distance, not what they advertise."
  - text: "r1 loses its route to the east office"
    why: "The LSAs are still there, now from both borders."
```

```quiz
question: "If tags already stop the loop, why also raise the external distance?"
choices:
  - text: "Tags stop the circle; the distance fixes which path the borders choose, so r3 stops taking the long way round"
    correct: true
    why: "They solve different problems, which is why real networks use both, plus prefix filters."
  - text: "Because tags only work while the distance is 200"
    why: "Tags work on their own; Task 2 proved it before Task 3."
  - text: "Because distance replaces the need for tags"
    why: "A misconfigured third border would still loop without tags."
```

## Security lens

- **Redistribution spreads mistakes and attacks.** A wrong static route, or a router someone
  plugged into the IS-IS side, is copied into OSPF by both borders and reaches every west router.
- **How you'd notice:** count and inspect external routes and their ASBR:
  `show ip ospf database external` on any OSPF router, `r1` included. A prefix you didn't plan, or from an unexpected ASBR, is a warning.
- **How you'd stop it:** redistribute only what you mean to, with a prefix list in the route map
  (`match ip address prefix-list`), never "everything". Tags stop loops; prefix lists stop leaks.

## Implementation notes

- **Distances differ by vendor.** Junos ranks OSPF external routes 150 and IS-IS internal routes 15 or 18, so a Junos border would
  prefer IS-IS here without any change. FRR (110 for all OSPF, 115 for IS-IS) needed Task 3. The same design behaves differently depending on who built the
  border, which is another reason to rely on tags.
- **FRR applies `distance ospf` lazily.** Existing routes keep their old distance until OSPF
  reinstalls them (Task 3), so plan the change with a clear.
- **Only selected routes are redistributed.** `redistribute isis` copies IS-IS routes the router
  actually uses. That's why, before Task 3, `r3` redistributed nothing for `192.168.2.0/24`: its
  route was OSPF.
- **IS-IS can carry tags too** (RFC 5130), but OSPF's tag was enough to break this loop: one tagged
  direction is all a two-protocol circle needs.

## Verify

```console
labctl check routing-redistribution-frr
```

## Further consideration

1. With three domains (OSPF, IS-IS and BGP) and two borders between each pair, how many tags do you
   need, and what does each border match and set?
2. You make the east routes E1 instead of E2. Which border does `r1` prefer for `192.168.2.0/24`,
   and is that better?
3. Many teams redistribute into BGP only, and from BGP into the Interior Gateway Protocols (IGPs)
   only a default route. What problem from this lab does that avoid, and what does it cost?
4. A third border is added with `redistribute isis` and no route map. Which of your fixes still
   protects you, and which doesn't?

## Reference

- [RFC 2328 §A.4.5](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.4.5): the AS-external LSA: metric type E1/E2 and the external route tag (Parts 1, 3)
- [RFC 5130](https://www.rfc-editor.org/rfc/rfc5130): admin tags in IS-IS (Implementation notes)
- [RFC 1812 §5.2.4.3](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.4.3): choosing between routes from different sources (Part 2)
- [Cisco: Redistributing routing protocols](https://www.cisco.com/c/en/us/support/docs/ip/enhanced-interior-gateway-routing-protocol-eigrp/8606-redist.html): redistribution, seed metrics, and route maps with tags to avoid loops (Parts 1–3)
- [FRR: OSPFv2](https://docs.frrouting.org/en/latest/ospfd.html): `redistribute`, `distance ospf`, and the external LSA output (Parts 1–4)
- [FRR: IS-IS](https://docs.frrouting.org/en/latest/isisd.html): `redistribute ipv4 … level-2` (Task 1)
- [FRR: route maps](https://docs.frrouting.org/en/latest/routemap.html): `match tag`, `set tag` (Task 2)
- [Juniper: default route preference values](https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/reference/general/routing-protocols-default-route-preference-values.html): OSPF external 150, IS-IS 15/18 (Implementation notes)
- [RFC 2328 §16.4, §A.4.5](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.4.5): AS-External LSA fields, forwarding address, external-route order (Type 5 fold); [RFC 3101](https://www.rfc-editor.org/rfc/rfc3101): NSSA
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305#section-4), [RFC 5130](https://www.rfc-editor.org/rfc/rfc5130), [RFC 7794](https://www.rfc-editor.org/rfc/rfc7794), [RFC 5302](https://www.rfc-editor.org/rfc/rfc5302): IS-IS TLV 135, administrative tags, the External flag, the up/down bit (IS-IS and loop folds)
- [FRR source, `zebra/zebra_rib.c`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_rib.c): one default distance per protocol (IS-IS 115, OSPF 110) (IS-IS fold)
- [Cisco: Redistributing Routing Protocols](https://www.cisco.com/c/en/us/support/docs/ip/enhanced-interior-gateway-routing-protocol-eigrp/8606-redist.html): IOS also redistributes connected networks covered by the source protocol's `network` statements (RIB-only rule)
- [Cisco: What Is Administrative Distance](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html): OSPF 110, IS-IS 115, EIGRP 90 internal and 170 external (distance-trap table)
- [Juniper: Understanding Route Preference Values](https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/reference/general/routing-protocols-default-route-preference-values.html) and [SR Linux: IS-IS](https://documentation.nokia.com/srlinux/25-3/books/routing-protocols/is-is.html): internal and external preferences (distance-trap table)
- [FRR: route-maps](https://docs.frrouting.org/en/latest/routemap.html): sequence order, implicit deny, `on-match next`, `call` (route-map fold)
