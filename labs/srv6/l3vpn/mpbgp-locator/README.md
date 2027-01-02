# MP-BGP over IPv6 and binding BGP to an SRv6 locator

## Introduction

**Where the module stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story. The `srv6-host-steering-*` labs had hosts wrap packets in an outer IPv6 header. This series
has provider routers do it for customers.

**The problem this series solves.** A service provider carries many customers across one shared
backbone, and each customer has its own private routing table, often with the same private
addresses as the next one. That is a Layer 3 Virtual Private Network (L3VPN). The core routers
shouldn't have to know any customer's routes. With Multiprotocol Label Switching (MPLS), two labels
do the job; SRv6 does it with one IPv6 address, and the core runs nothing but IPv6 and its routing
protocol.

**Where it came from.** The design is the MPLS one, from 1999, with a new way of wrapping the packet.
The Border Gateway Protocol (BGP) extensions that announce the SIDs were first drafted in 2017 and
became Request for Comments (RFC) 9252 in July 2022. `srv6-reading-vpn-and-services` tells that
story.

**Where it's used today.** SoftBank's nationwide SRv6 network and China Telecom's multi-city one in
Sichuan both deployed the BGP VPN extensions for SRv6, according to an Internet-Draft that listed
deployments until April 2022
([draft-matsushima-spring-srv6-deployment-status-15 §2.1, §2.2](https://www.ietf.org/archive/id/draft-matsushima-spring-srv6-deployment-status-15.txt)).

**Where this lab fits.** This is the first of three labs in the `srv6-l3vpn` series. It builds the
BGP session between the two edge routers and binds BGP to the SRv6 locator.
`srv6-l3vpn-end-dt4-dt6` then advertises a service SID for each address family, and
`srv6-l3vpn-end-dt46` one SID for both.

## Before you start

- `srv6-locators-sids-srh-forwarding`: Segment Routing over IPv6 (SRv6) locators and Segment Identifiers (SIDs).
- `mpls-l3vpn`: Layer 3 Virtual Private Network (L3VPN) concepts, Route Distinguishers, and Route Targets.
- Border Gateway Protocol (BGP) basics: what a session between two routers in the same network is, and what a route's next hop does.
- Intermediate System to Intermediate System (IS-IS) is taken as given: it already runs in the core and carries the loopbacks and the locators.

## Scenario

Customer A has two dual-stack sites (each runs both versions of the Internet Protocol): `h1` behind `ce1`, and `h2` behind `ce2`. A service provider backbone (`pe1–p1–pe2`) joins them. The provider core runs only Internet Protocol version 6 (IPv6), with Intermediate System to Intermediate System (IS-IS) and SRv6 locators. `p1` has no Multiprotocol Label Switching (MPLS), no Internet Protocol version 4 (IPv4) and no Border Gateway Protocol (BGP).

The Provider Edge (PE) routers already talk to the Customer Edge (CE) routers `ce1` and `ce2`, inside the Virtual Routing and Forwarding (VRF) instance `cust-a`. In this lab you bring up Multiprotocol BGP (MP-BGP) between `pe1` and `pe2`, and you bind BGP to the `MAIN` locator, which is held by Zebra, the central daemon of FRRouting (FRR).

| Node | Role | Loopback | SRv6 locator |
|------|------|----------|--------------|
| `pe1` | Provider Edge 1 (Autonomous System (AS) 65000) | `2001:db8:ffff::1/128` | `fc00:0:1::/48` |
| `p1` | BGP-free core | `2001:db8:ffff::2/128` | `fc00:0:2::/48` |
| `pe2` | Provider Edge 2 (AS 65000) | `2001:db8:ffff::3/128` | `fc00:0:3::/48` |
| `ce1`, `ce2` | Customer Edge (AS 65101 / 65102) | `10.255.0.4`, `.5` | — |

## Concepts for this lab

This section teaches everything this first lab of the series needs. For the full story of SRv6 L3VPNs, read `srv6-reading-vpn-and-services`. It also covers the BGP Prefix-SID attribute (type 40), transposition and the decapsulation behaviors. The next lab introduces all three.

### Collapsing two MPLS labels into one IPv6 address

**The MPLS way.** In a classic MPLS L3VPN, a customer packet going from `pe1` to `pe2` carries **two** 4-byte labels in front of it. Each label has its own job:

- The outer **transport label** gets the packet across the core. Core router `p1` switches on it to reach `pe2`. It is learned from the Label Distribution Protocol (LDP) or from Segment Routing over MPLS (SR-MPLS).
- The inner **Virtual Private Network (VPN) label** is learned from MP-BGP. Once the outer label is gone, it tells `pe2` which VRF table (`cust-a`) to look in.

So every core router must run an MPLS control plane and keep a Label Forwarding Information Base (LFIB).

Why two labels, when one could do it? Because the core shouldn't know the customers. If the core forwarded on customer addresses, it would need every customer's routes, and two customers with the same private addresses would clash. The design in RFC 4364 keeps that knowledge at the edge, so a router that is in no VPN and is not a route reflector (a BGP router that passes routes on to others) "never installs any VPN-IPv4 routes at all" ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)). Such a core router is called a P router, the role p1 has here. SRv6 keeps this idea and changes only how the packet is wrapped.

