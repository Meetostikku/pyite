# Route leaks and BGP roles

## Scenario

You run `isp1` (Autonomous System (AS) 65001). One of your customers, `cust` (AS 65010), is **multihomed**: it buys
transit from you and from `isp2` (AS 65002), and uses `isp2` as its primary. Both providers peer
with `cdn` (AS 65003), a Content Delivery Network (CDN) that hosts a popular site on `198.51.100.10`.

Your users (`client`) should reach the CDN over your direct peering link. Today they're going the
long way, through your customer's small network. Nothing is broken, and nobody has hijacked
anything. Your customer is simply passing routes from one provider to the other. That's a
**route leak**.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `isp1` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → cust; eth2 `10.0.3.0/31` → cdn; eth3 `192.168.1.1/24` → client |
| `isp2` | the customer's other provider (FRR) | 65002 | lo `10.255.0.2`; eth1 `10.0.2.0/31` → cust; eth2 `10.0.4.0/31` → cdn |
| `cdn` | content network, peers with both Internet Service Providers (ISPs) (FRR) | 65003 | lo `10.255.0.3`; eth1 `10.0.3.1/31`; eth2 `10.0.4.1/31`; eth3 `198.51.100.1/24` → web |
| `cust` | multihomed customer (FRR) | 65010 | lo `10.255.0.10`; eth1 `10.0.1.1/31`; eth2 `10.0.2.1/31`; eth3 `203.0.113.1/24` → office |
| `client` | your users | | `192.168.1.10` |
| `web` | the CDN's server | | `198.51.100.10` |
| `office` | the customer's Local Area Network (LAN) | | `203.0.113.10` |

`isp1` already applies the customer/peer policy from `bgp-policy-communities-valley-free-frr`: routes from
customers get local preference 200, routes from peers 100, and only your own and your customers'
routes are sent to peers.

## Concepts for this lab

For a deeper look at how route leaks interact with Resource Public Key Infrastructure (RPKI) and
BGP roles across the Internet edge, read `inet-reading-rpki-and-leaks`. Everything you need for
this lab is taught here.

### Business relationships and valley-free routing

Every external Border Gateway Protocol (BGP) link reflects a commercial agreement: **customers**
pay you for global reachability, **providers** charge you for global reachability, and **peers**
swap traffic with you settlement-free for each other's customer cones only. Those contracts
produce the **Gao-Rexford valley-free rule**: routes learned from a customer may be exported to
everyone, whereas routes learned from a peer or provider may be exported **only to customers**.

A **route leak** (Request for Comments (RFC) 7908) happens when a router violates that export
boundary — for example, a multihomed customer learns a prefix from Provider 2 and re-advertises it
back up to Provider 1 (**Type 1, hairpin turn**). RFC 7908 §3 also defines lateral peer-to-peer
leaks (Types 2–4), prefix re-origination (Type 5), and leaking internal prefixes into public BGP
(Type 6). Because the origin AS is genuine, Route Origin Validation (ROV) marks leaked routes
**Valid** and cannot stop them. Worse, Provider 1's own policy assigns customers a higher local
preference (`200`) than peers (`100`), so Provider 1 chooses the customer's leaked path over its
own direct peering link.

### BGP roles and the Only to Customer (OTC) attribute

RFC 9234 detects leaks in the protocol itself with two pieces:

