# VRF isolation and PE–CE eBGP

## Introduction

**The problem.** One Provider Edge (PE) router serves many customers at once. Many customers use the same private subnets, such as `10.0.0.0/8` or `192.168.1.0/24`. If all customer routes landed in one shared routing table, customers would overwrite each other's routes. Traffic would leak from one company to another.

**Where it came from.** `mpls-reading-l3vpn-architecture` tells where the Layer 3 Virtual Private
Network (L3VPN) design, with one Virtual Routing and Forwarding (VRF) table per customer, came from.
The way this lab builds a VRF on Linux is younger. It came from Cumulus Networks, where David Ahern proposed it for the Linux kernel in July 2015. His starting point was that Linux already had separate routing tables and rules for choosing between them. What it lacked was "a handle that identifies a routing domain", and he used a network device as that handle ([LWN, Proposal for VRF-lite](https://lwn.net/Articles/652949/)).

**Where this lab fits.** This is the second lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-bgp-free-core` set up the session between the edge routers. You connect each customer
router to its PE inside the customer's VRF and check that the customer's routes stay
out of the provider's own table. The next lab, `mpls-l3vpn-rd-rt-labels`, sends those routes across
the core.

## Before you start

- `mpls-l3vpn-bgp-free-core`: a core router without Border Gateway Protocol (BGP), labeled paths between the edge routers' loopbacks, and the BGP session for customer routes (Virtual Private Network (VPN) IPv4, or VPNv4) between `pe1` and `pe2`, which is up.

## Scenario

`pe1` and `pe2` already share an `Established` Multiprotocol Border Gateway Protocol (MP-BGP) session for VPN IPv4 (VPNv4) routes. It crosses the BGP-free core router `p1`.

Customer A has two sites. `h1` sits behind Customer Edge (CE) router `ce1`, and `h2` behind `ce2`. Both CEs are in Autonomous System (AS) `65100`. Each CE is cabled to a Provider Edge (PE) router, on a port that belongs to the Virtual Routing and Forwarding (VRF) instance `cust-a`.

In this lab you bring up an external BGP (eBGP) session from each PE to its CE, inside the VRF. Then you check that the customer's routes stay out of the provider's global routing table.

| Node | Role | Loopback (`lo`) | PE–CE Interface (VRF `cust-a`) |
|------|------|-----------------|-------------------------------|
| `ce1` | Customer A Site 1 CE (AS 65100) | `10.255.0.4/32` | `eth1` `10.0.11.1/31` → `pe1`, `eth2` `192.168.1.1/24` → `h1` |
| `pe1` | PE 1 (AS 65000) | `10.255.0.1/32` | `eth2` `10.0.11.0/31` → `ce1` (table `100`) |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `eth2` `10.0.12.0/31` → `ce2` (table `100`) |
| `ce2` | Customer A Site 2 CE (AS 65100) | `10.255.0.5/32` | `eth1` `10.0.12.1/31` → `pe2`, `eth2` `192.168.2.1/24` → `h2` |

## Concepts for this lab

For the full background on VRF isolation on Linux and FRRouting (FRR), read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### Why VRFs exist

**The fix.** A **VRF** instance (Request for Comments (RFC) 4364 §3) gives each customer its own routing table on the PE: its own Routing Information Base (RIB) and Forwarding Information Base (FIB). Think of an office building where each tenant has a locked mailroom and its own floor directory. Two tenants can both have a "Room 101", and their mail never crosses.

**What decides the table.** In the simple case, the port a packet comes in on (RFC 4364 calls it the attachment circuit), and nothing the customer can set freely in the packet. RFC 4364 makes this a rule: a customer must not be able to fool the provider, by setting header fields, into thinking a packet arrived over a different connection ([RFC 4364 §3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.2)).

**What it costs.** One box now does the work of many, but someone must bind every customer port to the right table. A port that is bound to no VRF isn't blocked. Its packets are looked up in the default table, the provider's own ([RFC 4364 §3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.1)).

```show
title: "Two customers, one PE, the same subnet"
text: Simulated. Suppose a second customer, cust-b, also uses 192.168.1.0/24 behind pe1. Each lands in its own VRF.
tables:
  "pe1 routing tables":
    columns: [table, 192.168.1.0/24 via]
    rows:
      - [global (IS-IS), "—"]
simulate:
  - caption: ce1 (cust-a) advertises 192.168.1.0/24 over eBGP on eth2, which belongs to VRF cust-a. The route goes into table 100 only.
    send:
      - {from: ce1, to: pe1, label: "UPDATE 192.168.1.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS path: "65100", next hop: 10.0.11.1, VRF: cust-a}, tag: [NLRI, VRF]}
    tables: {"pe1 routing tables": {set: [[cust-a (table 100), "10.0.11.1 (ce1)"]]}}
  - caption: Another customer's identical prefix would land in its own VRF's table. Neither overwrites the other, and the global table, where IS-IS runs, sees neither.
    tables: {"pe1 routing tables": {set: [[cust-b (another table), "its own CE"]]}}
```

### How Linux and FRR implement VRFs

On Linux, a VRF is a special network device, a Layer 3 master device, tied to its own kernel routing table. `cust-a` uses table `100`. The setting `net.mpls.conf.cust-a.input=1` lets the VRF device accept Multiprotocol Label Switching (MPLS) labeled packets, which a later lab needs:

```mermaid
flowchart TD
  eth2["eth2 (10.0.11.0/31 → ce1)"] --> vrf["VRF cust-a (table 100)<br/>192.168.1.0/24 · unreachable default"]
  eth1["eth1 (10.0.1.0/31 → p1)"] --> main["Global / default table<br/>IS-IS core + loopbacks"]
```

```text
ip link add cust-a type vrf table 100
ip link set eth2 master cust-a
ip route add table 100 unreachable default metric 4278198272
```

A VRF is not a network namespace, although the two are easy to confuse. It separates only the routing, not the whole network stack. So tools that work at Layer 2 don't have to run once per VRF, and a process can run unaware of VRFs or pick one ([LWN, Proposal for VRF-lite](https://lwn.net/Articles/652949/)). The lesson's own reasoning: the price is that the separation is only as good as the lookup rules, which is why step 3 below matters.

How does a packet arriving on `eth2` end up in table `100`? Step by step:

1. `eth2` is **enslaved** to the VRF device `cust-a` (`ip link set eth2 master cust-a`). The kernel now treats any packet received on `eth2` as belonging to `cust-a`.
2. The kernel's policy routing rules (`ip rule`) contain an `l3mdev` rule (priority 1000) that says "if the packet belongs to a VRF, look it up in that VRF's table". A packet from `ce1` for `192.168.2.10` is looked up in table `100`.
   On `pe1` (lab start, `ip rule show`) the whole chain is four rules. The VRF driver adds the `l3mdev` rule itself, at priority 1000, when the first VRF device is created (kernel `vrf.rst`, `drivers/net/vrf.c`):

   ```text
   0:	from all lookup local
   1000:	from all lookup [l3mdev-table]
   32766:	from all lookup main
   32767:	from all lookup default
   ```
3. If table `100` has no matching route, the lookup *continues* to the next rules, ending in the global `main` table. That would let customer packets use the provider's routes. To stop it, this lab installs a catch-all `unreachable default` route in table `100`, with a very high metric (`4278198272`). Any miss ends there, with an Internet Control Message Protocol (ICMP) unreachable.

In FRR, `router bgp 65000 vrf cust-a` runs a separate BGP instance inside that VRF. So routes learned over the PE–CE eBGP session install only into table `100`. The instance uses the same AS number (`65000`) as the global instance. It has its own neighbors, its own table and its own best paths.

### Why BGP towards the customer

RFC 4364 lets a PE learn a customer's routes in several ways, static routes and interior routing protocols included. It lists what speaks for eBGP ([RFC 4364 §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-7)). One BGP can talk to many CEs, where an interior protocol needs a separate instance for each. BGP was designed for exactly this, passing routes between networks run by different organizations. And it lets the CE attach attributes to its routes.

The RFC also names the drawback: BGP may be new to the customer's administrators. RFC 4364 §7 says static routing is likely to be useful only in stub VPNs, those that don't pass on routes from a third party. For a stub site with one link and a few subnets, static routes may be enough.

### Reading `show ip route vrf cust-a`

Each line starts with codes, then the prefix, then numbers in brackets:

| Part of the line | Meaning |
|---|---|
| `K`, `C`, `B` | the source: kernel, connected, BGP |
| `>` | the selected route |
| `*` | installed in the kernel |
| `[20/0]` | `[administrative distance/metric]`: here eBGP (distance 20) with a Multi-Exit Discriminator (MED) of 0 |

The odd `[255/8192]` on the unreachable default is the same `4278198272` you configured. FRR reads a kernel route metric as `distance × 2^24 + metric` (`zebra/rt_netlink.c`), and `4278198272 = 255 × 2^24 + 8192`. Distance 255 means "use only if nothing else matches", which is exactly the intent.

### Why `no bgp ebgp-requires-policy`

Many BGP routers used to send and accept every route by default, a habit from the early days of the Internet, when operators wanted all networks to reach each other. As the network grew, one careless neighbor could do more and more damage. RFC 8212, by Jared Mauch, Job Snijders and Greg Hankins, changed the rule in July 2017: with no policy configured, an eBGP session passes nothing ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

FRR follows RFC 8212. By default an eBGP session neither accepts nor advertises any route until an inbound and an outbound policy (a route-map) are attached. The session comes up, but `show bgp vrf cust-a summary` shows `(Policy)` instead of a prefix count. The lab turns this safeguard off to keep the configuration short. In production you leave it on and write the route-maps. They are also where the prefix filters and `maximum-prefix` limits from the Security lens belong.

```show
title: "A lookup miss inside the VRF stays inside the VRF"
text: Simulated, after Task 1. A packet from site 1 for an address the VRF has no route for.
simulate:
  - caption: h1 sends a packet for 192.168.2.10. It enters pe1 on eth2, so pe1 looks it up in table 100, VRF cust-a.
    send:
      - {path: [h1, ce1, pe1], label: "to 192.168.2.10", color: "#e8590c", pdu: {proto: IPv4, source address: 192.168.1.10, destination: 192.168.2.10, ingress: "eth2 (VRF cust-a)"}}
  - caption: Table 100 has no route for 192.168.2.0/24 yet. The unreachable default matches, so the packet is dropped instead of falling through to the global table, which might route it somewhere it must never go.
    send:
      - {from: pe1, to: p1, label: "to 192.168.2.10", color: "#c92a2a", drop: "unreachable default", pdu: {proto: IPv4, matched: "unreachable default, table 100"}}
```

## Part 1 — VRF isolation and PE–CE eBGP

`ce1` and `ce2` are already configured to peer with `AS 65000`. Each advertises its Local Area Network (LAN), `192.168.1.0/24` or `192.168.2.0/24`, plus its `/32` loopback. Once you bring up `router bgp 65000 vrf cust-a` on `pe1` and `pe2`, the PEs accept those sessions inside VRF `cust-a`. Nothing exports the routes into VPNv4 yet.

```show
title: PE–CE eBGP installs customer routes into VRF cust-a only
text: Step through what Task 1 brings up. ce1 and ce2 advertise their LANs into each PE's VRF cust-a, but the routes don't cross the core yet, because VPNv4 export and import aren't enabled.
simulate:
  - caption: ce1, in AS 65100, sends its LAN 192.168.1.0/24 to pe1. The session arrives on eth2, which belongs to VRF cust-a, so the route lands in cust-a's table, not pe1's global one.
    send:
      - {from: ce1, to: pe1, label: "eBGP UPDATE 192.168.1.0/24 (VRF cust-a)", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS path: "65100", VRF on pe1: cust-a}, tag: [NLRI, VRF on pe1]}
    ports: {pe1:eth2: {text: VRF cust-a, tone: info}}
  - caption: The same happens on the other side. ce2's 192.168.2.0/24 lands in VRF cust-a on pe2.
    send:
      - {from: ce2, to: pe2, label: "eBGP UPDATE 192.168.2.0/24 (VRF cust-a)", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS path: "65100", VRF on pe2: cust-a}, tag: [NLRI, VRF on pe2]}
    ports: {pe2:eth2: {text: VRF cust-a, tone: info}}
  - caption: Nothing more is sent. Each VRF knows only its own site, because nothing exports the routes into VPNv4 yet. pe2's cust-a has no route to 192.168.1.0/24.
    ports: {pe1:eth1: {text: no VPNv4 yet, tone: muted}}
```

**Predict:** After Task 1, which BGP routes do you expect in `show ip route vrf cust-a` on `pe1`, and what will the brackets after them show? Will `pe1`'s global table, `show ip route`, change at all?

**Task 1.** Configure PE–CE eBGP inside `router bgp 65000 vrf cust-a` on `pe1` (neighbor `10.0.11.1`, AS 65100) and `pe2` (neighbor `10.0.12.1`, AS 65100):

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 bgp router-id 10.255.0.1
 no bgp ebgp-requires-policy
 neighbor 10.0.11.1 remote-as 65100
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 vrf cust-a
      neighbor 10.0.11.1 remote-as 65100
      neighbor 10.0.11.1 activate
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 bgp router-id 10.255.0.3
 no bgp ebgp-requires-policy
 neighbor 10.0.12.1 remote-as 65100
exit
end
```

Verify the VRF BGP sessions and compare the global RIB against the VRF RIB on `pe1`:

```on:pe1
show bgp vrf cust-a summary
show ip route vrf cust-a
show ip route
```

`show ip route vrf cust-a` shows `192.168.1.0/24` and `10.255.0.4/32`, learned via `10.0.11.1` on `eth2`. `show ip route` (VRF `default`) contains no customer routes:

```text
IPv4 unicast VRF cust-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1
C>* 10.0.11.0/31 is directly connected, eth2, weight 1
L>* 10.0.11.0/32 is directly connected, eth2, weight 1
B>* 10.255.0.4/32 [20/0] via 10.0.11.1, eth2, weight 1
B>* 192.168.1.0/24 [20/0] via 10.0.11.1, eth2, weight 1
```

### What happened

FRR bound `router bgp 65000 vrf cust-a` to the Linux VRF device `cust-a` (table `100`). It accepted `ce1`'s eBGP session over `eth2` and installed `192.168.1.0/24` into table `100` only. `pe1`'s `ipv4 vpn` table is still empty (`show bgp ipv4 vpn`: `No BGP prefixes displayed, 0 exist`). We have not yet told FRR how to tag VRF `cust-a` routes and export them into VPNv4. The tags are the Route Distinguisher (RD) and the Route Target (RT), the subject of the next lab.

`L>* 10.0.11.0/32` is a **local** route: `pe1`'s own address on `eth2`. FRR 10 lists it separately from the connected `/31`.

The kernel view agrees. `ip route show table 100` on `pe1` lists the BGP routes as `proto bgp metric 20`. That 20 is not the BGP distance: zebra, FRR's route manager, gives every route it installs the same fixed kernel metric of 20 (ROUTE_INSTALLATION_METRIC in zebra/rt.h). The kernel answers the three lookups this lab is about like this:

```text
$ ip route get 192.168.1.10 vrf cust-a
192.168.1.10 via 10.0.11.1 dev eth2 table 100 src 10.0.11.0
$ ip route get 192.168.2.10 vrf cust-a
RTNETLINK answers: Host is unreachable
$ ip route get 192.168.1.10
RTNETLINK answers: Network unreachable
```

The second is the `unreachable default` catching the miss inside the VRF. The third asks the global table, which has never heard of the customer.

**What crossed the wire.** A capture on `pe1`'s `eth2` (`tcp port 179`) while Task 1 was applied caught the whole session start in about 1.2 seconds:

1. `pe1` opened the Transmission Control Protocol (TCP) connection from an ephemeral port to `ce1`'s port 179. Every packet `pe1` sent had IP Time to Live (TTL) 1. An eBGP peer is expected one hop away unless you configure `ebgp-multihop`.
2. Both sides sent an `OPEN`. `pe1` sent `my AS 65000`, `ID 10.255.0.1`; `ce1` sent `my AS 65100`, `ID 10.255.0.4`, Hold Time 180 s. The Multiprotocol Extensions capability on this session lists only Address Family Identifier (AFI) 1 with Subsequent Address Family Identifier (SAFI) 1. That is Internet Protocol version 4 (IPv4) unicast. The PE–CE session never carries VPNv4; that family lives on the `pe1`–`pe2` session in the default VRF.
3. `KEEPALIVE` messages confirmed the `OPEN`s. Then `ce1` sent one `UPDATE` with `10.255.0.4/32` and `192.168.1.0/24`: `ORIGIN IGP`, `AS_PATH 65100`, `NEXT_HOP 10.0.11.1`, `MULTI_EXIT_DISC 0`. An End-of-RIB marker followed.
4. About 60 ms later `pe1` sent the same two prefixes **back** to `ce1`, with `AS_PATH 65000 65100`, `NEXT_HOP 10.0.11.0` and no `MULTI_EXIT_DISC`. (RFC 4271 §5.1.4: a MED received from a neighboring AS must not be passed on to other ASes.)

Step 4 is not a bug. FRR's `neighbor PEER sender-as-path-loop-detection` would filter those routes before sending, but it is disabled by default. So the receiver discards them instead. RFC 4271 §9.1.2 says a route whose AS path contains the receiver's own AS should be excluded. `show bgp neighbors 10.0.11.0` on `ce1` counts them:

```text
    AS-PATH loop: 2
  0 accepted, 2 sent prefixes
```

The same rule will matter in `mpls-l3vpn-as-override-dataplane`: both customer sites use AS `65100`, so `ce2` will drop `ce1`'s routes for exactly this reason.

```figure
type: header
title: "AS_PATH attribute in pe1's UPDATE message to ce1"
note: "Layout from RFC 4271 §4.3 and RFC 6793 §4.1."
fields:
  - {name: Optional, short: O, bits: 1, value: 0, about: "Well-known attribute"}
  - {name: Transitive, short: T, bits: 1, value: 1}
  - {name: Partial, short: P, bits: 1, value: 0}
  - {name: Extended Length, short: E, bits: 1, value: 1, about: "Length field is 2 bytes instead of 1"}
  - {name: Unused, bits: 4, value: 0}
  - {name: Type Code, bits: 8, value: "2 (AS_PATH)"}
  - {name: Attribute Length, bits: 16, value: 10}
  - {name: Segment Type, bits: 8, value: "2 (AS_SEQUENCE)"}
  - {name: Segment Length, bits: 8, value: "2 (ASes)"}
  - {name: AS 1, bits: 32, value: 65000, highlight: true, about: "Prepended by pe1 when sending to an eBGP peer"}
  - {name: AS 2, bits: 32, value: 65100, highlight: true, about: "ce1's own AS: the loop ce1 detects"}
```

Each AS number is 4 bytes because both sides advertised the 4-octet AS capability (`32-Bit AS Number (65)` in both `OPEN` messages), and RFC 6793 §4.1 then requires 4-byte AS numbers in `AS_PATH`. The capture shows FRR setting the Extended Length flag (`Flags [TE]`) even though 10 bytes would fit a 1-byte length; RFC 4271 §4.3 allows either.

**Testing `ebgp-requires-policy`.** We re-enabled `bgp ebgp-requires-policy` in `pe2`'s VRF instance and cleared the session. `show bgp vrf cust-a summary` then showed this line. The session stays `Established`, but no route moves either way:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65100         9         9        4    0    0 00:00:09     (Policy) (Policy) N/A
```

```show
title: PE–CE BGP on pe1's customer port
text: Live. Keep this card active, then run `clear bgp vrf cust-a *` on pe1 to watch the session restart, ce1's routes arriving and pe1's copy going back with 65000 prepended.
live:
  link: pe1:eth2
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

> **Think about it:** Why did we add `ip route add table 100 unreachable default metric 4278198272` when creating the Linux VRF? What happens in the Linux IPv4 routing rule chain (`ip rule show`) if a VRF table has no matching route and no fallback unreachable entry?

```quiz
question: "Why does each Linux VRF table get an `unreachable default` route?"
choices:
  - text: "To make the VRF show up in `ip vrf`"
    why: "The VRF device exists without it; the route is about lookups."
  - text: "So that a lookup miss in the VRF ends there, instead of falling through the `ip rule` chain to the main table"
    correct: true
    why: "Without it, a customer packet with no VRF route could be routed by the provider's global table."
  - text: "To give the customer Internet access"
    why: "It does the opposite: it drops anything the VRF has no route for."
```

```quiz
question: "After Task 1, why is pe1's `ipv4 vpn` table still empty?"
choices:
  - text: "Because the eBGP session to ce1 is down"
    why: "The session is up and 192.168.1.0/24 is in table 100."
  - text: "Because VRF cust-a has no RD, RT or export to VPNv4 configured yet"
    correct: true
    why: "Routes only leave a VRF into VPNv4 once the VRF is told how to label and tag them; that is the next lab."
  - text: "Because p1 filters VPN routes"
    why: "p1 has no BGP; it can't filter anything BGP carries."
```

## Summary

- A Virtual Routing and Forwarding (VRF) instance gives each customer its own routing table on the Provider Edge (PE) router, so two customers can use the same private subnet.
- In the simple case, the port a packet arrives on decides which table is used. The customer can't change that by setting header fields.
- On Linux a VRF is a network device tied to its own kernel table. An interface joins the VRF by being enslaved to that device.
- A lookup that finds nothing in a VRF's table goes on to the next rules and ends in the main table. The catch-all unreachable default route stops that.
- External BGP suits the customer link because one BGP can talk to many customer routers and was designed for passing routes between organizations.
- FRRouting follows RFC 8212: without a policy, an external BGP session comes up but passes no routes. The lab turns that safeguard off; in production you leave it on.
- You brought up external BGP inside the customer's VRF on both PEs and showed that customer routes appear in table 100 and never in the global table.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual Routing and Forwarding (VRF) | A separate routing and forwarding table on the PE for one customer | Why VRFs exist |
| Attachment circuit | RFC 4364's name for the connection a customer packet comes in on | Why VRFs exist |
| Layer 3 master device | The Linux network device that represents a VRF and is tied to one kernel table | How Linux and FRR implement VRFs |
| Enslaved interface | A port attached to the VRF device, so its packets belong to that VRF | How Linux and FRR implement VRFs |
| l3mdev rule | The policy rule (named for the Layer 3 master device), at priority 1000, that sends a VRF's packets to that VRF's table | How Linux and FRR implement VRFs |
| Unreachable default | A catch-all route with a very high metric that ends a failed lookup inside the VRF | How Linux and FRR implement VRFs |
| Administrative distance | The first number in the brackets of a route line; 20 for external BGP | Reading show ip route vrf cust-a |
| (Policy) | What the summary shows instead of a prefix count when an external BGP session has no policy | Why no bgp ebgp-requires-policy |
| AS-path loop check | A router excludes a route whose AS path already contains its own AS number | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-vrf-pe-ce
```

## Security lens

- Without `maximum-prefix` limits on PE–CE eBGP sessions, a misconfigured or compromised CE (`ce1`) can flood VRF `cust-a` with a huge number of prefixes, such as a leaked full Internet table. That can exhaust PE memory and hurt every other tenant on the PE.
- On Linux, without the `unreachable default` fallback route in table `100`, a lookup miss in VRF `cust-a` falls through into the global `main` table. Customer traffic then leaks onto core infrastructure links.
- Notice it: `show bgp vrf cust-a summary` tracks received prefix counts (`PfxRcd`), and `ip route show table 100` confirms the `unreachable default` guard is present.
- Stop it: enforce `neighbor <ce> maximum-prefix`, inbound prefix-list filters (RFC 8212 is why some policy must exist at all, not a source for prefix lists), BGP TCP authentication, and always install the VRF unreachable default route on Linux.

## Further consideration

1. **VRF vs Virtual LAN (VLAN) isolation:** How does a Layer 3 VRF differ from a Layer 2 VLAN on a switch, and why do multi-tenant PEs often pair a customer 802.1Q subinterface with a VRF?
2. **PE–CE protocol choices:** Here Customer A runs eBGP with `pe1` and `pe2`. What changes operationally when a customer asks to run Open Shortest Path First (OSPF) on the PE–CE link instead (which you will build in `mpls-l3vpn-pe-ce-ospf`)?

## Reference

- [RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3): Virtual Routing and Forwarding (VRF) tables and PE–CE routing
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): default eBGP route propagation behavior without policies
- [RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1): why the permissive default was changed; authors J. Mauch, J. Snijders and G. Hankins, July 2017
- [RFC 4364 §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.1): an interface with no VRF uses the default table; a customer can't choose its table by writing header fields
- [RFC 4364 §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-7): how PEs learn routes from CEs, and the advantages and drawback of BGP for it
- [LWN, Proposal for VRF-lite - v3](https://lwn.net/Articles/652949/): David Ahern, Cumulus Networks, July 2015: the VRF device as a handle for a routing domain, separate from namespaces
- [Linux kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): VRF master devices, the `l3mdev` rule, and the `unreachable default metric 4278198272` fallback
- [FRR 10.4 BGP VRF documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `router bgp <asn> vrf <name>`
- [Linux net/core/fib_rules.c](https://github.com/torvalds/linux/blob/v6.8/net/core/fib_rules.c): a miss in one table moves on to the next rule
- [RFC 4271 §4.3, §5.1.4, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): AS_PATH encoding and Extended Length flag, MED not passed to other ASes, AS loop exclusion
- [RFC 6793 §4.1](https://www.rfc-editor.org/rfc/rfc6793.html#section-4.1): 4-byte AS numbers in AS_PATH once both sides advertise the capability
- [FRR 10.4 user docs, bgp.rst](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst): `sender-as-path-loop-detection` disabled by default; `(Policy)` in `show bgp summary` when `ebgp-requires-policy` finds no filter
- Live output from this lab (FRR 10.4.1, kernel 6.8): `ip rule show`, `ip route show table 100`, `ip route get`, the `tcp port 179` capture on `pe1:eth2`, `ce1`'s `AS-PATH loop: 2`, and the `(Policy)` test on `pe2`
- [Linux drivers/net/vrf.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/drivers/net/vrf.c): `FIB_RULE_PREF 1000`, the l3mdev rule added with the first VRF device
- [FRR source zebra/rt.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt.h): ROUTE_INSTALLATION_METRIC is 20, the fixed kernel metric zebra gives routes it installs (see also rt_netlink.c, where RTA_PRIORITY is set to it)
- [FRR source zebra/rt_netlink.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.c): distance = metric >> 24, metric = low 24 bits