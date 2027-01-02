# Default route injection into the EVPN fabric

## Introduction

**The border leaf in brief.** A border leaf joins the tenants' routing tables in the fabric to the
routers of the Wide Area Network (WAN) outside, and passes the WAN's routes in as Ethernet Virtual
Private Network (EVPN) Route Type 5. The first lab of this series, `dc-border-leaf-vrf-lite-handoff`,
tells where the design came from.

**The problem: the rest of the world.** A tenant's servers may need to reach any address on the
Internet, and no compute leaf should carry a route for every one of them. One default route,
`0.0.0.0/0`, learned from the WAN and carried into the fabric, covers everything the leaves don't
know more precisely.

**Where it came from.** The two rules behind this lab are older than EVPN fabrics. The "sanctity of longest match" comes from Request for Comments (RFC) 1812, the 1995 requirements for Internet routers. Passing on the default that a border router learned from the WAN is advice from RFC 7938, the 2016 guide to the Border Gateway Protocol (BGP) in large data centers.

**Where this lab fits.** This is the last of three labs in the border leaf series of the data
center module. `wan1` sends a default route, and `border1` carries it into the fabric so `h1` can
reach a service no one advertises. After it, `dc-troubleshooting` closes the module.

## Before you start

<!-- only: srl -->
- `dc-border-leaf-external-ebgp-type-5`: the External Border Gateway Protocol (eBGP) session between `border1` and `wan1`, and the import policy you build on here. You should know how the border leaf turns an external route into a Type 5 route, and what happens to a route that the import policy doesn't list.
<!-- /only -->
<!-- only: frr -->
- `dc-border-leaf-external-ebgp-type-5-frr`: the External Border Gateway Protocol (eBGP) session between `border1` and `wan1`, and the import policy you build on here. You should know how the border leaf turns an external route into a Type 5 route, and what happens to a route that the import policy doesn't list.
<!-- /only -->

## Scenario

<!-- only: srl -->
`h1` can now reach the partner subnet `203.0.113.0/24`. But `wan1` also hosts a simulated Internet service at `198.51.100.1/32`, and nobody advertises a route for it, so `h1` gets `Destination Net Unreachable`. You won't flood about a million external prefixes into every compute leaf. Instead, `wan1` sends one default route (`0.0.0.0/0`), and `border1` carries it into the fabric as an Ethernet Virtual Private Network (EVPN) Route Type 5.
<!-- /only -->
<!-- only: frr -->
`h1` can now reach the partner subnet `203.0.113.0/24`. But `wan1` also hosts a simulated Internet service at `198.51.100.1/32`, and nobody advertises a route for it, so `h1`'s packets die at `leaf1`'s unreachable default. You won't flood about a million external prefixes into every compute leaf. Instead, `wan1` sends one default route (`0.0.0.0/0`), and `border1` carries it into the fabric as an Ethernet Virtual Private Network (EVPN) Route Type 5.
<!-- /only -->

| Node | Role | Change in this lab |
|------|------|--------------------|
| `wan1` (FRRouting (FRR), Autonomous System (AS) `65200`) | External Wide Area Network (WAN) router | Originate `0.0.0.0/0` toward `10.0.100.0` |
<!-- only: srl -->
| `border1` (SR Linux) | Border leaf | Permit `0.0.0.0/0` in `prefix-set wan-prefixes` |
| `leaf1` (SR Linux) | Compute leaf | Installs `0.0.0.0/0` in `tenant-a` from EVPN (`bgp-evpn`); no change needed |
<!-- /only -->
<!-- only: frr -->
| `border1` | Border leaf | Permit `0.0.0.0/0` in prefix list `wan-prefixes` |
| `leaf1` | Compute leaf | Installs `0.0.0.0/0` in Virtual Routing and Forwarding (VRF) instance `tenant-a` from EVPN; no change needed |
<!-- /only -->

## Concepts for this lab

In lab 2, `border1` took `203.0.113.0/24` from `wan1` and re-originated it into EVPN as a Route Type 5. Here one route stands in for every external prefix: **dynamic default-route injection**. (`dc-reading-evpn-irb-border` covers the whole border leaf design.)

### Protecting compute-leaf forwarding tables with `0.0.0.0/0`

**The problem.** An Internet edge router can hold the full Internet table: about 1.09 million Internet Protocol version 4 (IPv4) prefixes, and it grows every year. A top-of-rack compute leaf's hardware table, its Forwarding Information Base (FIB), depends on the model and forwarding profile. It can be far smaller. Flooding every external prefix into every leaf wastes that memory.

Worse, every rack switch must reprogram its table each time some Internet route flaps. And all that work buys nothing: every external packet leaves through the same border leaf anyway.

**The fix.** Send the leaves one route that says "anything you don't know, give to the border". That is the default route, `0.0.0.0/0`. It solves both scale and churn.

**Where it comes from.** On `wan1`, `neighbor 10.0.100.0 default-originate` advertises **`0.0.0.0/0`** over eBGP. It does so even though `wan1`'s own Routing Information Base (RIB) has no default route.

<!-- only: srl -->
**What `border1` lets in.** `border1`'s import policy `import-wan` has one statement: accept what `prefix-set wan-prefixes` lists. That list holds `203.0.113.0/24` only. Everything else meets the `default-action`, which is `policy-result reject`. This explicit policy is what Request for Comments (RFC) 8212 asks of every eBGP session.
<!-- /only -->
<!-- only: frr -->
**What `border1` lets in.** `border1`'s `import-wan` route-map permits only what the prefix list `wan-prefixes` matches. That list holds `203.0.113.0/24` only. Everything else meets the implicit deny at the end of the route-map. This default-deny is what Request for Comments (RFC) 8212 asks of every eBGP session.
<!-- /only -->

**Why a default needs permission twice.** A default attracts everything, so a router that sends one by mistake pulls in traffic it may not be able to deliver. The standard for classless addressing says a default should be advertised to another routing domain only when a router is explicitly configured to do so, to protect against accidental advertisements ([RFC 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1)). That is why Task 1 needs a command of its own on wan1.

The receiving side should be careful too. The operators' guide to BGP security recommends filtering the default out, except in specific arrangements between a provider and a customer ([RFC 7454 §6.1.6](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.6)). This fabric is such a customer, so you let the default in, but by name.

<!-- only: srl -->
**Where it goes next.** A route that `import-wan` accepts lands in `tenant-a`'s route table. `border1` then re-originates it as one more **EVPN Route Type 5** ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1) gives the model this fabric uses). It travels in the Layer 3 Virtual Extensible LAN (VXLAN) Network Identifier (L3 VNI) `50000`, with BGP next hop `10.255.0.12`. `leaf1` installs one FIB entry that covers every unknown external destination, `198.51.100.1` included.
<!-- /only -->
<!-- only: frr -->
**Where it goes next.** A route that `import-wan` accepts lands in the `tenant-a` instance. `advertise ipv4 unicast` then re-originates it as one more **EVPN Route Type 5** ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1) gives the model this fabric uses). FRR writes the default as `[5]:[0]:[0]:[0.0.0.0]`; the `0` in the middle is the prefix length. It travels in the Layer 3 Virtual Extensible LAN (VXLAN) Network Identifier (L3 VNI) `50000`, with next hop `10.255.0.12`. `leaf1` installs one route that covers every unknown external destination, `198.51.100.1` included.
<!-- /only -->

**Why learn it, not configure it.** You could write a static default on `border1` and redistribute it into EVPN. The two behave differently when something breaks. A learned default lives and dies with the `border1`–`wan1` session. When the session ends, the route disappears, and `border1` withdraws its Type 5 default. In a design with a second border leaf (`border2`), the compute leaves move to it.

