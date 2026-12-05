# Internet edge basics

The **edge** is where your network meets everyone else's: the border routers that run the Border
Gateway Protocol (BGP) with your upstream providers, your peers and your customers. Everything bad on
the Internet arrives there first. This module covers what an edge engineer does every day: keeping
false routes out, keeping your own sessions safe, steering traffic across two providers, and
fighting floods. This lesson comes first: the ideas and words the labs assume, with no commands.

## The problem: BGP believes what it's told

When a neighbour announces "I can reach 203.0.113.0/24", plain BGP has no way to check. It takes the
word of whoever sent it, applies your policy, and if the route looks best, uses it. That worked when
the Internet was a few hundred universities who knew each other. With some 75,000 Autonomous Systems
(ASes), it means one mistake, or one liar, can pull other people's traffic to the wrong place.

Two kinds of false route matter most, and much of this module is about catching them:

- a **hijack**: someone announces addresses that aren't theirs;
- a **leak**: someone passes on a real route they had no business passing on.

## Hijacks and RPKI

In an **origin hijack**, AS 65004 announces 203.0.113.0/24, which belongs to a bank in AS 65003.
Routers that hear the false route over a shorter path believe it, and the bank's customers end up at
an impostor's server. Often it's a typo, not malice; the effect is the same.

The fix is a signed register of who may announce what: the **Resource Public Key Infrastructure
(RPKI)**. Each **Regional Internet Registry (RIR)**, one of the five bodies that hand out addresses and
AS numbers, signs certificates for the address holders. The holder then signs a **Route Origin
Authorization (ROA)**: "203.0.113.0/24, up to /24, may be originated by AS 65003."

It's like a land registry: anyone can claim a house, but the registry says whose name is on the deed.

```mermaid
flowchart TD
  R["RIR: signs that the bank<br/>holds 203.0.113.0/24"] --> O["bank signs a ROA:<br/>AS 65003 may originate it"]
  O --> C["RPKI cache: fetches and<br/>checks every ROA"]
  C --> E["edge router: gets the<br/>list over RTR"]
```

Your router doesn't check signatures itself. A separate **RPKI cache** fetches and verifies all the
ROAs and hands the router a simple list over the **RPKI-to-Router (RTR)** protocol. The router then
does **Route Origin Validation (ROV)**: for each route, it compares the prefix and the last AS in the
AS path, the **origin**, against the list.

| Result | Meaning | Usual action |
|---|---|---|
| valid | a ROA matches prefix, length and origin | accept |
| invalid | a ROA covers the prefix but origin or length is wrong | drop |
| not found | no ROA covers the prefix | accept (many prefixes still have none) |

The hijack above comes out **invalid**, because the ROA names AS 65003, not 65004. The ROA's maximum
length matters too: if it says "up to /24", a hijacker's more specific /25 is invalid as well.

## Leaks, valley-free routing and BGP roles

Networks connect as **customer**, **peer** or **provider**. Money decides what flows where: you send
your customers everything, but routes from one peer or provider go only to your customers, never to
another peer or provider. Drawn as a hill, a good path goes up through providers, across at most
one peer link at the top, and down to customers: **valley-free**.

```mermaid
flowchart TD
  A["AS 65010<br/>customer"] -->|up| P["AS 65020<br/>provider"]
  P -->|across| Q["AS 65030<br/>peer"]
  Q -->|down| B["AS 65040<br/>customer"]
```

A **route leak** breaks that shape: a small customer with two providers passes routes from one
provider to the other. Suddenly a large provider sends a share of its traffic through a small office
link, which melts. ROV doesn't help here: the origin is genuine, only the path is wrong.

Defences, from old to new: filter what each customer may send you (a list of their prefixes, often
built from the **Internet Routing Registry (IRR)**), cap how many prefixes a session may bring (a
**maximum-prefix** limit tears it down on a flood), and declare **BGP roles**. With roles, both ends
of a session say which side is customer and which is provider. Routes going down to a customer or
across to a peer then carry an **Only to Customer (OTC)** attribute; a router that receives an
OTC-marked route from a customer knows it's a leak.