**The SRv6 way.** SRv6 puts both jobs into **one 128-bit IPv6 destination address** (RFC 9252 §1):

```mermaid
block-beta
  columns 3
  M1["MPLS L3VPN:"]:1 M2["Outer Label (p1 transport) + Inner Label (VRF)"]:1 M3["Customer IP packet"]:1
  S1["SRv6 L3VPN:"]:1 S2["Outer IPv6 dst = fc00:0:3:1:: (Locator + VRF Func)"]:1 S3["Customer IP packet"]:1
```

The top 48 bits (`fc00:0:3::/48`) are `pe2`'s **Locator**. IS-IS already gave `p1` a route for it, and `p1` forwards on it by plain IPv6 Longest-Prefix Match (LPM). The locator itself has two parts: a 32-bit **Block** (`fc00:0000`, shared by every router in the domain) and a 16-bit **Node** (`0003`, `pe2`). The configuration line `prefix fc00:0:3::/48 block-len 32 node-len 16 func-bits 16` on `pe2` sets exactly that split.

The next 16 bits (`:1::`, `:2::`, and so on) are `pe2`'s **Function**. A function value is only a local index. `pe2` binds it to a behavior and a VRF table in its own forwarding table. The behaviors used in this series (`End.DT4`, `End.DT6` and `End.DT46`) remove the outer header and look the inner packet up in that VRF table. Nobody else can work out the behavior from the bits, so the behavior's number travels next to the SID in BGP (RFC 8986 §3.2).

Core router `p1` never looks past the `/48` prefix. So it needs no MPLS, no IPv4 and no BGP: a BGP-free, IPv6-only core.

What does that buy an operator? One protocol less to run and debug in the core: the IS-IS route that already exists is the tunnel. The cost shows up in every packet (question 1 at the end puts numbers on it), and in security, because the VPN's identifier is now an address that anyone with a route to it can aim at.

| Bits | Part | Example in `fc00:0:3:1::` | Who reads it |
|---|---|---|---|
| 0–31 | Block | `fc00:0000` | nobody separately: part of the locator route |
| 32–47 | Node | `0003` (`pe2`) | `p1`, by LPM on `fc00:0:3::/48` |
| 48–63 | Function | `0001` | `pe2` only, in its local SID table |
| 64–127 | unused | zeros | must be zero (RFC 8986 §3.1) |

### MP-BGP over IPv6 carrying VPNv4 and VPNv6

**The idea.** Plain BGP-4 carried only IPv4 unicast prefixes. MP-BGP lets one session carry many kinds of routes, each kind called an **address family** (RFC 4760). The Transmission Control Protocol (TCP) session on port 179 is only the pipe: the IP version of the pipe says nothing about what flows through it.

**Why it was added this way.** The aim was to extend BGP-4 without breaking routers that don't know the extension. RFC 4760 found that only a few pieces of BGP-4 were tied to IPv4, and moved the prefixes and their next hop into two new attributes. These are optional and non-transitive, so an older router ignores them and doesn't pass them on ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).

**How the two routers agree.** During the `OPEN` exchange, each router lists what it can carry as **capabilities** (RFC 5492). The Multiprotocol capability has Capability Code 1 and a 4-byte value (RFC 4760 §8):

- a 2-byte Address Family Identifier (AFI);
- a reserved byte;
- a 1-byte Subsequent Address Family Identifier (SAFI).