1. **BGP Role Capability (RFC 9234 §4):** in the BGP `OPEN` message, each router advertises
   Capability Code `9` (1 byte) stating its local role: `provider` (`0`), `customer` (`1`),
   `rs` (`2`), `rs-client` (`3`), or `peer` (`4`). Valid pairs are `provider ↔ customer`,
   `rs ↔ rs-client`, and `peer ↔ peer`. If both ends advertise incompatible roles, the session
   fails with a `NOTIFICATION` (`OPEN` Message Error, subcode `11`, Role Mismatch). In non-strict
   mode (FRR's default), a peer that omits the capability is still accepted.
2. **Only to Customer (OTC) attribute (RFC 9234 §5):** an **optional transitive** path attribute
   (type code `35`) carrying a 4-byte Autonomous System Number (ASN). Because it is transitive
   (RFC 4271 §5), even routers that do not implement RFC 9234 forward it unchanged.

```figure
type: header
title: Only to Customer (OTC) path attribute (RFC 9234 §5; flags from RFC 4271 §4.3)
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

Once a router knows its role on a session, it applies four automatic rules:

- **Egress to customer, peer, or rs-client:** if no OTC is present, stamp OTC = *local AS*.
- **Ingress from provider, peer, or rs:** if no OTC is present, stamp OTC = *remote AS*.
- **Ingress from customer or rs-client:** if *any* OTC is present, the route went downhill and is
  now climbing back up — **drop it as a route leak**.
- **Ingress from peer:** if OTC is present and does not equal the peer's own AS, **drop it**.

Because OTC is transitive and stamped both on egress and on ingress from peers/providers, two
providers running roles protect each other even when the leaking customer runs no role support.

### Maximum-prefix limits (RFC 4486)

OTC cannot catch an RFC 7908 Type 6 leak (a customer accidentally exporting its own internal
static routes), because those routes never went downhill and carry no OTC stamp. A
**maximum-prefix** limit caps how many prefixes a neighbour may send. Crossing the cap tears down
the session with a `NOTIFICATION` (error code `6` Cease, subcode `1` **Maximum Number of Prefixes
Reached**, RFC 4486 §3). An optional warning threshold (default `75%` in FRR) logs early warnings,
and `restart <minutes>` automatically retries the session after the timeout so an operator does
not have to clear it manually.

### Reading the `show` output in this lab

In `show bgp ipv4 unicast 198.51.100.0/24`, each path block prints its `AS_PATH` on the first line
(leftmost = neighbour, rightmost = origin), followed by the next hop, `localpref` (Local
Preference), `otc <ASN>` (the RFC 9234 Only to Customer stamp), and `best (<reason>)` explaining
which step of the BGP decision process selected the winner. In `show bgp neighbors <ip>`, read
`BGP state` (`Established` vs `Idle`), `Local Role` / `Remote Role`, `Maximum prefixes allowed`,
and `Last reset` (which records the exact `NOTIFICATION` sent or received).

## Before you start

- `bgp-policy-communities-valley-free-frr`: Gao-Rexford policy, local preference, valley-free export.
- `inet-rpki-rov`: the difference between who *originates* a route and the path it took.

## Part 1 — What a leak is

### The idea

Every Border Gateway Protocol (BGP) relationship comes with an unwritten deal. A **customer** pays you, so you carry its
routes everywhere. A **peer** swaps traffic with you for free, but only for each other's customers.
A **provider** carries everything for you. From these deals comes one rule: *routes learned from a
provider or a peer may only be passed down to customers.* `bgp-policy-communities-valley-free-frr` called this valley-free routing.

A **route leak** breaks that rule (Request for Comments (RFC) 7908). The origin is real and the path is real, so Route Origin Validation (ROV) from
`inet-01` sees nothing wrong. The route has simply gone somewhere it was never meant to go.

### A real one

In June 2019, a small company in Pennsylvania was multihomed to two providers. One of them, a regional
fiber provider, sent it thousands of more-specific routes generated by a "BGP optimizer". The company passed them
on to its other provider, Verizon. Verizon accepted them, because customer routes are preferred,
and told the rest of the Internet. Traffic for Cloudflare and many others tried to squeeze through
that small network until the regional provider withdrew the routes. RFC 7908 calls this pattern a **Type 1 leak,
"hairpin turn"**: in from one provider, out to another.

### See it here

**Predict:** `isp1` hears `198.51.100.0/24` directly from `cdn` (1 AS hop, local preference 100) and through `cust` (3 AS hops, local preference 200). Which path will `isp1` choose?

Run **Path from client to the CDN** from **Tests**, or:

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
```

```text
  65010 65002 65003
    10.0.1.1 from 10.0.1.1 (10.255.0.10)
      Origin IGP, localpref 200, valid, external, otc 65003, best (Local Pref)
  65003
    10.0.3.1 from 10.0.3.1 (10.255.0.3)
      Origin IGP, metric 0, localpref 100, valid, external, otc 65003
```

```show
title: A hairpin leak
text: cust prefers isp2, so its best path to the CDN comes from isp2. It then exports that path to isp1, which prefers anything from a customer.
simulate:
  - {path: [cdn, isp2, cust], label: "198.51.100.0/24 [65002 65003]", color: "#1c7ed6", speed: 600}
  - {from: cust, to: isp1, label: "leak: [65010 65002 65003]", at: 1.6, color: "#c92a2a"}
  - {path: [client, isp1, cust, isp2, cdn, web], label: "traffic takes the detour", at: 3, color: "#e8590c"}
```

### What happened

`isp1` has two paths. The direct one through the peer is shorter, but the leaked one came from a
**customer**, so your own policy gave it local preference 200, and local preference beats path
length. The policy that's supposed to earn you money is what makes the leak attractive.

The customer's mistake is in its export policy: it sends *every* BGP route to both providers,
when it should send only its own `203.0.113.0/24`.

## Part 2 — BGP roles and the Only to Customer (OTC) attribute

### The problem with filters alone

The classic defence is a prefix-list on every customer session: accept only the prefixes this
customer and its own customers own (often generated from Internet Routing Registry (IRR) data). It works, but it's a list per
customer, kept up to date by hand or tooling, and one stale entry lets a leak through.

### The idea

RFC 9234 has each side of a session **declare the relationship**, then tags routes as they travel
so a leak is detectable anywhere downstream.

1. **Roles.** In the `OPEN` message, each router states its role: `provider`, `customer`, `peer`,
   `rs` (route server) or `rs-client`. If you say `provider` and the far end says `peer`, something
   is misconfigured.
2. **Only to Customer (OTC).** When a route is sent *down* to a customer, or *across* to a peer,
   the sender stamps it with its AS number, unless a stamp is already there. The stamp means:
   "from here, this route may only flow downhill."
3. **The check.** A route that arrives **from a customer** already carrying an OTC stamp has
   travelled downhill and is now coming back up. That's a leak, and it's dropped.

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

<details class="deeper"><summary>Going deeper: the four OTC rules</summary>

RFC 9234 §5, for a session whose role is configured:

| Direction | Neighbor is | Rule |
|---|---|---|
| in | customer or rs-client | route has OTC → leak, drop it |
| in | peer | route has OTC ≠ the peer's AS → leak, drop it |
| in | provider, peer or rs | no OTC → add OTC = neighbor's AS |
| out | customer, peer or rs-client | no OTC → add OTC = your AS |

The third rule means a provider stamps routes on the way in, so the stamp exists even if nobody
upstream supports roles. The attribute is type 35; the role capability is code 9.

</details>

```show
title: The OTC stamp travels with the route
text: The stamp is applied when the route first flows across or down, and checked when it tries to climb back up.
simulate:
  - {from: cdn, to: isp2, label: "198.51.100.0/24 OTC 65003", color: "#2b8a3e"}
  - {from: isp2, to: cust, label: "OTC 65003 (kept)", at: 0.8, color: "#2b8a3e"}
  - {from: cust, to: isp1, label: "OTC 65003 from a customer → dropped", at: 1.6, color: "#c92a2a"}
```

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

Two providers protected each other. `cdn`'s stamp (or `isp2`'s, had `cdn` not run roles) let you
detect a mistake made by someone else's customer. The `cdn` session shows both sides agreed
`peer ↔ peer`. The `cust` session shows `Remote Role: undefined`, which is allowed unless you add
`strict-mode`.

