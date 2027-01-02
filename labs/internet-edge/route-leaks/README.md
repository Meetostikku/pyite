# Route leaks and BGP roles

## Introduction

**What it is.** A route leak is a real route sent where it doesn't belong. The Autonomous System
(AS) that originated it is genuine, so route origin validation sees nothing wrong, yet the route
pulls traffic through a network that never agreed to carry it. The cause is usually a mistake in one
network's export policy, and the Border Gateway Protocol (BGP) itself carries routes, not the
business deals that say where they may go.

**Where it came from.** `inet-primer` told why BGP takes a neighbor's word, and `inet-rpki-rov`
checked who may originate a prefix. Leaks needed their own definition first. When Kotikalapudi
Sriram and four co-authors wrote Request for Comments (RFC) 7908 in 2016, frequent incidents were
called route leaks, and the authors wanted a clear technical definition and a list of the common
forms before anyone pursued solutions ([RFC 7908 §1](https://www.rfc-editor.org/rfc/rfc7908.html#section-1)).
They built the list of types from documented incidents, so it describes what had really happened
and doesn't claim to be complete. RFC 9234, with BGP roles and the Only to Customer (OTC) attribute,
followed in 2022. Part 1 retells one of those incidents, from June 2019.

**Where this lab fits.** This is the second hands-on lab of the Internet edge module, after
`inet-rpki-rov`. You watch a customer leak one provider's routes to another, stop it with BGP
roles and OTC, and add a maximum-prefix limit as the backstop.
`inet-session-hardening` comes next; `inet-aspa` later adds a signed check on the path.

## Before you start

<!-- only: srl -->
- `bgp-policy-communities-valley-free`: how a network treats customers, peers and providers differently (Gao-Rexford policy), how local preference ranks their routes, and which routes may be exported to whom (valley-free export).
<!-- /only -->
<!-- only: frr -->
- `bgp-policy-communities-valley-free-frr`: how a network treats customers, peers and providers differently (Gao-Rexford policy), how local preference ranks their routes, and which routes may be exported to whom (valley-free export).
<!-- /only -->
- `inet-rpki-rov`: the difference between who *originates* a route and the path it took, and what route origin validation checks.

## Scenario

You run `isp1` (Autonomous System (AS) 65001). One of your customers, `cust` (AS 65010), is
**multihomed**: it buys transit from you and from `isp2` (AS 65002), and uses `isp2` as its
primary. Both providers peer with `cdn` (AS 65003), a Content Delivery Network (CDN) that hosts a
popular site on `198.51.100.10`.

Your users (`client`) should reach the CDN over your direct peering link. Today they're going the
long way, through your customer's small network. Nothing is broken, and nobody has hijacked
anything. Your customer is simply passing routes from one provider to the other. That's a
**route leak**.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `isp1` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → cust; eth2 `10.0.3.0/31` → cdn; eth3 `192.168.1.1/24` → client |
| `isp2` | the customer's other provider (FRR) | 65002 | lo `10.255.0.2`; eth1 `10.0.2.0/31` → cust; eth2 `10.0.4.0/31` → cdn |
| `cdn` | content network, peers with both Internet Service Providers (ISPs) (FRR) | 65003 | lo `10.255.0.3`; eth1 `10.0.3.1/31`; eth2 `10.0.4.1/31`; eth3 `198.51.100.1/24` → web |
<!-- only: srl -->
| `cust` | multihomed customer (SR Linux) | 65010 | system0 `10.255.0.10`; e1-1 `10.0.1.1/31`; e1-2 `10.0.2.1/31`; e1-3 `203.0.113.1/24` → office |
<!-- /only -->
<!-- only: frr -->
| `cust` | multihomed customer (FRR) | 65010 | lo `10.255.0.10`; eth1 `10.0.1.1/31`; eth2 `10.0.2.1/31`; eth3 `203.0.113.1/24` → office |
<!-- /only -->
| `client` | your users | | `192.168.1.10` |
| `web` | the CDN's server | | `198.51.100.10` |
| `office` | the customer's Local Area Network (LAN) | | `203.0.113.10` |

<!-- only: srl -->
`isp1` already applies the customer/peer policy from `bgp-policy-communities-valley-free`:
<!-- /only -->
<!-- only: frr -->
`isp1` already applies the customer/peer policy from `bgp-policy-communities-valley-free-frr`:
<!-- /only -->

- routes from customers get local preference 200, routes from peers 100;
- only your own and your customers' routes are sent to peers.

## Concepts for this lab

For a deeper look at how route leaks interact with Resource Public Key Infrastructure (RPKI) and
Border Gateway Protocol (BGP) roles across the Internet edge, read `inet-reading-rpki-and-leaks`.
Everything you need for this lab is taught here.

### Business relationships and valley-free routing

**The gist:** every link between two networks is also a business deal, and the deal decides which
routes may cross it.

Every external BGP link reflects one of three commercial agreements:

| Your neighbor is a… | The deal |
|---|---|
| **customer** | pays you for global reachability |
| **provider** | charges you for global reachability |
| **peer** | swaps traffic with you settlement-free (neither side pays), but only for each other's customer cones (each side's customers, their customers, and so on) |

Those contracts produce the **Gao-Rexford valley-free rule**:

- Routes learned from a customer may be exported to everyone.
- Routes learned from a peer or a provider may be exported **only to customers**.

Read the rule as "who pays for this traffic?" If you pass one provider's routes to another provider,
you have offered to carry traffic between two companies you pay, across links you pay for. Nobody
in that arrangement is paying you. Customers do pay, so they get every route you have.

The rule is named after Lixin Gao and Jennifer Rexford. They proved that routing settles if each
network follows a few local guidelines, the main one being to prefer customer routes over peer and
provider routes. No coordination is needed, and providers have a financial reason to comply, because a
provider doesn't pay its customer to carry traffic
([Gao and Rexford, 2001](https://www.cs.princeton.edu/~jrex/papers/sigmetrics00.long.pdf)). That is
where the local preference of 200 for customers comes from.

<details class="deeper"><summary>Going deeper: where the valley-free rule comes from</summary>

**Where the valley-free rule comes from.** Lixin Gao and Jennifer Rexford published these export rules in 2001 as part
of an answer to a different problem. BGP lets every network choose its own policy, and studies had
shown that conflicting policies can make routes oscillate without ever settling. The obvious cure
was a global registry that checks everyone's policies against each other. They turned it down: many
providers wouldn't reveal their policies or keep the registry current, and even with complete data
the check is computationally intractable
([Gao and Rexford, 2001](https://www.cs.princeton.edu/~jrex/papers/sigmetrics00.long.pdf)). Their local guidelines were the alternative.

</details>

The cost is that the export half of the rule lives only in each network's own configuration. BGP
carries routes, not contracts, so nothing in the original protocol notices when someone breaks it.

### What a route leak is

A **route leak** (Request for Comments (RFC) 7908) happens when a router breaks that export rule.
For example, a multihomed customer learns a prefix from Provider 2 and re-advertises it back up to
Provider 1. RFC 7908 §3 names six types of leak:

| Type | What happens |
|---|---|
| 1, **hairpin turn** | a route from one provider goes up to another provider (this lab) |
| 2 | a route from a peer goes to another peer |
| 3 | a route from a provider goes to a peer |
| 4 | a route from a peer goes to a provider |
| 5 | a prefix is re-originated |
| 6 | internal prefixes leak into public BGP (Part 3) |

Why bother with numbered types? They sort leaks by what can catch them. Types 1 to 4 are the same mistake, a learned
route sent across the wrong kind of link, and differ only in who sits at each end
([RFC 7908 §4](https://www.rfc-editor.org/rfc/rfc7908.html#section-4)). This lesson's own reasoning: a check that knows the
relationships can catch all four, while Type 6 involves no learned route at all, so it needs a
different defense.

The origin AS of a leaked route is genuine. So Route Origin Validation (ROV) marks leaked routes
**Valid** and cannot stop them. (The exceptions are Type 5, where the leaker replaces the origin, and
leaks of more-specific prefixes that a Route Origin Authorization (ROA) doesn't allow.) Part 1
shows what a leak does to your own best-path choice.

### BGP roles and the Only to Customer (OTC) attribute

**The gist:** each side of a session says what the relationship is. Routes then carry a stamp that
means "customers only from here on". A router that sees the stamp where it shouldn't be has found
a leak.

Operators already marked routes by configuration before this existed. A common way is a BGP
community: tag a route as "learned from a provider" on the way in, and refuse to export that tag
upward. It works, but only inside your own configuration. Nothing checks that your idea of the relationship matches your
neighbor's, and one forgotten session leaks. RFC 9234 names exactly that gap as
its reason to exist, and moves the job from each operator's policy into BGP itself
([RFC 9234 §1](https://www.rfc-editor.org/rfc/rfc9234.html#section-1)).

RFC 9234 builds this into the protocol with two pieces.

Each piece covers for the other. The role is agreed between two neighbors, so it catches a
misconfigured session. The stamp travels with the route, so it catches a mistake made several
networks away.

**1. The BGP Role capability (RFC 9234 §4).** In the BGP `OPEN` message, each router advertises
Capability Code `9` (1 byte) stating its local role:

| Role | Value | Valid pair |
|---|---|---|
| `provider` | `0` | `customer` |
<!-- only: srl -->
| `rs` (route server) | `1` | `rs-client` |
<!-- /only -->
<!-- only: frr -->
| `rs` (route server; FRR's keyword is `rs-server`) | `1` | `rs-client` |
<!-- /only -->
| `rs-client` | `2` | `rs` |
| `customer` | `3` | `provider` |
| `peer` | `4` | `peer` |

A route server usually sits at an Internet exchange point and passes routes between the networks there,
which are its clients.

If the two ends advertise roles that don't pair, the session fails with a `NOTIFICATION` (`OPEN`
Message Error, subcode `11`, Role Mismatch). In non-strict mode (FRR's default), a peer that omits
the capability is still accepted.

Why negotiate the role instead of just configuring it? A wrong role does damage quietly: set your
provider to "customer" by mistake and your router will happily export other providers' routes to it.
Comparing both ends' claims when the session opens turns that silent leak into a session that
refuses to start, with a reason in the output ([RFC 9234 §8](https://www.rfc-editor.org/rfc/rfc9234.html#section-8)).

Accepting a neighbor that says nothing is the price of deployment. The RFC does this for backward
compatibility, and strongly discourages making strict mode the default, because a software update
could then keep working sessions from coming back up ([RFC 9234 §4.2, §8](https://www.rfc-editor.org/rfc/rfc9234.html#section-4.2)). Your
own role still applies on such a session, which is what makes Task 1 work against a customer that
has never heard of roles.

**2. The Only to Customer (OTC) attribute (RFC 9234 §5).** This is an **optional transitive** path
attribute (type code `35`) carrying a 4-byte Autonomous System Number (ASN). Optional means not
every router has to understand it. Transitive means even routers that do not implement RFC 9234
pass it on (RFC 4271 §5).

That choice is what makes the stamp useful before everyone upgrades. BGP drops an unknown
non-transitive attribute, so such a stamp would vanish at the first old router, which in this lab
is the very router doing the leaking. An unknown transitive attribute must be passed along, with
the Partial flag set to show that someone on the way didn't understand it
([RFC 4271 §5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5)).

The cost is trust. The stamp isn't signed, so a network can strip it and then leak the route
undetected ([RFC 9234 §8](https://www.rfc-editor.org/rfc/rfc9234.html#section-8)). OTC is built to catch misconfiguration, not an attacker.

```figure
type: header
title: Only to Customer (OTC) path attribute
note: "Layout from RFC 9234 §5. Flags from RFC 4271 §4.3."
fields:
  - {name: Optional, short: O, bits: 1, value: 1, about: "Optional attribute: not every router must understand it"}
  - {name: Transitive, short: T, bits: 1, value: 1, about: "Passed on even by routers that don't understand it"}
  - {name: Partial, short: P, bits: 1, about: "Set when a router along the way didn't understand it"}
  - {name: Extended Length, short: E, bits: 1, value: 0, about: "0: the Length field is one byte"}
  - {name: Unused flags, short: Unused, bits: 4, about: "Sent as zero"}
  - {name: Attribute Type Code, short: Type, bits: 8, value: 35, about: "35 means OTC"}
  - {name: Length, bits: 8, value: 4, about: "Value length in bytes"}
  - {name: OTC AS Number, short: OTC AS, bits: 32, highlight: true, about: "The AS that first sent the route toward a customer, peer or rs-client"}
```

Once a router knows its role on a session, it applies five automatic rules. Three of them look at
routes coming in and two at routes going out. Together they answer one question: has this route
already started downhill (been sent to a customer, or across to a peer)? They are listed here in the same order as the table in Part 2:

1. **Ingress from customer or rs-client:** if *any* OTC is present, the route went downhill and is
   now climbing back up. **Drop it as a route leak.**
2. **Ingress from peer:** if OTC is present and does not equal the peer's own AS, **drop it**.
3. **Ingress from provider, peer, or rs:** if no OTC is present, stamp OTC = *remote AS*.
4. **Egress to customer, peer, or rs-client:** if no OTC is present, stamp OTC = *local AS*.
<!-- only: srl -->
5. **Egress to provider, peer, or rs:** if OTC is present, **don't send the route**. A role-aware
   customer therefore can't leak in the first place.
<!-- /only -->
<!-- only: frr -->
5. **Egress to provider, peer, or rs:** if OTC is *already* present, **don't send it**: the route
   is for customers only. This is how a role-aware customer stops its own leak before it leaves.
<!-- /only -->

Rules 3 and 4 look redundant, since both add a stamp. The overlap is deliberate. Whether the sender
stamps on the way out or the receiver on the way in, the value is the same AS number, so one
upgraded router per link is enough. The authors say this makes the scheme more robust and rewards early
adopters ([RFC 9234 §5](https://www.rfc-editor.org/rfc/rfc9234.html#section-5)). They also forbid giving operators a way to modify the
rules.

<!-- only: srl -->
RFC 9234 says a leaked route "MUST be considered ineligible" ([RFC 9234 §5](https://www.rfc-editor.org/rfc/rfc9234.html#section-5)),
which RFC 4271 defines as excluded from route selection, so it cannot become the best path. In FRR it
no longer appears as a usable path.
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: where the role sits in the session-opening message</summary>

A BGP session starts with each side sending an `OPEN` message (RFC 4271 §4.2): version 4, its AS
number, the hold time, its BGP identifier, and a list of **optional parameters**. Capabilities
(RFC 5492) travel inside those parameters as type-length-value triples: a 1-byte code, a 1-byte
length, then the value. The role capability is code `9`, length `1`, and one byte of role. A typical
FRR `OPEN` carries several next to it: multiprotocol (code `1`, which address families), route
refresh (`2`), four-octet AS numbers (`65`), graceful restart (`64`) and others.

Because the role rides in the `OPEN`, it's fixed for the life of the session. Changing
`local-role` on one side changes nothing the other side sees until the session is re-established.
And because it's a capability, an old router that doesn't know code `9` simply ignores it. That is
why non-strict mode exists: roles can be rolled out one session at a time.

</details>
<!-- /only -->

### Maximum-prefix limits (RFC 4486)

**The gist:** count the routes a neighbor sends, and close the session if the count jumps past a
cap.

A limit like this knows nothing about which routes are right. That is its strength: it needs no
registry data, no roles and no cooperation from the neighbor, only a rough idea of how many routes
are normal. It also protects the router itself, whose memory has to hold whatever a neighbor sends
([RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)).

OTC cannot catch an RFC 7908 Type 6 leak, such as a customer accidentally exporting its own
internal static routes. Those routes never went downhill, so they carry no OTC stamp. A
**maximum-prefix** limit is the backstop: it caps how many prefixes a neighbor may send.

- Crossing the cap tears down the session with a `NOTIFICATION`: error code `6` (Cease), subcode
  `1` (**Maximum Number of Prefixes Reached**, RFC 4486 §3).
<!-- only: srl -->
- An optional warning threshold logs early warnings first. FRR's default is `75%`
  ([FRR source, bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h)).
<!-- /only -->
<!-- only: frr -->
- An optional warning threshold logs early warnings first. FRR's default is `75%`.
<!-- /only -->
- `restart <minutes>` retries the session automatically after that time, so an operator does not
  have to clear it by hand.

Closing the session is a choice, not the only option. BGP's specification lets a router either
discard the prefixes over the limit and keep the session, or close it
<!-- only: srl -->
([RFC 4271 §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7)). This lesson's own reasoning: discarding sounds gentler,
but then the routes that survive are the ones that arrived first, not the legitimate ones.
<!-- /only -->
<!-- only: frr -->
([RFC 4271 §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7)). Discarding sounds gentler, but the RFC's option (a) discards the *new*
prefixes that arrive after the cap, whether or not they are legitimate.
<!-- /only -->

The subcode exists to help operators match up events and diagnose peering problems
([RFC 4486 §1](https://www.rfc-editor.org/rfc/rfc4486.html#section-1)). You'll use exactly that in Part 3, when the reset line names the
reason.

<details class="deeper"><summary>Going deeper: the Cease subcodes</summary>

**The Cease subcodes.** The subcode was added in 2006 by Enke Chen of Cisco Systems and Vincent Gillet of France Telecom.
<!-- only: srl -->
Until then, RFC 4271 defined no Cease subcodes, so a Cease message had no standard way to say why the
session was closed ([RFC 4486 §1](https://www.rfc-editor.org/rfc/rfc4486.html#section-1)).
<!-- /only -->
<!-- only: frr -->
Until then, a Cease message had no standard way to say why the session was closed ([RFC 4486 §1](https://www.rfc-editor.org/rfc/rfc4486.html#section-1)).
<!-- /only -->

</details>

### Reading the `show` output in this lab

| Command | Look at | What it tells you |
|---|---|---|
| `show bgp ipv4 unicast 198.51.100.0/24` | first line of each path block | the `AS_PATH`: leftmost = neighbor, rightmost = origin |
| | the line after it | the next hop |
| | `localpref` | the Local Preference |
| | `otc <ASN>` | the RFC 9234 Only to Customer stamp |
| | `best (<reason>)` | which step of the BGP decision process selected the winner (Part 1 explains the steps) |
| `show bgp neighbors <ip>` | `BGP state` | `Established` or `Idle` |
| | `Local Role` / `Remote Role` | the role each side declared |
| | `Maximum prefixes allowed` | the cap set on this neighbor |
| | `Last reset` | the exact `NOTIFICATION` sent or received |

## Part 1 — What a leak is

### The idea

Every BGP relationship comes with an unwritten deal. A **customer** pays you, so you carry its
routes everywhere. A **peer** swaps traffic with you for free, but only for each other's customers.
A **provider** carries everything for you. From these deals comes one rule: *routes learned from a
<!-- only: srl -->
provider or a peer may only be passed down to customers.* `bgp-policy-communities-valley-free`
<!-- /only -->
<!-- only: frr -->
provider or a peer may only be passed down to customers.* `bgp-policy-communities-valley-free-frr`
<!-- /only -->
called this valley-free routing.

A **route leak** breaks that rule (RFC 7908). The origin is real and the path is real, so ROV from
`inet-rpki-rov` sees nothing wrong. The route has simply gone somewhere it was never meant to go.

### A real one

<!-- only: srl -->
In June 2019, a small company in Pennsylvania was multihomed to two providers. One of them, the
regional Internet provider DQE, sent it many more-specific routes generated by a "BGP optimizer".
<!-- /only -->
<!-- only: frr -->
In June 2019, a small company in Pennsylvania was multihomed to two providers. One of them, a
regional Internet service provider, sent it many more-specific routes generated by a "BGP optimizer".
<!-- /only -->
The company passed them on to its other provider, Verizon. Cloudflare's write-up blamed
Verizon's lack of filtering and said a prefix limit would have prevented it. Verizon accepted the routes and
told the rest of the Internet. Traffic for Cloudflare and many others tried to squeeze through that
<!-- only: srl -->
small network until the regional provider stopped advertising the routes to its customer.
<!-- /only -->
<!-- only: frr -->
small network until the regional provider stopped advertising the routes to the company.
<!-- /only -->

<!-- only: srl -->
The shape is what RFC 7908 calls a **hairpin
turn**: in from one provider, out to another. Its Type 1 is defined for the full prefix, though, and
this incident also involved more-specifics ([RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)).
<!-- /only -->
<!-- only: frr -->
The shape is what RFC 7908 calls a **hairpin turn**: in from one provider, out to another. Its Type 1
is defined for the full prefix, though, and this incident also involved more-specifics
([RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)).
<!-- /only -->

Two details made it worse than a plain hairpin. The optimizer had split large blocks into smaller,
<!-- only: srl -->
more-specific prefixes to steer traffic inside DQE's own network. Routers always prefer the more
<!-- /only -->
<!-- only: frr -->
more-specific prefixes to steer traffic inside the regional provider's own network. Routers always prefer the more
<!-- /only -->
specific route, so the leaked ones won everywhere, whatever local preference or path length said.
It also means ROV could have helped here. Cloudflare had signed its prefixes with a maximum
length of /20, so the longer leaked pieces were Invalid, and a provider that validated could have
dropped them
([Cloudflare, 2019](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/)).
The leak in this lab keeps the full prefix, so ROV has nothing to object to.

### See it here

**Predict:** `isp1` hears `198.51.100.0/24` directly from `cdn` (1 AS hop, local preference 100) and through `cust` (3 AS hops, local preference 200). Which path will `isp1` choose?

Run **Path from client to the CDN** from **Tests**, or type:

```bash on:client
traceroute -n -q1 -w1 -m6 198.51.100.10
```

```text
 1  192.168.1.1
 2  10.0.1.1        ← cust
 3  10.0.2.0        ← isp2
 4  10.0.3.1        ← cdn
 5  198.51.100.10
```

```on:isp1
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
```

```text
  65010 65002 65003
    10.0.1.1 from 10.0.1.1 (10.255.0.10)
      Origin IGP, localpref 200, valid, external, otc 65003, best (Local Pref)
  65003
    10.0.3.1 from 10.0.3.1 (10.255.0.3)
      Origin IGP, metric 0, localpref 100, valid, external, otc 65003
```

<!-- only: srl -->
```show
title: A hairpin leak
text: Step through the leak behind that traceroute. cust's best path to the CDN comes from isp2, and it exports that path to isp1, which prefers anything from a customer.
simulate:
  - caption: cdn announces 198.51.100.0/24 to its peer isp2, which passes it down to its customer cust. So far everything follows the rules, and cust picks this path as its best.
    send:
      - {path: [cdn, isp2, cust], label: "198.51.100.0/24 [65002 65003]", color: "#1c7ed6", speed: 600, pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, NEXT_HOP: 10.0.2.0}, tag: [NLRI, AS_PATH]}
  - caption: The leak. cust exports that best path up to its other provider, isp1, which receives it on eth1. A route learned from a provider should only ever go down to customers.
    send:
      - {from: cust, to: isp1, label: "leak: [65010 65002 65003]", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, NEXT_HOP: 10.0.1.1}, tag: [AS_PATH]}
  - caption: isp1 gives customer routes local preference 200, which beats the direct path from cdn at 100. client's traffic for 198.51.100.10 leaves isp1 on eth1 and detours through cust's small network.
    send:
      - {path: [client, isp1, cust, isp2, cdn, web], label: "traffic takes the detour", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 198.51.100.10}, tag: [Destination IP]}
    ports: {isp1:eth1: {text: "best (LP 200)", tone: warn}}
```
<!-- /only -->
<!-- only: frr -->
Step through how the route got to `isp1` the long way, and what that does to `client`'s traffic:

```show
title: A hairpin leak
text: "cust prefers isp2, so its best path to the CDN comes from isp2. It then exports that path to isp1, which prefers anything from a customer. Before Task 1, run Fetch from the CDN to watch client's real request detour over isp1's link to cust."
live: {link: "isp1:eth1", filter: "HTTP", label: "CDN traffic, detoured", color: "#c92a2a"}
simulate:
  - caption: cdn announces its prefix 198.51.100.0/24 to both of its peers, isp1 directly and isp2.
    send:
      - {from: cdn, to: isp1, label: "198.51.100.0/24 [65003]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65003", OTC: "65003"}, tag: [AS_PATH]}
      - {from: cdn, to: isp2, label: "198.51.100.0/24 [65003]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65003", OTC: "65003"}, tag: [AS_PATH]}
  - caption: isp2 passes it down to its customer cust, which is correct. cust prefers isp2, so that becomes cust's best path.
    send:
      - {from: isp2, to: cust, label: "198.51.100.0/24 [65002 65003]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, OTC: "65003"}, tag: [AS_PATH]}
  - caption: cust's export policy lets everything out, so it sends that provider route up to its other provider, isp1. That's the leak. isp1 gives routes from customers local preference 200, so the leaked path beats the direct one.
    send:
      - {from: cust, to: isp1, label: "leak: [65010 65002 65003]", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: "65003"}, tag: [AS_PATH]}
    ports: {isp1:eth1: {text: "best: LP 200", tone: bad}, isp1:eth2: {text: "LP 100", tone: muted}}
  - caption: client's traffic for 198.51.100.10 now leaves isp1 through cust, crosses isp2 and only then reaches cdn and web, as the traceroute showed. A small customer's link now carries your users' CDN traffic.
    send:
      - {path: [client, isp1, cust, isp2, cdn, web], label: "traffic takes the detour", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 198.51.100.10}}
```
<!-- /only -->

### What happened

`isp1` has two paths. The direct one through the peer is shorter. But the leaked one came from a
**customer**, so your own policy gave it local preference 200, and local preference beats path
length. The policy that's supposed to earn you money is what makes the leak attractive.

This isn't a quirk of the lab. RFC 7908 gives the same reason for why hairpin leaks so often
succeed: the second provider prefers the customer's announcement over a peer's
([RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)). The packets usually still arrive, just by way of the leaker, until
its links or routers can't carry the load.

<!-- only: srl -->
```show
title: Local preference makes the leak win
text: Step through the two copies of 198.51.100.0/24 reaching isp1 and the best-path choice.
tables:
  "isp1: 198.51.100.0/24":
    columns: [via, AS path, local pref, result]
    rows: []
simulate:
  - caption: cdn, a peer, sends its prefix to isp1 directly on eth2. One AS hop, local preference 100.
    send: [{from: cdn, to: isp1, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, NEXT_HOP: 10.0.3.1, OTC: 65003}, tag: [AS_PATH]}]
    tables: {"isp1: 198.51.100.0/24": {set: [[cdn, "65003", "100", best]]}}
  - caption: cdn also sends it to isp2, which passes it down to its customer cust. cust prefers isp2 for it.
    send:
      - {from: cdn, to: isp2, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, OTC: 65003}, tag: [AS_PATH]}
      - {from: isp2, to: cust, label: UPDATE, color: "#1c7ed6", at: 0.8, pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, OTC: 65003}, tag: [AS_PATH]}
  - caption: cust exports every BGP route to both providers, so it passes this one up to isp1 on e1-1. That's the leak.
    send: [{from: cust, to: isp1, label: "leaked UPDATE", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, NEXT_HOP: 10.0.1.1, OTC: 65003}, new: [AS_PATH], tag: [AS_PATH]}]
  - caption: isp1 gives routes from customers local preference 200. Local preference is compared before AS path length, so the leaked path wins.
    tables: {"isp1: 198.51.100.0/24": {set: [[cust, "65010 65002 65003", "200", "best (Local Pref)"], [cdn, "65003", "100", lost]]}}
    ports: {isp1:eth1: {text: "LP 200 best", tone: warn}}
  - caption: The client's traffic for the CDN now leaves isp1 on eth1 and detours through the customer's small network.
    send: [{path: [client, isp1, cust, isp2, cdn, web], label: "dst 198.51.100.10", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Local preference makes the leak win
text: Step through the two copies of 198.51.100.0/24 reaching isp1 and the best-path choice.
tables:
  "isp1: 198.51.100.0/24":
    columns: [via, AS path, local pref, result]
    rows: []
simulate:
  - caption: cdn, a peer, sends its prefix to isp1 directly on eth2. One AS hop, local preference 100.
    send: [{from: cdn, to: isp1, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, NEXT_HOP: 10.0.3.1, OTC: 65003}, tag: [AS_PATH]}]
    tables: {"isp1: 198.51.100.0/24": {set: [[cdn, "65003", "100", best]]}}
  - caption: cdn also sends it to isp2, which passes it down to its customer cust. cust prefers isp2 for it.
    send:
      - {from: cdn, to: isp2, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, OTC: 65003}, tag: [AS_PATH]}
      - {from: isp2, to: cust, label: UPDATE, color: "#1c7ed6", at: 0.8, pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, OTC: 65003}, tag: [AS_PATH]}
  - caption: cust exports every BGP route to both providers, so it passes this one up to isp1 on eth1. That's the leak.
    send: [{from: cust, to: isp1, label: "leaked UPDATE", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, NEXT_HOP: 10.0.1.1, OTC: 65003}, new: [AS_PATH], tag: [AS_PATH]}]
  - caption: isp1 gives routes from customers local preference 200. Local preference is compared before AS path length, so the leaked path wins.
    tables: {"isp1: 198.51.100.0/24": {set: [[cust, "65010 65002 65003", "200", "best (Local Pref)"], [cdn, "65003", "100", lost]]}}
    ports: {isp1:eth1: {text: "LP 200 best", tone: warn}}
  - caption: The client's traffic for the CDN now leaves isp1 on eth1 and detours through the customer's small network.
    send: [{path: [client, isp1, cust, isp2, cdn, web], label: "dst 198.51.100.10", color: "#e8590c"}]
```
<!-- /only -->

The customer's mistake is in its export policy: it sends *every* BGP route to both providers,
when it should send only its own `203.0.113.0/24`.

Under RFC 8212, an external session with no policy neither imports nor
exports routes ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)). FRR follows it in its traditional configuration. It
wouldn't have saved the customer here, though: there is an export policy, and the policy is wrong.

<details class="deeper"><summary>Going deeper: exporting everything by default</summary>

**Exporting everything by default.** For a long time, many routers sent and accepted everything with no
policy at all, a habit from the early Internet, when the goal was to let all networks reach each other.
In 2017, RFC 8212 changed the default ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

</details>

Your users still get the page: **Fetch from the CDN** in **Tests** loads it either way. Leaks often
go unnoticed by users until the leaker's links congest.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: the reasons FRR prints after `best`</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: the decision process behind best (Local Pref)</summary>
<!-- /only -->

<!-- only: srl -->
FRR names the step of the decision process that settled the choice, so you never have to guess.
The steps run in this order, and the first one that differs wins:
<!-- /only -->
<!-- only: frr -->
When a router holds several paths to one prefix, it compares them pairwise down a fixed list and
the first difference decides (RFC 4271 §9.1.2.2, with vendor additions). FRR's order:
<!-- /only -->

<!-- only: srl -->
| `best (…)` reason | Step |
|---|---|
| `Weight` | highest weight, local to this router only |
| `Local Pref` | highest LOCAL_PREF: the business policy, as in this lab |
| `Local Route` | a route this router originated itself |
| `AS Path` | shortest AS_PATH (prepends count, AS_SET counts as one) |
| `Origin` | lowest origin: Interior Gateway Protocol (IGP), then Exterior Gateway Protocol (EGP), then incomplete |
| `MED` | lowest Multi-Exit Discriminator, by default only between paths from the same neighboring AS |
| `Peer Type` | external path over internal |
| `IGP Metric` | lowest interior cost to the next hop |
| `Older Path` | keep the eBGP path already selected (stability; skipped with `bgp bestpath compare-routerid`) |
| `Router ID` | lowest BGP identifier of the sender |
<!-- /only -->
<!-- only: frr -->
1. **Weight** (a vendor addition, not in RFC 4271; local to the router, never sent; higher wins)
2. **Local preference** (higher wins; default 100)
3. **Locally originated** (a route this router injected beats a learned one)
4. **AS_PATH length** (shorter wins)
5. **Origin** (`IGP` beats `EGP` beats `incomplete`)
6. **Multi-Exit Discriminator, MED** (lower wins; compared only between paths from the same neighboring AS by default)
7. **eBGP over iBGP**
8. **Interior Gateway Protocol (IGP) metric to the next hop** (lower wins)
9. Then tie-breakers: multipath, the already-selected eBGP path, lowest router ID, shortest
   cluster list, lowest neighbor address
<!-- /only -->

<!-- only: srl -->
`First path received` means no comparison was needed, usually because there was only one candidate. When you see `Local Pref` on a path
through a customer and a much shorter path lost, a leak is the first thing to suspect.
<!-- /only -->
<!-- only: frr -->
`show bgp` names the step that decided in brackets: `best (Local Pref)`, `best (AS Path)`,
`best (Router ID)` and so on. In Part 1, the two paths tie on weight, so step 2 decides before
AS_PATH length is ever looked at, which is why a 3-hop path beats a 1-hop one. Local preference is
how operators encode business relationships, which is exactly why a leak through a customer wins.
FRR's documentation also lists an administrative distance check before weight and an optional accumulated interior gateway protocol metric
check after the local-route check; neither applies in this lab.
<!-- /only -->

</details>

```quiz
question: "The leaked path through cust is three ASes long; the direct path through cdn is one. Why does isp1 choose the leaked path?"
choices:
  - text: "It came from a customer, so isp1's policy gives it local preference 200, and local preference is compared before AS path length"
    correct: true
    why: "The output says best (Local Pref). The business rule that prefers paying customers is what a leak exploits."
  - text: "cust has a lower router ID"
    why: "Router ID is a late tie-breaker; local preference decided long before that."
  - text: "The cdn session is down"
    why: "Both paths are present in the output; cdn's is valid but not best."
```

<!-- only: srl -->
```quiz
question: "Why doesn't ROV from the RPKI lab stop this leak?"
choices:
  - text: "The origin AS 65003 really owns 198.51.100.0/24, so the route is Valid; only its path is wrong"
    correct: true
    why: "ROV checks the origin. This leak keeps the real origin and just travels where the business rules forbid. (A Type 5 leak is the exception: the leaker replaces the origin.)"
  - text: "cust's router is SR Linux"
    why: "The vendor is irrelevant; ROV judges origins, not paths."
  - text: "Leaked routes are always NotFound"
    why: "Whether a leaked route has a ROA depends on its owner, not on the leak."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why doesn't ROV from the RPKI lab stop this leak?"
choices:
  - text: "The origin AS 65003 really owns 198.51.100.0/24, so the route is Valid; only its path is wrong"
    correct: true
    why: "ROV checks the origin. This leak keeps the real origin and just travels where the business rules forbid. (A Type 5 leak is the exception: the leaker replaces the origin.)"
  - text: "cust's router has no RPKI cache"
    why: "ROV runs on the receiving router, isp1; and the route would be Valid anyway, since ROV judges origins, not paths."
  - text: "Leaked routes are always NotFound"
    why: "Whether a leaked route has a ROA depends on its owner, not on the leak."
```
<!-- /only -->

```quiz
question: "What is cust's actual mistake?"
choices:
  - text: "Its export policy sends every BGP route to both providers instead of only its own 203.0.113.0/24"
    correct: true
    why: "A customer should only announce its own prefixes (and its customers') upward. Passing one provider's routes to another is a Type 1 leak."
  - text: "It prefers isp2 over isp1"
    why: "Choosing a preferred provider is fine; re-exporting provider routes is the problem."
  - text: "It is multihomed"
    why: "Multihoming is normal; the leak comes from its export policy."
```

## Part 2 — BGP roles and the Only to Customer (OTC) attribute

### The problem with filters alone

The classic defense is a prefix-list on every customer session. It accepts only the prefixes this
customer and its own customers own, often generated from Internet Routing Registry (IRR) data. It
works, but it's a list per customer, kept up to date by hand or tooling. One stale entry lets a
leak through.
<!-- only: srl -->

<details class="deeper"><summary>Going deeper: how providers build customer filters from the IRR</summary>

The IRR is a set of public databases. Most Regional Internet Registries (RIRs) run one, and others,
such as Merit's RADb, are open to any subscriber
([RFC 7454 §6.1.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.1)). They hold objects in the Routing Policy Specification Language (RPSL). Three
objects matter:

- a `route` (or `route6`) object: "203.0.113.0/24 is originated by AS65010";
- an `as-set`: a named list of ASes, such as a customer and all of its own customers;
- an `aut-num`: an AS's description, often naming the `as-set` it announces upstream.

A provider expands the customer's `as-set` to a list of ASes, collects every `route` object those
ASes originate, and generates a prefix-list. Tools such as IRRToolSet and bgpq4 automate this, and
RFC 7454 suggests refreshing the filters daily.

The weakness is the data. Objects change over time, filters for some big peers run to tens of
thousands of configuration lines, and a database open to any subscriber is only as reliable as its
sources (all from RFC 7454 §6.1.2.2.1). In 2019, Cloudflare's write-up says, IRR filtering appears
to have been missing on Verizon's session with that customer. Filters, roles
and maximum-prefix limits complement each other; none is enough alone.

</details>
<!-- /only -->

### The idea

RFC 9234 has each side of a session **declare the relationship**, then tags routes as they travel
so a leak is detectable anywhere downstream.

1. **Roles.** In the `OPEN` message, each router states its role: `provider`, `customer`, `peer`,
   `rs` (route server) or `rs-client`. If you say `provider` and the far end says `peer`, something
   is misconfigured.
2. **Only to Customer (OTC).** When a route is sent *down* to a customer, or *across* to a peer,
   the sender stamps it with its AS number. It skips this if a stamp is already there. The stamp
   means: "from here, this route may only flow downhill."
3. **The check.** A route that arrives **from a customer** already carrying an OTC stamp has
   traveled downhill and is now coming back up. That's a leak, and it's dropped.

It's like the seal on a parcel marked "for local delivery only". The customer can't open it, and
doesn't need to: the next provider sees the seal and refuses the parcel.

```mermaid
flowchart TD
  A["Route arrives from customer"] --> B{"Carries OTC stamp?"}
  B -->|yes| C["Route leak -> Drop"]
  B -->|no| D["Accept route"]
```

### Look at the stamp

You already saw it: `otc 65003` on both paths in Part 1. `cdn` runs roles, so it stamped the route
when it sent it to its peers. `isp2` passed the stamp to `cust` unchanged, and `cust` forwarded it
to you. `cust` runs no roles at all. OTC is an optional transitive attribute, so a router that
doesn't understand it passes it along anyway.

<!-- only: srl -->
```show
title: OTC rides through a router that has never heard of it
text: Step through where 65003 is stamped and how it reaches isp1 unchanged.
simulate:
  - caption: cdn runs roles. Sending to its peer isp2, egress to a peer, it stamps OTC with its own AS 65003.
    send: [{from: cdn, to: isp2, label: "UPDATE + OTC", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, OTC: 65003}, new: [OTC], tag: [OTC]}]
  - caption: isp2 sends it down to cust. A stamp is already there, so it stays 65003.
    send: [{from: isp2, to: cust, label: "OTC kept", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, OTC: 65003}, tag: [OTC]}]
  - caption: cust runs no roles and doesn't understand OTC, but it is optional transitive, so cust forwards it untouched with the leak.
    send: [{from: cust, to: isp1, label: "leak, OTC kept", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: 65003}, tag: [OTC]}]
    ports: {isp1:eth1: {text: "otc 65003", tone: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: OTC rides through a router that has never heard of it
text: Step through where 65003 is stamped and how it reaches isp1 unchanged.
simulate:
  - caption: cdn runs roles. Sending to its peer isp2, egress to a peer, it stamps OTC with its own AS 65003.
    send: [{from: cdn, to: isp2, label: "UPDATE + OTC", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, OTC: 65003}, new: [OTC], tag: [OTC]}]
  - caption: isp2 sends it down to cust. A stamp is already there, so it stays 65003.
    send: [{from: isp2, to: cust, label: "OTC kept", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, OTC: 65003}, tag: [OTC]}]
  - caption: cust has no roles configured, so it acts like a router without RFC 9234 support. OTC is optional transitive, so cust forwards it untouched with the leak.
    send: [{from: cust, to: isp1, label: "leak, OTC kept", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: 65003}, tag: [OTC]}]
    ports: {isp1:eth1: {text: "otc 65003", tone: info}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: the five OTC rules</summary>

RFC 9234 §5, for a session whose role is configured:

| Direction | Neighbor is | Rule |
|---|---|---|
| in | customer or rs-client | route has OTC → leak, drop it |
| in | peer | route has OTC ≠ the peer's AS → leak, drop it |
| in | provider, peer or rs | no OTC → add OTC = neighbor's AS |
| out | customer, peer or rs-client | no OTC → add OTC = your AS |
<!-- only: srl -->
| out | provider, peer or rs | has OTC → don't send it |
<!-- /only -->
<!-- only: frr -->
| out | provider, peer or rs | route has OTC → don't send it |
<!-- /only -->

The third rule means a provider stamps routes on the way in, so the stamp exists even if nobody
upstream supports roles. The attribute is type 35; the role capability is code 9.

Two limits are worth knowing before you deploy this:

- **Mixed relationships.** Some pairs of networks are customer and provider for some prefixes and
  peers for others. The RFC calls this a Complex relationship and forbids setting a role on such a
  session. If you can, split it into separate sessions, each with one relationship and its own role
  ([RFC 9234 §6](https://www.rfc-editor.org/rfc/rfc9234.html#section-6)).
- **Address families.** By default the rules apply only to ordinary IPv4 and IPv6 unicast routes, not
  to other address families such as Virtual Private Network (VPN) routes ([RFC 9234 §5](https://www.rfc-editor.org/rfc/rfc9234.html#section-5)).

</details>

**Predict:** `cust` doesn't support roles. Once *you* configure them, will the leak still get through?

**Task 1.** Declare your roles: you are `cust`'s provider, and `cdn`'s peer. Roles are checked as
routes arrive, so ask `cust` to resend what it already sent you:

```on:isp1
configure terminal
router bgp 65001
 neighbor 10.0.1.1 local-role provider
 neighbor 10.0.3.1 local-role peer
end
clear bgp ipv4 unicast 10.0.1.1 soft in
```

```vendors
junos:
  cmd: |
    # not-negotiated: no role capability needed from the neighbor (strict is the default)
    set protocols bgp group ebgp neighbor 10.0.1.1 otc-local-role provider not-negotiated
    set protocols bgp group ebgp neighbor 10.0.3.1 otc-local-role peer not-negotiated
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-route-leak-prevention.html
```

The refreshed routes take a few seconds to arrive and pass the new checks. Wait a moment, then look:

```on:isp1
show bgp ipv4 unicast 198.51.100.0/24
show bgp neighbors 10.0.3.1
```

```text
Paths: (1 available, best #1, table default)
  65003
    10.0.3.1 from 10.0.3.1 (10.255.0.3)
      Origin IGP, metric 0, localpref 100, valid, external, otc 65003, best (First path received)
...
  Local Role: peer
  Remote Role: peer
```

```bash on:client
traceroute -n -q1 -w1 -m6 198.51.100.10
```

### What happened

The leaked path is gone: `isp1` saw an OTC stamp on a route from a customer and refused it. Your
users go straight to the CDN again. You didn't write a single prefix filter, and the customer
didn't change anything.

<!-- only: srl -->
Step through the rules from the table in "Going deeper" that did the work:
<!-- /only -->
<!-- only: frr -->
In short, the stamp is applied once, carried by everyone, and checked where the route tries to climb back up:
<!-- /only -->

<!-- only: srl -->
```show
title: The OTC stamp travels with the route
text: Step through the OTC rules from the table above that fired on the way. The stamp is applied when the route first flows across or down, and checked when it tries to climb back up.
simulate:
  - caption: "The out rule: cdn sends its prefix to its peer isp2. The route has no OTC yet, so cdn adds OTC with its own AS, 65003."
    send:
      - {from: cdn, to: isp2, label: "198.51.100.0/24 OTC 65003", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65003", OTC: "65003"}, new: [OTC], tag: [OTC]}
  - caption: isp2 sends the route down to its customer cust. A stamp is already there, so no rule changes it, and it stays 65003.
    send:
      - {from: isp2, to: cust, label: "OTC 65003 (kept)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, OTC: "65003"}, tag: [OTC]}
  - caption: "The first in rule: cust leaks the route up to isp1. isp1 now treats cust as a customer, and a route from a customer must never carry OTC. It does, so isp1 drops it as a leak."
    send:
      - {from: cust, to: isp1, label: "OTC 65003 from a customer", color: "#c92a2a", drop: "OTC from customer", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: "65003"}, tag: [OTC]}
    ports: {isp1:eth1: {text: "role provider", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The OTC stamp travels with the route
text: "The stamp is applied when the route first flows across or down, and checked when it tries to climb back up. Start the card, then do Task 1: the soft clear makes cust resend the leaked UPDATE, and isp1 now drops it."
live: {link: "isp1:eth1", filter: "BGP", match: "UPDATE", color: "#2b8a3e"}
simulate:
  - caption: Applied. cdn sends its route across to a peer, so it adds OTC = 65003, its own AS.
    send:
      - {from: cdn, to: isp2, label: "198.51.100.0/24 OTC 65003", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65003", OTC: "65003"}, new: [OTC], tag: [OTC]}
  - caption: Carried. isp2 sends it down to cust; a stamp is already there, so it stays 65003. cust, with no roles, passes it on unchanged.
    send:
      - {from: isp2, to: cust, label: "OTC 65003 (kept)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65003, OTC: "65003"}, tag: [OTC]}
  - caption: Checked. The route arrives at isp1 on a session where cust is the customer. A route from a customer should never carry OTC, so isp1 drops it as a leak.
    send:
      - {from: cust, to: isp1, label: "OTC 65003 from a customer → dropped", color: "#c92a2a", drop: "OTC from customer", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: "65003"}, tag: [OTC]}
    ports: {isp1:eth1: {text: "role: provider", tone: ok}}
```
<!-- /only -->

Two providers protected each other. `cdn`'s stamp (or `isp2`'s, had `cdn` not run roles) let you
detect a mistake made by someone else's customer. The `cdn` session shows both sides agreed
`peer ↔ peer`. The `cust` session shows `Remote Role: undefined`, which is allowed unless you add
`strict-mode`.

<!-- only: srl -->
```show
title: Task 1, roles in OPEN and the OTC check
text: Step through isp1 after you configure local-role provider toward cust and peer toward cdn.
tables:
  "isp1: 198.51.100.0/24":
    columns: [via, AS path, result]
    rows: [[cust, "65010 65002 65003", "best (Local Pref)"], [cdn, "65003", lost]]
simulate:
  - caption: "cdn already sent its Role capability (code 9, peer) when the session came up, so isp1 shows Remote Role peer. isp1's own role goes out only in its next OPEN, after a hard reset (the next card shows one)."
    send:
      - {from: cdn, to: isp1, label: "OPEN role peer (at start)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65003, BGP ID: 10.255.0.3, Capability: Role (code 9), Role: peer}, tag: [Role]}
    ports: {isp1:eth2: {text: "remote role: peer", tone: ok}}
  - caption: cust sends no Role capability. isp1 still peers, because strict-mode is off, and shows Remote Role undefined.
    ports: {isp1:eth1: {text: "provider ↔ undefined", tone: info}}
  - caption: The soft clear asks cust to resend. The leaked route arrives on a customer session already carrying OTC, so isp1 drops it.
    send: [{from: cust, to: isp1, label: "leak, OTC 65003", color: "#c92a2a", drop: "OTC from customer", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: 65003}, tag: [OTC]}]
    tables: {"isp1: 198.51.100.0/24": {del: [cust], set: [[cdn, "65003", "best"]]}}
  - caption: The client's traffic leaves isp1 on eth2 and goes straight to the CDN.
    send: [{path: [client, isp1, cdn, web], label: "dst 198.51.100.10", color: "#2b8a3e"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Task 1, roles in OPEN and the OTC check
text: "Step through isp1 after you configure local-role provider toward cust and peer toward cdn. Start the card, then do Task 1 to watch the real OPENs with the Role capability on isp1's link to cdn."
live: {link: "isp1:eth2", filter: "BGP", match: "OPEN|UPDATE", color: "#2b8a3e"}
tables:
  "isp1: 198.51.100.0/24":
    columns: [via, AS path, result]
    rows: [[cust, "65010 65002 65003", "best (Local Pref)"], [cdn, "65003", lost]]
simulate:
  - caption: When the cdn session opens, both sides send the Role capability, code 9. Peer and peer is a valid pair.
    send:
      - {from: isp1, to: cdn, label: "OPEN role peer", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, BGP ID: 10.255.0.1, Capability: Role (code 9), Role: peer}, tag: [Role]}
      - {from: cdn, to: isp1, label: "OPEN role peer", color: "#1c7ed6", at: 0.6, pdu: {proto: BGP OPEN, My AS: 65003, BGP ID: 10.255.0.3, Capability: Role (code 9), Role: peer}, tag: [Role]}
    ports: {isp1:eth2: {text: "peer ↔ peer", tone: ok}}
  - caption: cust sends no Role capability. isp1 still peers, because strict-mode is off, and shows Remote Role undefined.
    ports: {isp1:eth1: {text: "provider ↔ undefined", tone: info}}
  - caption: The soft clear asks cust to resend. The leaked route arrives on a customer session already carrying OTC, so isp1 drops it.
    send: [{from: cust, to: isp1, label: "leak, OTC 65003", color: "#c92a2a", drop: "OTC from customer", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: 65003}, tag: [OTC]}]
    tables: {"isp1: 198.51.100.0/24": {del: [cust], set: [[cdn, "65003", "best"]]}}
  - caption: The client's traffic leaves isp1 on eth2 and goes straight to the CDN.
    send: [{path: [client, isp1, cdn, web], label: "dst 198.51.100.10", color: "#2b8a3e"}]
```
<!-- /only -->

<!-- only: srl -->
```show
title: Task 1 on the wire
text: "Task 1 in a run of this lab, with a hard reset of the cdn session so the new roles go out in OPEN. tshark on isp1's two links."
simplifies: "Both sides opened a connection at once, so each OPEN went twice and the extra connection closed with Cease, Connection Collision Resolution; those are left out. KEEPALIVEs and UPDATEs other than the leak are left out too."
scene:
  type: ladder
  from: "inet-route-leaks, tshark on isp1 eth1 and eth2 (tcp port 179), vtysh show bgp neighbors"
  parties: [{cust: "cust (AS 65010)"}, {isp1: "isp1 (AS 65001)"}, {cdn: "cdn (AS 65003)"}]
simulate:
  - caption: "Roles are only exchanged in OPEN, so a role added to a running session isn't sent. clear bgp closes the cdn session with a NOTIFICATION: Cease, Hard Reset."
    send: [{from: isp1, to: cdn, label: "closing (Cease, Hard Reset)", time: "08:25:09.916", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease, Subcode: 9 Hard Reset}}]
  - caption: "2 s later both OPENs carry the BGP Role capability (code 9): Peer (4) from each side. show bgp neighbors on both now says Local Role peer, Remote Role peer."
    send:
      - {from: isp1, to: cdn, label: "I am your peer (Role 4)", time: "08:25:11.929", pdu: {proto: BGP OPEN, My AS: "65001", Capability: BGP Role (9), Role: Peer (4)}, tag: [Role]}
      - {from: cdn, to: isp1, label: "I am your peer (Role 4)", time: "08:25:11.928", at: 0.4, pdu: {proto: BGP OPEN, My AS: "65003", Capability: BGP Role (9), Role: Peer (4)}, tag: [Role]}
    mark: {isp1: {text: "cdn: peer ↔ peer", tone: ok}}
  - caption: "cust runs no roles: isp1 shows Local Role provider, Remote Role undefined, and keeps the session because strict-mode is off."
    mark: {cust: {text: "role undefined", tone: info}}
  - caption: "The soft clear makes cust send its routes again. Its 198.51.100.0/24 arrives with AS path 65010 65002 65003 and OTC 65003, from a customer. isp1 refuses it; its only path stays the one from cdn."
    send: [{from: cust, to: isp1, label: "198.51.100.0/24, OTC 65003", drop: "OTC from customer", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65010 65002 65003, OTC: "65003"}, tag: [OTC]}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Task 1 on the wire
text: "Task 1 in two runs of this lab: one with a hard reset of the cdn session so the new roles go out in OPEN, one watching the soft clear of cust. tcpdump on isp1's links."
simplifies: "Both sides opened a connection at once, so each OPEN went twice and the extra connection closed with Cease, Connection Collision Resolution; those are left out, and so are KEEPALIVEs. tcpdump has no decoder for the Role capability or OTC; their values are read from the raw bytes and from vtysh."
scene:
  type: ladder
  from: "inet-route-leaks-frr, two runs (Dec 21-22): tcpdump on isp1 eth1 and eth2, vtysh on isp1"
  parties: [{cust: "cust (AS 65010)"}, {isp1: "isp1 (AS 65001)"}, {cdn: "cdn (AS 65003)"}]
simulate:
  - caption: "Roles are only exchanged in OPEN, so a role added to a running session isn't sent. clear bgp closes the cdn session with a NOTIFICATION: Cease, subcode 9, Hard Reset."
    send: [{from: isp1, to: cdn, label: "closing (Cease, Hard Reset)", time: "23:32:19.548", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease, Subcode: 9 Hard Reset}}]
  - caption: "2 s later both OPENs carry the BGP Role capability (code 9) with the value 4, Peer. show bgp neighbors on both now says Local Role peer, Remote Role peer."
    send:
      - {from: isp1, to: cdn, label: "I am your peer (Role 4)", time: "23:32:21.562", pdu: {proto: BGP OPEN, My AS: "65001", Capability: BGP Role (9), Role: Peer (4)}, tag: [Role]}
      - {from: cdn, to: isp1, label: "I am your peer (Role 4)", time: "23:32:21.562", at: 0.4, pdu: {proto: BGP OPEN, My AS: "65003", Capability: BGP Role (9), Role: Peer (4)}, tag: [Role]}
    mark: {isp1: {text: "cdn: peer ↔ peer", tone: ok}}
  - caption: "cust runs no roles: isp1 shows Local Role provider, Remote Role undefined, and keeps the session because strict-mode is off."
    mark: {cust: {text: "role undefined", tone: info}}
  - caption: "The soft clear sends cust nothing: isp1 keeps a copy of what cust sent (soft-reconfiguration inbound) and checks it again. That copy holds 198.51.100.0/24 with AS path 65010 65002 65003 and OTC 65003, from a customer. isp1 refuses it; its only path stays the one from cdn."
    mark: {isp1: {text: "leak from cust refused", tone: ok}}
```
<!-- /only -->

```quiz
question: "cust doesn't support BGP roles at all. How does isp1 still catch its leak?"
choices:
  - text: "cdn stamped OTC 65003, cust passed the transitive attribute on unchanged, and isp1's provider role drops OTC routes arriving from a customer"
    correct: true
    why: "Only the stamping router and the receiving router need roles. The leaking customer needs nothing."
  - text: "isp1 refuses the session because cust sent no role"
    why: "Without strict-mode, a missing role is allowed; the session stays up and only the leaked route is dropped."
  - text: "isp1 compares the leak against a prefix-list"
    why: "No prefix-list was configured. OTC alone caught it."
```

```quiz
question: "Suppose cdn didn't run roles either. Would isp1 still catch the leak once isp2 ran them?"
choices:
  - text: "Yes: isp2 would stamp OTC 65002 when sending the route down to its customer cust"
    correct: true
    why: "Rule 4: egress to a customer adds OTC if none is there. Any role-aware router upstream is enough."
  - text: "No: only the origin AS can stamp OTC"
    why: "Any role-aware router stamps the route when it first sends it down or across."
  - text: "No: OTC is removed by routers without roles"
    why: "It's optional transitive, so routers that don't understand it pass it along."
```

## Part 3 — Max-prefix, the seatbelt

### The idea

OTC catches leaked routes that passed through someone's provider. It can't catch a customer
announcing routes nobody stamped, such as its own internal networks leaking into BGP by mistake
(RFC 7908 Type 6). The last line of defense is crude but reliable: **count the routes**. If a
customer that normally sends you 1 prefix suddenly sends 30, shut the session before the damage
spreads.

**Task 2.** Allow `cust` at most 10 prefixes, and try the session again after 1 minute:

```on:isp1
configure terminal
router bgp 65001
 address-family ipv4 unicast
  neighbor 10.0.1.1 maximum-prefix 10 restart 1
 exit-address-family
end
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     address-family ipv4
      neighbor 10.0.1.1 maximum-prefix 10 restart 1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html
```

**Predict:** when `cust` leaks 30 static routes into a session capped at 10, what happens to `cust`'s legitimate `203.0.113.0/24` prefix while the session is down?

<!-- only: srl -->
Now play the customer making a mistake: someone adds "export static routes" to `cust`'s policy,
which leaks its 30 internal `100.64.x.0/24` routes.
<!-- /only -->
<!-- only: frr -->
Now play the customer making a mistake: someone adds `redistribute static` to `cust`'s BGP, and
its export route-map lets everything out, so its 30 internal `100.64.x.0/24` routes leak.
<!-- /only -->

<!-- only: srl -->
```show
title: The seatbelt trips
text: Start this card, then commit the change on cust. isp1 counts the new prefixes and closes the session.
live:
  link: isp1:eth1
  filter: tcp port 179
  match: NOTIFICATION|UPDATE
simulate:
  - caption: The commit on cust exports its static routes. Thirty internal 100.64.x.0/24 prefixes arrive at isp1 on eth1 in UPDATE messages.
    send:
      - {from: cust, to: isp1, label: "UPDATE ×30 (100.64.x.0/24)", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 100.64.x.0/24 ×30, AS_PATH: "65010", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    ports: {isp1:eth1: {text: "31 of 10", tone: bad}}
  - caption: The count passes the limit of 10. isp1 closes the session with a Cease NOTIFICATION, maximum number of prefixes reached, and drops every route from cust, the good one too.
    send:
      - {from: isp1, to: cust, label: "NOTIFICATION Cease: max prefixes", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 1 (max prefixes)}, tag: [Error code, Subcode]}
    ports: {isp1:eth1: {text: "Idle (PfxCt)", tone: bad}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The seatbelt trips
text: Start this card, then commit the change on cust, or run cust's export mistake, then the fix (75 s). isp1 counts the new prefixes and closes the session.
live:
  link: isp1:eth1
  filter: tcp port 179
  match: NOTIFICATION|UPDATE
tables:
  "isp1: prefixes from cust":
    columns: [counter, value]
    rows:
      - [accepted, "1"]
      - [limit, "10"]
simulate:
  - caption: redistribute static puts cust's 30 internal routes into BGP, and its export policy lets them all out. cust sends them to isp1 in UPDATE messages.
    send:
      - {from: cust, to: isp1, label: "UPDATE ×30 (100.64.x.0/24)", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: "100.64.0.0/24 … (30)", AS_PATH: "65010", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp1: prefixes from cust": {set: [[accepted, "31"]]}}
  - caption: 31 is over the limit of 10. isp1 sends a NOTIFICATION, Cease with subcode Maximum Number of Prefixes Reached, and closes the session.
    send:
      - {from: isp1, to: cust, label: "NOTIFICATION Cease: max prefixes", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 1 (Max prefixes)}, tag: [Error code, Subcode]}
    ports: {isp1:eth1: {text: Idle · 1 min, tone: bad}}
  - caption: With the session down, isp1 removes every route it learned from cust, the good 203.0.113.0/24 included. It stays Idle until the 1-minute restart timer runs out, then tries again.
    tables: {"isp1: prefixes from cust": {set: [[accepted, "0"]]}}
```
<!-- /only -->

<!-- only: srl -->
```on:cust
enter candidate
set / routing-policy policy export-upstream statement 30 match protocol static
set / routing-policy policy export-upstream statement 30 action policy-result accept
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:cust
configure terminal
router bgp 65010
 address-family ipv4 unicast
  redistribute static
end
```
<!-- /only -->

```on:isp1
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

<!-- only: srl -->
```text
  BGP state = Idle
  Maximum prefixes allowed 10
  Threshold for warning message 75%, restart interval 1 min
  Last reset 00:00:11,  Notification sent (Cease/Maximum Number of Prefixes Reached)
  Reduce the no. of prefix from 10.0.1.1, will restart in 49 seconds
```
<!-- /only -->
<!-- only: frr -->
```text
  BGP state = Idle
  Maximum prefixes allowed 10
  Threshold for warning message 75%, restart interval 1 min
  Last reset 00:00:11,  Notification sent (Cease/Maximum Number of Prefixes Reached/Hard Reset)
  Reduce the no. of prefix from 10.0.1.1, will restart in 49 seconds
```
<!-- /only -->

Now the customer fixes its mistake:

<!-- only: srl -->
```on:cust
enter candidate
delete / routing-policy policy export-upstream statement 30
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:cust
configure terminal
router bgp 65010
 address-family ipv4 unicast
  no redistribute static
end
```
<!-- /only -->

Within a minute `isp1` retries, and the session comes back with 1 prefix
(`show bgp summary`).

### What happened

`isp1` sent a **NOTIFICATION** (Cease, subcode 1 "Maximum Number of Prefixes Reached", RFC 4486)
<!-- only: srl -->
and closed the session. Your network was protected. The price: the customer was cut off
<!-- /only -->
<!-- only: frr -->
and closed the session.

The `/Hard Reset` on the end appears because both FRR routers exchanged the Notification ("N") bit
of the Graceful Restart capability, and when that bit has been exchanged a Hard Reset is how a
router says the session is to be fully terminated (RFC 8538 §3.1). The Cease is wrapped in it, so
`cust` drops the routes at once instead of keeping them as stale while the session is down.

Your network was protected. The price: the customer was cut off
<!-- /only -->
completely, including its legitimate `203.0.113.0/24`, until the restart timer fired. Without
`restart`, the session would stay down until someone cleared it by hand.

That's the trade-off of every seatbelt. Set the limit too low and normal growth takes a customer
offline; too high and it never trips. RFC 7454 suggests a limit near the number of routes a peer is
expected to advertise, plus headroom, and notes that some vendors add a first threshold that only
logs (75% here).

The right number depends on who the neighbor is. For a peer, the RFC recommends a limit lower than the
number of routes in the Internet, so that a peer that suddenly announces everything trips it. For a
provider that sends you the full table, the limit has to sit above that size, and mostly protects your
router's memory. Either way, review the numbers regularly, because the Internet can change quickly
([RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)).

FRR's own documentation is blunt about the choice: where you can, use a prefix-list instead, because
dropping a session is far more destructive than rejecting the unwanted routes
([FRR: maximum-prefix](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-maximum-prefix-NUMBER-force)).
Keep the limit as the backstop for the day the list is wrong.

<!-- only: frr -->
<details class="deeper"><summary>Going deeper: other leak defenses, and more real leaks</summary>

Roles and max-prefix are two layers of several. Operators stack them because each misses something:

| Defense | Catches | Misses |
|---|---|---|
| Prefix-list per customer (from IRR or RPKI data) | anything the customer isn't entitled to | nothing, if the list is current; the problem is keeping it current |
| AS_PATH filter (customer's AS and its customers only) | routes with a foreign AS on the path | a leak re-originated with a clean path (Type 5) |
| BGP roles and OTC (RFC 9234) | Types 1–4 where any network on the path runs roles | internal prefixes (Type 6), and leaks where no one stamped |
| Max-prefix | sudden floods of any kind | a small leak of a few high-value prefixes |
| ASPA (Autonomous System Provider Authorization, an RPKI object still being standardized by the IETF) | an AS_PATH whose provider links aren't published | networks that haven't published ASPA records |

Two leaks worth knowing:

- In **June 2015**, Telekom Malaysia leaked a large part of the Internet routing table (BGPmon
  counted about 179,000 routes) to its provider Level 3. Level 3 accepted them and passed them on,
  and the leak lasted about two hours. RFC 7908 §3.1 counts it as a Type 1 leak.
- In **August 2017**, Google leaked over 160,000 prefixes to Verizon, which accepted them and passed
  them on. Two of Japan's major carriers, KDDI and an NTT network, were severely affected.

Routes learned from one neighbor and sent where they should never go are the kind of leak roles
are designed to stop.

</details>

<!-- /only -->
Notice also that before the mistake, the counter said `1 accepted`: the leaked route OTC dropped
didn't count. FRR counts the prefixes it *accepts*; add `force` to count everything received,
including what your inbound policy filtered (it needs `soft-reconfiguration inbound`).

<!-- only: srl -->
```show
title: Task 2, maximum-prefix 10 restart 1
text: Step through cust's export mistake hitting isp1's limit, and the session coming back.
simulate:
  - caption: cust normally sends one prefix, its own 203.0.113.0/24. The counter on isp1 reads 1 of 10.
    send: [{from: cust, to: isp1, label: "203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010, NEXT_HOP: 10.0.1.1}, tag: [NLRI]}]
    ports: {isp1:eth1: {text: "1 / 10", tone: ok}}
  - caption: "Statement 30 exports static routes: 30 internal 100.64.x.0/24 prefixes. They carry no OTC stamp, so roles don't stop them."
    send: [{from: cust, to: isp1, label: "UPDATE ×30", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: "100.64.0.0/24 … ×30", AS_PATH: 65010, OTC: none}, tag: [NLRI]}]
    ports: {isp1:eth1: {text: "31 / 10", tone: bad}}
  - caption: Past the limit, isp1 sends Cease, Maximum Number of Prefixes Reached, and closes the session. cust's real 203.0.113.0/24 disappears too.
    send: [{from: isp1, to: cust, label: NOTIFICATION, color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease, Subcode: 1 Max Prefixes}, tag: [Subcode]}]
    links: {isp1:eth1: down}
    ports: {isp1:eth1: {text: "Idle, restart in 1 min", tone: bad}}
  - caption: cust deletes statement 30. After the 1-minute restart timer, isp1 retries and the session returns with 1 prefix.
    links: {isp1:eth1: up}
    send: [{from: cust, to: isp1, label: "203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010}, tag: [NLRI]}]
    ports: {isp1:eth1: {text: "1 / 10", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Task 2, maximum-prefix 10 restart 1
text: "Step through cust's export mistake hitting isp1's limit, and the session coming back. Start the card, then commit the change on cust, or run cust's export mistake, then the fix (75 s), to watch the real UPDATEs, the NOTIFICATION and, a minute later, the new OPEN."
live: {link: "isp1:eth1", filter: "BGP", match: "NOTIFICATION|UPDATE|OPEN"}
simulate:
  - caption: cust normally sends one prefix, its own 203.0.113.0/24. The counter on isp1 reads 1 of 10.
    send: [{from: cust, to: isp1, label: "203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010, NEXT_HOP: 10.0.1.1}, tag: [NLRI]}]
    ports: {isp1:eth1: {text: "1 / 10", tone: ok}}
  - caption: "redistribute static exports 30 internal 100.64.x.0/24 prefixes. They carry no OTC stamp, so roles don't stop them."
    send: [{from: cust, to: isp1, label: "UPDATE ×30", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: "100.64.0.0/24 … ×30", AS_PATH: 65010, OTC: none}, tag: [NLRI]}]
    ports: {isp1:eth1: {text: "31 / 10", tone: bad}}
  - caption: Past the limit, isp1 sends Cease, Maximum Number of Prefixes Reached, and closes the session. cust's real 203.0.113.0/24 disappears too.
    send: [{from: isp1, to: cust, label: NOTIFICATION, color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease, Subcode: 1 Max Prefixes, Wrapped in: Hard Reset (RFC 8538)}, tag: [Subcode]}]
    links: {isp1:eth1: down}
    ports: {isp1:eth1: {text: "Idle, restart in 1 min", tone: bad}}
  - caption: cust removes redistribute static. After the 1-minute restart timer, isp1 retries and the session returns with 1 prefix.
    links: {isp1:eth1: up}
    send: [{from: cust, to: isp1, label: "203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010}, tag: [NLRI]}]
    ports: {isp1:eth1: {text: "1 / 10", tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
```show
title: isp1's own words after the seatbelt trips
text: Read show bgp neighbors on isp1 eleven seconds after cust's export mistake.
simplifies: Five lines of the neighbor output; the counters and timers around them are left out.
scene: {type: terminal, host: "isp1", prompt: "#", from: "inet-route-leaks, FRR 10.4 show bgp neighbors after Task 2 and cust's statement 30"}
simulate:
  - caption: The session is down, and isp1 shows the limit you set and the warning threshold, 75% by default.
    run:
      cmd: show bgp neighbors 10.0.1.1
      out: |
        BGP state = Idle
        Maximum prefixes allowed 10
        Threshold for warning message 75%, restart interval 1 min
      hl: {"BGP state = Idle": bad, "Maximum prefixes allowed 10": info}
  - caption: "The last reset line says isp1 sent the NOTIFICATION, and why: Cease, Maximum Number of Prefixes Reached. The next line counts down to the restart that restart 1 asked for."
    run:
      out: |
        Last reset 00:00:11,  Notification sent (Cease/Maximum Number of Prefixes Reached)
        Reduce the no. of prefix from 10.0.1.1, will restart in 49 seconds
      hl: {"Notification sent (Cease/Maximum Number of Prefixes Reached)": bad, "will restart in 49 seconds": warn}
```
<!-- /only -->
<!-- only: frr -->
```show
title: isp1's own words after the seatbelt trips
text: "Read show bgp neighbors on isp1 thirteen seconds after the limit closed cust's session, in a run of this lab."
simplifies: "Five lines of the neighbor output; the counters, timers and the copy of cust's UPDATE around them are left out."
scene: {type: terminal, host: "isp1", prompt: "#", from: "inet-route-leaks-frr run (Dec 21), FRR 10.4.1 show bgp neighbors after Task 2 trips"}
simulate:
  - caption: The session is down, and isp1 shows the limit you set and the warning threshold, 75% by default.
    run:
      cmd: show bgp neighbors 10.0.1.1
      out: |
        BGP state = Idle
        Maximum prefixes allowed 10
        Threshold for warning message 75%, restart interval 1 min
      hl: {"BGP state = Idle": bad, "Maximum prefixes allowed 10": info}
  - caption: "The last reset line says isp1 sent the NOTIFICATION, and why: Cease, Maximum Number of Prefixes Reached, sent as a Hard Reset (RFC 8538). The next line counts down to the restart that restart 1 asked for."
    run:
      out: |
        Last reset 00:00:13,  Notification sent (Cease/Maximum Number of Prefixes Reached/Hard Reset)
        Reduce the no. of prefix from 10.0.1.1, will restart in 46 seconds
      hl: {"Notification sent (Cease/Maximum Number of Prefixes Reached/Hard Reset)": bad, "will restart in 46 seconds": warn}
```
<!-- /only -->

```quiz
question: "While isp1's session to cust is down for exceeding maximum-prefix, what happens to cust's legitimate 203.0.113.0/24?"
choices:
  - text: "It's gone too: the whole session is closed, not just the extra routes"
    correct: true
    why: "Maximum-prefix is blunt. It protects isp1 by cutting the customer off completely until the restart timer fires."
  - text: "It stays, because only the extra 30 routes are dropped"
    why: "That would be a filter. Maximum-prefix tears down the session with a NOTIFICATION."
  - text: "It is moved to isp2 automatically"
    why: "Other networks may still reach cust through isp2, but isp1 itself has lost the route."
```

<!-- only: srl -->
```quiz
question: "Why can't OTC catch cust's 30 leaked static routes?"
choices:
  - text: "They were never sent down by a provider or peer, so they carry no OTC stamp"
    correct: true
    why: "OTC marks routes that went downhill. Routes a customer invents itself are unstamped, which is why a prefix count is the backstop."
  - text: "isp1's roles were removed by Task 2"
    why: "The roles from Task 1 are still configured."
  - text: "OTC only works on SR Linux"
    why: "isp1 is FRR and checks OTC fine; the routes simply have no stamp to check."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why can't OTC catch cust's 30 leaked static routes?"
choices:
  - text: "They were never sent down by a provider or peer, so they carry no OTC stamp"
    correct: true
    why: "OTC marks routes that went downhill. Routes a customer invents itself are unstamped, which is why a prefix count is the backstop."
  - text: "isp1's roles were removed by Task 2"
    why: "The roles from Task 1 are still configured."
  - text: "OTC only works on IPv6"
    why: "By default OTC covers both IPv4 and IPv6 unicast routes; these routes simply have no stamp to check."
```
<!-- /only -->

```quiz
question: "Before the mistake, the counter said 1 accepted, not 2, although cust was also still sending the leaked CDN route. Why?"
choices:
  - text: "FRR counts accepted prefixes, and OTC had already dropped the leaked route"
    correct: true
    why: "Without force, maximum-prefix counts what survived inbound policy. With force it would count everything received."
  - text: "cust stopped sending the leaked route"
    why: "cust's export policy hadn't changed; isp1 was dropping the route on arrival."
  - text: "Maximum-prefix ignores routes with OTC"
    why: "It ignores routes your inbound checks dropped, for whatever reason."
```

## Implementation notes

- **Roles apply to new updates.** Adding `local-role` on an established FRR 10.4 session didn't
  reset it. Routes already received kept their old treatment until `clear bgp ... soft in`.
  Roles are exchanged in `OPEN`, so the `Remote Role` you see is the one the neighbor sent when the
  session came up.
<!-- only: srl -->
- **OTC passes through non-supporting routers.** `cust` (SR Linux 25.10) has no roles configured
  in this lab and passed the attribute on, as RFC 4271 requires for optional
  transitive attributes.
<!-- /only -->
<!-- only: frr -->
- **OTC passes through non-supporting routers.** `cust` (FRR 10.4) has no roles configured in
  this lab, so it behaves like a router without RFC 9234 support and passed the attribute on, as
  RFC 4271 requires for optional transitive attributes.
<!-- /only -->
- **Non-strict by default.** FRR accepts a neighbor that declares no role. With `strict-mode`, a
  missing or mismatched role closes the session (an `OPEN` error, "Role Mismatch").

## Summary

- A route leak sends a real route across the wrong kind of link. Routes learned from a provider or a peer may go only to customers.
- A leak attracts traffic because of ordinary business policy. isp1 gave customer routes local preference 200, so the leaked path through cust beat the shorter direct path.
- In a leak like this one the origin is genuine, so route origin validation marks the route Valid and can't stop it.
- BGP roles are agreed when the session opens, so a wrong relationship refuses the session instead of leaking quietly.
- The OTC attribute marks a route that has started downhill. A router that receives it from a customer treats the route as a leak and drops it.
- You set roles only on isp1. It dropped the leak although cust runs no roles, because cdn had stamped the route and cust passed the stamp on.
- A maximum-prefix limit catches what OTC can't, such as 30 unstamped internal routes. Your limit of 10 closed the whole session, and cust's legitimate prefix went with it until the restart timer ran.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Valley-free rule | Routes from a customer go to everyone; routes from a peer or a provider go only to customers | Business relationships and valley-free routing |
| Route leak | A route sent on in breach of the valley-free export rule | What a route leak is |
| Hairpin turn (Type 1) | A route from one provider goes up to another provider | What a route leak is |
| BGP role | What a router says it is on a session: provider, customer, peer, route server or its client | BGP roles and the Only to Customer (OTC) attribute |
| Role Mismatch | The error that ends a session when the two roles don't pair | BGP roles and the Only to Customer (OTC) attribute |
| Only to Customer (OTC) | An attribute holding the AS that first sent the route down or across | BGP roles and the Only to Customer (OTC) attribute |
| Optional transitive attribute | An attribute that routers pass on even if they don't understand it | BGP roles and the Only to Customer (OTC) attribute |
| Strict mode | A setting that refuses a neighbor that declares no role | Implementation notes |
| Maximum-prefix limit | A cap on the prefixes a neighbor may send; passing it closes the session | Maximum-prefix limits (RFC 4486) |

## Verify

<!-- only: srl -->
```console
labctl check inet-route-leaks
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check inet-route-leaks-frr
```
<!-- /only -->

## Further consideration

1. Roles only work where both ends are configured honestly. A customer could declare itself your
   `peer` to avoid the check. What stops that, and where does the truth about a relationship live?
2. OTC protects you from leaks made by other networks' customers. Which leak types in RFC 7908 does
   it not cover, and what would you combine it with (IRR filters, RPKI, Autonomous System Provider Authorization (ASPA))?
3. How would you set max-prefix limits across 2,000 customers without either constant false alarms
   or limits so loose they never trip? What data would you use?
4. Your own policy (local preference 200 for customers) made the leak win. Would you change it?
   What would you lose?

## Reference

- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908.html#section-3): leak types; Type 1 hairpin turn (Part 1), Type 6 internal prefixes (Part 3)
- [RFC 9234 §4–§5](https://www.rfc-editor.org/rfc/rfc9234.html#section-5): BGP roles, the role capability, the OTC attribute and its ingress/egress rules (Part 2)
- [RFC 4271 §5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5): optional transitive attributes are passed on by routers that don't recognize them (Part 2)
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease subcode 1, Maximum Number of Prefixes Reached (Part 3)
<!-- only: frr -->
- [RFC 8538 §3](https://www.rfc-editor.org/rfc/rfc8538.html#section-3): the Hard Reset wrapper on a Cease when Graceful Restart is negotiated (Part 3)
<!-- /only -->
- [FRR: BGP Roles and Only to Customers](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-local-role-LOCAL-ROLE-strict-mode): `local-role`, `strict-mode` (Task 1)
- [FRR: maximum-prefix](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-maximum-prefix-NUMBER-force): limits, threshold, restart (Task 2)
<!-- only: frr -->
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492.html): capabilities in the `OPEN` message (Concepts)
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): breaking ties in the decision process (Concepts)
- [iTnews: Australia's internet hit hard by massive Malaysian route leak](https://www.itnews.com.au/news/australias-internet-hit-hard-by-massive-malaysian-route-leak-405205) (2015, citing BGPmon): the Telekom Malaysia leak, about 179,000 prefixes and its two-hour duration; [RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1) also lists it (Concepts)
<!-- /only -->
- Cloudflare, [How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/) (2019): the leak in Part 1
<!-- only: frr -->
- [CircleID: Large BGP leak by Google disrupts Internet in Japan](https://circleid.com/posts/20170831_large_bgp_leak_by_google_disrupts_internet_in_japan) (2017) (Concepts)
- [FRR BGP documentation, Route Selection](https://docs.frrouting.org/en/latest/bgp.html#route-selection) and [bgp_route.c](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_route.c): FRR's decision order; the source prefers the lower neighbor address (Concepts)
- [RFC 9234 §4.1, §5](https://www.rfc-editor.org/rfc/rfc9234.html#section-4.1): role values (Provider 0, RS 1, RS-Client 2, Customer 3, Peer 4) and the OTC rules (Part 2)
- [FRR 10.4.1 BGP documentation, `neighbor PEER local-role`](https://github.com/FRRouting/frr/blob/frr-10.4.1/doc/user/bgp.rst): role keywords, including `rs-server` (Concepts)
- [draft-ietf-sidrops-aspa-profile](https://datatracker.ietf.org/doc/draft-ietf-sidrops-aspa-profile/): ASPA, still an Internet-Draft (Concepts)
<!-- /only -->
- L. Gao and J. Rexford, [Stable Internet Routing Without Global Coordination](https://www.cs.princeton.edu/~jrex/papers/sigmetrics00.long.pdf), IEEE/ACM Transactions on Networking 9(6), 2001: the export rules, the preference for customer routes, and why not a global registry (Concepts and its fold)
- [RFC 7908 §1, §3.1, §4](https://www.rfc-editor.org/rfc/rfc7908.html#section-1): why a definition was needed, why hairpin leaks succeed, what Types 1 to 4 share (Concepts, Part 1, Introduction)
- [RFC 9234 §1, §4.2, §5, §6, §8](https://www.rfc-editor.org/rfc/rfc9234.html#section-8): why roles are negotiated, strict mode, who may stamp, Complex relationships, stripped stamps (Concepts, Going deeper: the five OTC rules)
- [RFC 4271 §5, §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7): how unknown attributes are handled; the two actions allowed at a prefix limit (Concepts)
- [RFC 4486 §1](https://www.rfc-editor.org/rfc/rfc4486.html#section-1): why Cease got subcodes (Concepts and its fold)
- [RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8): choosing maximum-prefix limits for peers and upstreams (Concepts, Part 3)
<!-- only: srl -->
- [RFC 7454 §6.1.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.1): prefix filters built from the IRR, `as-set` objects, open registries, daily refresh (Part 2, Going deeper)
- [FRR source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): default maximum-prefix warning threshold of 75 percent (Concepts)
<!-- /only -->
- [RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1): no import or export on external sessions without a policy (Part 1 and its fold)
- [FRR: Require policy on EBGP](https://docs.frrouting.org/en/latest/bgp.html#require-policy-on-ebgp): RFC 8212 behavior is on by default in the traditional configuration (Part 1)