`pe1` and `pe2` each send two of them over one Internal BGP (iBGP) session between their IPv6 loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`). A family is usable only if both sides listed it. `update-source lo` makes the session start from the loopback, which IS-IS keeps reachable over any surviving link.

Asking first avoids a harsh reaction. A basic BGP router must end the session when the opening message contains an optional parameter it doesn't recognize. Capabilities were created so that two routers can still peer when one of them offers something the other has never heard of ([RFC 5492 §1](https://www.rfc-editor.org/rfc/rfc5492.html#section-1)). The price is a quiet failure: forget to activate a family on one side and the session still comes up, only without that family. So don't stop at "the session is up". Look at the summary of **each** family.

| `vtysh` name | Common name | AFI / SAFI | Carries |
|---|---|---|---|
| `ipv4 vpn` | VPNv4 | 1 / 128 | Customer IPv4 prefixes with a Route Distinguisher (RD, RFC 4364 §4.3.4) |
| `ipv6 vpn` | VPNv6 | 2 / 128 | Customer IPv6 prefixes with an RD (RFC 4659 §3.2) |

**How routes travel.** VPN routes don't fit in the classic fields of the BGP UPDATE message. So their Network Layer Reachability Information (NLRI) rides in two path attributes: `MP_REACH_NLRI` (type 14) to announce and `MP_UNREACH_NLRI` (type 15) to withdraw (RFC 4760 §3–§4). Each customer route gets an 8-byte **RD** in front of it. That keeps overlapping private addresses from different tenants unique inside BGP. One or more **Route Target (RT)** extended communities decide which VRFs import the route. The next lab sets both.

<details class="deeper"><summary>Going deeper: what a VPNv4 route looks like inside MP_REACH_NLRI</summary>

A VPN route is a normal prefix with two things glued in front of it. Reading one field by field:

| Field | Size | In the next lab's route `10.255.0.3:100:192.168.2.0/24` |
|---|---|---|
| Length (bits) | 1 byte | 24 label bits + 64 RD bits + 24 prefix bits = 112 |
| Label | 3 bytes | an MPLS label field; with SRv6 it carries part of the SID instead (next lab) |
| Route Distinguisher | 8 bytes | Type 1: 2-byte type, 4-byte IPv4 administrator `10.255.0.3`, 2-byte number `100` |
| Prefix | 0–4 bytes | `192.168.2` (only the bytes the prefix length needs) |

RFC 4364 §4.2 defines three RD types: Type 0 (2-byte AS number : 4-byte number), Type 1 (IPv4 address : 2-byte number) and Type 2 (4-byte AS number : 2-byte number). The RD has no routing meaning of its own: it only makes `192.168.2.0/24` from tenant A a different BGP route from `192.168.2.0/24` from tenant B.

The same attribute also carries the BGP next hop. RFC 9252 §5 says the egress PE sets it to one of its IPv6 addresses, and §5.1 points to RFC 8950 for carrying an IPv6 next hop with IPv4 VPN routes. In FRRouting (FRR) that takes `neighbor … capability extended-nexthop` on the session. Before RFC 8950, no solution was specified for IPv4 VPN routes with an IPv6 next hop ([§1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1)).

Without the capability, the next hop would be an IPv4 address, such as the PE's IPv4 router ID (`10.255.0.3`). Nothing in this IPv6-only core routes such an address. So the receiving PE would find the next hop unresolvable and not use the route: the packet itself would be sent to the SID, but BGP still requires a resolvable next hop (RFC 4271 §9.1.2).

With the capability, the VPNv4 next hop is `pe2`'s IPv6 loopback, which IS-IS carries. You can see the difference in `show bgp ipv4 vpn` once routes flow in the next lab.

IPv6 routes over an IPv4 core already had a way. RFC 4659 and RFC 4798 put the IPv4 address inside the IPv6 next-hop field as an IPv4-mapped address. RFC 8950 says there is clearly no generally applicable method for the reverse, an IPv6 address inside an IPv4 next-hop field. It names the need: carriers that join IPv4 islands across an IPv6 core ([RFC 8950 §1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1)).

</details>

### The customer's own table: Linux VRF `cust-a`

**The idea.** Each PE keeps Customer A's routes in a separate routing table, so they never mix with the core's routes.

**How Linux does it.** On both `pe1` and `pe2`, the customer-facing interface (`eth2`, toward `ce1` or `ce2`) lives inside the Linux VRF `cust-a`. A Linux **VRF device** is a virtual interface bound to one routing table (`100` here). This series' setup attaches `eth2` to it with `ip link set eth2 master cust-a`. Packets arriving on an attached interface are looked up in table 100 instead of the main table. The kernel does this with an `l3mdev` policy rule at preference 1000.

The RFCs ask only for a separate table per customer. The VRF device, the table number 100 and the policy rule are Linux's way to build it, so another router's configuration for the same VPN looks quite different.

| Table | Holds |
|---|---|
| main | the IS-IS core links and the SRv6 locators |
| 100 (`cust-a`) | only Customer A |

**The safety net.** Each VRF table starts with `unreachable default metric 4278198272`. The kernel VRF documentation's setup steps add this default route to the VRF's table, and this series' setup does the same. Without it, a lookup that finds nothing in table 100 would move on to the next policy rule (`ip-rule(8)`) and end up in the main table. The unreachable route stops the lookup inside the VRF.

Why the huge metric? The documentation says this high value ensures that a routing protocol suite can override the default. FRR reads the top byte as the administrative distance and the rest as the metric, so it shows the route as `[255/8192]`. Until MP-BGP exports VRF `cust-a` into VPNv4 and VPNv6 in the next lab, `ce1`'s routes stay in `pe1`'s table 100 and never cross the backbone.

Step through what VRF isolation means for `h1`'s traffic right now.

```show
title: VRF cust-a starts empty
text: Step through h1's ping arriving at pe1 inside VRF cust-a before any VPN routes exist.
simplifies: ce1's External BGP (eBGP) route exchange with pe1 is assumed up; only pe1's two tables are shown.
tables:
  "pe1 routing tables":
    columns: [table, has]
    rows:
      - ["main (default)", "IS-IS core links, fc00:0:3::/48"]
      - ["100 (cust-a)", "192.168.1.0/24 via ce1, unreachable default"]
simulate:
  - caption: h1's packet for 192.168.2.10 reaches pe1 on eth2, which belongs to VRF cust-a, so pe1 looks only in table 100.
    send: [{path: [h1, ce1, pe1], label: "IPv4 to 192.168.2.10", color: "#e8590c"}]
  - caption: Table 100 has no route for 192.168.2.0/24, only the unreachable default, so pe1 drops it. The core routes in main are invisible to the VRF.
    ports: {pe1:eth2: {text: VRF cust-a, tone: info}}
    send: [{path: [pe1, p1], label: "IPv4", color: "#e8590c", drop: "unreachable in table 100"}]