## Part 3 — Max-prefix, the seatbelt

### The idea

OTC catches leaked routes that passed through someone's provider. It can't catch a customer
announcing routes nobody stamped, such as its own internal networks leaking into BGP by mistake
(RFC 7908 Type 6). The last line of defence is crude but reliable: **count the routes**. If a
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

Now play the customer making a mistake: someone adds `redistribute static` to `cust`'s BGP, and
its export route-map lets everything out, so its 30 internal `100.64.x.0/24` routes leak.

```show
title: The seatbelt trips
text: Start this card, then commit the change on cust. isp1 counts the new prefixes and closes the session.
live:
  link: isp1:eth1
  filter: tcp port 179
  match: NOTIFICATION|UPDATE
simulate:
  - {from: cust, to: isp1, label: "UPDATE ×30 (100.64.x.0/24)", color: "#e8590c"}
  - {from: isp1, to: cust, label: "NOTIFICATION Cease: max prefixes", at: 1.2, color: "#c92a2a"}
```

```on:cust
configure terminal
router bgp 65010
 address-family ipv4 unicast
  redistribute static
end
```

```on:isp1
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show bgp neighbor 10.0.1.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
  BGP state = Idle
  Maximum prefixes allowed 10
  Threshold for warning message 75%, restart interval 1 min
  Last reset 00:00:11,  Notification sent (Cease/Maximum Number of Prefixes Reached/Hard Reset)
  Reduce the no. of prefix from 10.0.1.1, will restart in 49 seconds
```

