# Routing basics

In the basics module a host sent anything far to its gateway, and the gateway "did the rest". This
module is the rest. A router takes each packet, looks up where it's going, and passes it one hop
closer. You'll build that lookup by hand, watch it fail over, run it for IPv6, and bend it with
tunnels and policy. This lesson gives you the ideas and the words first, with no commands.

## One hop at a time

No router knows the whole path. Each one knows only the **next hop**: the neighbouring router to
hand a packet to, and the interface that leads there. The next router makes its own decision, and
so on until a router finds the destination on one of its own local area networks (LANs) and delivers it. It's like
asking for directions in a strange town: each person points you to the next junction, not the
whole way.

At every hop the Internet Protocol (IP) header stays the same, from the sender to the destination,
but the frame around it is rebuilt for the next link. So each router still uses the Address
Resolution Protocol (ARP) to find the next hop's Media Access Control (MAC) address, just as a host
does for its gateway.

## The routing table, row by row

Every router keeps a **routing table**: one row per destination prefix, saying where to send
packets for it.

| Prefix | Next hop | Interface | Learned from |
|---|---|---|---|
| `10.1.1.0/24` | (directly connected) | `e1-1` | connected |
| `10.2.0.0/16` | `10.0.12.2` | `e1-2` | static |
| `10.2.5.0/24` | `10.0.13.3` | `e1-3` | static |
| `0.0.0.0/0` | `10.0.12.2` | `e1-2` | static (the default route) |

A packet for `10.2.5.9` matches three rows: `/16`, `/24` and the default `/0`, which matches
everything. The router picks the **longest match**, the most specific prefix: here the `/24`, so it
leaves by `e1-3`. A postal sorter works the same way: a pigeonhole for one street beats one for the
whole city, and the "everywhere else" tray only catches what nothing else does.

```mermaid
flowchart TD
  P["packet for 10.2.5.9"] --> Q{"which rows<br/>match?"}
  Q --> A["0.0.0.0/0"]
  Q --> B["10.2.0.0/16"]
  Q --> C["10.2.5.0/24"]
  C --> W["longest wins:<br/>send by e1-3"]
```

Routers keep two copies of this. The **Routing Information Base (RIB)** holds every route the router
knows, from every source. The **Forwarding Information Base (FIB)** holds only the winners, in a
form the hardware can look up millions of times a second. The RIB is the planning office; the FIB
is the signpost at the junction.

## Where routes come from

A router learns routes three ways:

- **Connected:** every interface with an address adds its own subnet. No work needed.
- **Static:** someone typed it in. Simple and predictable, but it never notices a failure on its
  own.
- **Dynamic:** routers tell each other what they can reach, with a routing protocol such as Open
  Shortest Path First (OSPF) inside a network or the Border Gateway Protocol (BGP) between networks.
  Later modules each take one apart.

A static route's next hop doesn't have to be a neighbour. It can be an address far away, which the
router then looks up again in its own table to find the real way out: a **recursive next hop**. If
that second lookup finds nothing, the route can't be used.

## Which source wins?

Sometimes two sources offer the same prefix: a static route and OSPF, say. Their metrics can't be
compared, like a price in dollars against a distance in miles. So each source has a fixed rank, its
**administrative distance**, also called **route preference**, and the lowest wins. A static route
ranks above OSPF everywhere; where BGP ranks depends on the vendor.

| Source | Distance (Cisco, FRR) | Preference (SR Linux) |
|---|---|---|
| connected | 0 | 0 |
| static | 1 | 5 |
| OSPF inside one area | 110 | 10 |
| BGP from another network | 20 | 170 |
| BGP inside your network | 200 | 170 |

The numbers differ by vendor; the idea doesn't. Give a static route a *worse* distance than OSPF and
it becomes a **floating static**: it sits unused until OSPF loses the route, then takes over, like
a spare tyre. And two routes equally good from one source can both be used, splitting flows across
them: **Equal-Cost Multi-Path (ECMP)**.

## Noticing failure fast: BFD

A router only moves to a backup when it knows the main path is dead. If a cable is unplugged, the
interface goes down at once. But often the failure is further away, behind a switch or a provider's
box, and the link light stays on. Routing protocols notice through missed hellos, which can take
tens of seconds.

**Bidirectional Forwarding Detection (BFD)** is a tiny protocol that does one job: two neighbours
send each other small packets every few hundred milliseconds. Miss three in a row and the path is
declared down. Interval times multiplier is the detection time: 300 ms × 3 is under a second.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: hears the neighbour
  Init --> Up: neighbour hears us too
  Up --> Down: three packets missed