**Autonomous System Provider Authorization (ASPA)** goes further. Each AS publishes, in the RPKI, the
list of its providers. A router can then check every hop of an AS path, not just the origin, and
spot a leak or a forged path anywhere along it. ASPA is new, so its lab may be partly simulated.

## Protecting the sessions themselves

A BGP session is a Transmission Control Protocol (TCP) connection to port 179, and anything that can
reach that port can try to disturb it. An edge router protects its sessions in layers:

- **Generalized TTL Security Mechanism (GTSM)**: the neighbour sends with a Time to Live (TTL) of
  255, and every router on the way takes one off. A packet from a direct neighbour arrives with 255
  (or 254, depending on the router); anything lower came from further away and is dropped. An
  attacker across the Internet can't fake a packet that's taken no hops.
- **Authentication**: both ends share a key and sign each segment. The old way is TCP Message Digest
  5 (MD5); the newer **TCP Authentication Option (TCP-AO)** uses stronger algorithms and lets you
  change keys without dropping the session.
- **Bogon and martian filters**: drop routes for addresses that should never appear on the
  Internet, such as 10.0.0.0/8, 192.168.0.0/16 or 0.0.0.0/8.
- **Control-plane protection**: only known neighbours may reach port 179 at all.

## Watching BGP: BMP

To see what a router learned, you'd normally log in and look. With hundreds of routers and a million
routes each, that doesn't scale, and it hides what a peer sent before your filters threw it away.
The **BGP Monitoring Protocol (BMP)** has the router stream everything to a collector: every peer
going up or down, and every route both **before and after** your policy. It's a security camera
rather than a guard who walks round once an hour.

## Two upstreams: multihoming and traffic engineering

Most edge networks buy transit from two providers, so one failure doesn't cut them off. That's
**multihoming**. With two ways out comes the question of which one to use: **traffic engineering**.
The two directions are very different.

**Outbound** (your traffic leaving) is your decision. Set a higher LOCAL_PREF on routes from the
provider you prefer, and every router in your network follows it.

**Inbound** (traffic coming to you) is decided by everyone else's routers, so you can only *ask*:

| Tool | How it asks |
|---|---|
| AS path prepending | repeat your own AS number on one provider, so that path looks longer |
| Multi-Exit Discriminator (MED) | tell one provider which of your links to use; it may ignore it |
| more-specific prefixes | announce two /24s on one side and the /23 on both; the longest match wins |
| provider communities | tags the provider acts on, such as "prepend twice towards Europe" |

A remote network that sets its own LOCAL_PREF looks at your prepends last, if at all. That's why the
module calls inbound a request, not a command.

## Peering at an IXP

Paying a provider to reach a network in the same city wastes money. At an
**Internet Exchange Point (IXP)**, hundreds of networks plug into one shared switch and swap traffic
directly, for free. Agreeing a separate session with each is **bilateral** peering. Instead, most
networks peer with the IXP's **route server**, which collects everyone's routes and hands each
member the ones it's allowed: **multilateral** peering, one session instead of hundreds. The route
server stays out of the AS path, so routes look as if they came straight from the member. Large
communities tell it where to announce your routes.

## Spoofing: BCP 38 and uRPF

Every packet carries a source address, and nothing in the Internet Protocol (IP) checks it. An attacker can send packets
with *your* address as the source to thousands of servers, whose replies then all come to you: a
**reflection attack**. The fix belongs at the edge where the packets enter the Internet.

**Best Current Practice (BCP) 38** says: on each customer link, only accept packets whose source is
an address that customer owns. **unicast Reverse Path Forwarding (uRPF)** automates it by asking the
routing table "would I send traffic *to* this source back out of the interface it came in on?"