Now the customer fixes its mistake:

```on:cust
configure terminal
router bgp 65010
 address-family ipv4 unicast
  no redistribute static
end
```

Within a minute `isp1` retries, and the session comes back with 1 prefix
(`show bgp summary`).

### What happened

`isp1` sent a **NOTIFICATION** (Cease, subcode 1 "Maximum Number of Prefixes Reached", RFC 4486)
and closed the session. The `/Hard Reset` on the end appears because both FRR routers advertise the
Graceful Restart capability, so FRR wraps the Cease in a Hard Reset (RFC 8538). It tells `cust` to
drop the routes at once instead of keeping them as stale while the session is down. Your network was protected. The price: the customer was cut off
completely, including its legitimate `203.0.113.0/24`, until the restart timer fired. Without
`restart`, the session would stay down until someone cleared it by hand.

That's the trade-off of every seatbelt. Set the limit too low and normal growth takes a customer
offline; too high and it never trips. A common rule is the customer's normal count plus a margin,
with a warning threshold (75% here) that pages someone first.

Notice also that before the mistake, the counter said `1 accepted`: the leaked route OTC dropped
didn't count. FRR counts the prefixes it *accepts*; add `force` to count everything received,
including what your inbound policy filtered (it needs `soft-reconfiguration inbound`).

## Implementation notes

- **Roles apply to new updates.** Adding `local-role` on an established FRR 10.4 session didn't
  reset it, and routes already received kept their old treatment until `clear bgp ... soft in`.
  Roles are exchanged in `OPEN`, so the `Remote Role` you see is the one the neighbor sent when the
  session came up.
- **OTC passes through non-supporting routers.** `cust` (FRR 10.4) has no roles configured in
  this lab, so it behaves like a router without RFC 9234 support and forwarded the attribute
  unchanged, as RFC 4271 requires for optional transitive attributes.
- **Non-strict by default.** FRR accepts a neighbor that declares no role. With `strict-mode`, a
  missing or mismatched role closes the session (an `OPEN` error, "Role Mismatch").

## Verify

```console
labctl check inet-route-leaks-frr
```

## Further consideration

1. Roles only work where both ends are configured honestly. A customer could declare itself your
   `peer` to avoid the check. What stops that, and where does the truth about a relationship live?
2. OTC protects you from leaks made by other networks' customers. Which leak types in RFC 7908 does
   it not cover, and what would you combine it with (IRR filters, Resource Public Key Infrastructure (RPKI), Autonomous System Provider Authorization (ASPA))?
3. How would you set max-prefix limits across 2,000 customers without either constant false alarms
   or limits so loose they never trip? What data would you use?
4. Your own policy (local preference 200 for customers) made the leak win. Would you change it?
   What would you lose?

## Reference

- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908#section-3): leak types; Type 1 hairpin turn (Part 1), Type 6 internal prefixes (Part 3)
- [RFC 9234 §4–§5](https://www.rfc-editor.org/rfc/rfc9234#section-5): BGP roles, the role capability, the OTC attribute and its ingress/egress rules (Part 2)
- [RFC 4271 §5](https://www.rfc-editor.org/rfc/rfc4271#section-5): optional transitive attributes are passed on by routers that don't recognise them (Part 2)
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486#section-3): Cease subcode 1, Maximum Number of Prefixes Reached (Part 3)
- [RFC 8538 §3](https://www.rfc-editor.org/rfc/rfc8538#section-3): the Hard Reset wrapper on a Cease when Graceful Restart is negotiated (Part 3)
- [FRR: BGP Roles and Only to Customers](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-local-role-LOCAL-ROLE-strict-mode): `local-role`, `strict-mode` (Task 1)
- [FRR: maximum-prefix](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-maximum-prefix-NUMBER-force): limits, threshold, restart (Task 2)
- Cloudflare, [How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/) (2019): the leak in Part 1