<!-- only: srl -->
A static default that points at wan1's address follows the link instead. Pull the cable and it goes too, because its next hop can no longer be used ([Nokia SR Linux 25.10, Static routes](https://documentation.nokia.com/srlinux/25-10/books/config-basics/network-instances.html)). The trouble starts when the link stays up but the router at the other end has died. Nothing tells a plain static route about that. It would stay, and `border1` would keep pulling in tenant traffic it can't deliver.
<!-- /only -->
<!-- only: frr -->
A static default that points at wan1's address follows the link instead. Pull the cable and it goes too, because its next hop can no longer be used (read in the [FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_nhg.c), not tested). The trouble starts when the link stays up but the router at the other end has died. Nothing tells a plain static route about that. It would stay, and `border1` would keep pulling in tenant traffic it can't deliver.
<!-- /only -->

So the learned route wins in the case that is harder to see. It isn't instant, though. If wan1 dies silently, border1 finds out when its hold timer runs out, and until then it still attracts traffic. In this lab that should take about 9 seconds. Two BGP neighbors use the smaller of the hold times they propose ([RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2)), and wan1 runs FRR's datacenter profile, which proposes 9 ([FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.h)).

The guide to BGP in large data centers makes the same choice: a border router should pass on the default it learned from the WAN, rather than create one under complicated conditions ([RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4)). There is a limit to what that proves. In this lab wan1 sends the default no matter what, so receiving it means only that wan1 is alive, not that wan1 can reach the Internet. The last fold shows how to tie the two together.

<!-- only: srl -->
```show
title: A learned default follows the WAN session
text: Simulated. 0.0.0.0/0 learned from wan1, then the border1–wan1 link fails.
tables:
  "leaf1: tenant-a":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, local]
      - [0.0.0.0/0, "10.255.0.12 · VNI 50000"]
simulate:
  - caption: h1 sends to 198.51.100.1. leaf1 matches only the default and tunnels it to border1, which sends it on to wan1.
    send: [{path: [h1, leaf1, spine1, border1, wan1], label: "dst 198.51.100.1", color: "#e8590c"}]
  - caption: The border1–wan1 link fails. The eBGP session drops and the learned 0.0.0.0/0 leaves border1's tenant-a table.
    links: {border1:e1-3: down}
  - caption: With the route gone, border1 withdraws its Type 5 for 0.0.0.0/0. leaf1 stops sending external traffic toward a border leaf that has no way out; with a second border leaf, it would now use that one.
    send: [{path: [border1, spine2, leaf1], label: "WITHDRAW type 5 · 0/0", color: "#c92a2a"}]
    tables: {"leaf1: tenant-a": {del: [0.0.0.0/0]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A learned default follows the WAN session
text: Simulated. 0.0.0.0/0 learned from wan1, then the border1–wan1 link fails.
tables:
  "leaf1: show ip route vrf tenant-a":
    columns: [prefix, code, via]
    rows:
      - [192.168.10.0/24, "C>*", br10]
      - [0.0.0.0/0, "B>*", "10.255.0.12, br50000"]
simulate:
  - caption: h1 sends to destination 198.51.100.1. leaf1 matches only the default and tunnels it in L3 VNI 50000 to border1, which sends it out egress interface eth3 to wan1.
    send: [{path: [h1, leaf1, spine1, border1, wan1], label: "dst 198.51.100.1", color: "#e8590c"}]
  - caption: The border1–wan1 link fails. eth3 goes down, the eBGP session in tenant-a drops at once, and the learned 0.0.0.0/0 leaves border1's tenant-a table.
    links: {border1:eth3: down}
  - caption: With the route gone, border1 withdraws its Type 5 default. leaf1 falls back to its unreachable default, so external traffic stops at leaf1 instead of reaching a border leaf with no way out. With a border2, leaf1 would now use that one.
    send:
      - path: [border1, spine2, leaf1]
        label: "WITHDRAW type 5 · 0/0"
        color: "#c92a2a"
        pdu: {proto: EVPN Type 5 (IP prefix), RD: "10.255.0.12:3", Prefix: 0.0.0.0/0, Next hop: 10.255.0.12, Action: withdraw}
        tag: [Prefix, Action]
    tables: {"leaf1: show ip route vrf tenant-a": {set: [[0.0.0.0/0, "K>*", unreachable]]}}
```
<!-- /only -->

<!-- only: srl -->
**How the default lives with other routes.** The default doesn't replace anything in `leaf1`'s `tenant-a` table. The leaf picks a route by longest prefix match (LPM): the entry with the most matching bits wins. Traffic to the local subnet `192.168.10.0/24` or the partner prefix `203.0.113.0/24` matches its `/24`. Any other destination, such as `198.51.100.1`, falls through to `0.0.0.0/0`. It is then tunneled in L3 VNI `50000` to `border1`.
<!-- /only -->
<!-- only: frr -->
**How the default lives with other routes.** The default doesn't push the specific routes aside in `leaf1`'s `tenant-a` table. The leaf picks a route by longest prefix match (LPM): the entry with the most matching bits wins. Traffic to the local subnet `192.168.10.0/24` or the partner prefix `203.0.113.0/24` matches its `/24`. Any other destination, such as `198.51.100.1`, falls through to `0.0.0.0/0`. It is then tunneled in L3 VNI `50000` to `border1`.
<!-- /only -->

This order is not up for negotiation. A route's preference (some routers call it administrative distance) only breaks ties between routes of the same length. The requirements for Internet routers speak of the "sanctity of longest match": a default route learned from an interior protocol would never be preferred over a more specific route learned from an exterior one ([RFC 1812, Appendix E.1](https://www.rfc-editor.org/rfc/rfc1812.html#appendix-E.1)). That is what makes it safe to add a default to a table that already works.

<!-- only: srl -->
With two border leaves, both advertise `0.0.0.0/0`, each with its own Route Distinguisher (RD). Compute leaves can then share outbound traffic across both with Equal-Cost Multi-Path (ECMP). Each leaf still holds a single default prefix.
<!-- /only -->
<!-- only: frr -->
With two border leaves, both advertise `0.0.0.0/0`, each with its own Route Distinguisher (RD). Compute leaves can then share outbound traffic across both with Equal-Cost Multi-Path (ECMP).
<!-- /only -->