```

### Binding BGP to Zebra's `MAIN` locator

**Why a manager is needed.** Two daemons on `pe2` want SIDs from the same `/48`: `isisd` for its `End` and `End.X` SIDs, and `bgpd` for the VPN service SIDs it will create in the next lab. If each picked function values on its own, both could choose `fc00:0:3:1::` and the kernel could install only one behavior for it.

**How FRRouting (FRR) solves it.** Zebra is FRR's central daemon: it owns the kernel routing table. The locator is defined once, in Zebra (`segment-routing` → `srv6` → `locators` → `locator MAIN`). This lab's start config already has it.

Configuring `segment-routing srv6` → `locator MAIN` inside `router bgp 65000` makes `bgpd` ask Zebra for the locator. It asks over the Zebra Application Programming Interface (ZAPI). Zebra hands out every SID itself, so `bgpd` and `isisd` can never collide.

In FRR 10.4 neither daemon leases a block of its own. Each one receives the locator's prefix and lengths. Then it asks Zebra's SID manager for one SID at a time, when it needs one (`bgp_zebra_request_srv6_sid()` in `bgpd/bgp_zebra.c`).

Binding the locator exports no VRF routes and creates no SIDs yet. It only tells `bgpd` which pool to draw from in the next lab. FRR's documentation notes the locator name must exist in Zebra, but you can configure the two pieces in either order.

That freedom has a trap. A misspelled locator name is accepted, because Zebra might still learn that name later. Nothing looks wrong in this lab, since no SID is needed yet. The fault surfaces when a VRF asks for a SID and gets none. That is why the check below reads the locator back from BGP: the name must come with a prefix under it.

How SIDs are shared out inside one router is FRR's own design. The RFCs define what a SID looks like and how it is advertised, not which daemon hands it out.

Step through BGP joining the locator that IS-IS already uses.

```show
title: bgpd joins locator MAIN
text: "This lab's run with the solutions in: pe2's locator as Zebra and bgpd each print it after Task 1."
scene:
  type: terminal
  host: "pe2 (vtysh)"
  prompt: "pe2#"
  from: "srv6-l3vpn-mpbgp-locator solved, pe2: srv6 locator MAIN detail, bgp segment-routing srv6"
simplifies: "Output trimmed to the lines discussed below."
simulate:
  - caption: "Zebra's view: MAIN is fc00:0:3::/48 with block 32, node 16, function 16. One chunk, the whole /48, still owner system."
    run:
      cmd: show segment-routing srv6 locator MAIN detail
      out: |
        Name: MAIN
        Prefix: fc00:0:3::/48
        Block-Bit-Len: 32
        Node-Bit-Len: 16
        Function-Bit-Len: 16
        Chunks:
        - prefix: fc00:0:3::/48, owner: system
      hl: {"owner: system": info}
  - caption: "bgpd's view: it is bound to MAIN and knows its lengths, but has no chunk and no functions. Every tovpn_sid is (null): no VRF exports with a SID yet. The next lab's sid vpn export auto fills these in."
    run:
      cmd: show bgp segment-routing srv6
      out: |
        locator_name: MAIN
          prefix: fc00:0:3::/48
        locator_chunks:
        functions:
        bgps:
        - name: cust-a
          vpn_policy[AFI_IP].tovpn_sid: (null)
          vpn_policy[AFI_IP6].tovpn_sid: (null)
      hl: {"locator_name: MAIN": ok, "(null)": warn}