```

## IPv6: what changes

IPv6 addresses are 128 bits, written as eight groups of four hex digits, with one run of zero
groups shortened to `::`. `2001:db8:1::10` is `2001:0db8:0001:0000:0000:0000:0000:0010`. A LAN is
almost always a `/64`: the first half names the network, the second half the host.

Every IPv6 interface also gives itself a **link-local** address, starting `fe80::`, before anything
else is set. It only works on that one link, and routers use it to talk to their neighbours, so a
routing table's next hops are often `fe80::` addresses.

IPv6 has no ARP and no broadcast. **Neighbor Discovery (ND)** does the job with Internet Control
Message Protocol (ICMP) messages instead, sent to **multicast** addresses that only the right
hosts listen to: one group per possible address, not "everybody". It's like asking for "the
person called Sam" over the radio channel only Sams tune into, instead of shouting in the office.

| Message | Who sends it | Says |
|---|---|---|
| Neighbor Solicitation | any host | "who has `2001:db8:1::1`?" |
| Neighbor Advertisement | the owner | "it's me, at this MAC" |
| Router Solicitation | a new host | "any routers here?" |
| Router Advertisement (RA) | a router | "I'm a gateway; this LAN is `2001:db8:1::/64`" |

From a Router Advertisement, a host can build its own address, with no server:
**Stateless Address Autoconfiguration (SLAAC)**. Before using any address, it checks nobody else
has it, **Duplicate Address Detection (DAD)**. A network that wants to hand out addresses centrally
still can, with DHCPv6, the IPv6 version of the address service from the basics module.

## IPv6 and big packets

In IPv4 a router may cut a packet that's too big for the next link into fragments. IPv6 routers
never do. They drop it and send the sender an ICMP **Packet Too Big**, carrying the link's
Maximum Transmission Unit (MTU). The sender then sends smaller packets. Finding the smallest MTU on
a path this way is **Path MTU Discovery (PMTUD)**.

That only works if the Packet Too Big gets back. A firewall that drops "all ICMP" breaks it:
small packets work, large ones vanish, and a web page half-loads and hangs. Every IPv6 link must
carry at least 1,280 bytes, so that size is always safe.

## A gateway that doesn't fail: VRRP

Hosts have one gateway address. If that router dies, every host on the LAN is cut off, even with a
second router sitting right next to it. Hosts don't run routing protocols, so they can't find the
other one themselves.

The **Virtual Router Redundancy Protocol (VRRP)** lets two routers share one **virtual** gateway
address, with a virtual MAC to go with it. One router, the **master**, answers for it; the other
listens. If the master's announcements stop, the backup takes over the same address within a
second or two, and the hosts never notice. The router with the higher **priority** is master.

```mermaid
flowchart TD
  H["hosts: gateway 10.1.1.1"] --> V["virtual 10.1.1.1"]
  V --> A["r1, priority 200:<br/>master"]
  V -.-> B["r2, priority 100:<br/>backup"]
```

## Bending the rules: VRFs, tunnels and policy

Plain routing has one table and looks only at the destination. Three tools in this module change
that.

A **Virtual Routing and Forwarding (VRF)** instance is a separate routing table inside one router.
Two customers can both use `10.0.0.0/24`, each in its own VRF, and never see each other. It's one
building with separate, locked flats. Letting routes cross between VRFs, **leaking**, is possible
but has to be done on purpose.

A **tunnel** puts a packet inside another IP packet, addressed to the far end of the tunnel. The
routers in between see only the outer header. Generic Routing Encapsulation (GRE) is the classic
one. Every extra header eats into the MTU, so a tunnel brings back the big-packet problem above.

**Policy-Based Routing (PBR)** chooses the next hop by something other than the destination: the
source address, say, so one customer's traffic leaves by its own link. It's powerful and hard to
troubleshoot, because the routing table no longer tells the whole story.

Finally, **redistribution** copies routes from one source into another, static routes into OSPF
for example. Done in both directions between two protocols, it can loop routes round forever, so
routes are marked with **tags** to say where they came from.

## Check your understanding

1. A router has `10.0.0.0/8`, `10.20.0.0/16` and `0.0.0.0/0`. Which row does a packet for
   `10.20.30.40` use, and which does one for `11.1.1.1` use?

   <details class="deeper"><summary>Answer</summary>

   `10.20.30.40` matches all three; the `/16` is longest, so it wins. `11.1.1.1` matches only the
   default route.

   </details>

2. A static route and OSPF both offer `192.168.5.0/24`. Which one goes into the FIB, and how would
   you make the static one a backup instead?

   <details class="deeper"><summary>Answer</summary>

   The static route, because its distance is lower. Give it a distance higher than OSPF's, and it
   floats: unused until the OSPF route disappears.

   </details>

3. BFD sends every 200 ms with a multiplier of 3. How long until a dead path is noticed?

   <details class="deeper"><summary>Answer</summary>

   About 600 ms: three missed packets of 200 ms each.

   </details>

4. Over a new tunnel, pings work but large file copies hang. What's the likely cause?

   <details class="deeper"><summary>Answer</summary>

   The tunnel's extra header has made the path MTU smaller, and the "too big" messages that would
   tell the sender aren't getting back, often because something filters ICMP.

   </details>

## Where you'll see this

Four concept lessons in this module go deeper before each group of labs:

- `routing-reading-forwarding-and-liveness`: the IP forwarding pipeline, RIB vs FIB, longest-prefix match, recursive next hops, ECMP, and BFD in detail.
- `routing-reading-ipv6-nd-and-mtu`: IPv6 scopes, modified EUI-64, Neighbor Discovery, Neighbor Unreachability Detection, SLAAC, DAD, extension headers, and PMTUD.
- `routing-reading-gateway-and-route-choice`: VRRPv3 state machine and timers, vendor administrative distance, and redistribution loops and tags.
- `routing-reading-isolation-tunnels-and-policy`: VRFs and route leaking, GRE and IP-in-IP encapsulation, MTU overhead, and Policy-Based Routing.

And the hands-on labs:

- `routing-static`: next hops, the RIB and FIB, longest match, recursive next hops, floating
  statics and ECMP.
- `routing-bfd`: BFD states, timers and fast failover of a static route.
- `routing-ipv6-nd`: link-local addresses, neighbor discovery, SLAAC, DAD and DHCPv6.
- `routing-ipv6-mtu`: routers that don't fragment, Packet Too Big and PMTUD.
- `routing-vrrp`: a virtual gateway, priority and preemption.
- `routing-route-selection`: administrative distance and route preference.
- `routing-redistribution`: copying routes between sources, loops and tags.
- `routing-vrf-lite`: several routing tables, and leaking between them.
- `routing-tunnels`: GRE, the MTU cost and recursive routing.
- `routing-pbr`: routing on the source and the protocol.
- `routing-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