<!-- only: srl -->
```show
title: Longest prefix match with a default in the table
text: leaf1's tenant-a after Task 1, as leaf1 printed it in a run of this lab, and two pings from h1 looked up in it.
simplifies: The /32 host routes for .1 and .255 are left out. Which rows match was worked out with python3's ipaddress module.
scene:
  type: table
  from: "dc-border-leaf-default-route-injection after Task 1, leaf1 tenant-a route-table; python3 ipaddress"
tables:
  "leaf1: tenant-a":
    columns: [prefix, type, next hop]
    rows:
      - [0.0.0.0/0, bgp-evpn, "10.255.0.12 (border1), vxlan"]
      - [10.0.100.0/31, bgp-evpn, "10.255.0.12 (border1), vxlan"]
      - [192.168.10.0/24, local, irb0.10]
      - [203.0.113.0/24, bgp-evpn, "10.255.0.12 (border1), vxlan"]
  "lookups from h1":
    columns: [destination, rows that match, winner]
    rows: []
simulate:
  - caption: "After Task 1, leaf1's tenant-a holds 6 routes. Three come from border1 as EVPN Type 5, all with next hop border1's VTEP 10.255.0.12 over VXLAN, and one of them is the new default, 0.0.0.0/0."
    mark: {"leaf1: tenant-a": {0.0.0.0/0: info}}
  - caption: "h1 pings ext1 at 203.0.113.10. Two rows contain it: 0.0.0.0/0 and 203.0.113.0/24. The longer one, /24, wins. The ping gets 2 of 2 replies."
    tables: {"lookups from h1": {set: [[203.0.113.10, "0.0.0.0/0, 203.0.113.0/24", "/24, 2/2 replies"]]}}
    mark: {"leaf1: tenant-a": {203.0.113.0/24: ok, 0.0.0.0/0: muted}, "lookups from h1": {203.0.113.10: ok}}
  - caption: "h1 pings 198.51.100.1, which no one advertises. Only 0.0.0.0/0 contains it, so the default carries it to border1, and from there to wan1: 2 of 2 replies."
    tables: {"lookups from h1": {set: [[198.51.100.1, "0.0.0.0/0", "/0, 2/2 replies"]]}}
    mark: {"leaf1: tenant-a": {0.0.0.0/0: ok, 203.0.113.0/24: muted}, "lookups from h1": {198.51.100.1: ok}}
  - caption: "Every destination outside the fabric now costs leaf1 one row, the default, however many routes wan1 holds."
    mark: {"leaf1: tenant-a": {0.0.0.0/0: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Longest prefix match with a default in the table
text: Simulated. leaf1's tenant-a after this lab, and three packets from h1.
tables:
  "leaf1: tenant-a":
    columns: [prefix, via]
    rows:
      - [192.168.10.0/24, br10]
      - [203.0.113.0/24, "10.255.0.12 · VNI 50000"]
      - [0.0.0.0/0, "10.255.0.12 · VNI 50000"]
simulate:
  - caption: A reply from ext1 with destination 192.168.10.10 arrives at leaf1 in VNI 50000. It matches the /24 on br10 and goes out to h1; the default is never consulted.
    send: [{path: [border1, spine1, leaf1, h1], label: "dst 192.168.10.10", color: "#c2255c"}]
  - caption: Destination 203.0.113.10 matches its own /24, which points at border1.
    send: [{path: [h1, leaf1, spine1, border1, wan1, ext1], label: "dst 203.0.113.10", color: "#e8590c"}]
  - caption: Destination 198.51.100.1 matches nothing more specific, so the /0 carries it to border1. One table entry covers the whole Internet.
    send: [{path: [h1, leaf1, spine2, border1, wan1], label: "dst 198.51.100.1", color: "#e8590c"}]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: what a default route hides, and designs with two border leaves</summary>

A default route trades information for table space: the compute leaf no longer knows *which* external destinations exist, only where to send everything it does not know. That trade has consequences worth knowing before you rely on it.

**The encoding.** A Type 5 default is an ordinary Type 5 route with IP Prefix Length `0` and IP Prefix `0.0.0.0` (RFC 9136 §3.1). It carries the same route target, Router's MAC (RMAC) and L3 VNI as any other prefix in the tenant, so nothing on the receiving leaf treats it specially; longest-prefix match simply picks it last.

Here is that route's EVPN Network Layer Reachability Information (NLRI) as `border1` sends it:

```figure
type: header
title: border1's Type 5 route for the default, 0.0.0.0/0, in tenant-a
note: "Layout from RFC 9136 §3.1 (Length 34 for IPv4; the label field carries a VNI on VXLAN)."
fields:
  - {name: Route Type, short: Type, bits: 8, value: 5}
  - {name: Length, bits: 8, value: 34}
  - {name: Route Distinguisher, short: RD, bytes: 8}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: 0, about: "all zero: no ESI overlay index"}
  - {name: Ethernet Tag ID, bits: 32, value: 0}
  - {name: IP Prefix Length, short: Len, bits: 8, value: 0, highlight: true}
  - {name: IP Prefix, bits: 32, value: 0.0.0.0, highlight: true, about: "always 4 bytes, even for a /0"}
  - {name: GW IP Address, bits: 32, value: 0.0.0.0, about: "all zero: no gateway overlay index"}
  - {name: MPLS Label, bits: 24, value: 50000, about: "carries the L3 VNI on a VXLAN fabric"}
```

Unlike a plain BGP prefix, where a `/0` would take no prefix bytes at all (RFC 4271 §4.3), the Type 5 layout is fixed: every IPv4 Type 5 route is 34 bytes after the type and length, whatever its prefix length (RFC 9136 §3.1).

**What the leaf can no longer see.** Say the WAN loses one external prefix but keeps sending the default. The compute leaf keeps tunneling that traffic to the border leaf, which then drops it. It may return an Internet Control Message Protocol (ICMP) Destination Unreachable. Only the loss of the default itself moves traffic. A middle ground is to import a few important external prefixes (partners, cloud on-ramps) as specifics, and cover the rest with the default. This lab does exactly that with `203.0.113.0/24`.

**A default and a summary can make a loop.** Suppose border1 one day advertises a summary for the whole tenant to wan1, say 192.168.0.0/16, while only 192.168.10.0/24 really exists. wan1 sends it a packet for 192.168.77.5. The only route border1 has for that address is the default, and it points straight back at wan1. The packet bounces between the two until its Time to Live (TTL) runs out.

The rule against it dates from the same addressing standard: a router that advertises a summary must discard packets that match the summary but none of the more specific routes behind it ([RFC 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1)). In this lab border1 advertises exactly the /24 it holds, so the problem can't arise.

<!-- only: srl -->
**Two border leaves.** Each border learns its own default from its own WAN router and re-originates it with its own Route Distinguisher (RD). So compute leaves see two Type 5 defaults with different next hops. They can spread flows across them if multipath is enabled in the tenant's Virtual Routing and Forwarding (VRF) instance. On SR Linux it isn't by default: the instance's EVPN settings allow one path until you raise the number ([SR Linux 25.10.1 EVPN data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp-evpn.yang)). Four things to watch:
<!-- /only -->
<!-- only: frr -->
**Two border leaves.** Each border learns its own default from its own WAN router and re-originates it with its own RD. So compute leaves see two Type 5 defaults with different next hops. They can spread flows across them if multipath is enabled in the VRF. Four things to watch:
<!-- /only -->
- *Asymmetric return paths.* A flow can leave through `border1` and come back through `border2`. A stateful firewall that sees only one direction of a flow may drop it, so such designs either share firewall state or steer both directions through the same border.
- *A border that loses its WAN session.* Its own default disappears, so it may import the other border's Type 5 default and forward through the fabric to it. That is correct as long as each border learns its default from the WAN and never re-advertises a default it learned from the fabric.
- *A static default instead of a learned one.* It goes away only when its own link goes down. A border whose WAN router has died behind a live link keeps attracting traffic it cannot deliver. Making the default conditional on a WAN route avoids that.
- *One WAN link per border.* If each border leaf reaches only one WAN router, a single failed link can leave it attracting traffic with nowhere to send it. RFC 7938 therefore asks that every border router that advertises a default connects to all the WAN routers ([RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4)).

</details>

<!-- only: srl -->
### Reading the `show` output in this lab
<!-- /only -->
<!-- only: frr -->
### Reading the output in this lab
<!-- /only -->

<!-- only: srl -->
In `show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0` on `leaf1`:
<!-- /only -->
<!-- only: frr -->
`show ip route vrf tenant-a 0.0.0.0/0` on `leaf1` lists both defaults. Look for:
<!-- /only -->

<!-- only: srl -->
| Column | Expected value | Meaning |
<!-- /only -->
<!-- only: frr -->
| Field | Expected | Meaning |
<!-- /only -->
|---|---|---|
<!-- only: srl -->
| `Prefix` | `0.0.0.0/0` | Default route covering all unknown external destinations |
| `Route Type` | `bgp-evpn` | Learned from `border1` via EVPN Route Type 5 |
| `Active` | `True` | Programmed in `tenant-a`'s FIB on `leaf1` |
| `Next-hop (Type)` | `10.255.0.12/32 (indirect/vxlan)` | Encapsulated over L3 VNI `50000` toward `border1` |
<!-- /only -->
<!-- only: frr -->
| `Known via "bgp", distance 200, ... best` | the first entry | Learned from `border1`'s Type 5 route, and selected |
| `* 10.255.0.12, via br50000 onlink` | next hop of the BGP entry | `border1`'s VXLAN Tunnel Endpoint (VTEP), reached through the L3 VNI |
| `Known via "kernel", distance 255` with no `best` | the second entry | The unreachable last resort, still present but not selected |
<!-- /only -->

## Part 1 — Why compute leaves prefer a default route

<!-- only: srl -->
One learned `0.0.0.0/0` route gives every compute leaf a way out to every external destination, for the cost of a single FIB entry:
<!-- /only -->
<!-- only: frr -->
One learned `0.0.0.0/0` route gives every compute leaf a way out to every external destination, for the cost of a single forwarding entry:
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  W1["wan1 (FRR)<br/>default-originate"] -->|"eBGP 0.0.0.0/0"| B1["border1<br/>import-wan accepts 0.0.0.0/0"]
  B1 -->|"EVPN Type 5: 0.0.0.0/0<br/>(L3 VNI 50000)"| L1["leaf1<br/>ip-vrf tenant-a"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  W1["wan1<br/>default-originate"] -->|"eBGP 0.0.0.0/0"| B1["border1<br/>import-wan accepts 0.0.0.0/0"]
  B1 -->|"EVPN Type 5: 0.0.0.0/0<br/>(L3 VNI 50000)"| L1["leaf1<br/>VRF tenant-a"]
```
<!-- /only -->