```

### Reading the `show` output in this lab

**`show bgp ipv4 vpn summary`** and **`show bgp ipv6 vpn summary`**: look at the `State/PfxRcd` column. A number there is the count of prefixes received from that peer. It proves the IPv6 TCP session is `Established` and negotiated that VPN address family. A state name means it is not (RFC 4271 §8.2.2):

| State | Meaning |
|---|---|
| `Idle` | refusing connections, no resources allocated |
| `Connect` | waiting for its own TCP connection to complete |
| `Active` | an attempt failed; listening for, and accepting, a TCP connection from the peer |

**`show bgp segment-routing srv6`** prints four blocks in FRR 10.4:

| Line | Meaning after Task 1 |
|---|---|
| `locator_name: MAIN` | `bgpd` is bound to the locator; the indented lines below it show the prefix Zebra sent (`fc00:0:1::/48` on `pe1`) and its block, node, function and argument lengths |
| `locator_chunks:` | empty: FRR 10.4's `bgpd` no longer requests chunks, it asks Zebra for single SIDs |
| `functions:` | SIDs `bgpd` has allocated: none yet |
| `bgps:` | one entry per BGP instance (`default` and `cust-a`); the `tovpn_sid` lines print `(null)` until a VRF exports with a SID |

## Establishing MP-BGP and binding locator `MAIN`

In this lab `pe1` and `pe2` peer over their IPv6 loopbacks across BGP-free `p1`, and BGP takes its service SIDs from locator `MAIN`.

**Predict.** After Task 1, `pe1` and `pe2` peer over **IPv6** loopbacks. What will `State/PfxRcd` show for that peer in `show bgp ipv4 vpn summary`: a state name or a number? If a number, which one, and why?

Once you have your answer, watch the iBGP `OPEN` and `KEEPALIVE` exchange cross BGP-free `p1` over the IPv6 loopbacks before applying Task 1.

```show
title: MP-BGP VPNv4 and VPNv6 session over IPv6 loopbacks
text: Step through pe1 and pe2 establishing iBGP over IPv6 loopbacks across BGP-free p1. After Task 1, Live shows BGP KEEPALIVEs on pe1–p1.
live: {link: "pe1:eth1", filter: "tcp port 179", match: "KEEPALIVE", label: "BGP KEEPALIVE", color: "#1c7ed6"}
simulate:
  - caption: "pe1 opens a TCP session on port 179 with source address 2001:db8:ffff::1, its loopback, and sends an OPEN listing two Multiprotocol capabilities, VPNv4 and VPNv6. p1 just routes the IPv6 packet; it runs no BGP."
    send:
      - {path: [pe1, p1, pe2], label: "BGP OPEN (VPNv4 + VPNv6)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65000", Source: "2001:db8:ffff::1", Destination: "2001:db8:ffff::3", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}, tag: [MP cap 1, MP cap 2]}
  - caption: "pe2 answers with its own OPEN, listing the same two families. The address family a session carries is set by these capabilities, not by the IP version of the TCP session underneath."
    send:
      - {path: [pe2, p1, pe1], label: "BGP OPEN (VPNv4 + VPNv6)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65000", Source: "2001:db8:ffff::3", Destination: "2001:db8:ffff::1", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}, tag: [MP cap 1, MP cap 2]}
  - caption: "A KEEPALIVE confirms the OPEN and the session is Established, ready to carry both VPN families."
    send:
      - {path: [pe1, p1, pe2], label: "KEEPALIVE (Established)", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Source: "2001:db8:ffff::1", Destination: "2001:db8:ffff::3"}}
```

**Task 1.** On `pe1` and `pe2`, establish the iBGP session between `2001:db8:ffff::1` and `2001:db8:ffff::3` (using `update-source lo` and `capability extended-nexthop`), activate both `ipv4 vpn` and `ipv6 vpn`, and bind BGP SRv6 to locator `MAIN`.

```on:pe1
configure terminal
router bgp 65000
 neighbor 2001:db8:ffff::3 remote-as 65000
 neighbor 2001:db8:ffff::3 update-source lo
 neighbor 2001:db8:ffff::3 capability extended-nexthop
 !
 address-family ipv4 vpn
  neighbor 2001:db8:ffff::3 activate
 exit-address-family
 !
 address-family ipv6 vpn
  neighbor 2001:db8:ffff::3 activate
 exit-address-family
 !
 segment-routing srv6
  locator MAIN
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    router bgp 65000
     address-family vpnv4 unicast
      segment-routing srv6
       locator MAIN
     address-family vpnv6 unicast
      segment-routing srv6
       locator MAIN
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
junos:
  cmd: |
    set protocols bgp group to-PE-all family inet-vpn unicast advertise-srv6-service
    set protocols bgp group to-PE-all family inet-vpn unicast accept-srv6-service
    set protocols bgp group to-PE-all family inet6-vpn unicast advertise-srv6-service
    set protocols bgp group to-PE-all family inet6-vpn unicast accept-srv6-service
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/segment-routing/topics/topic-map/bgp-srv6-network-programming.html
```

```on:pe2
configure terminal
router bgp 65000
 neighbor 2001:db8:ffff::1 remote-as 65000
 neighbor 2001:db8:ffff::1 update-source lo
 neighbor 2001:db8:ffff::1 capability extended-nexthop
 !
 address-family ipv4 vpn
  neighbor 2001:db8:ffff::1 activate
 exit-address-family
 !
 address-family ipv6 vpn
  neighbor 2001:db8:ffff::1 activate
 exit-address-family
 !
 segment-routing srv6
  locator MAIN
 exit