| Mode | Accepts a packet if… | Catch |
|---|---|---|
| strict | the best route to the source points out of the arrival interface | breaks multihomed customers whose return path differs |
| loose | any route to the source exists | catches only unrouted sources |
| feasible-path | any route to the source, best or not, points out of the arrival interface | needs the customer's routes on that link |

## Floods: DDoS and blackholing

In a **Distributed Denial of Service (DDoS)** attack, thousands of machines send more traffic at one
address than its links can carry. Your filters can't help when the pipe from your provider is
already full; the traffic must be dropped *before* it reaches you.

With **Remotely Triggered Blackhole (RTBH)** routing you announce the attacked address, say
203.0.113.10/32, tagged with the BLACKHOLE community (65535:666). Your providers then drop all
traffic to it at their edge. The victim address goes offline, but everything else stays up: sacrifice
one house to save the street. FlowSpec refines this by sending finer rules, such as "drop User Datagram
Protocol (UDP) from port 123 to this address", over BGP.

## The IPv6 edge

The same ideas apply to IPv6 with different numbers. A site normally gets a /48, so edge filters
accept nothing longer than a /48 from the Internet, where IPv4 stops at a /24. IPv6 has its own
bogon list (for example the documentation block 2001:db8::/32). And there's no Network Address
Translation (NAT) to hide behind: a multihomed IPv6 site announces the same provider-independent
prefix to both upstreams, so the filters and ROAs have to be right for both.

## Check your understanding

1. A ROA says "198.51.100.0/22, up to /22, AS 65020". A route arrives for 198.51.100.0/24 with origin
   AS 65020. Valid, invalid or not found?

   <details class="deeper"><summary>Answer</summary>

   Invalid. The ROA covers the prefix and the origin matches, but the /24 is longer than the maximum
   length /22 allows.

   </details>

2. Why doesn't ROV stop a route leak?

   <details class="deeper"><summary>Answer</summary>

   In a leak the origin is genuine, so ROV says valid. The fault is in the middle of the path, which
   ROV doesn't look at. OTC and ASPA look at the path.

   </details>

3. You prepend your AS three times towards provider A, but most traffic still comes in through A.
   Name one reason.

   <details class="deeper"><summary>Answer</summary>

   Some remote networks, or A itself, prefer the route with LOCAL_PREF, which is compared before the
   AS path length. Prepending only asks.

   </details>

4. A customer is multihomed to you and to another provider, and sometimes sends traffic out through
   you that will return through the other provider. Which uRPF mode drops it?

   <details class="deeper"><summary>Answer</summary>

   Strict mode: your best route to the customer's source may point at the other provider, not at the
   customer's link with you. Feasible-path mode accepts it.

   </details>

## Where you'll see this

- `inet-reading-rpki-and-leaks`: deep dive on RPKI, RTR, ROV, route leaks and BGP roles.
- `inet-rpki-rov`: hijacks, ROAs, the RTR cache and valid, invalid and not found.
- `inet-route-leaks`: valley-free routing, leaks, BGP roles and OTC.
- `inet-session-hardening`: GTSM, TCP-AO and bogon filters.
- `inet-bmp-monitoring`: BMP and routes before and after policy.
- `inet-reading-multihoming-and-peering`: deep dive on multihoming, communities, IXPs and route servers.
- `inet-multihoming-te`: outbound with LOCAL_PREF, inbound with prepends, MED and more-specifics.
- `inet-ixp-route-servers`: IXPs and route servers.
- `inet-reading-spoofing-and-ddos`: deep dive on source spoofing, BCP 38, uRPF, RTBH and FlowSpec.
- `inet-anti-spoofing`: BCP 38 and the uRPF modes.
- `inet-ddos-rtbh`: DDoS and blackholing.
- `inet-ipv6-edge`, `inet-aspa` and `inet-troubleshooting-2`: the IPv6 edge, ASPA, and faults from all of the above.
