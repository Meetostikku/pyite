# BGP basics

The Border Gateway Protocol (BGP) is how the Internet's tens of thousands of separate networks tell
each other which addresses they can reach. Every time you load a page from the other side of the
world, BGP decided which networks your packets crossed. This module takes it apart in seven labs.
This lesson comes first: the ideas and words the labs assume, with no commands.

## The problem: networks that don't trust each other

Inside one company, routers run an Interior Gateway Protocol (IGP) such as Open Shortest Path First
(OSPF): every router is trusted, sees the whole map, and picks the fastest path.

Between companies that can't work. Your Internet Service Provider (ISP) won't show its competitors
its internal map, and wouldn't let them steer its traffic. Each network wants to decide for itself
which routes to accept, which to prefer, and which to pass on, usually for business reasons: who
pays whom. BGP is built for exactly that. It's the Internet's only **Exterior Gateway Protocol
(EGP)**.

## Autonomous systems and their numbers

Each independently run network is an **Autonomous System (AS)**: a set of routers under one
administration with one routing policy. An ISP is an AS; so is a large university, a cloud
provider or a bank. Each has an **Autonomous System Number (ASN)**, handed out by the same
registries that hand out Internet Protocol (IP) addresses.

| Kind | Range | Used for |
|---|---|---|
| public, 2-byte | 1 to 64495 | the original numbers, such as 3356 or 15169 (`23456` is reserved as `AS_TRANS` for 2-byte/4-byte interop) |
| documentation | 64496 to 64511, 65536 to 65551 | examples in books and standards, like 192.0.2.0/24 |
| private, 2-byte | 64512 to 65534 | inside your own network, never on the Internet |
| public, 4-byte | 131072 to 4199999999 | new networks, since 2-byte numbers ran out (Request for Comments (RFC) 6793) |
| private, 4-byte | 4200000000 to 4294967294 | private 4-byte space, with room to spare (RFC 6996) |

Private ASNs are like private IP addresses: free to use, but you strip them before announcing
anything to the Internet. Numbers `0`, `65535`, `65552–131071`, and `4294967295` are reserved by
the Internet Assigned Numbers Authority (IANA). The labs use private ASNs such as AS 65001 and
AS 65002.

## A session: two routers, one TCP connection

Two BGP routers that exchange routes are **peers** (or neighbors). Unlike OSPF, BGP doesn't discover
anyone: you configure each peer's address and AS by hand. The two routers then open an ordinary
**Transmission Control Protocol (TCP)** connection to port 179, and TCP takes care of delivery,
order and resending. BGP itself only has four messages:

| Message | What it says |
|---|---|
| `OPEN` | here's my AS, my router ID, my hold time and what I can do |
| `UPDATE` | here are new routes, and here are routes I withdraw |
| `KEEPALIVE` | I'm still here |
| `NOTIFICATION` | something is wrong; I'm closing the session |

```mermaid
sequenceDiagram
  participant A as r1 (AS 65001)
  participant B as r2 (AS 65002)
  A->>B: TCP connect to port 179
  A->>B: OPEN (AS 65001, hold 90s)
  B->>A: OPEN (AS 65002, hold 90s)
  B->>A: KEEPALIVE
  A->>B: KEEPALIVE
  Note over A,B: Established
  A->>B: UPDATE (my routes)
  B->>A: UPDATE (my routes)
```

If no message arrives within the **hold time**, the router gives up on the session and forgets
every route that peer sent. The steps a session goes through (Idle, Connect, Active, OpenSent,
OpenConfirm, Established) are BGP's **Finite State Machine (FSM)**; a session stuck before
Established usually means a wrong address, a wrong AS number, or a blocked TCP port.

After the first exchange, BGP is quiet. It only sends an `UPDATE` when something changes. It doesn't
refresh routes on a timer the way link-state protocols refresh their maps.

## eBGP and iBGP

A session between routers in **different** ASes is **external BGP (eBGP)**. A session between two
routers in the **same** AS is **internal BGP (iBGP)**. Same protocol, different rules.

An AS with several border routers needs them all to know what the others learned: r1 hears a route
from one provider, and r4 on the far side of the network has to know about it too. iBGP carries it
across. The IGP still runs underneath, and its job changes: it no longer carries the Internet's
routes, only the way to reach the other routers inside the AS.

```mermaid
flowchart LR
  subgraph X["AS 65001"]
    r1 ---|iBGP| r2
  end
  subgraph Y["AS 65002"]
    r3
  end
  r2 ---|eBGP| r3
```

One iBGP rule matters a lot: a router **doesn't pass a route learned over iBGP to another iBGP
peer**. That prevents loops inside the AS, but it means every iBGP router needs a session with every
other: a **full mesh**. Ten routers need 45 sessions; a hundred need 4950. A **Route Reflector
(RR)** fixes that: it's allowed to pass iBGP routes on, so every router just peers with the RR, like
a newsroom where reporters file with the editor instead of phoning each other.

## Routes and path attributes

A BGP route is a **prefix**, such as 203.0.113.0/24, plus a bundle of **path attributes**: facts
about how to get there and how much to like it. The standards call the prefix part **Network Layer
Reachability Information (NLRI)**. The attributes you'll meet first:

| Attribute | Example | What it's for |
|---|---|---|
| AS_PATH | 65002 65003 | the ASes the route has crossed, newest first |
| NEXT_HOP | 10.0.1.1 | where to send packets for this prefix |
| LOCAL_PREF | 200 | how much *my* AS likes this route; higher wins; iBGP only |
| Multi-Exit Discriminator (MED) | 50 | a hint to a neighbour AS about which entry to use; lower wins |
| origin | IGP | how the route first entered BGP |
| communities | 65001:100 | tags that carry meaning between networks |