exit
end
```

Verify the MP-BGP session and BGP's SRv6 locator binding on `pe1`:

```on:pe1
show bgp ipv4 vpn summary
show bgp ipv6 vpn summary
show bgp segment-routing srv6
```

### What happened

`State/PfxRcd` shows `0` for both families. The number proves the session is `Established` with VPNv4 and VPNv6 negotiated. It is `0` because VRF `cust-a` has not been exported into VPNv4 or VPNv6 yet, so no customer routes cross.

MP-BGP keeps the IP version of the TCP session (IPv6) separate from the NLRI inside BGP `MP_REACH_NLRI` updates (RFC 4760). So one IPv6 TCP session can carry both `VPNv4` and `VPNv6` routes across BGP-free `p1`. `show bgp segment-routing srv6` confirms BGP is bound to Zebra's `MAIN` locator: `fc00:0:1::/48` on `pe1`, `fc00:0:3::/48` on `pe2`.

Step through the session you just brought up, with the capabilities that made it carry both VPN families.

```show
title: One IPv6 TCP session, two VPN address families
text: Step through pe1 and pe2 exchanging OPENs over their IPv6 loopbacks across BGP-free p1.
simplifies: The TCP handshake and KEEPALIVE timers are not shown.
simulate:
  - caption: pe1 opens TCP port 179 to 2001:db8:ffff::3 and sends OPEN with two Multiprotocol capabilities.
    send:
      - path: [pe1, p1, pe2]
        label: OPEN
        color: "#1c7ed6"
        pdu: {proto: BGP OPEN, My AS: 65000, Source: "2001:db8:ffff::1", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}
        tag: [MP cap 1, MP cap 2]
  - caption: pe2 answers with the same two capabilities. Both families are negotiated on one session; the transport being IPv6 doesn't matter.
    send:
      - path: [pe2, p1, pe1]
        label: OPEN
        color: "#1c7ed6"
        pdu: {proto: BGP OPEN, My AS: 65000, Source: "2001:db8:ffff::3", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}
        tag: [MP cap 1, MP cap 2]
  - caption: KEEPALIVEs confirm the session is Established. p1 forwarded every packet by plain IPv6 and runs no BGP.
    send:
      - {path: [pe1, p1, pe2], label: KEEPALIVE, color: "#1c7ed6"}
      - {path: [pe2, p1, pe1], label: KEEPALIVE, color: "#1c7ed6"}
```
```show
title: "The session restart, as captured on pe1"
text: "This lab's run with the solutions in: tcpdump on pe1 eth1, tcp port 179, while clear bgp * reset the session. Step through the messages."
scene:
  type: ladder
  parties: [{pe1: "pe1 2001:db8:ffff::1"}, {pe2: "pe2 2001:db8:ffff::3"}]
  from: "srv6-l3vpn-mpbgp-locator solved: tcpdump -i eth1 tcp port 179 on pe1 across clear bgp *"
simplifies: "TCP handshakes and ACKs are left out, and so are most capabilities. Hop limit 254 on pe2's packets shows they crossed p1."
simulate:
  - caption: "clear bgp * makes pe1 close the session: a NOTIFICATION, Cease."
    send:
      - {from: pe1, to: pe2, label: "NOTIFICATION Cease", color: "#c92a2a"}
  - caption: "2 seconds later pe2 opens a new TCP connection to port 179 and sends OPEN. Two Multiprotocol capabilities: IPv4 labeled VPN (AFI 1, SAFI 128) and IPv6 labeled VPN (AFI 2, SAFI 128)."
    send:
      - {from: pe2, to: pe1, label: "OPEN AS 65000", color: "#1c7ed6", pdu: {proto: BGP OPEN, my AS: "65000", Holdtime: 180 s, ID: 10.255.0.3, MP cap 1: "AFI 1 SAFI 128", MP cap 2: "AFI 2 SAFI 128"}, tag: [MP cap 1, MP cap 2]}
  - caption: "pe1 answers with its own OPEN, the same two families. Both sides send KEEPALIVE: the session is Established."
    send:
      - {from: pe1, to: pe2, label: "OPEN, same families", color: "#1c7ed6"}
      - {from: pe1, to: pe2, label: "KEEPALIVE", at: 0.4, color: "#2b8a3e"}
      - {from: pe2, to: pe1, label: "KEEPALIVE", at: 0.6, color: "#2b8a3e"}
  - caption: "About 1 second later pe2 sends End-of-RIB for each family: an UPDATE with an empty unreachable list. No VRF exports routes yet, so there is nothing else to send. That is why State/PfxRcd shows 0."
    send:
      - {from: pe2, to: pe1, label: "UPDATE End-of-RIB VPNv4", color: "#1c7ed6"}
      - {from: pe2, to: pe1, label: "UPDATE End-of-RIB VPNv6", at: 0.4, color: "#1c7ed6"}