<!-- only: srl -->
**Predict.** If you configure `neighbor 10.0.100.0 default-originate` on `wan1` *without* updating `border1`'s `import-wan` policy, will `border1` install `0.0.0.0/0`? Why or why not?
<!-- /only -->
<!-- only: frr -->
Start with what `leaf1` has today. Its only default is the unreachable one:
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `wan1` (FRR), originate a default route (`0.0.0.0/0`) toward `border1` (`10.0.100.0`). On `border1` (SR Linux), add `0.0.0.0/0` to `prefix-set wan-prefixes` so `import-wan` accepts it and re-originates it into EVPN Route Type 5.
<!-- /only -->
<!-- only: frr -->
```on:leaf1
show ip route vrf tenant-a 0.0.0.0/0
```

```text
Routing entry for 0.0.0.0/0
  Known via "kernel", distance 255, metric 8192, vrf tenant-a, best
  Last update 00:01:46 ago
  * unreachable (ICMP unreachable), weight 1
```

So `ping -c2 -W1 198.51.100.1` on `h1` fails with 100% packet loss.

**Predict.** If you configure `neighbor 10.0.100.0 default-originate` on `wan1` *without* adding `0.0.0.0/0` to `border1`'s `wan-prefixes` list, will `border1` install `0.0.0.0/0`? And once `leaf1` holds both the new BGP default and its unreachable one, how does the Linux kernel decide which to use?

**Task 1.** On `wan1`, originate a default route (`0.0.0.0/0`) toward `border1` (`10.0.100.0`). On `border1`, add `0.0.0.0/0` to prefix list `wan-prefixes` (sequence `20`) so `import-wan` accepts it.
<!-- /only -->

```on:wan1
configure terminal
router bgp 65200
 address-family ipv4 unicast
  neighbor 10.0.100.0 default-originate
 exit-address-family
end
```

```vendors
eos:
  cmd: |
    router bgp 65200
     neighbor 10.0.100.0 default-originate
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
sros:
  cmd: |
    # MD-CLI, per BGP group
    configure router "Base" bgp group "eBGP" send-default ipv4 true
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1223-bgp-def-route-orig-md-cli.html
```

<!-- only: srl -->
Before you change `border1`, look at what it did with `wan1`'s offer. Run this after the `wan1` step and before the `border1` step. It lists every route `wan1` sent, used or not:
<!-- /only -->
<!-- only: frr -->
```on:border1
configure terminal
ip prefix-list wan-prefixes seq 20 permit 0.0.0.0/0
end
```
<!-- /only -->

<!-- only: srl -->
```on:border1
show network-instance tenant-a protocols bgp neighbor 10.0.100.1 received-routes ipv4
```
<!-- /only -->
<!-- only: frr -->
You do not need to reset the session. FRR notices that a prefix list used by `import-wan` changed. After its route-map delay timer (`5` seconds by default, from the [FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.h)), it asks `wan1` to resend its routes with a BGP route refresh. Then it runs them through `import-wan` again. Allow a few seconds before you look.
<!-- /only -->

<!-- only: srl -->
```text
|  Status             Network                     Path-id                Next Hop               MED                                LocPref                              AsPath             Origin     |
+=====================================================================================================================================================================================================+
|            0.0.0.0/0                   0                           10.0.100.1                  -                                                                 [65200]                    i       |
|            192.168.10.0/24             0                           10.0.100.1                  -                                                                 [65200, 65102]             i       |
|   u*>      203.0.113.0/24              0                           10.0.100.1                  -                                                                 [65200]                    i       |
3 received BGP routes : 1 used 1 valid
```
<!-- /only -->
<!-- only: frr -->
`border1` now has the eBGP default in its `tenant-a` table, in front of its own unreachable default:
<!-- /only -->

<!-- only: srl -->
Three routes arrived and one is used:
<!-- /only -->
<!-- only: frr -->
```on:border1
show ip route vrf tenant-a
```
<!-- /only -->

<!-- only: srl -->
- **`0.0.0.0/0`** arrived with AS path `[65200]` and no status flags: `import-wan` rejected it. Its only statement matches `prefix-set wan-prefixes`, which lists `203.0.113.0/24` only. Its `default-action` is `reject`.
  `wan1` sent it although its own routing table has no default route. The current FRR manual says `default-originate` advertises the default "irrespective of whether a default route exists in the BGP table". On `wan1`, `show bgp ipv4 unicast neighbors 10.0.100.0 advertised-routes` prints `Originating default network 0.0.0.0/0`.
- **`192.168.10.0/24`** is the tenant's own subnet coming back from `wan1`. Its AS path already holds `65102`, `border1`'s own AS. So eBGP loop prevention throws it away (RFC 4271 §9.1.2).
- **`203.0.113.0/24`** is the partner prefix from the last lab: `u*>`, used, valid, best.
<!-- /only -->
<!-- only: frr -->
```text
IPv4 unicast VRF tenant-a:
B>* 0.0.0.0/0 [20/0] via 10.0.100.1, eth3, weight 1, 00:00:14
K * 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:01:32
C>* 10.0.100.0/31 is directly connected, eth3, weight 1, 00:01:32
L>* 10.0.100.0/32 is directly connected, eth3, weight 1, 00:01:32
B>* 192.168.10.0/24 [200/0] via 10.255.0.11, br50000 onlink, weight 1, 00:01:31
                            via 10.255.0.11, br50000 onlink, weight 1, 00:01:31
B>* 192.168.10.10/32 [200/0] via 10.255.0.11, br50000 onlink, weight 1, 00:01:06
                             via 10.255.0.11, br50000 onlink, weight 1, 00:01:06
B>* 203.0.113.0/24 [20/0] via 10.0.100.1, eth3, weight 1, 00:00:49
```
<!-- /only -->

