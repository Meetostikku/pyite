# IPv6 over an IPv4 MPLS core: 6PE and 6VPE

## Introduction

**The problem.** A provider built its Multiprotocol Label Switching (MPLS) core years ago on Internet Protocol version 4 (IPv4). Every core router has an IPv4 loopback. The Interior Gateway Protocol (IGP) carries IPv4 routes. The Label Distribution Protocol (LDP) hands out labels for IPv4 loopbacks.

Now customers want Internet Protocol version 6 (IPv6). Turning on IPv6 in every core router means touching hundreds of boxes, retesting the IGP, and handing out labels for IPv6 loopbacks too. The trick in this lesson avoids all of that: only the edge learns IPv6, and the core keeps switching labels it already knows.

Two standards do this, each a Request for Comments (RFC):

- **6PE**, short for IPv6 Provider Edge (RFC 4798), carries ordinary global IPv6 routes.
- **6VPE** (RFC 4659) carries IPv6 routes that belong to a customer's Virtual Routing and Forwarding (VRF) instance. It is the IPv6 twin of the IPv4 Layer 3 Virtual Private Network (L3VPN) from the earlier labs.

**Where 6PE came from.** RFC 4798 came out in February 2007. Its authors were from Alcatel-Lucent, BT, Cisco and OneSparrow. The idea was then already six years old. In January 2001 four engineers at Alcatel, Jeremy De Clercq, Gerard Gastaud, Tri T. Nguyen and Dirk Ooms, published a draft called "Connecting IPv6 Domains across IPv4 Clouds with BGP". The tools of the day either needed an IPv4 address for every host (automatic tunnels) or addresses translatable from IPv4 (6to4). They wanted to need just one IPv4 address per IPv6 island or per edge router and no explicit tunnel setup ([De Clercq et al., 2001](https://www.ietf.org/archive/id/draft-ietf-ngtrans-bgp-tunnel-00.txt)). Nguyen, whom the 6PE standard thanks for starting it, died in April 2002 and didn't see it become a standard ([RFC 4659 §15](https://www.rfc-editor.org/rfc/rfc4659.html#section-15)).

**6VPE.** Its standard came out in September 2006, a few months before the 6PE one, from three of the same authors, Jeremy De Clercq, Dirk Ooms and Francois Le Faucheur, with Marco Carugi of Nortel ([RFC 4659](https://www.rfc-editor.org/rfc/rfc4659.html)).

**The pressure to deploy.** Four years after RFC 4798 the pressure was real. On 3 February 2011 the Number Resource Organization, which speaks for the five Regional Internet Registries (RIRs) that hand out addresses, announced that the Internet Assigned Numbers Authority (IANA) had no IPv4 addresses left to give them. IANA had split its last blocks equally among the five registries that day, and the organization's chairman urged everyone on the Internet to deploy IPv6.

**Where this lesson fits.** This reading comes after the Remote Loop-Free Alternate (LFA) labs in the MPLS module, and builds on the L3VPN lessons, `mpls-reading-l3vpn-architecture` and the `mpls-l3vpn` series. `mpls-inter-as-option-c` uses the same labeled-route machinery for IPv4 loopbacks, and `srv6-l3vpn` shows the other way to carry IPv6 customers, over an IPv6-only core.

## Before you start

This lesson builds on the earlier lessons of this module. It assumes:

- **MPLS basics:** labels, push, swap and pop, how LDP hands out labels for PE loopbacks, and why the
  router before the last one pops the label (penultimate hop popping).
- **MPLS L3VPN architecture:** VRFs, Route Distinguishers, Route Targets, and the stack of a transport
  label over a VPN label.
- **BGP:** internal and external sessions, next hops, and what a route reflector does.
- **IPv6 addressing:** how prefixes are written, and what a link-local address is.

## The idea: let the core never see IPv6

Think of a parcel service whose sorting centers can only read postcodes of one country. A customer wants to send a parcel abroad. The local office (the edge) puts the parcel in a domestic envelope, addressed to the office nearest the border. The sorting centers read only the domestic envelope. The border office opens it and reads the foreign address. The sorting centers never needed to learn foreign addresses. (The analogy stops at one detail: 6PE adds a second, inner envelope, explained in "Why the IPv6 route needs its own label" below. The parcel picture is this lesson's own analogy, not from the RFCs.)

In 6PE, the edge routers, called Provider Edge (PE) routers, speak IPv6 to customers. A PE that receives an IPv6 packet looks up the destination and finds that it is reached through another PE. It pushes a label stack whose outer label is the ordinary LDP label for that PE's IPv4 loopback. The core switches the label exactly as it switches IPv4 traffic, and never looks underneath.

```mermaid
flowchart LR
  ce1["ce1 (IPv6)"] --> pe1["pe1: IPv6 + IPv4"]
  pe1 -- "labels only" --> p1["p1: IPv4 + MPLS only"]
  p1 -- "labels only" --> pe2["pe2: IPv6 + IPv4"]
  pe2 --> ce2["ce2 (IPv6)"]
```

### Why an edge-only trick was needed

The 6PE standard, RFC 4798, starts from a common situation: an Internet Service Provider (ISP) already runs an IPv4 MPLS network and wants to offer IPv6 to some customers, but may not yet want to upgrade its core to IPv6. The method needs only some PE routers to become dual stack, running IPv4 and IPv6 side by side. The IPv4 MPLS core routers stay untouched.

So the decision this lesson teaches is: **upgrade only the edge. The PEs learn IPv6 and carry it across the core under the IPv4 labels the core already switches.** A provider can switch IPv6 on for customers one PE at a time, without changing a single P router.

```show
title: "IPv6 customers, an IPv4 core"
text: Step through the problem a provider faced and the 6PE answer, with the module's four routers.
simplifies: "One packet, one direction; the labels 16 and 17 are examples, and BGP's exchange of the IPv6 route is not shown. The dates are the RFC's and the registries' announcement."
stage:
  nodes:
    ce1: {at: [40, 120], kind: host, label: "IPv6 customer"}
    pe1: {at: [220, 120], label: "pe1"}
    p1: {at: [420, 120], label: "p1 (IPv4 + MPLS)"}
    pe2: {at: [620, 120], label: "pe2"}
    ce2: {at: [800, 120], kind: host, label: "IPv6 site"}
  links: [ce1-pe1, pe1-p1, p1-pe2, pe2-ce2]
simulate:
  - caption: "A customer sends IPv6. The core was built for IPv4: p1 has no IPv6 routes, and turning IPv6 on in every core router is a big job."
    send: [{from: ce1, to: pe1, label: "IPv6 packet", color: "#7048e8"}]
    ports: {p1:pe2: {text: "no IPv6 here", tone: warn}}
  - caption: "RFC 4798, 2007: make pe1 dual stack. It finds that the destination is behind pe2 and pushes labels: an outer IPv4 LDP label for pe2's loopback and an inner label for the IPv6 route."
    send: [{from: pe1, to: p1, label: "[16][17] IPv6", color: "#1c7ed6"}]
    ports: {pe1:p1: {text: "dual stack PE", tone: ok}}
  - caption: "p1 switches the outer label exactly as it switches IPv4 traffic and never looks underneath. pe2 removes the labels and delivers the IPv6 packet."
    send: [{path: [p1, pe2, ce2], label: "IPv6 under labels", color: "#1c7ed6"}]
    ports: {p1:pe2: {text: "core unchanged", tone: ok}}
  - caption: "In February 2011 IANA's free pool of IPv4 addresses ran out. With 6PE a provider could answer by upgrading PEs one at a time, not the whole core."
```

### What has to change, and what doesn't

RFC 4798 §1 lists three ways to give IPv6 customers a path across an MPLS core:

| Way | What it costs |
|---|---|
| Signal IPv6 Label Switched Paths (LSPs) | IPv6 in every core router |
| Configure IPv6 tunnels over the IPv4 LSPs | tunnels to configure and maintain (RFC 4798 §1) |
| 6PE | nothing new in the core: protocols the core already runs set everything up dynamically |

The table makes 6PE look like the obvious winner, but the engineers who compared these options in 2005 didn't call it the goal. Running IPv6 in the core itself was one of the "best target approaches". 6PE was an interim answer for a provider that couldn't, or didn't want to, change its core yet. They rated hand-configured tunnels as roughly equal, except that they may not scale to larger networks ([RFC 4029 §4.1.1](https://www.rfc-editor.org/rfc/rfc4029.html#section-4.1.1)).

So 6PE has a cost: the upgrade is postponed, not avoided. By construction (RFC 4798 §2), the core keeps relying on IPv4 loopbacks and the IPv4 label bound to them, so an IPv6 service built this way cannot work when the IPv4 label path under it is broken. This consequence is the lesson's own reasoning: an operator who gets an IPv6 complaint has to look at the IPv4 loopback.

6PE puts its requirements on the edge only (§2):

- Each 6PE router MUST be dual stack. It needs at least one IPv4 address that is routable in the
  core **and has a label bound to it** by the IPv4 label protocol. It also needs at least one IPv6
  address on the customer side. A network that already offers IPv4 L3VPNs meets the first part: its
  PE loopbacks have LDP labels.
- The PEs exchange IPv6 routes over Multiprotocol Border Gateway Protocol (MP-BGP) running over
  IPv4. These are internal BGP (iBGP) sessions, inside the provider's own network: a full mesh, or
  through route reflectors, which then must understand the IPv6 labeled family too.
- No extra routes are added to the core, and nothing is configured on core routers.

Between the customer's router, the Customer Edge (CE), and the 6PE router the link is plain IPv6.
They can exchange routes with an IGP, with external BGP (eBGP), or with static routes. The customer
doesn't know an MPLS core exists.

Follow one packet. `ce1` sends an IPv6 packet for `2001:db8:2::10`. `pe1` finds
`2001:db8:2::/64` in its IPv6 table with next hop `::ffff:10.255.0.3` and label 2001. It extracts
the IPv4 address, finds the LDP label for `10.255.0.3/32`, and pushes both labels.

```figure
type: stack
title: One IPv6 packet across the IPv4 MPLS core, hop by hop (example labels)
note: "Label stack from RFC 4798 §3. LDP label 17 and 6PE label 2001 are example values."
layers:
  - {name: LDP label, bytes: 4}
  - {name: 6PE label, bytes: 4}
  - {name: IPv6, bytes: 40}
  - {name: Payload, bytes: var}
hops:
  - {at: "ce1 → pe1", values: {IPv6: "dst 2001:db8:2::10", Payload: data}, drop: [LDP label, 6PE label]}
  - {at: "pe1 → p1", values: {LDP label: "17", 6PE label: "2001", IPv6: "dst 2001:db8:2::10", Payload: data}}
  - {at: "p1 → pe2", values: {6PE label: "2001", IPv6: "dst 2001:db8:2::10", Payload: data}, drop: [LDP label]}
  - {at: "pe2 → ce2", values: {IPv6: "dst 2001:db8:2::10", Payload: data}, drop: [LDP label, 6PE label]}
```

`p1` is the penultimate hop, so it pops the LDP label. It sends the packet to `pe2` with only the
6PE label left. That is still an MPLS packet, which an IPv4-only router can send on any MPLS link. `pe2`
recognizes its own label 2001, pops it and does an IPv6 lookup. No core router ever read the IPv6
header.

## How a PE learns the other PE's IPv6 routes

The PEs exchange IPv6 routes over MP-BGP, on the same iBGP sessions over IPv4 loopbacks they already use. RFC 4798 uses the address family for IPv6 with labels: Address Family Identifier (AFI) 2, IPv6, with Subsequent Address Family Identifier (SAFI) 4, labeled unicast. Every route therefore says three things: "this IPv6 prefix", "reach it through this next hop", and "push this label".

Two of those deserve a closer look. First, where the three things sit in the UPDATE message. The route travels in the `MP_REACH_NLRI` attribute (RFC 4760 §3). Each route inside it is a Network Layer Reachability Information (NLRI) entry. Here are the fields for the example route in this lesson, `2001:db8:2::/64` from `pe2` with label 2001:

```figure
type: header
title: "MP_REACH_NLRI value for one 6PE route; example values"
note: "Layout from RFC 4760 §3 and RFC 8277 §2.2."
width: 32
fields:
  - {name: AFI, bits: 16, value: "2 (IPv6)"}
  - {name: SAFI, bits: 8, value: "4 (labeled unicast)"}
  - {name: Next hop length, bits: 8, value: 16, about: "Bytes; 32 if a link-local address follows"}
  - {name: Next hop, bits: 128, value: "::ffff:10.255.0.3", highlight: true, about: "IPv4-mapped, see below"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: NLRI length, bits: 8, value: 88, about: "Bits: 20 label + 3 reserved + 1 S + 64 prefix"}
  - {name: Label, bits: 20, value: 2001, highlight: true, about: "The 6PE label pe1 must push"}
  - {name: Rsrv, bits: 3, value: 0}
  - {name: S, bits: 1, value: 1, about: "Bottom of stack: one label"}
  - {name: Prefix, bits: 64, value: "2001:db8:2::", about: "Only the prefix bits are sent"}
```

The three bytes of label, reserved bits and S bit read `00 7d 11`: 2001 is `0x7d1`, shifted left four bits, with S set.

### The next hop is an IPv4 address dressed as IPv6

The rules for BGP at the time wanted the next hop to belong to the same address family as the route itself, so an IPv6 route needed an IPv6 next hop. A 2001 draft, the origin of 6PE, names this as the problem to get around ([De Clercq et al., 2001, §4](https://www.ietf.org/archive/id/draft-ietf-ngtrans-bgp-tunnel-00.txt)). But the core knows `pe2` only by its IPv4 loopback, say 10.255.0.3, and that is the address the LDP label leads to. RFC 4798 solves it with an **IPv4-mapped IPv6 address**: the 32 bits of the IPv4 address placed after the fixed prefix `::ffff:0:0/96`. `10.255.0.3` becomes `::ffff:10.255.0.3`. The receiving PE spots the mapped form and takes the IPv4 address out of it. It then resolves that address the IPv4 way, through LDP.

What does the disguise buy? BGP sees 16 bytes and is content. Route reflectors can pass the address on like any other. And the one router that has to forward packets gets what it needs: from the next hop alone, it can work out which existing label path leads to the right PE, with no tunnel to configure ([RFC 4798 §3](https://www.rfc-editor.org/rfc/rfc4798.html#section-3)).

The cost is that every ingress PE must know the trick. Software that treats the mapped address as an ordinary IPv6 gateway finds no way to reach it. You will see exactly that failure on Linux near the end of this lesson. (Apart from the RFC point, these two paragraphs are the lesson's own reasoning.)

```figure
type: header
title: "IPv4-mapped IPv6 next hop for pe2's loopback 10.255.0.3"
note: "Layout from RFC 4291 §2.5.5.2."
width: 32
fields:
  - {name: "Zeros", bits: 80, value: 0, about: "The first 80 bits are all zero"}
  - {name: "ffff", bits: 16, value: "0xffff", highlight: true, about: "Marks the address as IPv4-mapped"}
  - {name: "IPv4 address", bits: 32, value: "10.255.0.3", highlight: true, about: "The PE's IPv4 loopback, which LDP has a label for"}
```

```show
title: "Resolving an IPv4-mapped next hop"
text: What pe1 does with the next hop of a 6PE route before it can forward anything.
simplifies: One route and one core router; the label values are examples.
stage:
  nodes:
    pe1: {at: [60, 120], kind: router, label: "6PE"}
    p1: {at: [300, 120], kind: router, label: "IPv4 only"}
    pe2: {at: [540, 120], kind: router, label: "10.255.0.3"}
  links: [pe1-p1, p1-pe2]
tables:
  "pe1: resolving 2001:db8:2::/64":
    columns: [step, value]
    rows:
      - [BGP next hop, "::ffff:10.255.0.3"]
simulate:
  - caption: pe2 advertises 2001:db8:2::/64 over its IPv4 iBGP session with next hop ::ffff:10.255.0.3, its IPv4 loopback in IPv6 clothing.
    send:
      - {path: [pe2, p1, pe1], label: "next hop ::ffff:10.255.0.3", color: "#1c7ed6", pdu: {proto: BGP UPDATE (IPv6 LU), NLRI: "2001:db8:2::/64", next hop: "::ffff:10.255.0.3", label: 2001}, tag: [next hop]}
  - caption: pe1 sees the ::ffff:0:0/96 prefix and takes out the last 32 bits, 10.255.0.3.
    tables: {"pe1: resolving 2001:db8:2::/64": {set: [[IPv4 next hop, "10.255.0.3"]]}}
  - caption: pe1 resolves 10.255.0.3 like any IPv4 BGP next hop, through the IGP route and LDP's label for it, 17. The IPv6 route now has an outgoing interface and a transport label.
    tables: {"pe1: resolving 2001:db8:2::/64": {set: [[LDP label, "17 via p1"]]}}
```

```show
title: "The same resolution on FRR 10.4, in a throwaway run"
text: "A throwaway 6PE set-up on the mpls-l3vpn-rd-rt-labels routers: pe2 advertises 2001:db8:2::/64 to pe1 as IPv6 labeled unicast, with a route-map setting next hop ::ffff:10.255.0.3. This is what pe1 showed."
scene:
  type: terminal
  host: "pe1 (vtysh)"
  prompt: "pe1#"
  from: "throwaway 6PE run on mpls-l3vpn-rd-rt-labels (FRR 10.4.1), pe1"
simplifies: "Headers and some route detail lines are trimmed. The 6PE config was added by hand for this run; no lab ships it."
simulate:
  - caption: "The route arrives with the IPv4-mapped next hop ::ffff:10.255.0.3 and is valid and best. Note the remote label: 3, implicit null. In this run pe2 sent no IPv6 label of its own, which RFC 4798 §3 says it must."
    run:
      cmd: show bgp ipv6 labeled-unicast 2001:db8:2::/64
      out: |
        BGP routing table entry for 2001:db8:2::/64, version 1
        Local label: 145
        Paths: (1 available, best #1, table default)
          Local
            ::ffff:10.255.0.3 (metric 30) from 10.255.0.3 (10.255.0.3)
              Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
              Remote label: 3
      hl: {"::ffff:10.255.0.3": info, "Remote label: 3": warn}
  - caption: "BGP takes the IPv4 address out and resolves it the IPv4 way: 10.255.0.3 through the IS-IS route via 10.0.1.1 on eth1."
    run:
      cmd: show bgp nexthop
      out: |
        Current BGP nexthop cache:
         10.255.0.3 valid [IGP metric 30], #paths 5, peer 10.255.0.3
          Resolved prefix 10.255.0.3/32
          gate 10.0.1.1, if eth1, ifindex 4674
      hl: {"Resolved prefix 10.255.0.3/32": ok}
  - caption: "zebra's route has LDP's label 17 for the transport, with implicit null under it. The r flag means rejected: the Linux kernel refused an IPv6 route through an IPv4 next hop, so nothing was installed."
    run:
      cmd: show ipv6 route 2001:db8:2::/64
      out: |
        Routing entry for 2001:db8:2::/64
          Known via "bgp", distance 200, metric 0, best
          r ::ffff:10.255.0.3 (recursive), label implicit-null, weight 1
          r   10.0.1.1, via eth1, label 17/implicit-null, weight 1
      hl: {"label 17/implicit-null": info, "r ": bad}
```

### Why the IPv6 route needs its own label

The obvious design would push just one label, the LDP label for `pe2`. It fails at the last core hop. With Penultimate Hop Popping (PHP), the router just before `pe2` removes the outer label and sends what is underneath. If that were a bare IPv6 packet, an IPv4-only core router would have to put IPv6 on a link it doesn't route IPv6 on. It may simply drop it.

So 6PE has the egress PE advertise a label with each IPv6 route. The ingress PE pushes two labels: LDP's on the outside, the 6PE label inside. After PHP, `pe2` receives a packet that still carries its own label, and it knows that label means "IPv6".

RFC 4798 §3 makes this a "MUST", and gives a second reason besides PHP. Some LDP paths end with IPv4 explicit null (label 0) on the last hop instead of popping. Label 0 means "IPv4 follows" (RFC 3032 §2.1), so it can't carry a bare IPv6 packet underneath. It can carry a labeled one.

Could one label ever be enough? A single label can work on some networks, and RFC 4798 admits that the method "could theoretically operate in some situations". But whether it works depends on what the last core router does, and that is the very router the provider wanted to leave alone. The second label removes the dependency for 4 bytes per packet. The ingress PE also saves some bytes elsewhere: it must push the labels directly onto the IPv6 packet, without wrapping it in an IPv4 header first ([RFC 4798 §3](https://www.rfc-editor.org/rfc/rfc4798.html#section-3)).

```show
title: "6PE: one IPv6 packet across an IPv4-only core"
text: Simulated. The core routers forward on the outer label and never read the IPv6 header.
simplifies: One IPv6 prefix, one core router, labels chosen for the example.
stage:
  nodes:
    ce1: {at: [40, 120], kind: router, label: "2001:db8:1::/64"}
    pe1: {at: [170, 120], kind: router, label: "6PE"}
    p1: {at: [300, 120], kind: router, label: "IPv4 only"}
    pe2: {at: [430, 120], kind: router, label: "6PE, 10.255.0.3"}
    ce2: {at: [560, 120], kind: router, label: "2001:db8:2::/64"}
  links: [ce1-pe1, pe1-p1, p1-pe2, pe2-ce2]
tables:
  "pe1: route for 2001:db8:2::/64":
    columns: [field, value]
    rows:
      - [learned by, "iBGP, IPv6 labeled unicast"]
      - [next hop, "::ffff:10.255.0.3"]
      - [6PE label, "2001"]
simulate:
  - caption: pe2 advertises 2001:db8:2::/64 to pe1 over their IPv4 iBGP session, with next hop ::ffff:10.255.0.3 and label 2001 (its own choice).
    send:
      - {path: [pe2, p1, pe1], label: "BGP: 2001:db8:2::/64, label 2001", color: "#1c7ed6", pdu: {proto: BGP UPDATE (IPv6 LU), AFI/SAFI: "2/4", NLRI: "2001:db8:2::/64", next hop: "::ffff:10.255.0.3", label: 2001}, tag: [NLRI, label]}
  - caption: ce1 sends an IPv6 packet with destination 2001:db8:2::10. pe1 finds the route, unwraps the mapped next hop to 10.255.0.3 and finds LDP's label 17 for it.
    send:
      - {from: ce1, to: pe1, label: "IPv6", color: "#e8590c"}
  - caption: pe1 pushes two labels, 17 outside and 2001 inside. p1 switches on 17 alone; as the penultimate hop it pops it.
    send:
      - {from: pe1, to: p1, label: "[17|2001] IPv6", color: "#e8590c", pdu: {proto: MPLS + IPv6, outer label: 17, inner label: "2001, S=1", destination: "2001:db8:2::10"}, tag: [outer label, inner label]}
  - caption: pe2 receives a packet that still carries its own label 2001, which it knows means "IPv6 lookup". It pops it and routes the IPv6 packet on to ce2.
    send:
      - {from: p1, to: pe2, label: "[2001] IPv6", color: "#e8590c", pdu: {proto: MPLS + IPv6, label: "2001, S=1", popped: "17 (PHP at p1)", destination: "2001:db8:2::10"}, new: [popped]}
      - {from: pe2, to: ce2, label: "IPv6", color: "#e8590c"}
```

```quiz
question: "Why does a 6PE ingress PE push two labels instead of just the LDP label for the egress PE?"
choices:
  - text: "Because IPv6 addresses don't fit in one 20-bit label"
    why: "No address goes in a label. A label is a short local number, whatever is carried underneath."
  - text: "So that after Penultimate Hop Popping the egress PE still receives a labeled packet, not a bare IPv6 packet off an IPv4-only router"
    correct: true
    why: "The inner label survives PHP, so the last core router never forwards raw IPv6, and the egress PE knows from its label what is inside."
  - text: "Because the core routers need the inner label to choose the path"
    why: "Core routers switch on the outer label only; they never look at the inner one."
```

<details class="deeper"><summary>Going deeper: the label the first draft didn't have</summary>

One detail changed completely on the way to the standard. The 2001 draft carried IPv6 in plain IPv4 tunnels, and said that even over label paths "there will never be a 'bottom' label" ([De Clercq et al., 2001](https://www.ietf.org/archive/id/draft-ietf-ngtrans-bgp-tunnel-00.txt)). The finished standard demands exactly that label, for the reasons above.

</details>

<details class="deeper"><summary>Going deeper: which label, per prefix or explicit null?</summary>

RFC 4798 §3 lets the egress PE choose what label to advertise with its IPv6 routes, and the ingress must accept either:

- **An arbitrary label** that identifies an IPv6 routing context or an outgoing interface. With an outgoing-interface label the egress can forward on the label alone, as with per-next-hop VPN labels.
- **IPv6 explicit null, label 2,** for every route. It costs no label space at all: after PHP removes the LDP label, the packet still carries label 2, which every MPLS router understands as "pop me, an IPv6 packet follows". The egress then does an ordinary IPv6 lookup.

Either way the point is the same: the penultimate router never has to send a bare IPv6 packet.

**The extra label costs bytes.** Two labels add 8 bytes to every IPv6 packet. IPv6 requires every link to carry at least 1,280 bytes. So RFC 4798 §3 asks that core links used for 6PE carry at least 1,280 bytes plus the label overhead: 1,288 bytes with two labels. Routers don't fragment IPv6 in flight, so a larger host packet that doesn't fit relies on Path Maximum Transmission Unit (MTU) Discovery.

</details>

### Packet Too Big inside an IPv4 core

The two labels make every IPv6 packet 8 bytes longer, and IPv6 routers never fragment. A host's
packet that is too big for some core link has to be answered with an Internet Control Message
Protocol for IPv6 (ICMPv6) Packet Too Big message. The question is who can send it.

RFC 4798 §3 gives the clean answer first. Set the Maximum Transmission Unit (MTU), the largest
packet a link carries, of the ingress PE's core-facing interfaces to match the core. Then `pe1`
itself sends the Packet Too Big before the packet ever enters the MPLS network.

If that isn't done, a core router has to send the error, and it is an IPv4-only router holding a
labeled IPv6 packet. RFC 3032 §2.3.2 lets it copy the original packet's label stack onto the
Internet Control Message Protocol (ICMP) message and label-switch it onward, toward the original
destination. The message comes out unlabeled at a router that can route to the source, here the
egress PE, which sends it back.

RFC 4798 §3 then warns of a trap. Say a core link is smaller than 1,280 bytes plus the label
overhead. The core router builds a Packet Too Big filled with the invoking packet up to 1,280 bytes
(as ICMPv6 requires). The labeled error is then too big for the same small link, and it is
dropped. The sender never learns why its packets vanish. That is why the RFC insists on at least
1,280 bytes plus the encapsulation overhead on every core link.

### 6PE across more than one provider network

The two IPv6 islands may hang off different provider networks, each its own Autonomous System
(AS). RFC 4798 §4 then reuses the three inter-AS options of the IPv4 VPN world (RFC 4364 §10):

- **Option a.** The border routers between the two networks exchange plain IPv6 routes over eBGP.
  Each AS runs its own 6PE mesh, and the border routers must be dual stack.
- **Option b.** The border routers exchange labeled IPv6 routes over eBGP, so an LSP crosses the
  border.
- **Option c.** The border routers carry no IPv6 at all. They exchange labeled IPv4 `/32` routes
  for the 6PE loopbacks. The PEs (or their route reflectors) exchange labeled IPv6 routes over
  multihop eBGP, and the border routers "need not be dual stack".

Option c uses the same labeled IPv4 `/32` routes between border routers that
`mpls-inter-as-option-c` builds for IPv4 VPNs. That is why that lab's labeled-unicast session
appears below.

More reach means more trust. With options b and c, labeled packets arrive from another company's network, and a
label is only a number that anyone can write. RFC 4798 therefore says a border router should accept a labeled packet only
if it gave that top label to that neighbor. In option c even this is hard. The 6PE label passes the border
unchanged, and the egress PE may not be able to tell who pushed it. The RFC leaves that problem for further
study ([RFC 4798 §5](https://www.rfc-editor.org/rfc/rfc4798.html#section-5)).

## 6VPE: the same trick inside a VRF

6VPE does for IPv6 VPN customers what the L3VPN labs did for IPv4. Its standard is RFC 4659.

The aim was sameness. The provider should be able to run the IPv6 VPN service with the same skills and procedures as the IPv4 one, over the same BGP sessions and the same paths between PEs. And the customer should notice nothing if the provider later moves its core from IPv4 to IPv6 ([RFC 4659 §1](https://www.rfc-editor.org/rfc/rfc4659.html#section-1)). That is why almost nothing in this section will be new to you.

The PEs exchange **VPN-IPv6** routes (AFI 2, SAFI 128). Each route carries:

- an 8-byte Route Distinguisher (RD) in front of the IPv6 prefix,
- Route Target (RT) extended communities to choose the importing VRFs,
- a VPN label,
- and again an IPv4-mapped next hop.

One VRF can hold both IPv4 and IPv6 routes, and both ride the same IPv4 LDP paths.

Global IPv6 addresses are unique, so why would an IPv6 VPN need a Route Distinguisher? Because the standard makes no assumption about addresses. As in IPv4 VPNs, each VPN may have an address space of its own, and the same address may mean different machines in two VPNs ([RFC 4659 §1](https://www.rfc-editor.org/rfc/rfc4659.html#section-1)). The RD lets two VPNs' identical prefixes become two different VPN-IPv6 routes, and it can also be used to hold several different routes to the very same system ([RFC 4659 §2](https://www.rfc-editor.org/rfc/rfc4659.html#section-2)).

| | 6PE | 6VPE |
|---|---|---|
| Carries | global IPv6 routes | IPv6 routes in a VRF |
| BGP family | IPv6 labeled unicast (AFI 2, SAFI 4) | VPN-IPv6 (AFI 2, SAFI 128) |
| Route made unique by | nothing (one table) | RD |
| Who imports | every 6PE router | VRFs whose import RTs match |
| Next hop | `::ffff:<PE IPv4 loopback>` | `::ffff:<PE IPv4 loopback>` |
| Label stack | LDP label + 6PE label | LDP label + VPN label |

```show
title: "6VPE: two customers, the same IPv6 prefix"
text: Step through how RDs keep two customers' identical prefixes apart, and how the VPN label picks the VRF.
simplifies: One PE pair, two VRFs; RDs and labels are examples.
stage:
  nodes:
    cea: {at: [40, 50], kind: router, label: "customer A"}
    ceb: {at: [40, 210], kind: router, label: "customer B"}
    pe1: {at: [260, 130], kind: router, label: "pe1"}
    p1: {at: [480, 130], kind: router, label: "IPv4 only"}
    pe2: {at: [700, 130], kind: router, label: "pe2"}
  links: [cea-pe1, ceb-pe1, pe1-p1, p1-pe2]
tables:
  "pe2: VPN-IPv6 routes from pe1":
    columns: [route, VPN label, import into]
    rows: []
simulate:
  - caption: Both customers use 2001:db8:a::/64. pe1 holds them in two VRFs and exports each with its own RD, 65000:1 and 65000:2, so BGP sees two different VPN-IPv6 routes.
    send:
      - {from: cea, to: pe1, label: "2001:db8:a::/64", color: "#1c7ed6"}
      - {from: ceb, to: pe1, label: "2001:db8:a::/64", color: "#1c7ed6"}
  - caption: pe1 advertises both to pe2 over the same IPv4 iBGP session, each with its own VPN label and RT, and next hop ::ffff:10.255.0.1.
    send:
      - {path: [pe1, p1, pe2], label: "VPN-IPv6 65000:1:2001:db8:a::/64", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPN-IPv6), AFI/SAFI: "2/128", RD: "65000:1", NLRI: "2001:db8:a::/64", label: 3001, next hop: "::ffff:10.255.0.1"}, tag: [RD, label]}
    tables: {"pe2: VPN-IPv6 routes from pe1": {set: [["65000:1:2001:db8:a::/64", "3001", "VRF A (RT 65000:1)"], ["65000:2:2001:db8:a::/64", "3002", "VRF B (RT 65000:2)"]]}}
  - caption: A packet for customer A's site leaves pe2 with LDP's label for pe1 outside and VPN label 3001 inside. p1 pops the outer label as the penultimate hop.
    send:
      - {path: [pe2, p1], label: "[18|3001] IPv6", color: "#e8590c", pdu: {proto: MPLS + IPv6, outer label: 18, inner label: "3001, S=1", destination: "2001:db8:a::"}}
      - {from: p1, to: pe1, label: "[3001] IPv6", color: "#e8590c"}
  - caption: pe1 reads 3001, knows it means VRF A, and forwards the IPv6 packet to customer A, never to customer B, although the destination address exists in both VRFs.
    send:
      - {from: pe1, to: cea, label: "IPv6", color: "#e8590c"}
```

On the wire, a VPN-IPv6 next hop is 24 bytes: an all-zero 8-byte RD followed by the 16-byte IPv4-mapped address. RFC 4659 §3.2.1.2 says the speaker `SHALL` advertise it this way when the traffic is to reach it over IPv4 tunnels, such as IPv4 MPLS paths. The zero RD is there to satisfy the same-family rule again. A VPN route's next hop must be a VPN address, and a VPN address begins with an RD. RFC 4364 gives this reason for the IPv4 version ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)). The RD has no meaning for a next hop.

**When the core does run IPv6.** RFC 4659 §3.2.1 lets the advertising PE choose how it wants to be
reached:

- Transport over IPv4: the next hop is the 24-byte form above. The ingress PE must then use an IPv4 path, unless
  it is explicitly configured otherwise ([RFC 4659 §4](https://www.rfc-editor.org/rfc/rfc4659.html#section-4)). The form of the address is itself the instruction.
- Transport over IPv6 (IPv6 MPLS LSPs, for instance): the next hop is a zero RD plus the PE's
  global IPv6 address, 24 bytes. It may be followed by a second zero RD and the PE's link-local
  address, 48 bytes in all. The link-local copy is included only when the two speakers share a
  subnet.

The RFC adds an operational warning. The BGP session and the data path may use different address
families: IPv4 BGP with IPv6 transport, or the reverse. Then a fault on the data path that doesn't
affect the session goes unnoticed by BGP, and it can black-hole traffic: packets vanish while every session looks healthy.

The 6VPE label plays the same part as the 6PE label, and one more: it tells the egress PE which VRF to look in. 6VPE is a VPN address family of its own (RFC 4659 §3.2), and the advertising PE assigns a label with each VPN-IPv6 route.

```quiz
question: "A provider runs IPv4 L3VPN today. What is new when it adds 6VPE for the same customers?"
choices:
  - text: "A second core label protocol for IPv6 loopbacks"
    why: "That is exactly what 6VPE avoids: the IPv6 routes resolve over the existing IPv4 LDP paths through an IPv4-mapped next hop."
  - text: "The VPN-IPv6 address family on the PE sessions, and IPv6 enabled on the PE–CE links"
    correct: true
    why: "Only the edge changes: the PEs exchange a new BGP family and talk IPv6 to customers; the core is untouched."
  - text: "New Route Distinguishers, because IPv6 and IPv4 RDs must differ"
    why: "They needn't differ. RFC 4659 §2 lets a site use the same RD for its IPv4 and IPv6 routes, or two different ones."
```

## What FRR and Linux can do with this

PYITE labs run FRRouting (FRR) 10.4 on the Linux kernel 6.8. A trial on 2026-12-06 found:

- **The control plane works.** FRR accepts IPv6 labeled unicast and VPN-IPv6 routes between PEs over IPv4 sessions. A route is valid when the PE has an IPv6 address configured and a route-map sets the IPv4-mapped next hop (`::ffff:…`) on the advertising side. `show bgp ipv6 labeled-unicast` then shows it as best, with its label.
- **The data plane doesn't.** The Linux kernel refuses an IPv6 route whose next hop is an IPv4 address. FRR therefore never installs the route, and no IPv6 packet is forwarded. The only form the kernel accepts is an IPv6 route through an IPv6 link-local next hop on a directly connected interface, which is not 6PE.

We repeated the kernel half on 2026-12-08. The test ran in a scratch network namespace on the lab virtual machine's (VM's) kernel (6.8.0, with the `mpls_router` module loaded):

| Command | Result |
|---|---|
| `ip -6 route add 2001:db8:2::/64 via inet 10.0.0.1 dev v0` | failed: `Error: IPv6 does not support RTA_VIA attribute.` |
| `ip -6 route add 2001:db8:2::/64 encap mpls 17/2001 via inet 10.0.0.1 dev v0` (the full 6PE form, two labels) | failed with the same error |
| the next hop written as the mapped address, `via ::ffff:10.0.0.1` | `No route to host`: the kernel treats it as an ordinary IPv6 gateway, which isn't on the link |
| `ip route add 10.9.9.0/24 via inet6 2001:db8:9::2 dev v0`, an IPv4 route through an IPv6 next hop (RFC 8950) | accepted, shown as `via inet6 2001:db8:9::2` |

So Linux can carry IPv4 over IPv6 next hops, but not IPv6 over IPv4 ones, and 6PE needs the second.

The labs can therefore show the routes, labels and mapped next hops, but not a working ping. That is why this topic is a reading. A PYITE lab on Nokia SR Linux is possible only if 6PE and 6VPE forwarding over an IPv4 core can be shown to work there; that has not been confirmed.

```quiz
question: "On FRR 10.4 in these labs, a 6PE route shows as best in BGP, yet IPv6 pings across the core fail. Why?"
choices:
  - text: "The core routers drop IPv6 because they have no IPv6 routes"
    why: "The core never sees IPv6 in 6PE: it switches on the outer label. The failure is earlier, at the ingress PE."
  - text: "The Linux kernel won't install an IPv6 route through an IPv4 next hop, so the ingress PE has no forwarding entry"
    correct: true
    why: "BGP chose the route, but the kernel rejects the install, so no packet is ever labeled and sent."
  - text: "The IPv4-mapped next hop is invalid in BGP"
    why: "BGP accepts it and marks the route valid; the problem is only in the kernel's forwarding table."
```

## Seen in a running lab

No lab in this module carries IPv6 over the MPLS core, but `mpls-inter-as-option-c` uses the same
machinery 6PE builds on: BGP labeled unicast (SAFI 4), only with AFI 1 (IPv4) where 6PE uses AFI 2
(IPv6). The capability shows up in the session between the two border routers:

```text
asbr1# show bgp neighbor 10.0.3.1
...
  Neighbor capabilities:
...
    Address Family IPv4 Labeled Unicast: advertised and received
...
    End-of-RIB send: IPv4 Labeled Unicast
    End-of-RIB received: IPv4 Labeled Unicast
...
asbr1# show bgp ipv4 labeled-unicast 10.255.0.6/32
BGP routing table entry for 10.255.0.6/32, version 4
Local label: 147
...
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
...
      Remote label: 146
```

Both ends advertised the labeled-unicast family when the session came up, so routes in it carry
a label in the NLRI. `asbr2` attached `146` to the loopback `10.255.0.6/32`, and `asbr1` gives its
own peers `147`. A 6PE PE does the same for an IPv6 prefix, with its IPv4 loopback as next hop. The
label it advertises becomes the inner label under the IPv4 core's LDP label. The same lab's
`show bgp ipv4 vpn` shows the VPNv4 family (SAFI 128) that 6VPE mirrors for IPv6.

## Reference

- [RFC 4798](https://www.rfc-editor.org/rfc/rfc4798.html): 6PE, February 2007, authors from Alcatel-Lucent, OneSparrow, BT and Cisco. §1, an ISP that may not yet want to upgrade its core to IPv6, upgrading only some PEs to dual stack, and the three approaches; §2, dual-stack PE requirements, IPv4-mapped next hop and no core changes; §3, label advertisement, why a second label MUST be used (PHP, IPv4 explicit null), ingress-PE MTU, the 1,280-byte MTU plus overhead and the Packet Too Big trap; §4, inter-AS options a, b and c
- [Number Resource Organization, "IPv6 adoption at critical phase"](https://www.nro.net/ipv4-free-pool-depleted), 3 February 2011: the IANA free pool of IPv4 addresses fully depleted, the remaining pool split equally among the five RIRs, the chairman's call to deploy IPv6
- [RFC 4659](https://www.rfc-editor.org/rfc/rfc4659.html): BGP-MPLS IP VPN extension for IPv6 VPN (6VPE). §3.2.1, next-hop encoding: 24 bytes for IPv4 transport (§3.2.1.2), 24 or 48 bytes with link-local for IPv6 transport, and the black-hole warning when session and transport families differ
- [RFC 4291 §2.5.5.2](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.5.5.2): IPv4-mapped IPv6 addresses
- [RFC 4659 §2](https://www.rfc-editor.org/rfc/rfc4659.html#section-2): the RD's purpose, distinct routes to a common IPv6 prefix
- [RFC 4659 §1, §4, §15](https://www.rfc-editor.org/rfc/rfc4659.html#section-1): the aims of 6VPE (same service, skills and sessions as IPv4), September 2006; the mapped next hop selects IPv4 transport; in memory of Tri T. Nguyen
- [J. De Clercq, G. Gastaud, T. Nguyen, D. Ooms, "Connecting IPv6 Domains across IPv4 Clouds with BGP", first draft, January 2001](https://www.ietf.org/archive/id/draft-ietf-ngtrans-bgp-tunnel-00.txt): the origin of 6PE (Introduction); the same-family next hop problem (§4); no bottom label at that time (Going deeper: the label the first draft didn't have)
- [RFC 4029 §4.1.1](https://www.rfc-editor.org/rfc/rfc4029.html#section-4.1.1): ISP IPv6 scenarios, March 2005: the ways to carry IPv6 over an MPLS backbone compared, 6PE as an interim mechanism
- [RFC 4798 §5, §6](https://www.rfc-editor.org/rfc/rfc4798.html#section-5): label spoofing between networks; thanks to Tri T. Nguyen, who initiated the document
- [RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): why a VPN route's next hop carries a zero Route Distinguisher
- [RFC 8277](https://www.rfc-editor.org/rfc/rfc8277.html): carrying labels in BGP (SAFI 4); §2.2, NLRI with one label, Length in bits (the figure)
- [RFC 4760 §3](https://www.rfc-editor.org/rfc/rfc4760.html#section-3): the `MP_REACH_NLRI` attribute (the figure)
- [RFC 3032](https://www.rfc-editor.org/rfc/rfc3032.html): §2.1, reserved labels 0 and 2; §2.3.2, label-switching an ICMP message onward toward the destination
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): IPv4 routes with an IPv6 next hop, the direction Linux does support
- Kernel test on the lab VM (Linux 6.8.0, 2026-12-08): the `ip route` commands and their errors quoted above

## Summary

- 6PE and 6VPE carry IPv6 across a core that runs only IPv4 and MPLS. Only the PE routers become dual
  stack; the core routers keep switching the IPv4 labels they already know.
- The PEs exchange IPv6 routes over their existing IPv4 BGP sessions. Each route names a prefix, a next
  hop and a label.
- The next hop is the PE's IPv4 loopback written as an IPv4-mapped IPv6 address. The receiving PE takes
  the IPv4 address back out and resolves it through LDP.
- The packet carries two labels. The inner one is needed because the last core router pops the outer
  one, and an IPv4-only router can't be relied on to send a bare IPv6 packet.
- Two labels add 8 bytes, and IPv6 routers never fragment. Every core link should therefore carry at
  least 1,280 bytes plus the label overhead.
- 6PE carries global IPv6 routes in one table. 6VPE carries routes that belong to a VRF, with a Route
  Distinguisher, Route Targets and a VPN label, as in an IPv4 L3VPN.
- 6PE postpones the upgrade of the core rather than avoiding it, and the IPv6 service fails when the
  IPv4 label path under it fails.
- In these labs FRR exchanges the routes, but the Linux kernel refuses an IPv6 route through an IPv4
  next hop, so no IPv6 packet is forwarded.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| 6PE | IPv6 Provider Edge: global IPv6 routes carried over an IPv4 MPLS core | The idea: let the core never see IPv6 |
| 6VPE | The IPv6 twin of the IPv4 L3VPN: IPv6 routes that belong to a customer's VRF | 6VPE: the same trick inside a VRF |
| Dual stack | Running IPv4 and IPv6 side by side on one router | Why an edge-only trick was needed |
| Labeled unicast (SAFI 4) | The BGP address family that sends a label with each ordinary route | How a PE learns the other PE's IPv6 routes |
| IPv4-mapped IPv6 address | An IPv4 address placed after the fixed prefix ::ffff:0:0/96 | The next hop is an IPv4 address dressed as IPv6 |
| 6PE label | The inner label the egress PE advertises with each IPv6 route | Why the IPv6 route needs its own label |
| IPv6 explicit null (label 2) | A label that means "pop me, an IPv6 packet follows" | Why the IPv6 route needs its own label |
| Packet Too Big | The ICMPv6 message that tells a host its packet doesn't fit on a link | Packet Too Big inside an IPv4 core |
| VPN-IPv6 (SAFI 128) | The BGP address family for IPv6 routes in a VPN, each with a Route Distinguisher | 6VPE: the same trick inside a VRF |

## Check your understanding

1. Write the IPv4-mapped IPv6 next hop a PE with loopback 10.255.0.6 puts on its 6PE routes, and say which protocol resolves it on the receiving PE.
2. A provider turns off PHP and uses explicit null everywhere. Would 6PE still need its own per-route label? Think about what the egress PE must learn from the packet.
3. Why can't a 6VPE route be imported into the wrong customer's VRF even if two customers use the same IPv6 prefix?
4. Which parts of the network must be upgraded to deploy 6PE, and which can stay as they are?

## Where you'll see this

- `mpls-inter-as-option-c`: BGP labeled unicast for IPv4 loopbacks, the same AFI/SAFI machinery 6PE uses for IPv6 prefixes.
- `mpls-l3vpn-bgp-free-core` (and the `mpls-l3vpn` series): the IPv4 VPN family that 6VPE mirrors, with RDs, RTs and the two-label stack.
- `srv6-l3vpn` in 14-srv6: the other way to carry IPv6 customers, with an IPv6-only core.