```


<details class="deeper"><summary>Going deeper: what the ingress PE checks before it uses a VPN route</summary>

Once routes flow, a received VPN route is only usable if the packet can actually reach the SID it names. RFC 9252 §5 makes this a rule. The ingress PE MUST check that the SRv6 service SID resolves (some route in its table covers it). Only then can the route win the best-path selection. On `pe1`, the covering route for any `pe2` SID is the IS-IS route `fc00:0:3::/48`.

FRR tracks this in its next-hop cache. FRR's documentation shows `show bgp nexthop detail` listing a SID (such as `2001:db8:2:2::`) as `valid` with the interface and the VPN paths that depend on it. Suppose the locator route disappears, for example because IS-IS on `pe2` stops advertising it. Then the SID becomes invalid, and the VPN routes that use it are not installed. That is comparable to MPLS, where a VPN route is useful only if the PE can reach its next hop.

Why check the SID and not just the BGP next hop? RFC 9252 doesn't say; this is the lesson's own reasoning. The two are different addresses with different routes. Here the next hop is a loopback address, and the SID lies in the locator. One can be reachable while the other is not. If BGP looked only at the loopback, it could install a route whose packets are sent to an address no router knows, and they would vanish in the core. The rule has one exception: a local policy may use another way to steer traffic to the egress PE ([RFC 9252 §5](https://www.rfc-editor.org/rfc/rfc9252.html#section-5)).

**Scale.** This lab uses a direct iBGP session because there are only two PEs. iBGP doesn't pass routes learned from one iBGP peer to another, so *n* PEs need *n*(*n*−1)/2 sessions. Larger networks can use route reflectors instead (RFC 4456), which RFC 9252 §5 names as part of the standard propagation.

The SRv6 parts of the route should pass through a reflector unchanged as long as the next hop is unchanged (RFC 9252 §2). So the reflector needs no locator and no SIDs of its own. If a router on the way does change the next hop, it should put its own SID in, because traffic will now arrive there.

</details>

```quiz
question: "Can the IPv6 iBGP session between 2001:db8:ffff::1 and ::3 carry IPv4 VPN routes?"
choices:
  - text: "Yes: MP-BGP negotiates address families in OPEN, independent of the transport's IP version"
    correct: true
    why: "VPNv4 (AFI 1 / SAFI 128) is just another capability on the session; the NLRI travels inside MP_REACH_NLRI."
  - text: "No: IPv4 routes need an IPv4 session"
    why: "That was true before MP-BGP; RFC 4760 decouples the session from what it carries."
  - text: "Only if p1 runs BGP too"
    why: "p1 just forwards the TCP packets; it takes no part in BGP."
```

```quiz
question: "`show bgp ipv4 vpn summary` shows `0` under State/PfxRcd. What does that tell you?"
choices:
  - text: "The session is Established with VPNv4 negotiated, but no routes have been exported yet"
    correct: true
    why: "A number means the family is up; Idle, Connect or Active would mean the session isn't."
  - text: "The session failed"
    why: "A failed session shows a state name, not a number."
  - text: "VPNv4 isn't negotiated"
    why: "A family that wasn't negotiated wouldn't show a received count at all."
```

```quiz
question: "Why does h1 still fail to reach h2 after Task 1?"
choices:
  - text: "VRF cust-a hasn't exported or imported any routes, so pe1's table 100 has no route for 192.168.2.0/24"
    correct: true
    why: "The session and the locator binding are plumbing; routes and service SIDs come in the next lab."
  - text: "p1 has no route to pe2's locator"
    why: "IS-IS already installed fc00:0:3::/48 on p1."
  - text: "The BGP session isn't up"
    why: "It is Established; it just carries no VPN routes yet."
```

## Summary

- In an MPLS L3VPN each customer packet carries two labels, one for the way across the core and one for the customer's table. SRv6 puts both jobs into one 128-bit IPv6 destination address.
- The top 48 bits of that address are pe2's locator, and p1 forwards on them with the route IS-IS already gave it. The next 16 bits are the function, a local index that only pe2 reads.
- So the core router needs no MPLS, no IPv4 and no BGP, and never holds a customer route.
- You brought up one iBGP session between the IPv6 loopbacks of pe1 and pe2 that can carry both VPNv4 and VPNv6. The IP version of the session says nothing about what flows through it.
- Each router lists its address families as capabilities when the session opens. A family left out on one side doesn't stop the session, so look at the summary of each family.
- A number under State/PfxRcd proves the session is Established with that family negotiated. It is 0 here because VRF cust-a has not been exported yet.
- Binding BGP to locator `MAIN` creates no SIDs yet. It tells bgpd which pool to draw from, and Zebra hands out every SID, so bgpd and isisd can't collide.
- A misspelled locator name is accepted and nothing looks wrong in this lab, so read the name and its prefix back from BGP.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transport label | The outer MPLS label, which gets the packet across the core to the egress PE | Collapsing two MPLS labels into one IPv6 address |
| VPN label | The inner MPLS label, which tells the egress PE which VRF table to look in | Collapsing two MPLS labels into one IPv6 address |
| Locator | The top 48 bits of a SID here: a block shared by the domain plus the node's own number | Collapsing two MPLS labels into one IPv6 address |
| Function | The 16 bits after the locator: a local index bound to a behavior and a VRF table | Collapsing two MPLS labels into one IPv6 address |
| Address family | One kind of route that an MP-BGP session can carry, such as VPNv4 or VPNv6 | MP-BGP over IPv6 carrying VPNv4 and VPNv6 |
| Capability | An entry in the opening message that lists something the router can do, such as one address family | MP-BGP over IPv6 carrying VPNv4 and VPNv6 |
| Route Distinguisher (RD) | 8 bytes in front of a customer route that keep overlapping addresses unique inside BGP | MP-BGP over IPv6 carrying VPNv4 and VPNv6 |
| Route Target (RT) | An extended community that decides which VRFs import a route | MP-BGP over IPv6 carrying VPNv4 and VPNv6 |
| VRF device | A Linux virtual interface bound to one routing table, 100 for cust-a | The customer's own table: Linux VRF cust-a |
| Zebra | FRR's central daemon, which owns the kernel routing table, holds the locator and hands out every SID | Binding BGP to Zebra's `MAIN` locator |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-l3vpn-mpbgp-locator
```

## Security lens