<!-- only: srl -->
The neighbor summary (`show network-instance tenant-a protocols bgp neighbor`) says the same in numbers: `[Rx/Active/Tx]` reads `[3/1/1]`. Now let the default in:
<!-- /only -->
<!-- only: frr -->
`leaf1` receives it as a Type 5 route, once from each spine:
<!-- /only -->

<!-- only: srl -->
```on:border1
enter candidate
set / routing-policy prefix-set wan-prefixes prefix 0.0.0.0/0 mask-length-range exact
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:leaf1
show bgp l2vpn evpn route type prefix
```
<!-- /only -->

<!-- only: srl -->
Run the neighbor summary again. It now reads `[3/2/1]`: the default became active without a session reset. `border1` simply ran the route it already held through the new policy. Holding on to a rejected route costs a little memory, and this is what it buys: nobody has to ask wan1 to send it again.
<!-- /only -->
<!-- only: frr -->
```text
Route Distinguisher: 10.255.0.12:3
 *>  [5]:[0]:[0]:[0.0.0.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0c
 *=  [5]:[0]:[0]:[0.0.0.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0c
 *>  [5]:[0]:[24]:[203.0.113.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0c
 *=  [5]:[0]:[24]:[203.0.113.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0c
```
<!-- /only -->

<!-- only: srl -->
Check that `0.0.0.0/0` is in `leaf1`'s `tenant-a` route table as a `bgp-evpn` route (the columns are explained under "Reading the `show` output in this lab"):
<!-- /only -->
<!-- only: frr -->
(`leaf1`'s own `192.168.10.0/24` is left out.) Two copies of each, one reflected by each spine. Now its tenant table, first as FRR sees it, then as the kernel holds it:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0
```
<!-- /only -->
<!-- only: frr -->
```on:leaf1
show ip route vrf tenant-a
```
<!-- /only -->

<!-- only: srl -->
Then look at the EVPN route that carried it:
<!-- /only -->
<!-- only: frr -->
```vendors
eos:
  cmd: show ip route vrf tenant-a 0.0.0.0/0
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
junos:
  cmd: show route table tenant-a.inet.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/evpn/topics/example/evpn-vxlan-irb-within-data-center.html
ios-xe:
  cmd: show ip route vrf tenant-a
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/26-x/configuration_guide/vxlan/26x-bgp-evpn-vxlan-9300-cg/configuring_evpn_vxlan_integrated_routing_and_bridging.html
```
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show network-instance default protocols bgp routes evpn route-type 5 prefix 0.0.0.0/0 detail
```
<!-- /only -->
<!-- only: frr -->
```text
IPv4 unicast VRF tenant-a:
B>* 0.0.0.0/0 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:15
                      via 10.255.0.12, br50000 onlink, weight 1, 00:00:15
K * 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:02:01
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:02:01
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:02:01
B>* 203.0.113.0/24 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:50
                           via 10.255.0.12, br50000 onlink, weight 1, 00:00:50
```
<!-- /only -->

<!-- only: srl -->
```text
Route Distinguisher: 10.255.0.12:500
ip-prefix-len      : 0
ip-prefix          : 0.0.0.0/0
neighbor           : 10.255.0.1
  Path 1: <Best,Valid,Used,>
    Label             : 50000
    BGP next-hop      : 10.255.0.12
    AS Path           :  i [65200]
    Communities       : [target:65500:50000, mac-nh:1a:c5:00:ff:00:00, bgp-tunnel-encap:VXLAN]
    RR Attributes     : Originator-ID 10.255.0.12, Cluster-List is [10.255.0.1]
...
neighbor           : 10.255.0.2
  Path 1: <Valid,>
    Tie Break Reason  : peer-ip
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf1
ip route show vrf tenant-a
```
<!-- /only -->

<!-- only: srl -->
(Output shortened.) Each line is part of the RFC 9136 Type 5 route:
<!-- /only -->
<!-- only: frr -->
```text
default nhid 43 via 10.255.0.12 dev br50000 proto bgp metric 20 onlink
unreachable default metric 4278198272
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
203.0.113.0/24 nhid 43 via 10.255.0.12 dev br50000 proto bgp metric 20 onlink
```
<!-- /only -->

<!-- only: srl -->
- **`ip-prefix-len 0`, `ip-prefix 0.0.0.0/0`**: the default is an ordinary Type 5 route with prefix length 0.
- **`Label 50000`**: for VXLAN this field carries the VNI, here the L3 VNI of `tenant-a`.
- **`BGP next-hop 10.255.0.12`**: `border1`'s VXLAN Tunnel Endpoint (VTEP) loopback, the outer destination address of every packet that uses this route.
- **`target:65500:50000`** is the tenant's Route Target, which is why `leaf1` imports it into `tenant-a`; **`mac-nh:1a:c5:00:ff:00:00`** is `border1`'s Router's Media Access Control (MAC) address, the inner destination MAC; **`bgp-tunnel-encap:VXLAN`** says which encapsulation to use. The Router's MAC is per deploy: yours will differ.
- **Two copies**, one reflected by each spine (`Cluster-List` names the reflector). They are identical, so `leaf1` picks one by the lowest peer address (`Tie Break Reason: peer-ip`).
<!-- /only -->
<!-- only: frr -->
### A default route on top of the unreachable default
<!-- /only -->

<!-- only: srl -->
Finally, test reachability from `h1`:
<!-- /only -->
<!-- only: frr -->
`leaf1`'s `tenant-a` table already had a default: the kernel `unreachable` route you added in the Integrated Routing and Bridging (IRB) series, so that misses never leak into the main table. The new BGP default does not replace it. Both stay, and the better one wins:
<!-- /only -->

<!-- only: srl -->
```bash on:h1
ping -c 4 -W 1 198.51.100.1
```
<!-- /only -->
<!-- only: frr -->
| Route | FRR's view | Kernel table `1001` |
|---|---|---|
| BGP default from `border1` | `B>* 0.0.0.0/0 [200/0]`: administrative distance `200` (iBGP), selected | `default nhid 43 via 10.255.0.12 dev br50000 proto bgp metric 20` |
| Unreachable last resort | `K * 0.0.0.0/0 [255/8192]`: distance `255`, no longer selected (no `>`) | `unreachable default metric 4278198272` |
<!-- /only -->

<!-- only: srl -->
```text
4 packets transmitted, 4 received, 0% packet loss, time 3065ms
```
<!-- /only -->
<!-- only: frr -->
FRR selects by administrative distance (`200` beats `255`). The kernel picks the lower metric (`20` beats `4278198272`). If `border1` withdraws the BGP default, the unreachable route takes over again, and tenant traffic still never escapes the VRF. On `border1` the same thing happens with an eBGP default (`B>* 0.0.0.0/0 [20/0] via 10.0.100.1, eth3`).
<!-- /only -->

<!-- only: srl -->
Step through the whole chain, from `wan1`'s first offer to `h1`'s ping:
<!-- /only -->
<!-- only: frr -->
Distance and metric decide here only because both routes have the same length, zero bits. Neither could put a default ahead of the partner's /24.
<!-- /only -->

<!-- only: srl -->
```show
title: "One default route, from wan1 to the tenant tables"
text: Simulated, Task 1. Values from this lab's outputs; the Router's MAC and the spine a packet takes differ per run.
tables:
  "border1: tenant-a 0.0.0.0/0":
    columns: [state, route]
    rows:
      - [received, "not used (import-wan)"]
  "leaf1: tenant-a 0.0.0.0/0":
    columns: [state, route]
    rows: []
simulate:
  - caption: "default-originate makes wan1 send 0.0.0.0/0 although its own routing table has no default. border1's import-wan matches only prefix-set wan-prefixes, 203.0.113.0/24, so the default-action reject drops it."
    send:
      - {from: wan1, to: border1, label: "UPDATE 0.0.0.0/0", color: "#1c7ed6", drop: "import-wan reject", pdu: {proto: BGP UPDATE, NLRI: 0.0.0.0/0, AS_PATH: "65200", NEXT_HOP: 10.0.100.1}, tag: [NLRI]}
  - caption: "0.0.0.0/0 joins wan-prefixes. border1 runs the route it already received through import-wan again, without a session reset, and installs it in tenant-a with next hop 10.0.100.1."
    tables: {"border1: tenant-a 0.0.0.0/0": {set: [[received, "active · bgp via 10.0.100.1"]]}}
    ports: {border1:e1-3: {text: "[3/2/1]", tone: ok}}
  - caption: "border1 re-originates the default into EVPN as a Type 5 route: VNI 50000, next hop its VTEP 10.255.0.12, the tenant's Route Target and its Router's MAC. Both spines reflect it to leaf1."
    send:
      - {path: [border1, spine1, leaf1], label: "Type 5 0.0.0.0/0", color: "#2b8a3e", pdu: {proto: BGP UPDATE EVPN, Route: "Type 5 0.0.0.0/0", RD: "10.255.0.12:500", Label (VNI): "50000", Next hop: 10.255.0.12, RT: "65500:50000", Router MAC: "1a:c5:00:ff:00:00"}, tag: [Route, Label (VNI)]}
      - {path: [border1, spine2, leaf1], label: "Type 5 0.0.0.0/0", color: "#2b8a3e"}
  - caption: "leaf1 imports it into tenant-a as a bgp-evpn route to 10.255.0.12 (indirect/vxlan). It is the only route for destinations with no longer match."
    tables: {"leaf1: tenant-a 0.0.0.0/0": {set: [[active, "bgp-evpn via 10.255.0.12 · vxlan"]]}}
  - caption: "h1 pings 198.51.100.1. leaf1 matches the default and sends the packet in VNI 50000 to border1, which routes it in tenant-a out of ethernet-1/3 to wan1."
    send:
      - {path: [h1, leaf1, spine1, border1, wan1], label: "echo · dst 198.51.100.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 198.51.100.1}, tag: [Destination IP]}
```
<!-- /only -->
<!-- only: frr -->
The safety net is worth keeping even though it carries no traffic. If the BGP default goes away, h1 gets a clear "unreachable" answer from leaf1 right away. The Linux kernel's VRF documentation shows the same route as the VRF's default, with a high metric so that a routing suite can override it ([kernel VRF documentation](https://docs.kernel.org/networking/vrf.html)). By this lesson's own reasoning, without it a lookup that misses would move on to the main table, and tenant packets could leave through the management port.
<!-- /only -->

<!-- only: srl -->
```show
title: wan1's UPDATE with the default on the border1–wan1 link
text: Live. Turn on default-originate on wan1 (or clear the session) while the card is active.
live:
  link: border1:e1-3
  filter: BGP
  match: UPDATE
```
<!-- /only -->
<!-- only: frr -->
```show
title: Two defaults in one table, the better one wins
text: Simulated. leaf1's tenant-a table before and after border1's Type 5 default arrives.
tables:
  "leaf1: kernel table 1001":
    columns: [route, metric, state]
    rows:
      - [unreachable default, "4278198272", used]
simulate:
  - caption: Before Task 1, the only default in table 1001 is the unreachable last resort. A packet for 198.51.100.1 dies at leaf1.
    send: [{from: h1, to: leaf1, label: "dst 198.51.100.1", color: "#e8590c", drop: "unreachable default"}]
  - caption: border1's Type 5 default arrives over the spines. FRR selects it (distance 200 beats 255) and installs it with metric 20.
    send:
      - path: [border1, spine1, leaf1]
        label: "type 5 · 0.0.0.0/0"
        color: "#2b8a3e"
        pdu: {proto: EVPN Type 5 (IP prefix), RD: "10.255.0.12:3", Prefix: 0.0.0.0/0, Route target: "65500:50000", L3 VNI: 50000, Next hop: 10.255.0.12, AS path: "65200"}
        tag: [Prefix, Next hop]
    tables: {"leaf1: kernel table 1001": {set: [[default via 10.255.0.12, "20", used], [unreachable default, "4278198272", standby]]}}
  - caption: The kernel takes the lower metric. The unreachable route stays in the table as the safety net if the BGP default is ever withdrawn.
    send: [{path: [h1, leaf1, spine2, border1, wan1], label: "dst 198.51.100.1", color: "#e8590c"}]
```

Test it from `h1`:

```bash on:h1
ping -c 4 -W 1 198.51.100.1
traceroute -n -q1 -w1 198.51.100.1
```

```text
traceroute to 198.51.100.1 (198.51.100.1), 30 hops max, 60 byte packets
 1  192.168.10.1  0.044 ms
 2  10.0.100.0  0.063 ms
 3  198.51.100.1  0.029 ms
```

Three hops this time: `198.51.100.1` is an address on `wan1` itself.

Step through the whole chain, from `wan1`'s first offer to `h1`'s ping, with the values from the outputs above:

```show
title: "One default route, from wan1 to the tenant tables"
text: Simulated, Task 1. Values from this lab's outputs; ages and the spine a packet takes differ per run.
tables:
  "border1: tenant-a 0.0.0.0/0":
    columns: [source, route]
    rows:
      - [kernel, "unreachable [255/8192]"]
  "leaf1: tenant-a 0.0.0.0/0":
    columns: [source, route]
    rows:
      - [kernel, "unreachable [255/8192]"]
simulate:
  - caption: "default-originate makes wan1 send 0.0.0.0/0 to border1 although wan1 has no default route itself. border1's import-wan route map only permits what prefix list wan-prefixes lists, 203.0.113.0/24 so far, so the default is dropped."
    send:
      - {from: wan1, to: border1, label: "UPDATE 0.0.0.0/0", color: "#1c7ed6", drop: "import-wan", pdu: {proto: BGP UPDATE, NLRI: 0.0.0.0/0, AS_PATH: "65200", NEXT_HOP: 10.0.100.1}, tag: [NLRI]}
  - caption: "seq 20 adds 0.0.0.0/0 to wan-prefixes. After its route-map delay, border1 asks wan1 for its routes again (route refresh) and runs them through import-wan: now the default is accepted, an eBGP route at distance 20."
    send:
      - {from: border1, to: wan1, label: ROUTE-REFRESH, color: "#1c7ed6", pdu: {proto: BGP ROUTE-REFRESH, AFI/SAFI: IPv4 unicast}}
      - {from: wan1, to: border1, label: "UPDATE 0.0.0.0/0", color: "#2b8a3e", at: 0.9, pdu: {proto: BGP UPDATE, NLRI: 0.0.0.0/0, AS_PATH: "65200", NEXT_HOP: 10.0.100.1}, tag: [NLRI]}
    tables: {"border1: tenant-a 0.0.0.0/0": {set: [[bgp, "B>* [20/0] via 10.0.100.1 eth3"]]}}
  - caption: "border1 re-originates it into EVPN as a Type 5 route with the tenant's Route Target, its Router's MAC and itself (10.255.0.12) as next hop. Both spines reflect it to leaf1."
    send:
      - {path: [border1, spine1, leaf1], label: "Type 5 0.0.0.0/0", color: "#2b8a3e", pdu: {proto: BGP UPDATE EVPN, Route: "[5]:[0]:[0]:[0.0.0.0]", Next hop: 10.255.0.12, RT: "65500:50000", Router MAC: "02:00:0a:ff:00:0c"}, tag: [Route, Router MAC]}
      - {path: [border1, spine2, leaf1], label: "Type 5 0.0.0.0/0", color: "#2b8a3e"}
  - caption: "leaf1 installs the default in tenant-a through L3 VNI 50000 (via 10.255.0.12, br50000 onlink). Its metric is far lower than the unreachable catch-all's, so the catch-all stays only as a backup."
    tables: {"leaf1: tenant-a 0.0.0.0/0": {set: [[bgp, "B>* [200/0] via 10.255.0.12 br50000"]]}}
  - caption: "h1 pings 198.51.100.1. leaf1 matches the default, routes it in VXLAN VNI 50000 to border1, which decapsulates it into tenant-a and forwards it to wan1."
    send:
      - {path: [h1, leaf1, spine1, border1, wan1], label: "echo · dst 198.51.100.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 198.51.100.1}, tag: [Destination IP]}
```

```show
title: wan1's UPDATE with the default on the border1–wan1 link
text: Live. Turn on default-originate on wan1 (or clear the session) while the card is active.
live:
  link: border1:eth3
  filter: BGP
  match: UPDATE
```
<!-- /only -->

### What happened

<!-- only: srl -->
`import-wan` rejects whatever `wan-prefixes` doesn't list. So `wan1`'s `0.0.0.0/0` sat unused in `border1`'s received routes until you added it to `wan-prefixes`. Once it was accepted into `tenant-a`, `border1` advertised it at once as an EVPN Route Type 5 in L3 VNI `50000`. `leaf1` now reaches every external destination, `198.51.100.1` included, through a single FIB entry.
<!-- /only -->
<!-- only: frr -->
`wan1` advertised `0.0.0.0/0`, but `border1`'s `import-wan` route-map dropped it until `wan-prefixes` permitted it. Once it was accepted into `tenant-a`, `advertise ipv4 unicast` re-originated it as a Type 5 route in L3 VNI `50000`. `leaf1` installed it with distance `200`, in front of the unreachable default (`255`), which stays as the safety net. `h1` now reaches `198.51.100.1` for the cost of one more route on `leaf1`.
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: FRR default-originate without a local default route</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: conditional defaults and defaults that start in EVPN</summary>
<!-- /only -->

<!-- only: srl -->
In FRR, `neighbor 10.0.100.0 default-originate` advertises `0.0.0.0/0` unconditionally, even when `wan1`'s own RIB has no `0.0.0.0/0` entry. In this lab, `show ip route 0.0.0.0/0` on `wan1` finds nothing. Add a route map with `match` clauses, and FRR originates the default only while the match succeeds (FRR BGP manual, `neighbor PEER default-originate`). FRR runs that check again every 5 seconds by default ([FRR 10.4 user guide, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html)). With two WAN routers such a `route-map` condition is worth having, so `wan1` originates `0.0.0.0/0` only while its own upstream provider session is healthy.
<!-- /only -->
<!-- only: frr -->
`neighbor 10.0.100.0 default-originate` sends `0.0.0.0/0` unconditionally, even when `wan1` has no default of its own. `default-originate route-map NAME` sends it only while the route-map matches a route in `wan1`'s table. One example is the default learned from its own upstream provider: a `wan1` that has lost its upstream then stops attracting traffic. FRR runs that check again every 5 seconds by default ([FRR 10.4 user guide, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html)).
<!-- /only -->

<!-- only: srl -->
SR Linux can do wan1's job too. Its BGP settings include a switch that sends a made-up default to a neighbor, and it is off unless you turn it on ([SR Linux 25.10.1 BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)).
<!-- /only -->
<!-- only: frr -->
On the fabric side, FRR can also originate a Type 5 default by itself, with `default-originate ipv4` under the VRF instance's `address-family l2vpn evpn`. That default is static by nature, with the blackhole risk the Security lens describes.

It is worse than the static route above, in fact. It has no next hop to lose, so it stays even when the WAN link itself goes down. FRR sends it for as long as the command is there and the tenant's L3 VNI is up (read in the [FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn_vty.c), not tested). So learning it from the WAN, as here, is usually better.
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "wan1 sends 0.0.0.0/0 but border1's wan-prefixes still lists only 203.0.113.0/24. What does border1 do?"
choices:
  - text: "Rejects the default, because import-wan doesn't match it and eBGP is default-deny"
    correct: true
    why: "A prefix-set match with `exact` covers only 203.0.113.0/24, and import-wan's default action rejects everything else."
  - text: "Accepts it, because 0.0.0.0/0 covers 203.0.113.0/24"
    why: "Prefix-set matching asks whether the route equals an entry (with its mask range), not whether it covers one."
  - text: "Accepts it but doesn't re-originate it"
    why: "It never enters tenant-a, so there's nothing to re-originate."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "wan1 sends 0.0.0.0/0, but border1 doesn't install it. Why?"
choices:
  - text: "import-wan's prefix list matches only 203.0.113.0/24, so the route-map's implicit deny drops the default"
    correct: true
    why: "Task 1 adds 0.0.0.0/0 to wan-prefixes at sequence 20 for exactly this reason."
  - text: "wan1 has no default route of its own, so the update is empty"
    why: "default-originate sends 0.0.0.0/0 even when wan1's own table has no default."
  - text: "border1 already has a default, the unreachable one, so BGP's is ignored"
    why: "Both can sit in the table; BGP's wins on distance. The drop happens earlier, in the inbound route-map."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why is learning 0.0.0.0/0 from wan1 safer than a static default on border1?"
choices:
  - text: "If the WAN session fails, the learned default disappears and border1 withdraws it from EVPN"
    correct: true
    why: "Leaves then stop sending to a border leaf that has no exit; if the link is still up, a static default would keep attracting traffic into a blackhole."
  - text: "Static routes can't be carried in EVPN"
    why: "They can be redistributed into Type 5; the problem is that they don't notice when the WAN router dies while the link stays up."
  - text: "A learned default uses less FIB space"
    why: "Either way it's one entry; the difference is failure behavior."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After border1's Type 5 default arrives, what happens to leaf1's unreachable default in tenant-a?"
choices:
  - text: "It stays in the table but is no longer selected, ready to take over if the BGP default is withdrawn"
    correct: true
    why: "Distance 200 beats 255 in FRR, and metric 20 beats 4278198272 in the kernel; the safety net remains."
  - text: "FRR deletes it because two defaults can't coexist"
    why: "Routes from different sources coexist; only the best one is selected."
  - text: "It still wins, because kernel routes are always preferred"
    why: "The kernel route has distance 255, the worst; it's there only as a last resort."
```

```quiz
question: "Why is learning the default from wan1 safer than a static default on border1 redistributed into EVPN?"
choices:
  - text: "If the border1–wan1 session fails, the learned default and its Type 5 route disappear, so leaves stop sending traffic to a border with no way out"
    correct: true
    why: "A static default stays up when wan1 dies behind a live link, and blackholes tenant traffic at border1."
  - text: "A static default can't be carried in a Type 5 route"
    why: "It can; FRR can even originate one with default-originate ipv4. The problem is that it doesn't track the WAN."
  - text: "The learned default has a shorter prefix length"
    why: "Both are 0.0.0.0/0; the difference is what keeps them alive."
```
<!-- /only -->

## Summary

- A compute leaf doesn't need the full Internet table, because every external packet leaves through the same border leaf anyway.
- One default route says that anything the leaf doesn't know goes to the border. It saves table space and hides the Internet's constant changes.
- You made wan1 send a default, and nothing changed until border1's import policy allowed it by name.
- border1 then carried it into the fabric as an ordinary Type 5 route with prefix length zero, and the server reached the simulated Internet address.
- The default replaces nothing. The entry with the most matching bits wins, so the tenant's subnet and the partner prefix keep their own routes.
- A learned default disappears with the WAN session. A plain static one stays when the outside router dies behind a live link, and it keeps attracting traffic that can't be delivered.
<!-- only: srl -->
- The change took effect without a session reset, because border1 had kept the rejected route and ran it through the new policy.
<!-- /only -->
<!-- only: frr -->
- The kernel's unreachable default stays behind the learned one as a safety net, because its distance and metric are worse.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Default route | The route with prefix length zero that catches every destination no other route matches | Protecting compute-leaf forwarding tables with 0.0.0.0/0 |
| Default-route injection | Learning a default at the border and re-originating it into the fabric as one Type 5 route | Protecting compute-leaf forwarding tables with 0.0.0.0/0 |
| Longest prefix match (LPM) | The rule that the entry with the most matching bits wins | Protecting compute-leaf forwarding tables with 0.0.0.0/0 |
| Forwarding Information Base (FIB) | The hardware table a leaf forwards by; its size depends on the model and forwarding profile | Protecting compute-leaf forwarding tables with 0.0.0.0/0 |
| Import policy | The filter on border1 that must list the default before it is accepted | Protecting compute-leaf forwarding tables with 0.0.0.0/0 |
| Static default | A default you write by hand; it follows the link but doesn't notice that the router behind it has died | Protecting compute-leaf forwarding tables with 0.0.0.0/0 |
| Hold timer | The time without messages after which a BGP neighbor counts as dead; the smaller of the two proposed values applies | Protecting compute-leaf forwarding tables with 0.0.0.0/0 |
<!-- only: frr -->
| Unreachable default | The last-resort kernel route in the tenant's table that keeps misses from leaking into the main table | A default route on top of the unreachable default |
| Administrative distance | The number FRR compares to choose between routes of the same length; the lower one wins | A default route on top of the unreachable default |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-border-leaf-default-route-injection
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-border-leaf-default-route-injection-frr
```
<!-- /only -->

## Security lens

- If a border leaf originates a static `0.0.0.0/0` into EVPN, not tied to its live session with `wan1`, a WAN router that dies while its link stays up turns `border1` into a silent blackhole. Every outbound flow in `tenant-a` dies there.
<!-- only: srl -->
- Notice it: on `border1`, `show network-instance tenant-a protocols bgp neighbor` shows `10.0.100.1` down. Yet on `leaf1`, `show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0` still points to `10.255.0.12`.
<!-- /only -->
<!-- only: frr -->
- Notice it: on `border1`, `show bgp vrf tenant-a summary` shows `10.0.100.1` down. Yet on `leaf1`, `show ip route vrf tenant-a 0.0.0.0/0` still points to `10.255.0.12`.
<!-- /only -->
- Stop it: learn `0.0.0.0/0` from `wan1` (as in this lab), or make origination depend on a live upstream route. Then `border1` withdraws the default as soon as its session with `wan1` ends.
- A default also opens the way out. Before this lab, leaf1 dropped traffic for addresses it didn't know. Now a mistyped address, or a private one that exists nowhere in the fabric, leaves the data center through border1. If that matters, filter outbound packets at the border as well. A route filter such as import-wan decides where traffic can go, not what may be sent.

## Further consideration

<!-- only: srl -->
1. Suppose you add a *second* border leaf (`border2`), both advertising `0.0.0.0/0` into EVPN Route Type 5. How does `leaf1` share outbound traffic across them, and what happens if `border1`'s link to `wan1` fails?
<!-- /only -->
<!-- only: frr -->
1. Suppose you add a *second* border leaf (`border2`), both advertising `0.0.0.0/0` into EVPN Route Type 5. How does `leaf1` share outbound traffic across them (hint: `maximum-paths` in the VRF instance), and what happens if `border1`'s link to `wan1` fails?
<!-- /only -->
2. A conditional default on `wan1` tracks its upstream provider. What should that condition match, and what would the fabric see if the upstream session flapped every few seconds?

## Reference

<!-- only: srl -->
- [RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): IP Prefix Advertisement in EVPN; the IPv4 route NLRI, Length 34, fixed 4-byte IP Prefix and GW IP fields, zero ESI and GW IP when not an overlay index (Going deeper: the encoding); the MPLS Label field carries the VNI for VXLAN (the `detail` output in Task 1)
<!-- /only -->
<!-- only: frr -->
- [RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): IP Prefix Advertisement in EVPN; the IPv4 route NLRI, Length 34, fixed 4-byte IP Prefix and GW IP fields, zero ESI and GW IP when not an overlay index (Going deeper: the encoding)
<!-- /only -->
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): plain BGP NLRI prefix padded only to a byte boundary (Going deeper: the encoding)
<!-- only: srl -->
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4): the models for joining tenant tables with Type 5 routes; this fabric uses the interface-less one
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): explicit import and export policy on every eBGP session
- [RFC 4271 §9.1.2 and §9.1.2.2 (g)](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): routes with an AS loop are excluded; ties broken by the lowest peer address
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-8.1): the Router's MAC extended community (`mac-nh` in SR Linux output)
- [FRR BGP manual, latest edition, `neighbor PEER default-originate`](https://docs.frrouting.org/en/latest/bgp.html): the `default-originate` configuration; advertised "irrespective of whether a default route exists in the BGP table"; route maps with match clauses make it conditional (Task 1, Going deeper)
<!-- /only -->
<!-- only: frr -->
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4): EVPN Route Type 5 and IP-VRF-to-IP-VRF forwarding
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default eBGP route propagation behavior without policies
- [FRR 10.4 user guide: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `neighbor default-originate` (with and without a route-map), and how often the condition is checked
- [Linux kernel, Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): the unreachable default route of a VRF table and its high metric (the safety net)
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html): Type 5 routes. It doesn't describe `default-originate ipv4`; that is in the source listed below
<!-- /only -->
- [CIDR Report](https://www.cidr-report.org/as2.0/): current size of the IPv4 routing table, about 1.09 million prefixes in December 2026 (opening)
- [RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1): the interface-less model
- [RFC 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1): Classless Inter-domain Routing (August 2006), a default is advertised only when explicitly configured, and a summary needs a discard route
- [RFC 7454 §6.1.6](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.6): BGP Operations and Security (February 2015), when to accept or send a default route
- [RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4): Use of BGP for Routing in Large-Scale Data Centers (August 2016), passing on a learned default, and connecting every border router to all WAN routers
- [RFC 1812, Appendix E.1](https://www.rfc-editor.org/rfc/rfc1812.html#appendix-E.1): Requirements for IP Version 4 Routers (June 1995), longest match before any preference
- [RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): how two BGP neighbors agree on a hold time
<!-- only: srl -->
- FRR 10.4.1 source: [bgpd/bgp_vty.h](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.h), the hold time of the datacenter profile
- [FRR 10.4 user guide: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): how often the condition on a default is checked
- [Nokia SR Linux 25.10 Configuration Basics, Network-instances](https://documentation.nokia.com/srlinux/25-10/books/config-basics/network-instances.html): when a static route is removed
- SR Linux 25.10.1 data model: [srl_nokia-bgp-evpn.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp-evpn.yang) (one path by default) and [srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang) (sending a default to a neighbor)
<!-- /only -->
<!-- only: frr -->
- FRR 10.4.1 source: [bgpd/bgp_vty.h](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.h), the hold time of the datacenter profile, [bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.h), the route-map delay timer, [bgpd/bgp_evpn_vty.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn_vty.c), the default that starts in EVPN, and [zebra/zebra_nhg.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_nhg.c), when a route's next hop counts as usable
<!-- /only -->