The **AS_PATH** does two jobs. It's BGP's loop detector: a router that sees its own ASN in an
incoming path rejects the route, because accepting it would mean a loop. And its length is a rough
measure of distance: fewer ASes usually means nearer.

The **NEXT_HOP** catches people out. eBGP sets it to the sending router's address. iBGP passes it on
unchanged, so r4 deep inside the AS may get a next hop on another network's link that it has no
route to. Then the route is useless. The fix is to have the border router put its own address in
(**next-hop-self**), or to make sure the IGP carries the link.

## Why BGP is policy, not shortest path

OSPF picks the path with the lowest cost. BGP picks the route that **your policy** likes best. Most
policy follows the money. Every link between two ASes is one of three business relationships:

| Relationship | Who pays | What you send them |
|---|---|---|
| **customer** | they pay you | everything: all your routes |
| **peer** | nobody; you swap traffic free | only your own and your customers' routes |
| **transit** (provider) | you pay them | only your own and your customers' routes |

So you prefer a route from a customer (they pay you to carry it) over a peer (free), over a transit
provider (costs you money), even if the transit path is shorter. And you never pass a route from one
provider or peer on to another; doing so would make you carry, unpaid, traffic between two networks
that should sort it out themselves. That's **valley-free** routing, and breaking it is a **route
leak**, a topic of module 09.

Here's the subtle bit: a router only *accepts* routes, *prefers* routes and *announces* routes
according to policy, the filters you write. Modern routers following the standard that made this
default (Request for Comments (RFC) 8212) won't accept or announce anything over eBGP until a policy
says so. A new eBGP session that comes up with zero routes usually means "no policy yet".

## Choosing one route: best path

When several peers offer the same prefix, a router compares them step by step and stops at the
first difference. The order, roughly:

```mermaid
flowchart TD
  A["highest LOCAL_PREF<br/>(what my AS prefers)"] --> B["shortest AS_PATH"]
  B --> C["lowest origin<br/>(IGP before incomplete)"]
  C --> D["lowest MED<br/>(from the same neighbour AS)"]
  D --> E["eBGP before iBGP"]
  E --> F["nearest next hop<br/>(lowest IGP cost)"]
  F --> G["lowest router ID:<br/>the tie-breaker"]
```

LOCAL_PREF comes first because it's *your* decision about *your* exits. Prepending your own ASN
several times to the AS_PATH makes a route look longer, so others prefer a different way in: a
polite request, not a command.

## Communities: tags on routes

A **community** is a label stuck on a route, written as two numbers such as 65001:100. It means
whatever the two networks agree it means: "learned from a customer", "don't announce this in
Europe", "set LOCAL_PREF to 80 at your end". Large communities (three numbers, such as
65001:1:100) make room for 4-byte ASNs. Policies match on communities, so one tag set at the
border steers decisions everywhere.

## One protocol, many address families

BGP first carried only IPv4. **Multiprotocol BGP (MP-BGP)** lets one session carry other kinds of
route as well, each named by an **Address Family Identifier (AFI)** and a **Subsequent Address
Family Identifier (SAFI)**: IPv4 unicast, IPv6 unicast, and later the Virtual Private Network (VPN)
routes of the Multiprotocol Label Switching (MPLS) modules. The routes travel side by side, each with its own next hop.

## Check your understanding

1. A router in AS 65001 gets an `UPDATE` for 198.51.100.0/24 with AS_PATH 65002 65001 65003. What
   does it do?

   <details class="deeper"><summary>Answer</summary>

   It rejects the route: its own ASN is in the path, so accepting it would make a loop.

   </details>

2. Your AS has two routes to the same prefix: from a peer with AS_PATH length 1, and from a transit
   provider with length 3. Your policy sets LOCAL_PREF 200 for peers and 100 for transit. Which wins,
   and would it change if the transit path were shorter?

   <details class="deeper"><summary>Answer</summary>

   The peer route wins on LOCAL_PREF, the first step. It would still win with a shorter transit
   path, because LOCAL_PREF is compared before AS_PATH.

   </details>

3. Why does a network with 20 iBGP routers usually run a route reflector?

   <details class="deeper"><summary>Answer</summary>

   Routes learned over iBGP aren't passed to other iBGP peers, so without one every router would
   need a session with every other: 190 sessions. With an RR, each router needs one or two.

   </details>

4. A new eBGP session reaches Established, but no routes arrive. Name one likely reason.

   <details class="deeper"><summary>Answer</summary>

   No import or export policy: under RFC 8212, an eBGP session exchanges nothing until a policy
   allows it. Another possibility is a filter that matches nothing.

   </details>

5. A router learns a route over iBGP with a next hop it has no route to. What happens?

   <details class="deeper"><summary>Answer</summary>

   The route can't be used and isn't installed. The border router should set next-hop-self, or the
   IGP should carry the link the next hop sits on.

   </details>

## Where you'll see this

- `bgp-ebgp-fundamentals-fsm-session` and `bgp-ebgp-fundamentals-timers-liveness`: the TCP session, the four messages, the FSM and the hold time.
- `bgp-ebgp-fundamentals-import-rfc8212` and `bgp-ebgp-fundamentals-export-rib`: no routes without policy.
- `bgp-ibgp-route-reflection-next-hop-self` and `bgp-ibgp-route-reflection-route-reflection`: iBGP, the next hop, and route reflectors.
- `bgp-best-path-decision-localpref`, `bgp-best-path-as-path-prepending` and `bgp-best-path-med-comparison`: the best-path steps.
- `bgp-policy-communities-communities-localpref` and `bgp-policy-communities-valley-free`: communities, customers, peers and transit.
- `bgp-ipv6-mpbgp-mpbgp-ipv6`: address families.