- An unauthenticated iBGP session between `pe1` and `pe2` lets an on-path attacker reset the session. The attacker could also inject forged VPN routes that point to an SRv6 SID the attacker controls.
- RFC 9252 adds no new protection for the session. It points to the existing BGP session-authentication measures, including the TCP Authentication Option of RFC 5925 ([RFC 9252 §9.1](https://www.rfc-editor.org/rfc/rfc9252.html#section-9.1)).
- Notice it: `show bgp ipv4 vpn summary` shows unexpected session resets (`PfxRcd` drops) or unknown next-hop/SID prefixes in `show bgp ipv4 vpn`.
- Stop it: protect the iBGP session with TCP Authentication Option (TCP-AO) or Message Digest 5 (MD5) passwords, enable Generalized Time to Live (TTL) Security Mechanism (GTSM) where applicable, and filter TCP port 179 to loopback prefixes only.

## Further consideration

1. MPLS L3VPN adds 8 bytes of overhead (two 4-byte labels), whereas SRv6 L3VPN adds at least 40 bytes (an outer IPv6 header), and 64 if the headend (the router that wraps the packet) also writes a one-SID Segment Routing Header (SRH), before any Traffic Engineering (TE) segments. What operational simplifications motivate carriers to choose SRv6 despite that tax?
2. Because `p1` runs no BGP and has no customer routes, how does `p1` know where to forward packets carrying `pe2`'s future service SIDs?

## Reference

- [RFC 4271 §8.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-8.2.2): BGP finite state machine (`Idle`, `Connect`, `Active`)
- [RFC 4364 §4.2, §4.3.4](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2): Route Distinguisher types and VPN-IPv4 NLRI (AFI 1 / SAFI 128)
- [RFC 4456 §1](https://www.rfc-editor.org/rfc/rfc4456.html#section-1): the iBGP full-mesh rule and route reflection
- [RFC 4659 §3.2](https://www.rfc-editor.org/rfc/rfc4659.html#section-3.2): VPN-IPv6 (AFI 2 / SAFI 128)
- [RFC 4760 §3, §4, §8](https://www.rfc-editor.org/rfc/rfc4760.html#section-8): Multiprotocol Extensions for BGP-4: `MP_REACH_NLRI` (14), `MP_UNREACH_NLRI` (15), Capability Code 1
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492.html): Capabilities Advertisement with BGP-4
- [RFC 8277 §2.2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2.2): labeled NLRI encoding (Length counts label bits plus prefix bits)
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop
- [RFC 8986 §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.1): SID format (locator, function, argument) and why behaviors are advertised with the SID
- [RFC 9252 §1, §2, §5, §5.1](https://www.rfc-editor.org/rfc/rfc9252.html#section-5): BGP Overlay Services over SRv6: next hop, SID resolvability check, IPv4 VPN over an SRv6 core
- [RFC 9252 §9.1](https://www.rfc-editor.org/rfc/rfc9252.html#section-9.1): BGP session security for SRv6 services
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): the TCP Authentication Option named in RFC 9252 §9.1
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): route resolvability for the BGP next hop
- [RFC 4798](https://www.rfc-editor.org/rfc/rfc4798.html): IPv4-mapped IPv6 next hop, as described in RFC 8950 §1
- [RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): a core router never installs VPN routes
- [RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1): what was tied to IPv4 in BGP-4, and why the new attributes are optional and non-transitive
- [RFC 5492 §1](https://www.rfc-editor.org/rfc/rfc5492.html#section-1): why capabilities exist
- [RFC 8950 §1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1): IPv4 islands across an IPv6 core
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html#l3vpn-srv6): `segment-routing srv6`, `locator`, `show bgp nexthop detail`
- [FRR 10.4 source, `bgpd/bgp_vty.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): the `show bgp segment-routing srv6` output lines (`locator_name`, `locator_chunks`, `functions`, `bgps`)
- [FRR 10.4 source, `bgpd/bgp_zebra.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_zebra.c): `bgpd` requests the locator, then single SIDs from Zebra's SID manager (`bgp_zebra_srv6_manager_get_locator()`, `bgp_zebra_request_srv6_sid()`)
- [FRR 10.4 source, `lib/prefix.c`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/prefix.c): `%pI6` prints `(null)` for an unset SID
- [Linux kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): VRF devices, the `l3mdev` rule at preference 1000, and the `unreachable default metric 4278198272` route
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): a rule whose lookup returns nothing lets the next rule run
- [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html): BGP/MPLS VPNs, March 1999 (Introduction)
- [draft-dawra-idr-srv6-vpn-00](https://datatracker.ietf.org/doc/html/draft-dawra-idr-srv6-vpn-00): March 2017, the first draft for SRv6 VPNs in BGP (Introduction)
- [RFC 9252](https://www.rfc-editor.org/rfc/rfc9252.html): July 2022 (Introduction)
- [draft-matsushima-spring-srv6-deployment-status-15](https://www.ietf.org/archive/id/draft-matsushima-spring-srv6-deployment-status-15.txt): April 2022 (expired): SoftBank and China Telecom Sichuan deployed the BGP VPN SRv6 extensions (§2.1, §2.2) (Introduction)
